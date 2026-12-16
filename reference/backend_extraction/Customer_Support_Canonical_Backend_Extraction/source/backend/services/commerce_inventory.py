"""Service layer for Phase 2A — Minimal Inventory Management."""
from __future__ import annotations

from typing import Any, Optional

from starlette.concurrency import run_in_threadpool

from canonical_identity import CanonicalIdentityLookupError, resolve_many_to_canonical_strict
from repositories import commerce_inventory as repo
from repositories.commerce_catalog import CommerceValidationError
from services.commerce_catalog import _canonical_admin_id


def _canonical_user_id(user_id: str) -> str:
    try:
        return resolve_many_to_canonical_strict([user_id])[user_id]
    except CanonicalIdentityLookupError as exc:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "User canonical identity unavailable",
            status_code=503,
        ) from exc


async def get_inventory_balance(listing_id: str) -> dict[str, Any]:
    return await run_in_threadpool(repo.get_inventory_balance, listing_id)


async def adjust_inventory(
    listing_id: str,
    admin_id: str,
    *,
    delta: int,
    action: str,
    reason: Optional[str] = None,
    expected_version: Optional[int] = None,
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.adjust_inventory,
        listing_id,
        actor,
        delta=delta,
        action=action,
        reason=reason,
        expected_version=expected_version,
    )


async def list_inventory_ledger(listing_id: str, *, limit: int = 50, offset: int = 0) -> dict[str, Any]:
    return await run_in_threadpool(repo.list_inventory_ledger, listing_id, limit=limit, offset=offset)


async def reserve_stock(
    listing_id: str,
    user_id: str,
    quantity: int,
    idempotency_key: str,
    ttl_minutes: int = 10,
) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(
        repo.reserve_stock,
        listing_id,
        canonical_user,
        quantity,
        idempotency_key,
        ttl_minutes,
    )


async def commit_reservation(reservation_id: str, actor_user_id: str) -> dict[str, Any]:
    canonical_actor = await run_in_threadpool(_canonical_user_id, actor_user_id)
    return await run_in_threadpool(repo.commit_reservation, reservation_id, canonical_actor)


async def release_reservation(
    reservation_id: str, actor_user_id: str, reason: Optional[str] = None
) -> dict[str, Any]:
    canonical_actor = await run_in_threadpool(_canonical_user_id, actor_user_id)
    return await run_in_threadpool(repo.release_reservation, reservation_id, canonical_actor, reason)
