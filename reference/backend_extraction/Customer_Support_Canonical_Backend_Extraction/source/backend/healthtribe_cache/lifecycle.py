"""Opt-in GLIDE startup for the new cache layer; legacy redis_client remains unchanged.

Set HT_GLIDE_CONNECT_ENABLED=true to establish a connection.
HT_CACHE_ENABLED=true separately activates cache-aside behavior in CacheService.
"""
from __future__ import annotations

from contextlib import asynccontextmanager
import logging
import os

from healthtribe_cache.core import CacheService, CacheSettings
from healthtribe_cache.glide_compat import GlideCacheCompat
from healthtribe_cache.glide_driver import GlideDriver, GlideSettings
from integrations.storage import validate_storage_configuration

logger = logging.getLogger(__name__)


@asynccontextmanager
async def valkey_lifespan(app):
    validate_storage_configuration()
    driver = None
    settings = CacheSettings.from_env()
    app.state.ht_cache = CacheService(None, settings)
    app.state.ht_glide_connected = False
    should_connect = os.getenv("HT_GLIDE_CONNECT_ENABLED", "false").lower() == "true"
    if settings.enabled and not should_connect:
        logger.warning("HT_CACHE_ENABLED is true but GLIDE connection flag is off; using DB fallback")
    if should_connect:
        try:
            driver = await GlideDriver.connect(GlideSettings.from_env())
            response = await driver.ping()
            if str(response).upper() != "PONG":
                raise ConnectionError("Valkey PING did not return PONG")
            app.state.ht_cache = CacheService(GlideCacheCompat(driver), settings)
            app.state.ht_glide_connected = True
            logger.info("Valkey GLIDE connection established")
        except Exception as exc:
            logger.warning("Valkey unavailable at startup (%s): DB fallback active", type(exc).__name__)
            if driver is not None:
                try:
                    await driver.close()
                except Exception:
                    logger.warning("Failed to close failed GLIDE connection")
                driver = None
    try:
        yield
    finally:
        if driver is not None:
            await driver.close()
