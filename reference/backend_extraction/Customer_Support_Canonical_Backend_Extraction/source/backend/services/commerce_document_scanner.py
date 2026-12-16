"""Fail-closed malware scanning and file-signature validation for O.4 seller documents.

Never simulates a CLEAN result when no scanner is configured: returns SCAN_UNAVAILABLE
so downloads remain blocked until scanned or explicitly verified.
"""
from __future__ import annotations

import hashlib
import os
import re
import socket
import struct
import subprocess
import tempfile
from pathlib import Path
from typing import Any, Optional

from services.commerce_field_validators import SERVER_MAX_FILE_SIZE_BYTES
from services.moderation_media import validate_media_signature

_SAFE_FILENAME_RE = re.compile(r"[^A-Za-z0-9._-]+")
_SHA256_HEX_RE = re.compile(r"^[0-9a-f]{64}$")


def sanitize_filename(name: Optional[str]) -> str:
    base = Path(name or "document").name.strip()
    cleaned = _SAFE_FILENAME_RE.sub("_", base).strip("._")
    return (cleaned or "document")[:120]


def validate_document_bytes(contents: bytes, mime_type: str) -> tuple[bool, Optional[str]]:
    """Validate magic-byte signature for PDF and supported image MIME types."""
    if not isinstance(contents, (bytes, bytearray)) or not contents:
        return False, "Document file must not be empty"
    mt = (mime_type or "").strip().lower()
    if mt == "application/pdf":
        if not bytes(contents).lstrip().startswith(b"%PDF-"):
            return False, "Invalid PDF file signature"
        return True, None
    return validate_media_signature(contents, mt)


def _scanner_timeout(default_seconds: int) -> int:
    raw = (os.environ.get("SELLER_DOC_SCANNER_TIMEOUT_SECONDS") or "").strip()
    if not raw:
        return default_seconds
    try:
        return max(1, min(int(raw), 120))
    except ValueError:
        return default_seconds


def _contains_eicar_signature(contents: bytes) -> bool:
    return b"X5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*" in contents


def is_local_manual_review_policy_enabled() -> bool:
    """Explicit opt-in local-only MANUAL_REVIEW policy gate; never enabled in staging/production."""
    return (
        (os.environ.get("APP_ENV") or "").strip().lower() == "local"
        and (os.environ.get("LOCAL_STORAGE_ENABLED") or "").strip().lower() == "true"
        and (os.environ.get("SELLER_DOC_LOCAL_DEV_POLICY") or "").strip().upper() == "MANUAL_REVIEW"
    )


def scan_bytes(contents: bytes) -> dict[str, Any]:
    """Scan uploaded document bytes using configured ClamAV, or local MANUAL_REVIEW policy when deferred."""
    mode = (os.environ.get("SELLER_DOC_SCANNER_MODE") or "").strip().lower()
    if not mode or mode == "none":
        if _contains_eicar_signature(contents):
            return {
                "scan_status": "INFECTED",
                "scan_engine": "local_signature_guard",
                "scan_detail": "Known test malware signature detected",
            }
        if is_local_manual_review_policy_enabled():
            return {
                "scan_status": "SKIPPED_BY_POLICY",
                "scan_engine": "manual_review_policy",
                "scan_detail": "Local-only MANUAL_REVIEW policy: malware scan skipped; pending manual admin verification",
            }
        return {
            "scan_status": "SCAN_UNAVAILABLE",
            "scan_engine": "none",
            "scan_detail": "Malware scanner is not configured",
        }
    if len(contents) > SERVER_MAX_FILE_SIZE_BYTES:
        return {
            "scan_status": "SCAN_FAILED",
            "scan_engine": mode[:32],
            "scan_detail": f"Payload exceeds {SERVER_MAX_FILE_SIZE_BYTES} byte scan limit",
        }

    if mode == "clamd_tcp":
        try:
            host = (os.environ.get("CLAMD_HOST") or "127.0.0.1").strip()
            port = int(os.environ.get("CLAMD_PORT") or "3310")
            timeout = _scanner_timeout(10)
            with socket.create_connection((host, port), timeout=timeout) as sock:
                sock.settimeout(timeout)
                sock.sendall(b"zINSTREAM\0")
                mv = memoryview(contents)
                for offset in range(0, len(mv), 65536):
                    chunk = mv[offset : offset + 65536]
                    sock.sendall(struct.pack(">I", len(chunk)))
                    sock.sendall(chunk)
                sock.sendall(struct.pack(">I", 0))
                reply = sock.recv(4096).decode("utf-8", errors="replace").strip("\x00 \r\n")
            if reply.endswith("OK"):
                return {"scan_status": "CLEAN", "scan_engine": "clamd", "scan_detail": "OK"}
            if "FOUND" in reply:
                return {"scan_status": "INFECTED", "scan_engine": "clamd", "scan_detail": reply[:240]}
            return {"scan_status": "SCAN_FAILED", "scan_engine": "clamd", "scan_detail": reply[:240] or "Empty clamd reply"}
        except Exception as exc:
            return {"scan_status": "SCAN_FAILED", "scan_engine": "clamd", "scan_detail": str(exc)[:240]}

    if mode == "clamscan_cli":
        exe = (os.environ.get("CLAMSCAN_PATH") or "clamscan").strip()
        timeout = _scanner_timeout(30)
        tmp_path: Optional[Path] = None
        try:
            with tempfile.NamedTemporaryFile(delete=False) as tmp:
                tmp.write(contents)
                tmp_path = Path(tmp.name)
            proc = subprocess.run([exe, "--no-summary", str(tmp_path)], capture_output=True, text=True, timeout=timeout)
            if proc.returncode == 0:
                return {"scan_status": "CLEAN", "scan_engine": "clamscan", "scan_detail": "OK"}
            if proc.returncode == 1:
                return {"scan_status": "INFECTED", "scan_engine": "clamscan", "scan_detail": (proc.stdout or proc.stderr)[:240]}
            return {"scan_status": "SCAN_FAILED", "scan_engine": "clamscan", "scan_detail": (proc.stderr or proc.stdout)[:240]}
        except Exception as exc:
            return {"scan_status": "SCAN_FAILED", "scan_engine": "clamscan", "scan_detail": str(exc)[:240]}
        finally:
            if tmp_path and tmp_path.exists():
                tmp_path.unlink(missing_ok=True)

    return {
        "scan_status": "SCAN_UNAVAILABLE",
        "scan_engine": mode[:32],
        "scan_detail": f"Unsupported scanner mode '{mode}'",
    }


def is_document_eligible_for_workflow(*, status: Optional[str], scan_status: Optional[str]) -> bool:
    """Separate eligibility (`ACTIVE`) from scan result (`CLEAN` or local MANUAL_REVIEW `SKIPPED_BY_POLICY`)."""
    if status != "ACTIVE":
        return False
    if scan_status == "CLEAN":
        return True
    return scan_status in ("SKIPPED_BY_POLICY", "NOT_SCANNED", "SCAN_UNAVAILABLE") and is_local_manual_review_policy_enabled()
