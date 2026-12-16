import unittest
from unittest.mock import AsyncMock
from types import SimpleNamespace
from healthtribe_cache.snapshot_candidates import (
    COMMUNITY_KEY_ID, CANDIDATE_TTL,
    get_community_candidate_page, rebuild_community_candidates, COMPLETE_MARKER,
    invalidate_community_candidates,
)


def cache(enabled=True):
    return SimpleNamespace(
        settings=SimpleNamespace(enabled=enabled), client=object(),
        replace_feed_candidates=AsyncMock(), get_feed_ids=AsyncMock(return_value=["id1"]),
        invalidate=AsyncMock(), keys=SimpleNamespace(feed=lambda identifier: "ht:staging:feed:v1:{" + identifier + "}"),
    )


class CandidateTests(unittest.IsolatedAsyncioTestCase):
    async def test_disabled_never_reads_database_or_cache(self):
        c = cache(False)
        loader = AsyncMock()
        self.assertFalse(await rebuild_community_candidates(c, loader))
        self.assertIsNone(await get_community_candidate_page(c, page=1, limit=20))
        loader.assert_not_awaited()
        c.get_feed_ids.assert_not_awaited()

    async def test_rebuild_preserves_latest_first_order(self):
        c = cache()
        await rebuild_community_candidates(c, AsyncMock(return_value=["new", "old"]))
        args, kwargs = c.replace_feed_candidates.await_args
        self.assertEqual(args[0], COMMUNITY_KEY_ID)
        self.assertEqual(args[1], [("new", 2.0), ("old", 1.0), (COMPLETE_MARKER, 0.0)])
        self.assertEqual(kwargs["ttl_seconds"], CANDIDATE_TTL)

    async def test_only_first_page_eligible(self):
        c = cache()
        self.assertIsNone(await get_community_candidate_page(c, page=2, limit=20))
        self.assertEqual(await get_community_candidate_page(c, page=1, limit=20), ["id1"])
        c.get_feed_ids.assert_awaited_once_with(COMMUNITY_KEY_ID, limit=21)

    async def test_mutation_invalidation_key(self):
        c = cache()
        await invalidate_community_candidates(c)
        c.invalidate.assert_awaited_once_with("ht:staging:feed:v1:{snapshot_community}")

    async def test_duplicate_ids_rejected(self):
        c = cache()
        with self.assertRaises(ValueError):
            await rebuild_community_candidates(c, AsyncMock(return_value=["id1", "id1"]))
        c.replace_feed_candidates.assert_not_awaited()
