"""Offline tests: do not contact RDS, Cognito, or MSG91."""
import os
import unittest
from unittest.mock import patch
from services.cognito_otp_session import issue_mobile_otp_session, OTPAuthUnavailable


class SessionGateTests(unittest.TestCase):
    def test_disabled_even_with_attested_attempt(self):
        with patch.dict(os.environ, {'OTP_AUTH_MODE': 'disabled'}):
            with self.assertRaises(OTPAuthUnavailable):
                issue_mobile_otp_session(canonical_user_id='a' * 36,
                                         mobile_no='9999999999', verified_attempt_id='b' * 36)

    def test_no_otp_attempt_never_issues_session(self):
        with patch.dict(os.environ, {'OTP_AUTH_MODE': 'custom_auth'}):
            with self.assertRaisesRegex(OTPAuthUnavailable, 'Verified OTP attempt required'):
                issue_mobile_otp_session(canonical_user_id='a' * 36,
                                         mobile_no='9999999999')

    def test_invalid_attempt_id_is_denied_before_dependencies(self):
        with patch.dict(os.environ, {'OTP_AUTH_MODE': 'custom_auth'}):
            with self.assertRaisesRegex(OTPAuthUnavailable, 'Invalid OTP proof identifier'):
                issue_mobile_otp_session(canonical_user_id='a' * 36,
                                         mobile_no='9999999999', verified_attempt_id='client-data')


if __name__ == '__main__':
    unittest.main()
