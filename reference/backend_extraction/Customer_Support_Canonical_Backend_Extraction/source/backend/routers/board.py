from fastapi import APIRouter, HTTPException, Depends, UploadFile, File
from pydantic import BaseModel, Field, field_validator
from typing import Optional, List
from enum import Enum
from datetime import datetime, timezone
import logging
import os
import re
import uuid as uuid_mod

from auth_deps import get_current_user
from canonical_identity import (
    get_linked_user_ids,
    resolve_canonical_user_id,
)
from fastapi.responses import RedirectResponse
from integrations.storage import (
    delete_object,
    extract_object_path,
    is_not_found,
    normalize_private_asset_reference,
    presigned_get_url,
    presigned_put_url,
    private_asset_api_url,
    put_object_bytes,
    storage_key,
)
from services.moderation_media import validate_media_signature
from repositories.board import (
    get_board_profile as get_board_profile_from_rds,
    get_board_config as get_board_config_from_rds,
    list_board_posts as list_board_posts_from_rds,
    list_public_board_posts as list_public_board_posts_from_rds,
)
from repositories.profiles import profile_table
from repositories.community_compat import community_table

logger = logging.getLogger("healthtribe.board")

router = APIRouter()

UPLOAD_BUCKET = "board-assets"

UUID_PATTERN = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
    re.IGNORECASE,
)


def validate_uuid(value: str, field_name: str = "id") -> str:
    if not UUID_PATTERN.match(value):
        raise HTTPException(status_code=422, detail=f"Invalid UUID format for {field_name}: {value}")
    return value


# ──────────────────────────────────────────────
# ENUMS
# ──────────────────────────────────────────────

class AchievementType(str, Enum):
    RUNNER = "runner"
    CHALLENGER = "challenger"
    DISCIPLINER = "discipliner"
    LEGEND = "legend"
    NONE = "none"


class ThemeType(str, Enum):
    BLUE = "blue"
    PURPLE = "purple"
    ROSE = "rose"
    GREEN = "green"
    ORANGE = "orange"
    DARK = "dark"


class ShapeType(str, Enum):
    WAVES = "waves"
    FLUID = "fluid"
    ROUNDED = "rounded"
    SHARP = "sharp"
    CIRCLE = "circle"
    HEXAGON = "hexagon"


class FontType(str, Enum):
    SANS = "sans"
    SERIF = "serif"
    MONO = "mono"
    DISPLAY = "display"
    HANDWRITING = "handwriting"


class EffectType(str, Enum):
    NONE = "none"
    GLOW = "glow"
    SHADOW = "shadow"
    NEON = "neon"
    GRADIENT = "gradient"
    SPARKLE = "sparkle"
    FLOAT = "float"
    PULSE = "pulse"
    BOUNCE = "bounce"


class BadgeType(str, Enum):
    STAR = "star"
    FIRE = "fire"
    TROPHY = "trophy"
    CROWN = "crown"
    NONE = "none"


# ──────────────────────────────────────────────
# MODELS
# ──────────────────────────────────────────────

class ProfileUpdate(BaseModel):
    profile_name: Optional[str] = None
    user_year: Optional[int] = None
    progress_tracker: Optional[int] = Field(None, ge=0, le=100)
    achievement_badge: Optional[AchievementType] = None

    @field_validator("profile_name")
    @classmethod
    def name_clean(cls, v):
        if v is not None:
            v = v.strip()
            if len(v) > 100:
                raise ValueError("profile_name must be 100 characters or fewer")
        return v


class ConfigUpdate(BaseModel):
    theme: Optional[ThemeType] = None
    header_bg_image_url: Optional[str] = None
    card_shape: Optional[ShapeType] = None
    profile_shape: Optional[ShapeType] = None
    name_font: Optional[FontType] = None
    name_effect: Optional[EffectType] = None
    floating_effect: Optional[EffectType] = None
    effect_color: Optional[str] = None
    interactive_fx: Optional[EffectType] = None
    active_badge: Optional[BadgeType] = None

    @field_validator("effect_color")
    @classmethod
    def color_valid(cls, v):
        if v is not None:
            v = v.strip()
            if v and not re.match(r"^#[0-9a-fA-F]{3,8}$", v):
                raise ValueError("effect_color must be a valid hex color (e.g. #FF5733)")
        return v


