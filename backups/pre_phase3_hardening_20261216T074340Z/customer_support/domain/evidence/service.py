"""Phase 3B Evidence Storage, Quarantine, Malware Scan & Staging Service (Python 3.9)."""
from datetime import datetime, timedelta, timezone
import os
import uuid
from typing import Any, Callable, Dict, List, Optional, Tuple

from customer_support.domain.enums import (
    AttachmentVisibility,
    ScanStatus,
    SupportRole,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    ConcurrencyConflictError,
    EntityNotFoundError,
    PolicyViolationError,
    ReferenceAdapterMisuseError,
    ValidationError,
)
from customer_support.domain.models import SupportPrincipal, Ticket
from customer_support.domain.phase3b_models import (
    DEFAULT_MAX_EVIDENCE_BYTES,
    StagedAttachment,
    TicketAttachment,
    sanitize_filename,
    validate_mime_and_size,
    validate_sha256_hex,
)
from customer_support.integrations.contracts import (
    EvidenceStorageProvider,
    FailClosedEvidenceStorageProvider,
)
from customer_support.middleware.audit import build_audit_entry
from customer_support.middleware.authorization import (
    CLINICAL_EVIDENCE_ROLES,
    INTERNAL_AGENT_ROLES,
    PARTNER_ROLES,
    require_attachment_access,
    require_customer,
    require_human_principal,
)
from customer_support.persistence.phase3b_repositories import Phase3BRepository
from customer_support.persistence.repositories import TicketRepository


def _format_utc(dt: datetime) -> str:
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


SCANNER_ROLES = frozenset({
    SupportRole.INTERNAL_SERVICE,
    SupportRole.TECHNICAL_ADMIN,
    SupportRole.COMPLIANCE_OFFICER,
    SupportRole.SUPER_ADMIN,
})

LEGAL_HOLD_ROLES = frozenset({
    SupportRole.COMPLIANCE_OFFICER,
    SupportRole.SUPER_ADMIN,
})

DELETE_ATTACHMENT_ROLES = frozenset({
    SupportRole.COMPLIANCE_OFFICER,
    SupportRole.OPERATIONS_ADMIN,
    SupportRole.SUPER_ADMIN,
})


