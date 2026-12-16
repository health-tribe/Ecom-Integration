from datetime import datetime, timezone
from enum import Enum
import logging
import os
import anyio
import re
import uuid as uuid_mod
from typing import List, Optional

from fastapi import APIRouter, Depends, File, HTTPException, Query, UploadFile, Request
from fastapi.responses import RedirectResponse
from starlette.concurrency import run_in_threadpool
from healthtribe_cache.stories_discover import discover_stories_page, invalidate_discover_stories
from healthtribe_cache.stories_friends import friends_stories_page, invalidate_friends_for_viewer
from pydantic import BaseModel, Field, field_validator

from auth_deps import get_current_user
from canonical_identity import (
    get_linked_user_ids,
    get_linked_user_ids_map,
    resolve_canonical_user_id,
)
from repositories.profiles import profile_table
from repositories.social_graph import social_graph_table
from repositories.buddy_sharing import buddy_sharing_table
from repositories.community_compat import community_table
from integrations.storage import (
    delete_object,
    extract_object_path,
    is_not_found,
    normalize_private_asset_reference,
    presigned_get_url,
    private_asset_api_url,
    private_object_head,
    put_object_bytes,
    storage_key,
)
from services.discovery_engine import resolve_safe_profile_avatar_url
from services.moderation_media import validate_media_signature, validate_s3_head_metadata

logger = logging.getLogger("healthtribe.stories")

router = APIRouter()

STORY_BUCKET = "story-assets"
MAX_STORY_IMAGES = 5
MAX_MEDIA_BYTES = 100 * 1024 * 1024
MAX_STORY_CAPTION_LENGTH = 50000

def _story_media_url(reference: str) -> str:
    return normalize_private_asset_reference(reference, STORY_BUCKET)


UUID_PATTERN = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
    re.IGNORECASE,
)


def validate_uuid(value: str, field_name: str = "id") -> str:
    if not UUID_PATTERN.match(value):
        raise HTTPException(status_code=422, detail=f"Invalid UUID format for {field_name}: {value}")
    return value


class StoryAudience(str, Enum):
    FRIENDS = "friends"
    DISCOVER = "discover"
    CHALLENGES = "challenges"


