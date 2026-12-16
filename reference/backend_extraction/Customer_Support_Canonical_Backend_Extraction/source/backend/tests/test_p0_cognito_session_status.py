import pytest

from services.mobile_cognito_provisioning import (
    MobileProvisioningUnavailable,
    validate_new_cognito_principal,
)


@pytest.mark.parametrize(
    "status,accepted",
    [
        ("CONFIRMED", True),
        ("FORCE_CHANGE_PASSWORD", False),
        ("UNCONFIRMED", False),
        ("RESET_REQUIRED", False),
    ],
)
def test_new_principal_status_policy(status, accepted):
    user = {
        "Enabled": True,
        "UserStatus": status,
        "UserAttributes": [
            {"Name": "sub", "Value": "test-cognito-sub"}
        ],
    }

    if accepted:
        assert validate_new_cognito_principal(user) == "test-cognito-sub"
    else:
        with pytest.raises(MobileProvisioningUnavailable):
            validate_new_cognito_principal(user)
