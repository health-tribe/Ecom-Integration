"""Internal, verified-OTP-bound Cognito rotation worker. Not a public API endpoint.

The DB adapter MUST implement durable state CAS and use a privileged, separately
credentialed activation connection. No AWS call occurs until a reservation exists.
The replacement username is stored in the immutable reservation, not user input.
"""
from __future__ import annotations


def _is_valid_ht_username(username: str) -> bool:
    """Accept only ht- followed by a canonical UUIDv4."""
    import uuid

    if not isinstance(username, str) or not username.startswith("ht-"):
        return False

    try:
        identifier = uuid.UUID(username[3:])
    except (ValueError, AttributeError, TypeError):
        return False

    return (
        identifier.version == 4
        and username == f"ht-{identifier}"
    )


from dataclasses import dataclass
from typing import Protocol

from services.cognito_identity_rotation import (
    CognitoIdentityRotationUnavailable,
    validate_rotation_principal,
)


class RotationBlocked(RuntimeError):
    """Safe, deliberately nonspecific failure for HTTP callers."""


@dataclass(frozen=True)
class Rotation:
    id: str
    canonical_user_id: str
    old_sub: str
    username: str
    state: str
    new_sub: str | None
    mobile_digest: str = ""


class RotationStore(Protocol):
    def get(self, rotation_id: str) -> Rotation: ...
    def transition(self, rotation_id: str, old_state: str, new_state: str, *, sub: str | None = None) -> None: ...


def reconcile_rotation(*, store: RotationStore, cognito, pool_id: str,
                       rotation_id: str, verified_mobile: str) -> str:
    """Execute an already reserved rotation; no OTP/ownership proof accepted here.

    The caller must confirm the fresh verified mobile belongs to the reservation
    on the server side. This method PROVISIONS ONLY; it never activates mapping.
    Uncertain AWS outcomes are never retried by automatically creating another user.
    """
    try:
        # Validate the authoritative PostgreSQL reservation before Cognito.
        # This must be implemented by the isolated worker's database store.
        validate = getattr(store, "validate_reservation", None)
        if not callable(validate):
            raise RotationBlocked("Trusted reservation validator unavailable")

        reservation = validate(rotation_id)

        r = store.get(rotation_id)

        if not (
            reservation.rotation_id == r.id
            and reservation.canonical_user_id == r.canonical_user_id
            and reservation.old_sub == r.old_sub
            and reservation.new_username == r.username
            and reservation.mobile_digest == r.mobile_digest
        ):
            raise RotationBlocked("Reservation binding mismatch")

        if not (r.id == rotation_id and r.canonical_user_id and r.old_sub and
                _is_valid_ht_username(r.username)):
            raise RotationBlocked('Invalid durable rotation reservation')

        # The mobile must match the immutable, OTP-verified reservation.
        # This check must precede every Cognito operation, including retries.
        from services.otp_proof_ledger import _digest
        from services.mobile_cognito_provisioning import verified_mobile_e164

        normalized_mobile = verified_mobile_e164(verified_mobile)
        normalized_digits = normalized_mobile.lstrip('+')
        expected_digest = _digest('phone', normalized_digits)

        import hmac
        if not (
            r.mobile_digest
            and hmac.compare_digest(
                str(r.mobile_digest).strip(),
                expected_digest
            )
        ):
            raise RotationBlocked('Verified mobile does not match reservation')

        if r.state == 'reserved':
            store.transition(r.id, 'reserved', 'creating')
            try:
                cognito.admin_create_user(
                    UserPoolId=pool_id,
                    Username=r.username,
                    MessageAction='SUPPRESS',
                    ForceAliasCreation=False,
                    UserAttributes=[
                        {'Name':'phone_number', 'Value':_e164(verified_mobile)},
                        {'Name':'phone_number_verified','Value':'true'},
                    ],
                )  # Deliberately NO TemporaryPassword.
            except Exception:
                # AWS might have created the user despite a timeout. Reconcile
                # the SAME username on a separate controlled invocation.
                store.transition(r.id, 'creating', 'uncertain')
                raise RotationBlocked('Cognito creation requires reconciliation') from None
            # Transition to created only after authoritative AdminGetUser check.
            sub = validate_rotation_principal(
                cognito_client=cognito, pool_id=pool_id,
                username=r.username, expected_mobile=verified_mobile,
            )
            if sub == r.old_sub:
                raise RotationBlocked('Replacement subject equals legacy subject')
            store.transition(r.id, 'creating', 'created', sub=sub)
        elif r.state in ('creating','uncertain'):
            # No fresh CreateUser. Investigate *same* reserved username only.
            sub = validate_rotation_principal(
                cognito_client=cognito, pool_id=pool_id,
                username=r.username, expected_mobile=verified_mobile,
            )
            if sub == r.old_sub:
                raise RotationBlocked('Replacement subject equals legacy subject')
            store.transition(r.id, r.state, 'created', sub=sub)
        elif r.state == 'created' and r.new_sub:
            sub = validate_rotation_principal(
                cognito_client=cognito, pool_id=pool_id,
                username=r.username, expected_mobile=verified_mobile,
            )
            if sub != r.new_sub:
                raise RotationBlocked('Cognito replacement subject mismatch')
        elif r.state == 'active':
            raise RotationBlocked('Already activated; provisioning worker cannot activate')
        else:
            raise RotationBlocked('Rotation not actionable')

        # Provisioning is not authentication. Canonical mapping activation MUST
        # remain a separate verified-login operation and is not callable here.
        return sub
    except (RotationBlocked, CognitoIdentityRotationUnavailable):
        raise
    except Exception:
        raise RotationBlocked('Rotation requires operator reconciliation') from None


def _e164(value: str) -> str:
    from services.mobile_cognito_provisioning import verified_mobile_e164
    return verified_mobile_e164(value)
