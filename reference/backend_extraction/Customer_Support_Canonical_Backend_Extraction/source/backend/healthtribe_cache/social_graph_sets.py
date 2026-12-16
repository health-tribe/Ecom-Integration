"""Advisory Valkey SET projections. NEVER use cached SETs to authorize reads."""
from __future__ import annotations
import os
import uuid

MARKER = '__ht_social_set_complete_v1__'
TTL = 60

def enabled(cache):
    return (cache is not None and cache.settings.enabled and cache.client is not None
            and os.getenv('HT_SOCIAL_GRAPH_CACHE_ENABLED', 'false').lower() == 'true')

async def invalidate_graph(cache, *users):
    if not enabled(cache):
        return
    keys = []
    for user in set(users):
        keys.extend((cache.keys.following(user), cache.keys.followers(user)))
    if keys:
        await cache.invalidate(*keys)

async def replace_graph_set(cache, *, user, kind, members):
    """Atomic complete SET build, TTL60. Caller supplies canonical IDs matching endpoint semantics.

    Followers: accepted + legacy. Following: accepted, pending + legacy.
    These sets must never authorize access to private resources.
    """
    if not enabled(cache):
        return
    if kind not in ('following', 'followers'):
        raise ValueError('Invalid direction')
    key = getattr(cache.keys, kind)(user)
    temp = key + ':tmp:' + uuid.uuid4().hex
    try:
        await cache.client.sadd(temp, *(set(map(str, members)) | {MARKER}))
        await cache.client.expire(temp, TTL)
        await cache.client.rename(temp, key)
    except Exception:
        try:
            await cache.client.delete(temp)
        except Exception:
            pass
        raise

async def read_graph_set(cache, *, user, kind):
    if not enabled(cache):
        return None
    if kind not in ('following', 'followers'):
        raise ValueError('Invalid direction')
    try:
        raw = await cache.client.smembers(getattr(cache.keys, kind)(user))
        members = {v.decode() if isinstance(v, bytes) else str(v) for v in raw}
        if MARKER not in members:
            return None
        return members - {MARKER}
    except Exception:
        return None
