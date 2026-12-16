import asyncio
import os
import unittest
from unittest.mock import AsyncMock, MagicMock, patch

from healthtribe_cache.core import CacheKeys, CacheSettings
from healthtribe_cache.relationship_status import (
    TTL_SECONDS,
    cache_relationship_status,
    get_cached_relationship_status,
    invalidate_relationship_pairs,
)


class RelationshipStatusCacheTests(unittest.TestCase):
    def setUp(self):
        self.flags = patch.dict(
            os.environ, {"HT_SOCIAL_GRAPH_CACHE_ENABLED": "true"}
        )
        self.flags.start()
        self.addCleanup(self.flags.stop)

        self.cache = MagicMock()
        self.cache.settings.enabled = True
        self.cache.client.get = AsyncMock(return_value=None)
        self.cache.client.setex = AsyncMock()
        self.cache.invalidate = AsyncMock()
        self.cache.keys = CacheKeys(
            CacheSettings(environment="staging", enabled=True)
        )

    def run_async(self, coroutine):
        return asyncio.run(coroutine)

    def test_cache_miss(self):
        result = self.run_async(
            get_cached_relationship_status(self.cache, "viewer", "target")
        )
        self.assertIsNone(result)

    def test_cache_hit_for_all_supported_statuses(self):
        for status in ("NONE", "PENDING", "ACCEPTED"):
            self.cache.client.get.return_value = status.encode()
            result = self.run_async(
                get_cached_relationship_status(self.cache, "viewer", "target")
            )
            self.assertEqual(result, status)

    def test_cache_write_uses_ttl(self):
        self.run_async(
            cache_relationship_status(
                self.cache, "viewer", "target", "ACCEPTED"
            )
        )
        self.cache.client.setex.assert_awaited_once_with(
            self.cache.keys.relationship_status("viewer", "target"),
            TTL_SECONDS,
            "ACCEPTED",
        )
        self.assertEqual(TTL_SECONDS, 60)

    def test_invalid_status_not_cached(self):
        self.run_async(
            cache_relationship_status(
                self.cache, "viewer", "target", "INVALID"
            )
        )
        self.cache.client.setex.assert_not_awaited()

    def test_directed_pair_invalidation(self):
        self.run_async(
            invalidate_relationship_pairs(
                self.cache, ("follower", "target")
            )
        )
        self.cache.invalidate.assert_awaited_once_with(
            self.cache.keys.relationship_status("follower", "target")
        )

    def test_valkey_read_failure_falls_back(self):
        self.cache.client.get.side_effect = RuntimeError("Valkey unavailable")
        result = self.run_async(
            get_cached_relationship_status(self.cache, "viewer", "target")
        )
        self.assertIsNone(result)

    def test_cache_disabled(self):
        self.cache.settings.enabled = False
        self.run_async(
            cache_relationship_status(
                self.cache, "viewer", "target", "ACCEPTED"
            )
        )
        self.cache.client.setex.assert_not_awaited()


if __name__ == "__main__":
    unittest.main()
