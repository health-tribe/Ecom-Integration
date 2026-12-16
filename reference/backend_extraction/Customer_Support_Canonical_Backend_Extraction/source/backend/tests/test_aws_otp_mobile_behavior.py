"""Isolated PostgreSQL/Cognito OTP behavior: no live connections."""
import unittest
from unittest.mock import patch
from fastapi import HTTPException
import otp_login_service as otp
from canonical_identity import CanonicalIdentityLookupError
from repositories import profiles
from services import cognito_otp_session

CANON = '22222222-2222-4222-8222-222222222222'
ALIAS = '11111111-1111-4111-8111-111111111111'
MOBILE = '919876543210'

class Cursor:
    def __init__(self, rows=None, owner_active=True, owner_deleted=False, lifecycle_status=None):
        self.rows = rows or []
        self.owner_active = owner_active
        self.owner_deleted = owner_deleted
        self.lifecycle_status = lifecycle_status
        self.query = ''
        self.inserted = []
    def __enter__(self): return self
    def __exit__(self, *args): return False
    def execute(self, q, params=None):
        self.query = ' '.join(str(q).split())
        if self.query.startswith('INSERT'):
            self.inserted.append((self.query, params))
    def fetchall(self):
        if 'FROM public.profiles p' in self.query:
            return self.rows
        return []
    def fetchone(self):
        if 'SELECT is_deactivated' in self.query:
            return (not self.owner_active, self.owner_deleted)
        if 'FROM public.account_lifecycle' in self.query:
            return (self.lifecycle_status,) if self.lifecycle_status else None
        return None

class Connection:
    def __init__(self, **kwargs):
        self.c = Cursor(**kwargs)
        self.commits = 0
        self.rollbacks = 0
    def cursor(self): return self.c
    def commit(self): self.commits += 1
    def rollback(self): self.rollbacks += 1
    def close(self): pass

class VerifiedMobileOwnerTests(unittest.TestCase):
    def test_existing_alias_preserves_canonical_owner(self):
        db = Connection(rows=[(ALIAS, False, CANON, True, False)])
        with patch.object(profiles, '_get_connection', return_value=db):
            result = otp._resolve_or_create_verified_mobile_owner(MOBILE)
        self.assertEqual(result, CANON)
        self.assertEqual(db.commits, 1)
        self.assertEqual(len(db.c.inserted), 0)

    def test_pending_deletion_preserves_same_owner(self):
        db = Connection(rows=[(ALIAS, False, CANON, True, False)], lifecycle_status='deletion_pending')
        with patch.object(profiles, '_get_connection', return_value=db):
            self.assertEqual(otp._resolve_or_create_verified_mobile_owner(MOBILE), CANON)
        self.assertEqual(db.commits, 1)
        self.assertFalse(db.c.inserted)

    def test_processing_and_completed_deletion_block_old_identity(self):
        for status in ('deletion_processing', 'deleted', 'erasure_complete'):
            with self.subTest(status=status):
                db = Connection(rows=[(ALIAS, False, CANON, True, False)], lifecycle_status=status)
                with patch.object(profiles, '_get_connection', return_value=db):
                    with self.assertRaises(CanonicalIdentityLookupError):
                        otp._resolve_or_create_verified_mobile_owner(MOBILE)
                self.assertEqual(db.rollbacks, 1)

    def test_deleted_historical_profile_blocks_old_identity(self):
        db = Connection(rows=[(ALIAS, False, CANON, True, True)])
        with patch.object(profiles, '_get_connection', return_value=db):
            with self.assertRaises(CanonicalIdentityLookupError):
                otp._resolve_or_create_verified_mobile_owner(MOBILE)
        self.assertEqual(db.rollbacks, 1)

    def test_deleted_canonical_profile_blocks_old_identity(self):
        db = Connection(rows=[(ALIAS, False, CANON, True, False)], owner_deleted=True)
        with patch.object(profiles, '_get_connection', return_value=db):
            with self.assertRaises(CanonicalIdentityLookupError):
                otp._resolve_or_create_verified_mobile_owner(MOBILE)
        self.assertEqual(db.rollbacks, 1)

    def test_multiple_canonical_owners_are_blocked(self):
        db = Connection(rows=[(ALIAS, False, CANON, True, False), (CANON, False, ALIAS, True, False)])
        with patch.object(profiles, '_get_connection', return_value=db):
            with self.assertRaises(CanonicalIdentityLookupError):
                otp._resolve_or_create_verified_mobile_owner(MOBILE)
        self.assertEqual(db.rollbacks, 1)

    def test_inactive_owner_is_blocked(self):
        db = Connection(rows=[(ALIAS, False, CANON, False, False)])
        with patch.object(profiles, '_get_connection', return_value=db):
            with self.assertRaises(CanonicalIdentityLookupError):
                otp._resolve_or_create_verified_mobile_owner(MOBILE)
        self.assertEqual(db.rollbacks, 1)

    def test_verified_first_login_creates_profile_and_mapping(self):
        db = Connection()
        with patch.object(profiles, '_get_connection', return_value=db):
            result = otp._resolve_or_create_verified_mobile_owner(MOBILE)
        from uuid import UUID
        self.assertEqual(UUID(result).version, 4)
        self.assertEqual(db.commits, 1)
        self.assertEqual(len(db.c.inserted), 2)

class LoginTests(unittest.IsolatedAsyncioTestCase):
    async def test_login_uses_resolved_canonical_and_cognito(self):
        with (patch.object(otp, '_resolve_or_create_verified_mobile_owner', return_value=CANON),
              patch('services.mobile_cognito_provisioning.ensure_mobile_cognito_principal', return_value='mock-sub'),
              patch.object(cognito_otp_session, 'issue_mobile_otp_session', return_value={
                  'user_id': CANON, 'access_token': 'access', 'refresh_token': 'refresh'} ) as cognito,
              patch.object(otp, '_matching_mobile_profiles', return_value=[]),
              patch.object(otp, '_fetch_roles', return_value=['user'])):
            result = await otp._complete_phone_login(MOBILE)
        self.assertEqual(result['user']['id'], CANON)
        self.assertEqual(cognito.call_args.kwargs['canonical_user_id'], CANON)

    async def test_cognito_failure_never_returns_session(self):
        with (patch.object(otp, '_resolve_or_create_verified_mobile_owner', return_value=CANON),
              patch('services.mobile_cognito_provisioning.ensure_mobile_cognito_principal', return_value='mock-sub'),
              patch.object(cognito_otp_session, 'issue_mobile_otp_session', side_effect=RuntimeError('mock outage'))):
            with self.assertRaises(HTTPException) as cm:
                await otp._complete_phone_login(MOBILE)
        self.assertEqual(cm.exception.status_code, 503)

if __name__ == '__main__':
    unittest.main()
