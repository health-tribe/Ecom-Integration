"""Executable canonical login behavioral regressions; no live DB or AWS access.

Copy into backend/tests/ and run with unittest discovery.
"""
import unittest
from unittest.mock import AsyncMock, patch

from fastapi import HTTPException
import canonical_identity as identity
import otp_login_service as otp
from services import cognito_otp_session

AUTH = '11111111-1111-4111-8111-111111111111'
CANONICAL = '22222222-2222-4222-8222-222222222222'
MOBILE = '919876543210'


class FakeCursor:
    def __init__(self, existing=None, profile=True):
        self.existing = existing
        self.profile = profile
        self.last = ''
        self.inserted = False
    def __enter__(self): return self
    def __exit__(self, *args): return False
    def execute(self, query, params=None):
        self.last = str(query)
        if 'INSERT INTO public.user_identity_links' in self.last:
            self.inserted = True
    def fetchone(self):
        if 'SELECT canonical_user_id, is_active' in self.last:
            if self.existing is not None:
                return self.existing
            return (AUTH, True) if self.inserted else None
        if 'SELECT 1 FROM public.profiles' in self.last:
            return (1,) if self.profile else None
        return (1,)


class FakeConnection:
    def __init__(self, **kwargs):
        self.cur = FakeCursor(**kwargs)
        self.commits = 0
        self.rollbacks = 0
        self.closed = False
        self.autocommit = True
    def cursor(self): return self.cur
    def commit(self): self.commits += 1
    def rollback(self): self.rollbacks += 1
    def close(self): self.closed = True


class ProvisioningBehaviorTests(unittest.TestCase):
    def test_new_verified_principal_gets_self_mapping(self):
        db = FakeConnection()
        with patch.object(identity, '_get_connection', return_value=db):
            self.assertEqual(identity.ensure_canonical_login_identity(AUTH), AUTH)
        self.assertTrue(db.cur.inserted)
        self.assertEqual(db.commits, 1)
        self.assertEqual(db.rollbacks, 0)

    def test_existing_alias_keeps_canonical(self):
        db = FakeConnection(existing=(CANONICAL, True))
        with patch.object(identity, '_get_connection', return_value=db):
            self.assertEqual(identity.ensure_canonical_login_identity(AUTH), CANONICAL)
        self.assertFalse(db.cur.inserted)
        self.assertEqual(db.commits, 1)

    def test_inactive_identity_is_rejected_without_insertion(self):
        db = FakeConnection(existing=(CANONICAL, False))
        with patch.object(identity, '_get_connection', return_value=db):
            with self.assertRaises(identity.CanonicalIdentityLookupError):
                identity.ensure_canonical_login_identity(AUTH)
        self.assertFalse(db.cur.inserted)
        self.assertEqual(db.rollbacks, 1)

    def test_missing_profile_cannot_be_provisioned(self):
        db = FakeConnection(profile=False)
        with patch.object(identity, '_get_connection', return_value=db):
            with self.assertRaises(identity.CanonicalIdentityLookupError):
                identity.ensure_canonical_login_identity(AUTH)
        self.assertFalse(db.cur.inserted)
        self.assertEqual(db.rollbacks, 1)


class MobileLoginBehaviorTests(unittest.IsolatedAsyncioTestCase):
    """Mobile OTP principal selection and Cognito session behavior."""

    async def _login(self, owner):
        session = {'user_id': owner, 'access_token': 'fixture-access', 'refresh_token': 'fixture-refresh'}
        with (
            patch.object(otp, '_resolve_or_create_verified_mobile_owner', return_value=owner) as resolve,
            patch('services.mobile_cognito_provisioning.ensure_mobile_cognito_principal', return_value='mock-sub'),
              patch.object(cognito_otp_session, 'issue_mobile_otp_session', return_value=session) as cognito,
            patch.object(otp, '_matching_mobile_profiles', return_value=[]),
            patch.object(otp, '_fetch_roles', return_value=['user']),
        ):
            response = await otp._complete_phone_login(MOBILE)
        return response, resolve, cognito

    async def test_existing_alias_returns_canonical_public_id(self):
        response, resolve, cognito = await self._login(CANONICAL)
        self.assertEqual(response['user']['id'], CANONICAL)
        self.assertEqual(response['profile']['id'], CANONICAL)
        self.assertNotIn('auth_user_id', response['user'])
        resolve.assert_called_once()
        self.assertEqual(cognito.call_args.kwargs['canonical_user_id'], CANONICAL)

    async def test_first_mobile_login_provisions_before_cognito_session(self):
        """Verified phone ownership precedes Cognito session issuance."""
        order = []
        def resolve(mobile):
            order.append('owner')
            return AUTH
        def cognito(**kwargs):
            order.append('cognito')
            self.assertEqual(kwargs['canonical_user_id'], AUTH)
            return {'user_id': AUTH, 'access_token': 'fixture-access', 'refresh_token': 'fixture-refresh'}
        with (
            patch.object(otp, '_resolve_or_create_verified_mobile_owner', side_effect=resolve),
            patch('services.mobile_cognito_provisioning.ensure_mobile_cognito_principal', return_value='mock-sub'),
              patch.object(cognito_otp_session, 'issue_mobile_otp_session', side_effect=cognito),
            patch.object(otp, '_matching_mobile_profiles', return_value=[]),
            patch.object(otp, '_fetch_roles', return_value=['user']),
        ):
            response = await otp._complete_phone_login(MOBILE)
        self.assertEqual(order, ['owner', 'cognito'])
        self.assertEqual(response['user']['id'], AUTH)



if __name__ == '__main__':
    unittest.main()
