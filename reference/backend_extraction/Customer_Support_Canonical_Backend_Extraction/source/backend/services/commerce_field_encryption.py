"""Authenticated, versioned AEAD encryption (AES-256-GCM) for restricted seller application answers.

Keys are loaded from environment variables (never hardcoded):
- SELLER_FORM_ENCRYPTION_KEYS: JSON object mapping key_version -> base64-encoded 32-byte key
- SELLER_FORM_ACTIVE_KEY_VERSION: active key version (default 'v1')
- Fallback single-key env: SELLER_FORM_ENCRYPTION_KEY (base64-encoded 32-byte key mapped to 'v1')

Fails closed with EncryptionUnavailableError if no valid 32-byte key is configured.
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
from typing import Any

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

ALGORITHM = "AES-256-GCM"
_NONCE_BYTES = 12
_KEY_BYTES = 32


class EncryptionUnavailableError(RuntimeError):
    """Raised when encryption keys are missing or malformed (fail closed)."""


class DecryptionError(RuntimeError):
    """Raised when ciphertext fails authentication tag, AAD, or key-version lookup."""


def _decode_key(b64_key: str, version: str) -> bytes:
    try:
        raw = base64.b64decode(b64_key.strip(), validate=True)
    except Exception as exc:
        raise EncryptionUnavailableError(f"Invalid base64 encryption key for version '{version}'") from exc
    if len(raw) != _KEY_BYTES:
        raise EncryptionUnavailableError(
            f"Encryption key for version '{version}' must be exactly {_KEY_BYTES} bytes (AES-256)"
        )
    return raw


def _load_key_ring() -> tuple[str, dict[str, bytes]]:
    keys_json = os.environ.get("SELLER_FORM_ENCRYPTION_KEYS")
    active_ver = (os.environ.get("SELLER_FORM_ACTIVE_KEY_VERSION") or "v1").strip()

    ring: dict[str, bytes] = {}
    if keys_json:
        try:
            parsed = json.loads(keys_json)
        except Exception as exc:
            raise EncryptionUnavailableError("SELLER_FORM_ENCRYPTION_KEYS is not valid JSON") from exc
        if not isinstance(parsed, dict) or not parsed:
            raise EncryptionUnavailableError("SELLER_FORM_ENCRYPTION_KEYS must be a non-empty JSON object")
        for ver, b64_k in parsed.items():
            if not isinstance(ver, str) or not ver.strip() or not isinstance(b64_k, str):
                raise EncryptionUnavailableError("Malformed entry in SELLER_FORM_ENCRYPTION_KEYS")
            ring[ver.strip()] = _decode_key(b64_k, ver.strip())
    else:
        single = os.environ.get("SELLER_FORM_ENCRYPTION_KEY")
        if not single:
            raise EncryptionUnavailableError(
                "Seller registration encryption key is not configured (set SELLER_FORM_ENCRYPTION_KEYS or SELLER_FORM_ENCRYPTION_KEY)"
            )
        ring[active_ver] = _decode_key(single, active_ver)

    if active_ver not in ring:
        raise EncryptionUnavailableError(f"Active encryption key version '{active_ver}' is not in key ring")
    return active_ver, ring


def _build_aad(application_id: str, field_path: str) -> bytes:
    return f"seller_reg_app:{application_id}:{field_path}".encode("utf-8")


def mask_sensitive_value(value: Any, *, field_type: str = "SECURE_TEXT") -> str:
    """Produce a safe masked preview without exposing secrets."""
    if value is None:
        return "****"
    if isinstance(value, str):
        s = value.strip()
        if len(s) >= 8:
            return f"****{s[-4:]}"
        return "****"
    if isinstance(value, dict):
        return "***RESTRICTED_OBJECT***"
    if isinstance(value, list):
        return f"***RESTRICTED_LIST({len(value)})***"
    return "****"


def encrypt_sensitive_value(
    value: Any,
    *,
    application_id: str,
    field_path: str,
    field_type: str = "SECURE_TEXT",
) -> dict[str, str]:
    """Encrypt a JSON-serializable restricted answer using versioned AES-256-GCM + AAD."""
    active_ver, ring = _load_key_ring()
    key = ring[active_ver]
    nonce = os.urandom(_NONCE_BYTES)
    plaintext = json.dumps({"v": value}, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    aad = _build_aad(application_id, field_path)
    ct = AESGCM(key).encrypt(nonce, plaintext, aad)
    return {
        "key_version": active_ver,
        "algorithm": ALGORITHM,
        "nonce_b64": base64.b64encode(nonce).decode("ascii"),
        "ciphertext_b64": base64.b64encode(ct).decode("ascii"),
        "masked_preview": mask_sensitive_value(value, field_type=field_type),
    }


def decrypt_sensitive_value(
    envelope: dict[str, str],
    *,
    application_id: str,
    field_path: str,
) -> Any:
    """Decrypt and authenticate a stored AES-256-GCM envelope (supports key rotation via key_version)."""
    if envelope.get("algorithm") != ALGORITHM:
        raise DecryptionError(f"Unsupported encryption algorithm: {envelope.get('algorithm')!r}")
    key_ver = envelope.get("key_version")
    _, ring = _load_key_ring()
    if not key_ver or key_ver not in ring:
        raise DecryptionError(f"Encryption key version '{key_ver}' is unavailable")
    try:
        nonce = base64.b64decode(envelope["nonce_b64"], validate=True)
        ct = base64.b64decode(envelope["ciphertext_b64"], validate=True)
        aad = _build_aad(application_id, field_path)
        pt = AESGCM(ring[key_ver]).decrypt(nonce, ct, aad)
        parsed = json.loads(pt.decode("utf-8"))
        return parsed["v"]
    except (InvalidTag, KeyError, ValueError, TypeError) as exc:
        raise DecryptionError("Failed to authenticate or decrypt restricted field value") from exc


def compute_sensitive_fingerprint_with_version(
    value: Any,
    *,
    application_id: str,
    field_path: str,
    key_version: str | None = None,
) -> tuple[str, str]:
    """Compute a keyed HMAC-SHA256 fingerprint and return (key_version, hex_digest)."""
    active_ver, ring = _load_key_ring()
    ver = key_version or active_ver
    if ver not in ring:
        raise DecryptionError(f"Fingerprint key version '{ver}' is unavailable")
    canonical = json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
    msg = f"verif:{application_id}:{field_path}:{canonical}".encode("utf-8")
    return ver, hmac.new(ring[ver], msg, hashlib.sha256).hexdigest()


def compute_sensitive_fingerprint(
    value: Any,
    *,
    application_id: str,
    field_path: str,
    key_version: str | None = None,
) -> str:
    """Compute a keyed HMAC-SHA256 fingerprint for sensitive verification state."""
    _, digest = compute_sensitive_fingerprint_with_version(
        value,
        application_id=application_id,
        field_path=field_path,
        key_version=key_version,
    )
    return digest


def verify_sensitive_fingerprint(
    value: Any,
    expected_hex: str,
    *,
    application_id: str,
    field_path: str,
    key_version: str | None = None,
) -> bool:
    """Verify a sensitive-field HMAC fingerprint against key_version (or any key in ring if legacy)."""
    if not expected_hex:
        return False
    _, ring = _load_key_ring()
    canonical = json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
    msg = f"verif:{application_id}:{field_path}:{canonical}".encode("utf-8")
    if key_version:
        key = ring.get(key_version)
        if not key:
            return False
        return hmac.compare_digest(hmac.new(key, msg, hashlib.sha256).hexdigest(), expected_hex)
    return any(
        hmac.compare_digest(hmac.new(k, msg, hashlib.sha256).hexdigest(), expected_hex)
        for k in ring.values()
    )
