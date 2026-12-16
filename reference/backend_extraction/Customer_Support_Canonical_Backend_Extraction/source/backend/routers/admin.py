from fastapi import APIRouter, HTTPException, Depends, Query, UploadFile, File, Form as FastForm
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator
from typing import Optional, List
from datetime import datetime
from enum import Enum
import io
import json
import logging
import re
import uuid as uuid_mod
import zipfile

from storage_service import (
    list_objects,
    PUBLIC_MEDIA_SOURCE_BUCKETS,
    PRIVATE_SOURCE_BUCKETS,
    delete_object,
    put_object_bytes,
    public_media_api_url,
    resolve_storage_reference,
)
from auth_deps import get_current_user
from repositories.profiles import profile_table
from repositories.notifications import notification_table
from repositories.fitness import fitness_table
from repositories.community_compat import community_table
from repositories.community_compat import batch2_table

logger = logging.getLogger("healthtribe.admin")

from parallel_auth_service import update_password_parallel
router = APIRouter()

UPLOAD_BUCKET = "admin-uploads"

UUID_PATTERN = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
    re.IGNORECASE,
)


def validate_uuid(value: str, field_name: str = "id") -> str:
    if not UUID_PATTERN.match(value):
        raise HTTPException(status_code=422, detail=f"Invalid UUID format for {field_name}: {value}")
    return value


async def require_admin_role(user_id: str = Depends(get_current_user)) -> str:
    """FastAPI dependency: Verify user holds the 'admin' role. Returns user_id."""
    try:
        role_res = batch2_table("user_roles").select("role") \
            .eq("user_id", user_id).eq("role", "admin").execute()
        if not role_res.data:
            raise HTTPException(status_code=403, detail="Admin role required")
        return user_id
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Role verification failed: {e}")
        raise HTTPException(status_code=403, detail="Could not verify admin role")


# ========== ENUMS (mirror main.py) ==========

class FilterTag(str, Enum):
    SLEEP = "SLEEP"
    GUIDED = "GUIDED"
    RELAX = "RELAX"
    MEDITATION = "MEDITATION"
    FOCUS = "FOCUS"

class LevelType(str, Enum):
    CLASSICAL = "Classical"
    SLEEP = "Sleep"
    CALM = "Calm"

class MuscleGroup(str, Enum):
    LEGS = "LEGS"
    CHEST = "CHEST"
    SHOULDER = "SHOULDER"
    TRICEPS = "TRICEPS"
    BACK = "BACK"
    BICEPS = "BICEPS"
    REST = "REST"

class IntensityLevel(str, Enum):
    LOW = "LOW"
    MEDIUM = "MEDIUM"
    HIGH = "HIGH"

class ItemTag(str, Enum):
    WORKOUTS = "WORKOUTS"
    REHAB = "REHAB"
    TOP_RATED = "TOP_RATED"

class WorkoutTypeTab(str, Enum):
    GYM_WORKOUT = "GYM_WORKOUT"
    WITH_WEIGHT = "WITH_WEIGHT"
    WORKOUT = "WORKOUT"
    FREE_WORKOUT = "FREE_WORKOUT"

class SplitType(str, Enum):
    THREE_DAY_SPLIT = "THREE_DAY_SPLIT"
    FULL_BODY = "FULL_BODY"
    PUSH_PULL_LEGS = "PUSH_PULL_LEGS"


# ========== MIND MIRROR MODELS ==========

class VideoMute(str, Enum):
    MUTE = "MUTE"
    UNMUTE = "UNMUTE"


LEGACY_MM_LEVEL_TO_PUBLIC = {
    "BEGINNER": "Classical",
    "INTERMEDIATE": "Sleep",
    "ADVANCED": "Calm",
}

PUBLIC_MM_LEVEL_LABELS = {
    "CLASSICAL": "Classical",
    "SLEEP": "Sleep",
    "CALM": "Calm",
}

PUBLIC_MM_LEVEL_TO_LEGACY = {
    "Classical": "BEGINNER",
    "Sleep": "INTERMEDIATE",
    "Calm": "ADVANCED",
}


def _coerce_video_mute(value):
    if isinstance(value, bool):
        return VideoMute.MUTE if value else VideoMute.UNMUTE
    if value is None or isinstance(value, VideoMute):
        return value

    normalized = str(value).strip().upper()
    if normalized in {"TRUE", "1", "YES", "MUTED"}:
        return VideoMute.MUTE
    if normalized in {"FALSE", "0", "NO", "UNMUTED"}:
        return VideoMute.UNMUTE
    return normalized


def _public_mm_level(value) -> str:
    raw = str(value or "").strip()
    if not raw:
        return "Classical"

    normalized = raw.upper()
    return (
        LEGACY_MM_LEVEL_TO_PUBLIC.get(normalized)
        or PUBLIC_MM_LEVEL_LABELS.get(normalized)
        or raw
    )


def _legacy_level_payload(data: dict) -> Optional[dict]:
    if "level_type" not in data:
        return None

    legacy_level = PUBLIC_MM_LEVEL_TO_LEGACY.get(
        _public_mm_level(data.get("level_type"))
    )
    if not legacy_level or data.get("level_type") == legacy_level:
        return None

    fallback = dict(data)
    fallback["level_type"] = legacy_level
    return fallback


def _is_level_type_storage_error(error: Exception) -> bool:
    message = str(error).lower()
    return (
        "level_type" in message
        or "level_type_enum" in message
        or "invalid input value for enum" in message
    )


def _execute_mm_level_write(write_fn, data: dict):
    try:
        return write_fn(data)
    except Exception as error:
        fallback = _legacy_level_payload(data)
        if not fallback or not _is_level_type_storage_error(error):
            raise
        return write_fn(fallback)


def _with_public_mm_aliases(row: dict) -> dict:
    row = dict(row)
    row.pop("blur_cutain", None)
    row.pop("blur_curtain", None)
    if "level_type" in row:
        row["level_type"] = _public_mm_level(row.get("level_type"))
    return row


def _clean_optional_url(value: Optional[str]) -> Optional[str]:
    cleaned = (value or "").strip()
    return cleaned or None


