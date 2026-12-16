"""Fail-open-on-outage data cache (never use for authorization decisions)."""
from __future__ import annotations

import json
import logging
import os
import re
from dataclasses import dataclass
from typing import Any, Awaitable, Callable

logger = logging.getLogger(__name__)
_SEGMENT = re.compile(r"^[a-zA-Z0-9_-]{1,128}$")


def _segment(value: str) -> str:
    value = str(value)
    if not _SEGMENT.fullmatch(value):
        raise ValueError("Unsafe cache-key segment")
    return value


@dataclass(frozen=True)
class CacheSettings:
    namespace: str = "ht"
    environment: str = "dev"
    enabled: bool = False

    @classmethod
    def from_env(cls) -> "CacheSettings":
        environment = os.getenv("HT_CACHE_ENV", "dev").strip().lower()
        if environment not in ("dev", "staging", "prod"):
            raise ValueError("HT_CACHE_ENV must be dev, staging, or prod")
        return cls(environment=environment, enabled=os.getenv("HT_CACHE_ENABLED", "false").lower() == "true")


class CacheKeys:
    def __init__(self, settings: CacheSettings):
        self.prefix = f"{_segment(settings.namespace)}:{_segment(settings.environment)}"

    def feed(self, user_id: str) -> str:
        return f"{self.prefix}:feed:v1:{{{_segment(user_id)}}}"

    def post_summary(self, post_id: str) -> str:
        return f"{self.prefix}:social:post:v1:{{{_segment(post_id)}}}"

    def following(self, user_id: str) -> str:
        return f"{self.prefix}:social:following:v1:{{{_segment(user_id)}}}"

    def followers(self, user_id: str) -> str:
        return f"{self.prefix}:social:followers:v1:{{{_segment(user_id)}}}"

    def relationship_status(self, viewer_id: str, target_id: str) -> str:
        return (f"{self.prefix}:social:relationship-status:v1:"
                f"{{{_segment(viewer_id)}}}:{{{_segment(target_id)}}}")

    def reactions(self, post_id: str) -> str:
        return f"{self.prefix}:social:reactions:v1:{{{_segment(post_id)}}}"

    def leaderboard(self, challenge_id: str) -> str:
        return f"{self.prefix}:challenge:board:v1:{{{_segment(challenge_id)}}}"

    def macros(self, user_id: str, local_date: str) -> str:
        return f"{self.prefix}:nutrition:macros:v1:{{{_segment(user_id)}}}:{_segment(local_date)}"

    def ai_features(self, user_id: str) -> str:
        return f"{self.prefix}:ai:features:v1:{{{_segment(user_id)}}}"

    def discovery_filters_active(self) -> str:
        return f"{self.prefix}:discovery:filters:active:v1"


class CacheService:
    """Receives an async redis-py/Valkey client; does not open connections on import.

    Disabled cache paths never touch the client. Invalidations after DB commit only.
    Cache errors are suppressed for non-security-critical projections.
    """

    def __init__(self, client: Any, settings: CacheSettings):
        self.client = client
        self.settings = settings
        self.keys = CacheKeys(settings)

    async def get_json(self, key: str) -> Any | None:
        if not self.settings.enabled or self.client is None:
            return None
        try:
            raw = await self.client.get(key)
            return json.loads(raw) if raw is not None else None
        except (Exception) as exc:
            logger.warning("Cache read unavailable (%s)", type(exc).__name__)
            return None

    async def put_json(self, key: str, value: Any, ttl_seconds: int = 120) -> None:
        if not self.settings.enabled or self.client is None:
            return
        if not 1 <= ttl_seconds <= 86400:
            raise ValueError("TTL must be 1..86400 seconds")
        try:
            await self.client.set(key, json.dumps(value, separators=(",", ":"), allow_nan=False), ex=ttl_seconds)
        except (Exception) as exc:
            logger.warning("Cache write unavailable (%s)", type(exc).__name__)

    async def invalidate(self, *keys: str) -> None:
        if not self.settings.enabled or self.client is None or not keys:
            return
        try:
            await self.client.delete(*keys)
        except (Exception) as exc:
            logger.warning("Cache invalidation unavailable (%s)", type(exc).__name__)

    async def read_through(self, key: str, load: Callable[[], Awaitable[Any]], ttl_seconds: int = 120) -> Any:
        cached = await self.get_json(key)
        if cached is not None:
            return cached
        canonical = await load()  # DB read; exceptions intentionally propagate
        if canonical is not None:
            await self.put_json(key, canonical, ttl_seconds)
        return canonical

    async def get_feed_ids(self, user_id: str, limit: int = 30) -> list[str] | None:
        """Candidates only: caller must hydrate and authorize from canonical DB."""
        if not self.settings.enabled or self.client is None:
            return None
        if not 1 <= limit <= 100:
            raise ValueError("Invalid feed limit")
        try:
            members = await self.client.zrevrange(self.keys.feed(user_id), 0, limit - 1)
            if not members:
                return None
            return [m.decode() if isinstance(m, bytes) else str(m) for m in members]
        except (Exception) as exc:
            logger.warning("Feed cache unavailable (%s)", type(exc).__name__)
            return None

    async def replace_feed_candidates(self, user_id: str, items: list[tuple[str, float]], ttl_seconds: int = 3600, limit: int = 500) -> None:
        """Build bounded feed projection using a temporary key and atomic rename.

        Feed must be regenerated from permitted canonical post candidates.
        This is not called until a production feed repository is integrated.
        """
        if not self.settings.enabled or self.client is None:
            return
        if not 1 <= limit <= 500 or not 1 <= ttl_seconds <= 86400:
            raise ValueError("Invalid feed limits")
        key = self.keys.feed(user_id)
        # The temporary key shares the same Redis Cluster hash slot as the destination.
        import uuid
        temp = key + ":tmp:" + uuid.uuid4().hex
        try:
            if not items:
                await self.client.delete(key)
                return
            # Explicit bounded candidate materialization.
            mapping = {str(post_id): float(score) for post_id, score in items[-limit:]}
            await self.client.zadd(temp, mapping)
            await self.client.expire(temp, ttl_seconds)
            await self.client.rename(temp, key)
        except (Exception) as exc:
            logger.warning("Feed projection unavailable (%s)", type(exc).__name__)
            try:
                await self.client.delete(temp)
            except Exception:
                pass
