import asyncio
import os
import unittest
from types import SimpleNamespace
from unittest.mock import patch
from healthtribe_cache.stories_discover import discover_stories_page, invalidate_discover_stories, KEY, MARKER


class FakeCache:
    def __init__(self, members=None):
        self.members = members
        self.settings = SimpleNamespace(enabled=True)
        self.client = object()
        self.keys = SimpleNamespace(feed=lambda key: 'ht:staging:feed:v1:{' + key + '}')
        self.invalidated = []
        self.replaced = []

    async def get_feed_ids(self, key, limit):
        return self.members

    async def replace_feed_candidates(self, key, candidates, **kwargs):
        self.replaced.append((key, candidates, kwargs))
        self.members = [sid for sid, _ in candidates]

    async def invalidate(self, key):
        self.invalidated.append(key)


class StoriesCacheTests(unittest.TestCase):
    def run_page(self, cache, *, rows, visible, canonical=None):
        def list_raw(start, count):
            return rows[start:start + count]
        def hydrate(ids):
            by_id = {row['id']: row for row in rows}
            return [by_id[i] for i in ids if i in by_id]
        def canonical_fn(*, user_id, page, limit):
            shown = visible(rows, user_id)
            return shown[(page - 1) * limit:page * limit]
        return asyncio.run(discover_stories_page(
            cache, user_id='viewer', page=1, limit=20,
            list_raw=list_raw, hydrate=hydrate, visible=visible,
            serialize=lambda found, uid: found,
            canonical=canonical or canonical_fn
        ))

    def test_complete_short_page_excludes_private_before_return(self):
        rows = [{'id': str(i)} for i in range(3)]
        cache = FakeCache(['0', '1', '2', MARKER])
        with patch.dict(os.environ, {'HT_STORIES_DISCOVER_CACHE_ENABLED': 'true'}):
            result = self.run_page(cache, rows=rows, visible=lambda r, u: [x for x in r if x['id'] != '1'])
        self.assertEqual([r['id'] for r in result], ['0', '2'])

    def test_empty_feed_completion_marker(self):
        cache = FakeCache([MARKER])
        with patch.dict(os.environ, {'HT_STORIES_DISCOVER_CACHE_ENABLED': 'true'}):
            self.assertEqual(self.run_page(cache, rows=[], visible=lambda r, u: r), [])

    def test_miss_rebuilds_candidate_ids(self):
        rows = [{'id': str(i)} for i in range(3)]
        cache = FakeCache()
        with patch.dict(os.environ, {'HT_STORIES_DISCOVER_CACHE_ENABLED': 'true'}):
            result = self.run_page(cache, rows=rows, visible=lambda r, u: r)
        self.assertEqual(result, rows)
        self.assertEqual(cache.replaced[0][1][-1][0], MARKER)
        self.assertEqual(cache.replaced[0][2]['ttl_seconds'], 15)

    def test_stale_hydration_falls_back(self):
        cache = FakeCache(['missing', MARKER])
        rows = [{'id': '1'}]
        with patch.dict(os.environ, {'HT_STORIES_DISCOVER_CACHE_ENABLED': 'true'}):
            result = self.run_page(cache, rows=rows, visible=lambda r, u: r)
        self.assertEqual(result, rows)

    def test_privacy_error_is_not_swallowed(self):
        from fastapi import HTTPException
        cache = FakeCache(['1', MARKER])
        with patch.dict(os.environ, {'HT_STORIES_DISCOVER_CACHE_ENABLED': 'true'}):
            with self.assertRaises(HTTPException):
                self.run_page(cache, rows=[{'id': '1'}], visible=lambda r, u: (_ for _ in ()).throw(HTTPException(503, 'privacy unavailable')))

    def test_disabled_uses_db(self):
        cache = FakeCache(['wrong', MARKER])
        with patch.dict(os.environ, {'HT_STORIES_DISCOVER_CACHE_ENABLED': 'false'}):
            result = self.run_page(cache, rows=[{'id': 'ok'}], visible=lambda r, u: r)
        self.assertEqual(result, [{'id': 'ok'}])
        self.assertFalse(cache.replaced)

    def test_mutation_invalidation(self):
        cache = FakeCache()
        with patch.dict(os.environ, {'HT_STORIES_DISCOVER_CACHE_ENABLED': 'true'}):
            asyncio.run(invalidate_discover_stories(cache))
        self.assertEqual(cache.invalidated, [cache.keys.feed(KEY)])


if __name__ == '__main__':
    unittest.main()