class StoryCreate(BaseModel):
    caption: str = Field("", max_length=MAX_STORY_CAPTION_LENGTH)
    audience: StoryAudience
    image_urls: List[str] = Field(min_length=1, max_length=MAX_STORY_IMAGES)
    location: Optional[str] = Field(None, max_length=120)
    challenge_id: Optional[str] = Field(None, max_length=64)
    idempotency_key: Optional[str] = Field(None, max_length=128)
    client_id: Optional[str] = Field(None, max_length=128)

    @field_validator("caption")
    @classmethod
    def caption_clean(cls, value: str) -> str:
        return (value or "").strip()

    @field_validator("image_urls")
    @classmethod
    def image_urls_valid(cls, value: List[str]) -> List[str]:
        cleaned = [item.strip() for item in value if item and item.strip()]
        if not cleaned:
            raise ValueError("At least one image URL is required")
        if len(cleaned) > MAX_STORY_IMAGES:
            raise ValueError(f"Max {MAX_STORY_IMAGES} images allowed")
        for url in cleaned:
            if len(url) > 2000:
                raise ValueError("Image URL is too long")
        return cleaned

    @field_validator("location")
    @classmethod
    def location_clean(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None
        cleaned = value.strip()
        return cleaned or None

    @field_validator("challenge_id")
    @classmethod
    def challenge_id_clean(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None
        cleaned = value.strip()
        if not cleaned:
            return None
        if not UUID_PATTERN.match(cleaned):
            raise ValueError(f"Invalid UUID format for challenge_id: {cleaned}")
        return cleaned

    @field_validator("idempotency_key", "client_id")
    @classmethod
    def idempotency_key_clean(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None
        cleaned = value.strip()
        return cleaned or None


class StoryUpdate(BaseModel):
    caption: str = Field("", max_length=MAX_STORY_CAPTION_LENGTH)

    @field_validator("caption")
    @classmethod
    def caption_clean(cls, value: str) -> str:
        return (value or "").strip()


class StoryUploadDelete(BaseModel):
    url: Optional[str] = None
    media_url: Optional[str] = None


class StoryCommentCreate(BaseModel):
    text: str = Field(min_length=1, max_length=500)

    @field_validator("text")
    @classmethod
    def text_clean(cls, value: str) -> str:
        cleaned = value.strip()
        if not cleaned:
            raise ValueError("Comment cannot be empty")
        return cleaned


def _get_accepted_buddy_ids(user_id: str) -> list:
    canonical_user_id = resolve_canonical_user_id(user_id)
    linked_user_ids = get_linked_user_ids(
        canonical_user_id
    )

    buddy_ids = set()

    try:
        # 1. Mutual buddies
        sent = (
            buddy_sharing_table("buddies")
            .select("buddy_id")
            .in_("user_id", linked_user_ids)
            .eq("status", "ACCEPTED")
            .execute()
        )

        for row in sent.data or []:
            if row.get("buddy_id"):
                buddy_ids.add(str(row["buddy_id"]))

        received = (
            buddy_sharing_table("buddies")
            .select("user_id")
            .in_("buddy_id", linked_user_ids)
            .eq("status", "ACCEPTED")
            .execute()
        )

        for row in received.data or []:
            if row.get("user_id"):
                buddy_ids.add(str(row["user_id"]))

        # 2. Accepted relationships
        following_rels = (
            social_graph_table("user_relationships")
            .select("following_id")
            .in_("follower_id", linked_user_ids)
            .eq("status", "ACCEPTED")
            .execute()
        )

        for row in following_rels.data or []:
            if row.get("following_id"):
                buddy_ids.add(str(row["following_id"]))

        # 3. Legacy accepted-follow rows
        following_legacy = (
            social_graph_table("user_follows")
            .select("following_id")
            .in_("follower_id", linked_user_ids)
            .execute()
        )

        for row in following_legacy.data or []:
            if row.get("following_id"):
                buddy_ids.add(str(row["following_id"]))

    except Exception as exc:
        logger.warning(
            "Failed to load story buddy/following IDs for %s: %s",
            canonical_user_id,
            exc,
        )

    canonical_buddy_ids = {
        resolve_canonical_user_id(item)
        for item in buddy_ids
        if item
    }

    canonical_buddy_ids.discard(canonical_user_id)

    return list(canonical_buddy_ids)


def _profile_map(user_ids: List[str]) -> dict:
    raw_ids = list({
        str(user_id)
        for user_id in user_ids
        if user_id
    })

    if not raw_ids:
        return {}

    canonical_by_raw = {
        raw_id: resolve_canonical_user_id(raw_id)
        for raw_id in raw_ids
    }

    lookup_ids = list({
        *raw_ids,
        *canonical_by_raw.values(),
    })

    try:
        try:
            res = (
                profile_table()
                .select(
                    "id, full_name, avatar_url, "
                    "email, is_private"
                )
                .in_("id", lookup_ids)
                .execute()
            )
        except Exception:
            res = (
                profile_table()
                .select(
                    "id, full_name, avatar_url, email"
                )
                .in_("id", lookup_ids)
                .execute()
            )

        owner_map = get_linked_user_ids_map(lookup_ids)
        by_id = {}
        for row in (res.data or []):
            rid = str(row.get("id") or "")
            if not rid:
                continue
            item = dict(row)
            item["avatar_url"] = resolve_safe_profile_avatar_url(
                item.get("avatar_url"),
                expected_owner_ids=owner_map.get(rid, {rid}),
            )
            by_id[rid] = item

        result = dict(by_id)

        # Allow callers holding a historical alias UUID to
        # transparently receive the surviving canonical profile.
        for raw_id, canonical_id in canonical_by_raw.items():
            result[raw_id] = (
                by_id.get(canonical_id)
                or by_id.get(raw_id)
                or {}
            )

        return result

    except Exception as exc:
        logger.warning(
            "Failed to load story profiles: %s",
            exc,
        )
        return {}


def _comments_for_story_ids(story_ids: List[str], viewer_id: str) -> dict:
    if not story_ids:
        return {}

    try:
        res = community_table("story_comments") \
            .select("id, story_id, user_id, text, created_at") \
            .in_("story_id", story_ids) \
            .order("created_at", desc=False).execute()
    except Exception as exc:
        logger.warning("Failed to load story comments: %s", exc)
        return {}

    comments = res.data or []
    counts: dict[str, int] = {}
    liked: set[str] = set()
    if comments:
        try:
            canonical = resolve_canonical_user_id(viewer_id)
            linked = {canonical, *get_linked_user_ids(canonical)}
            comment_ids = [str(row["id"]) for row in comments]
            reactions = (
                community_table("story_comment_likes")
                .select("comment_id, user_id")
                .in_("comment_id", comment_ids)
                .execute()
            )
            for reaction in reactions.data or []:
                comment_id = str(reaction["comment_id"])
                counts[comment_id] = counts.get(comment_id, 0) + 1
                if str(reaction["user_id"]) in linked:
                    liked.add(comment_id)
        except Exception as exc:
            logger.warning("Failed to load story comment likes: %s", exc)
    profiles = _profile_map([str(row.get("user_id")) for row in comments if row.get("user_id")])
    grouped: dict = {}
    for row in comments:
        author = profiles.get(str(row.get("user_id")), {})
        item = {
            "id": str(row.get("id")),
            "authorName": author.get("full_name") or author.get("email") or "Tribe Member",
            "authorAvatar": author.get("avatar_url"),
            "text": row.get("text") or "",
            "createdAt": row.get("created_at"),
        }
        item['likesCount'] = counts.get(item['id'], 0)
        item['isLiked'] = item['id'] in liked
        grouped.setdefault(str(row.get("story_id")), []).append(item)
    return grouped


def _reaction_sets(
    story_ids: List[str],
    user_id: str,
) -> tuple[set, set]:
    if not story_ids:
        return set(), set()

    canonical_user_id = resolve_canonical_user_id(
        user_id
    )
    linked_user_ids = get_linked_user_ids(
        canonical_user_id
    )

    liked = set()
    fired = set()

    try:
        likes = (
            community_table("story_likes")
            .select("story_id")
            .in_("user_id", linked_user_ids)
            .in_("story_id", story_ids)
            .execute()
        )

        liked = {
            str(row.get("story_id"))
            for row in (likes.data or [])
            if row.get("story_id")
        }

    except Exception as exc:
        logger.warning(
            "Failed to load story likes for %s: %s",
            canonical_user_id,
            exc,
        )

    try:
        fires = (
            community_table("story_fires")
            .select("story_id")
            .in_("user_id", linked_user_ids)
            .in_("story_id", story_ids)
            .execute()
        )

        fired = {
            str(row.get("story_id"))
            for row in (fires.data or [])
            if row.get("story_id")
        }

    except Exception as exc:
        logger.warning(
            "Failed to load story fires for %s: %s",
            canonical_user_id,
            exc,
        )

    return liked, fired


def _serialize_story(
    row: dict,
    profiles: dict,
    comments_by_story: dict,
    liked_ids: set,
    fired_ids: set,
) -> dict:
    story_id = str(row.get("id"))
    author = profiles.get(str(row.get("user_id")), {})
    image_urls = row.get("image_urls") or []
    if not isinstance(image_urls, list):
        image_urls = []

    return {
        "id": story_id,
        "authorName": author.get("full_name") or author.get("email") or "Tribe Member",
        "authorAvatar": author.get("avatar_url"),
        "imageUrls": [
            _story_media_url(item)
            for item in image_urls
            if item and str(item).strip()
        ],
        "caption": row.get("caption") or "",
        "createdAt": row.get("created_at"),
        "likesCount": row.get("likes_count") or 0,
        "isLiked": story_id in liked_ids,
        "comments": comments_by_story.get(story_id, []),
        "audience": row.get("audience") or "discover",
        "location": row.get("location"),
        "fireCount": row.get("fire_count") or 0,
        "isFired": story_id in fired_ids,
        "userId": resolve_canonical_user_id(
            str(row.get("user_id"))
        ),
        "commentsDisabled": bool(row.get("comments_disabled", False)),
        "isLikesHidden": bool(row.get("hide_likes", False)),
        "isAuthorPrivate": bool(author.get("is_private", False)),
        "challengeId": row.get("challenge_id"),
    }




# Shared read-time moderation gate; full audience checks remain route-specific.
def _moderation_filter_feed_rows(rows, viewer_id, target_type):
    from services.moderation_access import ModerationAccessService
    service = ModerationAccessService()
    checked = []
    for item in rows:
        content_id = str(item.get("id") or "")
        if not content_id:
            continue
        if service.can_view_content(viewer_id, target_type, content_id):
            checked.append(item)
    return checked

def _serialize_rows(rows: List[dict], user_id: str) -> List[dict]:
    if os.getenv("HT_MODERATION_MUTE_FEED_GUARD", "0") == "1":
        from repositories.moderation import get_muted_candidate_ids
        viewer = resolve_canonical_user_id(user_id)
        authors = [str(row["user_id"]) for row in rows if row.get("user_id")]
        muted = get_muted_candidate_ids(viewer, authors)
        rows = [row for row in rows if str(row.get("user_id")) not in muted]
    if os.getenv("HT_MODERATION_CONTENT_READ_GUARD", "0") == "1":
        rows = _moderation_filter_feed_rows(rows, resolve_canonical_user_id(user_id), "STORY")
    story_ids = [str(row.get("id")) for row in rows if row.get("id")]
    user_ids = [str(row.get("user_id")) for row in rows if row.get("user_id")]
    profiles = _profile_map(user_ids)
    comments = _comments_for_story_ids(story_ids, user_id)
    liked, fired = _reaction_sets(story_ids, user_id)
    return [_serialize_story(row, profiles, comments, liked, fired) for row in rows]


def _is_story_expired(story: dict, now: Optional[datetime] = None) -> bool:
    expires_raw = story.get("expires_at")
    if not expires_raw:
        return False
    try:
        exp_dt = (
            expires_raw
            if isinstance(expires_raw, datetime)
            else datetime.fromisoformat(str(expires_raw).replace("Z", "+00:00"))
        )
        if exp_dt.tzinfo is None:
            exp_dt = exp_dt.replace(tzinfo=timezone.utc)
        return exp_dt <= (now or datetime.now(timezone.utc))
    except Exception as exc:
        logger.warning("Failed to parse story expires_at (%s): %s", expires_raw, exc)
        return True


def _load_story_for_view(
    story_id: str,
    user_id: str,
) -> dict:
    validate_uuid(story_id, "story_id")

    res = (
        community_table("stories")
        .select("*")
        .eq("id", story_id)
        .is_("deleted_at", "null")
        .limit(1)
        .execute()
    )

    if not res.data:
        raise HTTPException(
            status_code=404,
            detail="Story not found",
        )

    story = res.data[0]
    if _is_story_expired(story):
        raise HTTPException(
            status_code=404,
            detail="Story not found",
        )

    raw_owner_id = str(
        story.get("user_id")
    )

    canonical_viewer_id = resolve_canonical_user_id(
        user_id
    )
    canonical_owner_id = resolve_canonical_user_id(
        raw_owner_id
    )

    viewer_ids = get_linked_user_ids(
        canonical_viewer_id
    )
    owner_ids = get_linked_user_ids(
        canonical_owner_id
    )

    audience = story.get("audience")

    if canonical_owner_id != canonical_viewer_id:
        # Friends-only audience.
        if audience == StoryAudience.FRIENDS.value:
            accepted_ids = set(
                _get_accepted_buddy_ids(
                    canonical_viewer_id
                )
            )

            if canonical_owner_id not in accepted_ids:
                raise HTTPException(
                    status_code=403,
                    detail="You cannot access this story",
                )

        # Account privacy restriction.
        try:
            p_res = (
                profile_table()
                .select("is_private")
                .eq("id", canonical_owner_id)
                .limit(1)
                .execute()
            )

            is_private = (
                not p_res.data
                or p_res.data[0].get("is_private") is not False
            )
            if is_private:
                rel_res = (
                    social_graph_table(
                        "user_relationships"
                    )
                    .select("status")
                    .in_("follower_id", viewer_ids)
                    .in_("following_id", owner_ids)
                    .eq("status", "ACCEPTED")
                    .limit(1)
                    .execute()
                )

                accepted = bool(rel_res.data)

                if not accepted:
                    legacy_res = (
                        social_graph_table(
                            "user_follows"
                        )
                        .select("follower_id")
                        .in_("follower_id", viewer_ids)
                        .in_("following_id", owner_ids)
                        .limit(1)
                        .execute()
                    )

                    accepted = bool(
                        legacy_res.data
                    )

                if not accepted:
                    raise HTTPException(
                        status_code=403,
                        detail=(
                            "This account is private. "
                            "Follow this account to see "
                            "and comment on their stories."
                        ),
                    )

        except HTTPException:
            raise

        except Exception as e:
            logger.warning("Private story access check error: %s", e)
            raise HTTPException(status_code=503, detail="Story visibility temporarily unavailable") from e

    if os.getenv("HT_MODERATION_CONTENT_READ_GUARD", "0") == "1":
        from services.moderation_access import ModerationAccessService
        if not ModerationAccessService().can_view_content(canonical_viewer_id, "STORY", story_id):
            raise HTTPException(status_code=404, detail="Story not found")
    return story


async def _upload_image(file: UploadFile, user_id: str) -> str:
    if not file.filename:
        raise HTTPException(status_code=400, detail="No file provided")

    content_type = file.content_type or "application/octet-stream"
    allowed = {
        "image/jpeg": "jpg",
        "image/png": "png",
        "image/webp": "webp",
        "image/gif": "gif",
        "video/mp4": "mp4",
        "video/quicktime": "mov",
        "video/webm": "webm",
    }
    ext_from_name = file.filename.rsplit(".", 1)[-1].lower() if "." in file.filename else ""
    ext_to_type = {
        "jpg": "image/jpeg",
        "jpeg": "image/jpeg",
        "png": "image/png",
        "webp": "image/webp",
        "gif": "image/gif",
        "mp4": "video/mp4",
        "mov": "video/quicktime",
        "webm": "video/webm",
    }
    if content_type not in allowed and content_type == "application/octet-stream":
        content_type = ext_to_type.get(ext_from_name, content_type)

    if content_type not in allowed:
        raise HTTPException(status_code=400, detail=f"File type '{content_type}' not allowed")

    contents = await file.read()
    if not contents:
        raise HTTPException(status_code=400, detail="Empty file")
    if len(contents) > MAX_MEDIA_BYTES:
        raise HTTPException(status_code=400, detail="File too large (max 100MB)")
    signature_ok, signature_error = validate_media_signature(contents, content_type)
    if not signature_ok:
        raise HTTPException(status_code=400, detail=signature_error)

    ext = allowed[content_type]
    now = datetime.now(timezone.utc)
    object_path = f"{user_id}/{now.strftime('%Y/%m/%d')}/{uuid_mod.uuid4().hex}.{ext}"

    try:
        from repositories import moderation as moderation_repo
        intent_id = moderation_repo.issue_presigned_media_intent(
            uploader_user_id=user_id, bucket_name=STORY_BUCKET,
            object_key=object_path, purpose="STORY", content_type=content_type,
            expected_byte_size=len(contents),
        )
        put_object_bytes(STORY_BUCKET, object_path, contents, content_type, private=True)
        head = private_object_head(STORY_BUCKET, object_path)
        valid, reason = validate_s3_head_metadata(
            head, expected_type=content_type, max_bytes=MAX_MEDIA_BYTES,
        )
        if not valid or int(head.get("ContentLength", -1)) != len(contents):
            moderation_repo.revoke_presigned_media_intent(intent_id, user_id)
            raise HTTPException(status_code=400, detail=reason or "Uploaded object verification failed")
        if not moderation_repo.mark_presigned_media_uploaded(
            bucket_name=STORY_BUCKET, object_key=object_path,
            uploader_user_id=user_id, expected_purpose="STORY",
            s3_content_type=content_type, s3_byte_size=len(contents),
        ):
            moderation_repo.revoke_presigned_media_intent(intent_id, user_id)
            raise HTTPException(status_code=409, detail="Upload verification conflict")
    except Exception as error:
        if isinstance(error, HTTPException):
            raise
        logger.error("Story media upload failed: %s", error)
        raise HTTPException(status_code=500, detail="Media upload failed. Please try again.")

    return private_asset_api_url(STORY_BUCKET, object_path)


def _refresh_reaction_count(table: str, story_id: str, column: str) -> int:
    res = community_table(table).select("story_id", count="exact").eq("story_id", story_id).execute()
    count = res.count or 0
    community_table("stories").update({column: count}).eq("id", story_id).execute()
    return count


@router.get("/assets/file/{object_path:path}")
def get_story_asset(
    object_path: str,
    user_id: str = Depends(get_current_user),
):
    """Mandatory authenticated & viewer-authorized delivery for private story media."""
    from repositories import moderation as moderation_repo
    from services.moderation_access import ModerationAccessService

    canonical_viewer_id = resolve_canonical_user_id(user_id)
    story_id = moderation_repo.get_attached_story_for_object(STORY_BUCKET, object_path)
    if story_id is None:
        raise HTTPException(status_code=404, detail="Story asset not found")

    story = _load_story_for_view(story_id, canonical_viewer_id)
    if _is_story_expired(story):
        raise HTTPException(status_code=404, detail="Story asset not found")

    referenced_keys = {
        extract_object_path(reference, STORY_BUCKET)
        for reference in (story.get("image_urls") or [])
        if isinstance(reference, str)
    }
    if object_path not in referenced_keys:
        raise HTTPException(status_code=404, detail="Story asset not found")
    if not ModerationAccessService().can_view_content(
        canonical_viewer_id, "STORY", story_id
    ):
        raise HTTPException(status_code=404, detail="Story asset not found")
    try:
        signed_url = presigned_get_url(
            STORY_BUCKET,
            object_path,
            private=True,
            expires_in=300,
        )
    except Exception as error:
        if is_not_found(error):
            raise HTTPException(status_code=404, detail="Story asset not found")
        logger.error("Story asset delivery failed for %s: %s", object_path, error)
        raise HTTPException(status_code=500, detail="Failed to load story asset")
    return RedirectResponse(url=signed_url, status_code=302)


@router.post("/upload", status_code=201)
async def upload_story_image(
    file: UploadFile = File(...),
    user_id: str = Depends(get_current_user),
):
    canonical_user_id = resolve_canonical_user_id(
        user_id
    )

    url = await _upload_image(
        file,
        canonical_user_id,
    )
    return {"url": url, "image_url": url, "filename": file.filename}


@router.delete("/upload")
def delete_story_upload(
    body: Optional[StoryUploadDelete] = None,
    url: Optional[str] = Query(None),
    media_url: Optional[str] = Query(None),
    user_id: str = Depends(get_current_user),
):
    from repositories import moderation as moderation_repo

    raw_url = (
        (body.url if body else None)
        or (body.media_url if body else None)
        or url
        or media_url
        or ""
    ).strip()
    if not raw_url:
        raise HTTPException(status_code=422, detail="Media URL is required")

    obj_key = extract_object_path(raw_url, STORY_BUCKET)
    if (
        not obj_key
        or ".." in obj_key
        or "\\" in obj_key
        or "/" not in obj_key
    ):
        raise HTTPException(status_code=422, detail="Invalid story media reference")

    canonical_user_id = resolve_canonical_user_id(user_id)
    allowed_owners = {
        o.lower() for o in (set(get_linked_user_ids(canonical_user_id)) | {canonical_user_id})
    }
    if obj_key.split("/", 1)[0].lower() not in allowed_owners:
        raise HTTPException(status_code=403, detail="You cannot delete this uploaded asset")

    intent = moderation_repo.get_upload_intent_by_key(STORY_BUCKET, obj_key)
    if intent:
        intent_owner = str(intent.get("uploader_user_id") or "").lower()
        if intent_owner and intent_owner not in allowed_owners:
            raise HTTPException(status_code=403, detail="You cannot delete this uploaded asset")
        if intent.get("status") == "ATTACHED" or intent.get("attached_target_id") is not None:
            raise HTTPException(status_code=409, detail="Cannot delete media attached to a published story")

    if moderation_repo.get_attached_story_for_object(STORY_BUCKET, obj_key) is not None:
        raise HTTPException(status_code=409, detail="Cannot delete media attached to a published story")

    linked_ids = list(set(get_linked_user_ids(canonical_user_id)) | {canonical_user_id})
    existing_stories = (
        community_table("stories")
        .select("id,image_urls")
        .in_("user_id", linked_ids)
        .is_("deleted_at", "null")
        .execute()
        .data
        or []
    )
    for story in existing_stories:
        for ref in (story.get("image_urls") or []):
            if isinstance(ref, str) and extract_object_path(ref, STORY_BUCKET) == obj_key:
                raise HTTPException(status_code=409, detail="Cannot delete media attached to a published story")

    try:
        delete_object(STORY_BUCKET, obj_key, private=True)
    except Exception as exc:
        if not is_not_found(exc):
            logger.warning("Story upload cleanup failed for %s: %s", obj_key, exc)
            raise HTTPException(status_code=500, detail="Failed to delete uploaded media") from exc

    return {"status": "deleted", "object_key": obj_key}


@router.post("/", status_code=201)
def create_story(body: StoryCreate, request: Request, user_id: str = Depends(get_current_user)):
    canonical_user_id = resolve_canonical_user_id(
        user_id
    )
    idempotency_key = (
        body.idempotency_key
        or body.client_id
        or (request.headers.get("Idempotency-Key") or "").strip()
        or None
    )

    def _find_existing_by_idempotency_key() -> Optional[dict]:
        if not idempotency_key:
            return None
        existing = (
            community_table("stories")
            .select("*")
            .eq("user_id", canonical_user_id)
            .eq("idempotency_key", idempotency_key)
            .is_("deleted_at", "null")
            .limit(1)
            .execute()
        )
        if existing.data:
            return existing.data[0]
        return None

    existing_story = _find_existing_by_idempotency_key()
    if existing_story is not None:
        return _serialize_rows([existing_story], canonical_user_id)[0]

    if body.challenge_id:
        from repositories.challenges import challenge_table

        challenge_res = (
            challenge_table("challenges")
            .select("id")
            .eq("id", body.challenge_id)
            .limit(1)
            .execute()
        )
        if not challenge_res.data:
            raise HTTPException(status_code=404, detail="Challenge not found")
        linked_ids = list(set(get_linked_user_ids(canonical_user_id)) | {canonical_user_id})
        participant_res = (
            challenge_table("challenge_participants")
            .select("id")
            .eq("challenge_id", body.challenge_id)
            .in_("user_id", linked_ids)
            .limit(1)
            .execute()
        )
        if not participant_res.data:
            raise HTTPException(
                status_code=403,
                detail="You must join this challenge before posting a story to it",
            )

    if os.getenv("HT_MODERATION_SOCIAL_WRITE_GUARD", "0") == "1":
        from services.moderation_policy import ModerationPolicyService
        allowed, restriction = ModerationPolicyService().check_can_publish(canonical_user_id, "STORY")
        if not allowed:
            raise HTTPException(status_code=403, detail=f"Social publishing restricted: {restriction}")

    if os.getenv("HT_MODERATION_STORY_MEDIA_WRITE_GUARD", "0") == "1":
        from repositories.profiles import _get_connection
        from services.moderation_atomic_social_media import (
            PublicationConflict, publish_story_with_media,
        )
        object_keys = [extract_object_path(url, STORY_BUCKET) for url in body.image_urls]
        if (any(not key or key.startswith("../") or "/../" in key for key in object_keys)
                or len(set(object_keys)) != len(object_keys)):
            raise HTTPException(status_code=422, detail="Story media must be unique uploaded assets")
        try:
            story_id = publish_story_with_media(
                connection_factory=_get_connection, user_id=canonical_user_id,
                bucket_name=STORY_BUCKET, object_keys=object_keys,
                caption=body.caption, audience=body.audience.value, location=body.location,
                challenge_id=body.challenge_id, idempotency_key=idempotency_key,
            )
            res = community_table("stories").select("*").eq("id", story_id).limit(1).execute()
        except PublicationConflict as error:
            existing_story = _find_existing_by_idempotency_key()
            if existing_story is not None:
                return _serialize_rows([existing_story], canonical_user_id)[0]
            raise HTTPException(status_code=409, detail=str(error)) from error
        except Exception as error:
            existing_story = _find_existing_by_idempotency_key()
            if existing_story is not None:
                return _serialize_rows([existing_story], canonical_user_id)[0]
            logger.exception("Atomic Story publish failed")
            raise HTTPException(status_code=500, detail="Failed to create story") from error
    else:
        allowed_owners = set(get_linked_user_ids(canonical_user_id)) | {canonical_user_id}
        portable_keys: list[str] = []
        for raw_url in body.image_urls:
            obj_key = extract_object_path(raw_url, STORY_BUCKET)
            if (
                not obj_key
                or ".." in obj_key
                or "\\" in obj_key
                or "/" not in obj_key
                or obj_key.split("/", 1)[0].lower() not in {o.lower() for o in allowed_owners}
            ):
                raise HTTPException(status_code=422, detail="Invalid or unauthorized story media reference")
            portable_keys.append(storage_key(STORY_BUCKET, obj_key))
        data = {
            "user_id": canonical_user_id,
            "caption": body.caption,
            "audience": body.audience.value,
            "image_urls": portable_keys,
            "location": body.location,
            "likes_count": 0,
            "fire_count": 0,
            "comments_count": 0,
        }
        if body.challenge_id is not None:
            data["challenge_id"] = body.challenge_id
        if idempotency_key is not None:
            data["idempotency_key"] = idempotency_key
        try:
            res = community_table("stories").insert(data).execute()
        except Exception as insert_exc:
            existing_story = _find_existing_by_idempotency_key()
            if existing_story is not None:
                return _serialize_rows([existing_story], canonical_user_id)[0]
            raise insert_exc
        if res.data:
            from repositories import moderation as moderation_repo
            sid = str(res.data[0]["id"])
            for raw_url in portable_keys:
                obj_key = extract_object_path(raw_url, STORY_BUCKET)
                if not obj_key:
                    continue
                intent = moderation_repo.get_upload_intent_by_key(STORY_BUCKET, obj_key)
                if (
                    intent
                    and intent.get("status") == "UPLOADED"
                    and str(intent.get("uploader_user_id")) == canonical_user_id
                ):
                    moderation_repo.attach_verified_media(
                        bucket_name=STORY_BUCKET,
                        object_key=obj_key,
                        uploader_user_id=canonical_user_id,
                        expected_purpose="STORY",
                        target_type="STORY",
                        target_id=sid,
                        s3_content_type=str(intent.get("content_type") or "image/jpeg"),
                        s3_byte_size=int(intent.get("expected_byte_size") or 1),
                    )
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to create story")
    try:
        from services.activity_adapters import reconcile_story_challenges
        reconcile_story_challenges(
            user_id=canonical_user_id,
            story_id=str(res.data[0]["id"]),
            challenge_id=body.challenge_id,
        )
    except Exception as rec_exc:
        logger.warning("Story challenge reconciliation failed for %s: %s", res.data[0]["id"], rec_exc)
    cache = getattr(request.app.state, "ht_cache", None)
    if body.audience == StoryAudience.DISCOVER:
        anyio.from_thread.run(invalidate_discover_stories, cache)
        anyio.from_thread.run(invalidate_friends_for_viewer, cache, canonical_user_id)
    elif body.audience == StoryAudience.FRIENDS:
        # Author's feed immediate; other viewers have a bounded 15s freshness TTL.
        anyio.from_thread.run(invalidate_friends_for_viewer, cache, canonical_user_id)
    return _serialize_rows(
        [res.data[0]],
        canonical_user_id,
    )[0]



@router.get("/user/{target_user_id}")
def get_user_stories(
    target_user_id: str,
    user_id: str = Depends(get_current_user),
):
    """
    Return visible stories for one profile.

    Private profiles are visible only to the profile owner or
    an accepted follower.
    """
    validate_uuid(target_user_id, "target_user_id")

    canonical_viewer_id = resolve_canonical_user_id(user_id)
    target_user_id = resolve_canonical_user_id(target_user_id)

    viewer_user_ids = get_linked_user_ids(canonical_viewer_id)
    target_user_ids = get_linked_user_ids(target_user_id)

    is_owner = canonical_viewer_id == target_user_id

    # Enforce profile privacy server-side.
    if not is_owner:
        profile_res = (
            profile_table()
            .select("id, is_private")
            .eq("id", target_user_id)
            .limit(1)
            .execute()
        )

        if not profile_res.data:
            raise HTTPException(
                status_code=404,
                detail="User not found",
            )

        is_private = profile_res.data[0].get("is_private") is not False

        if is_private:
            allowed = False

            try:
                rel = (
                    social_graph_table("user_relationships")
                    .select("status")
                    .in_("follower_id", viewer_user_ids)
                    .in_("following_id", target_user_ids)
                    .limit(1)
                    .execute()
                )

                allowed = bool(
                    rel.data
                    and str(rel.data[0].get("status", "")).upper()
                    == "ACCEPTED"
                )
            except Exception as exc:
                logger.warning(
                    "User story relationship lookup failed: %s",
                    exc,
                )

            # Legacy relationship compatibility.
            if not allowed:
                try:
                    legacy = (
                        social_graph_table("user_follows")
                        .select("follower_id")
                        .in_("follower_id", viewer_user_ids)
                        .in_("following_id", target_user_ids)
                        .limit(1)
                        .execute()
                    )
                    allowed = bool(legacy.data)
                except Exception as exc:
                    logger.warning(
                        "User story legacy-follow lookup failed: %s",
                        exc,
                    )

            if not allowed:
                raise HTTPException(
                    status_code=403,
                    detail=(
                        "This account is private. Follow this account "
                        "to see their stories."
                    ),
                )

    res = (
        community_table("stories")
        .select("*")
        .in_("user_id", target_user_ids)
        .is_("deleted_at", "null")
        .order("created_at", desc=True)
        .execute()
    )

    rows = res.data or []
    now = datetime.now(timezone.utc)
    rows = [row for row in rows if not _is_story_expired(row, now)]

    # Profile visibility and story audience are separate rules.
    # FRIENDS stories remain visible only to accepted buddies.
    if not is_owner:
        accepted_buddies = set(
            _get_accepted_buddy_ids(canonical_viewer_id)
        )

        if target_user_id not in accepted_buddies:
            rows = [
                row
                for row in rows
                if row.get("audience")
                != StoryAudience.FRIENDS.value
            ]

    return _serialize_rows(rows, user_id)


def _friends_allowed_user_ids(viewer: str) -> set[str]:
    """Authoritative relationship query; do not read Valkey for access control."""
    viewer_id = resolve_canonical_user_id(viewer)
    ids = {viewer_id, *_get_accepted_buddy_ids(viewer_id)}
    allowed = set()
    for uid in ids:
        allowed.update(map(str, get_linked_user_ids(uid)))
    return allowed


def _friends_filter_visible_rows(
    rows: list[dict],
    viewer: str,
    now: Optional[datetime] = None,
) -> list[dict]:
    if not rows:
        return []
    current_time = now or datetime.now(timezone.utc)
    non_expired = [row for row in rows if not _is_story_expired(row, current_time)]
    discover_rows = [
        row for row in non_expired
        if row.get("audience") == StoryAudience.DISCOVER.value
    ]
    public_rows = _discover_visible_rows(discover_rows, viewer)
    accepted_public_ids = {str(row["id"]) for row in public_rows}
    visible = []
    for row in non_expired:
        audience = row.get("audience")
        if audience == StoryAudience.FRIENDS.value:
            visible.append(row)
        elif (
            audience == StoryAudience.DISCOVER.value
            and str(row.get("id")) in accepted_public_ids
        ):
            visible.append(row)
    return visible


def _friends_raw_candidates(viewer: str, count: int) -> list[dict]:
    allowed = _friends_allowed_user_ids(viewer)
    if not allowed:
        return []
    visible: list[dict] = []
    offset = 0
    batch_size = max(count, 50)
    now = datetime.now(timezone.utc)
    while len(visible) < count:
        rows = (
            community_table("stories")
            .select("*")
            .in_(
                "audience",
                [StoryAudience.FRIENDS.value, StoryAudience.DISCOVER.value],
            )
            .in_("user_id", list(allowed))
            .is_("deleted_at", "null")
            .order("created_at", desc=True)
            .range(offset, offset + batch_size - 1)
            .execute()
            .data
            or []
        )
        if not rows:
            break
        visible.extend(_friends_filter_visible_rows(rows, viewer, now=now))
        offset += len(rows)
        if len(rows) < batch_size:
            break
    return visible[:count]


def _friends_hydrate(ids: list[str]) -> list[dict]:
    if not ids:
        return []
    res = (
        community_table("stories")
        .select("*")
        .in_(
            "audience",
            [StoryAudience.FRIENDS.value, StoryAudience.DISCOVER.value],
        )
        .is_("deleted_at", "null")
        .in_("id", ids)
        .execute()
    )
    indexed = {str(s["id"]): s for s in res.data or []}
    return [indexed[sid] for sid in ids if sid in indexed]


def get_friends_stories(
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=50),
    user_id: str = Depends(get_current_user),
):
    """Friends feed: approved relationships plus eligible public stories.

    FRIENDS-audience content requires an accepted relationship.
    DISCOVER-audience content additionally requires a public author,
    except when the viewer is the author.
    """
    viewer = resolve_canonical_user_id(user_id)
    allowed_ids = _friends_allowed_user_ids(viewer)

    if not allowed_ids:
        return []

    requested_end = page * limit
    visible = []
    offset = 0
    batch_size = 100
    now = datetime.now(timezone.utc)

    while len(visible) < requested_end:
        rows = (
            community_table("stories")
            .select("*")
            .in_(
                "audience",
                [
                    StoryAudience.FRIENDS.value,
                    StoryAudience.DISCOVER.value,
                ],
            )
            .in_("user_id", list(allowed_ids))
            .is_("deleted_at", "null")
            .order("created_at", desc=True)
            .range(offset, offset + batch_size - 1)
            .execute()
            .data or []
        )

        if not rows:
            break

        visible.extend(_friends_filter_visible_rows(rows, viewer, now=now))

        offset += len(rows)

        if len(rows) < batch_size:
            break

    start = (page - 1) * limit
    return _serialize_rows(
        visible[start:requested_end],
        user_id,
    )


@router.get("/friends")
async def get_friends_stories_cached(
    request: Request,
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=50),
    user_id: str = Depends(get_current_user),
):
    cache = getattr(request.app.state, "ht_cache", None)
    return await friends_stories_page(
        cache,
        viewer=resolve_canonical_user_id(user_id),
        page=page,
        limit=limit,
        canonical=get_friends_stories,
        raw_candidates=_friends_raw_candidates,
        hydrate=_friends_hydrate,
        authorized=_friends_allowed_user_ids,
        visible=_friends_filter_visible_rows,
        serialize=_serialize_rows,
    )


@router.get("/challenges")
def get_challenges_stories(
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=50),
    user_id: str = Depends(get_current_user),
):
    requested_end = page * limit
    visible = []
    offset = 0
    batch_size = 100
    while len(visible) < requested_end:
        batch = (
            community_table("stories")
            .select("*")
            .eq("audience", StoryAudience.CHALLENGES.value)
            .is_("deleted_at", "null")
            .order("created_at", desc=True)
            .range(offset, offset + batch_size - 1)
            .execute()
            .data
            or []
        )
        if not batch:
            break
        visible.extend(_discover_visible_rows(batch, user_id))
        offset += len(batch)
        if len(batch) < batch_size:
            break
    return _serialize_rows(visible[(page - 1) * limit:requested_end], user_id)


