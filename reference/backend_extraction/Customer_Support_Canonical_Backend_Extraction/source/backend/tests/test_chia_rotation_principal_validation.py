from unittest.mock import Mock
import pytest

from services.cognito_identity_rotation import (
    CognitoIdentityRotationUnavailable,
    validate_rotation_principal,
)

POOL = "ap-south-1_2VgUbt450"
USERNAME = "ht-44444444-4444-4444-8444-444444444444"
MOBILE = "919876543210"
SUB = "11111111-2222-4333-8444-555555555555"


def make_user(status="CONFIRMED", enabled=True,
              phone="+919876543210", verified="true",
              sub=SUB, username=USERNAME):
    return {
        "Username": username,
        "Enabled": enabled,
        "UserStatus": status,
        "UserAttributes": [
            {"Name": "sub", "Value": sub},
            {"Name": "phone_number", "Value": phone},
            {"Name": "phone_number_verified", "Value": verified},
        ],
    }


def validate(user):
    client = Mock()
    client.admin_get_user.return_value = user

    result = validate_rotation_principal(
        cognito_client=client,
        pool_id=POOL,
        username=USERNAME,
        expected_mobile=MOBILE,
    )
    return result, client


def test_confirmed_passwordless_candidate():
    result, client = validate(make_user())
    assert result == SUB
    client.admin_get_user.assert_called_once_with(
        UserPoolId=POOL,
        Username=USERNAME,
    )


@pytest.mark.parametrize("changes", [
    {"status": "FORCE_CHANGE_PASSWORD"},
    {"enabled": False},
    {"phone": "+919999999999"},
    {"verified": "false"},
    {"sub": None},
    {"username": "another-user"},
])
def test_invalid_principal_rejected(changes):
    with pytest.raises(CognitoIdentityRotationUnavailable):
        validate(make_user(**changes))


def test_cognito_api_failure_rejected():
    client = Mock()
    client.admin_get_user.side_effect = RuntimeError("AWS unavailable")

    with pytest.raises(CognitoIdentityRotationUnavailable):
        validate_rotation_principal(
            cognito_client=client,
            pool_id=POOL,
            username=USERNAME,
            expected_mobile=MOBILE,
        )
