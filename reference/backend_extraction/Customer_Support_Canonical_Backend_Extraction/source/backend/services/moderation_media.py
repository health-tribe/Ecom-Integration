"""Moderation media service — S3 upload intent lifecycle and signed URL
authorization.

Pre-sign PUT only after policy check.  Authorize GET by resolving the
object key to accessible content.  S3 is used directly; CDN is NOT
deployed.

No presigned URLs, credentials, or access keys are stored in the database.
"""

from __future__ import annotations

import logging
from datetime import datetime, timedelta, timezone
from typing import Optional
from uuid import uuid4

from moderation_schemas.moderation import (
    UploadIntentStatus,
    UploadPurpose,
)

logger = logging.getLogger("healthtribe.moderation.media")

# Maximum upload intent validity (seconds)
_DEFAULT_INTENT_EXPIRY_SECONDS = 300
_MAX_UPLOAD_SIZE_BYTES = 100 * 1024 * 1024  # 100 MB

# Allowed content types for image uploads
_ALLOWED_IMAGE_TYPES: frozenset[str] = frozenset({
    "image/jpeg",
    "image/png",
    "image/webp",
    "image/gif",
})
_ALLOWED_STORY_TYPES: frozenset[str] = _ALLOWED_IMAGE_TYPES | frozenset({
    "video/mp4", "video/quicktime", "video/webm",
})


def validate_media_signature(content: bytes, content_type: str) -> tuple[bool, str | None]:
    """Reject bytes whose magic header does not match the declared media type."""
    if not isinstance(content, (bytes, bytearray)):
        return False, "Invalid media content"
    data = bytes(content)
    valid = {
        "image/jpeg": data.startswith(b"\xff\xd8\xff"),
        "image/png": data.startswith(b"\x89PNG\r\n\x1a\n"),
        "image/gif": data.startswith((b"GIF87a", b"GIF89a")),
        "image/webp": len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP",
        "video/mp4": len(data) >= 12 and data[4:8] == b"ftyp",
        "video/quicktime": len(data) >= 12 and data[4:8] == b"ftyp" and data[8:12] in {b"qt  ", b"isom", b"mp42", b"mp41"},
        "video/webm": data.startswith(b"\x1a\x45\xdf\xa3"),
        "video/x-msvideo": len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"AVI ",
    }.get(content_type)
    if valid is None:
        return False, "Unsupported upload MIME"
    return (True, None) if valid else (False, "File signature does not match MIME type")


