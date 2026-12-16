import asyncio
import os
import unittest
from types import SimpleNamespace
from unittest.mock import patch
from healthtribe_cache.stories_friends import friends_stories_page, MARKER
from healthtribe_cache.social_graph_sets import replace_graph_set, read_graph_set, invalidate_graph

class FakeCache:
    def __init__(self, members):
        self.members = members
        self.settings = SimpleNamespace(enabled=True)
        self.client = object()
        self.keys = SimpleNamespace(feed=lambda k: 'ht:staging:feed:v1:{'+k+'}')
        self.replaced=[]
    async def get_feed_ids(self,key,limit): return self.members
    async def replace_feed_candidates(self,key,items,**kw): self.replaced.append((key,items,kw))

class FriendsGraphTests(unittest.TestCase):
    def test_friends_authorized_cache_hit(self):
        cache=FakeCache(['1',MARKER]); calls=[]
        def canonical(**kw): calls.append('canonical'); return []
        def hydrate(ids):return [{'id':'1','user_id':'u','audience':'friends','deleted_at':None}]
        with patch.dict(os.environ,{'HT_STORIES_FRIENDS_CACHE_ENABLED':'true'}):
            result=asyncio.run(friends_stories_page(cache,viewer='v',page=1,limit=20,canonical=canonical,
                raw_candidates=lambda viewer,count:[],hydrate=hydrate,authorized=lambda viewer:{'u'},serialize=lambda rows,viewer:rows))
        self.assertEqual([r['id'] for r in result],['1']);self.assertEqual(calls,[])
    def test_revoked_relationship_never_serves_cached_friend(self):
        cache=FakeCache(['1',MARKER]);calls=[]
        def canonical(**kw):calls.append('canonical');return []
        with patch.dict(os.environ,{'HT_STORIES_FRIENDS_CACHE_ENABLED':'true'}):
            result=asyncio.run(friends_stories_page(cache,viewer='v',page=1,limit=20,canonical=canonical,
                raw_candidates=lambda viewer,count:[],hydrate=lambda ids:[{'id':'1','user_id':'u','audience':'friends','deleted_at':None}],
                authorized=lambda viewer:set(),serialize=lambda rows,viewer:rows))
        self.assertEqual(result,[]);self.assertEqual(calls,['canonical'])
    def test_disabled_friends_cache_uses_db(self):
        with patch.dict(os.environ,{'HT_STORIES_FRIENDS_CACHE_ENABLED':'false'}):
            result=asyncio.run(friends_stories_page(FakeCache(['1',MARKER]),viewer='v',page=1,limit=20,
                 canonical=lambda **kw:[{'id':'db'}],raw_candidates=lambda a,b:[],hydrate=lambda ids:[],
                 authorized=lambda viewer:set(),serialize=lambda rows,viewer:rows))
        self.assertEqual(result,[{'id':'db'}])
    def test_set_projection_complete_marker(self):
        class Client:
            def __init__(self):self.values={}
            async def sadd(self,k,*v):self.values[k]=set(v)
            async def expire(self,k,t):pass
            async def rename(self,src,dst):self.values[dst]=self.values.pop(src)
            async def smembers(self,k):return self.values.get(k,set())
            async def delete(self,*keys):
                for k in keys:self.values.pop(k,None)
        client=Client();keys=SimpleNamespace(following=lambda u:'following:{'+u+'}',followers=lambda u:'followers:{'+u+'}')
        cache=SimpleNamespace(settings=SimpleNamespace(enabled=True),client=client,keys=keys,
                              invalidate=client.delete)
        with patch.dict(os.environ,{'HT_SOCIAL_GRAPH_CACHE_ENABLED':'true'}):
            asyncio.run(replace_graph_set(cache,user='a',kind='following',members=['b','c']))
            self.assertEqual(asyncio.run(read_graph_set(cache,user='a',kind='following')),{'b','c'})
            asyncio.run(invalidate_graph(cache,'a'))
            self.assertIsNone(asyncio.run(read_graph_set(cache,user='a',kind='following')))

if __name__=='__main__':unittest.main()
