"""User-facing Dynamic Discovery Filtering API router (Phase 4)."""
from __future__ import annotations

from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response

from auth_deps import get_current_user
from repositories.discovery import DiscoveryError
from services import discovery as svc

router = APIRouter()


def _cache(request: Request):
    return getattr(getattr(request.app, "state", None), "ht_cache", None)


def _raise_http(exc: DiscoveryError) -> None:
    raise HTTPException(
        status_code=exc.status_code,
        detail={"code": exc.code, "message": exc.message},
    ) from exc


@router.get("/filters")
async def list_discovery_filters(
    request: Request,
    response: Response,
    user_id: str = Depends(get_current_user),
):
    response.headers["Cache-Control"] = "private, no-store"
    try:
        return await svc.list_active_filters(_cache(request), user_id)
    except DiscoveryError as exc:
        _raise_http(exc)


@router.get("/filters/{filter_id}/content")
async def get_discovery_filter_content(
    filter_id: UUID,
    response: Response,
    page: int = Query(default=1, ge=1, le=100),
    limit: int = Query(default=20, ge=1, le=50),
    user_id: str = Depends(get_current_user),
):
    response.headers["Cache-Control"] = "private, no-store"
    try:
        return await svc.get_filter_content(
            user_id, str(filter_id), page=page, limit=limit
        )
    except DiscoveryError as exc:
        _raise_http(exc)


@router.get("/profiles/{user_id}/stories/latest")
async def get_discovery_profile_latest_story(
    user_id: UUID,
    response: Response,
    viewer_id: str = Depends(get_current_user),
):
    response.headers["Cache-Control"] = "private, no-store"
    try:
        return await svc.get_latest_story_for_profile(
            viewer_id=viewer_id, target_user_id=str(user_id)
        )
    except DiscoveryError as exc:
        _raise_http(exc)
