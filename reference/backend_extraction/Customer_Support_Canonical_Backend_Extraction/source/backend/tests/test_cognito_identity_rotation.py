"""Security regression tests for CHIA identity rotation."""

import pytest

from services.cognito_identity_rotation import (
    CognitoIdentityRotationUnavailable,
    rotate_verified_mobile_identity,
)


def test_rotation_fails_closed():
    with pytest.raises(
        CognitoIdentityRotationUnavailable,
        match="not enabled",
    ):
        rotate_verified_mobile_identity(
            canonical_user_id="3b68d244-85e0-426f-a328-d687c69015ba",
            mobile="919999999999",
            verified_send_id="11111111-1111-4111-8111-111111111111",
        )


@pytest.mark.parametrize(
    "verified_send_id",
    [
        "",
        "invalid",
        "00000000-0000-0000-0000-000000000000",
    ],
)
def test_rotation_does_not_accept_unverified_reference(verified_send_id):
    with pytest.raises(CognitoIdentityRotationUnavailable):
        rotate_verified_mobile_identity(
            canonical_user_id="3b68d244-85e0-426f-a328-d687c69015ba",
            mobile="919999999999",
            verified_send_id=verified_send_id,
        )
