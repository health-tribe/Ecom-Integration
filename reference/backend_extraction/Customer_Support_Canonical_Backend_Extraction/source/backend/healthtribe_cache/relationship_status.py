"""Advisory pairwise follow-state cache (not for authorization)."""
from __future__ import annotations

from healthtribe_cache.social_graph_sets import enabled

TTL_SECONDS = 60
VALID_STATUSES = frozenset({"NONE", "PENDING", "ACCEPTED"})


async def get_cached_relationship_status(cache, viewer_id: str, target_id: str):
    if not enabled(cache):
        return None
    try:
        raw = await cache.client.get(cache.keys.relationship_status(viewer_id, target_id))
        if raw is None:
            return None
        value = raw.decode() if isinstance(raw, bytes) else str(raw)
        return value if value in VALID_STATUSES else None
    except Exception:
        return None


async def cache_relationship_status(cache, viewer_id: str, target_id: str, status: str):
    if not enabled(cache) or status not in VALID_STATUSES:
        return
    try:
        await cache.client.setex(
            cache.keys.relationship_status(viewer_id, target_id), TTL_SECONDS, status
        )
    except Exception:
        pass


async def invalidate_relationship_pairs(cache, *pairs: tuple[str, str]):
    if not enabled(cache) or not pairs:
        return
    keys = {cache.keys.relationship_status(viewer, target) for viewer, target in pairs}
    await cache.invalidate(*keys)