class PostCreate(BaseModel):
    title: str = ""
    caption: str = ""
    image_url: str

    @field_validator("title")
    @classmethod
    def title_clean(cls, v):
        if v and len(v) > 200:
            raise ValueError("title must be 200 characters or fewer")
        return v.strip() if v else ""

    @field_validator("caption")
    @classmethod
    def caption_clean(cls, v):
        if v and len(v) > 1000:
            raise ValueError("caption must be 1000 characters or fewer")
        return v.strip() if v else ""

    @field_validator("image_url")
    @classmethod
    def image_url_required(cls, v):
        v = v.strip()
        if not v:
            raise ValueError("image_url is required")
        return v


class PostUpdate(BaseModel):
    title: Optional[str] = None
    caption: Optional[str] = None
    display_order: Optional[int] = None

    @field_validator("title")
    @classmethod
    def title_clean(cls, v):
        if v is not None and len(v) > 200:
            raise ValueError("title must be 200 characters or fewer")
        return v.strip() if v else v

    @field_validator("caption")
    @classmethod
    def caption_clean(cls, v):
        if v is not None and len(v) > 1000:
            raise ValueError("caption must be 1000 characters or fewer")
        return v.strip() if v else v


# ──────────────────────────────────────────────
# HELPERS
# ──────────────────────────────────────────────

def _get_or_create_profile(user_id: str) -> dict:
    """Get board profile, including linked historical identities."""
    canonical_user_id = resolve_canonical_user_id(user_id)
    linked_user_ids = get_linked_user_ids(canonical_user_id)

    res = (
        community_table("board_profiles")
        .select("*")
        .in_("user_id", linked_user_ids)
        .execute()
    )

    if res.data:
        by_user_id = {
            str(row.get("user_id")): row
            for row in res.data
            if row.get("user_id")
        }
        return by_user_id.get(canonical_user_id) or res.data[0]

    name = None
    try:
        p = (
            profile_table()
            .select("full_name")
            .eq("id", canonical_user_id)
            .execute()
        )
        if p.data:
            name = p.data[0].get("full_name")
    except Exception as e:
        logger.warning(
            "Failed to fetch profile name for board: %s",
            e,
        )

    default = {
        "user_id": canonical_user_id,
        "profile_name": name or "User",
        "user_year": datetime.now(timezone.utc).year,
        "progress_tracker": 0,
        "achievement_badge": "none",
    }

    insert_res = (
        community_table("board_profiles")
        .insert(default)
        .execute()
    )

    if not insert_res.data:
        raise HTTPException(
            status_code=500,
            detail="Failed to create board profile",
        )

    return insert_res.data[0]


def _get_or_create_config(user_id: str) -> dict:
    """Get board config, including linked historical identities."""
    canonical_user_id = resolve_canonical_user_id(user_id)
    linked_user_ids = get_linked_user_ids(canonical_user_id)

    res = (
        community_table("board_configs")
        .select("*")
        .in_("user_id", linked_user_ids)
        .execute()
    )

    if res.data:
        by_user_id = {
            str(row.get("user_id")): row
            for row in res.data
            if row.get("user_id")
        }
        return by_user_id.get(canonical_user_id) or res.data[0]

    default = {
        "user_id": canonical_user_id,
        "theme": "blue",
        "card_shape": "rounded",
        "profile_shape": "circle",
        "name_font": "sans",
        "name_effect": "none",
        "floating_effect": "none",
        "effect_color": "#FFFFFF",
        "interactive_fx": "none",
        "active_badge": "none",
    }

    insert_res = (
        community_table("board_configs")
        .insert(default)
        .execute()
    )

    if not insert_res.data:
        raise HTTPException(
            status_code=500,
            detail="Failed to create board config",
        )

    return insert_res.data[0]


