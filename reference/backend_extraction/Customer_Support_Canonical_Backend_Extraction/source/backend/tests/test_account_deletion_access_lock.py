"""Account deletion authorization regression tests."""

import importlib.util
from pathlib import Path
import sys
import types
import unittest
from unittest.mock import patch

from fastapi import HTTPException


class AccountDeletionAccessTests(unittest.TestCase):
    def setUp(self):
        fake_repo = types.ModuleType("repositories")
        fake_repo.__path__ = []
        fake_profiles = types.ModuleType("repositories.profiles")
        fake_profiles.profile_table = lambda: None
        fake_lifecycle = types.ModuleType("repositories.account_lifecycle")
        fake_lifecycle.get_lifecycle = lambda uid: {"status": "active"}
        fake_lifecycle.get_active_deletion_request = lambda uid: None
        fake_lifecycle.ensure_lifecycle = lambda uid: {"status": "active"}

        fake_cognito = types.ModuleType("cognito_auth")
        fake_cognito.CognitoAuthError = type("CognitoAuthError", (Exception,), {})
        fake_cognito.cognito_configured = lambda: True
        fake_cognito.is_cognito_token = lambda token: True
        fake_cognito.validate_cognito_access_token = lambda token: "subject"

        fake_local_auth = types.ModuleType("local_auth")
        fake_local_auth.LocalAuthError = type("LocalAuthError", (Exception,), {})
        fake_local_auth.is_local_token = lambda token: False
        fake_local_auth.validate_local_token = lambda token: "subject"

        fake_identity = types.ModuleType("canonical_identity")
        fake_identity.resolve_many_to_canonical_strict = (
            lambda ids: {x: "canonical-owner" for x in ids}
        )

        self.modules = patch.dict(sys.modules, {
            "repositories": fake_repo,
            "repositories.profiles": fake_profiles,
            "repositories.account_lifecycle": fake_lifecycle,
            "cognito_auth": fake_cognito,
            "local_auth": fake_local_auth,
            "canonical_identity": fake_identity,
        })
        self.modules.start()
        self.addCleanup(self.modules.stop)

        path = Path(__file__).resolve().parents[1] / "auth_deps.py"
        spec = importlib.util.spec_from_file_location(
            "_deletion_lock_auth_deps", path
        )
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        self.auth = module
        self.lifecycle = fake_lifecycle

    def test_active_account_allowed(self):
        self.assertEqual(
            self.auth._enforce_account_access("canonical-owner"),
            "canonical-owner",
        )

    def test_deletion_pending_account_blocked(self):
        self.lifecycle.get_lifecycle = lambda uid: {
            "status": "deletion_pending"
        }
        with self.assertRaises(HTTPException) as error:
            self.auth._enforce_account_access("canonical-owner")
        self.assertEqual(error.exception.status_code, 403)
        self.assertEqual(
            error.exception.detail["code"], "ACCOUNT_DELETION_PENDING"
        )
        self.assertEqual(
            error.exception.detail["account_status"], "deletion_pending"
        )

    def test_deactivated_account_blocked(self):
        self.lifecycle.get_lifecycle = lambda uid: {
            "status": "deactivated"
        }
        with self.assertRaises(HTTPException) as error:
            self.auth._enforce_account_access("canonical-owner")
        self.assertEqual(error.exception.status_code, 403)

    def test_database_failure_fails_closed(self):
        def unavailable(uid):
            raise RuntimeError("database unavailable")

        self.lifecycle.get_lifecycle = unavailable

        with self.assertRaises(HTTPException) as error:
            self.auth._enforce_account_access("canonical-owner")
        self.assertEqual(error.exception.status_code, 503)


    def test_missing_lifecycle_pending_deletion_blocked(self):
        self.lifecycle.get_lifecycle = lambda uid: None
        self.lifecycle.get_active_deletion_request = lambda uid: {
            "status": "pending",
        }
        with self.assertRaises(HTTPException) as error:
            self.auth._enforce_account_access("canonical-owner")
        self.assertEqual(error.exception.status_code, 403)
        self.assertEqual(
            error.exception.detail["account_status"], "deletion_pending"
        )

    def test_missing_lifecycle_lookup_failure_fails_closed(self):
        self.lifecycle.get_lifecycle = lambda uid: None

        def unavailable(uid):
            raise RuntimeError("database unavailable")

        self.lifecycle.get_active_deletion_request = unavailable
        with self.assertRaises(HTTPException) as error:
            self.auth._enforce_account_access("canonical-owner")
        self.assertEqual(error.exception.status_code, 503)

    def test_missing_lifecycle_initialization_failure_fails_closed(self):
        self.lifecycle.get_lifecycle = lambda uid: None

        def unavailable(uid):
            raise RuntimeError("database unavailable")

        self.lifecycle.ensure_lifecycle = unavailable
        with self.assertRaises(HTTPException) as error:
            self.auth._enforce_account_access("canonical-owner")
        self.assertEqual(error.exception.status_code, 503)

    def test_missing_lifecycle_current_behavior(self):
        self.lifecycle.get_lifecycle = lambda uid: None
        self.assertEqual(
            self.auth._enforce_account_access("canonical-owner"),
            "canonical-owner",
        )


if __name__ == "__main__":
    unittest.main()
