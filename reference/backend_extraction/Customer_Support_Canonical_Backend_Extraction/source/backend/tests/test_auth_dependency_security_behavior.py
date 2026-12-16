"""Isolated behavioral tests for auth_deps.py; no AWS/Supabase/PostgreSQL access.

Copy to tests/test_auth_dependency_security_behavior.py and run:
 python -m unittest discover -s tests -p 'test_auth_dependency_security_behavior.py' -v

These tests verify mandatory canonical resolution and reject header impersonation. They document security
requirements, not permission to alter deployment flags or clear credentials.
"""
import asyncio
import importlib.util
import os
from pathlib import Path
import sys
import types
import unittest
from unittest.mock import patch
import jwt  # Preload PyO3 cryptography extension once before patch.dict(sys.modules)
from fastapi import HTTPException


class AuthDependencySecurityTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(__file__).resolve().parents[1]
        self.assertTrue((self.root / 'auth_deps.py').is_file())
        fake_database = types.ModuleType('database')
        fake_database.create_transient_client = lambda: None
        fake_repo = types.ModuleType('repositories')
        fake_repo.__path__ = []
        fake_profiles = types.ModuleType('repositories.profiles')
        fake_profiles.profile_table = lambda: None
        fake_profiles._get_connection = lambda: None
        fake_lifecycle = types.ModuleType('repositories.account_lifecycle')
        fake_lifecycle.get_lifecycle = lambda user_id: {'status': 'active'}
        fake_lifecycle.get_active_deletion_request = lambda user_id: None
        fake_lifecycle.ensure_lifecycle = lambda user_id: {'status': 'active'}
        fake_cognito = types.ModuleType('cognito_auth')
        fake_cognito.CognitoAuthError = type('CognitoAuthError', (Exception,), {})
        fake_cognito.cognito_configured = lambda: True
        fake_cognito.is_cognito_token = lambda token: token == 'cognito-token'
        fake_cognito.validate_cognito_access_token = lambda token: 'mapped-owner'
        fake_identity = types.ModuleType('canonical_identity')
        fake_identity.resolve_many_to_canonical_strict = lambda ids: {v: v for v in ids}
        self.modules = patch.dict(sys.modules, {
            'database': fake_database,
            'repositories': fake_repo,
            'repositories.profiles': fake_profiles,
            'repositories.account_lifecycle': fake_lifecycle,
            'cognito_auth': fake_cognito,
            'canonical_identity': fake_identity,
        })
        self.modules.start()
        self.addCleanup(self.modules.stop)
        spec = importlib.util.spec_from_file_location('_isolated_auth_deps_behavior', self.root / 'auth_deps.py')
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        self.auth = module

    def test_missing_bearer_cannot_authenticate_using_x_user_id(self):
        with patch.dict(os.environ, {'ALLOW_X_USER_ID_FALLBACK': 'true'}):
            with self.assertRaises(HTTPException) as error:
                asyncio.run(self.auth.get_current_user(authorization=None, x_user_id='existing-profile-id'))
        self.assertEqual(error.exception.status_code, 401)

    def test_invalid_cognito_token_cannot_authenticate_using_x_user_id(self):
        with patch.dict(os.environ, {'ALLOW_X_USER_ID_FALLBACK': 'true'}), patch.object(self.auth, 'validate_cognito_access_token', side_effect=self.auth.CognitoAuthError('invalid')):
            with self.assertRaises(HTTPException) as error:
                asyncio.run(self.auth.get_current_user(authorization='Bearer cognito-token', x_user_id='existing-profile-id'))
        self.assertEqual(error.exception.status_code, 401)

    def test_canonical_lookup_failure_cannot_return_unresolved_uuid(self):
        with patch.dict(os.environ, {'ENABLE_CANONICAL_USER_RESOLUTION': 'true'}), patch.object(self.auth, 'resolve_many_to_canonical_strict', side_effect=RuntimeError('database unavailable')):
            with self.assertRaises(Exception):
                self.auth._resolve_application_user_id('historic-alias-id')

    def test_valid_cognito_token_resolves_mapped_owner(self):
        with patch.dict(os.environ, {'ENABLE_CANONICAL_USER_RESOLUTION': 'true', 'ALLOW_X_USER_ID_FALLBACK': 'false'}), patch.object(self.auth, 'resolve_many_to_canonical_strict', return_value={'mapped-owner': 'canonical-owner'}):
            result = asyncio.run(self.auth.get_current_user(authorization='Bearer cognito-token', x_user_id=None))
        self.assertEqual(result, 'canonical-owner')


if __name__ == '__main__':
    unittest.main()