def _discover_raw_batch(start: int, count: int) -> list[dict]:
    # The DB is the source of truth; no payload or access decision is cached.
    res = community_table("stories").select("*") \
        .eq("audience", StoryAudience.DISCOVER.value) \
        .is_("deleted_at", "null") \
        .order("created_at", desc=True) \
        .range(start, start + count - 1).execute()
    return res.data or []


def _discover_hydrate(ids: list[str]) -> list[dict]:
    if not ids:
        return []
    res = community_table("stories").select("*") \
        .eq("audience", StoryAudience.DISCOVER.value) \
        .is_("deleted_at", "null") \
        .in_("id", ids).execute()
    indexed = {str(row["id"]): row for row in res.data or []}
    return [indexed[story_id] for story_id in ids if story_id in indexed]


def _discover_visible_rows(rows: list[dict], user_id: str) -> list[dict]:
    """Fail-closed author privacy and expiry filtering. Never consult Valkey for authorization."""
    if not rows:
        return []
    now = datetime.now(timezone.utc)
    non_expired = [row for row in rows if not _is_story_expired(row, now)]
    if not non_expired:
        return []
    viewer = resolve_canonical_user_id(user_id)
    raw_ids = {str(row.get("user_id")) for row in non_expired if row.get("user_id")}
    canonical = {rid: resolve_canonical_user_id(rid) for rid in raw_ids}
    lookup_ids = list(set(raw_ids) | set(canonical.values()))
    try:
        profile_rows = profile_table().select("id,is_private").in_("id", lookup_ids).execute().data or []
    except Exception as exc:
        logger.error("Discover privacy lookup unavailable (%s)", type(exc).__name__)
        raise HTTPException(status_code=503, detail="Story visibility temporarily unavailable") from exc
    profiles = {str(row["id"]): row for row in profile_rows if row.get("id")}
    visible = []
    for row in non_expired:
        raw_id = str(row.get("user_id") or "")
        owner = canonical.get(raw_id)
        if not owner:
            continue
        if owner == viewer:
            visible.append(row)
            continue
        profile = profiles.get(owner) or profiles.get(raw_id)
        # Missing profile or missing is_private cannot be presumed public.
        if profile is not None and profile.get("is_private") is False:
            visible.append(row)
    return visible


