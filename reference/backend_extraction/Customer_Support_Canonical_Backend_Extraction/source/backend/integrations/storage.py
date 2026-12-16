import hashlib
import hmac
import mimetypes
import os
import secrets
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Optional
from urllib.parse import quote, unquote, urlparse

import boto3
from botocore.exceptions import ClientError

from env_config import first_env, load_backend_env

LOCAL_STORAGE_ROOT = Path(__file__).resolve().parent / "local_storage"


AWS_STORAGE_REGION = (
    os.environ.get("AWS_STORAGE_REGION")
    or os.environ.get("AWS_REGION")
    or "ap-south-1"
)

MEDIA_S3_BUCKET = os.environ.get("MEDIA_S3_BUCKET", "").strip()
PRIVATE_S3_BUCKET = os.environ.get("PRIVATE_S3_BUCKET", "").strip()
PUBLIC_API_BASE_URL = os.environ.get("PUBLIC_API_BASE_URL", "").rstrip("/")

PUBLIC_MEDIA_SOURCE_BUCKETS = {
    "media",
    "careers",
    "profile-images",
    "error-pages",
    "thought-assets",
    "admin-uploads",
}

PRIVATE_SOURCE_BUCKETS = {
    "mind-mirrors",
    "board-assets",
    "bug-screenshots",
    "snapshots",
    "documents",
    "prescription-attachments",
    "wellness-uploads",
    "nutrition-images",
    "story-assets",
    "commerce-media",
    "seller-documents",
}

_s3 = None

def _get_s3():
    global _s3

    if _s3 is None:
        _s3 = boto3.client(
            "s3",
            region_name=AWS_STORAGE_REGION,
        )

    return _s3


_NON_LOCAL_APP_ENVS = frozenset({"staging", "stage", "prod", "production"})
_LOCALHOST_HOSTS = frozenset({"localhost", "127.0.0.1", "::1", "[::1]"})


def is_non_local_env() -> bool:
    load_backend_env()
    return first_env("APP_ENV").lower() in _NON_LOCAL_APP_ENVS


def local_storage_enabled() -> bool:
    load_backend_env()
    explicit = first_env("LOCAL_STORAGE_ENABLED").lower()
    if is_non_local_env():
        if explicit in {"true", "1", "yes"}:
            raise RuntimeError(
                "LOCAL_STORAGE_ENABLED cannot be enabled in staging/production"
            )
        return False
    if explicit in {"true", "1", "yes"}:
        return True
    if explicit in {"false", "0", "no"}:
        return False
    return (
        first_env("APP_ENV").lower() == "local"
        and not (first_env("MEDIA_S3_BUCKET") or MEDIA_S3_BUCKET)
        and not (first_env("PRIVATE_S3_BUCKET") or PRIVATE_S3_BUCKET)
    )


def local_object_path(source_bucket: str, object_path: str) -> Path:
    key = storage_key(source_bucket, object_path)
    root = LOCAL_STORAGE_ROOT.resolve()
    target = (root / key).resolve()
    if target == root or not target.is_relative_to(root):
        raise ValueError("Invalid local storage path")
    return target


_LOCAL_MEDIA_EPHEMERAL_KEY = secrets.token_hex(32)


def _local_media_hmac_key() -> bytes:
    load_backend_env()
    secret = first_env("LOCAL_JWT_SECRET") or _LOCAL_MEDIA_EPHEMERAL_KEY
    return secret.encode("utf-8")


def _sign_local_media(method: str, source_bucket: str, object_path: str, expires_in: int) -> tuple[int, str]:
    clean_bucket = source_bucket.strip().strip("/")
    clean_path = unquote((object_path or "").strip().lstrip("/"))
    exp = int(time.time()) + max(1, int(expires_in))
    payload = f"{method.upper()}:{clean_bucket}:{clean_path}:{exp}".encode("utf-8")
    sig = hmac.new(_local_media_hmac_key(), payload, hashlib.sha256).hexdigest()
    return exp, sig


