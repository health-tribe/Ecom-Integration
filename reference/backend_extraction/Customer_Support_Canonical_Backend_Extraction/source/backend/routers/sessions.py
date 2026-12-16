from datetime import datetime
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from auth_deps import get_current_user
from canonical_identity import get_linked_user_ids
from integrations.storage import (
    PUBLIC_MEDIA_SOURCE_BUCKETS,
    public_media_api_url,
    resolve_storage_reference,
)
from repositories.sessions import (
    get_sessions as get_sessions_from_rds,
    get_session_by_id,
    get_user_history as get_user_history_from_rds,
    get_player_themes,
)
from enums import FilterTag, LevelType
from schemas import (
    PlayerThemeModel,
    SessionModel,
    SessionRatingReq,
    UserHistoryModel,
    validate_uuid,
)
from repositories.community_compat import community_table
from repositories.community_compat import batch2_table

router = APIRouter()

# Legacy routes registered under /api prefix to preserve original URLs
legacy_router = APIRouter()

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


class PlaybackProgressBody(BaseModel):
    session_id: Optional[str] = None
    position_seconds: Optional[int] = Field(None, ge=0)
    progress_seconds: Optional[int] = Field(None, ge=0)
    played_seconds: Optional[int] = Field(None, ge=0)
    duration_seconds: Optional[int] = Field(None, ge=0)
    progress: Optional[float] = Field(None, ge=0, le=1)
    completed: bool = False
    is_completed: Optional[bool] = None
    status: Optional[str] = None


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


def _normalize_session_media(value: Optional[str]) -> Optional[str]:
    text = str(value or "").strip()
    if not text:
        return value
    resolved = resolve_storage_reference(text)
    if resolved and resolved[0] in PUBLIC_MEDIA_SOURCE_BUCKETS:
        return public_media_api_url(resolved[0], resolved[1])
    if "/" in text and not text.startswith(("http://", "https://", "/")):
        bucket, obj = text.split("/", 1)
        if bucket in PUBLIC_MEDIA_SOURCE_BUCKETS and obj:
            return public_media_api_url(bucket, obj)
    return text


def _session_row_to_model(row: dict) -> SessionModel:
    return SessionModel(
        id=str(row.get("id")),
        title=str(row.get("title") or ""),
        description=row.get("description"),
        audio_url=_normalize_session_media(row.get("audio_url")) or "",
        video_url=_normalize_session_media(row.get("video_url")),
        video_mute=row.get("video_mute", "MUTE"),
        image_url=_normalize_session_media(row.get("image_url")),
        duration_seconds=row.get("duration_seconds", 0),
        author=row.get("author"),
        rating=row.get("rating", 0.0),
        rating_count=row.get("rating_count", 0),
        filter_tag=FilterTag(row.get("filter_tag")),
        level_type=LevelType(_public_mm_level(row.get("level_type"))),
        created_at=datetime.fromisoformat(row.get("created_at").replace("Z", "+00:00")) if row.get("created_at") else datetime.now(),
    )


def _history_row_to_model(row: dict) -> UserHistoryModel:
    return UserHistoryModel(
        id=str(row.get("id")),
        user_id=str(row.get("user_id")),
        session_id=str(row.get("session_id")),
        progress_seconds=row.get("progress_seconds", 0),
        completed=row.get("completed", False),
        last_played_at=datetime.fromisoformat(row.get("last_played_at").replace("Z", "+00:00")) if row.get("last_played_at") else datetime.now(),
    )


def _resolve_progress_seconds(body: PlaybackProgressBody) -> int:
    if body.position_seconds is not None:
        return body.position_seconds
    if body.progress_seconds is not None:
        return body.progress_seconds
    if body.played_seconds is not None:
        return body.played_seconds
    if body.progress is not None and body.duration_seconds:
        return int(body.progress * body.duration_seconds)
    return 0


def _upsert_history(
    *,
    session_id: str,
    body: PlaybackProgressBody,
    user_id: str,
) -> UserHistoryModel:
    validate_uuid(session_id, "session_id")
    existing_session = batch2_table("mm_sessions").select("id").eq("id", session_id).execute()
    if not existing_session.data:
        raise HTTPException(status_code=404, detail="Session not found")

    progress_seconds = _resolve_progress_seconds(body)
    completed = body.completed or bool(body.is_completed) or (body.status or "").lower() == "completed"
    data = {
        "user_id": user_id,
        "session_id": session_id,
        "progress_seconds": progress_seconds,
        "completed": completed,
        "last_played_at": datetime.utcnow().isoformat(),
    }

    res = community_table("mm_user_history").upsert(
        data,
        on_conflict="user_id,session_id",
    ).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to save playback progress")
    return _history_row_to_model(res.data[0])


@router.get("/", response_model=List[SessionModel])
def get_sessions(
    type: Optional[FilterTag] = None,
    query: Optional[str] = None,
):
    """Retrieves all available sessions, optionally filtered by type and query."""
    rows = get_sessions_from_rds(
        filter_tag=type.value if type else None,
        query=query,
    )
    return [_session_row_to_model(row) for row in rows]


