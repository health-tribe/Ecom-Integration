"""Framework-independent Dynamic Discovery Filtering Engine service (Phase 3)."""
from __future__ import annotations

import os
import re
from typing import Any, Optional
from urllib.parse import quote, unquote, urlparse
from uuid import UUID

from starlette.concurrency import run_in_threadpool

from canonical_identity import CanonicalIdentityLookupError, resolve_many_to_canonical_strict
from integrations.storage import (
    PRIVATE_SOURCE_BUCKETS,
    PUBLIC_MEDIA_SOURCE_BUCKETS,
    _require_api_base,
    extract_object_path,
    normalize_private_asset_reference,
    storage_key,
)
from repositories import discovery_engine as engine_repo
from repositories.discovery import DiscoveryValidationError
from repositories.challenges import official_experience
from services.challenge_image_validation import card_image_payload

_PROFILE_IMAGE_BUCKET = "profile-images"
_STORY_BUCKET = "story-assets"
_ALLOWED_AVATAR_EXTENSIONS = (".jpg", ".jpeg", ".png", ".webp")
_SAFE_OBJECT_PATH_RE = re.compile(r"^[A-Za-z0-9._-]+(?:/[A-Za-z0-9._-]+)+$")
_SUPABASE_HOST_RE = re.compile(r"^[a-z0-9-]+\.supabase\.co$")
_LOCALHOST_HOSTS = frozenset({"localhost", "127.0.0.1", "::1", "[::1]"})
_STAGING_OR_PROD_ENVS = frozenset({"staging", "stage", "prod", "production"})
_INTERNAL_ROW_KEYS = (
    "entity_id",
    "priority_bucket",
    "rule_match",
    "v_overlap_score",
    "trending_score",
    "owner_ids",
)
_PROFILE_PUBLIC_FIELDS = ("id", "full_name", "avatar_url", "has_active_story", "latest_story_id")
_STORY_PUBLIC_FIELDS = (
    "id",
    "author_id",
    "author_name",
    "author_avatar_url",
    "caption",
    "audience",
    "image_urls",
    "location",
    "likes_count",
    "fire_count",
    "comments_count",
    "comments_disabled",
    "hide_likes",
    "created_at",
    "expires_at",
)
_CHALLENGE_PUBLIC_FIELDS = (
    "id",
    "title",
    "description",
    "progress_prompt_text",
    "card_image_url",
    "image_url",
    "is_svg",
    "status",
    "challenge_kind",
    "published_at",
    "end_at",
    "is_reward_enabled",
    "duration_days",
    "completion_mode",
    "template_intensity",
    "joined_count",
    "activity_source_types",
    "config_version_id",
    "experience_hint",
    "goal_value",
    "goal_unit",
)
_PREVIEW_NOTICE = (
    "Preview runs in anonymous public-discoverable mode without viewer-specific "
    "personalization (blocks, mutes, buddy-only stories, private profiles, and "
    "viewer interest matching are not impersonated)."
)


def _configured_api_base() -> Optional[str]:
    app_env = os.environ.get("APP_ENV", "").strip().lower()
    env_base = os.environ.get("PUBLIC_API_BASE_URL", "").strip().rstrip("/")
    if env_base:
        base = env_base
    elif app_env in _STAGING_OR_PROD_ENVS:
        return None
    else:
        try:
            base = _require_api_base().rstrip("/")
        except Exception:
            return None

    parsed = urlparse(base)
    host = (parsed.hostname or "").lower()
    if app_env in _STAGING_OR_PROD_ENVS and (parsed.scheme != "https" or host in _LOCALHOST_HOSTS):
        return None
    if not parsed.scheme or not parsed.netloc:
        return None
    return base


def _is_trusted_supabase_host(netloc: str) -> bool:
    configured = os.environ.get("SUPABASE_URL", "").strip()
    host = netloc.split(":", 1)[0].lower()
    if configured:
        return netloc.lower() == (urlparse(configured).netloc or "").lower()
    return bool(_SUPABASE_HOST_RE.fullmatch(host))