def _discover_canonical_page(*, user_id: str, page: int, limit: int) -> list[dict]:
    """Filter before pagination, including beyond private-author rows."""
    requested_end = page * limit
    visible = []
    offset = 0
    batch_size = 100
    while len(visible) < requested_end:
        batch = _discover_raw_batch(offset, batch_size)
        if not batch:
            break
        visible.extend(_discover_visible_rows(batch, user_id))
        offset += len(batch)
        if len(batch) < batch_size:
            break
    return _serialize_rows(visible[(page - 1) * limit:requested_end], user_id)


@router.get("/discover")
async def get_discover_stories(
    request: Request,
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=50),
    user_id: str = Depends(get_current_user),
):
    cache = getattr(request.app.state, "ht_cache", None)
    return await discover_stories_page(
        cache, user_id=user_id, page=page, limit=limit,
        list_raw=_discover_raw_batch, hydrate=_discover_hydrate,
        visible=_discover_visible_rows, serialize=_serialize_rows,
        canonical=_discover_canonical_page,
    )



@router.get("/")
async def get_stories(
    request: Request,
    audience: StoryAudience = Query(...),
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=50),
    user_id: str = Depends(get_current_user),
):
    if audience == StoryAudience.FRIENDS:
        return await get_friends_stories_cached(request=request, page=page, limit=limit, user_id=user_id)
    elif audience == StoryAudience.CHALLENGES:
        return await run_in_threadpool(get_challenges_stories, page=page, limit=limit, user_id=user_id)
    return await get_discover_stories(request=request, page=page, limit=limit, user_id=user_id)