@router.get("/{session_id}", response_model=SessionModel)
def get_session_detail(session_id: str):
    """Fetches detailed information for a single session."""
    validate_uuid(session_id, "session_id")

    row = get_session_by_id(session_id)
    if not row:
        raise HTTPException(status_code=404, detail="Session not found")

    return _session_row_to_model(row)


@legacy_router.get("/categories")
def get_categories():
    """Returns the list of FilterTags (SLEEP, GUIDED, RELAX, etc.)"""
    return [tag.value for tag in FilterTag]


@router.post("/{session_id}/rating")
def rate_session(
    session_id: str,
    rating_req: SessionRatingReq,
    user_id: str = Depends(get_current_user),
):
    """Allows the user to submit a rating for a session."""
    validate_uuid(session_id, "session_id")

    if not (1.0 <= rating_req.rating <= 5.0):
        raise HTTPException(status_code=400, detail="Rating must be between 1.0 and 5.0")

    # Fetch current values and update atomically using service_client for both read and write
    res = batch2_table("mm_sessions").select("rating, rating_count").eq("id", session_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Session not found")

    current_rating = res.data[0].get("rating") or 0.0
    current_count = res.data[0].get("rating_count") or 0

    new_count = current_count + 1
    new_rating = round(((current_rating * current_count) + rating_req.rating) / new_count, 2)

    # Use eq on rating_count to detect concurrent updates (optimistic lock)
    update_res = batch2_table("mm_sessions").update({
        "rating": new_rating,
        "rating_count": new_count,
    }).eq("id", session_id).eq("rating_count", current_count).execute()

    if not update_res.data:
        # Concurrent update detected — retry once with fresh values
        res2 = batch2_table("mm_sessions").select("rating, rating_count").eq("id", session_id).execute()
        if not res2.data:
            raise HTTPException(status_code=500, detail="Failed to update rating")
        current_rating = res2.data[0].get("rating") or 0.0
        current_count = res2.data[0].get("rating_count") or 0
        new_count = current_count + 1
        new_rating = round(((current_rating * current_count) + rating_req.rating) / new_count, 2)
        update_res = batch2_table("mm_sessions").update({
            "rating": new_rating,
            "rating_count": new_count,
        }).eq("id", session_id).execute()
        if not update_res.data:
            raise HTTPException(status_code=500, detail="Failed to update rating")

    return {"status": "success", "session_id": session_id, "new_rating": new_rating, "rating_count": new_count}


@legacy_router.get("/user/history", response_model=List[UserHistoryModel])
def get_user_history(user_id: str = Depends(get_current_user)):
    """Tracks sessions the user has previously started or completed."""
    rows = []
    for linked_id in dict.fromkeys(map(str, get_linked_user_ids(user_id))):
        rows.extend(get_user_history_from_rds(linked_id))
    # Playback is a per-session state, not a cumulative score. Choose the
    # most recently played row rather than summing progress across aliases.
    by_session = {}
    for row in rows:
        session_id = str(row["session_id"])
        previous = by_session.get(session_id)
        if previous is None or str(row.get("last_played_at") or "") > str(previous.get("last_played_at") or ""):
            by_session[session_id] = row
    history = []
    for row in sorted(by_session.values(), key=lambda r: str(r.get("last_played_at") or ""), reverse=True):
        history.append(_history_row_to_model({**row, "user_id": user_id}))
    return history


@legacy_router.post("/user/history", response_model=UserHistoryModel)
def record_user_history(
    body: PlaybackProgressBody,
    user_id: str = Depends(get_current_user),
):
    """Create or update Mind Mirror playback progress for the current user."""
    session_id = (body.session_id or "").strip()
    if not session_id:
        raise HTTPException(status_code=400, detail="session_id is required")
    return _upsert_history(session_id=session_id, body=body, user_id=user_id)


@router.post("/{session_id}/history", response_model=UserHistoryModel)
def record_session_history(
    session_id: str,
    body: PlaybackProgressBody,
    user_id: str = Depends(get_current_user),
):
    """Create or update playback history for a session."""
    return _upsert_history(session_id=session_id, body=body, user_id=user_id)


@router.post("/{session_id}/progress", response_model=UserHistoryModel)
@router.put("/{session_id}/progress", response_model=UserHistoryModel)
@router.patch("/{session_id}/progress", response_model=UserHistoryModel)
def record_session_progress(
    session_id: str,
    body: PlaybackProgressBody,
    user_id: str = Depends(get_current_user),
):
    """Create or update playback progress for a session."""
    return _upsert_history(session_id=session_id, body=body, user_id=user_id)


@legacy_router.get("/config/theme", response_model=List[PlayerThemeModel])
def get_config_theme():
    """Fetch PlayerTheme settings if stored server-side."""
    rows = get_player_themes()
    return [
        PlayerThemeModel(
            id=str(row.get("id")),
            theme_name=row.get("theme_name"),
            bg_color=row.get("bg_color"),
            accent_color=row.get("accent_color"),
            is_dark_mode=row.get("is_dark_mode", True),
        )
        for row in rows
    ]
