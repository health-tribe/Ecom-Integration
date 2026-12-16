"""Admin API router for Phase O.3A — Dynamic Seller Registration Form Foundation.

Exposes admin-only CRUD for DRAFT form versions, sections, fields, ordering, and audit logs.
Publication, applicant submission, document upload, and approval workflows are deferred to O.3B+.
"""
from __future__ import annotations

from typing import Optional
from uuid import UUID

from fastapi import APIRouter, Depends, Query

from repositories.commerce_catalog import CommerceError
from routers.admin import require_admin_role
from routers.commerce_admin_catalog import (
    _AUTH_RESPONSES,
    _CREATE_WITH_REF_RESPONSES,
    _MUTATE_RESPONSES,
    _READ_ITEM_RESPONSES,
    _raise_http,
)
from schemas.commerce_seller_form import (
    SellerFormAuditEntityType,
    SellerFormDraftCreate,
    SellerFormDraftUpdate,
    SellerFormFieldCreate,
    SellerFormFieldReorderRequest,
    SellerFormFieldUpdate,
    SellerFormPreviewRequest,
    SellerFormPublishRequest,
    SellerFormSectionCreate,
    SellerFormSectionReorderRequest,
    SellerFormSectionUpdate,
    SellerFormStatus,
)
from services import commerce_seller_form as svc

router = APIRouter(responses=_AUTH_RESPONSES)


@router.get("/metadata")
async def get_seller_form_metadata(
    _admin_id: str = Depends(require_admin_role),
):
    return svc.get_form_metadata()


