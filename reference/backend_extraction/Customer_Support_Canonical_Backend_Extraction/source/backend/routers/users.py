from repositories.community_compat import final_db_table
import hashlib
import json
import logging
import os
import random
import re
import urllib.error
import urllib.request
from uuid import uuid4
from datetime import date, datetime, timedelta, timezone
from schemas.onboarding import validate_choice
from fastapi import APIRouter, HTTPException, Depends, Query, UploadFile, File, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field, field_validator, model_validator
from typing import Optional, List, Any, Dict

from database import (
    supabase,
    service_client,
    service_role_key,
    url as supabase_url,
)
from repositories.users import (
    create_user_activity,
    get_user_reminder_preferences,
    list_user_activity,
    upsert_user_reminder_preferences,
)
from repositories.documents import (
    create_user_document,
    delete_user_document,
    get_document_owner,
    list_user_documents,
)
from repositories.vitals import (
    create_user_vital,
    list_user_vitals,
)
from auth_deps import get_current_user, get_current_user_optional
from canonical_identity import (
    resolve_many_to_canonical_strict,
    CanonicalIdentityLookupError,
    get_linked_user_ids,
    get_linked_user_ids_map,
    resolve_canonical_user_id,
)
from parallel_auth_service import update_password_parallel
from redis_client import redis_client
from notification_delivery import create_app_notification
from repositories.profiles import _get_connection, profile_table
from repositories.social_graph import social_graph_table
from repositories.notifications import notification_table
from repositories.buddy_sharing import buddy_sharing_table
from repositories.challenges import challenge_table
from repositories.fitness import fitness_table
from repositories.nutrition import nutrition_table
from repositories.community_compat import batch2_table
from healthtribe_cache.social_graph_sets import (
    invalidate_graph, read_graph_set, replace_graph_set, enabled as social_graph_cache_enabled,
)
from healthtribe_cache.relationship_status import (
    get_cached_relationship_status, cache_relationship_status,
    invalidate_relationship_pairs,
)
from healthtribe_cache.stories_friends import invalidate_friends_for_viewer
from healthtribe_cache.stories_discover import invalidate_discover_stories
from integrations.storage import (
    delete_object,
    extract_object_path,
    public_media_api_url,
    put_object_bytes,
    storage_key,
)
from services.discovery_engine import (
    normalize_profile_avatar_storage_key,
    resolve_safe_profile_avatar_url,
)
from services.moderation_media import validate_media_signature


UUID_PATTERN = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
    re.IGNORECASE,
)


def validate_uuid(value: str, field_name: str = "id") -> str:
    if not UUID_PATTERN.match(value):
        raise HTTPException(status_code=422, detail=f"Invalid UUID format for {field_name}: {value}")
    return value


async def _invalidate_user_cache(user_id: str):
    """Invalidate cached user profile and dashboard summary for a user."""
    try:
        user_id = resolve_canonical_user_id(user_id)
        await redis_client.delete(f"user:{user_id}:profile")
        await redis_client.delete(f"user:{user_id}:dashboard_summary")
        await redis_client.delete(f"user:{user_id}:profile:v2")
        await redis_client.delete(f"user:{user_id}:dashboard_summary:v2")
    except Exception as e:
        logger.warning(f"Redis user cache eviction error: {e}")


async def _invalidate_social_projections(
    request: Request, *canonical_ids: str, privacy_changed: bool = False,
    relationship_pairs: Optional[list[tuple[str, str]]] = None,
) -> None:
    """Best-effort Valkey invalidation after authoritative relationship/profile mutations.

    Cache is advisory; permission decisions must always come from PostgreSQL.
    """
    cache = getattr(getattr(request.app, "state", None), "ht_cache", None)
    if cache is None:
        return
    if relationship_pairs:
        try:
            await invalidate_relationship_pairs(cache, *relationship_pairs)
        except Exception as exc:
            logger.warning("Valkey pairwise eviction failed (%s)", type(exc).__name__)
    try:
        users = set(map(str, canonical_ids))
        await invalidate_graph(cache, *users)
        # Both users are evicted for relationship state changes. On new friends
        # posts, other viewers rely on bounded 15-second candidate TTL.
        for uid in users:
            await invalidate_friends_for_viewer(cache, uid)
        if privacy_changed:
            await invalidate_discover_stories(cache)
    except Exception as exc:
        logger.warning("Valkey social projection eviction failed (%s)", type(exc).__name__)


logger = logging.getLogger("healthtribe.users")

router = APIRouter()
alias_router = APIRouter()

# D3: OTP flow constants for /api/user/changepassword
_OTP_TTL_SECONDS = 300
_OTP_MAX_ATTEMPTS = 3
_OTP_RATE_LIMIT_SECONDS = 60
_FITNESS_GOALS = set(('weight_loss', 'muscle_gain', 'maintenance', 'endurance', 'weight_gain', 'improve_nutrition', 'other'))
_GENDERS = {"male", "female", "other"}
_PROFILE_IMAGE_BUCKET = "profile-images"
_PROFILE_IMAGE_MIME = {
    "image/jpeg": "jpg",
    "image/png": "png",
    "image/webp": "webp",
}
_PROFILE_IMAGE_MAX_BYTES = 5 * 1024 * 1024
_PROFILE_SELECT_COLS = (
    "id, full_name, email, mobile_no, avatar_url, created_at, "
    "date_of_birth, gender, weight_kg, height_cm, fitness_goal"
)
_ISO_DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")


def _fetch_profile_from_db(user_id: str):
    """Safely fetch profile row including is_private if column exists."""
    try:
        res = profile_table().select(_PROFILE_SELECT_COLS + ", is_private").eq("id", user_id).execute()
        if res.data:
            return res
    except Exception as e:
        if "is_private" in str(e):
            pass
        else:
            raise
    return profile_table().select(_PROFILE_SELECT_COLS).eq("id", user_id).execute()


# --- MODELS ---

class ProfileResponse(BaseModel):
    id: str
    full_name: Optional[str] = None
    email: Optional[str] = None
    mobile_no: Optional[str] = None
    avatar_url: Optional[str] = None
    created_at: Optional[str] = None
    is_private: Optional[bool] = False


