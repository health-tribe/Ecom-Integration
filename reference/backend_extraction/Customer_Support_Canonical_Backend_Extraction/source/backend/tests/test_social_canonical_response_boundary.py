"""Regression checks for canonical social response boundaries (no live I/O)."""
import asyncio
import base64
import json
import os
import unittest
from types import SimpleNamespace
from unittest.mock import MagicMock, patch


def _b64(value):
    return base64.urlsafe_b64encode(json.dumps(value).encode()).decode().rstrip('=')


os.environ.setdefault('SUPABASE_URL', 'https://example.supabase.co')
os.environ.setdefault('SUPABASE_KEY', '.'.join((
    _b64({'alg': 'HS256', 'typ': 'JWT'}),
    _b64({'role': 'anon', 'iss': 'local-test'}),
    'dGVzdA',
)))

from routers import users as module  # noqa: E402

A = '11111111-1111-4111-8111-111111111111'
A_OLD = '22222222-2222-4222-8222-222222222222'
B = '33333333-3333-4333-8333-333333333333'
B_OLD = '44444444-4444-4444-8444-444444444444'


class _Table:
    def __init__(self, rows):
        self.rows = rows
    def select(self, *a, **kw): return self
    def order(self, *a, **kw): return self
    def range(self, *a, **kw): return self
    def in_(self, *a, **kw): return self
    def execute(self): return SimpleNamespace(data=self.rows)


class SocialCanonicalResponseTests(unittest.TestCase):
    def test_suggestions_deduplicate_two_aliases_in_same_page(self):
        mapping = {A:A, A_OLD:A, B:B, B_OLD:B}
        rows = [{'id':k, 'full_name': 'Person'} for k in mapping]
        with patch.object(module, 'profile_table', return_value=_Table(rows)), \
             patch.object(module, 'resolve_many_to_canonical_strict',
                          side_effect=lambda ids: {k:mapping[k] for k in ids}):
            result = module.get_user_suggestions(limit=50, user_id=None)
        ids = [row['id'] for row in result['suggestions']]
        self.assertEqual(ids, [A, B])

    def test_suggestions_skip_deleted_and_deactivated_before_identity_lookup(self):
        deleted = "55555555-5555-4555-8555-555555555555"
        deactivated = "66666666-6666-4666-8666-666666666666"
        rows = [
            {"id": deleted, "full_name": "Deleted", "is_deleted": True},
            {"id": deactivated, "full_name": "Inactive", "is_deactivated": True},
            {"id": A, "full_name": "Active", "is_deleted": False, "is_deactivated": False},
        ]
        def strict_lookup(ids):
            if not ids:
                return {}
            self.assertEqual(ids, [A])
            return {A: A}
        with patch.object(module, "profile_table", return_value=_Table(rows)), \
             patch.object(module, "resolve_many_to_canonical_strict", side_effect=strict_lookup) as resolver:
            result = module.get_user_suggestions(limit=5, user_id=None)
        self.assertEqual([row["id"] for row in result["suggestions"]], [A])
        self.assertEqual(resolver.call_count, 2)
        self.assertEqual(resolver.call_args_list[0].args[0], set())
        self.assertEqual(resolver.call_args_list[1].args[0], [A])

    def test_followers_exclude_deleted_and_deactivated_profiles(self):
        request = SimpleNamespace(app=SimpleNamespace(state=SimpleNamespace(ht_cache=None)))
        rows = [
            {"id": A, "full_name": "Active", "is_deleted": False, "is_deactivated": False},
            {"id": A_OLD, "full_name": "Deleted", "is_deleted": True},
            {"id": B, "full_name": "Deactivated", "is_deactivated": True},
        ]
        profile_query = _Table(rows)
        with patch.object(module, "_canonical_social_user_id", side_effect=lambda uid: str(uid)), \
             patch.object(module, "_linked_social_user_ids", return_value=[B_OLD]), \
             patch.object(module, "social_graph_cache_enabled", return_value=False), \
             patch.object(module, "social_graph_table", return_value=_Table([{"follower_id": A}, {"follower_id": A_OLD}, {"follower_id": B}])), \
             patch.object(module, "profile_table", return_value=profile_query):
            result = asyncio.run(module.get_followers(request, B_OLD, None))
        self.assertEqual([row["id"] for row in result["followers"]], [A])
        self.assertEqual(result["count"], 1)

    def test_alias_profile_lookup_uses_canonical_id(self):
        request = SimpleNamespace(app=SimpleNamespace(state=SimpleNamespace(ht_cache=None)))
        with patch.object(module, '_canonical_social_user_id', return_value=A), \
             patch.object(module, '_fetch_profile_from_db', return_value=SimpleNamespace(data=[{'id':A}])) as fetch, \
             patch.object(module, 'map_profile_from_db', return_value={'id': A}), \
             patch.object(module, '_compute_user_follow_counts', return_value=(0,0)):
            result = asyncio.run(module.get_user_profile_by_id(A_OLD, request, None))
        fetch.assert_called_once_with(A)
        self.assertEqual(result['id'], A)

    def test_alias_ids_from_cache_normalize_before_profile_hydration(self):
        request = SimpleNamespace(app=SimpleNamespace(state=SimpleNamespace(ht_cache=object())))
        mapping = {A_OLD:A}
        async def cached(*args, **kwargs): return [A_OLD]
        with patch.object(module, '_canonical_social_user_id', return_value=B), \
             patch.object(module, '_linked_social_user_ids', return_value=[B]), \
             patch.object(module, 'social_graph_cache_enabled', return_value=True), \
             patch.object(module, 'read_graph_set', side_effect=cached), \
             patch.object(module, 'resolve_many_to_canonical_strict', side_effect=lambda ids:{k:mapping[k] for k in ids}), \
             patch.object(module, 'profile_table', return_value=_Table([{'id':A,'full_name':'Person'}])):
            result = asyncio.run(module.get_followers(request, B, None))
        self.assertEqual([x['id'] for x in result['followers']], [A])