@router.post("/drafts", status_code=201, responses=_CREATE_WITH_REF_RESPONSES)
async def create_seller_form_draft(
    body: SellerFormDraftCreate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.create_draft_version(
            admin_id,
            form_code=body.form_code,
            title=body.title,
            description=body.description,
            clone_from_version_id=str(body.clone_from_version_id) if body.clone_from_version_id else None,
            reason=body.reason,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/versions")
async def list_seller_form_versions(
    form_code: Optional[str] = Query(default=None, min_length=2, max_length=64),
    status: Optional[SellerFormStatus] = Query(default=None),
    limit: int = Query(default=50, ge=1, le=200),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.list_form_versions(
            form_code=form_code,
            status=status,
            limit=limit,
            offset=offset,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/versions/{version_id}", responses=_READ_ITEM_RESPONSES)
async def get_seller_form_version(
    version_id: UUID,
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.get_form_version(str(version_id))
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/versions/{version_id}", responses=_MUTATE_RESPONSES)
async def update_seller_form_draft(
    version_id: UUID,
    body: SellerFormDraftUpdate,
    admin_id: str = Depends(require_admin_role),
):
    patch = body.model_dump(exclude_unset=True)
    patch.pop("expected_version_lock", None)
    reason = patch.pop("reason", None)
    try:
        return await svc.update_draft_version(
            str(version_id),
            admin_id,
            expected_version_lock=body.expected_version_lock,
            patch=patch,
            reason=reason,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/versions/{version_id}/audit", responses=_READ_ITEM_RESPONSES)
async def list_seller_form_audit_logs(
    version_id: UUID,
    entity_type: Optional[SellerFormAuditEntityType] = Query(default=None),
    entity_id: Optional[UUID] = Query(default=None),
    limit: int = Query(default=50, ge=1, le=200),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.list_audit_logs(
            str(version_id),
            entity_type=entity_type,
            entity_id=str(entity_id) if entity_id else None,
            limit=limit,
            offset=offset,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/versions/{version_id}/preview", responses=_READ_ITEM_RESPONSES)
async def preview_seller_form_version(
    version_id: UUID,
    body: SellerFormPreviewRequest,
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.preview_form_version(
            str(version_id),
            answers=body.answers,
            as_of_date=body.as_of_date,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/versions/{version_id}/publish", responses=_MUTATE_RESPONSES)
async def publish_seller_form_version(
    version_id: UUID,
    body: SellerFormPublishRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.publish_draft_version(
            str(version_id),
            admin_id,
            expected_version_lock=body.expected_version_lock,
            reason=body.reason,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/versions/{version_id}/sections", status_code=201, responses=_CREATE_WITH_REF_RESPONSES)
async def create_seller_form_section(
    version_id: UUID,
    body: SellerFormSectionCreate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.create_section(
            str(version_id),
            admin_id,
            expected_version_lock=body.expected_version_lock,
            section_code=body.section_code,
            title=body.title,
            description=body.description,
            display_order=body.display_order,
            is_enabled=body.is_enabled,
            visibility_rule_json=body.visibility_rule_json,
            reason=body.reason,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.put("/versions/{version_id}/sections/reorder", responses=_MUTATE_RESPONSES)
async def reorder_seller_form_sections(
    version_id: UUID,
    body: SellerFormSectionReorderRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.reorder_sections(
            str(version_id),
            admin_id,
            expected_version_lock=body.expected_version_lock,
            section_ids=[str(sid) for sid in body.section_ids],
            reason=body.reason,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/versions/{version_id}/sections/{section_id}", responses=_MUTATE_RESPONSES)
async def update_seller_form_section(
    version_id: UUID,
    section_id: UUID,
    body: SellerFormSectionUpdate,
    admin_id: str = Depends(require_admin_role),
):
    patch = body.model_dump(exclude_unset=True)
    patch.pop("expected_version_lock", None)
    reason = patch.pop("reason", None)
    try:
        return await svc.update_section(
            str(version_id),
            str(section_id),
            admin_id,
            expected_version_lock=body.expected_version_lock,
            patch=patch,
            reason=reason,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.delete("/versions/{version_id}/sections/{section_id}", responses=_MUTATE_RESPONSES)
async def delete_seller_form_section(
    version_id: UUID,
    section_id: UUID,
    expected_version_lock: int = Query(..., ge=1),
    reason: Optional[str] = Query(default=None, max_length=500),
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.delete_section(
            str(version_id),
            str(section_id),
            admin_id,
            expected_version_lock=expected_version_lock,
            reason=reason,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/versions/{version_id}/fields", status_code=201, responses=_CREATE_WITH_REF_RESPONSES)
async def create_seller_form_field(
    version_id: UUID,
    body: SellerFormFieldCreate,
    admin_id: str = Depends(require_admin_role),
):
    payload = body.model_dump()
    payload["options_json"] = [o.model_dump() for o in body.options_json]
    payload.pop("expected_version_lock", None)
    reason = payload.pop("reason", None)
    try:
        return await svc.create_field(
            str(version_id),
            admin_id,
            expected_version_lock=body.expected_version_lock,
            payload=payload,
            reason=reason,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.put("/versions/{version_id}/sections/{section_id}/fields/reorder", responses=_MUTATE_RESPONSES)
async def reorder_seller_form_fields(
    version_id: UUID,
    section_id: UUID,
    body: SellerFormFieldReorderRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.reorder_fields(
            str(version_id),
            str(section_id),
            admin_id,
            expected_version_lock=body.expected_version_lock,
            parent_field_id=str(body.parent_field_id) if body.parent_field_id else None,
            field_ids=[str(fid) for fid in body.field_ids],
            reason=body.reason,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/versions/{version_id}/fields/{field_id}", responses=_MUTATE_RESPONSES)
async def update_seller_form_field(
    version_id: UUID,
    field_id: UUID,
    body: SellerFormFieldUpdate,
    admin_id: str = Depends(require_admin_role),
):
    patch = body.model_dump(exclude_unset=True)
    if "options_json" in patch and body.options_json is not None:
        patch["options_json"] = [o.model_dump() for o in body.options_json]
    patch.pop("expected_version_lock", None)
    reason = patch.pop("reason", None)
    try:
        return await svc.update_field(
            str(version_id),
            str(field_id),
            admin_id,
            expected_version_lock=body.expected_version_lock,
            patch=patch,
            reason=reason,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.delete("/versions/{version_id}/fields/{field_id}", responses=_MUTATE_RESPONSES)
async def delete_seller_form_field(
    version_id: UUID,
    field_id: UUID,
    expected_version_lock: int = Query(..., ge=1),
    reason: Optional[str] = Query(default=None, max_length=500),
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.delete_field(
            str(version_id),
            str(field_id),
            admin_id,
            expected_version_lock=expected_version_lock,
            reason=reason,
        )
    except CommerceError as exc:
        _raise_http(exc)
