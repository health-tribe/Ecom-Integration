"""Offline regression tests for GET /api/users/{user_id}/following status hydration."""
import asyncio
import base64
import json
import os
import unittest
from types import SimpleNamespace
from unittest.mock import AsyncMock, MagicMock, patch


def _b64(value):
    return base64.urlsafe_b64encode(json.dumps(value).encode()).decode().rstrip('=')

os.environ.setdefault('SUPABASE_URL', 'https://example.supabase.co')
os.environ.setdefault('SUPABASE_KEY', '.'.join((
    _b64({'alg': 'HS256', 'typ': 'JWT'}),
    _b64({'role': 'anon', 'iss': 'local-test'}),
    'dGVzdA',
)))

from routers import users as module  # noqa: E402

VIEWER = '11111111-1111-4111-8111-111111111111'
VIEWER_ALIAS = '33333333-3333-4333-8333-333333333333'
ACCEPTED = '22222222-2222-4222-8222-222222222222'
PENDING = '44444444-4444-4444-8444-444444444444'
STALE = '55555555-5555-4555-8555-555555555555'


class Query:
    def __init__(self, rows=None, fail=False):
        self.rows = rows or []
        self.fail = fail
        self.calls = []

    def select(self, *a, **kw):
        self.calls.append(('select', a))
        return self

    def in_(self, *a, **kw):
        self.calls.append(('in_', a))
        return self

    def eq(self, *a, **kw):
        self.calls.append(('eq', a))
        return self

    def execute(self):
        if self.fail:
            raise RuntimeError('simulated database read failure')
        return SimpleNamespace(data=list(self.rows))


