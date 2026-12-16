"""Optional per-viewer Friends Story candidate cache; DB remains authorization authority."""
from __future__ import annotations
import logging
import os
from starlette.concurrency import run_in_threadpool

log = logging.getLogger(__name__)
MARKER = '__ht_friends_complete_v1__'
TTL = 15
CAPACITY = 100

def _on(cache):
    return (cache is not None and cache.settings.enabled and cache.client is not None
            and os.getenv('HT_STORIES_FRIENDS_CACHE_ENABLED', 'false').lower() == 'true')

def _key(viewer):
    return 'stories_friends_' + str(viewer)

async def invalidate_friends_for_viewer(cache, viewer):
    if _on(cache):
        await cache.invalidate(cache.keys.feed(_key(viewer)))

async def friends_stories_page(cache, *, viewer, page, limit, canonical, raw_candidates,
                               hydrate, authorized, serialize, visible=None):
    """Only serve cached candidates if FULL DB relationship verification succeeds.

    Paginated pages beyond the first always use original DB query. Expiry bounds
    visibility/freshness of newly authored stories for OTHER viewers to 15s.
    """
    if not _on(cache) or page != 1:
        return await run_in_threadpool(canonical, page=page, limit=limit, user_id=viewer)
    try:
        ids = await cache.get_feed_ids(_key(viewer), limit=CAPACITY)
        if ids and ids[-1] == MARKER and len(ids) == len(set(ids)):
            stories = await run_in_threadpool(hydrate, ids[:-1])
            if len(stories) == len(ids)-1 and [str(s['id']) for s in stories] == ids[:-1]:
                # Resolve from DB on EVERY hit. Cache is never relationship authority.
                allowed = await run_in_threadpool(authorized, viewer)
                if all(str(s.get('user_id')) in allowed and
                       s.get('audience') in ('friends', 'discover') and not s.get('deleted_at')
                       for s in stories):
                    if visible is not None:
                        stories = await run_in_threadpool(visible, stories, viewer)
                    return await run_in_threadpool(serialize, stories[:limit], viewer)
    except Exception as exc:
        from fastapi import HTTPException
        if isinstance(exc, HTTPException):
            raise
        log.warning('Friends candidate cache miss/failure (%s)', type(exc).__name__)
    result = await run_in_threadpool(canonical, page=page, limit=limit, user_id=viewer)
    try:
        rows = await run_in_threadpool(raw_candidates, viewer, CAPACITY+1)
        ids = [str(s['id']) for s in rows]
        if len(set(ids)) == len(ids) and MARKER not in ids:
            members = ids[:CAPACITY]
            entries = [(sid, float(len(members)-idx)) for idx, sid in enumerate(members)]
            if len(ids) <= CAPACITY:
                entries.append((MARKER, 0.0))
            await cache.replace_feed_candidates(_key(viewer), entries, ttl_seconds=TTL,
                                                limit=CAPACITY+1)
    except Exception as exc:
        log.warning('Friends candidate rebuild failed (%s)', type(exc).__name__)
    return result
