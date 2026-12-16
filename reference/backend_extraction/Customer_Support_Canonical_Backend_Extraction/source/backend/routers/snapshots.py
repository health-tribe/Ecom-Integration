from repositories.community_compat import final_db_table
from fastapi import APIRouter, HTTPException, Depends, Query, Request
from pydantic import BaseModel, field_validator
from typing import Optional, List
from enum import Enum
from datetime import datetime, timezone
import re
import uuid
import logging
import os

from auth_deps import get_current_user
from canonical_identity import get_linked_user_ids, get_linked_user_ids_map, resolve_canonical_user_id
from fastapi.responses import RedirectResponse
from integrations.storage import (
    delete_object,
    extract_object_path,
    is_not_found,
    normalize_private_asset_reference,
    presigned_get_url,
    presigned_put_url,
    private_asset_api_url,
    storage_key,
)
from services.discovery_engine import resolve_safe_profile_avatar_url
from repositories.snapshots import (
    list_snapshots as list_snapshots_from_rds,
    get_personal_feed as get_personal_feed_from_rds,
    get_community_feed as get_community_feed_from_rds,
    get_tribe_feed as get_tribe_feed_from_rds,
    get_snapshot_by_id,
)
from healthtribe_cache.community_feed import community_feed as cached_community_feed
from healthtribe_cache.snapshot_candidates import invalidate_community_candidates
from anyio import from_thread
from repositories.profiles import profile_table
from repositories.community_compat import community_table

logger = logging.getLogger("healthtribe.snapshots")

router = APIRouter()

UUID_PATTERN = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
    re.IGNORECASE,
)


def validate_uuid(value: str, field_name: str = "id") -> str:
    if not UUID_PATTERN.match(value):
        raise HTTPException(status_code=422, detail=f"Invalid UUID format for {field_name}: {value}")
    return value


# --- MODELS ---

class PostTarget(str, Enum):
    TRIBE = "TRIBE"
    COMMUNITY = "COMMUNITY"
    PERSONAL = "PERSONAL"


