import os
import unittest
from unittest.mock import AsyncMock, patch

from healthtribe_cache.core import CacheService, CacheSettings
from healthtribe_cache.glide_compat import GlideCacheCompat
from healthtribe_cache.lifecycle import valkey_lifespan


class DummyApp:
    def __init__(self):
        self.state = type("State", (), {})()


class CompatTests(unittest.IsolatedAsyncioTestCase):
    async def test_cache_service_adapter(self):
        driver = type("D", (), {})()
        driver.get = AsyncMock(return_value='{"count":3}')
        driver.set_ttl = AsyncMock(return_value="OK")
        driver.delete = AsyncMock(return_value=1)
        cache = CacheService(GlideCacheCompat(driver), CacheSettings(enabled=True))
        await cache.put_json("test:key", {"count": 3}, ttl_seconds=20)
        self.assertEqual(await cache.get_json("test:key"), {"count": 3})
        await cache.invalidate("test:key", "test:key2")
        self.assertEqual(driver.delete.await_count, 2)
        driver.set_ttl.assert_awaited_once_with("test:key", '{"count":3}', 20)

    async def test_disabled_connection_is_not_attempted(self):
        app = DummyApp()
        with patch.dict(os.environ, {"HT_CACHE_ENV":"staging", "HT_CACHE_ENABLED":"false", "HT_GLIDE_CONNECT_ENABLED":"false"}):
            with patch("healthtribe_cache.lifecycle.GlideDriver.connect", new_callable=AsyncMock) as conn:
                async with valkey_lifespan(app):
                    self.assertFalse(app.state.ht_glide_connected)
                    self.assertFalse(app.state.ht_cache.settings.enabled)
                conn.assert_not_awaited()

    async def test_outage_still_starts(self):
        app = DummyApp()
        with patch.dict(os.environ, {"HT_CACHE_ENV":"staging", "HT_CACHE_ENABLED":"true", "HT_GLIDE_CONNECT_ENABLED":"true", "REDIS_URL":"rediss://cache.example.com:6379"}):
            with patch("healthtribe_cache.lifecycle.GlideDriver.connect", new_callable=AsyncMock, side_effect=ConnectionError("unreachable")):
                async with valkey_lifespan(app):
                    self.assertFalse(app.state.ht_glide_connected)
                    self.assertIsNone(app.state.ht_cache.client)

    async def test_connect_and_cleanup(self):
        app = DummyApp()
        drv = type("D", (), {})()
        drv.ping = AsyncMock(return_value="PONG")
        drv.close = AsyncMock()
        with patch.dict(os.environ, {"HT_CACHE_ENV":"staging", "HT_CACHE_ENABLED":"false", "HT_GLIDE_CONNECT_ENABLED":"true", "REDIS_URL":"rediss://cache.example.com:6379"}):
            with patch("healthtribe_cache.lifecycle.GlideDriver.connect", new_callable=AsyncMock, return_value=drv):
                async with valkey_lifespan(app):
                    self.assertTrue(app.state.ht_glide_connected)
                    self.assertFalse(app.state.ht_cache.settings.enabled)
                drv.close.assert_awaited_once()
