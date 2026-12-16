"""Isolated local sandbox EvidenceStorageProvider for Phase 3B testing (Python 3.9)."""
import hashlib
from pathlib import Path
from typing import Any, Dict, Optional, Set, Tuple
import uuid

from customer_support.domain.errors import ConcurrencyConflictError, ValidationError
from customer_support.domain.phase3b_models import sniff_mime_from_bytes
from customer_support.integrations.reference_adapters import _assert_test_only


_EICAR_MARKER = b"EICAR-STANDARD-ANTIVIRUS-TEST-FILE"


class LocalSandboxEvidenceStorageProvider:
    """Isolated local sandbox implementing EvidenceStorageProvider with magic-byte, version & hash checks."""

    is_test_only = True

    def __init__(self, sandbox_root: Path, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self.root = Path(sandbox_root).resolve()
        self.root.mkdir(parents=True, exist_ok=True)
        self._metadata: Dict[str, Dict[str, Any]] = {}
        self._scan_states: Dict[str, str] = {}
        self._versions: Dict[str, str] = {}
        self._version_seq: Dict[str, int] = {}
        self._actual_digests: Dict[str, Tuple[str, int]] = {}
        self._sealed_keys: Set[str] = set()
        self._infected_keys: Set[str] = set()
        self.delayed_scanner: bool = False

    def _safe_path(self, object_key: str) -> Path:
        clean = object_key.lstrip("/")
        if not clean or ".." in Path(clean).parts or "\\" in clean or "\x00" in clean:
            raise ValidationError("Path traversal attempt rejected in object_key")
        candidate = (self.root / clean).resolve()
        try:
            if not candidate.is_relative_to(self.root):
                raise ValidationError("Resolved path escapes sandbox storage root")
        except AttributeError:  # defensive fallback if needed
            if self.root not in candidate.parents:
                raise ValidationError("Resolved path escapes sandbox storage root")
        return candidate

    def upload_bytes_simulated(
        self,
        object_key: str,
        content: bytes,
        *,
        simulate_unsealed_overwrite: bool = False,
    ) -> str:
        """Simulate client PUT to pre-signed sandbox URL, keeping bytes confined to sandbox root."""
        if object_key in self._sealed_keys and not simulate_unsealed_overwrite:
            raise ConcurrencyConflictError(
                "Evidence object is locked after verification/scan and cannot be replaced"
            )
        p = self._safe_path(object_key)
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(content)
        seq = self._version_seq.get(object_key, 0) + 1
        self._version_seq[object_key] = seq
        ver = f"v{seq}-{uuid.uuid4().hex[:10]}"
        self._versions[object_key] = ver
        self._actual_digests[object_key] = (hashlib.sha256(content).hexdigest(), len(content))
        if simulate_unsealed_overwrite:
            # Simulates object mutation while/after scanning -> resets scan state to QUARANTINED
            self._scan_states[object_key] = "QUARANTINED"
        return ver

    def get_object_identity(self, object_key: str) -> Dict[str, Any]:
        """Return live storage object version, size & SHA-256 digest of current stored bytes."""
        p = self._safe_path(object_key)
        digest: Optional[str] = None
        size: Optional[int] = None
        if p.is_file():
            raw = p.read_bytes()
            digest = hashlib.sha256(raw).hexdigest()
            size = len(raw)
        elif object_key in self._actual_digests:
            digest, size = self._actual_digests[object_key]
        return {
            "object_key": object_key,
            "object_version": self._versions.get(object_key, ""),
            "sha256": digest,
            "size_bytes": size,
            "scan_status": self._scan_states.get(object_key, "QUARANTINED"),
            "sealed": object_key in self._sealed_keys,
        }

    def mark_infected_simulated(self, object_key: str) -> None:
        self._infected_keys.add(object_key)
        self._scan_states[object_key] = "INFECTED"

    def set_scan_status_simulated(self, object_key: str, status: str) -> None:
        self._scan_states[object_key] = status
        if status == "CLEAN":
            self._sealed_keys.add(object_key)

    async def create_presigned_upload(
        self, object_key: str, mime_type: str, max_bytes: int, sha256: str
    ) -> Dict[str, Any]:
        self._safe_path(object_key)
        seq = self._version_seq.get(object_key, 0) + 1
        self._version_seq[object_key] = seq
        init_ver = f"v{seq}-{uuid.uuid4().hex[:10]}"
        self._versions[object_key] = init_ver
        self._metadata[object_key] = {
            "mime_type": mime_type,
            "max_bytes": max_bytes,
            "sha256": sha256.lower(),
            "object_version": init_ver,
        }
        self._scan_states[object_key] = "QUARANTINED"
        return {
            "method": "PUT",
            "upload_url": f"https://sandbox.local.invalid/upload/{object_key}",
            "headers": {"Content-Type": mime_type, "x-amz-checksum-sha256": sha256.lower()},
            "object_key": object_key,
            "object_version": init_ver,
            "ttl_seconds": 300,
        }

    def inspect_uploaded_object(self, object_key: str) -> str:
        """Validate existence, size, sha256 digest, magic-byte MIME & malware marker."""
        p = self._safe_path(object_key)
        if not p.is_file():
            self._scan_states[object_key] = "UPLOAD_FAILED"
            return "UPLOAD_FAILED"
        data = p.read_bytes()
        meta = self._metadata.get(object_key, {})
        max_b = int(meta.get("max_bytes", 0))
        if not data or (max_b and len(data) > max_b):
            self._scan_states[object_key] = "UPLOAD_FAILED"
            return "UPLOAD_FAILED"
        digest = hashlib.sha256(data).hexdigest()
        self._actual_digests[object_key] = (digest, len(data))
        if meta.get("sha256") and digest != meta["sha256"]:
            self._scan_states[object_key] = "UPLOAD_FAILED"
            return "UPLOAD_FAILED"
        sniffed = sniff_mime_from_bytes(data)
        declared = str(meta.get("mime_type") or "")
        if sniffed is None or (declared and sniffed != declared):
            self._scan_states[object_key] = "UPLOAD_FAILED"
            return "UPLOAD_FAILED"
        if object_key in self._infected_keys or _EICAR_MARKER in data:
            self._scan_states[object_key] = "INFECTED"
            return "INFECTED"
        if self.delayed_scanner:
            self._sealed_keys.add(object_key)
            self._scan_states[object_key] = "QUARANTINED"
            return "QUARANTINED"
        self._sealed_keys.add(object_key)
        self._scan_states[object_key] = "CLEAN"
        return "CLEAN"

    async def get_scan_status(self, object_key: str) -> str:
        self._safe_path(object_key)
        return self._scan_states.get(object_key, "QUARANTINED")

    async def create_presigned_download(
        self,
        object_key: str,
        ttl_seconds: int = 120,
        *,
        expected_object_version: Optional[str] = None,
        expected_sha256: Optional[str] = None,
    ) -> str:
        p = self._safe_path(object_key)
        if self._scan_states.get(object_key) != "CLEAN":
            raise ValidationError("Cannot issue download URL for non-CLEAN object")
        if expected_object_version is not None and self._versions.get(object_key) != expected_object_version:
            raise ConcurrencyConflictError("Storage object_version does not match verified verdict")
        if expected_sha256 is not None and p.is_file():
            live_sha = hashlib.sha256(p.read_bytes()).hexdigest()
            if live_sha != expected_sha256.lower():
                raise ConcurrencyConflictError("Storage content SHA-256 checksum drift detected")
        bounded_ttl = max(1, min(ttl_seconds, 120))
        return f"https://sandbox.local.invalid/download/{object_key}?ttl={bounded_ttl}"

    async def delete_object(self, object_key: str) -> bool:
        p = self._safe_path(object_key)
        if p.is_file():
            p.unlink()
            self._scan_states[object_key] = "DELETED"
            return True
        return False