def verify_local_media_signature(
    method: str,
    source_bucket: str,
    object_path: str,
    exp: Optional[str],
    sig: Optional[str],
) -> bool:
    if not exp or not sig:
        return False
    try:
        exp_ts = int(exp)
    except (TypeError, ValueError):
        return False
    if exp_ts < int(time.time()):
        return False
    clean_bucket = source_bucket.strip().strip("/")
    clean_path = unquote((object_path or "").strip().lstrip("/"))
    payload = f"{method.upper()}:{clean_bucket}:{clean_path}:{exp_ts}".encode("utf-8")
    expected = hmac.new(_local_media_hmac_key(), payload, hashlib.sha256).hexdigest()
    return hmac.compare_digest(expected, str(sig))


def _local_media_url(
    source_bucket: str,
    object_path: str,
    *,
    method: str = "GET",
    private: bool = False,
    expires_in: int = 300,
) -> str:
    clean_bucket = quote(source_bucket.strip().strip("/"), safe="")
    clean_path = quote(unquote((object_path or "").strip().lstrip("/")), safe="/")
    base_url = f"{_require_api_base()}/local-media/{clean_bucket}/{clean_path}"
    if private or source_bucket in PRIVATE_SOURCE_BUCKETS:
        exp, sig = _sign_local_media(method, source_bucket, object_path, expires_in)
        return f"{base_url}?exp={exp}&sig={sig}"
    return base_url


def _require_bucket(private: bool) -> str:
    load_backend_env()
    if private:
        bucket = first_env("PRIVATE_S3_BUCKET") or PRIVATE_S3_BUCKET
        name = "PRIVATE_S3_BUCKET"
    else:
        bucket = first_env("MEDIA_S3_BUCKET") or MEDIA_S3_BUCKET
        name = "MEDIA_S3_BUCKET"
    if not bucket:
        raise RuntimeError(f"{name} is not configured")
    return bucket


def _require_api_base() -> str:
    load_backend_env()
    base = (first_env("PUBLIC_API_BASE_URL") or PUBLIC_API_BASE_URL).rstrip("/")
    if base:
        return base
    if local_storage_enabled():
        return "http://127.0.0.1:8000"
    raise RuntimeError("PUBLIC_API_BASE_URL is not configured")


def validate_storage_configuration() -> None:
    """Fail fast on invalid storage settings; never allow local fallback in staging/prod."""
    is_local = local_storage_enabled()
    if is_non_local_env():
        if is_local:
            raise RuntimeError("Local storage is forbidden in staging/production")
        _require_bucket(False)
        _require_bucket(True)
        base = _require_api_base()
        parsed = urlparse(base)
        host = (parsed.hostname or "").lower()
        if parsed.scheme != "https" or not parsed.netloc or host in _LOCALHOST_HOSTS:
            raise RuntimeError(
                "PUBLIC_API_BASE_URL must be a non-localhost https:// URL in staging/production"
            )
    elif not is_local:
        _require_bucket(False)
        _require_bucket(True)


def storage_key(source_bucket: str, object_path: str) -> str:
    source = (source_bucket or "").strip().strip("/")
    path = unquote((object_path or "").strip().lstrip("/"))
    if not source or not path:
        raise ValueError("source_bucket and object_path are required")
    return f"{source}/{path}"


def put_object_bytes(
    source_bucket: str,
    object_path: str,
    contents: bytes,
    content_type: str,
    *,
    private: bool,
) -> str:
    key = storage_key(source_bucket, object_path)
    if local_storage_enabled():
        target = local_object_path(source_bucket, object_path)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(contents)
        return key

    destination_bucket = _require_bucket(private)
    _get_s3().put_object(
        Bucket=destination_bucket,
        Key=key,
        Body=contents,
        ContentType=content_type,
        ServerSideEncryption="AES256",
    )
    return key


