"""UAT Discover Story ID projection. PostgreSQL privacy checks on every response."""
from __future__ import annotations

import logging
import os
from starlette.concurrency import run_in_threadpool

logger = logging.getLogger(__name__)
KEY = "stories_discover"
MARKER = "__ht_stories_discover_complete_v1__"
TTL_SECONDS = 15
CAPACITY = 100


def _enabled(cache):
    return (
        cache is not None and cache.settings.enabled and cache.client is not None
        and os.getenv("HT_STORIES_DISCOVER_CACHE_ENABLED", "false").lower() == "true"
    )


async def invalidate_discover_stories(cache):
    if _enabled(cache):
        await cache.invalidate(cache.keys.feed(KEY))


async def discover_stories_page(
    cache, *, user_id, page, limit, list_raw, hydrate, visible, serialize, canonical
):
    """Uses complete bounded candidate projection only; DB fallback otherwise.

    A cache hit still fetches original DB rows and confirms audience/deletion,
    then checks current author privacy before pagination and serialization.
    """
    if not _enabled(cache) or page != 1:
        return await run_in_threadpool(canonical, user_id=user_id, page=page, limit=limit)

    try:
        members = await cache.get_feed_ids(KEY, limit=CAPACITY)
        if members and members[-1] == MARKER and len(members) == len(set(members)):
            ids = [item for item in members if item != MARKER]
            rows = await run_in_threadpool(hydrate, ids)
            if len(rows) == len(ids) and [str(row['id']) for row in rows] == ids:
                eligible = await run_in_threadpool(visible, rows, user_id)
                return await run_in_threadpool(serialize, eligible[:limit], user_id)
    except Exception as exc:
        # Authorization errors must never be treated as cache failures.
        from fastapi import HTTPException
        if isinstance(exc, HTTPException):
            raise
        logger.warning("Discover candidate cache read failed (%s); DB fallback", type(exc).__name__)

    result = await run_in_threadpool(canonical, user_id=user_id, page=page, limit=limit)
    try:
        rows = await run_in_threadpool(list_raw, 0, CAPACITY + 1)
        ids = [str(row['id']) for row in rows]
        if len(ids) == len(set(ids)) and MARKER not in ids:
            bounded = ids[:CAPACITY]
            candidates = [(sid, float(len(bounded) - i)) for i, sid in enumerate(bounded)]
            if len(ids) <= CAPACITY:
                candidates.append((MARKER, 0.0))
            await cache.replace_feed_candidates(
                KEY, candidates, ttl_seconds=TTL_SECONDS, limit=CAPACITY + 1
            )
    except Exception as exc:
        logger.warning("Discover candidate rebuild failed (%s)", type(exc).__name__)
    return result
