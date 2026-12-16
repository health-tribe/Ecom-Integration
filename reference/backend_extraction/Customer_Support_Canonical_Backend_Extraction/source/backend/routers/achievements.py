"""UCGE Phase 8 — Universal Achievements Router."""

from __future__ import annotations

from typing import Any, Literal, Optional
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, ConfigDict, Field

from routers.challenges import get_current_user, require_admin_role
from services.achievement_engine import (
    AchievementNotFound,
    AchievementValidationError,
    create_achievement,
    evaluate_user_achievements,
    get_achievement_analytics,
    get_user_achievement_progress,
    get_user_unlocked_achievements,
    list_achievements,
    preview_achievement,
    set_achievement_active,
    update_achievement,
    validate_achievement_config,
)

router = APIRouter()


class AchievementConfigPayload(BaseModel):
    model_config = ConfigDict(extra="forbid")

    code: str = Field(min_length=2, max_length=80)
    name: str = Field(min_length=1, max_length=160)
    description: Optional[str] = Field(default=None, max_length=500)
    icon: Optional[str] = Field(default=None, max_length=200)
    eligibility_rules: dict[str, Any] = Field(default_factory=dict)
    rule_ast: dict[str, Any]
    evaluation_period: Literal["DAILY", "WEEKLY", "MONTHLY", "LIFETIME"] = "LIFETIME"
    repeatable: bool = False
    max_unlocks: Optional[int] = Field(default=None, ge=1)
    gold_amount: int = Field(default=0, ge=0)
    silver_amount: int = Field(default=0, ge=0)
    xp_amount: int = Field(default=0, ge=0)
    reversal_policy: Literal["RETAIN", "REVERSE"] = "RETAIN"
    is_active: bool = True
    is_visible: bool = True


class AchievementPreviewPayload(BaseModel):
    model_config = ConfigDict(extra="forbid")

    activity_totals: dict[str, float] = Field(default_factory=dict)
    activity_counts: dict[str, int] = Field(default_factory=dict)
    completed_challenges: int = 0
    actual_streak: int = 0
    protected_streak: int = 0
    total_xp: int = 0
    rank_order: int = 0


@router.get("")
def get_available_achievements(user_id: str = Depends(get_current_user)):
    return {"achievements": list_achievements(active_only=True)}


@router.get("/progress")
def get_my_achievement_progress(user_id: str = Depends(get_current_user)):
    return get_user_achievement_progress(user_id)


@router.post("/evaluate")
def trigger_my_achievement_evaluation(user_id: str = Depends(get_current_user)):
    return evaluate_user_achievements(user_id)


@router.get("/unlocked")
def get_my_unlocked_achievements(user_id: str = Depends(get_current_user)):
    return {"items": get_user_unlocked_achievements(user_id)}


@router.get("/admin")
def admin_list_achievements(admin_id: str = Depends(require_admin_role)):
    return {"achievements": list_achievements(active_only=False)}


@router.post("/admin", status_code=201)
def admin_create_achievement(
    body: AchievementConfigPayload,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return create_achievement(body.model_dump(), admin_id)
    except AchievementValidationError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc


@router.post("/admin/validate")
def admin_validate_achievement(
    body: AchievementConfigPayload,
    admin_id: str = Depends(require_admin_role),
):
    return validate_achievement_config(body.model_dump())


@router.put("/admin/{achievement_id}")
def admin_update_achievement(
    achievement_id: UUID,
    body: AchievementConfigPayload,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return update_achievement(str(achievement_id), body.model_dump())
    except AchievementNotFound as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except AchievementValidationError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc


@router.post("/admin/{achievement_id}/activate")
def admin_activate_achievement(
    achievement_id: UUID,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return set_achievement_active(str(achievement_id), True)
    except AchievementNotFound as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.post("/admin/{achievement_id}/deactivate")
def admin_deactivate_achievement(
    achievement_id: UUID,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return set_achievement_active(str(achievement_id), False)
    except AchievementNotFound as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.post("/admin/{achievement_id}/preview")
def admin_preview_achievement(
    achievement_id: UUID,
    body: AchievementPreviewPayload,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return preview_achievement(str(achievement_id), body.model_dump())
    except AchievementNotFound as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.get("/admin/{achievement_id}/analytics")
def admin_achievement_analytics(
    achievement_id: UUID,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return get_achievement_analytics(str(achievement_id))
    except AchievementNotFound as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