def list_objects(
    source_bucket: str,
    prefix: str = "",
    *,
    private: bool = False,
    limit: int = 200,
) -> list[dict]:
    """List objects under one logical storage source/prefix."""
    if limit < 1 or limit > 1000:
        raise ValueError("limit must be between 1 and 1000")

    normalized_prefix = (prefix or "").strip().strip("/")
    source = (source_bucket or "").strip().strip("/")
    if not source:
        raise ValueError("source_bucket is required")

    if local_storage_enabled():
        root = LOCAL_STORAGE_ROOT.resolve()
        bucket_dir = (root / source).resolve()
        if bucket_dir == root or not bucket_dir.is_relative_to(root):
            raise ValueError("Invalid local storage bucket")
        if not bucket_dir.is_dir():
            return []
        results = []
        for item in sorted(bucket_dir.rglob("*")):
            if not item.is_file():
                continue
            rel = item.relative_to(bucket_dir).as_posix()
            if normalized_prefix and not rel.startswith(normalized_prefix):
                continue
            stat = item.stat()
            results.append(
                {
                    "path": rel,
                    "size": stat.st_size,
                    "last_modified": datetime.fromtimestamp(
                        stat.st_mtime, tz=timezone.utc
                    ).isoformat(),
                }
            )
            if len(results) >= limit:
                break
        return results

    destination_bucket = _require_bucket(private)

    logical_prefix = storage_key(
        source_bucket,
        normalized_prefix,
    ) if normalized_prefix else f"{source}/"

    response = _get_s3().list_objects_v2(
        Bucket=destination_bucket,
        Prefix=logical_prefix,
        MaxKeys=limit,
    )

    results = []

    source_prefix = f"{source_bucket.strip().strip('/')}/"

    for item in response.get("Contents", []):
        key = str(item.get("Key") or "")

        if not key.startswith(source_prefix):
            continue

        object_path = key[len(source_prefix):]

        if not object_path:
            continue

        results.append(
            {
                "path": object_path,
                "size": item.get("Size"),
                "last_modified": (
                    item.get("LastModified").isoformat()
                    if item.get("LastModified")
                    else None
                ),
            }
        )

    return results


def delete_object(
    source_bucket: str,
    object_path: str,
    *,
    private: bool,
) -> None:
    if local_storage_enabled():
        local_object_path(source_bucket, object_path).unlink(missing_ok=True)
        return

    destination_bucket = _require_bucket(private)
    key = storage_key(source_bucket, object_path)
    _get_s3().delete_object(Bucket=destination_bucket, Key=key)


def get_object_bytes(
    source_bucket: str,
    object_path: str,
    *,
    private: bool,
    max_bytes: Optional[int] = None,
) -> bytes:
    if local_storage_enabled():
        target = local_object_path(source_bucket, object_path)
        if not target.is_file():
            raise FileNotFoundError(f"Local storage object not found: {source_bucket}/{object_path}")
        if max_bytes is not None and target.stat().st_size > max_bytes:
            raise ValueError(
                f"Object exceeds maximum allowed size of {max_bytes} bytes"
            )
        body = target.read_bytes()
        if max_bytes is not None and len(body) > max_bytes:
            raise ValueError(
                f"Object exceeds maximum allowed size of {max_bytes} bytes"
            )
        return body

    destination_bucket = _require_bucket(private)
    key = storage_key(source_bucket, object_path)

    response = _get_s3().get_object(Bucket=destination_bucket, Key=key)
    content_length = int(response.get("ContentLength") or 0)

    if max_bytes is not None and content_length > max_bytes:
        response["Body"].close()
        raise ValueError(
            f"Object exceeds maximum allowed size of {max_bytes} bytes"
        )

    body = response["Body"].read()

    if max_bytes is not None and len(body) > max_bytes:
        raise ValueError(
            f"Object exceeds maximum allowed size of {max_bytes} bytes"
        )

    return body


def private_object_head(source_bucket: str, object_path: str) -> dict:
    """Return trusted S3 metadata for an object in the configured private bucket."""
    if local_storage_enabled():
        target = local_object_path(source_bucket, object_path)
        if not target.is_file():
            raise FileNotFoundError(f"Local storage object not found: {source_bucket}/{object_path}")
        guessed_type, _ = mimetypes.guess_type(target.name)
        return {
            "ContentLength": target.stat().st_size,
            "ContentType": guessed_type or "application/octet-stream",
        }

    return _get_s3().head_object(
        Bucket=_require_bucket(True),
        Key=storage_key(source_bucket, object_path),
    )


def presigned_get_url(
    source_bucket: str,
    object_path: str,
    *,
    private: bool,
    expires_in: int = 300,
) -> str:
    if local_storage_enabled():
        target = local_object_path(source_bucket, object_path)
        if not target.is_file():
            raise FileNotFoundError(f"Local storage object not found: {source_bucket}/{object_path}")
        return _local_media_url(
            source_bucket,
            object_path,
            method="GET",
            private=private,
            expires_in=expires_in,
        )

    destination_bucket = _require_bucket(private)
    key = storage_key(source_bucket, object_path)

    s3 = _get_s3()

    # Head first so missing objects return 404 cleanly.
    s3.head_object(
        Bucket=destination_bucket,
        Key=key,
    )

    return s3.generate_presigned_url(
        "get_object",
        Params={
            "Bucket": destination_bucket,
            "Key": key,
        },
        ExpiresIn=expires_in,
    )


