"""Bounded, first-page community snapshot candidate projection.

A completeness sentinel lives in the SAME ZSET as candidate IDs, so RENAME
publishes IDs and end-of-feed information atomically. Never use this to grant
access: snapshot rows are always fetched from PostgreSQL.
"""
from __future__ import annotations

from typing import Awaitable, Callable

COMMUNITY_KEY_ID = "snapshot_community"
MAX_CANDIDATES = 100
CANDIDATE_TTL = 15
# Not a UUID; cannot collide with snapshot IDs. Its score ranks below every ID.
COMPLETE_MARKER = "__ht_community_complete_v1__"


async def rebuild_community_candidates(cache, list_ids: Callable[[int], Awaitable[list[str]]]):
    if not cache.settings.enabled or cache.client is None:
        return False

    # Ask for one beyond the capacity so exactly MAX_CANDIDATES items does not
    # incorrectly imply this is the end of the community feed.
    found = await list_ids(MAX_CANDIDATES + 1)
    if len(found) > MAX_CANDIDATES + 1 or len(found) != len(set(found)):
        raise ValueError("Invalid community candidate batch")
    if COMPLETE_MARKER in found:
        raise ValueError("Reserved community candidate ID")

    ids = found[:MAX_CANDIDATES]
    pairs = [(str(item_id), float(len(ids) - index)) for index, item_id in enumerate(ids)]
    # A short or empty source result means the final page is known. Keep the
    # marker in the same atomic replacement, with a lower score than real IDs.
    if len(found) < MAX_CANDIDATES:
        pairs.append((COMPLETE_MARKER, 0.0))

    await cache.replace_feed_candidates(
        COMMUNITY_KEY_ID, pairs, ttl_seconds=CANDIDATE_TTL, limit=MAX_CANDIDATES + 1
    )
    return True


async def get_community_candidate_page(cache, *, page: int, limit: int) -> list[str] | None:
    """Return IDs plus optional end marker; caller must hydrate/authorize IDs."""
    if page != 1 or not 1 <= limit <= 50:
        return None
    if not cache.settings.enabled or cache.client is None:
        return None
    # 1 extra result lets the caller distinguish a short complete projection
    # from an incomplete one. CacheService bounds reads to 100 elements.
    return await cache.get_feed_ids(COMMUNITY_KEY_ID, limit=limit + 1)


async def invalidate_community_candidates(cache) -> None:
    await cache.invalidate(cache.keys.feed(COMMUNITY_KEY_ID))
