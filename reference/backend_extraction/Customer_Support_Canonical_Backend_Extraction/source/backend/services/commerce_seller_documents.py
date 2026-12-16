"""Service layer for Phase O.4 — Secure Seller Document Management."""
from __future__ import annotations

from typing import Any, Optional

from fastapi import UploadFile
from starlette.concurrency import run_in_threadpool

from repositories import commerce_seller_documents as repo
from repositories.commerce_catalog import CommerceValidationError
from services.commerce_field_validators import SERVER_MAX_FILE_SIZE_BYTES
from services.commerce_inventory import _canonical_user_id


async def read_bounded_upload(
    file: UploadFile,
    *,
    max_bytes: int = SERVER_MAX_FILE_SIZE_BYTES,
) -> bytes:
    """Read an UploadFile in 64KB chunks and fail immediately if size exceeds max_bytes."""
    chunks: list[bytes] = []
    total = 0
    while True:
        chunk = await file.read(65536)
        if not chunk:
            break
        total += len(chunk)
        if total > max_bytes:
            raise CommerceValidationError(
                "SELLER_DOC_TOO_LARGE",
                f"Uploaded file exceeds maximum allowed size of {max_bytes} bytes",
            )
        chunks.append(chunk)
    return b"".join(chunks)


async def upload_document(
    application_id: str,
    user_id: str,
    *,
    field_code: str,
    expected_version: int,
    file: UploadFile,
    group_code: Optional[str] = None,
    repeatable_item_id: Optional[str] = None,
    expiry_date: Optional[str] = None,
) -> dict[str, Any]:
    contents = await read_bounded_upload(file)
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(
        repo.upload_or_replace_document,
        application_id,
        canonical_user,
        field_code=field_code,
        expected_version=expected_version,
        filename=file.filename,
        mime_type=file.content_type,
        contents=contents,
        group_code=group_code,
        repeatable_item_id=repeatable_item_id,
        expiry_date=expiry_date,
    )


async def replace_document(
    application_id: str,
    document_id: str,
    user_id: str,
    *,
    field_code: str,
    expected_version: int,
    file: UploadFile,
    group_code: Optional[str] = None,
    repeatable_item_id: Optional[str] = None,
    expiry_date: Optional[str] = None,
) -> dict[str, Any]:
    contents = await read_bounded_upload(file)
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(
        repo.upload_or_replace_document,
        application_id,
        canonical_user,
        field_code=field_code,
        expected_version=expected_version,
        filename=file.filename,
        mime_type=file.content_type,
        contents=contents,
        group_code=group_code,
        repeatable_item_id=repeatable_item_id,
        expiry_date=expiry_date,
        replace_document_id=document_id,
    )


async def list_documents(
    application_id: str,
    user_id: str,
    *,
    include_history: bool = False,
    field_code: Optional[str] = None,
) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(
        repo.list_application_documents,
        application_id,
        canonical_user,
        include_history=include_history,
        field_code=field_code,
    )


async def get_document(application_id: str, document_id: str, user_id: str) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(repo.get_application_document, application_id, document_id, canonical_user)


async def authorize_download(application_id: str, document_id: str, user_id: str) -> dict[str, str]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(repo.authorize_document_download, application_id, document_id, canonical_user)


async def delete_document(
    application_id: str,
    document_id: str,
    user_id: str,
    *,
    expected_version: int,
) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(
        repo.delete_application_document,
        application_id,
        document_id,
        canonical_user,
        expected_version=expected_version,
    )