class FollowingStatusEndpointTests(unittest.TestCase):
    def setUp(self):
        self.cache = object()
        self.request = SimpleNamespace(app=SimpleNamespace(state=SimpleNamespace(ht_cache=self.cache)))
        self.relationships = Query([])
        self.legacy = Query([])
        self.profiles = Query([{'id': uid, 'full_name': uid, 'avatar_url': None}
                               for uid in (ACCEPTED, PENDING, STALE)])
        self.cached_ids = {ACCEPTED, PENDING}
        self.db = MagicMock(side_effect=lambda name: {
            'user_relationships': self.relationships,
            'user_follows': self.legacy,
        }[name])
        self.patches = [
            patch(
                'repositories.moderation.get_blocked_candidate_ids',
                return_value=set(),
            ),
            patch.object(module, '_canonical_social_user_id', side_effect=lambda uid: str(uid)),
            # This endpoint normalizes Valkey IDs through PostgreSQL. In this
            # offline test, mock the verified mapping rather than a live DB.
            patch.object(module, 'resolve_many_to_canonical_strict',
                         side_effect=lambda ids: {str(uid): str(uid) for uid in ids}),
            patch.object(module, '_linked_social_user_ids', side_effect=lambda uid: [VIEWER, VIEWER_ALIAS]),
            patch.object(module, 'social_graph_table', self.db),
            patch.object(module, 'profile_table', return_value=self.profiles),
            patch.object(module, 'social_graph_cache_enabled', return_value=True),
            patch.object(module, 'read_graph_set', new=AsyncMock(side_effect=lambda *args, **kw: set(self.cached_ids))),
        ]
        for p in self.patches:
            p.start()
            self.addCleanup(p.stop)

    def call_api(self):
        return asyncio.run(module.get_following(self.request, VIEWER, {'id': VIEWER}))

    def test_accepted_and_pending_have_correct_status(self):
        self.relationships.rows = [
            {'follower_id': VIEWER, 'following_id': ACCEPTED, 'status': 'ACCEPTED'},
            {'follower_id': VIEWER, 'following_id': PENDING, 'status': 'PENDING'},
        ]
        result = self.call_api()
        by_id = {entry['id']: entry for entry in result['following']}
        self.assertEqual(set(by_id), {ACCEPTED, PENDING})
        self.assertEqual(by_id[ACCEPTED]['status'], 'ACCEPTED')
        self.assertTrue(by_id[ACCEPTED]['is_following'])
        self.assertEqual(by_id[PENDING]['status'], 'PENDING')
        self.assertEqual(by_id[PENDING]['follow_status'], 'PENDING')
        self.assertFalse(by_id[PENDING]['is_following'])

    def test_canonical_pending_wins_over_alias_accepted(self):
        self.cached_ids = {PENDING}
        self.relationships.rows = [
            {'follower_id': VIEWER_ALIAS, 'following_id': PENDING, 'status': 'ACCEPTED'},
            {'follower_id': VIEWER, 'following_id': PENDING, 'status': 'PENDING'},
        ]
        result = self.call_api()
        self.assertEqual(result['following'][0]['status'], 'PENDING')

    def test_canonical_declined_overrides_alias_accepted(self):
        self.cached_ids = {PENDING}
        self.relationships.rows = [
            {'follower_id': VIEWER_ALIAS, 'following_id': PENDING, 'status': 'ACCEPTED'},
            {'follower_id': VIEWER, 'following_id': PENDING, 'status': 'DECLINED'},
        ]
        result = self.call_api()
        self.assertEqual(result['following'], [])
        self.assertEqual(result['count'], 0)

    def test_canonical_blocked_overrides_alias_accepted(self):
        self.cached_ids = {PENDING}
        self.relationships.rows = [
            {'follower_id': VIEWER_ALIAS, 'following_id': PENDING, 'status': 'ACCEPTED'},
            {'follower_id': VIEWER, 'following_id': PENDING, 'status': 'BLOCKED'},
        ]
        result = self.call_api()
        self.assertEqual(result['following'], [])
        self.assertEqual(result['count'], 0)

    def test_legacy_accepted_row(self):
        self.cached_ids = {ACCEPTED}
        self.legacy.rows = [{'following_id': ACCEPTED}]
        result = self.call_api()
        self.assertEqual(result['following'][0]['status'], 'ACCEPTED')

    def test_stale_cached_ids_are_filtered(self):
        self.cached_ids = {ACCEPTED, STALE}
        self.relationships.rows = [{'follower_id': VIEWER, 'following_id': ACCEPTED, 'status': 'ACCEPTED'}]
        result = self.call_api()
        self.assertEqual([entry['id'] for entry in result['following']], [ACCEPTED])
        self.assertEqual(result['count'], 1)

    def test_deleted_and_deactivated_profiles_are_excluded(self):
        self.cached_ids = {ACCEPTED, PENDING, STALE}
        self.relationships.rows = [
            {"follower_id": VIEWER, "following_id": ACCEPTED, "status": "ACCEPTED"},
            {"follower_id": VIEWER, "following_id": PENDING, "status": "PENDING"},
            {"follower_id": VIEWER, "following_id": STALE, "status": "ACCEPTED"},
        ]
        self.profiles.rows = [
            {"id": ACCEPTED, "full_name": "Active", "is_deleted": False, "is_deactivated": False},
            {"id": PENDING, "full_name": "Deleted", "is_deleted": True},
            {"id": STALE, "full_name": "Deactivated", "is_deactivated": True},
        ]
        result = self.call_api()
        self.assertEqual([row["id"] for row in result["following"]], [ACCEPTED])
        self.assertEqual(result["count"], 1)
        self.assertEqual(result["following"][0]["status"], "ACCEPTED")
        selected = [call[1][0] for call in self.profiles.calls if call[0] == "select"]
        self.assertTrue(selected)
        self.assertNotIn("email", selected[0])
        self.assertNotIn("mobile_no", selected[0])

    def test_relationship_db_failure_raises_503(self):
        self.relationships.fail = True
        from fastapi import HTTPException
        with self.assertRaises(HTTPException) as cm:
            self.call_api()
        self.assertEqual(cm.exception.status_code, 503)

    def test_legacy_db_failure_raises_503(self):
        self.relationships.rows = [{'follower_id': VIEWER, 'following_id': ACCEPTED, 'status': 'ACCEPTED'}]
        self.legacy.fail = True
        from fastapi import HTTPException
        with self.assertRaises(HTTPException) as cm:
            self.call_api()
        self.assertEqual(cm.exception.status_code, 503)


if __name__ == '__main__':
    unittest.main()
