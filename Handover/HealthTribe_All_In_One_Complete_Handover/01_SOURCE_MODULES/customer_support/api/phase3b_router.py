"""FastAPI route registration for Phase 3B Evidence Storage, Quarantine & Staging (Python 3.9)."""
from typing import Any, Callable, Dict

from fastapi import APIRouter, Depends, HTTPException, Query, Response

from customer_support.api.phase3b_schemas import (
    AttachmentDownloadResponse,
    AttachmentUploadRequestBody,
    AttachmentUploadResponse,
    LegalHoldBody,
    ScanResultBody,
    StagedAttachmentView,
    StagedUploadResponse,
    TicketAttachmentView,
)
from customer_support.domain.errors import SupportError
from customer_support.domain.models import SupportPrincipal, validate_safe_id
from customer_support.domain.phase3b_models import StagedAttachment, TicketAttachment


def _to_http_exception(exc: SupportError) -> HTTPException:
    return HTTPException(status_code=exc.http_status, detail=exc.message)


def _att_view(att: TicketAttachment) -> Dict[str, Any]:
    return {
        "id": att.id,
        "ticket_id": att.ticket_id,
        "message_id": att.message_id,
        "partner_case_id": att.partner_case_id,
        "partner_id": att.partner_id,
        "uploaded_by_id": att.uploaded_by_id,
        "uploaded_by_type": att.uploaded_by_type,
        "object_key": att.object_key,
        "object_version": att.object_version,
        "filename": att.filename,
        "sha256": att.sha256,
        "mime_type": att.mime_type,
        "size_bytes": att.size_bytes,
        "scan_status": att.scan_status.value,
        "scan_job_id": att.scan_job_id,
        "scan_attempt": att.scan_attempt,
        "verified_object_version": att.verified_object_version,
        "verified_sha256": att.verified_sha256,
        "scanner_actor_id": att.scanner_actor_id,
        "visibility": att.visibility.value,
        "legal_hold": att.legal_hold,
        "created_at": att.created_at,
        "updated_at": att.updated_at,
    }


def _staged_view(st: StagedAttachment) -> Dict[str, Any]:
    return {
        "id": st.id,
        "customer_id": st.customer_id,
        "object_key": st.object_key,
        "object_version": st.object_version,
        "filename": st.filename,
        "sha256": st.sha256,
        "mime_type": st.mime_type,
        "size_bytes": st.size_bytes,
        "scan_status": st.scan_status.value,
        "scan_job_id": st.scan_job_id,
        "scan_attempt": st.scan_attempt,
        "visibility": st.visibility.value,
        "intended_ticket_id": st.intended_ticket_id,
        "promotion_state": st.promotion_state,
        "promoted_ticket_id": st.promoted_ticket_id,
        "legal_hold": st.legal_hold,
        "created_at": st.created_at,
        "expires_at": st.expires_at,
    }


def _require_svc(svc: Any, name: str) -> Any:
    if svc is None:
        raise HTTPException(status_code=503, detail=f"{name} is unavailable")
    return svc