class ModerationMediaService:
    """S3 upload intent lifecycle and presigned URL authorization."""

    def __init__(self, repository=None, policy_service=None, access_service=None):
        if repository is None:
            from repositories import moderation as _repo
            repository = _repo
        if policy_service is None:
            from services.moderation_policy import ModerationPolicyService
            policy_service = ModerationPolicyService(repository)
        if access_service is None:
            from services.moderation_access import ModerationAccessService
            access_service = ModerationAccessService(repository)

        self._repo = repository
        self._policy = policy_service
        self._access = access_service

    # ------------------------------------------------------------------
    # Upload intent creation
    # ------------------------------------------------------------------

    def check_upload_allowed(
        self,
        user_id: str,
        purpose: str,
        content_type: Optional[str] = None,
        expected_size: Optional[int] = None,
    ) -> tuple[bool, Optional[str]]:
        """Pre-check whether a user is allowed to upload.

        Returns ``(allowed, denial_reason_or_None)``.
        Checks posting restrictions and validates content type/size.
        """
        # 1. Check posting restrictions
        can_publish, restriction = self._policy.check_can_publish(
            user_id, purpose,
        )
        if not can_publish:
            return (False, f"Upload blocked: {restriction}")

        # 2. Validate content type
        if content_type is not None:
            if content_type not in _ALLOWED_STORY_TYPES:
                return (False, f"Content type not allowed: {content_type}")

        # 3. Validate size
        if expected_size is not None:
            if expected_size <= 0:
                return (False, "Invalid file size")
            if expected_size > _MAX_UPLOAD_SIZE_BYTES:
                return (
                    False,
                    f"File too large (max {_MAX_UPLOAD_SIZE_BYTES // (1024*1024)}MB)",
                )

        return (True, None)

    # ------------------------------------------------------------------
    # Media access authorization
    # ------------------------------------------------------------------

    def authorize_presigned_get(
        self,
        viewer_id: str,
        bucket: str,
        object_key: str,
    ) -> bool:
        """Check whether a viewer may receive a presigned GET URL.

        Resolves the object key to content, then delegates to the access
        service.  Returns False (deny) if resolution fails.
        """
        return self._access.can_view_media(viewer_id, bucket, object_key)

    # ------------------------------------------------------------------
    # Owner and scope resolution
    # ------------------------------------------------------------------

    def resolve_media_owner_and_scope(
        self,
        bucket: str,
        object_key: str,
    ) -> Optional[tuple[str, str, Optional[str]]]:
        """Resolve (owner_id, scope, scope_id) for a media object.

        Returns None if the object cannot be attributed to a content
        record.
        """
        # Try upload intent first
        intent = self._repo.get_upload_intent_by_key(bucket, object_key)
        if intent is not None:
            owner = intent.get("uploader_user_id")
            dest_type = intent.get("destination_type")
            dest_id = intent.get("destination_id")
            if owner:
                return (
                    owner,
                    dest_type or "UNKNOWN",
                    str(dest_id) if dest_id else None,
                )

        logger.debug(
            "No intent record for %s/%s — cannot resolve owner",
            bucket, object_key,
        )
        return None

    def validate_upload_ownership(
        self,
        bucket: str,
        object_key: str,
        claimed_uploader_id: str,
    ) -> tuple[bool, Optional[str]]:
        """Verify that an upload intent belongs to the claimed uploader.

        Returns ``(valid, error_or_None)``.
        """
        intent = self._repo.get_upload_intent_by_key(bucket, object_key)
        if intent is None:
            return (False, "No upload intent found for this object")

        if intent.get("uploader_user_id") != claimed_uploader_id:
            return (False, "Upload ownership mismatch")

        if intent.get("bucket_name") != bucket or intent.get("object_key") != object_key:
            return (False, "Upload intent object mismatch")

        status = intent.get("status")
        if status == UploadIntentStatus.REVOKED.value:
            return (False, "Upload intent has been revoked")
        if status == UploadIntentStatus.ATTACHED.value:
            return (False, "Upload already attached")
        if status not in (UploadIntentStatus.ISSUED.value, UploadIntentStatus.UPLOADED.value):
            return (False, "Upload intent is not attachable")

        expires_at = intent.get("expires_at")
        if not expires_at:
            return (False, "Upload intent missing expiry")
        if isinstance(expires_at, str):
            expires_at = datetime.fromisoformat(expires_at.replace("Z", "+00:00"))
        if expires_at.tzinfo is None:
            return (False, "Upload intent has invalid expiry timezone")
        if expires_at <= datetime.now(timezone.utc):
            return (False, "Upload intent has expired")

        if status == UploadIntentStatus.EXPIRED.value:
            return (False, "Upload intent has expired")

        return (True, None)


def validate_s3_head_metadata(head: dict, *, expected_type: str, max_bytes: int) -> tuple[bool, str | None]:
    """Validate S3 HEAD metadata; not a substitute for file-signature inspection."""
    try:
        size = int(head.get("ContentLength", -1))
    except (TypeError, ValueError):
        return False, "Invalid object size"
    if size <= 0 or size > max_bytes:
        return False, "Object size outside allowed limits"
    if str(head.get("ContentType") or "").split(";", 1)[0].strip().lower() != expected_type.lower():
        return False, "Object MIME mismatch"
    return True, None


