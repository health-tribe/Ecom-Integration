"""Offline proof-ledger security tests; PostgreSQL contention needs UAT DB."""
import os
import unittest
from unittest.mock import patch
from services.otp_proof_ledger import _digest


class LedgerBoundaryTests(unittest.TestCase):
    def test_key_required(self):
        with patch.dict(os.environ, {'OTP_AUTH_DIGEST_KEY': 'short'}):
            with self.assertRaisesRegex(RuntimeError, 'HMAC key'):
                _digest('phone', '919999999999')

    def test_distinct_mobile_hashes(self):
        with patch.dict(os.environ, {'OTP_AUTH_DIGEST_KEY': 'z' * 40}):
            self.assertNotEqual(_digest('phone', '919999999999'), _digest('phone', '918888888888'))

    def test_purpose_separation(self):
        with patch.dict(os.environ, {'OTP_AUTH_DIGEST_KEY': 'z' * 40}):
            self.assertNotEqual(_digest('phone', '919999999999'), _digest('code', '919999999999'))

    def test_deterministic_hash(self):
        with patch.dict(os.environ, {'OTP_AUTH_DIGEST_KEY': 'z' * 40}):
            self.assertEqual(_digest('phone', '919999999999'), _digest('phone', '919999999999'))


if __name__ == '__main__':
    unittest.main()
