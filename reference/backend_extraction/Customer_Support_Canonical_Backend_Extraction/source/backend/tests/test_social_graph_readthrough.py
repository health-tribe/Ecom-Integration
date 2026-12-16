"""Regression checks for optional advisory Social Graph Valkey read-through."""
import ast
import asyncio
import os
from pathlib import Path
import sys
import unittest
from types import SimpleNamespace
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SRC = (ROOT / 'routers' / 'users.py').read_text(encoding='utf-8')
TREE = ast.parse(SRC)
FUNCTIONS = {n.name: n for n in TREE.body if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))}
sys.path.insert(0, str(ROOT))
from healthtribe_cache import social_graph_sets as graph

class FakeClient:
    def __init__(self): self.values = {}; self.expirations = {}
    async def sadd(self, key, *members): self.values.setdefault(key,set()).update(members)
    async def expire(self, key, ttl): self.expirations[key]=ttl
    async def rename(self, source, dest):
        self.values[dest]=self.values.pop(source)
        self.expirations[dest]=self.expirations.pop(source)
    async def smembers(self, key): return set(self.values.get(key,set()))
    async def delete(self, key): self.values.pop(key,None)

class SocialGraphReadThroughTests(unittest.TestCase):
    def test_endpoint_wiring_preserves_alias_request(self):
        for name in ('get_followers','get_following','get_own_followers_alias','get_own_following_alias'):
            self.assertIn('request', [arg.arg for arg in FUNCTIONS[name].args.args])
        for name in ('get_followers','get_following'):
            fn=FUNCTIONS[name]
            called={n.func.id for n in ast.walk(fn) if isinstance(n, ast.Call) and isinstance(n.func,ast.Name)}
            self.assertTrue({'read_graph_set','replace_graph_set','social_graph_cache_enabled'} <= called)
            self.assertIn('graph_queries_ok', {n.id for n in ast.walk(fn) if isinstance(n,ast.Name)})

    def test_set_roundtrip_empty_marker_and_invalidation(self):
        async def check():
            client=FakeClient()
            keys=SimpleNamespace(following=lambda u:f'following:{{{u}}}', followers=lambda u:f'followers:{{{u}}}')
            class Cache:
                settings=SimpleNamespace(enabled=True)
                def __init__(self): self.client=client; self.keys=keys
                async def invalidate(self,*items):
                    for key in items: await client.delete(key)
            cache=Cache()
            with patch.dict(os.environ, {'HT_SOCIAL_GRAPH_CACHE_ENABLED':'true'}):
                self.assertIsNone(await graph.read_graph_set(cache,user='u',kind='followers'))
                await graph.replace_graph_set(cache,user='u',kind='followers',members=[])
                self.assertEqual(set(),await graph.read_graph_set(cache,user='u',kind='followers'))
                await graph.replace_graph_set(cache,user='u',kind='following',members=['a','b'])
                self.assertEqual({'a','b'},await graph.read_graph_set(cache,user='u',kind='following'))
                self.assertEqual(60,client.expirations['following:{u}'])
                await graph.invalidate_graph(cache,'u')
                self.assertIsNone(await graph.read_graph_set(cache,user='u',kind='following'))
                self.assertIsNone(await graph.read_graph_set(cache,user='u',kind='followers'))
        asyncio.run(check())

    def test_flag_disabled_is_inert(self):
        with patch.dict(os.environ, {'HT_SOCIAL_GRAPH_CACHE_ENABLED':'false'}):
            cache=SimpleNamespace(settings=SimpleNamespace(enabled=True),client=FakeClient())
            self.assertFalse(graph.enabled(cache))
            self.assertIsNone(asyncio.run(graph.read_graph_set(cache,user='u',kind='following')))

if __name__=='__main__': unittest.main()
