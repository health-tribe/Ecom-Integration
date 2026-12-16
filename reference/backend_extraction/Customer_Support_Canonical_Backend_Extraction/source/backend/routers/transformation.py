from fastapi import APIRouter, HTTPException, Depends
from pydantic import BaseModel, Field, field_validator
from typing import Optional, List
from datetime import datetime, timezone, timedelta
from enum import Enum
import re
import logging

from database import service_client
from auth_deps import get_current_user
from canonical_identity import get_linked_user_ids
from repositories.transformation import (
    get_workout_session,
    get_session_progress,
    get_exercises_for_day,
)
from routers.challenges import log_progress as challenges_log_progress, LogProgressRequest as ChallengeLogProgressRequest
from repositories.challenges import challenge_table
from repositories.fitness import fitness_table

logger = logging.getLogger("healthtribe.transformation")

router = APIRouter()
dashboard_router = APIRouter()

UUID_PATTERN = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
    re.IGNORECASE,
)


def validate_uuid(value: str, field_name: str = "id") -> str:
    if not UUID_PATTERN.match(value):
        raise HTTPException(status_code=422, detail=f"Invalid UUID format for {field_name}: {value}")
    return value


# --- ENUMS ---

class SessionStatus(str, Enum):
    ACTIVE = "ACTIVE"
    PAUSED = "PAUSED"
    COMPLETED = "COMPLETED"
    ABORTED = "ABORTED"


# --- MODELS ---

