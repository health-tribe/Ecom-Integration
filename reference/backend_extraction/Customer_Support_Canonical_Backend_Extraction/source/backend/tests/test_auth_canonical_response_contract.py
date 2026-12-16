"""Checks application-facing ID contract and absence of OTP provider-body logging."""
from pathlib import Path
import unittest
ROOT = Path(__file__).resolve().parents[1]

class AuthIdentityContractTests(unittest.TestCase):
    def test_otp_application_user_id_is_canonical(self):
        code = (ROOT / 'otp_login_service.py').read_text()
        self.assertIn('"id": canonical_user_id', code)
        self.assertNotIn('"auth_user_id": user_id,', code)

    def test_refresh_application_user_id_is_resolved(self):
        code = (ROOT / 'routers/auth.py').read_text()
        self.assertIn('raw_user_id = result.get("user_id")', code)
        self.assertIn('resolve_many_to_canonical_strict([raw_user_id])[raw_user_id]', code)

    def test_otp_verification_never_logs_provider_response(self):
        code = (ROOT / 'otp_login_service.py').read_text()
        self.assertNotIn('MSG91 OTP verify result mobile_suffix=', code)

if __name__ == '__main__':
    unittest.main()