class SnapshotCreate(BaseModel):
    image_url: str
    caption: str = ""
    target: PostTarget
    target_id: Optional[str] = None

    @field_validator("image_url")
    @classmethod
    def image_url_required(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("image_url is required")
        return v

    @field_validator("caption")
    @classmethod
    def caption_clean(cls, v: str) -> str:
        if v and len(v) > 500:
            raise ValueError("Caption must be 500 characters or fewer")
        return v.strip() if v else ""


# --- HELPERS ---

def _snapshot_owner_segment(object_path: str) -> str:
    parts = [p for p in object_path.split("/") if p]
    if len(parts) >= 3 and parts[0] == "snapshots":
        return parts[1]
    if len(parts) >= 2:
        return parts[0]
    return ""


def _normalize_snapshot_row(snap: dict, *, owner_ids: Optional[set[str]] = None) -> dict:
    out = dict(snap)
    if out.get("image_url"):
        out["image_url"] = normalize_private_asset_reference(out["image_url"], "snapshots")
    aid = str(out.get("author_id") or "")
    if "author_avatar" in out:
        if owner_ids is None and aid:
            owner_ids = set(get_linked_user_ids(aid)) | {aid}
        out["author_avatar"] = resolve_safe_profile_avatar_url(
            out.get("author_avatar"),
            expected_owner_ids=owner_ids or None,
        )
    return out


def _enrich_snapshots(snapshots: list) -> list:
    """Add author_name and author_avatar to snapshot list."""
    if not snapshots:
        return []

    author_ids = list(set(str(s.get("author_id")) for s in snapshots if s.get("author_id")))
    owner_map = get_linked_user_ids_map(author_ids) if author_ids else {}
    profile_map = {}
    if author_ids:
        try:
            profiles = profile_table() \
                .select("id, full_name, avatar_url") \
                .in_("id", author_ids).execute()
            for p in (profiles.data or []):
                profile_map[str(p["id"])] = p
        except Exception as e:
            logger.warning("Failed to enrich snapshot profiles: %s", e)

    enriched = []
    for snap in snapshots:
        aid = str(snap.get("author_id") or "")
        author = profile_map.get(aid, {})
        item = dict(snap)
        item["author_name"] = author.get("full_name")
        item["author_avatar"] = author.get("avatar_url")
        enriched.append(_normalize_snapshot_row(item, owner_ids=owner_map.get(aid, {aid}) if aid else None))

    return enriched


def _invalidate_community_on_write(request: Request) -> None:
    """Best-effort invalidation after successful DB mutation in FastAPI worker thread."""
    cache = getattr(request.app.state, "ht_cache", None)
    if cache is None or not cache.settings.enabled:
        return
    try:
        from_thread.run(invalidate_community_candidates, cache)
    except Exception as exc:
        logger.warning("Community cache invalidation failed (%s)", type(exc).__name__)


def _moderation_filter_snapshot_feed(payload, viewer_id: str):
    """Apply viewer-specific security and mute filtering after cache hydration."""
    access_enabled = os.getenv("HT_MODERATION_SNAPSHOT_FEED_GUARD", "0") == "1"
    mute_enabled = os.getenv("HT_MODERATION_MUTE_FEED_GUARD", "0") == "1"
    if not access_enabled and not mute_enabled:
        return payload
    from canonical_identity import resolve_canonical_user_id
    viewer = resolve_canonical_user_id(viewer_id)
    if access_enabled:
        from services.moderation_access import ModerationAccessService
        access = ModerationAccessService()
    if mute_enabled:
        from repositories.moderation import get_muted_candidate_ids

    def filter_rows(rows):
        if not isinstance(rows, list):
            raise HTTPException(status_code=503, detail="Unsupported snapshot feed response")
        muted = (
            get_muted_candidate_ids(viewer, [str(row.get("author_id"))
                                         for row in rows if isinstance(row, dict) and row.get("author_id")])
            if mute_enabled else set()
        )
        filtered = []
        for row in rows:
            if not isinstance(row, dict) or not row.get("id"):
                continue
            if mute_enabled and str(row.get("author_id")) in muted:
                continue
            if access_enabled and not access.can_view_content(viewer, "SNAPSHOT", str(row["id"])):
                continue
            filtered.append(row)
        return filtered

    if isinstance(payload, list):
        return filter_rows(payload)
    if isinstance(payload, dict):
        for key in ("items", "snapshots", "data"):
            if key in payload and isinstance(payload[key], list):
                return {**payload, key: filter_rows(payload[key])}
    raise HTTPException(status_code=503, detail="Unsupported snapshot feed response")


# --- ENDPOINTS ---

@router.post("/", status_code=201)
def create_snapshot(body: SnapshotCreate, request: Request, user_id: str = Depends(get_current_user)):
    """Create a new snapshot post."""
    # Personal snapshots are private-health activity, exempt from social posting freezes.
    if os.getenv("HT_MODERATION_SOCIAL_WRITE_GUARD", "0") == "1" and body.target != PostTarget.PERSONAL:
        from services.moderation_policy import ModerationPolicyService
        allowed, restriction = ModerationPolicyService().check_can_publish(resolve_canonical_user_id(user_id), "SNAPSHOT")
        if not allowed:
            raise HTTPException(status_code=403, detail=f"Social publishing restricted: {restriction}")
    # If posting to a tribe, verify target_id is provided
    if body.target == PostTarget.TRIBE:
        if not body.target_id:
            raise HTTPException(status_code=400, detail="target_id is required when posting to a TRIBE")
        validate_uuid(body.target_id, "target_id")

        # Verify user is a member of the tribe
        membership = community_table("tribe_members") \
            .select("id") \
            .eq("tribe_id", body.target_id) \
            .eq("user_id", user_id) \
            .eq("status", "JOINED") \
            .execute()
        if not membership.data:
            raise HTTPException(status_code=403, detail="You must be a member of this tribe to post a snapshot")

    object_path = extract_object_path(body.image_url, "snapshots")
    canonical_user_id = resolve_canonical_user_id(user_id)
    allowed_owners = {o.lower() for o in (set(get_linked_user_ids(canonical_user_id)) | {canonical_user_id})}
    if not object_path or ".." in object_path or "\\" in object_path or "/" not in object_path:
        raise HTTPException(status_code=422, detail="Invalid snapshot image reference")
    if _snapshot_owner_segment(object_path).lower() not in allowed_owners:
        raise HTTPException(status_code=422, detail="Invalid or unauthorized snapshot image reference")
    portable_image_key = storage_key("snapshots", object_path)

    data = {
        "author_id": canonical_user_id,
        "image_url": portable_image_key,
        "caption": body.caption,
        "target": body.target.value,
    }
    if body.target_id:
        data["target_id"] = body.target_id

    res = final_db_table("snapshots").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to create snapshot")

    if body.target == PostTarget.COMMUNITY:
        _invalidate_community_on_write(request)
    return _enrich_snapshots(res.data)[0]


@router.get("/")
def list_snapshots(
    target: Optional[str] = None,
    target_id: Optional[str] = None,
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=50),
    user_id: str = Depends(get_current_user),
):
    """List snapshots with optional target/target_id filters. PERSONAL snapshots only visible to author."""
    if target_id:
        validate_uuid(target_id, "target_id")

    return _moderation_filter_snapshot_feed(list_snapshots_from_rds(
        user_id=user_id,
        target=target,
        target_id=target_id,
        page=page,
        limit=limit,
    ), user_id)