class StartSessionRequest(BaseModel):
    plan_id: str
    day_id: Optional[str] = None

    @field_validator("plan_id")
    @classmethod
    def plan_id_valid(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("plan_id is required")
        return v


class LogProgressRequest(BaseModel):
    session_id: str
    step_index: int = Field(..., ge=0)
    exercise_id: Optional[str] = None
    reps_completed: Optional[int] = Field(None, ge=0)
    sets_completed: Optional[int] = Field(None, ge=0)
    weight_kg: Optional[float] = Field(None, ge=0)
    duration_seconds: Optional[int] = Field(None, ge=0)
    calories: Optional[float] = Field(None, ge=0)

    @field_validator("session_id")
    @classmethod
    def session_id_valid(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("session_id is required")
        return v


class PauseRequest(BaseModel):
    session_id: str

    @field_validator("session_id")
    @classmethod
    def session_id_valid(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("session_id is required")
        return v


class ResumeRequest(BaseModel):
    session_id: str

    @field_validator("session_id")
    @classmethod
    def session_id_valid(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("session_id is required")
        return v


class CompleteSessionRequest(BaseModel):
    session_id: str

    @field_validator("session_id")
    @classmethod
    def session_id_valid(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("session_id is required")
        return v


class ChallengeUpdateRequest(BaseModel):
    session_id: str
    challenge_id: Optional[str] = None
    calories: int = Field(..., ge=0)
    duration_seconds: int = Field(..., ge=0)
    steps: Optional[int] = Field(None, ge=0)

    @field_validator("session_id")
    @classmethod
    def session_id_valid(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("session_id is required")
        return v


# --- HELPERS ---

def _parse_ts(value) -> Optional[datetime]:
    if value is None:
        return None
    if isinstance(value, datetime):
        return value if value.tzinfo else value.replace(tzinfo=timezone.utc)
    if isinstance(value, str):
        try:
            s = value.replace("Z", "+00:00")
            dt = datetime.fromisoformat(s)
            return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)
        except ValueError:
            return None
    return None


def _load_session_for_user(session_id: str, user_id: str) -> dict:
    """Fetch session row, validating ownership. Raises 404/403 as appropriate."""
    res = fitness_table("workout_sessions").select("*") \
        .eq("id", session_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Session not found")
    session = res.data[0]
    if str(session.get("user_id")) not in set(
        get_linked_user_ids(user_id)
    ):
        raise HTTPException(
            status_code=403,
            detail="Not authorized to access this session",
        )
    return session


def _load_exercises_for_day(day_id: str) -> list:
    """Return exercise details for a workout day, in sort order."""
    day_rows = fitness_table("tf_day_exercises") \
        .select("exercise_id, sort_order, reps_override, sets_override") \
        .eq("day_id", day_id) \
        .order("sort_order", desc=False) \
        .execute()
    rows = day_rows.data or []
    if not rows:
        return []
    ex_ids = [r["exercise_id"] for r in rows if r.get("exercise_id")]
    ex_map: dict = {}
    if ex_ids:
        ex_res = fitness_table("tf_exercises") \
            .select("id, name, description, reps, sets, thumbnail_uri, muscle_group") \
            .in_("id", ex_ids).execute()
        for ex in (ex_res.data or []):
            ex_map[str(ex["id"])] = ex
    result = []
    for row in rows:
        ex = ex_map.get(str(row.get("exercise_id")))
        if not ex:
            continue
        result.append({
            "id": ex["id"],
            "name": ex.get("name"),
            "reps": row.get("reps_override") or ex.get("reps"),
            "sets": row.get("sets_override") or ex.get("sets"),
            "thumbnail_uri": ex.get("thumbnail_uri"),
            "description": ex.get("description"),
            "muscle_group": ex.get("muscle_group"),
            "sort_order": row.get("sort_order", 0),
        })
    return result


def _exercises_for_session(session: dict) -> list:
    day_id = session.get("day_id")
    if day_id:
        return _load_exercises_for_day(day_id)
    return []


# =============================================
# SESSION LIFECYCLE ENDPOINTS
# =============================================

@router.post("/start", status_code=201)
def start_session(body: StartSessionRequest, user_id: str = Depends(get_current_user)):
    """Create a new workout session (A1)."""
    try:
        validate_uuid(body.plan_id, "plan_id")
        if body.day_id:
            validate_uuid(body.day_id, "day_id")

        plan_res = fitness_table("tf_workout_plans").select("id") \
            .eq("id", body.plan_id).execute()
        if not plan_res.data:
            raise HTTPException(status_code=404, detail="Workout plan not found")

        if body.day_id:
            day_res = fitness_table("tf_workout_days") \
                .select("id, plan_id").eq("id", body.day_id).execute()
            if not day_res.data:
                raise HTTPException(status_code=404, detail="Workout day not found")
            if str(day_res.data[0].get("plan_id")) != body.plan_id:
                raise HTTPException(status_code=400, detail="day_id does not belong to plan_id")

        insert_data = {
            "user_id": user_id,
            "plan_id": body.plan_id,
            "day_id": body.day_id,
            "status": SessionStatus.ACTIVE.value,
        }
        res = fitness_table("workout_sessions").insert(insert_data).execute()
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to start session")

        session = res.data[0]
        exercises = _exercises_for_session(session)

        return {
            "session_id": session["id"],
            "started_at": session.get("started_at"),
            "status": session.get("status"),
            "plan_id": session.get("plan_id"),
            "day_id": session.get("day_id"),
            "exercises": exercises,
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Start session error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to start session")


@router.get("/session/{session_id}")
def get_session_state(session_id: str, user_id: str = Depends(get_current_user)):
    """Restore state for an in-progress session with all progress rows (A6)."""
    try:
        validate_uuid(session_id, "session_id")

        session = get_workout_session(session_id)

        if not session:
            raise HTTPException(status_code=404, detail="Session not found")

        if str(session.get("user_id")) not in set(
            get_linked_user_ids(user_id)
        ):
            raise HTTPException(
                status_code=403,
                detail="Not authorized to access this session",
            )

        progress = get_session_progress(session_id)

        if progress:
            next_step_index = max(
                p.get("step_index", 0) for p in progress
            ) + 1
        else:
            next_step_index = 0

        day_id = session.get("day_id")

        session["exercises"] = (
            get_exercises_for_day(day_id)
            if day_id
            else []
        )

        return {
            "session": session,
            "progress": progress,
            "next_step_index": next_step_index,
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Get session state error: %s", e)
        raise HTTPException(
            status_code=500,
            detail="Failed to fetch session state",
        )


@router.get("/{session_id}")
def get_session(session_id: str, user_id: str = Depends(get_current_user)):
    """Fetch a session plus its exercise list (A2)."""
    try:
        validate_uuid(session_id, "session_id")
        session = _load_session_for_user(session_id, user_id)
        exercises = _exercises_for_session(session)
        return {
            "id": session["id"],
            "status": session.get("status"),
            "plan_id": session.get("plan_id"),
            "day_id": session.get("day_id"),
            "started_at": session.get("started_at"),
            "paused_at": session.get("paused_at"),
            "total_paused_seconds": session.get("total_paused_seconds", 0),
            "exercises": exercises,
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Get session error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to fetch session")


@router.post("/progress")
def log_progress(body: LogProgressRequest, user_id: str = Depends(get_current_user)):
    """Log per-step progress for the session (A3)."""
    try:
        validate_uuid(body.session_id, "session_id")
        if body.exercise_id:
            validate_uuid(body.exercise_id, "exercise_id")

        session = _load_session_for_user(body.session_id, user_id)
        if session.get("status") != SessionStatus.ACTIVE.value:
            raise HTTPException(status_code=400, detail="Session is not active")

        insert_data = {
            "session_id": body.session_id,
            "exercise_id": body.exercise_id,
            "step_index": body.step_index,
            "reps_completed": body.reps_completed,
            "sets_completed": body.sets_completed,
            "weight_kg": body.weight_kg,
            "duration_seconds": body.duration_seconds,
            "calories": body.calories,
        }
        res = fitness_table("workout_session_progress").insert(insert_data).execute()
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to log progress")
        row = res.data[0]
        return {
            "id": row["id"],
            "session_id": row["session_id"],
            "step_index": row["step_index"],
            "recorded_at": row.get("recorded_at"),
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Log progress error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to log progress")


@router.post("/pause")
def pause_session(body: PauseRequest, user_id: str = Depends(get_current_user)):
    """Pause an active session (A4)."""
    try:
        validate_uuid(body.session_id, "session_id")
        session = _load_session_for_user(body.session_id, user_id)
        if session.get("status") != SessionStatus.ACTIVE.value:
            raise HTTPException(status_code=400, detail="Only ACTIVE sessions can be paused")

        now = datetime.now(timezone.utc)
        update_data = {
            "status": SessionStatus.PAUSED.value,
            "paused_at": now.isoformat(),
            "updated_at": now.isoformat(),
        }
        res = fitness_table("workout_sessions") \
            .update(update_data).eq("id", body.session_id).eq(
                "user_id",
                str(session.get("user_id")),
            ).execute()
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to pause session")
        row = res.data[0]
        return {
            "session_id": row["id"],
            "status": row.get("status"),
            "paused_at": row.get("paused_at"),
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Pause session error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to pause session")


@router.post("/resume")
def resume_session(body: ResumeRequest, user_id: str = Depends(get_current_user)):
    """Resume a paused session; accumulate total_paused_seconds (A5)."""
    try:
        validate_uuid(body.session_id, "session_id")
        session = _load_session_for_user(body.session_id, user_id)
        if session.get("status") != SessionStatus.PAUSED.value:
            raise HTTPException(status_code=400, detail="Only PAUSED sessions can be resumed")

        now = datetime.now(timezone.utc)
        paused_at = _parse_ts(session.get("paused_at"))
        added = 0
        if paused_at:
            delta = now - paused_at
            added = max(0, int(delta.total_seconds()))
        new_total = int(session.get("total_paused_seconds") or 0) + added

        update_data = {
            "status": SessionStatus.ACTIVE.value,
            "resumed_at": now.isoformat(),
            "paused_at": None,
            "total_paused_seconds": new_total,
            "updated_at": now.isoformat(),
        }
        res = fitness_table("workout_sessions") \
            .update(update_data).eq("id", body.session_id).eq(
                "user_id",
                str(session.get("user_id")),
            ).execute()
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to resume session")
        row = res.data[0]
        return {
            "session_id": row["id"],
            "status": row.get("status"),
            "resumed_at": row.get("resumed_at"),
            "total_paused_seconds": row.get("total_paused_seconds", 0),
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Resume session error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to resume session")


@router.post("/complete")
def complete_session(body: CompleteSessionRequest, user_id: str = Depends(get_current_user)):
    """Mark the session COMPLETED; compute duration + calories (A7)."""
    try:
        validate_uuid(body.session_id, "session_id")
        session = _load_session_for_user(body.session_id, user_id)
        if session.get("status") == SessionStatus.COMPLETED.value:
            raise HTTPException(status_code=400, detail="Session is already completed")
        if session.get("status") == SessionStatus.ABORTED.value:
            raise HTTPException(status_code=400, detail="Aborted sessions cannot be completed")

        now = datetime.now(timezone.utc)

        # If the session was paused when complete is called, roll that pause window into total_paused_seconds.
        total_paused = int(session.get("total_paused_seconds") or 0)
        if session.get("status") == SessionStatus.PAUSED.value:
            paused_at = _parse_ts(session.get("paused_at"))
            if paused_at:
                total_paused += max(0, int((now - paused_at).total_seconds()))

        started_at = _parse_ts(session.get("started_at")) or now
        elapsed = max(0, int((now - started_at).total_seconds()))
        duration_seconds = max(0, elapsed - total_paused)

        progress_res = fitness_table("workout_session_progress") \
            .select("calories, step_index") \
            .eq("session_id", body.session_id).execute()
        progress_rows = progress_res.data or []
        calories_burned = sum(float(p.get("calories") or 0) for p in progress_rows)
        exercises_completed = len({p.get("step_index") for p in progress_rows if p.get("step_index") is not None})

        update_data = {
            "status": SessionStatus.COMPLETED.value,
            "completed_at": now.isoformat(),
            "duration_seconds": duration_seconds,
            "calories_burned": calories_burned,
            "total_paused_seconds": total_paused,
            "paused_at": None,
            "updated_at": now.isoformat(),
        }
        res = fitness_table("workout_sessions") \
            .update(update_data).eq("id", body.session_id).eq(
                "user_id",
                str(session.get("user_id")),
            ).execute()
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to complete session")
        row = res.data[0]
        try:
            from services.activity_adapters import reconcile_workout_session_challenges
            reconcile_workout_session_challenges(user_id=user_id, session_id=str(row["id"]))
        except Exception as rec_exc:
            logger.warning("Workout challenge reconciliation failed for %s: %s", row["id"], rec_exc)
        return {
            "session_id": row["id"],
            "status": row.get("status"),
            "completed_at": row.get("completed_at"),
            "duration_seconds": row.get("duration_seconds"),
            "calories_burned": row.get("calories_burned"),
            "exercises_completed": exercises_completed,
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Complete session error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to complete session")


# =============================================
# CHALLENGE BRIDGE
# =============================================

@router.post("/challenge-update")
def challenge_update(body: ChallengeUpdateRequest, user_id: str = Depends(get_current_user)):
    """Bridge a completed workout to a challenge participant row (A8).

    When challenge_id is provided, delegates to the challenges router's log_progress
    so progress math stays in one place.
    """
    try:
        validate_uuid(body.session_id, "session_id")
        session = _load_session_for_user(body.session_id, user_id)

        if not body.challenge_id:
            return {
                "challenge_id": None,
                "my_progress": 0,
                "status": "NO_CHALLENGE",
            }

        validate_uuid(body.challenge_id, "challenge_id")

        participant = challenge_table("challenge_participants") \
            .select("progress, steps_logged, status") \
            .eq("challenge_id", body.challenge_id) \
            .in_("user_id", get_linked_user_ids(user_id)).execute()
        if not participant.data:
            raise HTTPException(status_code=403, detail="You are not a participant in this challenge")

        existing_progress = float(participant.data[0].get("progress") or 0)
        existing_steps = int(participant.data[0].get("steps_logged") or 0)

        # Heuristic: each completed workout contributes 1/7 of a weekly goal; clamp to 1.0.
        # Kept simple here; richer math will land when challenge templates carry explicit goals.
        new_progress = min(1.0, existing_progress + (1.0 / 7.0))
        new_steps = existing_steps + (body.steps or 0)

        challenge_body = ChallengeLogProgressRequest(progress=new_progress, steps_logged=new_steps)
        updated = challenges_log_progress(
            challenge_id=body.challenge_id,
            body=challenge_body,
            user_id=user_id,
        )
        return {
            "challenge_id": body.challenge_id,
            "my_progress": updated.get("progress") if isinstance(updated, dict) else new_progress,
            "status": updated.get("status") if isinstance(updated, dict) else "ONGOING",
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Challenge update error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to update challenge progress")


# =============================================
# DASHBOARD (mounted at /api/dashboard)
# =============================================

@dashboard_router.get("")
def get_dashboard(user_id: str = Depends(get_current_user)):
    """Aggregate fitness dashboard for the current user (A9)."""
    try:
        now = datetime.now(timezone.utc)
        today_str = now.strftime("%Y-%m-%d")
        seven_days_ago = (now - timedelta(days=7)).isoformat()
        thirty_days_ago = (now - timedelta(days=30)).isoformat()

        today_sessions_res = fitness_table("workout_sessions") \
            .select("id, calories_burned, duration_seconds, status, completed_at") \
            .in_("user_id", get_linked_user_ids(user_id)) \
            .eq("status", SessionStatus.COMPLETED.value) \
            .gte("completed_at", today_str) \
            .execute()
        today_rows = today_sessions_res.data or []
        today_workouts = len(today_rows)
        today_calories = sum(float(r.get("calories_burned") or 0) for r in today_rows)
        today_minutes = sum(int(r.get("duration_seconds") or 0) for r in today_rows) / 60.0

        weekly_res = fitness_table("workout_sessions") \
            .select("duration_seconds, completed_at") \
            .in_("user_id", get_linked_user_ids(user_id)) \
            .eq("status", SessionStatus.COMPLETED.value) \
            .gte("completed_at", seven_days_ago) \
            .execute()
        weekly_minutes = sum(int(r.get("duration_seconds") or 0) for r in (weekly_res.data or [])) / 60.0

        streak_res = fitness_table("workout_sessions") \
            .select("completed_at") \
            .in_("user_id", get_linked_user_ids(user_id)) \
            .eq("status", SessionStatus.COMPLETED.value) \
            .gte("completed_at", thirty_days_ago) \
            .execute()
        streak_days = _compute_streak([r.get("completed_at") for r in (streak_res.data or [])], now)

        active_challenges_count = 0
        try:
            part_res = challenge_table("challenge_participants") \
                .select("challenge_id").in_("user_id", get_linked_user_ids(user_id)).eq("status", "ACTIVE").execute()
            challenge_ids = [p["challenge_id"] for p in (part_res.data or []) if p.get("challenge_id")]
            if challenge_ids:
                ch_res = challenge_table("challenges") \
                    .select("id", count="exact") \
                    .in_("id", challenge_ids) \
                    .eq("status", "ONGOING").execute()
                active_challenges_count = ch_res.count or len(ch_res.data or [])
        except Exception as e:
            logger.warning("Active challenges count failed for %s: %s", user_id, e)

        recent_res = fitness_table("workout_sessions") \
            .select("id, plan_id, day_id, status, started_at, completed_at, duration_seconds, calories_burned") \
            .in_("user_id", get_linked_user_ids(user_id)) \
            .eq("status", SessionStatus.COMPLETED.value) \
            .order("completed_at", desc=True) \
            .limit(5) \
            .execute()

        return {
            "today": {
                "calories": today_calories,
                "workouts": today_workouts,
                "minutes": today_minutes,
            },
            "streak_days": streak_days,
            "weekly_minutes": weekly_minutes,
            "active_challenges_count": active_challenges_count,
            "recent_sessions": recent_res.data or [],
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Dashboard error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to fetch dashboard")


def _compute_streak(completed_ats: List, now: datetime) -> int:
    """Consecutive days (ending today) with at least one completed session."""
    dates = set()
    for ts in completed_ats:
        parsed = _parse_ts(ts)
        if parsed:
            dates.add(parsed.astimezone(timezone.utc).date())
    if not dates:
        return 0
    streak = 0
    cursor = now.astimezone(timezone.utc).date()
    # If no completion today, streak still counts yesterday backwards only if yesterday has one.
    if cursor not in dates:
        cursor = cursor - timedelta(days=1)
        if cursor not in dates:
            return 0
    while cursor in dates:
        streak += 1
        cursor = cursor - timedelta(days=1)
    return streak