def resolve_safe_profile_avatar_url(
    raw_url: Optional[str],
    *,
    expected_owner_ids: Optional[set[str]] = None,
) -> Optional[str]:
    """Strictly validate and normalize trusted profile-images URLs; return None if unsafe."""
    value = str(raw_url or "").strip()
    if not value or "\x00" in value or ".." in value or "\\" in value or "?" in value or "#" in value:
        return None

    api_base = _configured_api_base()
    if not api_base:
        return None
    api_parsed = urlparse(api_base)

    parsed = urlparse(value)
    scheme = (parsed.scheme or "").lower()
    object_path: Optional[str] = None

    if scheme:
        if scheme not in {"http", "https"} or not parsed.netloc:
            return None
        app_env = os.environ.get("APP_ENV", "").strip().lower()
        host = (parsed.hostname or "").lower()
        if app_env in _STAGING_OR_PROD_ENVS and host in _LOCALHOST_HOSTS:
            return None

        decoded_path = unquote(parsed.path)
        api_marker = f"/api/v1/media/{_PROFILE_IMAGE_BUCKET}/"
        supa_marker = f"/storage/v1/object/public/{_PROFILE_IMAGE_BUCKET}/"

        if decoded_path.startswith(api_marker):
            if scheme != api_parsed.scheme or parsed.netloc.lower() != api_parsed.netloc.lower():
                return None
            object_path = decoded_path[len(api_marker):].lstrip("/")
        elif decoded_path.startswith(supa_marker):
            if scheme != "https" or not _is_trusted_supabase_host(parsed.netloc):
                return None
            object_path = decoded_path[len(supa_marker):].lstrip("/")
        else:
            return None
    else:
        if value.startswith("/") or ":" in value.split("/", 1)[0]:
            return None
        decoded = unquote(value).lstrip("/")
        prefix = f"{_PROFILE_IMAGE_BUCKET}/"
        if "/" not in decoded:
            return None
        first_seg = decoded.split("/", 1)[0].lower()
        disallowed_buckets = (PRIVATE_SOURCE_BUCKETS | PUBLIC_MEDIA_SOURCE_BUCKETS) - {_PROFILE_IMAGE_BUCKET}
        if first_seg in disallowed_buckets:
            return None
        if decoded.startswith(prefix):
            object_path = decoded[len(prefix):]
        else:
            # Unprefixed relative keys must start with a valid owner UUID segment.
            try:
                UUID(first_seg)
            except ValueError:
                return None
            object_path = decoded

    if not object_path or not _SAFE_OBJECT_PATH_RE.fullmatch(object_path):
        return None
    if not object_path.lower().endswith(_ALLOWED_AVATAR_EXTENSIONS):
        return None

    if expected_owner_ids is not None:
        owner_segment = object_path.split("/", 1)[0].lower()
        allowed_owners = {str(oid).lower() for oid in expected_owner_ids if oid}
        if owner_segment not in allowed_owners:
            return None

    return f"{api_base}/api/v1/media/{_PROFILE_IMAGE_BUCKET}/{quote(object_path, safe='/')}"


def normalize_profile_avatar_storage_key(
    raw_url: Optional[str],
    *,
    expected_owner_ids: Optional[set[str]] = None,
) -> Optional[str]:
    """Validate an avatar reference and return its portable 'profile-images/...' storage key."""
    safe_url = resolve_safe_profile_avatar_url(
        raw_url, expected_owner_ids=expected_owner_ids
    )
    if not safe_url:
        return None
    object_path = extract_object_path(safe_url, _PROFILE_IMAGE_BUCKET)
    if not object_path:
        return None
    return storage_key(_PROFILE_IMAGE_BUCKET, object_path)


def _story_media_url(reference: str) -> str:
    return normalize_private_asset_reference(reference, _STORY_BUCKET)


def _normalize_card(
    content_type: str,
    row: dict[str, Any],
    *,
    include_admin_meta: bool = False,
) -> dict[str, Any]:
    raw = dict(row)
    owner_ids = {str(x) for x in (raw.get("owner_ids") or []) if x}
    for internal_key in _INTERNAL_ROW_KEYS:
        raw.pop(internal_key, None)

    if content_type == "PROFILE":
        if raw.get("id"):
            owner_ids.add(str(raw["id"]))
        raw["avatar_url"] = resolve_safe_profile_avatar_url(
            raw.get("avatar_url"), expected_owner_ids=owner_ids or None
        )
        allowed = _PROFILE_PUBLIC_FIELDS
    elif content_type == "STORY":
        if raw.get("author_id"):
            owner_ids.add(str(raw["author_id"]))
        raw["author_avatar_url"] = resolve_safe_profile_avatar_url(
            raw.get("author_avatar_url"), expected_owner_ids=owner_ids or None
        )
        raw_urls = raw.get("image_urls")
        raw["image_urls"] = (
            [_story_media_url(str(u)) for u in raw_urls if u]
            if isinstance(raw_urls, list)
            else []
        )
        if raw.get("hide_likes"):
            raw["likes_count"] = None
        allowed = _STORY_PUBLIC_FIELDS
    else:  # CHALLENGE
        image_key = raw.pop("card_image_key", None)
        raw.update(card_image_payload(image_key, raw.get("id", "")))
        raw.update(official_experience(raw))
        allowed = _CHALLENGE_PUBLIC_FIELDS

    item = {field: raw.get(field) for field in allowed if field in raw or field in ("avatar_url", "latest_story_id", "author_avatar_url", "likes_count")}
    if include_admin_meta:
        if "selection_source" in raw:
            item["selection_source"] = raw["selection_source"]
        if "pin_order" in raw:
            item["pin_order"] = raw["pin_order"]
    return item