def _normalize_board_config(config: Optional[dict]) -> dict:
    if not config:
        return {}
    out = dict(config)
    bg = out.get("header_bg_image_url")
    if bg:
        out["header_bg_image_url"] = normalize_private_asset_reference(bg, UPLOAD_BUCKET)
    return out


def _normalize_board_post(post: dict) -> dict:
    out = dict(post)
    img = out.get("image_url")
    if img:
        out["image_url"] = normalize_private_asset_reference(img, UPLOAD_BUCKET)
    return out


def _validate_owned_board_asset_key(
    raw_ref: str,
    user_id: str,
    scope_dir: str,
) -> tuple[str, str]:
    """Validate a Board asset reference belongs to the caller's linked IDs under scope_dir."""
    object_path = extract_object_path(raw_ref, UPLOAD_BUCKET)
    if not object_path or ".." in object_path or "\\" in object_path:
        raise HTTPException(status_code=422, detail="Invalid board asset reference")
    parts = object_path.split("/", 2)
    canonical_user_id = resolve_canonical_user_id(user_id)
    allowed_owners = {o.lower() for o in (set(get_linked_user_ids(canonical_user_id)) | {canonical_user_id})}
    if len(parts) != 3 or parts[0] != scope_dir or not parts[2] or parts[1].lower() not in allowed_owners:
        raise HTTPException(status_code=422, detail="Invalid or unauthorized board asset reference")
    return object_path, storage_key(UPLOAD_BUCKET, object_path)


def _best_effort_delete_board_object(object_path: str) -> None:
    try:
        delete_object(UPLOAD_BUCKET, object_path, private=True)
    except Exception as cleanup_error:
        logger.warning("Board asset cleanup failed for %s: %s", object_path, cleanup_error)


async def _upload_to_storage(contents: bytes, content_type: str, folder: str) -> tuple[str, str, str]:
    """Upload board bytes to private storage and return (object_path, storage_key, api_url)."""
    ext_map = {
        "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp",
        "image/gif": "gif", "image/svg+xml": "svg",
    }
    ext = ext_map.get(content_type, "bin")
    unique_name = f"{folder}/{uuid_mod.uuid4().hex}.{ext}"

    try:
        key = put_object_bytes(
            UPLOAD_BUCKET,
            unique_name,
            contents,
            content_type,
            private=True,
        )
    except Exception as error:
        logger.error("Board storage upload failed for %s: %s", unique_name, error)
        raise HTTPException(status_code=500, detail="Storage upload failed. Please try again.")

    return unique_name, key, private_asset_api_url(UPLOAD_BUCKET, unique_name)


# ──────────────────────────────────────────────
# BOARD ENDPOINTS
# ──────────────────────────────────────────────

@router.get("/me")
def get_my_board(user_id: str = Depends(get_current_user)):
    """
    Returns the combined board data: profile, config, and posts.
    Creates default profile/config if they don't exist yet.
    """
    profile = _get_or_create_profile(user_id)
    config = _get_or_create_config(user_id)

    posts_res = community_table("board_posts").select("*") \
        .in_("user_id", get_linked_user_ids(user_id)) \
        .order("display_order") \
        .order("created_at", desc=True) \
        .execute()

    return {
        "profile": profile,
        "config": _normalize_board_config(config),
        "posts": [_normalize_board_post(p) for p in (posts_res.data or [])],
    }
