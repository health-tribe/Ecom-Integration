import unittest
from unittest.mock import patch

import services.cognito_auth as cognito_auth


class TestCognitoMobileFirstResolution(unittest.TestCase):

    def test_historical_subject_resolves_to_mobile_canonical(self):
        historical = "cd6f9939-f50b-4da4-89b8-72a1a0d8d2d5"
        canonical = "9c93502e-9f10-4ef0-8c9e-7c698dd835c2"

        claims = {
            "sub": "test-cognito-sub",
            "token_use": "access",
            "client_id": "uat-client",
        }

        with (
            patch.object(cognito_auth, "cognito_configured", return_value=True),
            patch.object(cognito_auth, "_client_id", return_value="uat-client"),
            patch.object(cognito_auth, "_issuer", return_value="uat-issuer"),
            patch.object(cognito_auth, "_jwks_url", return_value="https://example.com/jwks"),
            patch.object(cognito_auth, "PyJWKClient") as jwks,
            patch.object(cognito_auth.jwt, "decode", return_value=claims),
            patch.object(cognito_auth, "_mapped_user_id", return_value=historical),
            patch("canonical_identity.ensure_canonical_login_identity",
                  return_value=canonical) as resolver,
        ):
            jwks.return_value.get_signing_key_from_jwt.return_value.key = "test-key"

            result = cognito_auth.validate_cognito_access_token("test-token")

        self.assertEqual(result, canonical)
        resolver.assert_called_once_with(historical)

    def test_canonical_resolution_failure_rejects_login(self):
        with (
            patch.object(cognito_auth, "cognito_configured", return_value=True),
            patch.object(cognito_auth, "_client_id", return_value="uat-client"),
            patch.object(cognito_auth, "_issuer", return_value="uat-issuer"),
            patch.object(cognito_auth, "_jwks_url", return_value="https://example.com/jwks"),
            patch.object(cognito_auth, "PyJWKClient") as jwks,
            patch.object(
                cognito_auth.jwt,
                "decode",
                return_value={
                    "sub": "test-cognito-sub",
                    "token_use": "access",
                    "client_id": "uat-client",
                },
            ),
            patch.object(cognito_auth, "_mapped_user_id", return_value="historical-id"),
            patch(
                "canonical_identity.ensure_canonical_login_identity",
                side_effect=RuntimeError("Database unavailable"),
            ),
        ):
            jwks.return_value.get_signing_key_from_jwt.return_value.key = "test-key"

            with self.assertRaises(cognito_auth.CognitoAuthError):
                cognito_auth.validate_cognito_access_token("test-token")


if __name__ == "__main__":
    unittest.main()
