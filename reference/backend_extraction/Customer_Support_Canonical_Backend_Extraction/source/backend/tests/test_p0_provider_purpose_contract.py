import unittest
from unittest.mock import Mock, patch
from services.msg91_otp_response import confirmed_success
from services import otp_proof_ledger as ledger


class ProviderContractTests(unittest.TestCase):
    def test_explicit_success(self):
        self.assertTrue(confirmed_success({'status_code': 200, 'response': {'type': 'success'}}))

    def test_fail_closed(self):
        for response in ({}, {'status_code': 201, 'response': {'type': 'success'}},
                         {'status_code': 200, 'response': 'success'},
                         {'status_code': 200, 'response': {}},
                         {'status_code': 200, 'response': {'type': 'error'}},
                         {'status_code': 200, 'response': {'type': 'success', 'error': 'invalid'}}):
            with self.subTest(response=response):
                self.assertFalse(confirmed_success(response))

    def test_unknown_purpose_rejected_before_db(self):
        with patch.object(ledger, '_db', side_effect=AssertionError('DB called')):
            with self.assertRaises(ValueError):
                ledger.begin_send('919999999999', purpose='unknown')
            with self.assertRaises(ValueError):
                ledger.claim_verify('919999999999', '123456', purpose='unknown')


if __name__ == '__main__':
    unittest.main()