@router.get("/feed/personal")
def get_personal_feed(
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=50),
    user_id: str = Depends(get_current_user),
):
    """Get current user's personal snapshots."""
    return _moderation_filter_snapshot_feed(get_personal_feed_from_rds(
        user_id=user_id,
        page=page,
        limit=limit,
    ), user_id)
@router.get("/feed/community")
async def get_community_feed(
    request: Request,
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=50),
    user_id: str = Depends(get_current_user),
):
    """Get community-wide snapshots; database authorization is authoritative."""
    return _moderation_filter_snapshot_feed(await cached_community_feed(
        getattr(request.app.state, "ht_cache", None), page=page, limit=limit,
    ), user_id)
@router.get("/feed/tribe/{tribe_id}")
def get_tribe_feed(
    tribe_id: str,
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=50),
    user_id: str = Depends(get_current_user),
):
    """Get snapshots posted to a specific tribe."""
    validate_uuid(tribe_id, "tribe_id")
    if os.getenv("HT_MODERATION_TRIBE_ACCESS_GUARD", "0") == "1":
        from services.moderation_access import ModerationAccessService
        access = ModerationAccessService()
        if not access._is_tribe_member(user_id, tribe_id) or not access.can_view_tribe(user_id, tribe_id):
            raise HTTPException(status_code=404, detail="Tribe feed not found")

    return _moderation_filter_snapshot_feed(get_tribe_feed_from_rds(
        tribe_id=tribe_id,
        page=page,
        limit=limit,
    ), user_id)
@router.get("/{snapshot_id}")
def get_snapshot(snapshot_id: str, user_id: str = Depends(get_current_user)):
    """Get a single snapshot by ID."""
    validate_uuid(snapshot_id, "snapshot_id")

    snapshot = get_snapshot_by_id(snapshot_id)
    if not snapshot:
        raise HTTPException(status_code=404, detail="Snapshot not found")

    # Staged: audience and moderation visibility must both be true.
    if os.getenv("HT_MODERATION_SNAPSHOT_READ_GUARD", "0") == "1":
        from services.moderation_access import ModerationAccessService
        if not ModerationAccessService().can_view_content(user_id, "SNAPSHOT", snapshot_id):
            raise HTTPException(status_code=404, detail="Snapshot not found")

    return _normalize_snapshot_row(snapshot)
