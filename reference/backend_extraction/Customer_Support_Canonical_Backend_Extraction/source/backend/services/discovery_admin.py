"""Service layer for Admin Discovery CRUD, validation, cache invalidation, and registry."""
from __future__ import annotations

from typing import Any, Optional

from starlette.concurrency import run_in_threadpool

from canonical_identity import CanonicalIdentityLookupError, resolve_many_to_canonical_strict
from repositories import discovery as repo
from schemas.discovery import DISCOVERY_RUNTIME_READY, REGISTRY


def _canonical_admin_id(admin_id: str) -> str:
    try:
        return resolve_many_to_canonical_strict([admin_id])[admin_id]
    except CanonicalIdentityLookupError as exc:
        raise repo.DiscoveryValidationError(
            "Administrator canonical identity unavailable", status_code=503
        ) from exc


async def invalidate_discovery_filter_cache(cache: Any) -> None:
    """Invalidate shared filter-tab metadata cache strictly after DB commit."""
    if cache is None or not getattr(cache.settings, "enabled", False) or cache.client is None:
        return
    await cache.invalidate(cache.keys.discovery_filters_active())


def get_registry() -> dict[str, Any]:
    return REGISTRY


async def create_filter(cache: Any, admin_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    created = await run_in_threadpool(repo.create_filter, actor, payload)
    await invalidate_discovery_filter_cache(cache)
    return created


async def list_filters(*, include_deleted: bool = False) -> list[dict[str, Any]]:
    return await run_in_threadpool(repo.list_filters, include_deleted=include_deleted)


async def get_filter(filter_id: str, *, include_deleted: bool = False) -> dict[str, Any]:
    return await run_in_threadpool(repo.get_filter, filter_id, include_deleted=include_deleted)


async def update_filter(cache: Any, filter_id: str, admin_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    updated = await run_in_threadpool(repo.update_filter, filter_id, actor, payload)
    await invalidate_discovery_filter_cache(cache)
    return updated


async def soft_delete_filter(cache: Any, filter_id: str, admin_id: str, expected_version: int) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    deleted = await run_in_threadpool(repo.soft_delete_filter, filter_id, actor, expected_version)
    await invalidate_discovery_filter_cache(cache)
    return deleted


async def activate_filter(cache: Any, filter_id: str, admin_id: str, expected_version: int) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    activated = await run_in_threadpool(
        repo.activate_filter, filter_id, actor, expected_version, runtime_ready=DISCOVERY_RUNTIME_READY
    )
    await invalidate_discovery_filter_cache(cache)
    return activated


async def deactivate_filter(cache: Any, filter_id: str, admin_id: str, expected_version: int) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    deactivated = await run_in_threadpool(repo.deactivate_filter, filter_id, actor, expected_version)
    await invalidate_discovery_filter_cache(cache)
    return deactivated


async def reorder_filters(cache: Any, admin_id: str, ordered_items: list[dict[str, Any]]) -> list[dict[str, Any]]:
    actor = _canonical_admin_id(admin_id)
    rows = await run_in_threadpool(repo.reorder_filters, actor, ordered_items)
    await invalidate_discovery_filter_cache(cache)
    return rows


async def list_filter_items(filter_id: str) -> list[dict[str, Any]]:
    return await run_in_threadpool(repo.list_filter_items, filter_id)


async def add_filter_item(cache: Any, filter_id: str, admin_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    item = await run_in_threadpool(repo.add_filter_item, filter_id, actor, payload)
    await invalidate_discovery_filter_cache(cache)
    return item


async def update_filter_item(
    cache: Any, filter_id: str, item_id: str, admin_id: str, payload: dict[str, Any]
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    item = await run_in_threadpool(repo.update_filter_item, filter_id, item_id, actor, payload)
    await invalidate_discovery_filter_cache(cache)
    return item


async def remove_filter_item(
    cache: Any, filter_id: str, item_id: str, admin_id: str, expected_version: int
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    result = await run_in_threadpool(repo.remove_filter_item, filter_id, item_id, actor, expected_version)
    await invalidate_discovery_filter_cache(cache)
    return result


async def list_audit_logs(
    *, filter_id: Optional[str] = None, limit: int = 50, offset: int = 0
) -> list[dict[str, Any]]:
    return await run_in_threadpool(repo.list_audit_logs, filter_id=filter_id, limit=limit, offset=offset)
