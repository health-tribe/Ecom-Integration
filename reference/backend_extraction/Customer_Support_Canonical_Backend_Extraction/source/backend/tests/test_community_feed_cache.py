import unittest
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch
from healthtribe_cache import community_feed as module


def make_cache(enabled=True):
    return SimpleNamespace(settings=SimpleNamespace(enabled=enabled), client=object())


class CommunityFeedTests(unittest.IsolatedAsyncioTestCase):
    async def test_disabled_only_queries_db(self):
        with patch.object(module, 'run_in_threadpool', new_callable=AsyncMock, return_value=[{'id': 'db'}]) as db, \
             patch.object(module, 'get_community_candidate_page', new_callable=AsyncMock) as cached:
            self.assertEqual(await module.community_feed(make_cache(False), page=1, limit=20), [{'id':'db'}])
            db.assert_awaited_once()
            cached.assert_not_awaited()

    async def test_hit_hydrates_from_db(self):
        ids=['a','b']
        with patch.object(module, 'run_in_threadpool', new_callable=AsyncMock, return_value=[{'id':'a'}, {'id':'b'}]) as db, \
             patch.object(module, 'get_community_candidate_page', new_callable=AsyncMock, return_value=ids), \
             patch.object(module, 'rebuild_community_candidates', new_callable=AsyncMock) as rebuild:
            self.assertEqual(await module.community_feed(make_cache(),page=1,limit=2), [{'id':'a'}, {'id':'b'}])
            self.assertEqual(db.await_args.args[0], module.get_community_snapshots_by_ids)
            rebuild.assert_not_awaited()

    async def test_missing_candidate_falls_back(self):
        async def fake_db(fn, *args, **kwargs):
            if fn is module.get_community_snapshots_by_ids:
                return [{'id':'a'}]
            return [{'id':'fresh'}]
        with patch.object(module, 'run_in_threadpool', side_effect=fake_db), \
             patch.object(module, 'get_community_candidate_page', new_callable=AsyncMock, return_value=['a','b']), \
             patch.object(module, 'rebuild_community_candidates', new_callable=AsyncMock):
            self.assertEqual(await module.community_feed(make_cache(),page=1,limit=2), [{'id':'fresh'}])

    async def test_cache_exception_falls_back(self):
        with patch.object(module, 'run_in_threadpool', new_callable=AsyncMock, return_value=[{'id':'db'}]), \
             patch.object(module, 'get_community_candidate_page', new_callable=AsyncMock, side_effect=ConnectionError), \
             patch.object(module, 'rebuild_community_candidates', new_callable=AsyncMock):
            self.assertEqual(await module.community_feed(make_cache(),page=1,limit=2), [{'id':'db'}])

    async def test_page_two_bypasses_cache(self):
        with patch.object(module, 'run_in_threadpool', new_callable=AsyncMock, return_value=[]) as db, \
             patch.object(module, 'get_community_candidate_page', new_callable=AsyncMock) as cached:
            await module.community_feed(make_cache(),page=2,limit=20)
            db.assert_awaited_once()
            cached.assert_not_awaited()
