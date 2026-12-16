"""Native async Valkey GLIDE driver. Explicit startup/close; no imports on Windows until connect()."""
from __future__ import annotations
import os
from dataclasses import dataclass
from urllib.parse import urlparse

@dataclass(frozen=True)
class GlideSettings:
    host: str
    port: int = 6379
    tls: bool = True
    request_timeout_ms: int = 1500

    @classmethod
    def from_env(cls):
        url = os.environ.get('REDIS_URL', '').strip()
        if not url:
            raise ValueError('REDIS_URL is missing')
        parsed = urlparse(url)
        if parsed.scheme != 'rediss' or not parsed.hostname:
            raise ValueError('GLIDE requires a rediss:// TLS URL')
        if parsed.username or parsed.password or parsed.path not in ('', '/') or parsed.query or parsed.fragment:
            raise ValueError('URL credentials, database paths and query parameters are not supported by this bootstrap')
        return cls(parsed.hostname, parsed.port or 6379)


class GlideDriver:
    """Cluster client lifecycle and tested primitive operations (not redis-py compatible)."""
    def __init__(self, client):
        self._client = client

    @classmethod
    async def connect(cls, settings: GlideSettings):
        # Lazy import makes unit testing and development on Windows possible.
        from glide import GlideClusterClient, GlideClusterClientConfiguration, NodeAddress
        config = GlideClusterClientConfiguration(
            [NodeAddress(settings.host, settings.port)],
            use_tls=settings.tls,
            request_timeout=settings.request_timeout_ms,
        )
        return cls(await GlideClusterClient.create(config))

    async def ping(self):
        result = await self._client.ping()
        return result.decode() if isinstance(result, bytes) else result

    async def get(self, key: str):
        value = await self._client.get(key)
        return value.decode('utf-8') if isinstance(value, bytes) else value

    async def set_ttl(self, key: str, value: str, seconds: int):
        if not 1 <= seconds <= 86400:
            raise ValueError('TTL outside allowed range')
        # GLIDE exposes SetOptions conditional expiry (not redis-py's ex keyword).
        from glide_shared.commands.core_options import ExpirySet, ExpiryType
        return await self._client.set(
            key,
            value,
            expiry=ExpirySet(ExpiryType.SEC, seconds),
        )

    async def delete(self, key: str):
        return await self._client.delete([key])

    async def command(self, *args: str):
        """Single-key Valkey command. No arbitrary user-supplied command names."""
        return await self._client.custom_command(list(args))

    async def close(self):
        await self._client.close()
