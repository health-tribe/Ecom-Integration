import pytest

from services.mobile_cognito_provisioning import (
    MobileProvisioningUnavailable,
    validate_new_cognito_principal,
)


def cognito_user(status, enabled=True, sub="test-sub"):
    return {
        "Enabled": enabled,
        "UserStatus": status,
        "UserAttributes": [
            {"Name": "sub", "Value": sub}
        ],
    }


def test_confirmed_user_is_accepted():
    assert (
        validate_new_cognito_principal(cognito_user("CONFIRMED"))
        == "test-sub"
    )


def test_force_change_password_is_rejected():
    with pytest.raises(MobileProvisioningUnavailable):
        validate_new_cognito_principal(
            cognito_user("FORCE_CHANGE_PASSWORD")
        )


def test_unconfirmed_user_is_rejected():
    with pytest.raises(MobileProvisioningUnavailable):
        validate_new_cognito_principal(
            cognito_user("UNCONFIRMED")
        )


def test_disabled_user_is_rejected():
    with pytest.raises(MobileProvisioningUnavailable):
        validate_new_cognito_principal(
            cognito_user("CONFIRMED", enabled=False)
        )


def test_missing_subject_is_rejected():
    with pytest.raises(MobileProvisioningUnavailable):
        validate_new_cognito_principal(
            cognito_user("CONFIRMED", sub="")
        )
