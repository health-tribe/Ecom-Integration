import asyncio
import os
import unittest
from unittest.mock import patch
from healthtribe_cache.glide_driver import GlideSettings, GlideDriver

class FakeClient:
    def __init__(self): self.store = {}; self.closed = False
    async def ping(self): return b'PONG'
    async def get(self,key): return self.store.get(key)
    async def delete(self,keys):
        return sum(self.store.pop(k, None) is not None for k in keys)
    async def close(self): self.closed = True

class GlideTests(unittest.TestCase):
    def test_tls_required(self):
        with patch.dict(os.environ, {'REDIS_URL':'redis://host:6379'}):
            with self.assertRaises(ValueError): GlideSettings.from_env()
    def test_url_valid(self):
        with patch.dict(os.environ, {'REDIS_URL':'rediss://example.cache.amazonaws.com:6379'}):
            obj=GlideSettings.from_env(); self.assertEqual((obj.host,obj.port),('example.cache.amazonaws.com',6379))
    def test_credentials_not_accepted_in_bootstrap(self):
        with patch.dict(os.environ, {'REDIS_URL':'rediss://user:password@host:6379'}):
            with self.assertRaises(ValueError): GlideSettings.from_env()
    def test_primitive_adaptation(self):
        async def run():
            fake=FakeClient(); driver=GlideDriver(fake)
            self.assertEqual(await driver.ping(),'PONG')
            fake.store['k']=b'v'; self.assertEqual(await driver.get('k'),'v')
            self.assertEqual(await driver.delete('k'),1)
            await driver.close(); self.assertTrue(fake.closed)
        asyncio.run(run())
    def test_ttl_validation(self):
        async def run():
            driver=GlideDriver(FakeClient())
            with self.assertRaises(ValueError): await driver.set_ttl('k','v',0)
        asyncio.run(run())
    async def _check_set_ttl_uses_glide_expiry_keyword(self):
        from unittest.mock import AsyncMock
        from glide_shared.commands.core_options import ExpirySet

        from healthtribe_cache.glide_driver import GlideDriver

        client = AsyncMock()
        driver = GlideDriver(client)

        await driver.set_ttl("test:key", "value", 60)

        client.set.assert_awaited_once()

        args, kwargs = client.set.call_args

        self.assertEqual(args, ("test:key", "value"))
        self.assertIn("expiry", kwargs)
        self.assertIsInstance(kwargs["expiry"], ExpirySet)
    def test_set_ttl_uses_glide_expiry_keyword(self):
        import asyncio
        asyncio.run(self._check_set_ttl_uses_glide_expiry_keyword())
if __name__=='__main__': unittest.main()
