from unittest.mock import MagicMock, patch

import pytest

from services.mobile_cognito_provisioning import (
    MobileProvisioningUnavailable,
    ensure_mobile_cognito_principal,
)

OWNER = "11111111-1111-4111-8111-111111111111"
ALIAS = "22222222-2222-4222-8222-222222222222"
SUB = "existing-cognito-sub"


def test_existing_historical_subject_is_reused_without_aws_creation():
    conn = MagicMock()

    with (
        patch(
            "services.mobile_cognito_provisioning.reserve_mobile_owner",
            return_value=("existing", "", ""),
        ),
        patch(
            "repositories.profiles._get_connection",
            return_value=conn,
        ),
        patch(
            "services.cognito_canonical_lookup.find_canonical_cognito_mapping",
            return_value=(SUB, ALIAS, None),
        ) as lookup,
        patch("boto3.client") as aws_client,
    ):
        result = ensure_mobile_cognito_principal(OWNER, "9876543210")

    assert result == SUB
    lookup.assert_called_once()
    aws_client.assert_not_called()


def test_missing_mapping_does_not_trigger_cognito_creation():
    conn = MagicMock()

    with (
        patch(
            "services.mobile_cognito_provisioning.reserve_mobile_owner",
            return_value=("existing", "", ""),
        ),
        patch(
            "repositories.profiles._get_connection",
            return_value=conn,
        ),
        patch(
            "services.cognito_canonical_lookup.find_canonical_cognito_mapping",
            return_value=None,
        ),
        patch("boto3.client") as aws_client,
    ):
        with pytest.raises(MobileProvisioningUnavailable):
            ensure_mobile_cognito_principal(OWNER, "9876543210")

    aws_client.assert_not_called()
