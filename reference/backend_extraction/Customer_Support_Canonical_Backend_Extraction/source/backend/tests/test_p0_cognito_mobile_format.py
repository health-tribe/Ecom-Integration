import pytest

from services.mobile_cognito_provisioning import (
    MobileProvisioningUnavailable,
    verified_mobile_e164,
)


@pytest.mark.parametrize(
    "mobile",
    ["9876543210", "919876543210"],
)
def test_verified_mobile_format(mobile):
    assert verified_mobile_e164(mobile) == "+919876543210"


@pytest.mark.parametrize(
    "mobile",
    ["", "123", "987654321", "1234567890", "+919876543210"],
)
def test_invalid_mobile_rejected(mobile):
    with pytest.raises(MobileProvisioningUnavailable):
        verified_mobile_e164(mobile)
