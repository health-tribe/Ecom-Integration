"""Verified-mobile Cognito identity rotation.

UAT implementation scaffold.

Never authorize rotation from historical OTP evidence, a caller-supplied
verification flag, or a standalone Cognito subject.

No identity-changing operations are enabled until the durable rotation
state machine, proof binding, and transactional activation are implemented.
"""


class CognitoIdentityRotationUnavailable(RuntimeError):
    """Fail-closed identity migration error."""


def rotate_verified_mobile_identity(
    *,
    canonical_user_id: str,
    mobile: str,
    verified_send_id: str,
) -> str:
    """Return replacement Cognito sub after an authorized rotation.

    Preconditions to implement:
    - Authoritative MSG91 verification succeeded for this send.
    - The verified send is unexpired and reserved exactly once.
    - Mobile digest maps to canonical_user_id.
    - Existing Cognito subject belongs to canonical_user_id.
    - Durable rotation reservation exists before Cognito creation.
    - New Cognito principal is CONFIRMED and enabled.
    - Mapping activation is atomic and auditable.

    This function intentionally refuses all operations until these
    conditions are implemented and tested.
    """
    raise CognitoIdentityRotationUnavailable(
        "Verified-mobile identity rotation is not enabled"
    )


def reserve_verified_rotation(
    *,
    canonical_user_id: str,
    mobile: str,
    verified_send_id: str,
) -> str:
    """Reserve identity rotation after authoritative MSG91 verification.

    Deliberately unavailable until the SQL transaction can prove:
    - The verified send belongs to this mobile.
    - The mobile belongs to the existing canonical user.
    - The existing Cognito subject matches that owner.
    - This OTP cannot authorize another login or rotation.
    - No other rotation is active for this owner or mobile.

    Return a durable rotation operation UUID when implemented.
    """
    raise CognitoIdentityRotationUnavailable(
        "Atomic verified-mobile reservation is not enabled"
    )


def validate_rotation_principal(
    *,
    cognito_client,
    pool_id: str,
    username: str,
    expected_mobile: str,
) -> str:
    """Validate replacement Cognito identity against AWS response.

    Return the actual Cognito subject, never a caller-supplied subject.
    """
    from services.mobile_cognito_provisioning import verified_mobile_e164

    try:
        user = cognito_client.admin_get_user(
            UserPoolId=pool_id,
            Username=username,
        )
        attributes = {
            attr["Name"]: attr["Value"]
            for attr in user.get("UserAttributes", [])
        }

        sub = attributes.get("sub")

        if (
            not user.get("Enabled")
            or user.get("UserStatus") != "CONFIRMED"
            or not sub
            or user.get("Username") != username
            or attributes.get("phone_number")
                != verified_mobile_e164(expected_mobile)
            or attributes.get("phone_number_verified") != "true"
        ):
            raise CognitoIdentityRotationUnavailable(
                "Replacement Cognito identity validation failed"
            )

        return str(sub)

    except Exception as exc:
        raise CognitoIdentityRotationUnavailable(
            "Replacement Cognito identity validation failed"
        ) from exc
