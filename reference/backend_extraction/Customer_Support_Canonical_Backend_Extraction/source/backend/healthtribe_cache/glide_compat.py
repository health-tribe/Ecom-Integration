"""Compatibility adapter from HealthTribe CacheService operations to GlideDriver."""
from __future__ import annotations


class GlideCacheCompat:
    def __init__(self, driver):
        self.driver = driver

    async def get(self, key: str):
        return await self.driver.get(key)

    async def set(self, key: str, value: str, *, ex: int):
        return await self.driver.set_ttl(key, value, ex)

    async def delete(self, *keys: str):
        removed = 0
        for key in keys:
            removed += int(await self.driver.delete(key))
        return removed

    async def zadd(self, key: str, mapping: dict[str, float]):
        if not mapping:
            return 0
        args = ["ZADD", key]
        for member, score in mapping.items():
            args.extend((str(float(score)), member))
        return int(await self.driver.command(*args))

    async def zrevrange(self, key: str, start: int, stop: int):
        return await self.driver.command("ZREVRANGE", key, str(start), str(stop))

    async def expire(self, key: str, seconds: int):
        if not 1 <= seconds <= 86400:
            raise ValueError("TTL outside allowed range")
        return await self.driver.command("EXPIRE", key, str(seconds))

    async def rename(self, source: str, destination: str):
        # Source and destination must share a cluster hash slot.
        return await self.driver.command("RENAME", source, destination)

    async def sadd(self, key: str, *members: str):
        if not members:
            return 0
        return await self.driver.command("SADD", key, *members)

    async def smembers(self, key: str):
        return await self.driver.command("SMEMBERS", key)

    async def srem(self, key: str, *members: str):
        if not members:
            return 0
        return await self.driver.command("SREM", key, *members)

    async def hset(self, key: str, mapping: dict[str, str]):
        if not mapping:
            return 0
        args = ["HSET", key]
        for field, value in mapping.items():
            args.extend((field, value))
        return await self.driver.command(*args)

    async def hgetall(self, key: str):
        return await self.driver.command("HGETALL", key)