def _moderation_check_story_interaction(user_id: str, interaction: str) -> None:
    """Staged DB-backed interaction enforcement; disabled until v5 rollout."""
    if os.getenv("HT_MODERATION_SOCIAL_INTERACTION_GUARD", "0") != "1":
        return
    from moderation_schemas.moderation import InteractionKind
    from services.moderation_policy import ModerationPolicyService
    allowed, reason = ModerationPolicyService().check_can_interact(
        user_id, InteractionKind(interaction)
    )
    if not allowed:
        raise HTTPException(status_code=403, detail=f"Social interaction restricted: {reason}")


@router.post("/{story_id}/like")
def toggle_like(
    story_id: str,
    user_id: str = Depends(get_current_user),
):
    canonical_user_id = resolve_canonical_user_id(
        user_id
    )
    _moderation_check_story_interaction(canonical_user_id, "LIKE")
    linked_user_ids = get_linked_user_ids(
        canonical_user_id
    )

    _load_story_for_view(
        story_id,
        canonical_user_id,
    )

    existing = (
        community_table("story_likes")
        .select("story_id")
        .eq("story_id", story_id)
        .in_("user_id", linked_user_ids)
        .execute()
    )

    is_liked = False

    if existing.data:
        (
            community_table("story_likes")
            .delete()
            .eq("story_id", story_id)
            .in_("user_id", linked_user_ids)
            .execute()
        )

    else:
        community_table("story_likes").insert({
            "story_id": story_id,
            "user_id": canonical_user_id,
        }).execute()

        is_liked = True

    count = _refresh_reaction_count(
        "story_likes",
        story_id,
        "likes_count",
    )

    return {
        "story_id": story_id,
        "isLiked": is_liked,
        "likesCount": count,
    }