@router.get("/{target_user_id}/view")
def get_user_board(
    target_user_id: str,
    user_id: str = Depends(get_current_user),
):
    """View another user's board (public read)."""
    validate_uuid(target_user_id, "target_user_id")

    canonical_target_id = resolve_canonical_user_id(
        target_user_id
    )
    linked_target_ids = get_linked_user_ids(
        canonical_target_id
    )

    # Prefer canonical board profile/config, then historical aliases.
    profile = get_board_profile_from_rds(
        canonical_target_id
    )

    if not profile:
        for linked_id in linked_target_ids:
            if linked_id == canonical_target_id:
                continue

            profile = get_board_profile_from_rds(
                linked_id
            )

            if profile:
                break

    if not profile:
        raise HTTPException(
            status_code=404,
            detail="Board not found",
        )

    config = get_board_config_from_rds(
        canonical_target_id
    )

    if not config:
        for linked_id in linked_target_ids:
            if linked_id == canonical_target_id:
                continue

            config = get_board_config_from_rds(
                linked_id
            )

            if config:
                break

    posts = []
    seen_post_ids = set()

    for linked_id in linked_target_ids:
        rows = list_public_board_posts_from_rds(
            linked_id
        )

        for row in rows or []:
            post_id = str(row.get("id") or "")

            if post_id and post_id in seen_post_ids:
                continue

            if post_id:
                seen_post_ids.add(post_id)

            posts.append(row)

    if os.getenv("HT_MODERATION_CONTENT_READ_GUARD", "0") == "1":
        from services.moderation_access import ModerationAccessService
        access = ModerationAccessService()
        canonical_viewer = resolve_canonical_user_id(user_id)
        posts = [post for post in posts if post.get("id") and
                 access.can_view_content(canonical_viewer, "BOARD_POST", str(post["id"]))]
    return {
        "profile": profile,
        "config": _normalize_board_config(config),
        "posts": [_normalize_board_post(p) for p in posts],
    }


@router.put("/profile")
def update_board_profile(body: ProfileUpdate, user_id: str = Depends(get_current_user)):
    """Update board profile (name, year, progress, badge)."""
    profile = _get_or_create_profile(user_id)
    profile_owner_id = str(profile.get("user_id") or user_id)

    data = {}
    if body.profile_name is not None:
        data["profile_name"] = body.profile_name
    if body.user_year is not None:
        data["user_year"] = body.user_year
    if body.progress_tracker is not None:
        data["progress_tracker"] = body.progress_tracker
    if body.achievement_badge is not None:
        data["achievement_badge"] = body.achievement_badge.value

    if not data:
        raise HTTPException(status_code=400, detail="No fields to update")

    res = (
        community_table("board_profiles")
        .update(data)
        .eq("user_id", profile_owner_id)
        .execute()
    )
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to update profile")
    return res.data[0]

@router.put("/config")
def update_board_config(body: ConfigUpdate, user_id: str = Depends(get_current_user)):
    """Update board visual configuration (theme, shapes, effects, fonts)."""
    config = _get_or_create_config(user_id)
    config_owner_id = str(config.get("user_id") or user_id)

    data = {}
    if body.theme is not None:
        data["theme"] = body.theme.value
    if body.header_bg_image_url is not None:
        cleaned_bg = body.header_bg_image_url.strip()
        if not cleaned_bg:
            data["header_bg_image_url"] = None
        else:
            _, portable_bg_key = _validate_owned_board_asset_key(cleaned_bg, user_id, "backgrounds")
            data["header_bg_image_url"] = portable_bg_key
    if body.card_shape is not None:
        data["card_shape"] = body.card_shape.value
    if body.profile_shape is not None:
        data["profile_shape"] = body.profile_shape.value
    if body.name_font is not None:
        data["name_font"] = body.name_font.value
    if body.name_effect is not None:
        data["name_effect"] = body.name_effect.value
    if body.floating_effect is not None:
        data["floating_effect"] = body.floating_effect.value
    if body.effect_color is not None:
        data["effect_color"] = body.effect_color
    if body.interactive_fx is not None:
        data["interactive_fx"] = body.interactive_fx.value
    if body.active_badge is not None:
        data["active_badge"] = body.active_badge.value

    if not data:
        raise HTTPException(status_code=400, detail="No fields to update")

    res = (
        community_table("board_configs")
        .update(data)
        .eq("user_id", config_owner_id)
        .execute()
    )
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to update config")
    return _normalize_board_config(res.data[0])

