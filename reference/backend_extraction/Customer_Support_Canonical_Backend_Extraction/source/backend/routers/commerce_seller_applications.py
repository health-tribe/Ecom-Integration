"""Applicant API router for Phase O.3C & O.4 — Seller Registration Applications & Secure Documents.

Uses existing JWT authentication (`get_current_user`) and canonical identity resolution.
Enforces strict applicant ownership, optimistic locking, AES-256-GCM encryption of restricted
and personal answers, private document upload/scanning, and blocks final submission until
Phase O.4+ identity-verification prerequisites are enabled.
"""
from __future__ import annotations

from typing import Optional
from uuid import UUID

from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, UploadFile
from fastapi.responses import FileResponse, RedirectResponse

from core.auth_deps import get_current_user
from integrations.storage import is_not_found, local_object_path, local_storage_enabled, presigned_get_url
from repositories.commerce_catalog import CommerceError
from routers.commerce_admin_catalog import (
    _AUTH_RESPONSES,
    _CREATE_WITH_REF_RESPONSES,
    _MUTATE_RESPONSES,
    _READ_ITEM_RESPONSES,
    _raise_http,
)
from schemas.commerce_seller_applications import (
    SellerApplicationCreate,
    SellerApplicationDraftUpdate,
    SellerApplicationSubmitRequest,
)
from services import commerce_seller_applications as svc
from services import commerce_seller_documents as doc_svc

router = APIRouter(responses=_AUTH_RESPONSES)


@router.get("/form", responses=_READ_ITEM_RESPONSES)
async def get_active_seller_registration_form(
    form_code: str = Query(default="seller_registration", min_length=2, max_length=64),
    _user_id: str = Depends(get_current_user),
):
    try:
        return await svc.get_active_published_form(form_code)
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/applications", status_code=201, responses=_CREATE_WITH_REF_RESPONSES)
async def create_seller_application(
    body: SellerApplicationCreate,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.create_application(
            user_id,
            form_code=body.form_code,
            initial_answers=body.answers,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/applications")
async def list_my_seller_applications(
    limit: int = Query(default=50, ge=1, le=200),
    offset: int = Query(default=0, ge=0),
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.list_applicant_applications(user_id, limit=limit, offset=offset)
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/applications/{application_id}", responses=_READ_ITEM_RESPONSES)
async def get_my_seller_application(
    application_id: UUID,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.get_applicant_application(str(application_id), user_id)
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/applications/{application_id}/form", responses=_READ_ITEM_RESPONSES)
async def get_my_seller_application_pinned_form(
    application_id: UUID,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.get_pinned_application_form(str(application_id), user_id)
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/applications/{application_id}", responses=_MUTATE_RESPONSES)
async def update_my_seller_application_draft(
    application_id: UUID,
    body: SellerApplicationDraftUpdate,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.update_draft_application(
            str(application_id),
            user_id,
            expected_version=body.expected_version,
            partial_answers=body.answers,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/applications/{application_id}/validate", responses=_READ_ITEM_RESPONSES)
async def validate_my_seller_application(
    application_id: UUID,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.validate_application(str(application_id), user_id)
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/applications/{application_id}/submit", responses=_MUTATE_RESPONSES)
async def submit_my_seller_application(
    application_id: UUID,
    body: SellerApplicationSubmitRequest,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.submit_application(
            str(application_id),
            user_id,
            expected_version=body.expected_version,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/applications/{application_id}/audit", responses=_READ_ITEM_RESPONSES)
async def list_my_seller_application_audit(
    application_id: UUID,
    limit: int = Query(default=50, ge=1, le=200),
    offset: int = Query(default=0, ge=0),
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.list_application_audit_logs(
            str(application_id),
            user_id,
            limit=limit,
            offset=offset,
        )
    except CommerceError as exc:
        _raise_http(exc)


# ---------------------------------------------------------------------------
# Phase O.4 — Secure Seller Document Management
# ---------------------------------------------------------------------------

@router.post("/applications/{application_id}/documents", status_code=201, responses=_MUTATE_RESPONSES)
async def upload_seller_application_document(
    application_id: UUID,
    file: UploadFile = File(...),
    field_code: str = Form(..., min_length=2, max_length=64),
    expected_version: int = Form(..., ge=1),
    group_code: Optional[str] = Form(default=None, min_length=2, max_length=64),
    repeatable_item_id: Optional[str] = Form(default=None, min_length=1, max_length=64),
    expiry_date: Optional[str] = Form(default=None, max_length=16),
    user_id: str = Depends(get_current_user),
):
    try:
        return await doc_svc.upload_document(
            str(application_id),
            user_id,
            field_code=field_code.strip(),
            expected_version=expected_version,
            file=file,
            group_code=group_code.strip() if group_code else None,
            repeatable_item_id=repeatable_item_id.strip() if repeatable_item_id else None,
            expiry_date=expiry_date,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/applications/{application_id}/documents", responses=_READ_ITEM_RESPONSES)
async def list_seller_application_documents(
    application_id: UUID,
    include_history: bool = Query(default=False),
    field_code: Optional[str] = Query(default=None, min_length=2, max_length=64),
    user_id: str = Depends(get_current_user),
):
    try:
        return await doc_svc.list_documents(
            str(application_id),
            user_id,
            include_history=include_history,
            field_code=field_code,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/applications/{application_id}/documents/{document_id}", responses=_READ_ITEM_RESPONSES)
async def get_seller_application_document(
    application_id: UUID,
    document_id: UUID,
    user_id: str = Depends(get_current_user),
):
    try:
        return await doc_svc.get_document(str(application_id), str(document_id), user_id)
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/applications/{application_id}/documents/{document_id}/download", responses=_READ_ITEM_RESPONSES)
async def download_seller_application_document(
    application_id: UUID,
    document_id: UUID,
    user_id: str = Depends(get_current_user),
):
    try:
        meta = await doc_svc.authorize_download(str(application_id), str(document_id), user_id)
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


@router.put("/applications/{application_id}/documents/{document_id}/replace", responses=_MUTATE_RESPONSES)
async def replace_seller_application_document(
    application_id: UUID,
    document_id: UUID,
    file: UploadFile = File(...),
    field_code: str = Form(..., min_length=2, max_length=64),
    expected_version: int = Form(..., ge=1),
    group_code: Optional[str] = Form(default=None, min_length=2, max_length=64),
    repeatable_item_id: Optional[str] = Form(default=None, min_length=1, max_length=64),
    expiry_date: Optional[str] = Form(default=None, max_length=16),
    user_id: str = Depends(get_current_user),
):
    try:
        return await doc_svc.replace_document(
            str(application_id),
            str(document_id),
            user_id,
            field_code=field_code.strip(),
            expected_version=expected_version,
            file=file,
            group_code=group_code.strip() if group_code else None,
            repeatable_item_id=repeatable_item_id.strip() if repeatable_item_id else None,
            expiry_date=expiry_date,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.delete("/applications/{application_id}/documents/{document_id}", responses=_MUTATE_RESPONSES)
async def delete_seller_application_document(
    application_id: UUID,
    document_id: UUID,
    expected_version: int = Query(..., ge=1),
    user_id: str = Depends(get_current_user),
):
    try:
        return await doc_svc.delete_document(
            str(application_id),
            str(document_id),
            user_id,
            expected_version=expected_version,
        )
    except CommerceError as exc:
        _raise_http(exc)