@router.post("/{story_id}/fire")
def toggle_fire(
    story_id: str,
    user_id: str = Depends(get_current_user),
):
    canonical_user_id = resolve_canonical_user_id(
        user_id
    )
    _moderation_check_story_interaction(canonical_user_id, "FIRE")
    linked_user_ids = get_linked_user_ids(
        canonical_user_id
    )

    _load_story_for_view(
        story_id,
        canonical_user_id,
    )

    existing = (
        community_table("story_fires")
        .select("story_id")
        .eq("story_id", story_id)
        .in_("user_id", linked_user_ids)
        .execute()
    )

    is_fired = False

    if existing.data:
        (
            community_table("story_fires")
            .delete()
            .eq("story_id", story_id)
            .in_("user_id", linked_user_ids)
            .execute()
        )

    else:
        community_table("story_fires").insert({
            "story_id": story_id,
            "user_id": canonical_user_id,
        }).execute()

        is_fired = True

    count = _refresh_reaction_count(
        "story_fires",
        story_id,
        "fire_count",
    )

    return {
        "story_id": story_id,
        "isFired": is_fired,
        "fireCount": count,
    }


@router.post("/{story_id}/comments", status_code=201)
def add_comment(
    story_id: str,
    body: StoryCommentCreate,
    user_id: str = Depends(get_current_user),
):
    canonical_user_id = resolve_canonical_user_id(
        user_id
    )
    _moderation_check_story_interaction(canonical_user_id, "COMMENT")

    story = _load_story_for_view(
        story_id,
        canonical_user_id,
    )

    if story.get("comments_disabled"):
        raise HTTPException(status_code=403, detail="Comments are turned off for this story")

    res = community_table("story_comments").insert({
        "story_id": story_id,
        "user_id": canonical_user_id,
        "text": body.text,
    }).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to add comment")

    count_res = community_table("story_comments").select("story_id", count="exact").eq("story_id", story_id).execute()
    community_table("stories").update({"comments_count": count_res.count or 0}).eq("id", story_id).execute()

    row = res.data[0]
    author = _profile_map(
        [canonical_user_id]
    ).get(canonical_user_id, {})
    return {
        "id": str(row.get("id")),
        "authorName": author.get("full_name") or author.get("email") or "Tribe Member",
        "authorAvatar": author.get("avatar_url"),
        "text": row.get("text") or "",
        "createdAt": row.get("created_at"),
    }


