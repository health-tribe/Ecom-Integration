import uuid
from unittest.mock import Mock
import pytest
from auth_isolated.principal import (
    ProvisioningBlocked, Reservation, confirmed_subject, e164_indian_mobile,
    provision_reserved, require_passwordless_pool,
)

POOL = "ap-south-1_TEST"
CLIENT = "test-client"
OP = str(uuid.uuid4())
OWNER = str(uuid.uuid4())
SUB = str(uuid.uuid4())
RES = Reservation(OP, OWNER, "ht-mobile-" + OP, "reserved")
MOBILE = "919876543210"


def configured_cognito():
    c = Mock()
    c.describe_user_pool.return_value = {"UserPool": {
        "Policies": {"SignInPolicy": {"AllowedFirstAuthFactors": ["PASSWORD", "SMS_OTP"]}},
        "MfaConfiguration": "OFF", "SchemaAttributes": [],
    }}
    c.describe_user_pool_client.return_value = {"UserPoolClient": {
        "GenerateSecret": False,
        "ExplicitAuthFlows": ["ALLOW_CUSTOM_AUTH", "ALLOW_REFRESH_TOKEN_AUTH"],
    }}
    c.admin_get_user.return_value = {"Enabled": True, "UserStatus": "CONFIRMED",
        "UserAttributes": [{"Name": "sub", "Value": SUB}]}
    return c


def test_normalization():
    assert e164_indian_mobile(MOBILE) == "+919876543210"
    assert e164_indian_mobile(MOBILE[-10:]) == "+919876543210"


@pytest.mark.parametrize("bad", ["98765", "119876543210", "+919876543210", "91987654321x"])
def test_bad_mobile_rejected(bad):
    with pytest.raises(ProvisioningBlocked): e164_indian_mobile(bad)


def test_principal_must_be_confirmed():
    with pytest.raises(ProvisioningBlocked):
        confirmed_subject({"Enabled": True, "UserStatus": "FORCE_CHANGE_PASSWORD",
                           "UserAttributes": [{"Name": "sub", "Value": SUB}]})


def test_passwordless_preflight_passes():
    require_passwordless_pool(configured_cognito(), POOL, CLIENT)


def test_preflight_rejects_password_client():
    c = configured_cognito()
    c.describe_user_pool_client.return_value["UserPoolClient"]["ExplicitAuthFlows"].append("ALLOW_USER_PASSWORD_AUTH")
    with pytest.raises(ProvisioningBlocked): require_passwordless_pool(c, POOL, CLIENT)


def test_preflight_rejects_password_only_pool():
    c = configured_cognito()
    c.describe_user_pool.return_value["UserPool"]["Policies"]["SignInPolicy"]["AllowedFirstAuthFactors"] = ["PASSWORD"]
    with pytest.raises(ProvisioningBlocked): require_passwordless_pool(c, POOL, CLIENT)


def test_preflight_rejects_required_email():
    c = configured_cognito()
    c.describe_user_pool.return_value["UserPool"]["SchemaAttributes"] = [{"Name":"email", "Required": True}]
    with pytest.raises(ProvisioningBlocked): require_passwordless_pool(c, POOL, CLIENT)


def test_preflight_rejects_aws_failure():
    c = configured_cognito()
    c.describe_user_pool.side_effect = RuntimeError("sensitive details")
    with pytest.raises(ProvisioningBlocked, match="preflight unavailable"):
        require_passwordless_pool(c, POOL, CLIENT)


def test_preflight_before_reservation_transition():
    c = configured_cognito()
    c.describe_user_pool.return_value["UserPool"]["Policies"]["SignInPolicy"]["AllowedFirstAuthFactors"] = ["PASSWORD"]
    marker = Mock()
    with pytest.raises(ProvisioningBlocked):
        provision_reserved(cognito=c, pool_id=POOL, app_client_id=CLIENT,
          reservation=RES, verified_mobile_digits=MOBILE, mark_creating=marker,
          commit_mapping=Mock())
    marker.assert_not_called()
    c.admin_create_user.assert_not_called()


def test_successful_provisioning_commits_verified_subject():
    c = configured_cognito()
    marker, commit = Mock(), Mock()
    assert provision_reserved(cognito=c, pool_id=POOL, app_client_id=CLIENT,
        reservation=RES, verified_mobile_digits=MOBILE, mark_creating=marker,
        commit_mapping=commit) == SUB
    marker.assert_called_once_with(OP)
    commit.assert_called_once_with(OP, OWNER, SUB, MOBILE)
    args = c.admin_create_user.call_args.kwargs
    assert "TemporaryPassword" not in args
    assert args["MessageAction"] == "SUPPRESS"
    assert args["ForceAliasCreation"] is False


def test_ambiguous_create_never_retries():
    c = configured_cognito()
    c.admin_create_user.side_effect = RuntimeError("unknown outcome")
    with pytest.raises(ProvisioningBlocked, match="operator reconciliation"):
        provision_reserved(cognito=c, pool_id=POOL, app_client_id=CLIENT,
            reservation=RES, verified_mobile_digits=MOBILE, mark_creating=Mock(),
            commit_mapping=Mock())
    assert c.admin_create_user.call_count == 1


def test_unreserved_operation_makes_no_aws_calls():
    c = configured_cognito()
    with pytest.raises(ProvisioningBlocked):
        provision_reserved(cognito=c, pool_id=POOL, app_client_id=CLIENT,
            reservation=Reservation(OP, OWNER, RES.username, "creating"),
            verified_mobile_digits=MOBILE, mark_creating=Mock(), commit_mapping=Mock())
    c.describe_user_pool.assert_not_called()


def test_cognito_invalid_sub_never_commits():
    c = configured_cognito()
    c.admin_get_user.return_value["UserAttributes"] = [{"Name": "sub", "Value": "invalid"}]
    commit = Mock()
    with pytest.raises(ProvisioningBlocked):
        provision_reserved(cognito=c, pool_id=POOL, app_client_id=CLIENT,
            reservation=RES, verified_mobile_digits=MOBILE, mark_creating=Mock(),
            commit_mapping=commit)
    commit.assert_not_called()