@router.post("/config/background")
async def upload_background_image(
    file: UploadFile = File(...),
    user_id: str = Depends(get_current_user),
):
    """Upload header background image. Updates board_configs.header_bg_image_url automatically."""
    if not file.filename:
        raise HTTPException(status_code=400, detail="No file provided")

    content_type = (file.content_type or "application/octet-stream").split(";", 1)[0].strip().lower()
    allowed = ["image/jpeg", "image/png", "image/webp", "image/gif"]
    if content_type not in allowed:
        raise HTTPException(status_code=400, detail=f"File type '{content_type}' not allowed. Use JPEG, PNG, WebP, or GIF.")

    contents = await file.read()
    if not contents:
        raise HTTPException(status_code=400, detail="Empty file")
    if len(contents) > 10 * 1024 * 1024:
        raise HTTPException(status_code=400, detail="File too large (max 10MB)")
    sig_ok, sig_err = validate_media_signature(contents, content_type)
    if not sig_ok:
        raise HTTPException(status_code=400, detail=sig_err or "Invalid image signature")

    canonical_user_id = resolve_canonical_user_id(user_id)
    new_obj_path, new_storage_key, api_url = await _upload_to_storage(
        contents, content_type, f"backgrounds/{canonical_user_id}"
    )

    config = _get_or_create_config(canonical_user_id)
    config_owner_id = str(config.get("user_id") or canonical_user_id)
    old_bg_ref = config.get("header_bg_image_url")

    try:
        res = (
            community_table("board_configs")
            .update({"header_bg_image_url": new_storage_key})
            .eq("user_id", config_owner_id)
            .execute()
        )
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to update board background")
    except Exception:
        _best_effort_delete_board_object(new_obj_path)
        raise

    if old_bg_ref:
        old_path = extract_object_path(str(old_bg_ref), UPLOAD_BUCKET)
        if old_path and old_path != new_obj_path:
            allowed_owners = {o.lower() for o in (set(get_linked_user_ids(canonical_user_id)) | {canonical_user_id})}
            parts = old_path.split("/", 2)
            if len(parts) == 3 and parts[0] == "backgrounds" and parts[1].lower() in allowed_owners:
                _best_effort_delete_board_object(old_path)

    return {"url": api_url}

# ──────────────────────────────────────────────
# POST ENDPOINTS (Carousel Memories)
# ──────────────────────────────────────────────

@router.get("/posts")
def get_posts(user_id: str = Depends(get_current_user)):
    """Get the authenticated user's board posts ordered by display_order."""
    res = (
        community_table("board_posts")
        .select("*")
        .in_("user_id", get_linked_user_ids(user_id))
        .order("display_order")
        .order("created_at", desc=True)
        .execute()
    )
    return [_normalize_board_post(p) for p in (res.data or [])]
@router.post("/posts", status_code=201)
def create_post(body: PostCreate, user_id: str = Depends(get_current_user)):
    """Create a new carousel memory post."""
    if os.getenv("HT_MODERATION_SOCIAL_WRITE_GUARD", "0") == "1":
        from services.moderation_policy import ModerationPolicyService
        allowed, restriction = ModerationPolicyService().check_can_publish(resolve_canonical_user_id(user_id), "BOARD_POST")
        if not allowed:
            raise HTTPException(status_code=403, detail=f"Social publishing restricted: {restriction}")
    _, portable_post_key = _validate_owned_board_asset_key(body.image_url, user_id, "posts")
    # Get next display_order
    count_res = community_table("board_posts") \
        .select("id", count="exact") \
        .in_("user_id", get_linked_user_ids(user_id)).execute()
    next_order = (count_res.count or 0) + 1

    data = {
        "user_id": user_id,
        "title": body.title,
        "caption": body.caption,
        "image_url": portable_post_key,
        "display_order": next_order,
        "likes_count": 0,
        "comments_count": 0,
    }

    res = community_table("board_posts").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to create post")
    return _normalize_board_post(res.data[0])