class StoryCommentLikeUpdate(BaseModel):
    liked: bool


@router.put("/{story_id}/comments/{comment_id}/like")
def set_comment_like(
    story_id: str,
    comment_id: str,
    body: StoryCommentLikeUpdate,
    user_id: str = Depends(get_current_user),
):
    validate_uuid(comment_id, "comment_id")
    viewer = resolve_canonical_user_id(user_id)
    _moderation_check_story_interaction(viewer, "LIKE")
    _load_story_for_view(story_id, viewer)

    comment = (
        community_table("story_comments")
        .select("id")
        .eq("story_id", story_id)
        .eq("id", comment_id)
        .limit(1)
        .execute()
    )
    if not comment.data:
        raise HTTPException(status_code=404, detail="Comment not found")

    linked = {viewer, *get_linked_user_ids(viewer)}
    if body.liked:
        existing = (
            community_table("story_comment_likes")
            .select("comment_id")
            .eq("comment_id", comment_id)
            .in_("user_id", list(linked))
            .limit(1)
            .execute()
        )
        if not existing.data:
            community_table("story_comment_likes").upsert(
                {"comment_id": comment_id, "user_id": viewer},
                on_conflict="comment_id,user_id",
            ).execute()
    else:
        (
            community_table("story_comment_likes")
            .delete()
            .eq("comment_id", comment_id)
            .in_("user_id", list(linked))
            .execute()
        )

    reactions = (
        community_table("story_comment_likes")
        .select("user_id")
        .eq("comment_id", comment_id)
        .execute()
    )
    users = {str(row["user_id"]) for row in reactions.data or []}
    return {"isLiked": bool(users & linked), "likesCount": len(users)}


