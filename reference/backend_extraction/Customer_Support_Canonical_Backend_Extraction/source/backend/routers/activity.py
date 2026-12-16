"""Daily step synchronization and query endpoints (/api/v1/activity)."""

from __future__ import annotations

from datetime import date, datetime, timedelta, timezone
import logging
import os
from typing import Any, Literal
from zoneinfo import ZoneInfo, available_timezones

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field, StrictInt, field_validator

from auth_deps import get_current_user
from repositories.activity import (
    StepSnapshotConflictError,
    get_user_daily_steps_range,
    upsert_user_daily_steps,
)
import services.official_challenge_activity as _challenge_activity_svc
from services.official_challenge_activity import reconcile_step_challenges

logger = logging.getLogger("healthtribe.activity")

router = APIRouter()

_AVAILABLE_TIMEZONES = available_timezones()
_MAX_HISTORY_RANGE_DAYS = 90
_CLOCK_SKEW_TOLERANCE = timedelta(minutes=5)


def get_max_daily_steps() -> int:
    try:
        val = int(os.environ.get("STEP_SYNC_MAX_DAILY_STEPS", "200000"))
        return max(1000, val)
    except ValueError:
        return 200000


def get_max_backdate_days() -> int:
    try:
        val = int(os.environ.get("STEP_SYNC_MAX_BACKDATE_DAYS", "7"))
        return max(0, val)
    except ValueError:
        return 7


def _validate_iana_timezone(value: str) -> str:
    tz_name = (value or "").strip()
    if not tz_name or tz_name not in _AVAILABLE_TIMEZONES:
        raise ValueError("Invalid or unsupported IANA timezone")
    try:
        ZoneInfo(tz_name)
    except Exception as exc:
        raise ValueError("Invalid or unsupported IANA timezone") from exc
    return tz_name


class StepSyncRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    date: date
    steps: StrictInt = Field(ge=0)
    source: Literal["HEALTH_CONNECT", "APPLE_HEALTHKIT"]
    timezone: str = Field(min_length=1, max_length=100)
    recorded_at: datetime

    @field_validator("date", mode="before")
    @classmethod
    def reject_datetime_as_date(cls, value: Any) -> Any:
        if isinstance(value, datetime):
            raise ValueError("date must be YYYY-MM-DD, not a datetime")
        if isinstance(value, str) and ("T" in value or " " in value):
            raise ValueError("date must be YYYY-MM-DD, not a timestamp")
        return value

    @field_validator("timezone")
    @classmethod
    def check_timezone(cls, value: str) -> str:
        return _validate_iana_timezone(value)

    @field_validator("steps")
    @classmethod
    def check_steps_ceiling(cls, value: int) -> int:
        max_steps = get_max_daily_steps()
        if value > max_steps:
            raise ValueError(f"steps must not exceed daily threshold of {max_steps}")
        return value

    @field_validator("recorded_at")
    @classmethod
    def check_recorded_at_aware(cls, value: datetime) -> datetime:
        if value.tzinfo is None or value.utcoffset() is None:
            raise ValueError("recorded_at must be timezone-aware ISO-8601 datetime")
        return value


def _reconcile_steps_after_sync(
    user_id: str,
    target_date: date,
) -> tuple[list[dict[str, Any]], bool]:
    """Best-effort inline step challenge reconciliation with 1 immediate retry."""
    for attempt in (1, 2):
        try:
            updates = reconcile_step_challenges(user_id=user_id, target_date=target_date)
            return updates, False
        except Exception as exc:
            if attempt == 1:
                logger.warning(
                    "Step challenge reconciliation attempt 1 failed for %s (%s); retrying: %s",
                    user_id,
                    target_date,
                    exc,
                )
            else:
                logger.warning(
                    "Step challenge reconciliation failed after retry for %s (%s): %s",
                    user_id,
                    target_date,
                    exc,
                )
    return [], True


