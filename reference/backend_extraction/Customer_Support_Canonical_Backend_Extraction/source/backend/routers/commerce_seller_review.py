"""Admin router for Phase O.5 — Seller Application Review & Verification.

Protected by `Depends(require_admin_role)`. Does NOT activate commerce_sellers.
"""
from __future__ import annotations

import os
from typing import Optional
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query
from fastapi.responses import FileResponse, JSONResponse, RedirectResponse
from starlette.concurrency import run_in_threadpool

from integrations.storage import is_not_found, local_object_path, local_storage_enabled, presigned_get_url
from repositories.commerce_catalog import CommerceError
from routers.admin import require_admin_role
from services.commerce_catalog import _canonical_admin_id
from routers.commerce_admin_catalog import (
    _AUTH_RESPONSES,
    _MUTATE_RESPONSES,
    _READ_ITEM_RESPONSES,
    _raise_http,
)
from schemas.commerce_seller_review import (
    AdminApproveApplicationRequest,
    AdminRejectApplicationRequest,
    AdminRequestCorrectionsRequest,
    AdminSensitiveRevealRequest,
    AdminStartReviewRequest,
    AdminVerificationUpdateRequest,
)
from services import commerce_seller_review as svc

router = APIRouter(responses=_AUTH_RESPONSES)


async def require_sensitive_reveal_permission(
    admin_id: str = Depends(require_admin_role),
) -> str:
    """Dedicated default-deny permission gate for revealing decrypted seller PII/secrets."""
    allowlist_raw = (os.environ.get("SELLER_SENSITIVE_REVEAL_ADMIN_IDS") or "").strip()
    if not allowlist_raw:
        raise HTTPException(
            status_code=403,
            detail={
                "code": "SELLER_REVIEW_REVEAL_FORBIDDEN",
                "message": "Sensitive-field reveal permission is not configured (default-deny)",
            },
        )
    allowed = {x.strip().lower() for x in allowlist_raw.split(",") if x.strip()}
    canonical_admin = await run_in_threadpool(_canonical_admin_id, admin_id)
    if canonical_admin.lower() not in allowed:
        raise HTTPException(
            status_code=403,
            detail={
                "code": "SELLER_REVIEW_REVEAL_FORBIDDEN",
                "message": "Admin does not hold sensitive-field reveal permission",
            },
        )
    return admin_id


@router.get("")
async def list_seller_applications_admin(
    status: Optional[str] = Query(default=None),
    form_code: Optional[str] = Query(default=None),
    form_version_number: Optional[int] = Query(default=None, ge=1),
    applicant_user_id: Optional[UUID] = Query(default=None),
    q: Optional[str] = Query(default=None, max_length=120),
    limit: int = Query(default=50, ge=1, le=200),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.list_admin_applications(
            status=status,
            form_code=form_code,
            form_version_number=form_version_number,
            applicant_user_id=str(applicant_user_id) if applicant_user_id else None,
            q=q,
            limit=limit,
            offset=offset,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/{application_id}", responses=_READ_ITEM_RESPONSES)
async def get_seller_application_detail_admin(
    application_id: UUID,
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.get_admin_application_detail(str(application_id))
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/{application_id}/reveal", responses=_READ_ITEM_RESPONSES)
async def reveal_seller_application_sensitive_field_admin(
    application_id: UUID,
    body: AdminSensitiveRevealRequest,
    admin_id: str = Depends(require_sensitive_reveal_permission),
):
    try:
        data = await svc.reveal_sensitive_field(
            str(application_id),
            admin_id,
            field_path=body.field_path,
            reason=body.reason,
        )
        return JSONResponse(
            content=data,
            headers={"Cache-Control": "private, no-store", "Pragma": "no-cache"},
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.put("/{application_id}/verifications", responses=_MUTATE_RESPONSES)
async def update_seller_application_verification_admin(
    application_id: UUID,
    body: AdminVerificationUpdateRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.upsert_verification(
            str(application_id),
            admin_id,
            target_type=body.target_type,
            field_path=body.field_path,
            status=body.status,
            document_id=str(body.document_id) if body.document_id else None,
            notes=body.notes,
            expected_version=body.expected_version,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/{application_id}/verifications/history", responses=_READ_ITEM_RESPONSES)
async def list_seller_application_verification_history_admin(
    application_id: UUID,
    limit: int = Query(default=50, ge=1, le=200),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.list_verification_history(str(application_id), limit=limit, offset=offset)
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/{application_id}/start-review", responses=_MUTATE_RESPONSES)
async def start_seller_application_review_admin(
    application_id: UUID,
    body: AdminStartReviewRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.start_application_review(
            str(application_id),
            admin_id,
            expected_version=body.expected_version,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/{application_id}/request-corrections", responses=_MUTATE_RESPONSES)
async def request_seller_application_corrections_admin(
    application_id: UUID,
    body: AdminRequestCorrectionsRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.request_application_corrections(
            str(application_id),
            admin_id,
            expected_version=body.expected_version,
            reason=body.reason,
            items=[it.model_dump() for it in body.items],
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/{application_id}/reject", responses=_MUTATE_RESPONSES)
async def reject_seller_application_admin(
    application_id: UUID,
    body: AdminRejectApplicationRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.reject_application(
            str(application_id),
            admin_id,
            expected_version=body.expected_version,
            reason=body.reason,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/{application_id}/approve", responses=_MUTATE_RESPONSES)
async def approve_seller_application_admin(
    application_id: UUID,
    body: AdminApproveApplicationRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.approve_application(
            str(application_id),
            admin_id,
            expected_version=body.expected_version,
            seller_code=body.seller_code,
            display_name=body.display_name,
            default_inventory_authority=body.default_inventory_authority,
            default_fulfilment_mode=body.default_fulfilment_mode,
            notes=body.notes,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/{application_id}/documents/{document_id}/download", responses=_READ_ITEM_RESPONSES)
async def download_seller_application_document_admin(
    application_id: UUID,
    document_id: UUID,
    admin_id: str = Depends(require_admin_role),
):
    try:
        meta = await svc.authorize_admin_document_download(str(application_id), str(document_id), admin_id)
    except CommerceError as exc:
        _raise_http(exc)

    headers = {
        "Cache-Control": "private, no-store",
        "X-Content-Type-Options": "nosniff",
        "Content-Disposition": f'attachment; filename="{meta["original_filename"]}"',
    }
    if local_storage_enabled():
        target = local_object_path(meta["storage_bucket"], meta["storage_object_path"])
        if not target.is_file():
            raise HTTPException(status_code=404, detail="Document file not found")
        return FileResponse(target, media_type=meta["mime_type"], headers=headers)
    try:
        url = presigned_get_url(meta["storage_bucket"], meta["storage_object_path"], private=True)
    except Exception as exc:
        if is_not_found(exc):
            raise HTTPException(status_code=404, detail="Document file not found") from exc
        raise
    return RedirectResponse(url=url, status_code=307, headers={"Cache-Control": "private, no-store"})