@router.post("/posts/upload", status_code=201)
async def create_post_with_upload(
    file: UploadFile = File(...),
    title: str = "",
    caption: str = "",
    user_id: str = Depends(get_current_user),
):
    """Create a post by uploading an image directly (multipart/form-data)."""
    if os.getenv("HT_MODERATION_SOCIAL_WRITE_GUARD", "0") == "1":
        from services.moderation_policy import ModerationPolicyService
        allowed, restriction = ModerationPolicyService().check_can_publish(resolve_canonical_user_id(user_id), "BOARD_POST")
        if not allowed:
            raise HTTPException(status_code=403, detail=f"Social publishing restricted: {restriction}")
    if not file.filename:
        raise HTTPException(status_code=400, detail="No file provided")

    content_type = (file.content_type or "application/octet-stream").split(";", 1)[0].strip().lower()
    allowed = ["image/jpeg", "image/png", "image/webp", "image/gif"]
    if content_type not in allowed:
        raise HTTPException(status_code=400, detail=f"File type '{content_type}' not allowed")

    contents = await file.read()
    if not contents:
        raise HTTPException(status_code=400, detail="Empty file")
    if len(contents) > 10 * 1024 * 1024:
        raise HTTPException(status_code=400, detail="File too large (max 10MB)")
    sig_ok, sig_err = validate_media_signature(contents, content_type)
    if not sig_ok:
        raise HTTPException(status_code=400, detail=sig_err or "Invalid image signature")

    canonical_user_id = resolve_canonical_user_id(user_id)
    new_obj_path, new_storage_key, _ = await _upload_to_storage(
        contents, content_type, f"posts/{canonical_user_id}"
    )

    count_res = community_table("board_posts") \
        .select("id", count="exact") \
        .in_("user_id", get_linked_user_ids(canonical_user_id)).execute()
    next_order = (count_res.count or 0) + 1

    data = {
        "user_id": canonical_user_id,
        "title": title.strip()[:200] if title else "",
        "caption": caption.strip()[:1000] if caption else "",
        "image_url": new_storage_key,
        "display_order": next_order,
        "likes_count": 0,
        "comments_count": 0,
    }

    try:
        res = community_table("board_posts").insert(data).execute()
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to create post")
    except Exception:
        _best_effort_delete_board_object(new_obj_path)
        raise
    return _normalize_board_post(res.data[0])

@router.put("/posts/{post_id}")
def update_post(post_id: str, body: PostUpdate, user_id: str = Depends(get_current_user)):
    """Update a post's title, caption, or display_order."""
    validate_uuid(post_id, "post_id")
    if os.getenv("HT_MODERATION_SOCIAL_WRITE_GUARD", "0") == "1":
        from services.moderation_policy import ModerationPolicyService
        from auth_deps import resolve_canonical_user_id
        allowed, reason = ModerationPolicyService().check_can_publish(
            resolve_canonical_user_id(user_id), "BOARD_POST"
        )
        if not allowed:
            raise HTTPException(status_code=403, detail=f"Posting restricted: {reason}")
    check = community_table("board_posts") \
        .select("user_id").eq("id", post_id).execute()
    if not check.data:
        raise HTTPException(status_code=404, detail="Post not found")
    if str(check.data[0].get("user_id")) not in set(
        get_linked_user_ids(user_id)
    ):
        raise HTTPException(
            status_code=403,
            detail="Not authorized to update this post",
        )

    data = {}
    if body.title is not None:
        data["title"] = body.title
    if body.caption is not None:
        data["caption"] = body.caption
    if body.display_order is not None:
        data["display_order"] = body.display_order

    if not data:
        raise HTTPException(status_code=400, detail="No fields to update")

    res = community_table("board_posts").update(data).eq("id", post_id).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to update post")
    return _normalize_board_post(res.data[0])

@router.put("/posts/reorder")
def reorder_posts(order: List[str], user_id: str = Depends(get_current_user)):
    """
    Reorder posts by passing a list of post IDs in the desired order.
    Body: ["post-uuid-1", "post-uuid-2", "post-uuid-3"]
    """
    for idx, post_id in enumerate(order):
        validate_uuid(post_id, f"order[{idx}]")

    # Verify all posts belong to this user before updating any
    if order:
        ownership_check = community_table("board_posts") \
            .select("id, user_id") \
            .in_("id", order) \
            .execute()
        linked_user_ids = set(get_linked_user_ids(user_id))
        owned_ids = {
            row["id"]
            for row in (ownership_check.data or [])
            if str(row.get("user_id")) in linked_user_ids
        }
        unauthorized = [pid for pid in order if pid not in owned_ids]
        if unauthorized:
            raise HTTPException(status_code=403, detail="Not authorized to reorder one or more posts")

    for idx, post_id in enumerate(order):
        community_table("board_posts") \
            .update({"display_order": idx + 1}) \
            .eq("id", post_id) \
            .execute()

    return {"status": "reordered", "count": len(order)}