class EvidenceService:
    """Enforces SEC-03 quarantine, SEC-04 clinical isolation, signed URLs & F06 pre-ticket staging."""

    def __init__(
        self,
        repo: Phase3BRepository,
        ticket_repo: TicketRepository,
        storage_provider: Optional[EvidenceStorageProvider] = None,
        *,
        partner_case_repo: Any = None,
        max_bytes: int = DEFAULT_MAX_EVIDENCE_BYTES,
        staged_ttl_seconds: int = 3600,
        quarantine_orphan_ttl_seconds: int = 86400,
        clock: Optional[Callable[[], datetime]] = None,
    ) -> None:
        env = (os.environ.get("HT_ENV") or os.environ.get("ENVIRONMENT") or "").strip().lower()
        if env in {"prod", "production", "staging"}:
            if storage_provider is not None and getattr(storage_provider, "is_test_only", False) is True:
                raise ReferenceAdapterMisuseError(
                    "Test-only EvidenceStorageProvider is forbidden in staging/production"
                )
        self.repo = repo
        self.ticket_repo = ticket_repo
        self.storage = storage_provider or FailClosedEvidenceStorageProvider()
        self.partner_case_repo = partner_case_repo
        self.max_bytes = max_bytes
        self.staged_ttl_seconds = staged_ttl_seconds
        self.quarantine_orphan_ttl_seconds = quarantine_orphan_ttl_seconds
        self.clock = clock or (lambda: datetime.now(timezone.utc))

    async def _authorize_ticket_upload(
        self,
        verified: SupportPrincipal,
        ticket: Ticket,
        *,
        visibility: AttachmentVisibility,
        partner_case_id: Optional[str],
        partner_id: Optional[str],
    ) -> Optional[str]:
        resolved_partner_id = partner_id
        if partner_case_id is not None and self.partner_case_repo is not None:
            pcase = await self.partner_case_repo.get_partner_case(partner_case_id)
            if pcase is None or pcase.ticket_id != ticket.id:
                raise EntityNotFoundError("Partner case not found on ticket")
            if resolved_partner_id is not None and resolved_partner_id != pcase.partner_id:
                raise AuthorizationDeniedError("partner_id mismatch against partner_case")
            resolved_partner_id = pcase.partner_id

        if verified.role == SupportRole.CUSTOMER:
            require_customer(verified)
            if ticket.customer_id != verified.actor_id:
                raise EntityNotFoundError("Ticket not found")
            if visibility not in {
                AttachmentVisibility.CUSTOMER_PUBLIC,
                AttachmentVisibility.CLINICAL_RESTRICTED,
            }:
                raise AuthorizationDeniedError("Customers can only upload CUSTOMER_PUBLIC or CLINICAL_RESTRICTED evidence")
            return resolved_partner_id

        if verified.role in PARTNER_ROLES:
            if not resolved_partner_id or resolved_partner_id not in verified.partner_ids:
                raise AuthorizationDeniedError("Partner upload requires owned partner_id")
            if visibility != AttachmentVisibility.PARTNER_SHARED:
                raise AuthorizationDeniedError("Partner uploads must use PARTNER_SHARED visibility")
            return resolved_partner_id

        if verified.role in INTERNAL_AGENT_ROLES:
            if verified.partner_ids:
                linked = {ln.partner_id for ln in ticket.entity_links if ln.partner_id}
                target_pids = {resolved_partner_id} if resolved_partner_id else linked
                if not target_pids.intersection(verified.partner_ids):
                    raise AuthorizationDeniedError("Partner scope denied for upload")
            return resolved_partner_id

        raise AuthorizationDeniedError("Role not permitted to upload ticket evidence")

    async def request_upload_url(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        *,
        filename: str,
        mime_type: str,
        size_bytes: int,
        sha256: str,
        visibility: AttachmentVisibility = AttachmentVisibility.CUSTOMER_PUBLIC,
        message_id: Optional[str] = None,
        partner_case_id: Optional[str] = None,
        partner_id: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> Tuple[TicketAttachment, Dict[str, Any]]:
        verified = require_human_principal(principal)
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")

        resolved_partner_id = await self._authorize_ticket_upload(
            verified,
            ticket,
            visibility=visibility,
            partner_case_id=partner_case_id,
            partner_id=partner_id,
        )
        clean_name = sanitize_filename(filename)
        clean_mime = validate_mime_and_size(mime_type, size_bytes, max_bytes=self.max_bytes)
        clean_sha = validate_sha256_hex(sha256)

        att_id = f"att_{uuid.uuid4().hex[:14]}"
        object_key = f"tickets/{ticket.id}/{att_id}/{clean_name}"
        upload_spec = await self.storage.create_presigned_upload(
            object_key, clean_mime, size_bytes, clean_sha
        )

        now_dt = self.clock()
        now_str = _format_utc(now_dt)
        exp_str = _format_utc(now_dt + timedelta(seconds=self.quarantine_orphan_ttl_seconds))
        corr = correlation_id or uuid.uuid4().hex

        att = TicketAttachment(
            id=att_id,
            ticket_id=ticket.id,
            message_id=message_id,
            partner_case_id=partner_case_id,
            partner_id=resolved_partner_id,
            uploaded_by_id=verified.actor_id,
            uploaded_by_type=verified.actor_type.value,
            object_key=object_key,
            filename=clean_name,
            sha256=clean_sha,
            mime_type=clean_mime,
            size_bytes=size_bytes,
            scan_status=ScanStatus.QUARANTINED,
            visibility=visibility,
            legal_hold=False,
            session_epoch=verified.session_epoch,
            created_at=now_str,
            expires_at=exp_str,
            updated_at=now_str,
        )
        saved = await self.repo.create_attachment(
            att,
            audit_entry=build_audit_entry(
                principal=verified,
                action="ATTACHMENT_UPLOAD_URL_ISSUED",
                entity_type="TICKET_ATTACHMENT",
                entity_id=att.id,
                ticket_id=ticket.id,
                partner_id=resolved_partner_id,
                correlation_id=corr,
                diff={"mime_type": clean_mime, "size_bytes": size_bytes, "visibility": visibility.value},
            ),
            outbox_payload={
                "id": str(uuid.uuid4()),
                "aggregate_type": "TICKET_ATTACHMENT",
                "aggregate_id": att.id,
                "event_type": "ATTACHMENT_STAGED_OR_INITIATED",
                "dedupe_key": f"ATT_INIT:{att.id}",
                "correlation_id": corr,
                "created_at": now_str,
                "payload": {"attachment_id": att.id, "ticket_id": ticket.id, "scan_status": ScanStatus.QUARANTINED.value},
            },
        )
        return saved, upload_spec

    async def confirm_upload(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        attachment_id: str,
        *,
        correlation_id: Optional[str] = None,
    ) -> TicketAttachment:
        verified = require_human_principal(principal)
        att = await self.repo.get_attachment(attachment_id)
        if att is None or att.ticket_id != ticket_id:
            raise EntityNotFoundError("Attachment not found")
        if verified.role == SupportRole.CUSTOMER:
            require_customer(verified, expected_session_epoch=att.session_epoch)
            if att.uploaded_by_id != verified.actor_id:
                raise AuthorizationDeniedError("Cannot confirm another customer's upload")
        elif verified.role in PARTNER_ROLES:
            if not att.partner_id or att.partner_id not in verified.partner_ids:
                raise AuthorizationDeniedError("Partner scope denied for attachment confirmation")
        elif verified.role not in INTERNAL_AGENT_ROLES:
            raise AuthorizationDeniedError("Not authorized to confirm upload")

        # Server-side inspection only (never trusts client-supplied scan_status)
        inspect_fn = getattr(self.storage, "inspect_uploaded_object", None)
        if callable(inspect_fn):
            raw_status = str(inspect_fn(att.object_key))
        else:
            raw_status = await self.storage.get_scan_status(att.object_key)

        try:
            next_scan = ScanStatus(raw_status)
        except ValueError:
            next_scan = ScanStatus.QUARANTINED

        now_str = _format_utc(self.clock())
        corr = correlation_id or uuid.uuid4().hex
        return await self.repo.update_attachment_scan_status(
            att.id,
            scan_status=next_scan.value,
            updated_at=now_str,
            audit_entry=build_audit_entry(
                principal=verified,
                action="ATTACHMENT_UPLOAD_CONFIRMED",
                entity_type="TICKET_ATTACHMENT",
                entity_id=att.id,
                ticket_id=att.ticket_id,
                partner_id=att.partner_id,
                correlation_id=corr,
                diff={"scan_status": next_scan.value},
            ),
            outbox_payload={
                "id": str(uuid.uuid4()),
                "aggregate_type": "TICKET_ATTACHMENT",
                "aggregate_id": att.id,
                "event_type": "ATTACHMENT_CONFIRMED",
                "dedupe_key": f"ATT_CONF:{att.id}:{next_scan.value}",
                "correlation_id": corr,
                "created_at": now_str,
                "payload": {
                    "attachment_id": att.id,
                    "ticket_id": att.ticket_id,
                    "scan_status": next_scan.value,
                    "occurred_at": now_str,
                },
            },
        )

    async def record_scan_result(
        self,
        principal: Optional[SupportPrincipal],
        attachment_id: str,
        *,
        scan_status: ScanStatus,
        reason: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> TicketAttachment:
        if principal is None or principal.role not in SCANNER_ROLES:
            raise AuthorizationDeniedError("Only trusted malware scanner / security admin can set scan_status")
        if scan_status not in {ScanStatus.CLEAN, ScanStatus.INFECTED, ScanStatus.UPLOAD_FAILED}:
            raise ValidationError("Invalid scanner verdict status")
        att = await self.repo.get_attachment(attachment_id)
        if att is None:
            raise EntityNotFoundError("Attachment not found")

        sync_fn = getattr(self.storage, "set_scan_status_simulated", None)
        if callable(sync_fn):
            sync_fn(att.object_key, scan_status.value)

        now_str = _format_utc(self.clock())
        corr = correlation_id or uuid.uuid4().hex
        return await self.repo.update_attachment_scan_status(
            att.id,
            scan_status=scan_status.value,
            updated_at=now_str,
            audit_entry=build_audit_entry(
                principal=principal,
                action="ATTACHMENT_SCAN_RECORDED",
                entity_type="TICKET_ATTACHMENT",
                entity_id=att.id,
                ticket_id=att.ticket_id,
                partner_id=att.partner_id,
                correlation_id=corr,
                diff={"scan_status": scan_status.value, "reason": reason},
            ),
            outbox_payload={
                "id": str(uuid.uuid4()),
                "aggregate_type": "TICKET_ATTACHMENT",
                "aggregate_id": att.id,
                "event_type": "ATTACHMENT_SCAN_COMPLETED",
                "dedupe_key": f"ATT_SCAN:{att.id}:{scan_status.value}",
                "correlation_id": corr,
                "created_at": now_str,
                "payload": {"attachment_id": att.id, "ticket_id": att.ticket_id, "scan_status": scan_status.value},
            },
        )

    def _assert_reader_authorized_before_scan(
        self,
        verified: SupportPrincipal,
        ticket: Ticket,
        att: TicketAttachment,
    ) -> None:
        """Enforce customer, partner & SEC-04 clinical visibility BEFORE disclosing scan_status."""
        if verified.role == SupportRole.CUSTOMER:
            require_customer(verified)
            if ticket.customer_id != verified.actor_id:
                raise EntityNotFoundError("Ticket not found")
            if att.visibility not in {
                AttachmentVisibility.CUSTOMER_PUBLIC,
                AttachmentVisibility.CLINICAL_RESTRICTED,
            }:
                raise AuthorizationDeniedError("Attachment visibility denied")
            return
        if verified.role in PARTNER_ROLES:
            if not att.partner_id or att.partner_id not in verified.partner_ids:
                raise AuthorizationDeniedError("Partner scope denied")
            if att.visibility != AttachmentVisibility.PARTNER_SHARED:
                raise AuthorizationDeniedError("Attachment visibility denied for partner")
            return
        if att.visibility == AttachmentVisibility.CLINICAL_RESTRICTED:
            if verified.role not in CLINICAL_EVIDENCE_ROLES:
                raise AuthorizationDeniedError("Clinical evidence access restricted")
            return
        if verified.role in INTERNAL_AGENT_ROLES:
            if verified.partner_ids:
                linked = {ln.partner_id for ln in ticket.entity_links if ln.partner_id}
                eff = {att.partner_id} if att.partner_id else linked
                if not eff.intersection(verified.partner_ids):
                    raise AuthorizationDeniedError("Partner scope denied for attachment")
            return
        raise AuthorizationDeniedError("Attachment access denied")

    async def get_download_url(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        attachment_id: str,
        *,
        ttl_seconds: int = 120,
        correlation_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        verified = require_human_principal(principal)
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")
        att = await self.repo.get_attachment(attachment_id)
        if att is None or att.ticket_id != ticket.id:
            raise EntityNotFoundError("Attachment not found")

        self._assert_reader_authorized_before_scan(verified, ticket, att)
        if att.scan_status != ScanStatus.CLEAN:
            raise ConcurrencyConflictError(
                f"Attachment download blocked in scan_status '{att.scan_status.value}'"
            )

        provider_scan = await self.storage.get_scan_status(att.object_key)
        if provider_scan != ScanStatus.CLEAN.value:
            raise ConcurrencyConflictError(
                f"Storage scanner reports '{provider_scan}'; download blocked"
            )

        # Defense-in-depth SEC-03 + SEC-04 check via core authorization helper
        require_attachment_access(
            verified,
            ticket,
            att.visibility,
            att.scan_status,
            partner_id=att.partner_id,
        )

        bounded_ttl = max(1, min(ttl_seconds, 120))
        url = await self.storage.create_presigned_download(att.object_key, ttl_seconds=bounded_ttl)

        corr = correlation_id or uuid.uuid4().hex
        await self.repo.record_download_audit(
            audit_entry=build_audit_entry(
                principal=verified,
                action="ATTACHMENT_DOWNLOAD_URL_ISSUED",
                entity_type="TICKET_ATTACHMENT",
                entity_id=att.id,
                ticket_id=ticket.id,
                partner_id=att.partner_id,
                correlation_id=corr,
                diff={"visibility": att.visibility.value, "ttl_seconds": bounded_ttl},
            )
        )
        return {
            "attachment_id": att.id,
            "ticket_id": ticket.id,
            "download_url": url,
            "ttl_seconds": bounded_ttl,
            "filename": att.filename,
            "mime_type": att.mime_type,
        }

    async def set_legal_hold(
        self,
        principal: Optional[SupportPrincipal],
        attachment_id: str,
        *,
        legal_hold: bool,
        reason: str,
        correlation_id: Optional[str] = None,
    ) -> TicketAttachment:
        verified = require_human_principal(principal)
        if verified.role not in LEGAL_HOLD_ROLES:
            raise AuthorizationDeniedError("Only COMPLIANCE_OFFICER or SUPER_ADMIN can set legal hold")
        att = await self.repo.get_attachment(attachment_id)
        if att is None:
            raise EntityNotFoundError("Attachment not found")
        now_str = _format_utc(self.clock())
        return await self.repo.set_legal_hold(
            attachment_id,
            legal_hold=legal_hold,
            updated_at=now_str,
            audit_entry=build_audit_entry(
                principal=verified,
                action="ATTACHMENT_LEGAL_HOLD_UPDATED",
                entity_type="TICKET_ATTACHMENT",
                entity_id=attachment_id,
                ticket_id=att.ticket_id,
                partner_id=att.partner_id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"legal_hold": legal_hold, "reason": reason},
            ),
        )

    async def delete_attachment(
        self,
        principal: Optional[SupportPrincipal],
        attachment_id: str,
        *,
        reason: str,
        correlation_id: Optional[str] = None,
    ) -> TicketAttachment:
        verified = require_human_principal(principal)
        if verified.role not in DELETE_ATTACHMENT_ROLES:
            raise AuthorizationDeniedError("Role not authorized to delete ticket attachments")
        att = await self.repo.get_attachment(attachment_id)
        if att is None:
            raise EntityNotFoundError("Attachment not found")
        if att.legal_hold:
            raise PolicyViolationError("Attachment under legal hold cannot be purged or deleted")

        await self.storage.delete_object(att.object_key)
        now_str = _format_utc(self.clock())
        return await self.repo.mark_attachment_deleted(
            attachment_id,
            updated_at=now_str,
            audit_entry=build_audit_entry(
                principal=verified,
                action="ATTACHMENT_DELETED",
                entity_type="TICKET_ATTACHMENT",
                entity_id=attachment_id,
                ticket_id=att.ticket_id,
                partner_id=att.partner_id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"reason": reason},
            ),
        )

    # ------------------------------------------------------------------
    # F06 / C05 Pre-Ticket Session-Bound Evidence Staging
    # ------------------------------------------------------------------

    async def request_staged_upload_url(
        self,
        principal: Optional[SupportPrincipal],
        *,
        filename: str,
        mime_type: str,
        size_bytes: int,
        sha256: str,
        visibility: AttachmentVisibility = AttachmentVisibility.CUSTOMER_PUBLIC,
        correlation_id: Optional[str] = None,
    ) -> Tuple[StagedAttachment, Dict[str, Any]]:
        customer = require_customer(principal)
        assert customer.session_epoch is not None
        if visibility not in {
            AttachmentVisibility.CUSTOMER_PUBLIC,
            AttachmentVisibility.CLINICAL_RESTRICTED,
        }:
            raise AuthorizationDeniedError("Invalid customer staging visibility")

        clean_name = sanitize_filename(filename)
        clean_mime = validate_mime_and_size(mime_type, size_bytes, max_bytes=self.max_bytes)
        clean_sha = validate_sha256_hex(sha256)

        staged_id = f"stg_{uuid.uuid4().hex[:14]}"
        object_key = f"staged/{customer.actor_id}/{staged_id}/{clean_name}"
        upload_spec = await self.storage.create_presigned_upload(
            object_key, clean_mime, size_bytes, clean_sha
        )
        now_dt = self.clock()
        now_str = _format_utc(now_dt)
        exp_str = _format_utc(now_dt + timedelta(seconds=self.staged_ttl_seconds))

        staged = StagedAttachment(
            id=staged_id,
            customer_id=customer.actor_id,
            session_epoch=customer.session_epoch,
            object_key=object_key,
            filename=clean_name,
            sha256=clean_sha,
            mime_type=clean_mime,
            size_bytes=size_bytes,
            scan_status=ScanStatus.QUARANTINED,
            visibility=visibility,
            promoted_ticket_id=None,
            promoted_at=None,
            created_at=now_str,
            expires_at=exp_str,
        )
        saved = await self.repo.create_staged_attachment(
            staged,
            audit_entry=build_audit_entry(
                principal=customer,
                action="STAGED_ATTACHMENT_CREATED",
                entity_type="STAGED_ATTACHMENT",
                entity_id=staged.id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"mime_type": clean_mime, "size_bytes": size_bytes},
            ),
        )
        return saved, upload_spec

    async def confirm_staged_upload(
        self,
        principal: Optional[SupportPrincipal],
        staged_id: str,
    ) -> StagedAttachment:
        customer = require_customer(principal)
        staged = await self.repo.get_staged_attachment(staged_id)
        if staged is None or staged.customer_id != customer.actor_id:
            raise EntityNotFoundError("Staged attachment not found")
        if customer.session_epoch != staged.session_epoch:
            raise AuthorizationDeniedError("Session changed; re-authenticate or re-stage evidence")

        inspect_fn = getattr(self.storage, "inspect_uploaded_object", None)
        if callable(inspect_fn):
            raw_status = str(inspect_fn(staged.object_key))
        else:
            raw_status = await self.storage.get_scan_status(staged.object_key)
        try:
            next_scan = ScanStatus(raw_status)
        except ValueError:
            next_scan = ScanStatus.QUARANTINED

        return await self.repo.update_staged_scan_status(staged.id, scan_status=next_scan.value)

    async def prevalidate_staged_ids(
        self,
        principal: SupportPrincipal,
        *,
        staged_ids: Tuple[str, ...],
    ) -> None:
        if not staged_ids:
            return
        customer = require_customer(principal)
        assert customer.session_epoch is not None
        now_str = _format_utc(self.clock())
        for sid in staged_ids:
            sr = await self.repo.get_staged_attachment(sid)
            if sr is None:
                raise EntityNotFoundError(f"Staged attachment '{sid}' not found")
            if sr.customer_id != customer.actor_id:
                raise AuthorizationDeniedError("Staged attachment belongs to another customer")
            if sr.session_epoch != customer.session_epoch:
                raise AuthorizationDeniedError("Session changed; re-authenticate or re-stage evidence")
            if sr.expires_at < now_str and sr.promoted_ticket_id is None:
                raise ConcurrencyConflictError(f"Staged attachment '{sid}' expired")

    async def promote_staged_to_ticket(
        self,
        principal: SupportPrincipal,
        *,
        ticket_id: str,
        staged_ids: Tuple[str, ...],
        correlation_id: Optional[str] = None,
    ) -> List[TicketAttachment]:
        customer = require_customer(principal)
        assert customer.session_epoch is not None
        now_str = _format_utc(self.clock())
        return await self.repo.promote_staged_attachments(
            staged_ids,
            ticket_id=ticket_id,
            customer_id=customer.actor_id,
            session_epoch=customer.session_epoch,
            now_utc=now_str,
            audit_entry=build_audit_entry(
                principal=customer,
                action="STAGED_ATTACHMENTS_PROMOTED",
                entity_type="TICKET",
                entity_id=ticket_id,
                ticket_id=ticket_id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"staged_ids": list(staged_ids)},
            ),
        )
