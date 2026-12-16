import os
import redis.asyncio as redis


REDIS_URL = os.getenv("REDIS_URL", "").strip()


class NullRedis:
    """Async no-op cache used when REDIS_URL is not configured."""

    async def get(self, key):
        return None

    async def setex(self, key, seconds, value):
        return False

    async def delete(self, *keys):
        return 0

    async def scan_iter(self, match=None):
        if False:
            yield None


if REDIS_URL:
    redis_client = redis.from_url(
        REDIS_URL,
        decode_responses=True,
    )
else:
    redis_client = NullRedis()
