"""Isolated UAT identity-worker execution only. NEVER import into HTTP API.

Connection is supplied by the caller using identity-executor secret held by an
isolated ECS task role. No public route, shared API secret or local DB fallback.
"""
from __future__ import annotations
import hmac
from uuid import UUID

class ActivationBlocked(RuntimeError):
    pass


def _principal(cognito, pool_id: str, username: str, expected_phone: str, expected_sub: str):
    from services.cognito_identity_rotation import validate_rotation_principal
    sub = validate_rotation_principal(
        cognito_client=cognito, pool_id=pool_id,
        username=username, expected_mobile=expected_phone)
    if not hmac.compare_digest(str(sub), expected_sub):
        raise ActivationBlocked('replacement principal mismatch')
    return sub


def activate_reserved_rotation(*, connection_factory, cognito, pool_id: str,
                               rotation_id: str, verified_mobile: str,
                               expected_canonical_user_id: str) -> str:
    """Independently attest replacement principal immediately before DB activation.

    The mobile value must originate from the trusted provider-verified workflow;
    never accept it directly from a public request or unverified work queue.
    """
    raise ActivationBlocked('Verified replacement login attestation not implemented')
    from services.mobile_cognito_provisioning import verified_mobile_e164
    from services.otp_proof_ledger import _digest
    rid = str(UUID(rotation_id))
    owner = str(UUID(expected_canonical_user_id))
    phone = verified_mobile_e164(verified_mobile)
    mobile_digest = _digest('phone', phone.lstrip('+'))

    # Independently validate the consumed, identity-bound OTP reservation.
    # A queue message or caller-supplied UUID is never authorization.
    from services.chia_rotation_reservation import (
        ReservationRejected,
        load_verified_reservation,
    )

    try:
        reservation = load_verified_reservation(
            connection_factory, rid
        )
    except (ReservationRejected, ValueError) as exc:
        raise ActivationBlocked(
            'verified rotation reservation unavailable'
        ) from exc

    if (
        reservation.rotation_id != rid
        or reservation.canonical_user_id != owner
        or reservation.state != 'created'
        or not hmac.compare_digest(
            reservation.mobile_digest, mobile_digest
        )
    ):
        raise ActivationBlocked(
            'verified rotation reservation binding mismatch'
        )

    conn = connection_factory()
    try:
        with conn:
            with conn.cursor() as cur:
                # No network call while holding DB locks. Read state before attestation.
                cur.execute('''SELECT canonical_user_id, mobile_digest,
                                      old_cognito_sub, new_cognito_username,
                                      new_cognito_sub, state
                               FROM public.cognito_identity_rotations
                               WHERE id=%s::uuid''', (rid,))
                row = cur.fetchone()
                if not row or str(row[0]) != owner or row[5] != 'created' or not row[4]:
                    raise ActivationBlocked('reservation not ready')
                if not hmac.compare_digest(str(row[1]).strip(), mobile_digest):
                    raise ActivationBlocked('verified mobile binding mismatch')
                new_sub = str(row[4])
                if new_sub == str(row[2]):
                    raise ActivationBlocked('replacement equals legacy principal')
                username = str(row[3])
        # The external check is independent of the DB state-change function.
        _principal(cognito, pool_id, username, phone, new_sub)
        # Recheck OTP reservation, row state and canonical mapping atomically
        # inside the SECURITY DEFINER activation function.
        conn2 = connection_factory()
        try:
            with conn2:
                with conn2.cursor() as cur:
                    cur.execute('SELECT public.chia_activate_cognito_rotation(%s::uuid,%s)',
                                (rid, new_sub))
                    activated = cur.fetchone()
                    if not activated or str(activated[0]) != owner:
                        raise ActivationBlocked('canonical owner mismatch')
                    cur.execute('''SELECT provider_user_id FROM public.auth_identities
                                   WHERE provider='cognito' AND user_id=%s::uuid''', (owner,))
                    mapped = cur.fetchone()
                    if not mapped or str(mapped[0]) != new_sub:
                        raise ActivationBlocked('post-activation mapping mismatch')
            return new_sub
        finally:
            conn2.close()
    finally:
        conn.close()


def transition_rotation(*, connection_factory, rotation_id: str,
                        expected: str, next_state: str, sub: str | None = None):
    rid = str(UUID(rotation_id))
    conn = connection_factory()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute('''SELECT public.chia_transition_cognito_rotation(
                                    %s::uuid,%s,%s,%s)''',
                            (rid, expected, next_state, sub))
    finally:
        conn.close()


def resolve_verified_rotation_mobile(*, connection_factory, rotation_id: str):
    """Resolve mobile from the canonical profile and verify OTP binding.

    Rotation ID is only a locator. Authorization comes from the
    consumed, identity-bound PostgreSQL verification reservation.
    """
    from services.chia_rotation_reservation import load_verified_reservation
    from services.mobile_cognito_provisioning import verified_mobile_e164
    from services.otp_proof_ledger import _digest

    rid = str(UUID(rotation_id))
    reservation = load_verified_reservation(connection_factory, rid)

    if reservation.state not in ("reserved", "creating", "created", "uncertain"):
        raise ActivationBlocked("Rotation state not eligible")

    conn = connection_factory()
    try:
        with conn.cursor() as cur:
            cur.execute("""
                SELECT mobile_no
                FROM public.profiles
                WHERE id = %s::uuid
                  AND is_deleted IS FALSE
                  AND is_deactivated IS FALSE
            """, (reservation.canonical_user_id,))
            row = cur.fetchone()
    finally:
        conn.close()

    if not row or not row[0]:
        raise ActivationBlocked("Canonical mobile unavailable")

    raw_mobile = str(row[0]).strip().removeprefix("+")
    phone = verified_mobile_e164(raw_mobile)

    expected = _digest("phone", phone.lstrip("+"))

    if not hmac.compare_digest(expected, reservation.mobile_digest):
        raise ActivationBlocked("Canonical mobile does not match OTP proof")

    return phone, reservation.canonical_user_id