def _validate_lottie_json(contents: bytes) -> None:
    try:
        payload = json.loads(contents.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        raise HTTPException(status_code=400, detail="Invalid Lottie JSON file")

    if not isinstance(payload, dict) or "layers" not in payload:
        raise HTTPException(status_code=400, detail="Invalid Lottie JSON file")


def _validate_dot_lottie(contents: bytes) -> None:
    try:
        with zipfile.ZipFile(io.BytesIO(contents)) as archive:
            for name in archive.namelist():
                file_name = name.lower()
                if not file_name.endswith(".json") or file_name.endswith("manifest.json"):
                    continue
                try:
                    payload = json.loads(archive.read(name).decode("utf-8"))
                except (KeyError, UnicodeDecodeError, json.JSONDecodeError):
                    continue
                if isinstance(payload, dict) and "layers" in payload:
                    return
    except zipfile.BadZipFile:
        raise HTTPException(status_code=400, detail="Invalid dotLottie file")

    raise HTTPException(status_code=400, detail="Invalid dotLottie file")


class MindMirrorSessionCreate(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    title: str = Field(..., min_length=1, max_length=255)
    description: Optional[str] = None
    audio_url: Optional[str] = Field(None, max_length=1024)
    video_url: Optional[str] = Field(None, max_length=1024)
    video_mute: VideoMute = VideoMute.MUTE
    image_url: Optional[str] = Field(None, max_length=1024)
    duration_seconds: int = Field(..., gt=0)
    author: Optional[str] = Field(None, max_length=255)
    filter_tag: FilterTag
    level_type: LevelType

    @field_validator("video_mute", mode="before")
    @classmethod
    def normalize_video_mute(cls, value):
        return _coerce_video_mute(value)

    @model_validator(mode="after")
    def require_playable_media(self):
        if not (self.audio_url or "").strip() and not (self.video_url or "").strip():
            raise ValueError("audio_url or video_url is required")
        return self

class MindMirrorSessionUpdate(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    title: Optional[str] = Field(None, min_length=1, max_length=255)
    description: Optional[str] = None
    audio_url: Optional[str] = Field(None, max_length=1024)
    video_url: Optional[str] = Field(None, max_length=1024)
    video_mute: Optional[VideoMute] = None
    image_url: Optional[str] = Field(None, max_length=1024)
    duration_seconds: Optional[int] = Field(None, gt=0)
    author: Optional[str] = Field(None, max_length=255)
    filter_tag: Optional[FilterTag] = None
    level_type: Optional[LevelType] = None

    @field_validator("video_mute", mode="before")
    @classmethod
    def normalize_video_mute(cls, value):
        return _coerce_video_mute(value)

class PlayerThemeCreate(BaseModel):
    theme_name: str = Field(..., min_length=1, max_length=100)
    bg_color: str = Field(..., min_length=1, max_length=50)
    accent_color: str = Field(..., min_length=1, max_length=50)
    is_dark_mode: bool = True

class PlayerThemeUpdate(BaseModel):
    theme_name: Optional[str] = Field(None, min_length=1, max_length=100)
    bg_color: Optional[str] = Field(None, min_length=1, max_length=50)
    accent_color: Optional[str] = Field(None, min_length=1, max_length=50)
    is_dark_mode: Optional[bool] = None


# ========== TRANSFORMATION MODELS ==========

class ExerciseCreate(BaseModel):
    name: str = Field(..., min_length=1, max_length=255)
    description: Optional[str] = None
    reps: int = Field(12, gt=0)
    sets: int = Field(3, gt=0)
    thumbnail_uri: Optional[str] = Field(None, max_length=1024)
    muscle_group: Optional[MuscleGroup] = None

class BulkExerciseCreate(BaseModel):
    exercises: List[ExerciseCreate]

class ExerciseUpdate(BaseModel):
    name: Optional[str] = Field(None, min_length=1, max_length=255)
    description: Optional[str] = None
    reps: Optional[int] = Field(None, gt=0)
    sets: Optional[int] = Field(None, gt=0)
    thumbnail_uri: Optional[str] = Field(None, max_length=1024)
    muscle_group: Optional[MuscleGroup] = None

class BrowseItemCreate(BaseModel):
    title: str = Field(..., min_length=1, max_length=255)
    description: Optional[str] = None
    duration_mins: int = Field(..., gt=0)
    intensity_level: IntensityLevel
    tag: ItemTag
    workout_type: Optional[WorkoutTypeTab] = None
    hero_image_url: Optional[str] = Field(None, max_length=1024)
    is_featured: bool = False
    plan_id: Optional[str] = None

class BrowseItemUpdate(BaseModel):
    title: Optional[str] = Field(None, min_length=1, max_length=255)
    description: Optional[str] = None
    duration_mins: Optional[int] = Field(None, gt=0)
    intensity_level: Optional[IntensityLevel] = None
    tag: Optional[ItemTag] = None
    workout_type: Optional[WorkoutTypeTab] = None
    hero_image_url: Optional[str] = Field(None, max_length=1024)
    is_featured: Optional[bool] = None
    plan_id: Optional[str] = None

class DayExerciseRef(BaseModel):
    exercise_id: str
    sort_order: int = 0
    reps_override: Optional[int] = None
    sets_override: Optional[int] = None

class WorkoutDayCreate(BaseModel):
    day_number: int = Field(..., gt=0)
    label: str = Field(..., min_length=1, max_length=100)
    muscle_group: Optional[MuscleGroup] = None
    is_rest_day: bool = False
    exercises: List[DayExerciseRef] = []

class WorkoutPlanCreate(BaseModel):
    title: str = Field(..., min_length=1, max_length=255)
    split_type: SplitType
    hero_image_uri: Optional[str] = Field(None, max_length=1024)
    days: List[WorkoutDayCreate] = []

class WorkoutPlanUpdate(BaseModel):
    title: Optional[str] = Field(None, min_length=1, max_length=255)
    split_type: Optional[SplitType] = None
    hero_image_uri: Optional[str] = Field(None, max_length=1024)


# ========== MIND MIRROR SESSION ENDPOINTS ==========

@router.get("/mm/sessions")
def list_mm_sessions(
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=100),
    user_id: str = Depends(require_admin_role),
):
    """List all Mind Mirror sessions (admin only)."""
    start = (page - 1) * limit
    end = start + limit - 1

    count_res = batch2_table("mm_sessions").select("id", count="exact").execute()
    total = count_res.count or 0

    res = batch2_table("mm_sessions").select("*") \
        .order("created_at", desc=True) \
        .range(start, end).execute()
    return {
        "data": [_with_public_mm_aliases(row) for row in (res.data or [])],
        "total": total,
        "page": page,
        "limit": limit,
    }
@router.post("/mm/sessions", status_code=201)
def create_mm_session(
    body: MindMirrorSessionCreate,
    user_id: str = Depends(require_admin_role),
):
    """Create a new Mind Mirror session (admin only)."""
    data = {
        "title": body.title,
        "description": body.description,
        "audio_url": _clean_optional_url(body.audio_url),
        "video_url": _clean_optional_url(body.video_url),
        "video_mute": body.video_mute.value,
        "image_url": _clean_optional_url(body.image_url),
        "duration_seconds": body.duration_seconds,
        "author": body.author,
        "filter_tag": body.filter_tag.value,
        "level_type": body.level_type.value,
    }
    res = _execute_mm_level_write(
        lambda payload: batch2_table("mm_sessions").insert(payload).execute(),
        data,
    )
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to create session")
    return _with_public_mm_aliases(res.data[0])
@router.put("/mm/sessions/{session_id}")
def update_mm_session(
    session_id: str,
    body: MindMirrorSessionUpdate,
    user_id: str = Depends(require_admin_role),
):
    """Update a Mind Mirror session (admin only)."""
    validate_uuid(session_id, "session_id")
    update_data = {}
    for field, value in body.model_dump(exclude_unset=True).items():
        if isinstance(value, Enum):
            update_data[field] = value.value
        elif field in {"audio_url", "video_url", "image_url"}:
            update_data[field] = _clean_optional_url(value)
        else:
            update_data[field] = value

    if not update_data:
        raise HTTPException(status_code=400, detail="No fields to update")

    res = _execute_mm_level_write(
        lambda payload: batch2_table("mm_sessions").update(payload).eq("id", session_id).execute(),
        update_data,
    )
    if not res.data:
        raise HTTPException(status_code=404, detail="Session not found")
    return _with_public_mm_aliases(res.data[0])
@router.delete("/mm/sessions/{session_id}")
def delete_mm_session(
    session_id: str,
    user_id: str = Depends(require_admin_role),
):
    """Delete a Mind Mirror session (admin only)."""
    validate_uuid(session_id, "session_id")
    batch2_table("mm_sessions").delete().eq("id", session_id).execute()
    return {"status": "deleted", "id": session_id}
# ========== MIND MIRROR THEME ENDPOINTS ==========

@router.get("/mm/themes")
def list_mm_themes(user_id: str = Depends(require_admin_role)):
    """List all player themes (admin only)."""
    res = batch2_table("mm_player_themes").select("*") \
        .order("created_at", desc=True).execute()
    return res.data or []
@router.post("/mm/themes", status_code=201)
def create_mm_theme(
    body: PlayerThemeCreate,
    user_id: str = Depends(require_admin_role),
):
    """Create a player theme (admin only)."""
    data = {
        "theme_name": body.theme_name,
        "bg_color": body.bg_color,
        "accent_color": body.accent_color,
        "is_dark_mode": body.is_dark_mode,
    }
    res = batch2_table("mm_player_themes").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to create theme")
    return res.data[0]
@router.put("/mm/themes/{theme_id}")
def update_mm_theme(
    theme_id: str,
    body: PlayerThemeUpdate,
    user_id: str = Depends(require_admin_role),
):
    """Update a player theme (admin only)."""
    validate_uuid(theme_id, "theme_id")
    update_data = {k: v for k, v in body.model_dump(exclude_none=True).items()}
    if not update_data:
        raise HTTPException(status_code=400, detail="No fields to update")

    res = batch2_table("mm_player_themes").update(update_data).eq("id", theme_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Theme not found")
    return res.data[0]
@router.delete("/mm/themes/{theme_id}")
def delete_mm_theme(
    theme_id: str,
    user_id: str = Depends(require_admin_role),
):
    """Delete a player theme (admin only)."""
    validate_uuid(theme_id, "theme_id")
    batch2_table("mm_player_themes").delete().eq("id", theme_id).execute()
    return {"status": "deleted", "id": theme_id}
# ========== TRANSFORMATION - EXERCISES ==========

@router.get("/tf/exercises")
def list_exercises(
    muscle_group: Optional[MuscleGroup] = None,
    page: int = Query(1, ge=1),
    limit: int = Query(50, ge=1, le=100),
    user_id: str = Depends(require_admin_role),
):
    """List exercises (admin only)."""
    start = (page - 1) * limit
    end = start + limit - 1

    query = fitness_table("tf_exercises").select("*")
    if muscle_group:
        query = query.eq("muscle_group", muscle_group.value)

    count_q = fitness_table("tf_exercises").select("id", count="exact")
    if muscle_group:
        count_q = count_q.eq("muscle_group", muscle_group.value)
    count_res = count_q.execute()
    total = count_res.count or 0

    res = query.order("created_at", desc=True).range(start, end).execute()
    return {"data": res.data or [], "total": total, "page": page, "limit": limit}
@router.post("/tf/exercises", status_code=201)
def create_exercise(
    body: ExerciseCreate,
    user_id: str = Depends(require_admin_role),
):
    """Create an exercise (admin only)."""
    data = {
        "name": body.name,
        "description": body.description,
        "reps": body.reps,
        "sets": body.sets,
        "thumbnail_uri": body.thumbnail_uri,
        "muscle_group": body.muscle_group.value if body.muscle_group else None,
    }
    res = fitness_table("tf_exercises").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to create exercise")
    return res.data[0]

@router.post("/tf/exercises/bulk", status_code=201)
def bulk_create_exercises(
    body: BulkExerciseCreate,
    user_id: str = Depends(require_admin_role),
):
    """Create multiple transformation exercises at once (admin only)."""
    if not body.exercises:
        return []
    
    data = [
        {
            "name": ex.name,
            "description": ex.description,
            "reps": ex.reps,
            "sets": ex.sets,
            "thumbnail_uri": ex.thumbnail_uri,
            "muscle_group": ex.muscle_group.value if ex.muscle_group else None,
        }
        for ex in body.exercises
    ]
    res = fitness_table("tf_exercises").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to create exercises in bulk")
    return res.data
@router.put("/tf/exercises/{exercise_id}")
def update_exercise(
    exercise_id: str,
    body: ExerciseUpdate,
    user_id: str = Depends(require_admin_role),
):
    """Update an exercise (admin only)."""
    validate_uuid(exercise_id, "exercise_id")
    update_data = {}
    for field, value in body.model_dump(exclude_none=True).items():
        if isinstance(value, Enum):
            update_data[field] = value.value
        else:
            update_data[field] = value

    if not update_data:
        raise HTTPException(status_code=400, detail="No fields to update")

    res = fitness_table("tf_exercises").update(update_data).eq("id", exercise_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Exercise not found")
    return res.data[0]
@router.delete("/tf/exercises/{exercise_id}")
def delete_exercise(
    exercise_id: str,
    user_id: str = Depends(require_admin_role),
):
    """Delete an exercise (admin only)."""
    validate_uuid(exercise_id, "exercise_id")
    fitness_table("tf_exercises").delete().eq("id", exercise_id).execute()
    return {"status": "deleted", "id": exercise_id}
# ========== TRANSFORMATION - BROWSE ITEMS ==========

@router.get("/tf/browse-items")
def list_browse_items(
    tag: Optional[ItemTag] = None,
    page: int = Query(1, ge=1),
    limit: int = Query(50, ge=1, le=100),
    user_id: str = Depends(require_admin_role),
):
    """List browse items (admin only)."""
    start = (page - 1) * limit
    end = start + limit - 1

    query = batch2_table("tf_browse_items").select("*")
    count_q = batch2_table("tf_browse_items").select("id", count="exact")
    if tag:
        query = query.eq("tag", tag.value)
        count_q = count_q.eq("tag", tag.value)

    count_res = count_q.execute()
    total = count_res.count or 0

    res = query.order("created_at", desc=True).range(start, end).execute()
    return {"data": res.data or [], "total": total, "page": page, "limit": limit}
@router.post("/tf/browse-items", status_code=201)
def create_browse_item(
    body: BrowseItemCreate,
    user_id: str = Depends(require_admin_role),
):
    """Create a browse item (admin only)."""
    if body.plan_id:
        validate_uuid(body.plan_id, "plan_id")
    data = {
        "title": body.title,
        "description": body.description,
        "duration_mins": body.duration_mins,
        "intensity_level": body.intensity_level.value,
        "tag": body.tag.value,
        "workout_type": body.workout_type.value if body.workout_type else None,
        "hero_image_url": body.hero_image_url,
        "is_featured": body.is_featured,
        "plan_id": body.plan_id,
    }
    res = batch2_table("tf_browse_items").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to create browse item")
    return res.data[0]
@router.put("/tf/browse-items/{item_id}")
def update_browse_item(
    item_id: str,
    body: BrowseItemUpdate,
    user_id: str = Depends(require_admin_role),
):
    """Update a browse item (admin only)."""
    validate_uuid(item_id, "item_id")
    update_data = {}
    for field, value in body.model_dump(exclude_none=True).items():
        if isinstance(value, Enum):
            update_data[field] = value.value
        else:
            update_data[field] = value

    if not update_data:
        raise HTTPException(status_code=400, detail="No fields to update")

    res = batch2_table("tf_browse_items").update(update_data).eq("id", item_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Browse item not found")
    return res.data[0]
@router.delete("/tf/browse-items/{item_id}")
def delete_browse_item(
    item_id: str,
    user_id: str = Depends(require_admin_role),
):
    """Delete a browse item (admin only)."""
    validate_uuid(item_id, "item_id")
    batch2_table("tf_browse_items").delete().eq("id", item_id).execute()
    return {"status": "deleted", "id": item_id}
# ========== TRANSFORMATION - WORKOUT PLANS ==========

@router.get("/tf/plans")
def list_workout_plans(
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=100),
    user_id: str = Depends(require_admin_role),
):
    """List workout plans (admin only)."""
    start = (page - 1) * limit
    end = start + limit - 1

    count_res = fitness_table("tf_workout_plans").select("id", count="exact").execute()
    total = count_res.count or 0

    res = fitness_table("tf_workout_plans").select("*") \
        .order("created_at", desc=True).range(start, end).execute()
    return {"data": res.data or [], "total": total, "page": page, "limit": limit}

def _admin_attach_tf_exercises(rows):
    """Restore tf_exercises nested response shape using flat RDS queries."""
    rows = list(rows or [])

    exercise_ids = sorted({
        str(row.get("exercise_id"))
        for row in rows
        if row.get("exercise_id")
    })

    exercise_map = {}

    if exercise_ids:
        exercise_res = (
            fitness_table("tf_exercises")
            .select("*")
            .in_("id", exercise_ids)
            .execute()
        )

        exercise_map = {
            str(row["id"]): row
            for row in (exercise_res.data or [])
        }

    result = []

    for row in rows:
        item = dict(row)
        item["tf_exercises"] = exercise_map.get(
            str(item.get("exercise_id"))
        )
        result.append(item)

    return result


@router.get("/tf/plans/{plan_id}")
def get_workout_plan_detail(
    plan_id: str,
    user_id: str = Depends(require_admin_role),
):
    """Get workout plan with days and exercises (admin only)."""
    validate_uuid(plan_id, "plan_id")
    plan_res = fitness_table("tf_workout_plans").select("*") \
        .eq("id", plan_id).execute()
    if not plan_res.data:
        raise HTTPException(status_code=404, detail="Plan not found")

    plan = plan_res.data[0]

    days_res = fitness_table("tf_workout_days").select("*") \
        .eq("plan_id", plan_id).order("day_number").execute()

    days = []
    for day in (days_res.data or []):
        ex_res = fitness_table("tf_day_exercises") \
            .select("*") \
            .eq("day_id", day["id"]) \
            .order("sort_order").execute()
        day["exercises"] = _admin_attach_tf_exercises(ex_res.data or [])
        days.append(day)

    plan["days"] = days
    return plan
@router.post("/tf/plans", status_code=201)
def create_workout_plan(
    body: WorkoutPlanCreate,
    user_id: str = Depends(require_admin_role),
):
    """Create a workout plan with days and exercises (admin only)."""
    plan_data = {
        "title": body.title,
        "split_type": body.split_type.value,
        "hero_image_uri": body.hero_image_uri,
    }
    plan_res = fitness_table("tf_workout_plans").insert(plan_data).execute()
    if not plan_res.data:
        raise HTTPException(status_code=500, detail="Failed to create plan")

    plan = plan_res.data[0]
    plan_id = plan["id"]

    created_days = []
    for day in body.days:
        day_data = {
            "plan_id": plan_id,
            "day_number": day.day_number,
            "label": day.label,
            "muscle_group": day.muscle_group.value if day.muscle_group else None,
            "is_rest_day": day.is_rest_day,
        }
        day_res = fitness_table("tf_workout_days").insert(day_data).execute()
        if not day_res.data:
            continue

        created_day = day_res.data[0]

        if day.exercises and not day.is_rest_day:
            ex_list = []
            for ex_ref in day.exercises:
                validate_uuid(ex_ref.exercise_id, "exercise_id")
                ex_list.append({
                    "day_id": created_day["id"],
                    "exercise_id": ex_ref.exercise_id,
                    "sort_order": ex_ref.sort_order,
                    "reps_override": ex_ref.reps_override,
                    "sets_override": ex_ref.sets_override,
                })
            if ex_list:
                fitness_table("tf_day_exercises").insert(ex_list).execute()

        created_days.append(created_day)

    plan["days"] = created_days
    return plan
@router.put("/tf/plans/{plan_id}")
def update_workout_plan(
    plan_id: str,
    body: WorkoutPlanUpdate,
    user_id: str = Depends(require_admin_role),
):
    """Update workout plan metadata (admin only)."""
    validate_uuid(plan_id, "plan_id")
    update_data = {}
    for field, value in body.model_dump(exclude_none=True).items():
        if isinstance(value, Enum):
            update_data[field] = value.value
        else:
            update_data[field] = value

    if not update_data:
        raise HTTPException(status_code=400, detail="No fields to update")

    res = fitness_table("tf_workout_plans").update(update_data).eq("id", plan_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Plan not found")
    return res.data[0]
@router.post("/tf/plans/{plan_id}/days")
def replace_plan_days(
    plan_id: str,
    days: List[WorkoutDayCreate],
    user_id: str = Depends(require_admin_role),
):
    """Replace all days for a workout plan (admin only). Deletes existing days and creates new ones."""
    validate_uuid(plan_id, "plan_id")
    # Verify plan exists
    plan_res = fitness_table("tf_workout_plans").select("id") \
        .eq("id", plan_id).execute()
    if not plan_res.data:
        raise HTTPException(status_code=404, detail="Plan not found")

    # Delete existing days (cascades to day_exercises)
    fitness_table("tf_workout_days").delete().eq("plan_id", plan_id).execute()

    # Create new days
    created_days = []
    for day in days:
        day_data = {
            "plan_id": plan_id,
            "day_number": day.day_number,
            "label": day.label,
            "muscle_group": day.muscle_group.value if day.muscle_group else None,
            "is_rest_day": day.is_rest_day,
        }
        day_res = fitness_table("tf_workout_days").insert(day_data).execute()
        if not day_res.data:
            continue

        created_day = day_res.data[0]

        if day.exercises and not day.is_rest_day:
            ex_list = []
            for ex_ref in day.exercises:
                validate_uuid(ex_ref.exercise_id, "exercise_id")
                ex_list.append({
                    "day_id": created_day["id"],
                    "exercise_id": ex_ref.exercise_id,
                    "sort_order": ex_ref.sort_order,
                    "reps_override": ex_ref.reps_override,
                    "sets_override": ex_ref.sets_override,
                })
            if ex_list:
                fitness_table("tf_day_exercises").insert(ex_list).execute()

        created_days.append(created_day)

    return {"plan_id": plan_id, "days": created_days}
@router.delete("/tf/plans/{plan_id}")
def delete_workout_plan(
    plan_id: str,
    user_id: str = Depends(require_admin_role),
):
    """Delete a workout plan (admin only). Cascades to days and exercises."""
    validate_uuid(plan_id, "plan_id")
    fitness_table("tf_workout_plans").delete().eq("id", plan_id).execute()
    return {"status": "deleted", "id": plan_id}
# ========== TRIBES ==========

class PrivacyType(str, Enum):
    PUBLIC = "PUBLIC"
    PRIVATE = "PRIVATE"
    INVITE_ONLY = "INVITE_ONLY"

class TribeCreateAdmin(BaseModel):
    name: str = Field(..., min_length=3, max_length=100)
    description: Optional[str] = Field(None, max_length=2000)
    cover_image: Optional[str] = Field(None, max_length=1024)
    avatar_image: Optional[str] = Field(None, max_length=1024)
    privacy: PrivacyType = PrivacyType.PUBLIC
    guidelines: List[str] = []

class TribeUpdateAdmin(BaseModel):
    name: Optional[str] = Field(None, min_length=3, max_length=100)
    description: Optional[str] = Field(None, max_length=2000)
    cover_image: Optional[str] = Field(None, max_length=1024)
    avatar_image: Optional[str] = Field(None, max_length=1024)
    privacy: Optional[PrivacyType] = None
    guidelines: Optional[List[str]] = None


@router.get("/tribes")
def list_tribes(
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=100),
    search: Optional[str] = None,
    user_id: str = Depends(require_admin_role),
):
    """List all tribes (admin only)."""
    start = (page - 1) * limit
    end = start + limit - 1

    count_q = community_table("tribes").select("id", count="exact")
    query = community_table("tribes").select("*")

    if search:
        count_q = count_q.ilike("name", f"%{search}%")
        query = query.ilike("name", f"%{search}%")

    count_res = count_q.execute()
    total = count_res.count or 0

    res = query.order("created_at", desc=True).range(start, end).execute()
    return {"data": res.data or [], "total": total, "page": page, "limit": limit}
@router.post("/tribes", status_code=201)
def create_tribe(
    body: TribeCreateAdmin,
    user_id: str = Depends(require_admin_role),
):
    """Create a tribe (admin only). Admin becomes owner."""
    import json
    data = {
        "name": body.name,
        "description": body.description,
        "cover_image": body.cover_image,
        "avatar_image": body.avatar_image,
        "privacy": body.privacy.value,
        "guidelines": json.dumps(body.guidelines),
        "created_by": user_id,
        "member_count": 1,
    }
    res = community_table("tribes").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to create tribe")

    tribe = res.data[0]
    # Add admin as owner
    community_table("tribe_members").insert({
        "tribe_id": tribe["id"],
        "user_id": user_id,
        "role": "OWNER",
        "status": "JOINED",
    }).execute()
    return tribe
@router.put("/tribes/{tribe_id}")
def update_tribe(
    tribe_id: str,
    body: TribeUpdateAdmin,
    user_id: str = Depends(require_admin_role),
):
    """Update a tribe (admin only)."""
    validate_uuid(tribe_id, "tribe_id")
    import json
    update_data = {}
    for field, value in body.model_dump(exclude_none=True).items():
        if isinstance(value, Enum):
            update_data[field] = value.value
        elif isinstance(value, list):
            update_data[field] = json.dumps(value)
        else:
            update_data[field] = value

    if not update_data:
        raise HTTPException(status_code=400, detail="No fields to update")

    res = community_table("tribes").update(update_data).eq("id", tribe_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Tribe not found")
    return res.data[0]
@router.delete("/tribes/{tribe_id}")
def delete_tribe(
    tribe_id: str,
    user_id: str = Depends(get_current_user),
):
    """Delete a tribe (admin only). Cascades to members."""
    require_admin_role(user_id)
    validate_uuid(tribe_id, "tribe_id")
    community_table("tribes").delete().eq("id", tribe_id).execute()
    return {"status": "deleted", "id": tribe_id}
@router.get("/tribes/{tribe_id}/members")
def get_tribe_members(
    tribe_id: str,
    user_id: str = Depends(require_admin_role),
):
    """Get tribe members with profile info (admin only)."""
    validate_uuid(tribe_id, "tribe_id")

    res = (
        community_table("tribe_members")
        .select("*")
        .eq("tribe_id", tribe_id)
        .order("created_at")
        .execute()
    )

    members = res.data or []

    user_ids = sorted({
        str(row.get("user_id"))
        for row in members
        if row.get("user_id")
    })

    profile_map = {}

    if user_ids:
        profile_res = (
            community_table("profiles")
            .select("id, full_name, email, avatar_url")
            .in_("id", user_ids)
            .execute()
        )

        profile_map = {
            str(row["id"]): {
                "full_name": row.get("full_name"),
                "email": row.get("email"),
                "avatar_url": row.get("avatar_url"),
            }
            for row in (profile_res.data or [])
        }

    for member in members:
        member["profiles"] = profile_map.get(
            str(member.get("user_id"))
        )

    return members


# ========== NOTIFICATIONS (App-wide) ==========

class NotificationType(str, Enum):
    PUSH_REMINDER = "PUSH_REMINDER"
    SOCIAL_NUDGE = "SOCIAL_NUDGE"
    CHALLENGE_INVITE = "CHALLENGE_INVITE"
    FRIEND_REQUEST = "FRIEND_REQUEST"
    ACTIVITY_INVITE = "ACTIVITY_INVITE"
    ANNOUNCEMENT = "ANNOUNCEMENT"

class NotificationCreateAdmin(BaseModel):
    user_id: Optional[str] = None
    notification_type: NotificationType = NotificationType.ANNOUNCEMENT
    title: str = Field(..., min_length=1, max_length=255)
    body: str = Field(..., min_length=1, max_length=2000)

class BroadcastNotification(BaseModel):
    notification_type: NotificationType = NotificationType.ANNOUNCEMENT
    title: str = Field(..., min_length=1, max_length=255)
    body: str = Field(..., min_length=1, max_length=2000)


@router.get("/notifications")
def list_notifications(
    page: int = Query(1, ge=1),
    limit: int = Query(30, ge=1, le=100),
    user_id: str = Depends(require_admin_role),
):
    """List recent notifications across all users (admin only)."""
    start = (page - 1) * limit
    end = start + limit - 1

    count_res = notification_table("notifications").select("id", count="exact").execute()
    total = count_res.count or 0

    res = notification_table("notifications").select("*") \
        .order("created_at", desc=True).range(start, end).execute()
    return {"data": res.data or [], "total": total, "page": page, "limit": limit}
@router.post("/notifications", status_code=201)
def create_notification(
    body: NotificationCreateAdmin,
    user_id: str = Depends(require_admin_role),
):
    """Send a notification to a specific user (admin only)."""
    if body.user_id:
        validate_uuid(body.user_id, "user_id")
    data = {
        "user_id": body.user_id,
        "type": body.notification_type.value,
        "title": body.title,
        "body": body.body,
        "read": False,
    }
    res = notification_table("notifications").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to create notification")
    return res.data[0]
@router.post("/notifications/broadcast", status_code=201)
def broadcast_notification(
    body: BroadcastNotification,
    user_id: str = Depends(require_admin_role),
):
    """Send a notification to ALL users (admin only)."""
    # Get all user IDs
    users_res = profile_table().select("id").execute()
    if not users_res.data:
        return {"sent": 0}

    notifications = []
    for user in users_res.data:
        notifications.append({
            "user_id": user["id"],
            "type": body.notification_type.value,
            "title": body.title,
            "body": body.body,
            "read": False,
        })

    # Batch insert
    res = notification_table("notifications").insert(notifications).execute()
    return {"sent": len(res.data) if res.data else 0, "total_users": len(users_res.data)}
@router.delete("/notifications/{notification_id}")
def delete_notification(
    notification_id: str,
    user_id: str = Depends(require_admin_role),
):
    """Delete a notification (admin only)."""
    validate_uuid(notification_id, "notification_id")
    notification_table("notifications").delete().eq("id", notification_id).execute()
    return {"status": "deleted", "id": notification_id}
# ========== FILE UPLOAD ==========

@router.post("/upload")
async def upload_file(
    file: UploadFile = File(...),
    folder: str = FastForm("general"),
    user_id: str = Depends(require_admin_role),
):
    """Upload an admin asset to S3 and return the stable HealthTribe media URL."""

    if not file.filename:
        raise HTTPException(status_code=400, detail="No file provided")

    ext = file.filename.rsplit(".", 1)[-1].lower() if "." in file.filename else "bin"
    content_type = (file.content_type or "application/octet-stream").split(";", 1)[0].lower()

    # Max 50MB
    contents = await file.read()
    if len(contents) > 50 * 1024 * 1024:
        raise HTTPException(status_code=400, detail="File too large (max 50MB)")

    if ext == "json":
        _validate_lottie_json(contents)
        content_type = "application/json"
    elif ext == "lottie":
        try:
            _validate_dot_lottie(contents)
            content_type = "application/vnd.lottie+zip"
        except HTTPException as dot_lottie_error:
            try:
                _validate_lottie_json(contents)
            except HTTPException:
                raise dot_lottie_error
            # Plain JSON Lottie files uploaded as .lottie must be served with a
            # .json URL so clients do not try the dotLottie ZIP decoder.
            ext = "json"
            content_type = "application/json"
    else:
        # Validate file type
        allowed_types = {
            "image": ["image/jpeg", "image/png", "image/webp", "image/gif", "image/svg+xml"],
            "audio": ["audio/mpeg", "audio/mp3", "audio/wav", "audio/ogg", "audio/aac", "audio/x-m4a", "audio/mp4"],
            "video": ["video/mp4", "video/webm", "video/quicktime", "video/x-msvideo"],
        }
        all_allowed = []
        for types in allowed_types.values():
            all_allowed.extend(types)

        if content_type not in all_allowed:
            raise HTTPException(status_code=400, detail=f"File type '{content_type}' not allowed")

        if content_type in {
            "image/jpeg", "image/png", "image/webp", "image/gif",
            "video/mp4", "video/webm", "video/quicktime", "video/x-msvideo",
        }:
            from services.moderation_media import validate_media_signature
            sig_ok, sig_err = validate_media_signature(contents, content_type)
            if not sig_ok:
                raise HTTPException(status_code=400, detail=sig_err or "Invalid media signature")

    # Generate unique filename
    unique_name = f"{folder}/{uuid_mod.uuid4().hex}.{ext}"

    try:
        put_object_bytes(
            UPLOAD_BUCKET,
            unique_name,
            contents,
            content_type,
            private=False,
        )
        public_url = public_media_api_url(UPLOAD_BUCKET, unique_name)
    except Exception as error:
        logger.error(
            "Admin S3 upload failed for %s as %s: %s",
            unique_name,
            content_type,
            error,
        )
        raise HTTPException(status_code=500, detail="Upload failed. Please try again.")

    return {"url": public_url, "filename": file.filename, "size": len(contents)}


# ========== USERS ==========

class AdminResetPasswordRequest(BaseModel):
    password: str = Field(..., min_length=6, max_length=72)


@router.post("/users/{user_id}/reset-password")
def admin_reset_user_password(
    user_id: str,
    body: AdminResetPasswordRequest,
    _admin: str = Depends(require_admin_role),
):
    """Admin sets a new password for any user."""
    validate_uuid(user_id, "user_id")
    try:
        update_password_parallel(
            user_id,
            body.password,
        )
    except Exception as e:
        logger.error("admin reset password failed for %s: %s", user_id, e)
        raise HTTPException(status_code=500, detail="Failed to reset password")
    return {"success": True}


@router.post("/users/{user_id}/reparse-documents")
def admin_reparse_user_documents(
    user_id: str,
    clean: bool = Query(True, description="Wipe existing lab_report vitals + insights before re-parsing"),
    _admin: str = Depends(require_admin_role),
):
    """Admin triggers Gemini re-parse of all of a user's uploaded documents."""
    validate_uuid(user_id, "user_id")
    from routers.health import reparse_user_documents
    try:
        return reparse_user_documents(user_id, clean=clean)
    except HTTPException:
        raise
    except Exception as e:
        logger.error("admin reparse failed for %s: %s", user_id, e)
        raise HTTPException(status_code=500, detail="Failed to re-parse documents")


# ========== DASHBOARD STATS ==========

@router.get("/media")
def list_admin_media(
    bucket: str = Query("admin-uploads"),
    prefix: str = Query(""),
    limit: int = Query(200, ge=1, le=1000),
    _admin: str = Depends(require_admin_role),
):
    """List S3-backed public admin media for Learn Hub asset pickers."""
    if bucket not in PUBLIC_MEDIA_SOURCE_BUCKETS:
        raise HTTPException(
            status_code=400,
            detail="Unsupported public media bucket",
        )

    try:
        objects = list_objects(
            bucket,
            prefix,
            private=False,
            limit=limit,
        )
    except Exception as exc:
        logger.error(
            "Failed to list admin media %s/%s: %s",
            bucket,
            prefix,
            exc,
        )
        raise HTTPException(
            status_code=500,
            detail="Failed to list media",
        )

    return [
        {
            **item,
            "bucket": bucket,
            "url": public_media_api_url(
                bucket,
                item["path"],
            ),
        }
        for item in objects
    ]


@router.delete("/media")
def delete_media(
    url: str = Query(..., description="HealthTribe or legacy storage URL of the file to delete"),
    user_id: str = Depends(require_admin_role),
):
    """Delete an S3-backed storage object referenced by a HealthTribe or legacy URL."""
    resolved = resolve_storage_reference(url)
    if not resolved:
        raise HTTPException(status_code=400, detail="Invalid storage URL")

    bucket_name, file_path = resolved
    private = bucket_name in PRIVATE_SOURCE_BUCKETS
    if bucket_name not in PUBLIC_MEDIA_SOURCE_BUCKETS and not private:
        raise HTTPException(status_code=400, detail="Unsupported storage bucket")

    try:
        delete_object(bucket_name, file_path, private=private)
        return {"status": "deleted", "bucket": bucket_name, "path": file_path}
    except Exception as e:
        logger.error("Failed to delete media %s/%s: %s", bucket_name, file_path, e)
        raise HTTPException(status_code=500, detail="Failed to delete file")


@router.put("/mm/sessions/{session_id}/clear-media")
def clear_session_media(
    session_id: str,
    field: str = Query(..., description="Field to clear: audio_url, video_url, or image_url"),
    user_id: str = Depends(require_admin_role),
):
    """Delete a media file from storage and clear the field on the session. Admin only."""
    validate_uuid(session_id, "session_id")

    allowed_fields = ["audio_url", "video_url", "image_url"]
    if field not in allowed_fields:
        raise HTTPException(status_code=400, detail=f"field must be one of: {allowed_fields}")

    # Get current URL
    session_res = batch2_table("mm_sessions").select(field).eq("id", session_id).execute()
    if not session_res.data:
        raise HTTPException(status_code=404, detail="Session not found")

    current_url = session_res.data[0].get(field)

    # Delete S3 object for both current HealthTribe URLs and legacy Supabase URLs.
    if current_url:
        resolved = resolve_storage_reference(current_url)
        if resolved:
            bucket_name, file_path = resolved
            try:
                delete_object(
                    bucket_name,
                    file_path,
                    private=bucket_name in PRIVATE_SOURCE_BUCKETS,
                )
            except Exception as e:
                logger.warning("Failed to delete storage file for session %s: %s", session_id, e)

    # Clear the field in DB
    res = batch2_table("mm_sessions").update({field: None}).eq("id", session_id).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to update session")

    return {"status": "cleared", "field": field, "session_id": session_id}


@router.get("/openapi/info")
def get_openapi_info(user_id: str = Depends(require_admin_role)):
    """Read on-disk openapi.json — endpoint count, last-modified time, schemas size."""
    import json as _json
    from pathlib import Path as _Path
    import datetime as _dt
    p = _Path(__file__).resolve().parent.parent / "openapi.json"
    if not p.exists():
        return {
            "exists": False,
            "path": str(p),
            "endpoint_count": 0,
            "last_generated": None,
            "size_bytes": 0,
            "swagger_url": "/docs",
            "openapi_url": "/openapi.json",
            "alias_url": "/swagger",
        }
    try:
        with open(p, "r", encoding="utf-8") as f:
            spec = _json.load(f)
        endpoint_count = sum(
            1
            for _path, methods in (spec.get("paths") or {}).items()
            for m in (methods or {})
            if m.lower() in {"get", "post", "put", "patch", "delete"}
        )
        return {
            "exists": True,
            "path": str(p),
            "endpoint_count": endpoint_count,
            "last_generated": _dt.datetime.utcfromtimestamp(p.stat().st_mtime).isoformat() + "Z",
            "size_bytes": p.stat().st_size,
            "openapi_version": spec.get("openapi"),
            "api_title": (spec.get("info") or {}).get("title"),
            "api_version": (spec.get("info") or {}).get("version"),
            "swagger_url": "/docs",
            "openapi_url": "/openapi.json",
            "alias_url": "/swagger",
        }
    except Exception as e:
        logger.error("openapi info read error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to read openapi.json")


@router.post("/openapi/regenerate")
def regenerate_openapi(user_id: str = Depends(require_admin_role)):
    """Regenerate openapi.json from the live FastAPI route table.

    Idempotent. Writes ./openapi.json next to main.py. Returns the new endpoint
    count and timestamp so the admin UI can show a confirmation toast.
    """
    import json as _json
    from pathlib import Path as _Path
    import datetime as _dt
    try:
        # Lazy import to avoid circular at module load
        from main import app as _app
        spec = _app.openapi()
        out = _Path(__file__).resolve().parent.parent / "openapi.json"
        with open(out, "w", encoding="utf-8") as f:
            _json.dump(spec, f, indent=2)
        endpoint_count = sum(
            1
            for _path, methods in (spec.get("paths") or {}).items()
            for m in (methods or {})
            if m.lower() in {"get", "post", "put", "patch", "delete"}
        )
        return {
            "regenerated": True,
            "path": str(out),
            "endpoint_count": endpoint_count,
            "size_bytes": out.stat().st_size,
            "regenerated_at": _dt.datetime.utcnow().isoformat() + "Z",
            "api_version": (spec.get("info") or {}).get("version"),
            "swagger_url": "/docs",
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error("openapi regenerate error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to regenerate openapi.json")


@router.get("/docs/list")
def list_arch_docs(user_id: str = Depends(require_admin_role)):
    """List markdown files under htt-flutter/docs/ for the admin Architecture → Diagrams tab.

    Returns one entry per .md file with a count of fenced ```mermaid blocks so the
    UI can render a tree (Architecture / Modules / Flows) and badges. Only files
    inside the docs/ root are exposed; symlinks pointing outside are skipped.
    """
    from pathlib import Path as _Path
    import re as _re

    docs_root = (_Path(__file__).resolve().parent.parent / "docs").resolve()
    if not docs_root.is_dir():
        return {"docs_root": str(docs_root), "items": []}

    mermaid_open = _re.compile(r"^```mermaid\b", _re.MULTILINE)
    title_re = _re.compile(r"^#\s+(.+?)\s*$", _re.MULTILINE)

    sections = {"architecture": "Architecture", "modules": "Modules", "flows": "Flows"}
    items: list[dict] = []
    for sub, label in sections.items():
        sub_dir = docs_root / sub
        if not sub_dir.is_dir():
            continue
        for md in sorted(sub_dir.glob("*.md")):
            try:
                # Path-traversal guard — must remain inside docs_root
                resolved = md.resolve()
                resolved.relative_to(docs_root)
            except (ValueError, OSError):
                continue
            try:
                text = md.read_text(encoding="utf-8")
            except Exception as e:
                logger.warning("docs read error for %s: %s", md, e)
                continue
            title_match = title_re.search(text)
            items.append({
                "path": f"{sub}/{md.name}",
                "section": sub,
                "section_label": label,
                "title": title_match.group(1) if title_match else md.stem,
                "filename": md.name,
                "mermaid_count": len(mermaid_open.findall(text)),
                "size_bytes": md.stat().st_size,
            })

    return {"docs_root": str(docs_root), "items": items}


@router.get("/docs/raw")
def read_arch_doc(path: str = Query(..., min_length=1, max_length=200), user_id: str = Depends(require_admin_role)):
    """Return raw markdown for one doc under docs/. Path is relative to docs/, e.g. `flows/otp-login.md`.

    Hard guard: rejects absolute paths, `..` segments, and any resolved path that
    escapes the docs/ root.
    """
    from pathlib import Path as _Path

    if path.startswith("/") or path.startswith("\\") or ".." in path.replace("\\", "/").split("/"):
        raise HTTPException(status_code=400, detail="Invalid path")
    if not path.endswith(".md"):
        raise HTTPException(status_code=400, detail="Only .md files are exposed")

    docs_root = (_Path(__file__).resolve().parent.parent / "docs").resolve()
    target = (docs_root / path).resolve()
    try:
        target.relative_to(docs_root)
    except ValueError:
        raise HTTPException(status_code=400, detail="Invalid path")
    if not target.is_file():
        raise HTTPException(status_code=404, detail="Doc not found")

    try:
        return {"path": path, "content": target.read_text(encoding="utf-8")}
    except Exception as e:
        logger.error("docs raw read error for %s: %s", path, e)
        raise HTTPException(status_code=500, detail="Failed to read doc")


@router.get("/stats")
def get_admin_stats(user_id: str = Depends(require_admin_role)):
    """Get content counts for admin dashboard."""
    mm_count = batch2_table("mm_sessions").select("id", count="exact").execute()
    themes_count = batch2_table("mm_player_themes").select("id", count="exact").execute()
    exercises_count = fitness_table("tf_exercises").select("id", count="exact").execute()
    browse_count = batch2_table("tf_browse_items").select("id", count="exact").execute()
    plans_count = fitness_table("tf_workout_plans").select("id", count="exact").execute()
    users_count = profile_table().select("id", count="exact").execute()
    tribes_count = community_table("tribes").select("id", count="exact").execute()
    notif_count = notification_table("notifications").select("id", count="exact").execute()

    return {
        "mind_mirror_sessions": mm_count.count or 0,
        "player_themes": themes_count.count or 0,
        "exercises": exercises_count.count or 0,
        "browse_items": browse_count.count or 0,
        "workout_plans": plans_count.count or 0,
        "total_users": users_count.count or 0,
        "tribes": tribes_count.count or 0,
        "notifications": notif_count.count or 0,
    }
