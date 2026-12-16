import inspect
import unittest
from unittest.mock import patch

import otp_login_service as otp
from canonical_identity import CanonicalIdentityLookupError
from repositories import profiles
from test_aws_otp_mobile_behavior import Connection, MOBILE


class OTPTransactionSafetyTests(unittest.TestCase):

    def test_profile_insert_failure_rolls_back(self):
        db = Connection()
        original = db.c.execute

        def execute(query, params=None):
            if "INSERT INTO public.profiles" in str(query):
                raise RuntimeError("simulated profile insert failure")
            return original(query, params)

        db.c.execute = execute

        with patch.object(
            profiles, "_get_connection", return_value=db
        ):
            with self.assertRaises(CanonicalIdentityLookupError):
                otp._resolve_or_create_verified_mobile_owner(MOBILE)

        self.assertEqual(db.commits, 0)
        self.assertEqual(db.rollbacks, 1)

    def test_identity_mapping_insert_failure_rolls_back(self):
        db = Connection()
        original = db.c.execute

        def execute(query, params=None):
            if "INSERT INTO public.user_identity_links" in str(query):
                raise RuntimeError("simulated mapping insert failure")
            return original(query, params)

        db.c.execute = execute

        with patch.object(
            profiles, "_get_connection", return_value=db
        ):
            with self.assertRaises(CanonicalIdentityLookupError):
                otp._resolve_or_create_verified_mobile_owner(MOBILE)

        self.assertEqual(db.commits, 0)
        self.assertEqual(db.rollbacks, 1)

    def test_mobile_registration_has_transaction_lock(self):
        source = inspect.getsource(
            otp._resolve_or_create_verified_mobile_owner
        )
        self.assertIn("pg_advisory_xact_lock", source)
        self.assertIn("FOR UPDATE", source)
        self.assertIn("conn.commit()", source)
        self.assertIn("conn.rollback()", source)

    def test_deleted_accounts_are_explicitly_checked(self):
        source = inspect.getsource(
            otp._resolve_or_create_verified_mobile_owner
        )
        self.assertIn(
            "is_deleted", source,
            "OTP provisioning must explicitly distinguish completed deletion"
        )


if __name__ == "__main__":
    unittest.main()