class ProfileUpdate(BaseModel):
    full_name: Optional[str] = None
    name: Optional[str] = None
    email: Optional[str] = None
    mobile_no: Optional[str] = None
    avatar_url: Optional[str] = None
    date_of_birth: Optional[str] = None
    gender: Optional[str] = None
    is_private: Optional[bool] = None


    @model_validator(mode="before")
    @classmethod
    def reject_literal_age(cls, data: Any) -> Any:
        # D2: `age` must NEVER be written; callers send date_of_birth and we derive age.
        if isinstance(data, dict) and "age" in data:
            raise ValueError("Do not send `age` — send date_of_birth instead")
        return data

    @field_validator("full_name", "name")
    @classmethod
    def name_clean(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return v
        v = v.strip()
        if len(v) > 100:
            raise ValueError("Name must be 100 characters or fewer")
        return v

    @field_validator("email")
    @classmethod
    def email_clean(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return v

        v = v.strip().lower()

        if not v:
            return None

        if len(v) > 254:
            raise ValueError("Email must be 254 characters or fewer")

        if "@" not in v:
            raise ValueError("Invalid email address")

        local, _, domain = v.partition("@")

        if not local or not domain or "." not in domain:
            raise ValueError("Invalid email address")

        return v

    @field_validator("mobile_no")
    @classmethod
    def mobile_no_clean(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return v
        v = v.strip()
        if len(v) > 15:
            raise ValueError("Mobile number must be 15 characters or fewer")
        return v

    @field_validator("date_of_birth")
    @classmethod
    def dob_iso(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return v
        v = v.strip()
        if not _ISO_DATE_RE.match(v):
            raise ValueError("date_of_birth must be ISO YYYY-MM-DD")
        try:
            date.fromisoformat(v)
        except ValueError:
            raise ValueError("date_of_birth is not a valid date")
        return v

    @field_validator("gender")
    @classmethod
    def gender_valid(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return v
        v = v.strip().lower()
        if v not in _GENDERS:
            raise ValueError(f"gender must be one of: {sorted(_GENDERS)}")
        return v


class FitnessUpdate(BaseModel):
    weight: Optional[float] = None
    height: Optional[float] = None
    goal: Optional[str] = None

    @field_validator("goal")
    @classmethod
    def goal_valid(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None

        value = v.strip()

        # Preserve capitalization in the user's custom text.
        if value.startswith("other:"):
            return validate_choice("fit_goal", value)

        return validate_choice("fit_goal", value.lower())


class ChangePasswordRequest(BaseModel):
    otp: str
    new_password: str

    @field_validator("otp")
    @classmethod
    def otp_valid(cls, v: str) -> str:
        v = v.strip()
        if not (v.isdigit() and len(v) == 6):
            raise ValueError("otp must be a 6-digit code")
        return v

    @field_validator("new_password")
    @classmethod
    def password_min(cls, v: str) -> str:
        if len(v) < 6:
            raise ValueError("new_password must be at least 6 characters")
        return v


class VitalCreate(BaseModel):
    metric_type: str
    value: float
    unit: str
    source: str = "manual"
    recorded_at: Optional[str] = None

    @field_validator("metric_type")
    @classmethod
    def metric_type_required(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("metric_type is required")
        return v

    @field_validator("unit")
    @classmethod
    def unit_required(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("unit is required")
        return v


class DocumentCreate(BaseModel):
    title: str = "Untitled"
    file_url: str
    file_type: str = "pdf"

    @field_validator("file_url")
    @classmethod
    def file_url_required(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("file_url is required")
        return v


class ReminderPreferences(BaseModel):
    daily_reminder_enabled: Optional[bool] = None
    daily_reminder_time: Optional[str] = None
    inactivity_nudge_enabled: Optional[bool] = None
    inactivity_nudge_days: Optional[int] = None
    milestone_reminder_enabled: Optional[bool] = None
    deadline_reminder_enabled: Optional[bool] = None
    timezone: Optional[str] = None


# --- HELPERS ---

def _derived_age(dob_iso: Optional[str]) -> Optional[int]:
    if not dob_iso:
        return None
    try:
        # Postgres `date` columns come back as 'YYYY-MM-DD' strings via the SDK.
        dob = date.fromisoformat(str(dob_iso)[:10])
    except (ValueError, TypeError):
        return None
    today = date.today()
    years = today.year - dob.year - ((today.month, today.day) < (dob.month, dob.day))
    return max(years, 0)


def _resolve_user_avatar(
    raw_url: Optional[str],
    user_id: Optional[str],
    *,
    owner_ids: Optional[set[str]] = None,
) -> Optional[str]:
    if not raw_url:
        return None
    uid = str(user_id or "").strip()
    if owner_ids is None and uid:
        owner_ids = set(get_linked_user_ids(uid)) | {uid}
    return resolve_safe_profile_avatar_url(
        raw_url, expected_owner_ids=owner_ids or None
    )


def map_profile_from_db(row: dict, *, owner_ids: Optional[set[str]] = None) -> dict:
    full_name = row.get("full_name")
    dob = row.get("date_of_birth")
    uid = str(row.get("id"))
    return {
        "id": uid,
        "full_name": full_name,
        # D2: alias `name` for PDF compatibility — mirrors full_name.
        "name": full_name,
        "email": row.get("email"),
        "mobile_no": row.get("mobile_no"),
        "avatar_url": _resolve_user_avatar(row.get("avatar_url"), uid, owner_ids=owner_ids),
        "created_at": row.get("created_at"),
        "date_of_birth": dob,
        "age": _derived_age(dob),
        "gender": row.get("gender"),
        "weight_kg": row.get("weight_kg"),
        "height_cm": row.get("height_cm"),
        "fitness_goal": row.get("fitness_goal"),
        "is_private": bool(row.get("is_private", False)),
    }



_PUBLIC_PROFILE_FIELDS = frozenset({
    "id",
    "name",
    "full_name",
    "avatar_url",
    "is_private",
    "followers_count",
    "following_count",
    "is_following",
    "follow_status",
})


def _public_profile_from_data(profile: dict) -> dict:
    """Return only fields approved for public profile viewing."""
    return {
        key: value
        for key, value in profile.items()
        if key in _PUBLIC_PROFILE_FIELDS
    }


def _mask_mobile(m: Optional[str]) -> str:
    if not m:
        return ""
    digits = re.sub(r"\D", "", m)
    if len(digits) < 6:
        return "*" * len(digits)
    return digits[:2] + "*" * (len(digits) - 6) + digits[-4:]


def _normalized_mobile(value: Optional[str]) -> str:
    if not value:
        return ""
    return re.sub(r"\D", "", str(value))


def _auth_user_suggestions(limit: int) -> dict[str, dict]:
    """
    Build auth-style user metadata from canonical RDS profiles.
    """
    try:
        res = (
            profile_table()
            .select(
                "id, full_name, email, mobile_no, avatar_url"
            )
            .limit(limit)
            .execute()
        )

    except Exception as e:
        logger.warning(
            "Failed to fetch profile-backed auth users: %s",
            e,
        )
        return {}

    rows = {}

    for row in (res.data or []):
        user_id = str(
            row.get("id") or ""
        )

        if not user_id:
            continue

        rows[user_id] = {
            "id": user_id,
            "full_name": row.get("full_name"),
            "email": row.get("email"),
            "phone": row.get("mobile_no"),
            "mobile_no": row.get("mobile_no"),
            "avatar_url": row.get("avatar_url"),
        }

    return rows

def _suggestion_from_profile(
    row: dict,
    auth_row: Optional[dict] = None,
    *,
    owner_ids: Optional[set[str]] = None,
) -> dict:
    auth_row = auth_row or {}
    full_name = (
        row.get("full_name")
        or auth_row.get("full_name")
    )
    name = str(full_name).strip() if full_name else ""
    uid = str(row.get("id") or auth_row.get("id") or "")

    return {
        "id": uid,
        "name": name or "User",
        "full_name": name or None,
        "avatar_url": _resolve_user_avatar(
            row.get("avatar_url") or auth_row.get("avatar_url"),
            uid,
            owner_ids=owner_ids,
        ),
    }


def _utcnow() -> datetime:
    return datetime.now(timezone.utc)


def _hash_otp(otp: str) -> str:
    return hashlib.sha256(otp.encode("utf-8")).hexdigest()


# --- ENDPOINTS ---

@router.get("/suggestions")
def get_user_suggestions(
    limit: int = Query(50, ge=1, le=200),
    user_id: Optional[str] = Depends(get_current_user_optional),
):
    """Return canonical, unique, visible user suggestions."""
    try:
        # Retrieve the entire viewer alias group once. Do not trust failed
        # identity lookups when filtering self or known buddies.
        viewer_ids = get_linked_user_ids(user_id) if user_id else []
        excluded_ids = set(viewer_ids)
        if user_id:
            sent = (buddy_sharing_table("buddies")
                    .select("buddy_id, status")
                    .in_("user_id", viewer_ids)
                    .in_("status", ["PENDING", "ACCEPTED"])
                    .execute())
            received = (buddy_sharing_table("buddies")
                        .select("user_id, status")
                        .in_("buddy_id", viewer_ids)
                        .in_("status", ["PENDING", "ACCEPTED"])
                        .execute())
            excluded_ids.update(str(x["buddy_id"]) for x in (sent.data or []) if x.get("buddy_id"))
            excluded_ids.update(str(x["user_id"]) for x in (received.data or []) if x.get("user_id"))
            excluded_ids.add(str(user_id))
        excluded_canonical = set(resolve_many_to_canonical_strict(excluded_ids).values())
        canonical_viewer_id = (
            _canonical_social_user_id(str(user_id)) if user_id else None
        )
        page_size = 200
        max_scanned = 5000  # bounded UAT safeguard; pagination can be optimized later
        offset = 0
        seen_canonical = set()
        suggestions = []
        fields = "id, full_name, avatar_url, is_hidden_from_search, is_deactivated, is_deleted"
        while offset < max_scanned and len(suggestions) < limit:
            res = (profile_table().select(fields)
                   .order("created_at", desc=True)
                   .range(offset, offset + page_size - 1).execute())
            rows = res.data or []
            if not rows:
                break
            offset += len(rows)
            raw_ids = [str(row["id"]) for row in rows if row.get("id") and not row.get("is_deleted") and not row.get("is_deactivated")]
            mapping = resolve_many_to_canonical_strict(raw_ids)
            ordered_ids = []
            page_seen = set()
            for raw_id in raw_ids:
                canonical_id = mapping[raw_id]
                if (canonical_id in excluded_canonical
                        or canonical_id in seen_canonical
                        or canonical_id in page_seen):
                    continue
                page_seen.add(canonical_id)
                ordered_ids.append(canonical_id)
            if ordered_ids:
                if canonical_viewer_id:
                    from repositories.moderation import get_blocked_candidate_ids
                    try:
                        blocked_ids = get_blocked_candidate_ids(
                            canonical_viewer_id, ordered_ids
                        )
                    except Exception as exc:
                        logger.error(
                            "Suggestion block filtering failed (%s)",
                            type(exc).__name__,
                        )
                        raise HTTPException(
                            status_code=503,
                            detail="Suggestions authorization unavailable",
                        ) from exc
                    ordered_ids = [
                        uid for uid in ordered_ids if uid not in blocked_ids
                    ]
            if ordered_ids:
                owner_map = get_linked_user_ids_map(ordered_ids)
                canonical_res = (profile_table().select(fields)
                                 .in_("id", ordered_ids).execute())
                by_id = {str(row["id"]): row for row in (canonical_res.data or [])}
                for canonical_id in ordered_ids:
                    row = by_id.get(canonical_id)
                    if not row or row.get("is_hidden_from_search") or row.get("is_deactivated") or row.get("is_deleted"):
                        continue
                    suggestion = _suggestion_from_profile(
                        row, owner_ids=owner_map.get(canonical_id, {canonical_id})
                    )
                    seen_canonical.add(canonical_id)
                    suggestion["id"] = canonical_id
                    suggestions.append(suggestion)
                    if len(suggestions) >= limit:
                        break
            if len(rows) < page_size:
                break
        return {"suggestions": suggestions}
    except CanonicalIdentityLookupError as exc:
        raise HTTPException(status_code=503, detail="Identity resolution unavailable") from exc
    except HTTPException:
        raise
    except Exception as exc:
        logger.error("Canonical user suggestions error: %s", type(exc).__name__)
        raise HTTPException(status_code=500, detail="Failed to fetch user suggestions") from exc


def _compute_user_follow_counts(user_id: str) -> tuple:
    """Compute unique canonical follower/following counts."""
    canonical_user_id = resolve_canonical_user_id(user_id)
    linked_user_ids = get_linked_user_ids(
        canonical_user_id
    )

    followers_set = set()
    following_set = set()

    try:
        rows = (
            social_graph_table("user_relationships")
            .select("follower_id")
            .in_("following_id", linked_user_ids)
            .eq("status", "ACCEPTED")
            .execute()
        )

        for row in (rows.data or []):
            raw_id = row.get("follower_id")
            if raw_id:
                followers_set.add(
                    resolve_canonical_user_id(str(raw_id))
                )

        rows = (
            social_graph_table("user_relationships")
            .select("following_id")
            .in_("follower_id", linked_user_ids)
            .eq("status", "ACCEPTED")
            .execute()
        )

        for row in (rows.data or []):
            raw_id = row.get("following_id")
            if raw_id:
                following_set.add(
                    resolve_canonical_user_id(str(raw_id))
                )

    except Exception as e:
        logger.warning(
            "Error querying canonical user_relationships "
            "for %s: %s",
            canonical_user_id,
            e,
        )

    try:
        rows = (
            social_graph_table("user_follows")
            .select("follower_id")
            .in_("following_id", linked_user_ids)
            .execute()
        )

        for row in (rows.data or []):
            raw_id = row.get("follower_id")
            if raw_id:
                followers_set.add(
                    resolve_canonical_user_id(str(raw_id))
                )

        rows = (
            social_graph_table("user_follows")
            .select("following_id")
            .in_("follower_id", linked_user_ids)
            .execute()
        )

        for row in (rows.data or []):
            raw_id = row.get("following_id")
            if raw_id:
                following_set.add(
                    resolve_canonical_user_id(str(raw_id))
                )

    except Exception as e:
        logger.warning(
            "Error querying canonical user_follows "
            "for %s: %s",
            canonical_user_id,
            e,
        )

    # Never count an alias of the same canonical account.
    followers_set.discard(canonical_user_id)
    following_set.discard(canonical_user_id)

    return len(followers_set), len(following_set)


@router.get("/profile")
async def get_profile(user_id: str = Depends(get_current_user)):
    """Get own profile."""
    user_id = resolve_canonical_user_id(user_id)
    cache_key = f"user:{user_id}:profile:v2"
    try:
        cached_data = await redis_client.get(cache_key)
        if cached_data:
            return json.loads(cached_data)
    except Exception as e:
        logger.warning(f"Redis cache read error: {e}")

    try:
        res = _fetch_profile_from_db(user_id)
        if not res.data:
            raise HTTPException(status_code=404, detail="Profile not found")
        profile_data = map_profile_from_db(res.data[0])

        # Attach live follow counts
        f_count, fg_count = _compute_user_follow_counts(user_id)
        profile_data["followers_count"] = f_count
        profile_data["following_count"] = fg_count

        try:
            await redis_client.setex(cache_key, 300, json.dumps(profile_data))
        except Exception as e:
            logger.warning(f"Redis cache write error: {e}")

        return profile_data
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Get profile error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to fetch profile")


@router.put("/profile")
@router.patch("/profile")
async def update_profile(body: ProfileUpdate, user_id: str = Depends(get_current_user)):
    """Update profile with cache invalidation."""
    data = {}
    resolved_name = body.full_name if body.full_name is not None else body.name
    if resolved_name is not None:
        data["full_name"] = resolved_name

    if body.email is not None:
        data["email"] = body.email

    if body.mobile_no is not None:
        current_profile = _fetch_profile_from_db(user_id)

        current_mobile = None
        if current_profile.data:
            current_mobile = (
                current_profile.data[0] or {}
            ).get("mobile_no")

        incoming_digits = re.sub(
            r"\D",
            "",
            body.mobile_no or "",
        )[-10:]

        current_digits = re.sub(
            r"\D",
            "",
            current_mobile or "",
        )[-10:]

        if (
            current_digits
            and incoming_digits != current_digits
        ):
            raise HTTPException(
                status_code=409,
                detail=(
                    "Mobile number changes require OTP verification "
                    "via /api/auth/link-mobile/send-otp and "
                    "/api/auth/link-mobile/verify"
                ),
            )

        if not current_digits and incoming_digits:
            raise HTTPException(
                status_code=409,
                detail=(
                    "Adding a mobile number requires OTP verification "
                    "via /api/auth/link-mobile/send-otp and "
                    "/api/auth/link-mobile/verify"
                ),
            )

        if current_digits and incoming_digits == current_digits:
            data["mobile_no"] = body.mobile_no

    if body.avatar_url is not None:
        cleaned_avatar = body.avatar_url.strip()
        if not cleaned_avatar:
            data["avatar_url"] = None
        else:
            owner_ids = {user_id} | set(get_linked_user_ids(user_id))
            portable_key = normalize_profile_avatar_storage_key(
                cleaned_avatar, expected_owner_ids=owner_ids
            )
            if portable_key is not None:
                data["avatar_url"] = portable_key
            else:
                existing_prof = _fetch_profile_from_db(user_id)
                existing_avatar = (
                    (existing_prof.data[0] or {}).get("avatar_url")
                    if existing_prof.data
                    else None
                )
                if cleaned_avatar == (existing_avatar or "").strip():
                    data["avatar_url"] = existing_avatar
                else:
                    raise HTTPException(
                        status_code=422,
                        detail="Invalid or unsupported avatar_url; upload via /api/user/profile/image",
                    )
    if body.is_private is not None:
        data["is_private"] = body.is_private

    # Persist health questionnaire identity fields.
    # These fields are already declared in ProfileUpdate.
    if body.date_of_birth is not None:
        data["date_of_birth"] = body.date_of_birth

    if body.gender is not None:
        data["gender"] = body.gender

    if not data:
        raise HTTPException(status_code=400, detail="No fields to update")

    try:
        payload = {"id": user_id, **data}
        res = profile_table().upsert(
            payload,
            on_conflict="id",
        ).execute()
        if not res.data:
            res = _fetch_profile_from_db(user_id)
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to save profile")

        await _invalidate_user_cache(user_id)
        return map_profile_from_db(res.data[0])
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Update profile error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to update profile")


class PrivacyUpdatePayload(BaseModel):
    is_private: Optional[bool] = None
    is_hidden_from_search: Optional[bool] = None


@router.patch("/profile/privacy")
@router.patch("/privacy")
async def update_profile_privacy(
    request: Request,
    body: PrivacyUpdatePayload,
    user_id: str = Depends(get_current_user),
):
    """Toggle profile privacy (public vs private)."""
    updates = {}
    if body.is_private is not None:
        updates["is_private"] = body.is_private
    if body.is_hidden_from_search is not None:
        updates["is_hidden_from_search"] = body.is_hidden_from_search

    if not updates:
        raise HTTPException(status_code=400, detail="No privacy fields to update")

    try:
        profile_table().update(updates).eq("id", user_id).execute()
        await _invalidate_user_cache(user_id)
        await _invalidate_social_projections(request, _canonical_social_user_id(user_id), privacy_changed=True)
        return {"success": True, "message": "Privacy settings updated", "updated": updates}
    except Exception as e:
        logger.error(f"Failed to update privacy settings for {user_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))



@router.get("/roles")
def get_roles(user_id: str = Depends(get_current_user)):
    """Get user's roles."""
    canonical_user_id = resolve_canonical_user_id(
        user_id
    )

    res = (
        batch2_table("user_roles")
        .select("role")
        .eq("user_id", canonical_user_id)
        .execute()
    )
    roles = sorted({
        str(row["role"])
        for row in (res.data or [])
        if row.get("role")
    })
    if not roles:
        roles = ["user"]
    return {"roles": roles}


@router.get("/vitals")
def get_vitals(
    metric_type: Optional[str] = None,
    limit: int = Query(30, ge=1, le=200),
    user_id: str = Depends(get_current_user),
):
    """List vitals with optional metric_type filter."""
    return list_user_vitals(
        user_id=user_id,
        metric_type=metric_type,
        limit=limit,
    )

@router.post("/vitals", status_code=201)
def create_vital(body: VitalCreate, user_id: str = Depends(get_current_user)):
    """Add a vital record."""
    data = {
        "user_id": user_id,
        "metric_type": body.metric_type,
        "value": body.value,
        "unit": body.unit,
        "source": body.source,
    }
    if body.recorded_at:
        data["recorded_at"] = body.recorded_at

    result = create_user_vital(data)
    if result is None:
        raise HTTPException(status_code=500, detail="Failed to create vital record")
    return result


@router.get("/documents")
def get_documents(user_id: str = Depends(get_current_user)):
    """List user's documents."""
    return list_user_documents(user_id)

@router.post("/documents", status_code=201)
def create_document(body: DocumentCreate, user_id: str = Depends(get_current_user)):
    """Upload document metadata."""
    data = {
        "user_id": user_id,
        "title": body.title,
        "file_url": body.file_url,
        "file_type": body.file_type,
    }
    result = create_user_document(data)
    if result is None:
        raise HTTPException(status_code=500, detail="Failed to create document")
    return result

@router.delete("/documents/{doc_id}")
def delete_document(doc_id: str, user_id: str = Depends(get_current_user)):
    """Delete a document."""
    validate_uuid(doc_id, "doc_id")
    # Verify ownership
    owner_id = get_document_owner(doc_id)
    if owner_id is None:
        raise HTTPException(status_code=404, detail="Document not found")
    if owner_id != user_id:
        raise HTTPException(status_code=403, detail="Not authorized to delete this document")

    delete_user_document(doc_id)
    return {"success": True}

class NotificationUpdatePayload(BaseModel):
    action_status: Optional[str] = None
    read: Optional[bool] = None


@router.get("/notifications")
def get_notifications(
    unread: Optional[str] = None,
    user_id: str = Depends(get_current_user),
):
    """List notifications across canonical and linked identities."""
    canonical_user_id = resolve_canonical_user_id(
        user_id
    )
    linked_user_ids = get_linked_user_ids(
        canonical_user_id
    )

    try:
        query = (
            notification_table("ap_notifications")
            .select("*")
            .in_("user_id", linked_user_ids)
        )

        if unread == "true":
            query = query.eq("read", False)

        query = (
            query
            .order("created_at", desc=True)
            .limit(50)
        )

        res = query.execute()

        if res.data:
            return res.data

    except Exception as e:
        logger.warning(
            "ap_notifications query failed, "
            "falling back: %s",
            e,
        )

    try:
        query = (
            notification_table("notifications")
            .select("*")
            .in_("user_id", linked_user_ids)
        )

        if unread == "true":
            query = query.eq("read", False)

        query = (
            query
            .order("created_at", desc=True)
            .limit(50)
        )

        res = query.execute()
        return res.data or []

    except Exception as e:
        logger.error(
            "notifications query failed: %s",
            e,
        )
        return []


@router.patch("/notifications/{notification_id}")
def update_notification_status(
    notification_id: str,
    payload: NotificationUpdatePayload,
    user_id: str = Depends(get_current_user),
):
    """Update notification state for any linked identity."""
    validate_uuid(
        notification_id,
        "notification_id",
    )

    linked_user_ids = get_linked_user_ids(
        resolve_canonical_user_id(user_id)
    )

    update_data = {}

    if payload.action_status is not None:
        update_data["action_status"] = (
            payload.action_status
        )

    if payload.read is not None:
        update_data["read"] = payload.read

    if not update_data:
        return {"success": True}

    try:
        (
            notification_table("ap_notifications")
            .update(update_data)
            .eq("id", notification_id)
            .in_("user_id", linked_user_ids)
            .execute()
        )
    except Exception:
        pass

    try:
        (
            notification_table("notifications")
            .update(update_data)
            .eq("id", notification_id)
            .in_("user_id", linked_user_ids)
            .execute()
        )
    except Exception:
        pass

    return {
        "success": True,
        "updated": update_data,
    }


@router.put("/notifications/{notification_id}/read")
def mark_notification_read(
    notification_id: str,
    user_id: str = Depends(get_current_user),
):
    """Mark one linked-identity notification as read."""
    validate_uuid(
        notification_id,
        "notification_id",
    )

    linked_user_ids = get_linked_user_ids(
        resolve_canonical_user_id(user_id)
    )

    try:
        (
            notification_table("ap_notifications")
            .update({"read": True})
            .eq("id", notification_id)
            .in_("user_id", linked_user_ids)
            .execute()
        )
    except Exception:
        pass

    try:
        (
            notification_table("notifications")
            .update({"read": True})
            .eq("id", notification_id)
            .in_("user_id", linked_user_ids)
            .execute()
        )
    except Exception:
        pass

    return {"success": True}


@router.put("/notifications/read-all")
def mark_all_notifications_read(
    user_id: str = Depends(get_current_user),
):
    """Mark linked-identity notifications as read."""
    linked_user_ids = get_linked_user_ids(
        resolve_canonical_user_id(user_id)
    )

    try:
        (
            notification_table("ap_notifications")
            .update({"read": True})
            .in_("user_id", linked_user_ids)
            .eq("read", False)
            .execute()
        )
    except Exception:
        pass

    try:
        (
            notification_table("notifications")
            .update({"read": True})
            .in_("user_id", linked_user_ids)
            .eq("read", False)
            .execute()
        )
    except Exception:
        pass

    return {"success": True}


class ActivityCreate(BaseModel):
    activity_type: str = Field(..., min_length=1, max_length=100)
    page_path: Optional[str] = Field(None, max_length=1000)
    masterclass_id: Optional[str] = None
    module_id: Optional[str] = None


@router.post("/activity", status_code=201)
def create_activity(
    body: ActivityCreate,
    user_id: str = Depends(get_current_user),
):
    """Record an authenticated user activity event."""
    if body.masterclass_id:
        validate_uuid(body.masterclass_id, "masterclass_id")

    if body.module_id:
        validate_uuid(body.module_id, "module_id")

    result = create_user_activity(
        user_id=user_id,
        activity_type=body.activity_type.strip(),
        page_path=body.page_path,
        masterclass_id=body.masterclass_id,
        module_id=body.module_id,
    )

    if result is None:
        raise HTTPException(
            status_code=500,
            detail="Failed to record activity",
        )

    return result


@router.get("/activity")
def get_activity(
    limit: int = Query(50, ge=1, le=200),
    user_id: str = Depends(get_current_user),
):
    """Get activity log entries."""
    return list_user_activity(
        user_id=user_id,
        limit=limit,
    )

@router.get("/certificates")
def get_certificates(user_id: str = Depends(get_current_user)):
    """Get user's certificates with masterclass titles."""
    res = (
        final_db_table("certificates")
        .select("*")
        .in_("user_id", get_linked_user_ids(user_id))
        .execute()
    )

    certificates = res.data or []

    masterclass_ids = sorted({
        str(row.get("masterclass_id"))
        for row in certificates
        if row.get("masterclass_id")
    })

    masterclass_map = {}

    if masterclass_ids:
        mc_res = (
            final_db_table("masterclasses")
            .select("id, title, thumbnail_url")
            .in_("id", masterclass_ids)
            .execute()
        )

        masterclass_map = {
            str(row["id"]): {
                "title": row.get("title"),
                "thumbnail_url": row.get("thumbnail_url"),
            }
            for row in (mc_res.data or [])
        }

    for row in certificates:
        row["masterclasses"] = masterclass_map.get(
            str(row.get("masterclass_id"))
        )

    return certificates


@router.get("/reminder-preferences")
def get_reminder_preferences(user_id: str = Depends(get_current_user)):
    """Get reminder preference object or null."""
    return get_user_reminder_preferences(user_id)

@router.get("/followers")
async def get_own_followers_alias(
    request: Request,
    current_user: Any = Depends(get_current_user_optional),
):
    return await get_followers(
        request=request,
        user_id=None,
        current_user=current_user,
    )


@router.get("/following")
async def get_own_following_alias(
    request: Request,
    current_user: Any = Depends(get_current_user_optional),
):
    return await get_following(
        request=request,
        user_id=None,
        current_user=current_user,
    )


@router.get("/dashboard-summary")
async def get_dashboard_summary_alias(
    user_id: str = Depends(get_current_user),
):
    return await get_dashboard_summary(user_id=user_id)


@router.get("/{user_id}")
async def get_user_profile_by_id(
    user_id: str,
    request: Request,
    current_user: Optional[dict] = Depends(get_current_user_optional),
):
    """Get profile and follow counts of a user by ID."""
    validate_uuid(user_id, "user_id")
    try:
        # Historical profile IDs are aliases; expose canonical profile IDs.
        user_id = _canonical_social_user_id(user_id)

        # Authorization must precede profile hydration and cache access.
        viewer_id = _current_user_id(current_user)
        if viewer_id:
            viewer_id = _canonical_social_user_id(str(viewer_id))
        is_owner_view = viewer_id == user_id

        if viewer_id:
            if viewer_id != user_id:
                from repositories.moderation import check_block_exists
                try:
                    if check_block_exists(viewer_id, user_id):
                        raise HTTPException(
                            status_code=403,
                            detail="Profile unavailable",
                        )
                except HTTPException:
                    raise
                except Exception as exc:
                    logger.error(
                        "Profile block authorization failed (%s)",
                        type(exc).__name__,
                    )
                    raise HTTPException(
                        status_code=503,
                        detail="Profile authorization unavailable",
                    ) from exc

        res = _fetch_profile_from_db(user_id)
        if not res.data:
            raise HTTPException(status_code=404, detail="User not found")
        profile_data = map_profile_from_db(res.data[0])

        f_count, fg_count = _compute_user_follow_counts(user_id)
        profile_data["followers_count"] = f_count
        profile_data["following_count"] = fg_count


        is_following = False
        follow_status = "NONE"

        viewer_id = None
        if isinstance(current_user, str):
            viewer_id = current_user
        elif isinstance(current_user, dict):
            viewer_id = current_user.get("id") or current_user.get("sub")
        elif current_user is not None:
            viewer_id = getattr(current_user, "id", None)

        if viewer_id:
            viewer_id = _canonical_social_user_id(str(viewer_id))
            target_id = _canonical_social_user_id(user_id)
            cache = getattr(getattr(request.app, "state", None), "ht_cache", None)
            follow_status = await get_cached_relationship_status(
                cache, viewer_id, target_id
            )
            if follow_status is None:
                try:
                    # Preserve relationship table precedence over legacy accepted rows.
                    # Linked IDs support historical account aliases after migration.
                    viewer_aliases = _linked_social_user_ids(viewer_id)
                    target_aliases = _linked_social_user_ids(target_id)
                    rel = (
                        social_graph_table("user_relationships")
                        .select("follower_id,following_id,status")
                        .in_("follower_id", viewer_aliases)
                        .in_("following_id", target_aliases)
                        .execute()
                    )
                    rows = rel.data or []
                    # Current canonical pair overrides historical aliases.
                    canonical_row = next((
                        row for row in rows
                        if str(row.get("follower_id")) == viewer_id
                        and str(row.get("following_id")) == target_id
                    ), None)
                    if canonical_row is not None:
                        follow_status = (canonical_row.get("status") or "NONE").upper()
                    elif rows:
                        # Historical aliases can be duplicated. Prefer active follow,
                        # then pending; otherwise choose a stable status.
                        statuses = {(row.get("status") or "NONE").upper() for row in rows}
                        if "ACCEPTED" in statuses:
                            follow_status = "ACCEPTED"
                        elif "PENDING" in statuses:
                            follow_status = "PENDING"
                        else:
                            follow_status = sorted(statuses)[0]
                    else:
                        leg = (
                            social_graph_table("user_follows")
                            .select("created_at")
                            .in_("follower_id", viewer_aliases)
                            .in_("following_id", target_aliases)
                            .execute()
                        )
                        follow_status = "ACCEPTED" if leg.data else "NONE"
                    await cache_relationship_status(
                        cache, viewer_id, target_id, follow_status
                    )
                except Exception as exc:
                    logger.warning("Relationship lookup failed (%s)", type(exc).__name__)
                    follow_status = "NONE"
            is_following = follow_status == "ACCEPTED"

        profile_data["is_following"] = is_following
        profile_data["follow_status"] = follow_status

        if is_owner_view:
            return profile_data

        return _public_profile_from_data(profile_data)
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Get user profile error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to fetch user profile")

@router.put("/reminder-preferences")
def update_reminder_preferences(
    body: ReminderPreferences,
    user_id: str = Depends(get_current_user),
):
    """Update reminder preferences (upsert)."""
    data: Dict[str, Any] = {"user_id": user_id}
    if body.daily_reminder_enabled is not None:
        data["daily_reminder_enabled"] = body.daily_reminder_enabled
    if body.daily_reminder_time is not None:
        data["daily_reminder_time"] = body.daily_reminder_time
    if body.inactivity_nudge_enabled is not None:
        data["inactivity_nudge_enabled"] = body.inactivity_nudge_enabled
    if body.inactivity_nudge_days is not None:
        data["inactivity_nudge_days"] = body.inactivity_nudge_days
    if body.milestone_reminder_enabled is not None:
        data["milestone_reminder_enabled"] = body.milestone_reminder_enabled
    if body.deadline_reminder_enabled is not None:
        data["deadline_reminder_enabled"] = body.deadline_reminder_enabled
    if body.timezone is not None:
        data["timezone"] = body.timezone

    result = upsert_user_reminder_preferences(
        user_id=user_id,
        data=data,
    )

    if result is None:
        raise HTTPException(
            status_code=500,
            detail="Failed to update reminder preferences",
        )

    return result

async def get_dashboard_summary(user_id: str = Depends(get_current_user)):
    """Aggregated dashboard data in a single call."""
    user_id = resolve_canonical_user_id(user_id)
    # Bump the projection namespace so legacy alias-keyed metrics cannot leak.
    cache_key = f"user:{user_id}:dashboard_summary:v2"

    try:
        cached_data = await redis_client.get(cache_key)
        if cached_data:
            return json.loads(cached_data)
    except Exception as e:
        logger.warning(f"Redis cache read error: {e}")

    # Enrolled programs
    enrolled_programs = []
    try:
        ep_res = (
            final_db_table("program_enrollments")
            .select("id, program_id, is_paid")
            .in_("user_id", get_linked_user_ids(user_id))
            .execute()
        )

        enrolled_programs = ep_res.data or []

        program_ids = sorted({
            str(row.get("program_id"))
            for row in enrolled_programs
            if row.get("program_id")
        })

        program_map = {}

        if program_ids:
            program_res = (
                final_db_table("programs")
                .select("id, title")
                .in_("id", program_ids)
                .execute()
            )

            program_map = {
                str(row["id"]): {
                    "title": row.get("title"),
                }
                for row in (program_res.data or [])
            }

        for enrollment in enrolled_programs:
            enrollment["programs"] = program_map.get(
                str(enrollment.get("program_id"))
            )

    except Exception as e:
        logger.warning("Dashboard: failed to fetch enrolled programs: %s", e)

    # Upcoming appointments
    upcoming_appointments = []
    try:
        appt_res = final_db_table("appointments") \
            .select("id, scheduled_at, status, expert_id") \
            .in_("user_id", get_linked_user_ids(user_id)) \
            .in_("status", ["pending", "confirmed"]) \
            .order("scheduled_at", desc=False) \
            .limit(10) \
            .execute()
        if appt_res.data:
            for appt in appt_res.data:
                expert_info = {}
                try:
                    profile_res = (
                        final_db_table("profiles")
                        .select("id, full_name, avatar_url")
                        .eq("id", appt["expert_id"])
                        .execute()
                    )

                    if profile_res.data:
                        p = profile_res.data[0]
                        expert_info = {
                            "expert_name": p.get("full_name"),
                            "expert_avatar": p.get("avatar_url"),
                        }

                except Exception as e:
                    logger.warning(
                        "Dashboard: failed to fetch expert info: %s",
                        e,
                    )

                upcoming_appointments.append({
                    "id": appt["id"],
                    "scheduled_at": appt["scheduled_at"],
                    "status": appt["status"],
                    **expert_info,
                })
    except Exception as e:
        logger.warning("Dashboard: failed to fetch appointments: %s", e)

    # Unread notifications count
    unread_notifications = 0
    try:
        notif_res = notification_table("notifications") \
            .select("id", count="exact") \
            .in_("user_id", get_linked_user_ids(user_id)) \
            .eq("read", False) \
            .execute()
        unread_notifications = notif_res.count or 0
    except Exception as e:
        logger.warning("Dashboard: failed to fetch notifications count: %s", e)

    # Total certificates
    total_certificates = 0
    try:
        cert_res = final_db_table("certificates") \
            .select("id", count="exact") \
            .in_("user_id", get_linked_user_ids(user_id)) \
            .execute()
        total_certificates = cert_res.count or 0
    except Exception as e:
        logger.warning("Dashboard: failed to fetch certificates count: %s", e)

    # Masterclass access count
    masterclass_access_count = 0
    try:
        mc_res = final_db_table("user_masterclass_access") \
            .select("id", count="exact") \
            .in_("user_id", get_linked_user_ids(user_id)) \
            .execute()
        masterclass_access_count = mc_res.count or 0
    except Exception as e:
        logger.warning("Dashboard: failed to fetch masterclass access count: %s", e)

    dashboard_data = {
        "enrolled_programs": enrolled_programs,
        "upcoming_appointments": upcoming_appointments,
        "unread_notifications": unread_notifications,
        "total_certificates": total_certificates,
        "masterclass_access_count": masterclass_access_count,
    }

    try:
        await redis_client.setex(cache_key, 300, json.dumps(dashboard_data))
    except Exception as e:
        logger.warning(f"Redis cache write error: {e}")

    return dashboard_data


# =============================================
# ALIAS ROUTER — /api/user/*  (Group B: PDF-path parity)
# Mounted in main.py at prefix="/api/user".
# =============================================

@alias_router.get("/profile")
async def alias_get_profile(user_id: str = Depends(get_current_user)):
    return await get_profile(user_id)


@alias_router.put("/profile")
async def alias_update_profile(body: ProfileUpdate, user_id: str = Depends(get_current_user)):
    return await update_profile(body, user_id)


@alias_router.put("/fitness")
async def alias_update_fitness(body: FitnessUpdate, user_id: str = Depends(get_current_user)):
    """B6: update weight_kg / height_cm / fitness_goal."""
    data: dict = {}
    if body.weight is not None:
        data["weight_kg"] = body.weight
    if body.height is not None:
        data["height_cm"] = body.height
    if body.goal is not None:
        data["fitness_goal"] = body.goal

    if not data:
        raise HTTPException(status_code=400, detail="No fields to update")

    try:
        res = profile_table().update(data).eq("id", user_id).execute()
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to update fitness")
        row = res.data[0]
        await _invalidate_user_cache(user_id)
        return {
            "weight_kg": row.get("weight_kg"),
            "height_cm": row.get("height_cm"),
            "fitness_goal": row.get("fitness_goal"),
            "updated_at": _utcnow().isoformat(),
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Update fitness error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to update fitness")


def _extract_owned_profile_image_path(
    reference: Optional[str],
    allowed_owners: set[str],
) -> Optional[str]:
    """Return object_path under profile-images only if it is a valid, owner-matched avatar ref."""
    if not reference:
        return None
    safe = resolve_safe_profile_avatar_url(reference, expected_owner_ids=allowed_owners)
    if not safe:
        return None
    return extract_object_path(safe, _PROFILE_IMAGE_BUCKET)


def _best_effort_delete_profile_object(object_path: str) -> None:
    try:
        delete_object(_PROFILE_IMAGE_BUCKET, object_path, private=False)
    except Exception as cleanup_error:
        logger.warning("Profile image cleanup failed for %s: %s", object_path, cleanup_error)


async def _handle_upload_profile_image(file: UploadFile, user_id: str) -> dict:
    """Validate, upload unique avatar object, atomically swap DB ref, and clean up post-commit."""
    if not file or not file.filename:
        raise HTTPException(status_code=400, detail="No file provided")
    content_type = (file.content_type or "").split(";", 1)[0].strip().lower()
    if content_type not in _PROFILE_IMAGE_MIME:
        raise HTTPException(status_code=400, detail="Only JPEG, PNG, or WebP images allowed")

    contents = await file.read()
    if not contents:
        raise HTTPException(status_code=400, detail="Empty file")
    if len(contents) > _PROFILE_IMAGE_MAX_BYTES:
        raise HTTPException(status_code=400, detail="Image too large (max 5MB)")
    signature_ok, signature_error = validate_media_signature(contents, content_type)
    if not signature_ok:
        raise HTTPException(status_code=400, detail=signature_error or "Invalid image signature")

    canonical_user_id = resolve_canonical_user_id(user_id)
    ext = _PROFILE_IMAGE_MIME[content_type]
    new_object_path = f"{canonical_user_id}/{uuid4().hex}.{ext}"
    new_storage_key = storage_key(_PROFILE_IMAGE_BUCKET, new_object_path)

    try:
        avatar_url = public_media_api_url(_PROFILE_IMAGE_BUCKET, new_object_path)
        put_object_bytes(
            _PROFILE_IMAGE_BUCKET,
            new_object_path,
            contents,
            content_type,
            private=False,
        )
    except Exception as e:
        logger.error("Profile image upload error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to upload profile image")

    old_avatar_ref: Optional[str] = None
    commit_attempted = False
    db_committed = False
    conn = None
    try:
        conn = _get_connection()
        conn.autocommit = False
        with conn.cursor() as cur:
            cur.execute(
                "SELECT avatar_url FROM public.profiles WHERE id = %s::uuid FOR UPDATE",
                (canonical_user_id,),
            )
            row = cur.fetchone()
            if row is None:
                raise HTTPException(status_code=404, detail="Profile not found")
            old_avatar_ref = row[0]
            cur.execute(
                "UPDATE public.profiles SET avatar_url = %s WHERE id = %s::uuid",
                (new_storage_key, canonical_user_id),
            )
        commit_attempted = True
        conn.commit()
        db_committed = True
    except HTTPException:
        if conn is not None:
            try:
                conn.rollback()
            except Exception:
                pass
        _best_effort_delete_profile_object(new_object_path)
        raise
    except Exception as e:
        if conn is not None and not commit_attempted:
            try:
                conn.rollback()
            except Exception:
                pass
        # Uncertain commit outcome: if commit_attempted is True, never delete either object.
        if not commit_attempted:
            _best_effort_delete_profile_object(new_object_path)
        logger.error("Profile image DB update error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to persist avatar URL")
    finally:
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass

    if db_committed and old_avatar_ref:
        allowed_owners = set(get_linked_user_ids(canonical_user_id)) | {canonical_user_id}
        old_object_path = _extract_owned_profile_image_path(old_avatar_ref, allowed_owners)
        if old_object_path and old_object_path != new_object_path:
            _best_effort_delete_profile_object(old_object_path)

    await _invalidate_user_cache(canonical_user_id)
    return {
        "avatar_url": avatar_url,
        "size_bytes": len(contents),
        "content_type": content_type,
    }


async def _handle_delete_profile_image(user_id: str) -> dict:
    """Clear profiles.avatar_url inside a locked TX, then delete owned avatar objects post-commit."""
    canonical_user_id = resolve_canonical_user_id(user_id)
    old_avatar_ref: Optional[str] = None
    commit_attempted = False
    db_committed = False
    conn = None
    try:
        conn = _get_connection()
        conn.autocommit = False
        with conn.cursor() as cur:
            cur.execute(
                "SELECT avatar_url FROM public.profiles WHERE id = %s::uuid FOR UPDATE",
                (canonical_user_id,),
            )
            row = cur.fetchone()
            if row is None:
                raise HTTPException(status_code=404, detail="Profile not found")
            old_avatar_ref = row[0]
            cur.execute(
                "UPDATE public.profiles SET avatar_url = NULL WHERE id = %s::uuid",
                (canonical_user_id,),
            )
        commit_attempted = True
        conn.commit()
        db_committed = True
    except HTTPException:
        if conn is not None:
            try:
                conn.rollback()
            except Exception:
                pass
        raise
    except Exception as e:
        if conn is not None and not commit_attempted:
            try:
                conn.rollback()
            except Exception:
                pass
        logger.error("Delete profile image DB error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to delete profile image")
    finally:
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass

    if db_committed:
        allowed_owners = set(get_linked_user_ids(canonical_user_id)) | {canonical_user_id}
        old_object_path = _extract_owned_profile_image_path(old_avatar_ref, allowed_owners)
        if old_object_path:
            _best_effort_delete_profile_object(old_object_path)
        for uid in allowed_owners:
            for ext in _PROFILE_IMAGE_MIME.values():
                legacy_path = f"{uid}/avatar.{ext}"
                if legacy_path != old_object_path:
                    _best_effort_delete_profile_object(legacy_path)

    await _invalidate_user_cache(canonical_user_id)
    return {"status": "deleted"}


@router.post("/profile/image")
async def upload_profile_image(
    file: UploadFile = File(...),
    user_id: str = Depends(get_current_user),
):
    return await _handle_upload_profile_image(file, user_id)


@router.delete("/profile/image")
async def delete_profile_image(user_id: str = Depends(get_current_user)):
    return await _handle_delete_profile_image(user_id)


@alias_router.post("/profile/image")
async def alias_upload_profile_image(
    file: UploadFile = File(...),
    user_id: str = Depends(get_current_user),
):
    """B7: upload avatar to storage and update profiles.avatar_url."""
    return await _handle_upload_profile_image(file, user_id)


@alias_router.delete("/profile/image")
async def alias_delete_profile_image(user_id: str = Depends(get_current_user)):
    """B8: remove the user's avatar object(s) and clear avatar_url."""
    return await _handle_delete_profile_image(user_id)


@alias_router.post("/changepassword/request-otp")
def alias_request_password_otp(user_id: str = Depends(get_current_user)):
    """B9a (D3): generate OTP, hash + upsert into password_reset_otps, send SMS."""
    try:
        prof = profile_table().select("mobile_no").eq("id", user_id).execute()
    except Exception as e:
        logger.error("Request OTP profile fetch error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to initiate password change")
    if not prof.data:
        raise HTTPException(status_code=404, detail="Profile not found")
    mobile = (prof.data[0] or {}).get("mobile_no")
    if not mobile:
        raise HTTPException(
            status_code=400,
            detail="No mobile number on profile. Use /api/auth/forgot-password (email) instead.",
        )

    # Rate limit: reject if the last request is <60 s old.
    try:
        existing = final_db_table("password_reset_otps").select("created_at").eq("user_id", user_id).execute()
        if existing.data:
            created = existing.data[0].get("created_at")
            if created:
                try:
                    last = datetime.fromisoformat(str(created).replace("Z", "+00:00"))
                    if (_utcnow() - last).total_seconds() < _OTP_RATE_LIMIT_SECONDS:
                        raise HTTPException(status_code=429, detail="Please wait before requesting another OTP")
                except HTTPException:
                    raise
                except Exception as e:
                    logger.warning("OTP rate-limit parse failed: %s", e)
    except HTTPException:
        raise
    except Exception as e:
        logger.warning("OTP rate-limit check failed: %s", e)

    otp = f"{random.randint(100000, 999999)}"
    otp_hash = _hash_otp(otp)
    expires_at = _utcnow() + timedelta(seconds=_OTP_TTL_SECONDS)

    try:
        final_db_table("password_reset_otps").upsert(
            {
                "user_id": user_id,
                "otp_hash": otp_hash,
                "expires_at": expires_at.isoformat(),
                "attempts": 0,
                "created_at": _utcnow().isoformat(),
            },
            on_conflict="user_id",
        ).execute()
    except Exception as e:
        logger.error("OTP upsert error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to initiate password change")

    # Send only through MSG91.
    mobile_digits = re.sub(r"\D", "", mobile)
    template_id = (
        os.environ.get("MSG91_PASSWORD_OTP_TEMPLATE_ID")
        or os.environ.get("MSG91_OTP_TEMPLATE_ID")
    )
    if not template_id or not os.environ.get("MSG91_AUTHKEY"):
        raise HTTPException(status_code=500, detail="MSG91 OTP is not configured")

    try:
        import asyncio

        from msg91_service import get_msg91

        svc = get_msg91()
        result = asyncio.run(svc.send_sms(
            mobile=mobile_digits if mobile_digits.startswith("91") else f"91{mobile_digits[-10:]}",
            template_id=template_id,
            variables={"otp": otp},
        ))
        if result.get("status_code") not in (200, 201):
            logger.error("MSG91 password OTP send failed: %s", result)
            raise HTTPException(status_code=400, detail="Failed to send OTP")
    except HTTPException:
        raise
    except Exception as e:
        logger.error("MSG91 password OTP send failed: %s", e)
        raise HTTPException(status_code=400, detail="Failed to send OTP")

    return {
        "otp_sent": True,
        "mobile_masked": _mask_mobile(mobile),
        "expires_in": _OTP_TTL_SECONDS,
    }


@alias_router.post("/changepassword")
def alias_change_password(body: ChangePasswordRequest, user_id: str = Depends(get_current_user)):
    """B9b (D3): verify OTP + update password via admin API, then delete OTP row."""
    try:
        row_res = final_db_table("password_reset_otps").select("*").eq("user_id", user_id).execute()
    except Exception as e:
        logger.error("Change password fetch error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to change password")

    if not row_res.data:
        raise HTTPException(status_code=400, detail="No OTP request found. Request a new OTP.")

    row = row_res.data[0]

    expires_at_raw = row.get("expires_at")
    try:
        expires_at = datetime.fromisoformat(str(expires_at_raw).replace("Z", "+00:00"))
    except Exception:
        expires_at = _utcnow() - timedelta(seconds=1)
    if _utcnow() >= expires_at:
        try:
            final_db_table("password_reset_otps").delete().eq("user_id", user_id).execute()
        except Exception as e:
            logger.warning("Expired OTP cleanup failed: %s", e)
        raise HTTPException(status_code=400, detail="OTP expired. Request a new OTP.")

    attempts = int(row.get("attempts") or 0)
    if attempts >= _OTP_MAX_ATTEMPTS:
        try:
            final_db_table("password_reset_otps").delete().eq("user_id", user_id).execute()
        except Exception as e:
            logger.warning("Max-attempts OTP cleanup failed: %s", e)
        raise HTTPException(status_code=400, detail="Too many attempts. Request a new OTP.")

    if _hash_otp(body.otp) != row.get("otp_hash"):
        new_attempts = attempts + 1
        try:
            if new_attempts >= _OTP_MAX_ATTEMPTS:
                final_db_table("password_reset_otps").delete().eq("user_id", user_id).execute()
            else:
                final_db_table("password_reset_otps").update({"attempts": new_attempts}).eq("user_id", user_id).execute()
        except Exception as e:
            logger.warning("OTP attempt increment failed: %s", e)
        raise HTTPException(status_code=400, detail="Invalid OTP")

    try:
        # Admin API bypasses the "requires current session" constraint of auth.update_user.
        update_password_parallel(
            user_id,
            body.new_password,
        )
    except Exception as e:
        logger.error("Password update error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to update password")

    try:
        final_db_table("password_reset_otps").delete().eq("user_id", user_id).execute()
    except Exception as e:
        logger.warning("Post-success OTP row cleanup failed: %s", e)

    return {"message": "Password updated"}


@alias_router.get("/stats")
def alias_get_stats(user_id: str = Depends(get_current_user)):
    """B10: fitness stats aggregate. Each sub-query is fault-tolerant (missing tables default to 0)."""
    canonical_user_id = resolve_canonical_user_id(user_id)
    linked_user_ids = get_linked_user_ids(canonical_user_id)

    today = date.today()
    week_start = today - timedelta(days=6)
    today_iso = today.isoformat()
    week_start_iso = week_start.isoformat()

    total_workouts = 0
    calories_today = 0.0
    calories_week = 0.0
    weekly_minutes = 0
    active_challenges = 0
    streak_days = 0

    try:
        res = fitness_table("workout_sessions").select("id", count="exact") \
            .in_("user_id", linked_user_ids).eq("status", "COMPLETED").execute()
        total_workouts = res.count or 0
    except Exception as e:
        logger.warning("Stats: total_workouts failed: %s", e)

    try:
        res = nutrition_table("nutrition_diary").select("calories") \
            .in_("user_id", linked_user_ids).eq("date", today_iso).execute()
        calories_today = sum(float(r.get("calories") or 0) for r in (res.data or []))
    except Exception as e:
        logger.warning("Stats: calories_today failed: %s", e)

    try:
        res = nutrition_table("nutrition_diary").select("calories") \
            .in_("user_id", linked_user_ids).gte("date", week_start_iso).lte("date", today_iso).execute()
        calories_week = sum(float(r.get("calories") or 0) for r in (res.data or []))
    except Exception as e:
        logger.warning("Stats: calories_week failed: %s", e)

    try:
        res = fitness_table("workout_sessions").select("duration_seconds") \
            .in_("user_id", linked_user_ids).eq("status", "COMPLETED") \
            .gte("completed_at", f"{week_start_iso}T00:00:00Z").execute()
        weekly_minutes = int(sum(int(r.get("duration_seconds") or 0) for r in (res.data or [])) / 60)
    except Exception as e:
        logger.warning("Stats: weekly_minutes failed: %s", e)

    try:
        # Challenges where this user is a participant AND the challenge is ONGOING.
        parts = challenge_table("challenge_participants").select("challenge_id") \
            .in_("user_id", linked_user_ids).execute()
        cids = [p["challenge_id"] for p in (parts.data or []) if p.get("challenge_id")]
        if cids:
            ch = challenge_table("challenges").select("id", count="exact") \
                .in_("id", cids).eq("status", "ONGOING").execute()
            active_challenges = ch.count or 0
    except Exception as e:
        logger.warning("Stats: active_challenges failed: %s", e)

    try:
        # Walk back day-by-day — stop at the first day with no workout and no diary entry.
        streak = 0
        for i in range(365):
            d = (today - timedelta(days=i)).isoformat()
            has_workout = False
            has_diary = False
            try:
                wr = fitness_table("workout_sessions").select("id") \
                    .in_("user_id", linked_user_ids).eq("status", "COMPLETED") \
                    .gte("completed_at", f"{d}T00:00:00Z").lt("completed_at", f"{d}T23:59:59Z") \
                    .limit(1).execute()
                has_workout = bool(wr.data)
            except Exception:
                has_workout = False
            try:
                nr = nutrition_table("nutrition_diary").select("id") \
                    .in_("user_id", linked_user_ids).eq("date", d).limit(1).execute()
                has_diary = bool(nr.data)
            except Exception:
                has_diary = False
            if has_workout or has_diary:
                streak += 1
            else:
                # Allow "today has no activity yet" without breaking the streak.
                if i == 0:
                    continue
                break
        streak_days = streak
    except Exception as e:
        logger.warning("Stats: streak failed: %s", e)

    return {
        "total_workouts": total_workouts,
        "calories_today": calories_today,
        "calories_week": calories_week,
        "streak_days": streak_days,
        "weekly_minutes": weekly_minutes,
        "active_challenges": active_challenges,
    }


# ==========================================
# FOLLOWERS & FOLLOWING ENDPOINTS
# ==========================================

def _current_user_id(current_user: Any) -> Optional[str]:
    if isinstance(current_user, str):
        return current_user

    if isinstance(current_user, dict):
        value = current_user.get("id") or current_user.get("sub")
        return str(value) if value else None

    if current_user is not None:
        value = getattr(current_user, "id", None)
        return str(value) if value else None

    return None


def _canonical_social_user_id(user_id: str) -> str:
    return resolve_canonical_user_id(str(user_id))


def _linked_social_user_ids(user_id: str) -> list[str]:
    return get_linked_user_ids(
        _canonical_social_user_id(user_id)
    )


def _delete_social_pairs(
    table_name: str,
    follower_ids: list[str],
    following_ids: list[str],
) -> None:
    for follower_id in follower_ids:
        for following_id in following_ids:
            social_graph_table(table_name).delete().match({
                "follower_id": follower_id,
                "following_id": following_id,
            }).execute()


def _update_relationship_pairs(
    follower_ids: list[str],
    following_ids: list[str],
    updates: dict,
) -> None:
    for follower_id in follower_ids:
        for following_id in following_ids:
            social_graph_table("user_relationships").update(
                updates
            ).match({
                "follower_id": follower_id,
                "following_id": following_id,
            }).execute()


class FollowPayload(BaseModel):
    status: Optional[str] = "ACCEPTED"


@router.post("/{target_user_id}/follow")
async def follow_user(
    request: Request,
    target_user_id: str,
    payload: Optional[FollowPayload] = None,
    current_user: Any = Depends(get_current_user),
):
    """Follow a user or request access using one DB transaction."""
    from services.social_relationship_transactions import (
        follow_atomic,
        SocialRelationshipBlocked,
        SocialRelationshipNotFound,
        SocialRelationshipError,
    )

    follower_id = _current_user_id(current_user)
    if not follower_id:
        raise HTTPException(status_code=401, detail="Unauthorized")

    validate_uuid(target_user_id, "target_user_id")

    try:
        result = follow_atomic(
            follower_id,
            target_user_id,
            requested_status=payload.status if payload else None,
        )
    except SocialRelationshipBlocked as exc:
        raise HTTPException(status_code=403, detail=str(exc)) from exc
    except SocialRelationshipNotFound as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except SocialRelationshipError as exc:
        code = 400 if str(exc) == "Cannot target yourself" else 409
        raise HTTPException(status_code=code, detail=str(exc)) from exc
    except Exception as exc:
        logger.exception("Atomic follow transaction failed")
        raise HTTPException(
            status_code=500,
            detail="Follow operation failed",
        ) from exc

    follower_id = result["follower_id"]
    target_user_id = result["following_id"]
    follow_status = result["status"]

    # The authoritative PostgreSQL notification trigger owns
    # public.notifications. Do not insert into that table here.
    # ap_notifications and OneSignal remain post-commit delivery paths.
    if result["relationship_created"]:
        try:
            actor_res = (
                profile_table()
                .select("full_name")
                .eq("id", follower_id)
                .execute()
            )
            actor_name = (
                actor_res.data[0].get("full_name")
                if actor_res.data else None
            ) or "Someone"

            pending = follow_status == "PENDING"
            notif_type = "FOLLOW_REQUEST" if pending else "FOLLOW"
            notif_title = "Follow Request" if pending else "New Follower"
            notif_body = (
                f"{actor_name} sent you a follow request."
                if pending
                else f"{actor_name} started following you."
            )
            action_status = "PENDING" if pending else "NONE"

            create_app_notification(
                user_id=target_user_id,
                notification_type=notif_type,
                title=notif_title,
                body=notif_body,
                actor_id=follower_id,
                action_status=action_status,
                send_push=True,
                push_data={
                    "actor_id": follower_id,
                    "action_status": action_status,
                    "status": follow_status,
                },
            )
        except Exception:
            logger.exception("Post-commit follow notification failed")

    await _invalidate_user_cache(follower_id)
    await _invalidate_user_cache(target_user_id)
    await _invalidate_social_projections(
        request,
        follower_id,
        target_user_id,
        relationship_pairs=[(follower_id, target_user_id)],
    )

    return {
        "success": True,
        "message": f"Successfully recorded relationship ({follow_status})",
        "status": follow_status,
    }



@router.delete("/{target_user_id}/follow")
async def unfollow_user(
    request: Request,
    target_user_id: str,
    current_user: Any = Depends(get_current_user),
):
    """Unfollow a user or cancel a pending request atomically."""
    from services.social_relationship_transactions import (
        unfollow_atomic,
        SocialRelationshipError,
        SocialRelationshipNotFound,
    )

    actor = _current_user_id(current_user)
    if not actor:
        raise HTTPException(status_code=401, detail="Unauthorized")
    validate_uuid(target_user_id, "target_user_id")

    try:
        result = unfollow_atomic(actor, target_user_id)
    except SocialRelationshipNotFound as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except SocialRelationshipError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    except Exception as exc:
        logger.exception("Atomic unfollow failed")
        raise HTTPException(status_code=500, detail="Unfollow failed") from exc

    follower = result["follower_id"]
    following = result["following_id"]
    await _invalidate_user_cache(follower)
    await _invalidate_user_cache(following)
    await _invalidate_social_projections(
        request, follower, following,
        relationship_pairs=[(follower, following)],
    )
    return {"success": True, "message": "Successfully unfollowed user"}


@router.get("/requests/pending")
async def get_pending_follow_requests(
    current_user: Any = Depends(get_current_user),
):
    """List incoming pending follow requests for the authenticated user."""
    user_id = (
        current_user
        if isinstance(current_user, str)
        else (
            current_user.get("id") or current_user.get("sub")
            if isinstance(current_user, dict)
            else str(current_user)
        )
    )

    if not user_id:
        raise HTTPException(
            status_code=401,
            detail="Unauthorized",
        )

    user_id = _canonical_social_user_id(user_id)
    linked_user_ids = _linked_social_user_ids(user_id)

    try:
        res = (
            social_graph_table("user_relationships")
            .select("follower_id, created_at, updated_at")
            .in_("following_id", linked_user_ids)
            .eq("status", "PENDING")
            .order("updated_at", desc=True)
            .execute()
        )

        canonical_rows = {}

        for row in (res.data or []):
            raw_requester_id = row.get("follower_id")
            if not raw_requester_id:
                continue

            requester_id = _canonical_social_user_id(
                str(raw_requester_id)
            )

            if requester_id not in canonical_rows:
                canonical_rows[requester_id] = {
                    **row,
                    "follower_id": requester_id,
                }

        rows = list(canonical_rows.values())
        requester_ids = list(canonical_rows.keys())

        profiles = {}

        if requester_ids:
            p_res = (
                profile_table()
                .select("id, full_name, avatar_url")
                .in_("id", requester_ids)
                .execute()
            )

            profiles = {
                str(p["id"]): p
                for p in (p_res.data or [])
            }

        return [
            {
                "requester_id": r["follower_id"],
                "created_at": (
                    r.get("updated_at")
                    or r.get("created_at")
                ),
                "profile": profiles.get(
                    str(r["follower_id"]),
                    {"id": r["follower_id"]},
                ),
            }
            for r in rows
        ]

    except Exception as e:
        logger.error(
            f"Error fetching pending follow requests: {e}"
        )
        raise HTTPException(
            status_code=500,
            detail=str(e),
        )


@router.post("/requests/{requester_id}/accept")
async def accept_follow_request(
    request: Request,
    requester_id: str,
    current_user: Any = Depends(get_current_user),
):
    """Accept an incoming request in one authoritative transaction."""
    from services.social_relationship_transactions import (
        accept_follow_atomic,
        SocialRelationshipBlocked,
        SocialRelationshipNotFound,
        SocialRelationshipError,
    )

    actor = _current_user_id(current_user)
    if not actor:
        raise HTTPException(status_code=401, detail="Unauthorized")

    validate_uuid(requester_id, "requester_id")

    try:
        result = accept_follow_atomic(actor, requester_id)
    except SocialRelationshipBlocked as exc:
        raise HTTPException(status_code=403, detail=str(exc)) from exc
    except SocialRelationshipNotFound as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except SocialRelationshipError as exc:
        code = 400 if str(exc) == "Cannot target yourself" else 409
        raise HTTPException(status_code=code, detail=str(exc)) from exc
    except Exception as exc:
        logger.exception("Atomic follow acceptance failed")
        raise HTTPException(
            status_code=500,
            detail="Follow acceptance failed",
        ) from exc

    recipient = result["following_id"]
    requester = result["follower_id"]

    # All notification operations below occur after the DB commit.
    if result["accepted_now"]:
        try:
            (
                notification_table("ap_notifications")
                .update({
                    "action_status": "ACCEPTED",
                    "read": True,
                })
                .in_("user_id", get_linked_user_ids(recipient))
                .in_("actor_id", get_linked_user_ids(requester))
                .eq("notification_type", "FOLLOW_REQUEST")
                .eq("action_status", "PENDING")
                .execute()
            )
        except Exception:
            logger.exception("Follow request notification state update failed")

        try:
            actor_res = (
                profile_table()
                .select("full_name")
                .eq("id", recipient)
                .execute()
            )
            actor_name = (
                actor_res.data[0].get("full_name")
                if actor_res.data else None
            ) or "Someone"

            # public.notifications is owned by the PostgreSQL trigger.
            # This call serves ap_notifications and OneSignal only.
            create_app_notification(
                user_id=requester,
                notification_type="FOLLOW_ACCEPT",
                title="Follow Request Accepted",
                body=f"{actor_name} accepted your follow request.",
                actor_id=recipient,
                action_status="NONE",
                send_push=True,
                push_data={"actor_id": recipient},
            )
        except Exception:
            logger.exception("Post-commit acceptance notification failed")

    await _invalidate_user_cache(recipient)
    await _invalidate_user_cache(requester)
    await _invalidate_social_projections(
        request,
        recipient,
        requester,
        relationship_pairs=[(requester, recipient)],
    )

    return {
        "success": True,
        "message": "Follow request accepted",
        "status": "ACCEPTED",
    }



@router.post("/requests/{requester_id}/decline")
async def decline_follow_request(
    request: Request,
    requester_id: str,
    current_user: Any = Depends(get_current_user),
):
    """Decline a pending follow request atomically."""
    from services.social_relationship_transactions import (
        decline_follow_atomic,
        SocialRelationshipError,
        SocialRelationshipNotFound,
    )

    actor = _current_user_id(current_user)
    if not actor:
        raise HTTPException(status_code=401, detail="Unauthorized")
    validate_uuid(requester_id, "requester_id")

    try:
        result = decline_follow_atomic(actor, requester_id)
    except SocialRelationshipNotFound as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except SocialRelationshipError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    except Exception as exc:
        logger.exception("Atomic follow decline failed")
        raise HTTPException(status_code=500, detail="Decline failed") from exc

    recipient = result["following_id"]
    requester = result["follower_id"]

    # Notification state is advisory and updated only after DB commit.
    try:
        (
            notification_table("ap_notifications")
            .update({"action_status": "DECLINED", "read": True})
            .in_("user_id", get_linked_user_ids(recipient))
            .in_("actor_id", get_linked_user_ids(requester))
            .eq("notification_type", "FOLLOW_REQUEST")
            .eq("action_status", "PENDING")
            .execute()
        )
    except Exception as exc:
        logger.warning("Follow decline notification update failed: %s", type(exc).__name__)

    await _invalidate_user_cache(recipient)
    await _invalidate_user_cache(requester)
    await _invalidate_social_projections(
        request, recipient, requester,
        relationship_pairs=[(requester, recipient)],
    )
    return {"success": True, "message": "Follow request declined", "status": "DECLINED"}


@router.delete("/followers/{follower_id}")
async def remove_follower(
    request: Request,
    follower_id: str,
    current_user: dict = Depends(get_current_user),
):
    """Remove an incoming follower atomically."""
    from services.social_relationship_transactions import (
        remove_follower_atomic,
        SocialRelationshipError,
        SocialRelationshipNotFound,
    )

    actor = _current_user_id(current_user)
    if not actor:
        raise HTTPException(status_code=401, detail="Unauthorized")
    validate_uuid(follower_id, "follower_id")

    try:
        result = remove_follower_atomic(actor, follower_id)
    except SocialRelationshipNotFound as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except SocialRelationshipError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    except Exception as exc:
        logger.exception("Atomic remove follower failed")
        raise HTTPException(status_code=500, detail="Remove follower failed") from exc

    recipient = result["following_id"]
    follower = result["follower_id"]
    await _invalidate_user_cache(recipient)
    await _invalidate_user_cache(follower)
    await _invalidate_social_projections(
        request, recipient, follower,
        relationship_pairs=[(follower, recipient)],
    )
    return {"success": True, "message": "Follower removed"}


@router.get("/{user_id}/followers")
async def get_followers(
    request: Request,
    user_id: Optional[str] = None,
    current_user: Optional[dict] = Depends(
        get_current_user_optional
    ),
):
    """Get unique canonical followers for a user."""
    target_id = (
        user_id
        or _current_user_id(current_user)
    )

    if not target_id:
        raise HTTPException(
            status_code=400,
            detail="User ID required",
        )

    validate_uuid(target_id, "user_id")

    target_id = _canonical_social_user_id(target_id)

    viewer_id = _current_user_id(current_user)
    if viewer_id:
        viewer_id = _canonical_social_user_id(viewer_id)
        from repositories.moderation import (
            check_block_exists,
            get_blocked_candidate_ids,
        )
        if viewer_id != target_id:
            try:
                owner_blocked = check_block_exists(viewer_id, target_id)
            except Exception as exc:
                logger.error(
                    "Social list owner authorization failed (%s)",
                    type(exc).__name__,
                )
                raise HTTPException(
                    status_code=503,
                    detail="Social list authorization unavailable",
                ) from exc
            if owner_blocked:
                raise HTTPException(
                    status_code=403,
                    detail="Social list unavailable",
                )

    target_ids = _linked_social_user_ids(target_id)

    cache = getattr(request.app.state, "ht_cache", None)
    cached_ids = None
    if social_graph_cache_enabled(cache):
        cached_ids = await read_graph_set(cache, user=target_id, kind="followers")

    follower_ids_set = set()
    graph_queries_ok = True

    if cached_ids is not None:
        # Old Valkey projections can hold alias IDs; normalize on every hit.
        follower_ids_set.update(
            resolve_many_to_canonical_strict(cached_ids).values()
        )
    else:
        try:
            res = (
                social_graph_table("user_relationships")
                .select("follower_id")
                .in_("following_id", target_ids)
                .eq("status", "ACCEPTED")
                .execute()
            )

            for row in (res.data or []):
                raw_id = row.get("follower_id")

                if raw_id:
                    follower_ids_set.add(
                        _canonical_social_user_id(
                            str(raw_id)
                        )
                    )

        except Exception as e:
            graph_queries_ok = False
            logger.warning(
                "user_relationships followers query error: %s",
                e,
            )

        try:
            res = (
                social_graph_table("user_follows")
                .select("follower_id")
                .in_("following_id", target_ids)
                .execute()
            )

            for row in (res.data or []):
                raw_id = row.get("follower_id")

                if raw_id:
                    follower_ids_set.add(
                        _canonical_social_user_id(
                            str(raw_id)
                        )
                    )

        except Exception as e:
            graph_queries_ok = False
            logger.warning(
                "user_follows followers query error: %s",
                e,
            )

    follower_ids_set.discard(target_id)
    if cached_ids is None and graph_queries_ok and social_graph_cache_enabled(cache):
        try:
            await replace_graph_set(cache, user=target_id, kind="followers",
                                    members=follower_ids_set)
        except Exception as exc:
            logger.warning("Social graph followers projection failed (%s)", type(exc).__name__)

    follower_ids = list(follower_ids_set)

    if viewer_id and follower_ids:
        try:
            blocked_ids = get_blocked_candidate_ids(
                viewer_id, follower_ids
            )
        except Exception as exc:
            logger.error(
                "Followers block filtering failed (%s)",
                type(exc).__name__,
            )
            raise HTTPException(
                status_code=503,
                detail="Followers authorization unavailable",
            ) from exc
        follower_ids = [
            uid for uid in follower_ids if uid not in blocked_ids
        ]

    followers = []

    if follower_ids:
        try:
            owner_map = get_linked_user_ids_map(follower_ids)
            prof_res = (
                profile_table()
                .select(
                    "id, full_name, avatar_url, "
                    "is_deleted, is_deactivated"
                )
                .in_("id", follower_ids)
                .execute()
            )

            for profile in (prof_res.data or []):
                if profile.get("is_deleted") or profile.get("is_deactivated"):
                    continue
                pid = str(profile.get("id") or "")

                if not pid:
                    continue

                followers.append({
                    "id": pid,
                    "name": (
                        profile.get("full_name")
                        or "User"
                    ),
                    "username": (
                        profile.get("full_name")
                        or "user"
                    ).lower().replace(" ", "_"),
                    "avatar_url": _resolve_user_avatar(
                        profile.get("avatar_url"),
                        pid,
                        owner_ids=owner_map.get(pid, {pid}),
                    ),
                    "is_follower": True,
                    "is_following": False,
                })

        except Exception as e:
            logger.error(
                "Error fetching follower profiles: %s",
                e,
            )

    return {
        "success": True,
        "followers": followers,
        "count": len(followers),
    }


@router.get("/{user_id}/following")
async def get_following(
    request: Request,
    user_id: Optional[str] = None,
    current_user: Optional[dict] = Depends(
        get_current_user_optional
    ),
):
    """Get unique canonical users followed by a user."""
    target_id = (
        user_id
        or _current_user_id(current_user)
    )

    if not target_id:
        raise HTTPException(
            status_code=400,
            detail="User ID required",
        )

    validate_uuid(target_id, "user_id")

    target_id = _canonical_social_user_id(target_id)

    viewer_id = _current_user_id(current_user)
    if viewer_id:
        viewer_id = _canonical_social_user_id(viewer_id)
        from repositories.moderation import (
            check_block_exists,
            get_blocked_candidate_ids,
        )
        if viewer_id != target_id:
            try:
                owner_blocked = check_block_exists(viewer_id, target_id)
            except Exception as exc:
                logger.error(
                    "Social list owner authorization failed (%s)",
                    type(exc).__name__,
                )
                raise HTTPException(
                    status_code=503,
                    detail="Social list authorization unavailable",
                ) from exc
            if owner_blocked:
                raise HTTPException(
                    status_code=403,
                    detail="Social list unavailable",
                )

    target_ids = _linked_social_user_ids(target_id)

    cache = getattr(request.app.state, "ht_cache", None)
    cached_ids = None
    if social_graph_cache_enabled(cache):
        cached_ids = await read_graph_set(cache, user=target_id, kind="following")

    following_ids_set = set()
    graph_queries_ok = True

    if cached_ids is not None:
        # Cached membership is advisory; normalize IDs and hydrate DB status.
        following_ids_set.update(
            resolve_many_to_canonical_strict(cached_ids).values()
        )
    else:
        try:
            res = (
                social_graph_table("user_relationships")
                .select("following_id")
                .in_("follower_id", target_ids)
                .in_("status", ["ACCEPTED", "PENDING"])
                .execute()
            )

            for row in (res.data or []):
                raw_id = row.get("following_id")

                if raw_id:
                    following_ids_set.add(
                        _canonical_social_user_id(
                            str(raw_id)
                        )
                    )

        except Exception as e:
            graph_queries_ok = False
            logger.warning(
                "user_relationships following query error: %s",
                e,
            )

        try:
            res = (
                social_graph_table("user_follows")
                .select("following_id")
                .in_("follower_id", target_ids)
                .execute()
            )

            for row in (res.data or []):
                raw_id = row.get("following_id")

                if raw_id:
                    following_ids_set.add(
                        _canonical_social_user_id(
                            str(raw_id)
                        )
                    )

        except Exception as e:
            graph_queries_ok = False
            logger.warning(
                "user_follows following query error: %s",
                e,
            )

    following_ids_set.discard(target_id)
    if cached_ids is None and graph_queries_ok and social_graph_cache_enabled(cache):
        try:
            await replace_graph_set(cache, user=target_id, kind="following",
                                    members=following_ids_set)
        except Exception as exc:
            logger.warning("Social graph following projection failed (%s)", type(exc).__name__)

    following_ids = list(following_ids_set)

    # Valkey's following SET stores IDs only and includes PENDING relationships.
    # Resolve status from PostgreSQL; never infer ACCEPTED from SET membership.
    # On read errors, fail rather than silently show a pending user as followed.
    status_by_id = {}
    if following_ids:
        try:
            relationship_rows = (
                social_graph_table("user_relationships")
                .select("follower_id,following_id,status")
                .in_("follower_id", target_ids)
                .execute()
            ).data or []
            # Prefer exact canonical rows over historical alias rows.
            canonical_status = {}
            alias_statuses = {}
            for row in relationship_rows:
                raw_following = row.get("following_id")
                if not raw_following:
                    continue
                uid = _canonical_social_user_id(str(raw_following))
                if uid not in following_ids_set:
                    continue
                status = (row.get("status") or "").upper()
                if status not in ("ACCEPTED", "PENDING", "DECLINED", "BLOCKED"):
                    continue
                if str(row.get("follower_id")) == target_id and str(raw_following) == uid:
                    canonical_status[uid] = status
                else:
                    alias_statuses.setdefault(uid, set()).add(status)

            legacy_rows = (
                social_graph_table("user_follows")
                .select("following_id")
                .in_("follower_id", target_ids)
                .execute()
            ).data or []
            legacy_accepted = {
                _canonical_social_user_id(str(row["following_id"]))
                for row in legacy_rows if row.get("following_id")
            }
            for uid in following_ids:
                if uid in canonical_status:
                    if canonical_status[uid] in ("ACCEPTED", "PENDING"):
                        status_by_id[uid] = canonical_status[uid]
                elif uid in alias_statuses:
                    statuses = alias_statuses[uid]
                    if "ACCEPTED" in statuses:
                        status_by_id[uid] = "ACCEPTED"
                    elif "PENDING" in statuses:
                        status_by_id[uid] = "PENDING"
                    # BLOCKED/DECLINED aliases are not follow relationships.
                elif uid in legacy_accepted:
                    status_by_id[uid] = "ACCEPTED"
                # Ignore stale cached IDs that are no longer in either DB table.
            following_ids = [uid for uid in following_ids if uid in status_by_id]
        except Exception as exc:
            logger.error("Following status hydration failed: %s", type(exc).__name__)
            raise HTTPException(status_code=503, detail="Following status temporarily unavailable") from exc

    if viewer_id and following_ids:
        try:
            blocked_ids = get_blocked_candidate_ids(
                viewer_id, following_ids
            )
        except Exception as exc:
            logger.error(
                "Following block filtering failed (%s)",
                type(exc).__name__,
            )
            raise HTTPException(
                status_code=503,
                detail="Following authorization unavailable",
            ) from exc
        following_ids = [
            uid for uid in following_ids if uid not in blocked_ids
        ]

    following = []

    if following_ids:
        try:
            owner_map = get_linked_user_ids_map(following_ids)
            prof_res = (
                profile_table()
                .select(
                    "id, full_name, avatar_url, "
                    "is_deleted, is_deactivated"
                )
                .in_("id", following_ids)
                .execute()
            )

            for profile in (prof_res.data or []):
                if profile.get("is_deleted") or profile.get("is_deactivated"):
                    continue
                pid = str(profile.get("id") or "")

                if not pid or pid not in status_by_id:
                    continue

                following.append({
                    "id": pid,
                    "name": (
                        profile.get("full_name")
                        or "User"
                    ),
                    "username": (
                        profile.get("full_name")
                        or "user"
                    ).lower().replace(" ", "_"),
                    "avatar_url": _resolve_user_avatar(
                        profile.get("avatar_url"),
                        pid,
                        owner_ids=owner_map.get(pid, {pid}),
                    ),
                    "is_follower": False,
                    "is_following": status_by_id[pid] == "ACCEPTED",
                    "status": status_by_id[pid],
                    "follow_status": status_by_id[pid],
                })

        except Exception as e:
            logger.error(
                "Error fetching following profiles: %s",
                e,
            )

    return {
        "success": True,
        "following": following,
        "count": len(following),
    }


@router.get("/{user_id}/follow-counts")
async def get_follow_counts(
    user_id: str,
):
    """Get count of followers and following for a user."""
    validate_uuid(user_id, "user_id")
    try:
        f_count, fg_count = _compute_user_follow_counts(user_id)
        return {
            "success": True,
            "followers_count": f_count,
            "following_count": fg_count,
        }
    except Exception as e:
        logger.error(f"Error getting follow counts for {user_id}: {e}")
        return {"success": True, "followers_count": 0, "following_count": 0}