@router.get("/{story_id}")
def get_story_by_id(
    story_id: str,
    user_id: str = Depends(get_current_user),
):
    story = _load_story_for_view(story_id, user_id)
    serialized = _serialize_rows([story], user_id)
    if not serialized:
        raise HTTPException(status_code=404, detail="Story not found")
    return serialized[0]


@router.patch("/{story_id}")
def update_story(
    story_id: str,
    body: StoryUpdate,
    user_id: str = Depends(get_current_user),
):
    validate_uuid(story_id, "story_id")
    check = community_table("stories").select("user_id") \
        .eq("id", story_id).is_("deleted_at", "null").limit(1).execute()
    if not check.data:
        raise HTTPException(status_code=404, detail="Story not found")
    if resolve_canonical_user_id(
        str(check.data[0].get("user_id"))
    ) != resolve_canonical_user_id(user_id):
        raise HTTPException(
            status_code=403,
            detail="Only the story owner can edit this story",
        )

    res = community_table("stories").update({
        "caption": body.caption,
        "updated_at": datetime.now(timezone.utc).isoformat(),
    }).eq("id", story_id).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to update story")
    return {"status": "updated", "story_id": story_id, "caption": body.caption}


@router.post("/{story_id}/toggle-comments")
def toggle_comments(
    story_id: str,
    user_id: str = Depends(get_current_user),
):
    validate_uuid(story_id, "story_id")
    check = community_table("stories").select("user_id, comments_disabled") \
        .eq("id", story_id).is_("deleted_at", "null").limit(1).execute()
    if not check.data:
        raise HTTPException(status_code=404, detail="Story not found")
    if resolve_canonical_user_id(
        str(check.data[0].get("user_id"))
    ) != resolve_canonical_user_id(user_id):
        raise HTTPException(
            status_code=403,
            detail="Only the story owner can modify comments setting",
        )

    current = bool(check.data[0].get("comments_disabled", False))
    new_val = not current
    community_table("stories").update({
        "comments_disabled": new_val,
        "updated_at": datetime.now(timezone.utc).isoformat(),
    }).eq("id", story_id).execute()
    return {"story_id": story_id, "commentsDisabled": new_val}


@router.post("/{story_id}/toggle-likes")
def toggle_likes(
    story_id: str,
    user_id: str = Depends(get_current_user),
):
    validate_uuid(story_id, "story_id")
    check = community_table("stories").select("user_id, hide_likes") \
        .eq("id", story_id).is_("deleted_at", "null").limit(1).execute()
    if not check.data:
        raise HTTPException(status_code=404, detail="Story not found")
    if resolve_canonical_user_id(
        str(check.data[0].get("user_id"))
    ) != resolve_canonical_user_id(user_id):
        raise HTTPException(
            status_code=403,
            detail="Only the story owner can modify likes setting",
        )

    current = bool(check.data[0].get("hide_likes", False))
    new_val = not current
    community_table("stories").update({
        "hide_likes": new_val,
        "updated_at": datetime.now(timezone.utc).isoformat(),
    }).eq("id", story_id).execute()
    return {"story_id": story_id, "isLikesHidden": new_val}


@router.delete("/{story_id}")
def delete_story(story_id: str, request: Request, user_id: str = Depends(get_current_user)):
    validate_uuid(story_id, "story_id")
    check = community_table("stories").select("user_id,audience") \
        .eq("id", story_id).is_("deleted_at", "null").limit(1).execute()
    if not check.data:
        raise HTTPException(status_code=404, detail="Story not found")
    if resolve_canonical_user_id(
        str(check.data[0].get("user_id"))
    ) != resolve_canonical_user_id(user_id):
        raise HTTPException(
            status_code=403,
            detail="Only the story owner can delete this story",
        )

    mutation = community_table("stories").update({"deleted_at": datetime.now(timezone.utc).isoformat()}) \
        .eq("id", story_id).execute()
    if not mutation.data:
        raise HTTPException(status_code=500, detail="Failed to delete story")
    try:
        from services.activity_adapters import revoke_story_challenges
        revoke_story_challenges(user_id=user_id, story_id=story_id)
    except Exception as rev_exc:
        logger.warning("Story challenge revocation failed for %s: %s", story_id, rev_exc)
    cache = getattr(request.app.state, "ht_cache", None)
    if check.data[0].get("audience") == StoryAudience.DISCOVER.value:
        anyio.from_thread.run(invalidate_discover_stories, cache)
        anyio.from_thread.run(invalidate_friends_for_viewer, cache, resolve_canonical_user_id(user_id))
    elif check.data[0].get("audience") == StoryAudience.FRIENDS.value:
        anyio.from_thread.run(invalidate_friends_for_viewer, cache, resolve_canonical_user_id(user_id))
    return {"status": "deleted", "story_id": story_id}
