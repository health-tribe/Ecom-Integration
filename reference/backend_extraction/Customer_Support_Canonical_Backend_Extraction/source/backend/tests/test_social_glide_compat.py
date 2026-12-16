import asyncio
import unittest
from healthtribe_cache.glide_compat import GlideCacheCompat
from healthtribe_cache.core import CacheService, CacheSettings

class FakeDriver:
    def __init__(self): self.calls=[]
    async def command(self,*args):
        self.calls.append(args)
        return [b"a",b"b"] if args[0] == "ZREVRANGE" else 1
    async def delete(self,key): self.calls.append(("DELETE",key));return 1

class SocialCacheTests(unittest.TestCase):
    def run_async(self, aw):return asyncio.run(aw)
    def test_zset_and_ttl(self):
        d=FakeDriver();c=GlideCacheCompat(d)
        self.run_async(c.zadd("ht:staging:feed:v1:{u}", {"one":1.5}))
        self.assertEqual(d.calls[0],("ZADD","ht:staging:feed:v1:{u}","1.5","one"))
        self.assertEqual(self.run_async(c.zrevrange("k",0,5)),[b"a",b"b"])
        self.run_async(c.expire("k",60));self.run_async(c.rename("{u}:tmp","{u}:live"))
        self.assertEqual(d.calls[-1],("RENAME","{u}:tmp","{u}:live"))
    def test_sets_and_hash(self):
        d=FakeDriver();c=GlideCacheCompat(d)
        self.run_async(c.sadd("k","u1","u2"));self.run_async(c.srem("k","u2"))
        self.run_async(c.hset("h",{"count":"3"}))
        self.assertEqual(d.calls,[('SADD','k','u1','u2'),('SREM','k','u2'),('HSET','h','count','3')])
    def test_invalid_ttl(self):
        with self.assertRaises(ValueError):self.run_async(GlideCacheCompat(FakeDriver()).expire("k",0))
    def test_disabled_cache_never_issues_commands(self):
        d=FakeDriver();s=CacheService(GlideCacheCompat(d),CacheSettings(environment='staging',enabled=False))
        self.run_async(s.replace_feed_candidates('user1',[('post1',1.)]))
        self.assertIsNone(self.run_async(s.get_feed_ids('user1')))
        self.assertEqual(d.calls,[])