@router.post("/steps/sync")
def sync_daily_steps(
    body: StepSyncRequest,
    user_id: str = Depends(get_current_user),
):
    """Synchronize an authoritative cumulative daily step snapshot for the authenticated user."""
    tz = ZoneInfo(body.timezone)
    now_utc = _challenge_activity_svc.current_utc_now()
    today_local = now_utc.astimezone(tz).date()

    if body.recorded_at > now_utc + _CLOCK_SKEW_TOLERANCE:
        raise HTTPException(status_code=422, detail="recorded_at cannot be in the future")

    if body.date > today_local:
        raise HTTPException(status_code=422, detail="Future activity dates are not allowed")

    recorded_local_date = body.recorded_at.astimezone(tz).date()
    if recorded_local_date != body.date:
        raise HTTPException(
            status_code=422,
            detail="recorded_at date does not match activity date in the provided timezone",
        )

    max_backdate = get_max_backdate_days()
    if (today_local - body.date).days > max_backdate:
        raise HTTPException(
            status_code=422,
            detail=f"Activity date exceeds {max_backdate}-day synchronization window",
        )

    try:
        stored, sync_status = upsert_user_daily_steps(
            user_id=str(user_id),
            activity_date=body.date,
            steps=int(body.steps),
            source=body.source,
            timezone_name=body.timezone,
            recorded_at=body.recorded_at,
        )
    except StepSnapshotConflictError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc

    challenge_updates, reconcile_pending = _reconcile_steps_after_sync(
        str(user_id), body.date
    )
    if reconcile_pending:
        sync_status = "SYNCED_PENDING_RECONCILIATION"

    from services.achievement_engine import trigger_automatic_achievement_evaluation
    trigger_automatic_achievement_evaluation(
        str(user_id),
        event_type="ACTIVITY_SYNC",
        source_type="STEP_COUNT",
        timezone_name=body.timezone,
    )

    return {
        "success": True,
        "date": stored["date"],
        "steps": stored["steps"],
        "source": stored["source"],
        "timezone": stored["timezone"],
        "recorded_at": stored["recorded_at"],
        "last_synced_at": stored["last_synced_at"],
        "sync_status": sync_status,
        "challenge_updates": challenge_updates,
    }


@router.get("/steps/today")
def get_today_steps(
    timezone_name: str = Query(default="Asia/Kolkata", alias="timezone"),
    user_id: str = Depends(get_current_user),
):
    """Return today's authoritative step snapshot, distinguishing 0 steps from unsynced."""
    try:
        tz_clean = _validate_iana_timezone(timezone_name)
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc

    today_local = _challenge_activity_svc.current_utc_now().astimezone(ZoneInfo(tz_clean)).date()
    rows = get_user_daily_steps_range(
        user_id=str(user_id), start_date=today_local, end_date=today_local
    )
    row = rows.get(today_local)
    if row is None:
        return {
            "date": today_local.isoformat(),
            "steps": None,
            "source": None,
            "timezone": tz_clean,
            "recorded_at": None,
            "last_synced_at": None,
            "has_data": False,
        }

    return {
        "date": row["date"],
        "steps": row["steps"],
        "source": row["source"],
        "timezone": row["timezone"],
        "recorded_at": row["recorded_at"],
        "last_synced_at": row["last_synced_at"],
        "has_data": True,
    }


@router.get("/steps/history")
def get_steps_history(
    start_date: date = Query(...),
    end_date: date = Query(...),
    user_id: str = Depends(get_current_user),
):
    """Return chronologically ordered daily step snapshots across a bounded date range."""
    if start_date > end_date:
        raise HTTPException(status_code=422, detail="start_date must be <= end_date")

    total_days = (end_date - start_date).days + 1
    if total_days > _MAX_HISTORY_RANGE_DAYS:
        raise HTTPException(
            status_code=422,
            detail=f"Date range must not exceed {_MAX_HISTORY_RANGE_DAYS} days",
        )

    rows = get_user_daily_steps_range(
        user_id=str(user_id), start_date=start_date, end_date=end_date
    )
    days_out: list[dict[str, Any]] = []
    synced_days = 0
    for offset in range(total_days):
        d = start_date + timedelta(days=offset)
        row = rows.get(d)
        if row is None:
            days_out.append(
                {
                    "date": d.isoformat(),
                    "steps": None,
                    "source": None,
                    "timezone": None,
                    "recorded_at": None,
                    "last_synced_at": None,
                    "has_data": False,
                }
            )
        else:
            synced_days += 1
            days_out.append(
                {
                    "date": row["date"],
                    "steps": row["steps"],
                    "source": row["source"],
                    "timezone": row["timezone"],
                    "recorded_at": row["recorded_at"],
                    "last_synced_at": row["last_synced_at"],
                    "has_data": True,
                }
            )

    return {
        "start_date": start_date.isoformat(),
        "end_date": end_date.isoformat(),
        "total_days": total_days,
        "synced_days": synced_days,
        "days": days_out,
    }
