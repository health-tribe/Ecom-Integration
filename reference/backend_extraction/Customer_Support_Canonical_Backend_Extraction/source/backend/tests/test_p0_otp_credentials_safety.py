"""Safety boundaries pending complete custom-auth release (AWS calls mocked)."""
import unittest
from unittest.mock import MagicMock, patch

import services.parallel_auth_service as pas
from services.cognito_otp_session import issue_mobile_otp_session


class CredentialSafetyTests(unittest.TestCase):
    def test_existing_owner_never_creates_or_sets_password(self):
        client = MagicMock()
        with patch.object(pas, "_identity_for_user", return_value={"provider_user_id": "existing-sub"}), \
             patch.object(pas, "_cognito", return_value=client):
            with self.assertRaisesRegex(RuntimeError, "explicit authentication"):
                pas._ensure_cognito_user(email="known@example.test", password="never-use", user_id="22222222-2222-4222-8222-222222222222")
        client.admin_set_user_password.assert_not_called()
        client.admin_create_user.assert_not_called()

    def test_existing_cognito_email_must_not_be_reprovisioned(self):
        client = MagicMock()
        with patch.object(pas, "_identity_for_user", return_value=None), \
             patch.object(pas, "_cognito", return_value=client):
            with self.assertRaisesRegex(RuntimeError, "explicit authentication"):
                pas._ensure_cognito_user(email="known@example.test", password="never-use", user_id="22222222-2222-4222-8222-222222222222")
        client.admin_set_user_password.assert_not_called()
        client.admin_create_user.assert_not_called()

    def test_missing_custom_auth_fails_closed(self):
        with self.assertRaisesRegex(RuntimeError, "OTP CUSTOM_AUTH rollout disabled"):
            issue_mobile_otp_session(canonical_user_id="fixture", mobile_no="fixture")


if __name__ == "__main__":
    unittest.main()
