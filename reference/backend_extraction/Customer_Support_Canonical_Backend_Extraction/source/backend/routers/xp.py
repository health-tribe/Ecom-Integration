"""User & Admin APIs for the Universal XP & Rank Progression Engine."""

from __future__ import annotations

from typing import Optional
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query
import psycopg2
from pydantic import BaseModel, ConfigDict, Field

from auth_deps import get_current_user
from routers.admin import require_admin_role
from services.xp_service import (
    RankValidationError,
    create_rank_definition,
    get_user_rank_history,
    get_xp_summary,
    list_rank_definitions,
    list_xp_transactions,
    update_rank_definition,
)

router = APIRouter()


class RankCreateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    rank_code: str = Field(min_length=1, max_length=60, pattern=r"^[A-Z][A-Z0-9_]*$")
    rank_name: str = Field(min_length=1, max_length=120)
    rank_level: int = Field(gt=0)
    display_order: int = Field(default=0, ge=0)
    min_xp: int = Field(ge=0)
    description: Optional[str] = Field(default=None, max_length=500)
    icon_key: Optional[str] = Field(default=None, max_length=255)
    badge_key: Optional[str] = Field(default=None, max_length=255)
    image_url: Optional[str] = Field(default=None, max_length=500)
    is_active: bool = True


class RankUpdateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    rank_name: Optional[str] = Field(default=None, min_length=1, max_length=120)
    rank_level: Optional[int] = Field(default=None, gt=0)
    display_order: Optional[int] = Field(default=None, ge=0)
    min_xp: Optional[int] = Field(default=None, ge=0)
    description: Optional[str] = Field(default=None, max_length=500)
    icon_key: Optional[str] = Field(default=None, max_length=255)
    badge_key: Optional[str] = Field(default=None, max_length=255)
    image_url: Optional[str] = Field(default=None, max_length=500)
    is_active: Optional[bool] = None


# --- User Endpoints ---

@router.get("/summary")
def get_my_xp_summary(user_id: str = Depends(get_current_user)):
    return get_xp_summary(str(user_id))


@router.get("/transactions")
def list_my_xp_transactions(
    transaction_type: Optional[str] = Query(default=None),
    source_type: Optional[str] = Query(default=None),
    limit: int = Query(default=20, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    user_id: str = Depends(get_current_user),
):
    return list_xp_transactions(
        str(user_id),
        transaction_type=transaction_type,
        source_type=source_type,
        limit=limit,
        offset=offset,
    )


@router.get("/rank")
def get_my_rank_progression(user_id: str = Depends(get_current_user)):
    summary = get_xp_summary(str(user_id))
    return {
        "user_id": summary["user_id"],
        "total_xp": summary["total_xp"],
        "current_rank": summary["current_rank"],
        "next_rank": summary["next_rank"],
        "remaining_xp_to_next": summary["remaining_xp_to_next"],
        "progress_percentage": summary["progress_percentage"],
        "is_max_rank": summary["is_max_rank"],
    }


@router.get("/ranks")
def list_active_ranks(user_id: str = Depends(get_current_user)):
    return {"ranks": list_rank_definitions(include_inactive=False)}


@router.get("/rank/history")
def get_my_rank_history(
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    user_id: str = Depends(get_current_user),
):
    return get_user_rank_history(str(user_id), limit=limit, offset=offset)


# --- Admin Endpoints ---

@router.get("/admin/ranks")
def admin_list_ranks(
    include_inactive: bool = Query(default=True),
    admin_user_id: str = Depends(require_admin_role),
):
    return {"ranks": list_rank_definitions(include_inactive=include_inactive)}


@router.post("/admin/ranks", status_code=201)
def admin_create_rank(
    body: RankCreateRequest,
    admin_user_id: str = Depends(require_admin_role),
):
    try:
        return create_rank_definition(body.model_dump())
    except RankValidationError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc
    except psycopg2.IntegrityError as exc:
        raise HTTPException(status_code=409, detail="Duplicate rank_code or rank_level") from exc


@router.put("/admin/ranks/{rank_id}")
def admin_update_rank(
    rank_id: UUID,
    body: RankUpdateRequest,
    admin_user_id: str = Depends(require_admin_role),
):
    updates = body.model_dump(exclude_unset=True)
    if not updates:
        raise HTTPException(status_code=422, detail="No fields provided to update")
    try:
        row = update_rank_definition(str(rank_id), updates)
    except RankValidationError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc
    except psycopg2.IntegrityError as exc:
        raise HTTPException(status_code=409, detail="Duplicate rank_level") from exc
    if row is None:
        raise HTTPException(status_code=404, detail="Rank not found")
    return row


@router.get("/admin/users/{target_user_id}/summary")
def admin_inspect_user_xp_summary(
    target_user_id: UUID,
    admin_user_id: str = Depends(require_admin_role),
):
    return get_xp_summary(str(target_user_id))


@router.get("/admin/users/{target_user_id}/transactions")
def admin_inspect_user_xp_transactions(
    target_user_id: UUID,
    transaction_type: Optional[str] = Query(default=None),
    source_type: Optional[str] = Query(default=None),
    limit: int = Query(default=20, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    admin_user_id: str = Depends(require_admin_role),
):
    return list_xp_transactions(
        str(target_user_id),
        transaction_type=transaction_type,
        source_type=source_type,
        limit=limit,
        offset=offset,
    )


@router.get("/admin/users/{target_user_id}/rank-history")
def admin_inspect_user_rank_history(
    target_user_id: UUID,
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    admin_user_id: str = Depends(require_admin_role),
):
    return get_user_rank_history(str(target_user_id), limit=limit, offset=offset)
