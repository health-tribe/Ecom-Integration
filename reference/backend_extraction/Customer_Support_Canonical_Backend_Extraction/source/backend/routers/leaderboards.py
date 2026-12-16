"""UCGE Phase 8 — Universal Leaderboards Router."""

from __future__ import annotations

from typing import Any, Literal, Optional
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field

from routers.challenges import get_current_user, require_admin_role
from services.leaderboard_engine import (
    LeaderboardNotFound,
    LeaderboardValidationError,
    compute_leaderboard_rankings,
    create_leaderboard,
    get_leaderboard_analytics,
    get_user_leaderboard_preference,
    list_leaderboards,
    set_leaderboard_active,
    update_leaderboard,
    upsert_user_leaderboard_preference,
    validate_leaderboard_config,
)

router = APIRouter()


class LeaderboardConfigPayload(BaseModel):
    model_config = ConfigDict(extra="forbid")

    code: str = Field(min_length=2, max_length=80)
    name: str = Field(min_length=1, max_length=160)
    description: Optional[str] = Field(default=None, max_length=500)
    scope: Literal["PLATFORM", "CHALLENGE"]
    challenge_id: Optional[UUID] = None
    config_version_id: Optional[UUID] = None
    metric_type: Literal[
        "STEPS",
        "NUTRITION",
        "WORKOUTS",
        "COMPLETED_ACTIVITIES",
        "COMPLETED_CHALLENGES",
        "ACTUAL_STREAK",
        "PROTECTED_STREAK",
        "XP",
        "CUSTOM_ACTIVITY",
    ]
    source_type: Optional[str] = Field(default=None, max_length=60)
    period_type: Literal["DAILY", "WEEKLY", "MONTHLY", "LIFETIME", "CHALLENGE_WINDOW"]
    sort_order: Literal["DESC", "ASC"] = "DESC"
    tie_breaker: Literal["EARLIEST_ACHIEVED", "COMPLETED_CHALLENGES", "XP", "USER_ID"] = "EARLIEST_ACHIEVED"
    normalization_policy: Literal["NONE", "PERCENT_OF_TARGET"] = "NONE"
    eligibility_rules: dict[str, Any] = Field(default_factory=dict)
    is_active: bool = True
    is_visible: bool = True


class LeaderboardPreferencePayload(BaseModel):
    model_config = ConfigDict(extra="forbid")

    is_opted_in: bool = True
    display_mode: Literal["PUBLIC", "ANONYMOUS", "HIDDEN"] = "PUBLIC"


@router.get("")
def get_available_leaderboards(
    challenge_id: Optional[UUID] = None,
    user_id: str = Depends(get_current_user),
):
    return {
        "leaderboards": list_leaderboards(
            active_only=True,
            challenge_id=str(challenge_id) if challenge_id else None,
        )
    }


@router.get("/preferences")
def get_my_leaderboard_preferences(user_id: str = Depends(get_current_user)):
    return get_user_leaderboard_preference(user_id)


@router.put("/preferences")
def update_my_leaderboard_preferences(
    body: LeaderboardPreferencePayload,
    user_id: str = Depends(get_current_user),
):
    return upsert_user_leaderboard_preference(
        user_id,
        is_opted_in=body.is_opted_in,
        display_mode=body.display_mode,
    )


@router.get("/challenge/{challenge_id}")
def get_challenge_leaderboards(
    challenge_id: UUID,
    page: int = Query(1, ge=1),
    limit: int = Query(50, ge=1, le=100),
    user_id: str = Depends(get_current_user),
):
    lbs = list_leaderboards(active_only=True, challenge_id=str(challenge_id))
    results = [
        compute_leaderboard_rankings(lb["id"], viewer_user_id=user_id, page=page, limit=limit)
        for lb in lbs
    ]
    return {"challenge_id": str(challenge_id), "leaderboards": results}


@router.get("/admin")
def admin_list_leaderboards(
    challenge_id: Optional[UUID] = None,
    admin_id: str = Depends(require_admin_role),
):
    return {
        "leaderboards": list_leaderboards(
            active_only=False,
            challenge_id=str(challenge_id) if challenge_id else None,
        )
    }


@router.post("/admin", status_code=201)
def admin_create_leaderboard(
    body: LeaderboardConfigPayload,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return create_leaderboard(body.model_dump(), admin_id)
    except LeaderboardValidationError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc


@router.post("/admin/validate")
def admin_validate_leaderboard(
    body: LeaderboardConfigPayload,
    admin_id: str = Depends(require_admin_role),
):
    return validate_leaderboard_config(body.model_dump())


@router.put("/admin/{leaderboard_id}")
def admin_update_leaderboard(
    leaderboard_id: UUID,
    body: LeaderboardConfigPayload,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return update_leaderboard(str(leaderboard_id), body.model_dump())
    except LeaderboardNotFound as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except LeaderboardValidationError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc


@router.post("/admin/{leaderboard_id}/activate")
def admin_activate_leaderboard(
    leaderboard_id: UUID,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return set_leaderboard_active(str(leaderboard_id), True)
    except LeaderboardNotFound as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.post("/admin/{leaderboard_id}/deactivate")
def admin_deactivate_leaderboard(
    leaderboard_id: UUID,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return set_leaderboard_active(str(leaderboard_id), False)
    except LeaderboardNotFound as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.get("/admin/{leaderboard_id}/preview")
def admin_preview_leaderboard(
    leaderboard_id: UUID,
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=100),
    admin_id: str = Depends(require_admin_role),
):
    try:
        res = compute_leaderboard_rankings(str(leaderboard_id), page=page, limit=limit, include_inactive=True)
        return {"preview_only": True, **res}
    except LeaderboardNotFound as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.get("/admin/{leaderboard_id}/analytics")
def admin_leaderboard_analytics(
    leaderboard_id: UUID,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return get_leaderboard_analytics(str(leaderboard_id))
    except LeaderboardNotFound as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.get("/{leaderboard_id}/rankings")
def get_leaderboard_rankings(
    leaderboard_id: UUID,
    page: int = Query(1, ge=1),
    limit: int = Query(50, ge=1, le=100),
    nearby_window: int = Query(2, ge=0, le=10),
    user_id: str = Depends(get_current_user),
):
    try:
        return compute_leaderboard_rankings(
            str(leaderboard_id),
            viewer_user_id=user_id,
            page=page,
            limit=limit,
            nearby_window=nearby_window,
        )
    except LeaderboardNotFound as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.get("/{leaderboard_id}/me")
def get_my_leaderboard_position(
    leaderboard_id: UUID,
    nearby_window: int = Query(2, ge=0, le=10),
    user_id: str = Depends(get_current_user),
):
    try:
        res = compute_leaderboard_rankings(
            str(leaderboard_id),
            viewer_user_id=user_id,
            page=1,
            limit=1,
            nearby_window=nearby_window,
        )
        return {
            "leaderboard_id": str(leaderboard_id),
            "my_entry": res["my_entry"],
            "nearby": res["nearby"],
            "total_participants": res["total_participants"],
        }
    except LeaderboardNotFound as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
