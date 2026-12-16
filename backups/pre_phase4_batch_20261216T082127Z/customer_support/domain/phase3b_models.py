"""Phase 3B Evidence Storage, Quarantine & Pre-Ticket Staging domain models (Python 3.9)."""
from dataclasses import dataclass
import re
from typing import FrozenSet, Optional

from customer_support.domain.enums import AttachmentVisibility, ScanStatus
from customer_support.domain.errors import ValidationError


ALLOWED_EVIDENCE_MIMES: FrozenSet[str] = frozenset({
    "image/jpeg",
    "image/png",
    "image/webp",
    "application/pdf",
    "video/mp4",
    "text/plain",
})

DEFAULT_MAX_EVIDENCE_BYTES = 25 * 1024 * 1024  # 25 MiB configurable ceiling
_SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
_SAFE_FILENAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,119}$")


def validate_sha256_hex(value: str) -> str:
    clean = value.strip().lower()
    if not _SHA256_RE.match(clean):
        raise ValidationError("sha256 must be a 64-character lowercase hexadecimal digest")
    return clean


def sanitize_filename(filename: str) -> str:
    clean = filename.strip()
    if not clean or "/" in clean or "\\" in clean or ".." in clean or "\x00" in clean or clean.startswith("."):
        raise ValidationError("Invalid or unsafe attachment filename (path traversal rejected)")
    if not _SAFE_FILENAME_RE.match(clean):
        raise ValidationError("Filename contains disallowed characters")
    return clean


def validate_mime_and_size(mime_type: str, size_bytes: int, *, max_bytes: int = DEFAULT_MAX_EVIDENCE_BYTES) -> str:
    clean_mime = mime_type.strip().lower()
    if clean_mime not in ALLOWED_EVIDENCE_MIMES:
        raise ValidationError(f"Unsupported MIME type '{mime_type}'")
    if size_bytes <= 0 or size_bytes > max_bytes:
        raise ValidationError(f"size_bytes must be between 1 and {max_bytes}")
    return clean_mime


def sniff_mime_from_bytes(data: bytes) -> Optional[str]:
    """Detect canonical MIME signature from magic header bytes to stop MIME/extension spoofing."""
    if not data:
        return None
    if data.startswith(b"\xff\xd8\xff"):
        return "image/jpeg"
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        return "image/png"
    if len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    if data.startswith(b"%PDF-"):
        return "application/pdf"
    if len(data) >= 12 and data[4:8] == b"ftyp":
        return "video/mp4"
    # Reject obvious binaries / executables / active scripts
    low = data[:256].lstrip().lower()
    if low.startswith((b"mz", b"\x7felf", b"pk\x03\x04", b"<script", b"<!doctype html", b"<html", b"<?php")):
        return None
    try:
        data[:1024].decode("utf-8")
        return "text/plain"
    except UnicodeDecodeError:
        return None


@dataclass(frozen=True)
class TicketAttachment:
    id: str
    ticket_id: str
    message_id: Optional[str]
    partner_case_id: Optional[str]
    partner_id: Optional[str]
    uploaded_by_id: str
    uploaded_by_type: str
    object_key: str
    filename: str
    sha256: str
    mime_type: str
    size_bytes: int
    scan_status: ScanStatus
    visibility: AttachmentVisibility
    legal_hold: bool
    session_epoch: Optional[str]
    created_at: str
    expires_at: Optional[str]
    updated_at: str
    object_version: str = ""
    scan_job_id: Optional[str] = None
    scan_attempt: int = 0
    verified_object_version: Optional[str] = None
    verified_sha256: Optional[str] = None
    scanner_actor_id: Optional[str] = None


@dataclass(frozen=True)
class StagedAttachment:
    id: str
    customer_id: str
    session_epoch: str
    object_key: str
    filename: str
    sha256: str
    mime_type: str
    size_bytes: int
    scan_status: ScanStatus
    visibility: AttachmentVisibility
    promoted_ticket_id: Optional[str]
    promoted_at: Optional[str]
    created_at: str
    expires_at: str
    object_version: str = ""
    scan_job_id: Optional[str] = None
    scan_attempt: int = 0
    intended_ticket_id: Optional[str] = None
    intended_session_epoch: Optional[str] = None
    promotion_state: str = "NONE"
    promotion_attempts: int = 0
    next_promotion_attempt_at: Optional[str] = None
    promotion_error: Optional[str] = None
    legal_hold: bool = False
