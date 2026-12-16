import concurrent.futures
import unittest
from unittest.mock import MagicMock, patch

from botocore.exceptions import ClientError
from fastapi import FastAPI
from fastapi.testclient import TestClient

import routers.auth as auth_router_mod
from routers.auth import router as auth_router


def _client_error(code: str, message: str = "error") -> ClientError:
    return ClientError(
        {"Error": {"Code": code, "Message": message}},
        "CognitoOperation",
    )


class CognitoSignupRegressionTests(unittest.TestCase):
    def setUp(self):
        app = FastAPI()
        app.include_router(auth_router, prefix="/api/auth")
        self.client = TestClient(app)
        with auth_router_mod._SIGNUP_RATE_LOCK:
            auth_router_mod._SIGNUP_IP_HITS.clear()
            auth_router_mod._SIGNUP_EMAIL_HITS.clear()

    @patch("routers.auth.local_auth_enabled", return_value=False)
    @patch("services.parallel_auth_service._cognito_login")
    @patch("services.parallel_auth_service.ensure_canonical_login_identity", return_value="11111111-1111-1111-1111-111111111111")
    @patch("services.parallel_auth_service._save_mapping")
    @patch("services.parallel_auth_service.profile_table")
    @patch("services.parallel_auth_service._mobile_in_use", return_value=False)
    @patch("services.parallel_auth_service._identity_for_email", return_value=None)
    @patch("services.parallel_auth_service._cognito")
    def test_successful_signup_issues_session_and_keeps_email_unverified(
        self,
        mock_cognito,
        _mock_ident_email,
        _mock_mobile_in_use,
        mock_profile_table,
        mock_save_mapping,
        _mock_ensure_canonical,
        mock_cognito_login,
        _mock_local,
    ):
        cognito = MagicMock()
        cognito.admin_get_user.side_effect = _client_error("UserNotFoundException", "Not found")
        cognito.admin_create_user.return_value = {
            "User": {
                "Attributes": [
                    {"Name": "sub", "Value": "11111111-1111-1111-1111-111111111111"},
                    {"Name": "email", "Value": "user@example.com"},
                    {"Name": "email_verified", "Value": "false"},
                ]
            }
        }
        mock_cognito.return_value = cognito
        mock_cognito_login.return_value = {
            "user_id": "11111111-1111-1111-1111-111111111111",
            "email": "user@example.com",
            "access_token": "cognito-access",
            "refresh_token": "cognito-refresh",
            "provider": "cognito",
        }

        res = self.client.post(
            "/api/auth/signup",
            json={
                "email": "User@Example.com",
                "password": "Password123!",
                "full_name": "Test User",
                "mobile_no": "9876543210",
            },
        )
        self.assertEqual(res.status_code, 201)
        body = res.json()
        self.assertEqual(body["user"]["id"], "11111111-1111-1111-1111-111111111111")
        self.assertEqual(body["user"]["email"], "user@example.com")
        self.assertEqual(body["message"], "Signed up successfully")
        self.assertEqual(body["session"]["access_token"], "cognito-access")
        self.assertEqual(body["session"]["refresh_token"], "cognito-refresh")

        create_kwargs = cognito.admin_create_user.call_args.kwargs
        self.assertEqual(create_kwargs["MessageAction"], "SUPPRESS")
        attrs = {a["Name"]: a["Value"] for a in create_kwargs["UserAttributes"]}
        self.assertEqual(attrs["email_verified"], "false")
        cognito.admin_set_user_password.assert_called_once()
        self.assertTrue(cognito.admin_set_user_password.call_args.kwargs["Permanent"])
        mock_profile_table.return_value.upsert.assert_called_once()
        mock_save_mapping.assert_called_once()

    @patch("routers.auth.local_auth_enabled", return_value=False)
    @patch("services.parallel_auth_service._identity_for_email", return_value={"user_id": "existing"})
    def test_duplicate_email_in_db_returns_400(self, _mock_ident, _mock_local):
        res = self.client.post(
            "/api/auth/signup",
            json={"email": "dup@example.com", "password": "Password123!"},
        )
        self.assertEqual(res.status_code, 400)
        self.assertEqual(res.json()["detail"], "User already registered")

    @patch("routers.auth.local_auth_enabled", return_value=False)
    @patch("services.parallel_auth_service._mobile_in_use", return_value=True)
    @patch("services.parallel_auth_service._identity_for_email", return_value=None)
    @patch("services.parallel_auth_service._cognito")
    def test_existing_mobile_identity_protected_on_signup(
        self, mock_cognito, _mock_ident, _mock_mobile, _mock_local
    ):
        res = self.client.post(
            "/api/auth/signup",
            json={
                "email": "new@example.com",
                "password": "Password123!",
                "mobile_no": "9876543210",
            },
        )
        self.assertEqual(res.status_code, 400)
        mock_cognito.return_value.admin_create_user.assert_not_called()

    @patch("routers.auth.local_auth_enabled", return_value=False)
    @patch("services.parallel_auth_service.rollback_provisioned_cognito_user")
    @patch("services.parallel_auth_service._cleanup_failed_signup_records")
    @patch("services.parallel_auth_service._mobile_in_use", return_value=False)
    @patch("services.parallel_auth_service._identity_for_email", return_value=None)
    @patch("services.parallel_auth_service._cognito")
    def test_invalid_password_returns_400_and_rolls_back(
        self, mock_cognito, _mock_ident, _mock_mobile, mock_cleanup, mock_rollback, _mock_local
    ):
        cognito = MagicMock()
        cognito.admin_get_user.side_effect = _client_error("UserNotFoundException")
        cognito.admin_create_user.return_value = {
            "User": {"Attributes": [{"Name": "sub", "Value": "11111111-1111-1111-1111-111111111111"}]}
        }
        cognito.admin_set_user_password.side_effect = _client_error(
            "InvalidPasswordException", "Password did not conform with policy"
        )
        mock_cognito.return_value = cognito

        res = self.client.post(
            "/api/auth/signup",
            json={"email": "user@example.com", "password": "weakpassword"},
        )
        self.assertEqual(res.status_code, 400)
        self.assertIn("Password", res.json()["detail"])
        mock_rollback.assert_called_once_with(
            email="user@example.com",
            user_id="11111111-1111-1111-1111-111111111111",
            expected_sub="11111111-1111-1111-1111-111111111111",
        )
        mock_cleanup.assert_called_once_with("11111111-1111-1111-1111-111111111111")

    @patch("routers.auth.local_auth_enabled", return_value=False)
    @patch("services.parallel_auth_service.rollback_provisioned_cognito_user")
    @patch("services.parallel_auth_service._cleanup_failed_signup_records")
    @patch("services.parallel_auth_service._save_mapping", side_effect=RuntimeError("db down"))
    @patch("services.parallel_auth_service.profile_table")
    @patch("services.parallel_auth_service._mobile_in_use", return_value=False)
    @patch("services.parallel_auth_service._identity_for_email", return_value=None)
    @patch("services.parallel_auth_service._cognito")
    def test_identity_mapping_failure_rolls_back_cognito_and_db(
        self,
        mock_cognito,
        _mock_ident,
        _mock_mobile,
        _mock_profile_table,
        _mock_save_mapping,
        mock_cleanup,
        mock_rollback,
        _mock_local,
    ):
        cognito = MagicMock()
        cognito.admin_get_user.side_effect = _client_error("UserNotFoundException")
        cognito.admin_create_user.return_value = {
            "User": {"Attributes": [{"Name": "sub", "Value": "11111111-1111-1111-1111-111111111111"}]}
        }
        mock_cognito.return_value = cognito

        res = self.client.post(
            "/api/auth/signup",
            json={"email": "rollback@example.com", "password": "Password123!"},
        )
        self.assertEqual(res.status_code, 500)
        mock_rollback.assert_called_once_with(
            email="rollback@example.com",
            user_id="11111111-1111-1111-1111-111111111111",
            expected_sub="11111111-1111-1111-1111-111111111111",
        )
        mock_cleanup.assert_called_once_with("11111111-1111-1111-1111-111111111111")

    @patch("services.parallel_auth_service._get_connection")
    @patch("services.parallel_auth_service._cognito")
    def test_rollback_ownership_safety_skips_unrelated_principal(
        self, mock_cognito, mock_get_conn
    ):
        from services.parallel_auth_service import rollback_provisioned_cognito_user

        conn = MagicMock()
        mock_get_conn.return_value = conn
        cognito = MagicMock()
        cognito.admin_get_user.return_value = {
            "UserAttributes": [{"Name": "sub", "Value": "99999999-9999-9999-9999-999999999999"}]
        }
        mock_cognito.return_value = cognito

        rollback_provisioned_cognito_user(
            email="user@example.com",
            user_id="11111111-1111-1111-1111-111111111111",
            expected_sub="11111111-1111-1111-1111-111111111111",
        )
        cognito.admin_delete_user.assert_not_called()

        cognito.admin_get_user.return_value = {
            "UserAttributes": [{"Name": "sub", "Value": "11111111-1111-1111-1111-111111111111"}]
        }
        rollback_provisioned_cognito_user(
            email="user@example.com",
            user_id="11111111-1111-1111-1111-111111111111",
            expected_sub="11111111-1111-1111-1111-111111111111",
        )
        cognito.admin_delete_user.assert_called_once()

    @patch("routers.auth.local_auth_enabled", return_value=False)
    @patch("services.parallel_auth_service._cognito_login")
    @patch("services.parallel_auth_service.ensure_canonical_login_identity", return_value="11111111-1111-1111-1111-111111111111")
    @patch("services.parallel_auth_service._save_mapping")
    @patch("services.parallel_auth_service.profile_table")
    @patch("services.parallel_auth_service._mobile_in_use", return_value=False)
    @patch("services.parallel_auth_service._identity_for_email", return_value=None)
    @patch("services.parallel_auth_service._cognito")
    def test_concurrent_signup_one_succeeds_one_gets_400(
        self,
        mock_cognito,
        _mock_ident,
        _mock_mobile,
        _mock_profile_table,
        _mock_save_mapping,
        _mock_ensure_canonical,
        mock_cognito_login,
        _mock_local,
    ):
        cognito = MagicMock()
        cognito.admin_get_user.side_effect = [
            _client_error("UserNotFoundException"),
            _client_error("UserNotFoundException"),
        ]
        cognito.admin_create_user.side_effect = [
            {"User": {"Attributes": [{"Name": "sub", "Value": "11111111-1111-1111-1111-111111111111"}]}},
            _client_error("UsernameExistsException", "Already exists"),
        ]
        mock_cognito.return_value = cognito
        mock_cognito_login.return_value = {
            "user_id": "11111111-1111-1111-1111-111111111111",
            "email": "race@example.com",
            "access_token": "tok",
            "refresh_token": "ref",
            "provider": "cognito",
        }

        def _do_signup():
            return self.client.post(
                "/api/auth/signup",
                json={"email": "race@example.com", "password": "Password123!"},
            ).status_code

        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            codes = sorted(list(pool.map(lambda _: _do_signup(), range(2))))

        self.assertEqual(codes, [201, 400])

    @patch("routers.auth.local_auth_enabled", return_value=False)
    @patch("services.parallel_auth_service._identity_for_email", return_value={"user_id": "existing"})
    def test_signup_rate_limiting_returns_429(self, _mock_ident, _mock_local):
        statuses = []
        for _ in range(6):
            res = self.client.post(
                "/api/auth/signup",
                json={"email": "ratelimit@example.com", "password": "Password123!"},
            )
            statuses.append(res.status_code)
        self.assertEqual(statuses[-1], 429)

    @patch("services.parallel_auth_service._cognito")
    def test_optional_confirm_signup_and_resend_preserved(self, mock_cognito):
        cognito = MagicMock()
        mock_cognito.return_value = cognito

        ok = self.client.post(
            "/api/auth/confirm-signup",
            json={"email": "user@example.com", "code": "123456"},
        )
        self.assertEqual(ok.status_code, 200)
        self.assertTrue(ok.json()["confirmed"])

        cognito.confirm_sign_up.side_effect = _client_error(
            "ExpiredCodeException", "Expired code"
        )
        bad = self.client.post(
            "/api/auth/confirm-signup",
            json={"email": "user@example.com", "code": "000000"},
        )
        self.assertEqual(bad.status_code, 400)

        cognito.resend_confirmation_code.return_value = {
            "CodeDeliveryDetails": {"DeliveryMedium": "EMAIL"}
        }
        resend = self.client.post(
            "/api/auth/resend-confirmation",
            json={"email": "user@example.com"},
        )
        self.assertEqual(resend.status_code, 200)

    @patch("services.parallel_auth_service.local_auth_enabled", return_value=False)
    @patch("services.parallel_auth_service._cognito_email_verified", return_value=False)
    @patch("services.parallel_auth_service._has_verified_mobile_link", return_value=False)
    @patch("services.parallel_auth_service.resolve_canonical_user_id", return_value="11111111-1111-1111-1111-111111111111")
    @patch("services.parallel_auth_service._identity_for_email", return_value={"user_id": "11111111-1111-1111-1111-111111111111"})
    @patch("services.parallel_auth_service._cognito")
    def test_unverified_email_cannot_trigger_password_recovery(
        self, mock_cognito, _ident, _resolve, _has_mob, _email_ver, _local
    ):
        from services.parallel_auth_service import (
            request_password_reset_parallel,
            resolve_email_login_account,
        )

        self.assertIsNone(resolve_email_login_account("unverified@example.com"))
        request_password_reset_parallel("unverified@example.com")
        mock_cognito.return_value.forgot_password.assert_not_called()

    @patch("services.parallel_auth_service.local_auth_enabled", return_value=False)
    @patch("services.parallel_auth_service._cognito_email_verified", return_value=True)
    @patch("services.parallel_auth_service._cognito")
    def test_verified_email_can_trigger_cognito_password_reset(
        self, mock_cognito, _email_ver, _mock_local
    ):
        from services.parallel_auth_service import request_password_reset_parallel

        request_password_reset_parallel("verified@example.com")
        mock_cognito.return_value.forgot_password.assert_called_once()

    @patch("services.parallel_auth_service.local_auth_enabled", return_value=False)
    @patch("routers.auth.batch2_table")
    @patch("routers.auth.get_linked_user_ids", return_value=["11111111-1111-1111-1111-111111111111"])
    @patch("routers.auth.resolve_canonical_user_id", return_value="11111111-1111-1111-1111-111111111111")
    @patch("services.parallel_auth_service.validate_cognito_access_token", return_value="11111111-1111-1111-1111-111111111111")
    @patch("services.parallel_auth_service._cognito")
    def test_website_login_returns_canonical_user_and_session(
        self, mock_cognito, _mock_validate, _mock_resolve, _mock_linked, mock_batch2, _mock_local
    ):
        cognito = MagicMock()
        cognito.initiate_auth.return_value = {
            "AuthenticationResult": {
                "AccessToken": "cognito-access",
                "RefreshToken": "cognito-refresh",
            }
        }
        mock_cognito.return_value = cognito
        mock_batch2.return_value.select.return_value.in_.return_value.execute.return_value = MagicMock(
            data=[{"role": "user"}]
        )

        res = self.client.post(
            "/api/auth/login",
            json={"email": "user@example.com", "password": "Password123!"},
        )
        self.assertEqual(res.status_code, 200)
        body = res.json()
        self.assertEqual(body["user"]["id"], "11111111-1111-1111-1111-111111111111")
        self.assertEqual(body["session"]["access_token"], "cognito-access")
        self.assertEqual(body["roles"], ["user"])

    @patch("services.parallel_auth_service.local_auth_enabled", return_value=False)
    @patch("services.parallel_auth_service.is_local_token", return_value=False)
    @patch("routers.auth.resolve_many_to_canonical_strict", return_value={"11111111-1111-1111-1111-111111111111": "11111111-1111-1111-1111-111111111111"})
    @patch("services.parallel_auth_service.validate_cognito_access_token", return_value="11111111-1111-1111-1111-111111111111")
    @patch("services.parallel_auth_service._cognito")
    def test_refresh_token_cognito_only(
        self, mock_cognito, _mock_validate, _mock_resolve, _mock_is_local, _mock_local
    ):
        cognito = MagicMock()
        cognito.initiate_auth.return_value = {
            "AuthenticationResult": {"AccessToken": "new-access"}
        }
        mock_cognito.return_value = cognito

        res = self.client.post(
            "/api/auth/refresh",
            json={"refresh_token": "old-refresh"},
        )
        self.assertEqual(res.status_code, 200)
        self.assertEqual(res.json()["session"]["access_token"], "new-access")

    @patch("services.parallel_auth_service.local_auth_enabled", return_value=False)
    @patch("services.parallel_auth_service.is_local_token", return_value=False)
    @patch("services.parallel_auth_service.is_cognito_token", return_value=True)
    @patch("services.parallel_auth_service._cognito")
    def test_logout_revokes_cognito_session(
        self, mock_cognito, _is_cog, _is_loc, _mock_local
    ):
        from services.parallel_auth_service import logout_parallel

        cognito = MagicMock()
        mock_cognito.return_value = cognito
        logout_parallel("cognito-access-token")
        cognito.global_sign_out.assert_called_once_with(AccessToken="cognito-access-token")

    @patch("services.parallel_auth_service._profile_email", return_value="user@example.com")
    @patch("services.parallel_auth_service.validate_cognito_access_token", return_value="11111111-1111-1111-1111-111111111111")
    @patch("services.parallel_auth_service.is_cognito_token", return_value=True)
    @patch("services.parallel_auth_service.is_local_token", return_value=False)
    def test_validate_parallel_access_token_cognito_only(
        self, _is_loc, _is_cog, _val_cog, _prof_email
    ):
        from services.parallel_auth_service import validate_parallel_access_token

        res = validate_parallel_access_token("cognito-access-token")
        self.assertEqual(res["provider"], "cognito")
        self.assertEqual(res["user_id"], "11111111-1111-1111-1111-111111111111")

    @patch("routers.auth.local_auth_enabled", return_value=True)
    @patch("routers.auth.create_local_email_user")
    def test_local_auth_signup_preserved(self, mock_create_local, _mock_local):
        mock_create_local.return_value = {
            "user_id": "22222222-2222-2222-2222-222222222222",
            "email": "local@example.com",
            "access_token": "local-access",
            "refresh_token": "local-refresh",
        }
        res = self.client.post(
            "/api/auth/signup",
            json={"email": "local@example.com", "password": "Password123!"},
        )
        self.assertEqual(res.status_code, 201)
        self.assertEqual(res.json()["session"]["access_token"], "local-access")


if __name__ == "__main__":
    unittest.main()