def public_media_api_url(source_bucket: str, object_path: str) -> str:
    if source_bucket not in PUBLIC_MEDIA_SOURCE_BUCKETS:
        raise ValueError(f"Bucket is not public media: {source_bucket}")

    return (
        f"{_require_api_base()}/api/v1/media/"
        f"{quote(source_bucket, safe='')}/"
        f"{quote(unquote(object_path.lstrip('/')), safe='/')}"
    )


def private_document_api_url(object_path: str) -> str:
    return (
        f"{_require_api_base()}/api/health/documents/file/"
        f"{quote(unquote(object_path.lstrip('/')), safe='/')}"
    )


def extract_object_path(reference: str, source_bucket: str) -> Optional[str]:
    """
    Resolve an object path from:
      * legacy Supabase public/signed URLs
      * HealthTribe API media/document URLs
      * bucket-prefixed S3-style keys
      * raw object paths
    """
    value = (reference or "").strip()
    if not value:
        return None

    parsed = urlparse(value)
    path = unquote(parsed.path if parsed.scheme else value).strip()

    candidates = (
        f"/storage/v1/object/public/{source_bucket}/",
        f"/storage/v1/object/sign/{source_bucket}/",
        f"/storage/v1/object/authenticated/{source_bucket}/",
        f"/api/v1/media/{source_bucket}/",
    )

    for marker in candidates:
        if marker in path:
            resolved = path.split(marker, 1)[1].lstrip("/")
            return resolved or None

    private_route_markers = {
        "story-assets": "/api/stories/assets/file/",
        "board-assets": "/api/v1/board/assets/file/",
        "documents": "/api/health/documents/file/",
        "snapshots": "/api/snapshots/file/",
        "nutrition-images": "/api/nutrition/images/file/",
        "prescription-attachments": "/api/experts/remarks/attachment/file/",
    }
    marker = private_route_markers.get(source_bucket)
    if marker and marker in path:
        resolved = path.split(marker, 1)[1].lstrip("/")
        return resolved or None

    bucket_prefix = f"{source_bucket}/"
    stripped = path.lstrip("/")
    if stripped.startswith(bucket_prefix):
        stripped = stripped[len(bucket_prefix):]

    return stripped or None


def normalize_private_asset_reference(
    reference: Optional[str],
    source_bucket: str,
) -> str:
    """Resolve a legacy URL or portable key in a private bucket to its API URL."""
    value = str(reference or "").strip()
    if not value:
        return ""
    object_path = extract_object_path(value, source_bucket)
    if not object_path:
        return value
    return private_asset_api_url(source_bucket, object_path)


def normalize_public_media_reference(
    reference: str,
    preferred_source_bucket: str = "media",
) -> str:
    value = (reference or "").strip()
    if not value:
        return ""

    parsed = urlparse(value)
    decoded_path = unquote(parsed.path if parsed.scheme else value)

    # If the old URL carries its Supabase bucket name, preserve it.
    marker = "/storage/v1/object/public/"
    if marker in decoded_path:
        remainder = decoded_path.split(marker, 1)[1].lstrip("/")
        if "/" in remainder:
            source_bucket, object_path = remainder.split("/", 1)
            if source_bucket in PUBLIC_MEDIA_SOURCE_BUCKETS:
                return public_media_api_url(source_bucket, object_path)

    object_path = extract_object_path(value, preferred_source_bucket)
    if object_path:
        try:
            return public_media_api_url(preferred_source_bucket, object_path)
        except ValueError:
            pass

    return value


