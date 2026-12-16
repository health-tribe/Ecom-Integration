"""Admin-controlled Dynamic Discovery Filtering API router (Phase 2)."""
from __future__ import annotations

from typing import Optional
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query, Request

from repositories.discovery import DiscoveryError
from routers.admin import require_admin_role
from schemas.discovery import (
    DiscoveryDraftPreviewRequest,
    DiscoveryFilterCreate,
    DiscoveryFilterItemCreate,
    DiscoveryFilterItemUpdate,
    DiscoveryFilterUpdate,
    DiscoveryReorderRequest,
    DiscoverySavedPreviewRequest,
    DiscoveryVersionRequest,
)
from services import discovery_admin as svc
from services import discovery_engine as engine_svc

router = APIRouter()


def _cache(request: Request):
    return getattr(getattr(request.app, "state", None), "ht_cache", None)


def _raise_http(exc: DiscoveryError) -> None:
    raise HTTPException(
        status_code=exc.status_code,
        detail={"code": exc.code, "message": exc.message},
    ) from exc


# --- Static routes (registered before /{filter_id} dynamic routes) ---

@router.get("/registry")
async def get_discovery_registry(_admin_id: str = Depends(require_admin_role)):
    return svc.get_registry()


@router.get("/audit")
async def get_discovery_audit_logs(
    filter_id: Optional[UUID] = Query(default=None),
    limit: int = Query(default=50, ge=1, le=200),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    rows = await svc.list_audit_logs(
        filter_id=str(filter_id) if filter_id else None,
        limit=limit,
        offset=offset,
    )
    return {"items": rows, "limit": limit, "offset": offset}


@router.put("/filters/reorder")
async def reorder_discovery_filters(
    request: Request,
    body: DiscoveryReorderRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        items = [
            {"filter_id": str(item.filter_id), "expected_version": item.expected_version}
            for item in body.filters
        ]
        filters = await svc.reorder_filters(_cache(request), admin_id, items)
        return {"filters": filters}
    except DiscoveryError as exc:
        _raise_http(exc)


@router.post("/filters/preview")
async def preview_draft_discovery_filter(
    body: DiscoveryDraftPreviewRequest,
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await engine_svc.preview_draft_filter(body.model_dump())
    except DiscoveryError as exc:
        _raise_http(exc)


# --- Filter CRUD ---

@router.post("/filters", status_code=201)
async def create_discovery_filter(
    request: Request,
    body: DiscoveryFilterCreate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.create_filter(_cache(request), admin_id, body.model_dump())
    except DiscoveryError as exc:
        _raise_http(exc)


@router.get("/filters")
async def list_discovery_filters(
    include_deleted: bool = Query(default=False),
    _admin_id: str = Depends(require_admin_role),
):
    filters = await svc.list_filters(include_deleted=include_deleted)
    return {"filters": filters}


@router.get("/filters/{filter_id}")
async def get_discovery_filter(
    filter_id: UUID,
    include_deleted: bool = Query(default=False),
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.get_filter(str(filter_id), include_deleted=include_deleted)
    except DiscoveryError as exc:
        _raise_http(exc)


@router.post("/filters/{filter_id}/preview")
async def preview_saved_discovery_filter(
    filter_id: UUID,
    body: DiscoverySavedPreviewRequest = DiscoverySavedPreviewRequest(),
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await engine_svc.preview_saved_filter(
            str(filter_id), page=body.page, limit=body.limit
        )
    except DiscoveryError as exc:
        _raise_http(exc)


@router.patch("/filters/{filter_id}")
async def update_discovery_filter(
    filter_id: UUID,
    request: Request,
    body: DiscoveryFilterUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.update_filter(
            _cache(request),
            str(filter_id),
            admin_id,
            body.model_dump(exclude_unset=True),
        )
    except DiscoveryError as exc:
        _raise_http(exc)


@router.delete("/filters/{filter_id}")
async def delete_discovery_filter(
    filter_id: UUID,
    request: Request,
    expected_version: int = Query(..., ge=1),
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.soft_delete_filter(_cache(request), str(filter_id), admin_id, expected_version)
    except DiscoveryError as exc:
        _raise_http(exc)


@router.patch("/filters/{filter_id}/activate")
async def activate_discovery_filter(
    filter_id: UUID,
    request: Request,
    body: DiscoveryVersionRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.activate_filter(_cache(request), str(filter_id), admin_id, body.expected_version)
    except DiscoveryError as exc:
        _raise_http(exc)


@router.patch("/filters/{filter_id}/deactivate")
async def deactivate_discovery_filter(
    filter_id: UUID,
    request: Request,
    body: DiscoveryVersionRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.deactivate_filter(_cache(request), str(filter_id), admin_id, body.expected_version)
    except DiscoveryError as exc:
        _raise_http(exc)


# --- Content Mapping CRUD ---

@router.get("/filters/{filter_id}/items")
async def list_discovery_filter_items(
    filter_id: UUID,
    _admin_id: str = Depends(require_admin_role),
):
    try:
        items = await svc.list_filter_items(str(filter_id))
        return {"items": items}
    except DiscoveryError as exc:
        _raise_http(exc)


@router.post("/filters/{filter_id}/items", status_code=201)
async def add_discovery_filter_item(
    filter_id: UUID,
    request: Request,
    body: DiscoveryFilterItemCreate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.add_filter_item(
            _cache(request),
            str(filter_id),
            admin_id,
            body.model_dump(),
        )
    except DiscoveryError as exc:
        _raise_http(exc)


@router.patch("/filters/{filter_id}/items/{item_id}")
async def update_discovery_filter_item(
    filter_id: UUID,
    item_id: UUID,
    request: Request,
    body: DiscoveryFilterItemUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.update_filter_item(
            _cache(request),
            str(filter_id),
            str(item_id),
            admin_id,
            body.model_dump(),
        )
    except DiscoveryError as exc:
        _raise_http(exc)


@router.delete("/filters/{filter_id}/items/{item_id}")
async def delete_discovery_filter_item(
    filter_id: UUID,
    item_id: UUID,
    request: Request,
    expected_version: int = Query(..., ge=1),
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.remove_filter_item(
            _cache(request),
            str(filter_id),
            str(item_id),
            admin_id,
            expected_version,
        )
    except DiscoveryError as exc:
        _raise_http(exc)
