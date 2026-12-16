import asyncio
import unittest
from healthtribe_cache.core import CacheKeys, CacheService, CacheSettings


class FakeRedis:
    def __init__(self):
        self.data = {}
        self.fail = False

    async def get(self, key):
        if self.fail:
            raise ConnectionError("unavailable")
        return self.data.get(key)

    async def set(self, key, value, ex):
        if self.fail:
            raise ConnectionError("unavailable")
        self.data[key] = value

    async def delete(self, *keys):
        for key in keys:
            self.data.pop(key, None)


class CacheTests(unittest.IsolatedAsyncioTestCase):
    async def test_disabled_does_not_touch_cache(self):
        cache = FakeRedis()
        cache.fail = True
        service = CacheService(cache, CacheSettings(enabled=False))
        count = 0

        async def loader():
            nonlocal count
            count += 1
            return {"posts": ["x"]}

        await service.read_through("a", loader)
        await service.read_through("a", loader)
        self.assertEqual(count, 2)

    async def test_hit_and_miss(self):
        cache = FakeRedis()
        service = CacheService(cache, CacheSettings(enabled=True))
        count = 0

        async def loader():
            nonlocal count
            count += 1
            return {"items": [1]}

        self.assertEqual(await service.read_through("a", loader), {"items": [1]})
        self.assertEqual(await service.read_through("a", loader), {"items": [1]})
        self.assertEqual(count, 1)
        await service.invalidate("a")
        self.assertEqual(await service.read_through("a", loader), {"items": [1]})
        self.assertEqual(count, 2)

    async def test_outage_uses_database(self):
        cache = FakeRedis()
        cache.fail = True
        service = CacheService(cache, CacheSettings(enabled=True))
        async def loader():
            return 42
        self.assertEqual(await service.read_through("a", loader), 42)

    def test_namespacing_and_input_validation(self):
        settings = CacheSettings(environment="staging")
        keys = CacheKeys(settings)
        self.assertIn("ht:staging:", keys.feed("abc"))
        with self.assertRaises(ValueError):
            keys.feed("bad:user")


if __name__ == "__main__":
    unittest.main()
