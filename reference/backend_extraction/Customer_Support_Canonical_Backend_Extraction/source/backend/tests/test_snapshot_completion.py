import unittest
from types import SimpleNamespace
from unittest.mock import AsyncMock
from healthtribe_cache import snapshot_candidates as c


def cache():
    service = SimpleNamespace(settings=SimpleNamespace(enabled=True), client=object())
    service.replace_feed_candidates = AsyncMock()
    service.get_feed_ids = AsyncMock(return_value=['a', c.COMPLETE_MARKER])
    return service


class SnapshotCompletionTests(unittest.IsolatedAsyncioTestCase):
    async def test_short_projection_has_atomic_marker(self):
        service = cache()
        loader = AsyncMock(return_value=['a','b'])
        await c.rebuild_community_candidates(service, loader)
        loader.assert_awaited_once_with(101)
        pairs = service.replace_feed_candidates.await_args.args[1]
        self.assertEqual(pairs, [('a',2.0),('b',1.0),(c.COMPLETE_MARKER,0.0)])

    async def test_empty_projection_has_marker(self):
        service = cache()
        await c.rebuild_community_candidates(service, AsyncMock(return_value=[]))
        self.assertEqual(service.replace_feed_candidates.await_args.args[1], [(c.COMPLETE_MARKER,0.0)])

    async def test_over_capacity_not_marked_complete(self):
        service = cache()
        await c.rebuild_community_candidates(service, AsyncMock(return_value=[str(i) for i in range(101)]))
        pairs = service.replace_feed_candidates.await_args.args[1]
        self.assertEqual(len(pairs),100)
        self.assertNotIn(c.COMPLETE_MARKER,[item[0] for item in pairs])

    async def test_candidate_read_includes_marker_slot(self):
        service = cache()
        self.assertEqual(await c.get_community_candidate_page(service,page=1,limit=20),['a',c.COMPLETE_MARKER])
        service.get_feed_ids.assert_awaited_once_with(c.COMMUNITY_KEY_ID,limit=21)
