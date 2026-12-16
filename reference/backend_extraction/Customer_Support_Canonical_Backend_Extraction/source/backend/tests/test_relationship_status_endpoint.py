"""Isolated endpoint tests: never use live database or Valkey credentials."""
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
TARGET = '22222222-2222-4222-8222-222222222222'
VIEWER_OLD = '33333333-3333-4333-8333-333333333333'
TARGET_OLD = '44444444-4444-4444-8444-444444444444'


def response(rows):
    return SimpleNamespace(data=rows)


class Query:
    def __init__(self, rows):
        self.rows = rows
        self.select_calls = 0
        self.upsert_calls = 0
        self.fail_upsert = False

    def select(self, *args, **kwargs):
        self.select_calls += 1
        return self

    def in_(self, *args, **kwargs):
        return self

    def eq(self, *args, **kwargs):
        return self

    def upsert(self, *args, **kwargs):
        self.upsert_calls += 1
        if self.fail_upsert:
            raise RuntimeError('simulated database write failure')
        return self

    def execute(self):
        return response(self.rows)


class RelationshipEndpointTests(unittest.TestCase):
    def setUp(self):
        self.request = SimpleNamespace(app=SimpleNamespace(state=SimpleNamespace(ht_cache=object())))
        self.rel = Query([])
        self.legacy = Query([])
        self.cached = AsyncMock(return_value=None)
        self.store = AsyncMock()
        self.graph_table = MagicMock(side_effect=lambda name: {'user_relationships': self.rel, 'user_follows': self.legacy}[name])
        self.block_lookup = patch(
            'repositories.moderation.check_block_exists',
            return_value=False,
        )
        self.patches = [
            self.block_lookup,
            patch.object(module, '_fetch_profile_from_db', return_value=response([{'id': TARGET}])),
            patch.object(module, 'map_profile_from_db', return_value={'id': TARGET}),
            patch.object(module, '_compute_user_follow_counts', return_value=(2, 3)),
            patch.object(module, '_canonical_social_user_id', side_effect=lambda value: str(value)),
            patch.object(module, '_linked_social_user_ids', side_effect=lambda value: [str(value), VIEWER_OLD] if value == VIEWER else [str(value), TARGET_OLD]),
            patch.object(module, 'get_cached_relationship_status', self.cached),
            patch.object(module, 'cache_relationship_status', self.store),
            patch.object(module, 'social_graph_table', self.graph_table),
        ]
        for p in self.patches:
            p.start()
            self.addCleanup(p.stop)

    def call_profile(self):
        return asyncio.run(module.get_user_profile_by_id(TARGET, self.request, {'id': VIEWER}))

    def test_cache_hit_does_not_query_relationship_tables(self):
        self.cached.return_value = 'ACCEPTED'
        result = self.call_profile()
        self.assertEqual(result['follow_status'], 'ACCEPTED')
        self.assertTrue(result['is_following'])
        self.graph_table.assert_not_called()
        self.store.assert_not_awaited()

    def test_cache_miss_queries_db_and_writes_status(self):
        self.rel.rows = [{'follower_id': VIEWER, 'following_id': TARGET, 'status': 'PENDING'}]
        result = self.call_profile()
        self.assertEqual(result['follow_status'], 'PENDING')
        self.assertFalse(result['is_following'])
        self.store.assert_awaited_once_with(self.request.app.state.ht_cache, VIEWER, TARGET, 'PENDING')
        self.assertEqual(self.legacy.select_calls, 0)

    def test_canonical_pending_wins_over_alias_accepted(self):
        self.rel.rows = [
            {'follower_id': VIEWER_OLD, 'following_id': TARGET, 'status': 'ACCEPTED'},
            {'follower_id': VIEWER, 'following_id': TARGET, 'status': 'PENDING'},
        ]
        self.assertEqual(self.call_profile()['follow_status'], 'PENDING')

    def test_legacy_accepted_fallback(self):
        self.legacy.rows = [{'created_at': '2026-01-01'}]
        result = self.call_profile()
        self.assertEqual(result['follow_status'], 'ACCEPTED')
        self.assertTrue(result['is_following'])
        self.store.assert_awaited_once()

    def test_no_relationship_returns_none_status(self):
        result = self.call_profile()
        self.assertEqual(result['follow_status'], 'NONE')
        self.assertFalse(result['is_following'])

    def test_db_read_exception_returns_none_without_caching(self):
        self.graph_table.side_effect = RuntimeError('simulated database outage')
        result = self.call_profile()
        self.assertEqual(result['follow_status'], 'NONE')
        self.store.assert_not_awaited()

    def test_follow_write_failure_must_not_return_success(self):
        from fastapi import HTTPException
        from services import social_relationship_transactions as tx

        with patch.object(
            tx,
            "follow_atomic",
            side_effect=RuntimeError("simulated database write failure"),
        ) as atomic_follow, patch.object(
            module,
            "_invalidate_social_projections",
            new_callable=AsyncMock,
        ) as invalidate, patch.object(
            module,
            "_invalidate_user_cache",
            new_callable=AsyncMock,
        ) as invalidate_user, patch.object(
            module,
            "create_app_notification",
        ) as notification:

            with self.assertRaises(HTTPException) as raised:
                asyncio.run(
                    module.follow_user(
                        self.request,
                        TARGET,
                        None,
                        {"id": VIEWER},
                    )
                )

            self.assertEqual(raised.exception.status_code, 500)
            atomic_follow.assert_called_once_with(
                VIEWER,
                TARGET,
                requested_status=None,
            )
            self.graph_table.assert_not_called()
            invalidate.assert_not_awaited()
            invalidate_user.assert_not_awaited()
            notification.assert_not_called()


if __name__ == '__main__':
    unittest.main()