@router.delete("/posts/{post_id}")
def delete_post(post_id: str, user_id: str = Depends(get_current_user)):
    """Delete a post from the carousel."""
    validate_uuid(post_id, "post_id")
    check = community_table("board_posts") \
        .select("user_id, image_url").eq("id", post_id).execute()
    if not check.data:
        raise HTTPException(status_code=404, detail="Post not found")
    linked_ids = set(get_linked_user_ids(user_id))
    if str(check.data[0].get("user_id")) not in linked_ids:
        raise HTTPException(
            status_code=403,
            detail="Not authorized to delete this post",
        )

    old_image_url = check.data[0].get("image_url")
    community_table("board_posts").delete().eq("id", post_id).execute()
    if old_image_url:
        old_path = extract_object_path(str(old_image_url), UPLOAD_BUCKET)
        if old_path:
            parts = old_path.split("/", 2)
            allowed_owners = {o.lower() for o in linked_ids}
            if len(parts) == 3 and parts[0] == "posts" and parts[1].lower() in allowed_owners:
                _best_effort_delete_board_object(old_path)
    return {"status": "deleted", "post_id": post_id}

@router.get("/assets/file/{object_path:path}")
def get_board_asset(object_path: str, user_id: str = Depends(get_current_user)):
    """Mandatory authenticated & purpose-aware delivery for private board assets."""
    from repositories import moderation as mr

    canonical_viewer_id = resolve_canonical_user_id(user_id)
    if not mr.authorize_board_asset(UPLOAD_BUCKET, object_path, canonical_viewer_id):
        raise HTTPException(status_code=404, detail="Board asset not found")
    try:
        signed_url = presigned_get_url(
            UPLOAD_BUCKET,
            object_path,
            private=True,
            expires_in=300,
        )
        return RedirectResponse(url=signed_url, status_code=307)
    except Exception as error:
        if is_not_found(error):
            raise HTTPException(status_code=404, detail="Board asset not found")
        logger.error("Board asset delivery failed for %s: %s", object_path, error)
        raise HTTPException(status_code=500, detail="Failed to load board asset")


@router.post("/posts/upload-url")
def generate_post_upload_url(user_id: str = Depends(get_current_user)):
    """Generate a short-lived S3 upload URL for a private board post image."""
    timestamp = int(datetime.now(timezone.utc).timestamp())
    random_id = uuid_mod.uuid4().hex[:8]
    file_path = f"posts/{user_id}/{timestamp}_{random_id}.jpg"

    intent_id = None
    if os.getenv("HT_MODERATION_MEDIA_INTENT_GUARD", "0") == "1":
        from repositories import moderation as moderation_repo
        canonical_user = resolve_canonical_user_id(user_id)
        try:
            intent_id = moderation_repo.issue_presigned_media_intent(
                uploader_user_id=canonical_user, bucket_name=UPLOAD_BUCKET,
                object_key=file_path, purpose="BOARD_POST", content_type="image/jpeg",
                ttl_seconds=300,
            )
        except Exception:
            logger.exception("Board upload intent issuance failed")
            raise HTTPException(status_code=503, detail="Upload unavailable")

    try:
        signed_url = presigned_put_url(
            UPLOAD_BUCKET,
            file_path,
            "image/jpeg",
            private=True,
            expires_in=300,
        )
    except Exception as error:
        if intent_id is not None:
            try:
                moderation_repo.revoke_presigned_media_intent(intent_id, canonical_user)
            except Exception:
                logger.exception("Failed to revoke unsigned upload intent")
        logger.error("Failed to generate board upload URL: %s", error)
        raise HTTPException(status_code=500, detail="Failed to generate upload URL")

    return {
        "intent_id": intent_id,
        "signed_url": signed_url,
        "path": file_path,
        "public_url": private_asset_api_url(UPLOAD_BUCKET, file_path),
        "token": None,
    }
