"""Admin API router for Phase 2A — Minimal Inventory Management."""
from __future__ import annotations

from uuid import UUID

from fastapi import APIRouter, Depends, Query

from repositories.commerce_catalog import CommerceError
from routers.admin import require_admin_role
from routers.commerce_admin_catalog import (
    _AUTH_RESPONSES,
    _MUTATE_RESPONSES,
    _READ_ITEM_RESPONSES,
    _raise_http,
)
from schemas.commerce_inventory import InventoryAdjustRequest
from services import commerce_inventory as svc

router = APIRouter(responses=_AUTH_RESPONSES)


@router.get("/{listing_id}", responses=_READ_ITEM_RESPONSES)
async def get_listing_inventory(
    listing_id: UUID,
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.get_inventory_balance(str(listing_id))
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/{listing_id}/adjust", responses=_MUTATE_RESPONSES)
async def adjust_listing_inventory(
    listing_id: UUID,
    body: InventoryAdjustRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.adjust_inventory(
            str(listing_id),
            admin_id,
            delta=body.delta,
            action=body.action,
            reason=body.reason,
            expected_version=body.expected_version,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/{listing_id}/ledger", responses=_READ_ITEM_RESPONSES)
async def get_listing_inventory_ledger(
    listing_id: UUID,
    limit: int = Query(default=50, ge=1, le=200),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.list_inventory_ledger(str(listing_id), limit=limit, offset=offset)
    except CommerceError as exc:
        _raise_http(exc)
