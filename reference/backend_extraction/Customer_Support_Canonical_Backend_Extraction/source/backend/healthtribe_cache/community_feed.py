"""First-page-only candidate optimization; never caches snapshot payloads."""
from __future__ import annotations

import logging
from starlette.concurrency import run_in_threadpool
from healthtribe_cache.snapshot_candidates import (
    COMPLETE_MARKER,
    get_community_candidate_page,
    rebuild_community_candidates,
)
from repositories.snapshots import (
    get_community_feed as get_community_feed_from_rds,
    get_community_snapshots_by_ids,
)

logger = logging.getLogger(__name__)


async def community_feed(cache, *, page: int, limit: int):
    """Read hydrated candidates; always fall back to canonical SQL if uncertain."""
    if page != 1 or cache is None or not cache.settings.enabled or cache.client is None:
        return await run_in_threadpool(get_community_feed_from_rds, page=page, limit=limit)

    try:
        raw = await get_community_candidate_page(cache, page=page, limit=limit)
        if raw:
            complete = COMPLETE_MARKER in raw
            ids = [member for member in raw if member != COMPLETE_MARKER]
            if len(ids) == len(set(ids)) and (
                len(ids) >= limit or complete
            ) and (not complete or raw[-1] == COMPLETE_MARKER):
                selected = ids[:limit]
                if not selected:
                    logger.debug("Community candidate cache hit (empty)")
                    return []
                rows = await run_in_threadpool(get_community_snapshots_by_ids, selected)
                if len(rows) == len(selected) and [str(r["id"]) for r in rows] == selected:
                    logger.debug("Community candidate cache hit")
                    return rows
                logger.debug("Community candidate projection stale; DB fallback")
    except Exception as exc:
        logger.warning("Community candidate hydration failed (%s); using DB", type(exc).__name__)

    canonical = await run_in_threadpool(get_community_feed_from_rds, page=page, limit=limit)
    try:
        async def list_ids(count):
            items = await run_in_threadpool(get_community_feed_from_rds, page=1, limit=count)
            return [str(item["id"]) for item in items]
        await rebuild_community_candidates(cache, list_ids)
    except Exception as exc:
        logger.warning("Community candidate rebuild failed (%s)", type(exc).__name__)
    return canonical