def _canonical_user_id(user_id: str, label: str = "Viewer") -> str:
    try:
        return resolve_many_to_canonical_strict([user_id])[user_id]
    except CanonicalIdentityLookupError as exc:
        raise DiscoveryValidationError(
            f"{label} canonical identity unavailable", status_code=503
        ) from exc


def _evaluate_saved_sync(filter_id: str, page: int, limit: int) -> dict[str, Any]:
    res = engine_repo.evaluate_saved_filter_preview(filter_id, page=page, limit=limit)
    flt = res["filter"]
    items = [
        _normalize_card(flt["content_type"], row, include_admin_meta=True)
        for row in res["items"]
    ]
    return {
        "filter": flt,
        "items": items,
        "page": res["page"],
        "limit": res["limit"],
        "has_more": res["has_more"],
        "preview_mode": "ANONYMOUS_PUBLIC",
        "personalization_notice": _PREVIEW_NOTICE,
    }


def _evaluate_draft_sync(payload: dict[str, Any]) -> dict[str, Any]:
    content_type = payload["content_type"]
    selection_mode = payload["selection_mode"]
    rules_json = payload.get("rules_json") or {}
    sort_config = payload.get("sort_config") or {}
    page = payload["page"]
    limit = payload["limit"]

    res = engine_repo.evaluate_filter_content(
        content_type=content_type,
        selection_mode=selection_mode,
        rules_json=rules_json,
        sort_config=sort_config,
        filter_id=None,
        viewer_id=None,
        mode="PREVIEW",
        page=page,
        limit=limit,
    )
    items = [_normalize_card(content_type, row, include_admin_meta=True) for row in res["items"]]
    return {
        "draft": {
            "name": payload.get("name"),
            "content_type": content_type,
            "selection_mode": selection_mode,
            "rules_json": rules_json,
            "sort_config": sort_config,
        },
        "items": items,
        "page": res["page"],
        "limit": res["limit"],
        "has_more": res["has_more"],
        "preview_mode": "ANONYMOUS_PUBLIC",
        "personalization_notice": _PREVIEW_NOTICE,
    }


async def preview_saved_filter(filter_id: str, *, page: int = 1, limit: int = 20) -> dict[str, Any]:
    """Read-only admin preview of an existing saved Discovery filter."""
    return await run_in_threadpool(_evaluate_saved_sync, filter_id, page, limit)


async def preview_draft_filter(payload: dict[str, Any]) -> dict[str, Any]:
    """Read-only admin preview of an unsaved draft filter payload."""
    return await run_in_threadpool(_evaluate_draft_sync, payload)


async def evaluate_filter_for_user(
    *,
    filter_config: dict[str, Any],
    viewer_id: str,
    page: int = 1,
    limit: int = 20,
) -> dict[str, Any]:
    """Evaluate a filter for a specific authenticated viewer (reusable in Phase 4)."""
    canonical_viewer = _canonical_user_id(viewer_id, "Viewer")

    def _run() -> dict[str, Any]:
        ctype = filter_config["content_type"]
        res = engine_repo.evaluate_filter_content(
            content_type=ctype,
            selection_mode=filter_config["selection_mode"],
            rules_json=filter_config.get("rules_json") or {},
            sort_config=filter_config.get("sort_config") or {},
            filter_id=filter_config.get("id"),
            viewer_id=canonical_viewer,
            mode="USER",
            page=page,
            limit=limit,
        )
        return {
            "items": [_normalize_card(ctype, row, include_admin_meta=False) for row in res["items"]],
            "page": res["page"],
            "limit": res["limit"],
            "has_more": res["has_more"],
        }

    return await run_in_threadpool(_run)


async def revalidate_profile_latest_story(
    *,
    target_user_id: str,
    viewer_id: str,
    expected_story_id: Optional[str] = None,
) -> dict[str, Any]:
    """Revalidate live story accessibility when a viewer clicks a profile photo."""
    canonical_viewer = _canonical_user_id(viewer_id, "Viewer")
    canonical_target = _canonical_user_id(target_user_id, "Target profile")

    def _run() -> dict[str, Any]:
        row = engine_repo.get_latest_accessible_story_for_profile(
            target_user_id=canonical_target,
            viewer_id=canonical_viewer,
            expected_story_id=expected_story_id,
        )
        if row is None:
            return {
                "accessible": False,
                "profile_id": canonical_target,
                "latest_story_id": None,
                "story": None,
            }
        story = _normalize_card("STORY", row, include_admin_meta=False)
        return {
            "accessible": True,
            "profile_id": canonical_target,
            "latest_story_id": story["id"],
            "story": story,
        }

    return await run_in_threadpool(_run)