def resolve_storage_reference(reference: str) -> Optional[tuple[str, str]]:
    """Resolve an explicit HealthTribe API or legacy Supabase storage reference."""
    value = (reference or "").strip()
    if not value:
        return None

    parsed = urlparse(value)
    path = unquote(parsed.path if parsed.scheme else value)

    markers = (
        "/storage/v1/object/public/",
        "/storage/v1/object/sign/",
        "/storage/v1/object/authenticated/",
        "/api/v1/media/",
    )
    for marker in markers:
        if marker in path:
            remainder = path.split(marker, 1)[1].lstrip("/")
            if "/" not in remainder:
                return None
            source_bucket, object_path = remainder.split("/", 1)
            if source_bucket in PUBLIC_MEDIA_SOURCE_BUCKETS or source_bucket in PRIVATE_SOURCE_BUCKETS:
                return source_bucket, object_path

    marker = "/api/bug-reports/screenshots/file/"
    if marker in path:
        object_path = path.split(marker, 1)[1].lstrip("/")
        return ("bug-screenshots", object_path) if object_path else None

    marker = "/api/health/documents/file/"
    if marker in path:
        object_path = path.split(marker, 1)[1].lstrip("/")
        return ("documents", object_path) if object_path else None

    return None


def private_bug_screenshot_api_url(object_path: str) -> str:
    return (
        f"{_require_api_base()}/api/bug-reports/screenshots/file/"
        f"{quote(unquote(object_path.lstrip('/')), safe='/')}"
    )


def expert_shared_document_api_url(
    document_id: str,
) -> str:
    return (
        f"{_require_api_base()}"
        f"/api/experts/expert/shared-documents/file/"
        f"{quote(unquote(str(document_id).strip()), safe='')}"
    )


def private_asset_api_url(source_bucket: str, object_path: str) -> str:
    if source_bucket not in PRIVATE_SOURCE_BUCKETS:
        raise ValueError(f"Bucket is not private storage: {source_bucket}")

    route_map = {
        "board-assets": "/api/v1/board/assets/file/",
        "snapshots": "/api/snapshots/file/",
        "nutrition-images": "/api/nutrition/images/file/",
        "story-assets": "/api/stories/assets/file/",
        "prescription-attachments": "/api/experts/remarks/attachment/file/",
    }
    route = route_map.get(source_bucket)
    if not route:
        raise ValueError(f"No private API route configured for bucket: {source_bucket}")

    return (
        f"{_require_api_base()}{route}"
        f"{quote(unquote(object_path.lstrip('/')), safe='/')}"
    )


def presigned_put_url(
    source_bucket: str,
    object_path: str,
    content_type: str,
    *,
    private: bool,
    expires_in: int = 300,
) -> str:
    if local_storage_enabled():
        local_object_path(source_bucket, object_path)
        return _local_media_url(
            source_bucket,
            object_path,
            method="PUT",
            private=private,
            expires_in=expires_in,
        )

    destination_bucket = _require_bucket(private)
    key = storage_key(source_bucket, object_path)
    return _get_s3().generate_presigned_url(
        "put_object",
        Params={
            "Bucket": destination_bucket,
            "Key": key,
            "ContentType": content_type,
            "ServerSideEncryption": "AES256",
        },
        ExpiresIn=expires_in,
    )


def list_objects(
    source_bucket: str,
    *,
    private: bool,
    prefix: str = "",
) -> list[str]:
    """List relative object paths inside source_bucket (read-only)."""
    clean_prefix = prefix.strip("/")
    if local_storage_enabled():
        root = local_object_path(source_bucket, "_").parent
        if not root.exists():
            return []
        results: list[str] = []
        for file_path in root.rglob("*"):
            if not file_path.is_file():
                continue
            rel = file_path.relative_to(root).as_posix()
            if not clean_prefix or rel.startswith(clean_prefix):
                results.append(rel)
        return sorted(results)

    destination_bucket = _require_bucket(private)
    bucket_prefix = f"{source_bucket}/"
    s3_prefix = f"{bucket_prefix}{clean_prefix}" if clean_prefix else bucket_prefix
    paginator = _get_s3().get_paginator("list_objects_v2")
    results = []
    for page in paginator.paginate(Bucket=destination_bucket, Prefix=s3_prefix):
        for obj in page.get("Contents") or []:
            key = str(obj.get("Key") or "")
            if key.startswith(bucket_prefix):
                rel = key[len(bucket_prefix):]
                if rel:
                    results.append(rel)
    return sorted(results)


def is_not_found(error: Exception) -> bool:
    if isinstance(error, FileNotFoundError):
        return True
    if not isinstance(error, ClientError):
        return False

    code = str(error.response.get("Error", {}).get("Code", ""))
    return code in {"404", "NoSuchKey", "NotFound"}