# Stage 1A.2C: functions are NOT connected to existing routes until the v5
# migration, canonical content ownership checks and signed upload transition
# are deployed. This protects existing upload behavior during rollout.
def verify_upload_object(*, s3_client, repository, bucket: str, object_key: str,
                         uploader_user_id: str, purpose: str, max_bytes: int = _MAX_UPLOAD_SIZE_BYTES):
    """Validate an upload intent and S3 HEAD metadata; return (ok, reason, head).

    Caller supplies the S3 client (testable without AWS). The persisted intent,
    never client-supplied metadata, is authoritative. The client must use
    HeadObject permission for the configured private bucket.
    """
    intent = repository.get_upload_intent_by_key(bucket, object_key)
    if not intent:
        return False, "Upload intent missing", None
    if (str(intent.get("uploader_user_id")) != str(uploader_user_id)
            or intent.get("bucket_name") != bucket or intent.get("object_key") != object_key
            or intent.get("purpose") != purpose):
        return False, "Upload intent ownership or purpose mismatch", None
    if intent.get("status") != "UPLOADED":
        return False, "Upload not ready for attachment", None
    expires = intent.get("expires_at")
    if isinstance(expires, str):
        try:
            expires = datetime.fromisoformat(expires.replace("Z", "+00:00"))
        except ValueError:
            return False, "Invalid upload intent expiry", None
    if not isinstance(expires, datetime) or expires.tzinfo is None or expires <= datetime.now(timezone.utc):
        return False, "Upload intent expired", None
    expected_type = intent.get("content_type")
    if not expected_type or expected_type not in _ALLOWED_STORY_TYPES:
        return False, "Upload intent MIME type invalid", None
    try:
        head = s3_client.head_object(Bucket=bucket, Key=object_key)
    except Exception:
        logger.warning("S3 HEAD failed during upload verification", exc_info=True)
        return False, "Upload object unavailable", None
    valid, err = validate_s3_head_metadata(head, expected_type=expected_type, max_bytes=max_bytes)
    if not valid:
        return False, err, None
    expected_size = intent.get("expected_byte_size")
    if expected_size is not None and int(expected_size) != int(head["ContentLength"]):
        return False, "Upload object size mismatch", None
    return True, None, head


# Stage 1D.5B. The API caller must supply a trusted S3 client and canonical ID.
def confirm_presigned_upload(*, s3_client, repository, bucket: str,
                             object_key: str, uploader_user_id: str,
                             purpose: str, max_bytes: int = 10 * 1024 * 1024):
    """Verify an ISSUED presigned upload by HEAD, then conditionally mark UPLOADED.

    An object may become available before the state transition. Failure of the
    CAS leaves it unattached. This does not inspect image signatures and must
    not be used to grant publication access by itself.
    """
    if purpose not in {"BOARD_POST", "SNAPSHOT", "STORY"}:
        return False, "Unsupported presigned upload purpose"
    intent = repository.get_upload_intent_by_key(bucket, object_key)
    if not intent:
        return False, "Upload intent missing"
    if (str(intent.get("uploader_user_id")) != str(uploader_user_id)
            or intent.get("bucket_name") != bucket
            or intent.get("object_key") != object_key
            or intent.get("purpose") != purpose):
        return False, "Upload intent ownership or purpose mismatch"
    if intent.get("status") != "ISSUED":
        return False, "Upload not awaiting confirmation"
    expires = intent.get("expires_at")
    if isinstance(expires, str):
        try:
            expires = datetime.fromisoformat(expires.replace("Z", "+00:00"))
        except ValueError:
            return False, "Invalid upload intent expiry"
    if not isinstance(expires, datetime) or expires.tzinfo is None or expires <= datetime.now(timezone.utc):
        return False, "Upload intent expired"
    expected_type = intent.get("content_type")
    allowed_types = _ALLOWED_STORY_TYPES if purpose == "STORY" else _ALLOWED_IMAGE_TYPES
    if expected_type not in allowed_types:
        return False, "Unsupported upload MIME"
    try:
        head = s3_client.head_object(Bucket=bucket, Key=object_key)
    except Exception:
        logger.warning("S3 HEAD failed during presigned upload confirmation", exc_info=True)
        return False, "Upload object unavailable"
    valid, reason = validate_s3_head_metadata(head, expected_type=expected_type, max_bytes=max_bytes)
    if not valid:
        return False, reason
    size = int(head["ContentLength"])
    expected_size = intent.get("expected_byte_size")
    if expected_size is not None and int(expected_size) != size:
        return False, "Upload object size mismatch"
    updated = repository.mark_presigned_media_uploaded(
        bucket_name=bucket, object_key=object_key,
        uploader_user_id=uploader_user_id, expected_purpose=purpose,
        s3_content_type=expected_type, s3_byte_size=size,
    )
    if not updated:
        return False, "Upload confirmation conflict or expired intent"
    return True, None