@router.delete("/{snapshot_id}")
def delete_snapshot(snapshot_id: str, request: Request, user_id: str = Depends(get_current_user)):
    """Delete own snapshot."""
    validate_uuid(snapshot_id, "snapshot_id")
    check = final_db_table("snapshots") \
        .select("author_id, target, image_url").eq("id", snapshot_id).execute()
    if not check.data:
        raise HTTPException(status_code=404, detail="Snapshot not found")
    linked_ids = set(get_linked_user_ids(user_id))
    if str(check.data[0].get("author_id")) not in linked_ids:
        raise HTTPException(status_code=403, detail="Not authorized to delete this snapshot")

    old_image_url = check.data[0].get("image_url")
    deleted = final_db_table("snapshots").delete().eq("id", snapshot_id).execute()
    if not deleted.data:
        raise HTTPException(status_code=500, detail="Snapshot delete was not confirmed")
    if old_image_url:
        old_path = extract_object_path(str(old_image_url), "snapshots")
        if old_path and _snapshot_owner_segment(old_path).lower() in {o.lower() for o in linked_ids}:
            try:
                delete_object("snapshots", old_path, private=True)
            except Exception as cleanup_error:
                logger.warning("Snapshot media cleanup failed for %s: %s", old_path, cleanup_error)
    if check.data[0].get("target") == "COMMUNITY":
        _invalidate_community_on_write(request)
    return {"status": "deleted", "snapshot_id": snapshot_id}

@router.get("/file/{object_path:path}")
def get_snapshot_file(object_path: str, user_id: str = Depends(get_current_user)):
    """Authenticated delivery for snapshot images stored in private S3."""
    if os.getenv("HT_MODERATION_SNAPSHOT_MEDIA_GUARD", "0") == "1":
        from services.moderation_access import ModerationAccessService
        from canonical_identity import resolve_canonical_user_id
        if not ModerationAccessService().can_view_media(
            resolve_canonical_user_id(user_id), "snapshots", object_path
        ):
            raise HTTPException(status_code=404, detail="Snapshot file not found")
    try:
        signed_url = presigned_get_url(
            "snapshots",
            object_path,
            private=True,
            expires_in=300,
        )
        return RedirectResponse(url=signed_url, status_code=307)
    except Exception as error:
        if is_not_found(error):
            raise HTTPException(status_code=404, detail="Snapshot file not found")
        logger.error("Snapshot file delivery failed for %s: %s", object_path, error)
        raise HTTPException(status_code=500, detail="Failed to load snapshot file")


@router.post("/upload-url")
def generate_upload_url(user_id: str = Depends(get_current_user)):
    """Generate a short-lived S3 PUT URL for a private snapshot image."""
    timestamp = int(datetime.now(timezone.utc).timestamp())
    random_id = uuid.uuid4().hex[:8]
    file_path = f"snapshots/{user_id}/{timestamp}_{random_id}.jpg"

    intent_id = None
    if os.getenv("HT_MODERATION_MEDIA_INTENT_GUARD", "0") == "1":
        from repositories import moderation as moderation_repo
        from canonical_identity import resolve_canonical_user_id
        canonical_user = resolve_canonical_user_id(user_id)
        try:
            intent_id = moderation_repo.issue_presigned_media_intent(
                uploader_user_id=canonical_user, bucket_name="snapshots",
                object_key=file_path, purpose="SNAPSHOT", content_type="image/jpeg",
                ttl_seconds=300,
            )
        except Exception:
            logger.exception("Snapshot upload intent issuance failed")
            raise HTTPException(status_code=503, detail="Upload unavailable")

    try:
        signed_url = presigned_put_url(
            "snapshots",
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
        logger.error("Failed to generate snapshot upload URL: %s", error)
        raise HTTPException(status_code=500, detail="Failed to generate upload URL")

    return {
        "intent_id": intent_id,
        "signed_url": signed_url,
        "path": file_path,
        "public_url": private_asset_api_url("snapshots", file_path),
        "token": None,
    }
