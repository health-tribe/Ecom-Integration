"""Service layer for Phase O.5 — Admin Application Review & Verification."""
from __future__ import annotations

from typing import Any, Optional

from starlette.concurrency import run_in_threadpool

from repositories import commerce_seller_review as repo
from services.commerce_catalog import _canonical_admin_id


async def list_admin_applications(
    *,
    status: Optional[str] = None,
    form_code: Optional[str] = None,
    form_version_number: Optional[int] = None,
    applicant_user_id: Optional[str] = None,
    q: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    return await run_in_threadpool(
        repo.list_admin_applications,
        status=status,
        form_code=form_code,
        form_version_number=form_version_number,
        applicant_user_id=applicant_user_id,
        q=q,
        limit=limit,
        offset=offset,
    )


async def get_admin_application_detail(application_id: str) -> dict[str, Any]:
    return await run_in_threadpool(repo.get_admin_application_detail, application_id)


async def reveal_sensitive_field(
    application_id: str,
    admin_user_id: str,
    *,
    field_path: str,
    reason: str,
) -> dict[str, Any]:
    canonical_admin = await run_in_threadpool(_canonical_admin_id, admin_user_id)
    return await run_in_threadpool(
        repo.reveal_sensitive_field,
        application_id,
        canonical_admin,
        field_path=field_path,
        reason=reason,
    )


async def upsert_verification(
    application_id: str,
    admin_user_id: str,
    *,
    target_type: str,
    field_path: str,
    status: str,
    document_id: Optional[str] = None,
    notes: Optional[str] = None,
    expected_version: Optional[int] = None,
) -> dict[str, Any]:
    canonical_admin = await run_in_threadpool(_canonical_admin_id, admin_user_id)
    return await run_in_threadpool(
        repo.upsert_verification,
        application_id,
        canonical_admin,
        target_type=target_type,
        field_path=field_path,
        status=status,
        document_id=document_id,
        notes=notes,
        expected_version=expected_version,
    )


async def list_verification_history(application_id: str, *, limit: int = 50, offset: int = 0) -> dict[str, Any]:
    return await run_in_threadpool(repo.list_verification_history, application_id, limit=limit, offset=offset)


async def start_application_review(application_id: str, admin_user_id: str, *, expected_version: int) -> dict[str, Any]:
    canonical_admin = await run_in_threadpool(_canonical_admin_id, admin_user_id)
    return await run_in_threadpool(repo.start_application_review, application_id, canonical_admin, expected_version=expected_version)


async def request_application_corrections(
    application_id: str,
    admin_user_id: str,
    *,
    expected_version: int,
    reason: str,
    items: list[dict[str, Any]],
) -> dict[str, Any]:
    canonical_admin = await run_in_threadpool(_canonical_admin_id, admin_user_id)
    return await run_in_threadpool(
        repo.request_application_corrections,
        application_id,
        canonical_admin,
        expected_version=expected_version,
        reason=reason,
        items=items,
    )


async def reject_application(
    application_id: str,
    admin_user_id: str,
    *,
    expected_version: int,
    reason: str,
) -> dict[str, Any]:
    canonical_admin = await run_in_threadpool(_canonical_admin_id, admin_user_id)
    return await run_in_threadpool(
        repo.reject_application,
        application_id,
        canonical_admin,
        expected_version=expected_version,
        reason=reason,
    )


async def approve_application(
    application_id: str,
    admin_user_id: str,
    *,
    expected_version: int,
    seller_code: Optional[str] = None,
    display_name: Optional[str] = None,
    default_inventory_authority: str = "LOCAL",
    default_fulfilment_mode: str = "PARTNER",
    notes: Optional[str] = None,
) -> dict[str, Any]:
    canonical_admin = await run_in_threadpool(_canonical_admin_id, admin_user_id)
    return await run_in_threadpool(
        repo.approve_application,
        application_id,
        canonical_admin,
        expected_version=expected_version,
        seller_code=seller_code,
        display_name=display_name,
        default_inventory_authority=default_inventory_authority,
        default_fulfilment_mode=default_fulfilment_mode,
        notes=notes,
    )


async def authorize_admin_document_download(
    application_id: str,
    document_id: str,
    admin_user_id: str,
) -> dict[str, str]:
    canonical_admin = await run_in_threadpool(_canonical_admin_id, admin_user_id)
    return await run_in_threadpool(repo.authorize_admin_document_download, application_id, document_id, canonical_admin)
