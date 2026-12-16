import unittest
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch
from healthtribe_cache import community_feed as module
from healthtribe_cache.snapshot_candidates import COMPLETE_MARKER


def cache():
    return SimpleNamespace(settings=SimpleNamespace(enabled=True), client=object())


class CompletionTests(unittest.IsolatedAsyncioTestCase):
    async def test_short_final_page_hydrates(self):
        ids = [str(i) for i in range(14)]
        rows = [{"id": ident} for ident in ids]
        with patch.object(module, 'get_community_candidate_page', new_callable=AsyncMock, return_value=ids+[COMPLETE_MARKER]), \
             patch.object(module, 'run_in_threadpool', new_callable=AsyncMock, return_value=rows) as sql, \
             patch.object(module, 'rebuild_community_candidates', new_callable=AsyncMock) as rebuild:
            self.assertEqual(await module.community_feed(cache(),page=1,limit=20), rows)
            self.assertEqual(sql.await_args.args[0], module.get_community_snapshots_by_ids)
            rebuild.assert_not_awaited()

    async def test_empty_complete_feed(self):
        with patch.object(module, 'get_community_candidate_page', new_callable=AsyncMock, return_value=[COMPLETE_MARKER]), \
             patch.object(module, 'run_in_threadpool', new_callable=AsyncMock) as sql:
            self.assertEqual(await module.community_feed(cache(),page=1,limit=20), [])
            sql.assert_not_awaited()

    async def test_short_incomplete_falls_back(self):
        with patch.object(module, 'get_community_candidate_page', new_callable=AsyncMock, return_value=['a']), \
             patch.object(module, 'run_in_threadpool', new_callable=AsyncMock, return_value=[{'id':'db'}]) as sql, \
             patch.object(module, 'rebuild_community_candidates', new_callable=AsyncMock):
            self.assertEqual(await module.community_feed(cache(),page=1,limit=20), [{'id':'db'}])
            self.assertEqual(sql.await_args.args[0], module.get_community_feed_from_rds)

    async def test_stale_complete_falls_back(self):
        async def fetch(fn, *args, **kwargs):
            if fn is module.get_community_snapshots_by_ids:
                return [{'id':'a'}]
            return [{'id':'fresh'}]
        with patch.object(module, 'get_community_candidate_page', new_callable=AsyncMock, return_value=['a','b',COMPLETE_MARKER]), \
             patch.object(module, 'run_in_threadpool', side_effect=fetch), \
             patch.object(module, 'rebuild_community_candidates', new_callable=AsyncMock):
            self.assertEqual(await module.community_feed(cache(),page=1,limit=20), [{'id':'fresh'}])