def register_phase3b_routes(
    router: APIRouter,
    *,
    principal_dependency: Callable[..., Any],
    evidence_service: Any = None,
) -> None:
    """Mount Phase 3B Group 2 attachment endpoints + F06 staging + legal hold/scan callbacks."""

    @router.get("/tickets/{ticket_id}/attachments")
    async def list_ticket_attachments(
        ticket_id: str,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(evidence_service, "EvidenceService")
        try:
            validate_safe_id(ticket_id, "ticket_id")
            rows = await svc.list_ticket_attachments(principal, ticket_id)
            return {"items": [_att_view(a) for a in rows]}
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/tickets/{ticket_id}/attachments/upload-url",
        response_model=AttachmentUploadResponse,
        status_code=201,
    )
    async def request_attachment_upload_url(
        ticket_id: str,
        body: AttachmentUploadRequestBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(evidence_service, "EvidenceService")
        try:
            validate_safe_id(ticket_id, "ticket_id")
            if body.partner_id is not None:
                validate_safe_id(body.partner_id, "partner_id")
            att, upload_spec = await svc.request_upload_url(
                principal,
                ticket_id,
                filename=body.filename,
                mime_type=body.mime_type,
                size_bytes=body.size_bytes,
                sha256=body.sha256,
                visibility=body.visibility,
                message_id=body.message_id,
                partner_case_id=body.partner_case_id,
                partner_id=body.partner_id,
            )
            return {"attachment": _att_view(att), "upload": upload_spec}
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/tickets/{ticket_id}/attachments/{attachment_id}/confirm",
        response_model=TicketAttachmentView,
    )
    async def confirm_attachment_upload(
        ticket_id: str,
        attachment_id: str,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(evidence_service, "EvidenceService")
        try:
            validate_safe_id(ticket_id, "ticket_id")
            validate_safe_id(attachment_id, "attachment_id")
            att = await svc.confirm_upload(principal, ticket_id, attachment_id)
            return _att_view(att)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get(
        "/tickets/{ticket_id}/attachments/{attachment_id}/download-url",
        response_model=AttachmentDownloadResponse,
    )
    async def get_attachment_download_url(
        ticket_id: str,
        attachment_id: str,
        response: Response,
        ttl_seconds: int = Query(120, ge=10, le=120),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(evidence_service, "EvidenceService")
        try:
            validate_safe_id(ticket_id, "ticket_id")
            validate_safe_id(attachment_id, "attachment_id")
            return await svc.get_download_url(
                principal, ticket_id, attachment_id, ttl_seconds=ttl_seconds
            )
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/customer/attachments/staging/upload-url",
        response_model=StagedUploadResponse,
        status_code=201,
    )
    async def request_staged_upload_url(
        body: AttachmentUploadRequestBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(evidence_service, "EvidenceService")
        try:
            st, upload_spec = await svc.request_staged_upload_url(
                principal,
                filename=body.filename,
                mime_type=body.mime_type,
                size_bytes=body.size_bytes,
                sha256=body.sha256,
                visibility=body.visibility,
            )
            return {"staged": _staged_view(st), "upload": upload_spec}
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/customer/attachments/staging/{staged_id}/confirm",
        response_model=StagedAttachmentView,
    )
    async def confirm_staged_upload(
        staged_id: str,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(evidence_service, "EvidenceService")
        try:
            validate_safe_id(staged_id, "staged_id")
            st = await svc.confirm_staged_upload(principal, staged_id)
            return _staged_view(st)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/internal/attachments/{attachment_id}/scan-result",
        response_model=TicketAttachmentView,
    )
    async def record_attachment_scan_result(
        attachment_id: str,
        body: ScanResultBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(evidence_service, "EvidenceService")
        try:
            validate_safe_id(attachment_id, "attachment_id")
            att = await svc.record_scan_result(
                principal,
                attachment_id,
                scan_status=body.scan_status,
                object_key=body.object_key,
                object_version=body.object_version,
                sha256=body.sha256,
                size_bytes=body.size_bytes,
                scan_job_id=body.scan_job_id,
                scan_attempt=body.scan_attempt,
                body_attachment_id=body.attachment_id,
                reason=body.reason,
            )
            return _att_view(att)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/admin/attachments/{attachment_id}/legal-hold",
        response_model=TicketAttachmentView,
    )
    async def update_attachment_legal_hold(
        attachment_id: str,
        body: LegalHoldBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(evidence_service, "EvidenceService")
        try:
            validate_safe_id(attachment_id, "attachment_id")
            att = await svc.set_legal_hold(
                principal, attachment_id, legal_hold=body.legal_hold, reason=body.reason
            )
            return _att_view(att)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.delete(
        "/admin/attachments/{attachment_id}",
        response_model=TicketAttachmentView,
    )
    async def delete_ticket_attachment(
        attachment_id: str,
        response: Response,
        reason: str = Query("Compliance or retention purge", min_length=3, max_length=500),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(evidence_service, "EvidenceService")
        try:
            validate_safe_id(attachment_id, "attachment_id")
            att = await svc.delete_attachment(principal, attachment_id, reason=reason)
            return _att_view(att)
        except SupportError as exc:
            raise _to_http_exception(exc) from None
