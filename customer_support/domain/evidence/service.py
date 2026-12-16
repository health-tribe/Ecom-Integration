"""Phase 3B Evidence Storage, Quarantine, Malware Scan & Staging Service (Python 3.9)."""
from datetime import datetime, timedelta, timezone
import os
import uuid
from typing import Any, Callable, Dict, List, Optional, Tuple

from customer_support.domain.enums import (
    AttachmentVisibility,
    PrincipalType,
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
        participant_service: Any = None,
        phase1b_repo: Any = None,
        max_bytes: int = DEFAULT_MAX_EVIDENCE_BYTES,
        staged_ttl_seconds: int = 3600,
        quarantine_orphan_ttl_seconds: int = 86400,
        promotion_backoff_seconds: int = 15,
        promotion_max_attempts: int = 5,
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
        self.participant_service = participant_service
        self.phase1b_repo = phase1b_repo or partner_case_repo
        self.max_bytes = max_bytes
        self.staged_ttl_seconds = staged_ttl_seconds
        self.quarantine_orphan_ttl_seconds = quarantine_orphan_ttl_seconds
        self.promotion_backoff_seconds = promotion_backoff_seconds
        self.promotion_max_attempts = promotion_max_attempts
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        # Optional test-only hook for partial/post-commit failure injection during staged promotion
        self._post_item_promotion_hook: Optional[Callable[[str, int], None]] = None
        self._simulate_inline_promotion_failure: bool = False

    async def _assert_participant_scope_if_scoped(
        self, verified: SupportPrincipal, ticket: Ticket
    ) -> None:
        if "PARTICIPANT_SCOPED" not in verified.team_scopes:
            return
        part = None
        if self.participant_service is not None:
            part = await self.participant_service.get_active_participant_for_actor(
                ticket.id, verified.actor_id
            )
        elif self.phase1b_repo is not None:
            parts = await self.phase1b_repo.list_participants(ticket.id, include_revoked=False)
            for p in parts:
                if p.actor_id == verified.actor_id and p.revoked_at is None:
                    part = p
                    break
        else:
            raise AuthorizationDeniedError(
                "Participant verification unavailable for PARTICIPANT_SCOPED principal"
            )
        if ticket.assigned_agent_id != verified.actor_id and part is None:
            raise AuthorizationDeniedError(
                "Ticket-scoped specialist requires active participant membership or assignment"
            )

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
        await self._assert_participant_scope_if_scoped(verified, ticket)
        clean_name = sanitize_filename(filename)
        clean_mime = validate_mime_and_size(mime_type, size_bytes, max_bytes=self.max_bytes)
        clean_sha = validate_sha256_hex(sha256)

        att_id = f"att_{uuid.uuid4().hex[:14]}"
        object_key = f"tickets/{ticket.id}/{att_id}/{clean_name}"
        upload_spec = await self.storage.create_presigned_upload(
            object_key, clean_mime, size_bytes, clean_sha
        )
        init_obj_ver = str(upload_spec.get("object_version") or f"v1-{att_id}")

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
            object_version=init_obj_ver,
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

        ident_fn = getattr(self.storage, "get_object_identity", None)
        live_ident = ident_fn(att.object_key) if callable(ident_fn) else {}
        cur_ver = str(live_ident.get("object_version") or att.object_version or f"v1-{att.id}")
        scan_job_id = f"sjob_{uuid.uuid4().hex[:12]}"
        next_attempt = att.scan_attempt + 1
        ver_obj = cur_ver if next_scan == ScanStatus.CLEAN else None
        ver_sha = att.sha256 if next_scan == ScanStatus.CLEAN else None

        now_str = _format_utc(self.clock())
        corr = correlation_id or uuid.uuid4().hex
        return await self.repo.update_attachment_scan_status(
            att.id,
            scan_status=next_scan.value,
            object_version=cur_ver,
            scan_job_id=scan_job_id,
            scan_attempt=next_attempt,
            verified_object_version=ver_obj,
            verified_sha256=ver_sha,
            scanner_actor_id=("inline-sandbox-scanner" if next_scan == ScanStatus.CLEAN else None),
            updated_at=now_str,
            audit_entry=build_audit_entry(
                principal=verified,
                action="ATTACHMENT_UPLOAD_CONFIRMED",
                entity_type="TICKET_ATTACHMENT",
                entity_id=att.id,
                ticket_id=att.ticket_id,
                partner_id=att.partner_id,
                correlation_id=corr,
                diff={
                    "scan_status": next_scan.value,
                    "object_version": cur_ver,
                    "scan_job_id": scan_job_id,
                    "scan_attempt": next_attempt,
                },
            ),
            outbox_payload={
                "id": str(uuid.uuid4()),
                "aggregate_type": "TICKET_ATTACHMENT",
                "aggregate_id": att.id,
                "event_type": "ATTACHMENT_CONFIRMED",
                "dedupe_key": f"ATT_CONF:{att.id}:{next_attempt}:{next_scan.value}",
                "correlation_id": corr,
                "created_at": now_str,
                "payload": {
                    "attachment_id": att.id,
                    "ticket_id": att.ticket_id,
                    "scan_status": next_scan.value,
                    "object_version": cur_ver,
                    "scan_job_id": scan_job_id,
                    "scan_attempt": next_attempt,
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
        object_key: str,
        object_version: str,
        sha256: str,
        size_bytes: int,
        scan_job_id: str,
        scan_attempt: int,
        body_attachment_id: Optional[str] = None,
        reason: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> TicketAttachment:
        if principal is None or principal.role not in SCANNER_ROLES or "PARTICIPANT_SCOPED" in principal.team_scopes:
            raise AuthorizationDeniedError("Only trusted malware scanner / security admin can set scan_status")
        if scan_status not in {ScanStatus.CLEAN, ScanStatus.INFECTED, ScanStatus.UPLOAD_FAILED}:
            raise ValidationError("Invalid scanner verdict status")
        if body_attachment_id is not None and body_attachment_id != attachment_id:
            raise ConcurrencyConflictError("Scanner callback attachment_id mismatch")
        clean_sha = validate_sha256_hex(sha256)
        att = await self.repo.get_attachment(attachment_id)
        if att is None:
            raise EntityNotFoundError("Attachment not found")

        # Verify immutable storage identity matches the scanned object before accepting CLEAN
        ident_fn = getattr(self.storage, "get_object_identity", None)
        if callable(ident_fn):
            live_ident = ident_fn(att.object_key)
            live_ver = str(live_ident.get("object_version") or "")
            live_sha = live_ident.get("sha256")
            live_size = live_ident.get("size_bytes")
            if live_ver and live_ver != object_version:
                raise ConcurrencyConflictError(
                    "Storage object_version changed after scan started; verdict rejected and quarantine preserved"
                )
            if live_sha and str(live_sha).lower() != clean_sha:
                raise ConcurrencyConflictError(
                    "Storage object SHA-256 content mismatch against scan verdict; quarantine preserved"
                )
            if live_size is not None and int(live_size) != size_bytes:
                raise ConcurrencyConflictError("Storage object size mismatch against scan verdict")

        sync_fn = getattr(self.storage, "set_scan_status_simulated", None)
        if callable(sync_fn):
            sync_fn(att.object_key, scan_status.value)

        now_str = _format_utc(self.clock())
        corr = correlation_id or uuid.uuid4().hex
        binding = {
            "object_key": object_key,
            "object_version": object_version,
            "sha256": clean_sha,
            "size_bytes": size_bytes,
            "scan_job_id": scan_job_id,
            "scan_attempt": scan_attempt,
        }
        return await self.repo.update_attachment_scan_status(
            att.id,
            scan_status=scan_status.value,
            verified_object_version=(object_version if scan_status == ScanStatus.CLEAN else None),
            verified_sha256=(clean_sha if scan_status == ScanStatus.CLEAN else None),
            scanner_actor_id=principal.actor_id,
            require_expected_binding=binding,
            updated_at=now_str,
            audit_entry=build_audit_entry(
                principal=principal,
                action="ATTACHMENT_SCAN_RECORDED",
                entity_type="TICKET_ATTACHMENT",
                entity_id=att.id,
                ticket_id=att.ticket_id,
                partner_id=att.partner_id,
                correlation_id=corr,
                diff={
                    "scan_status": scan_status.value,
                    "object_version": object_version,
                    "scan_job_id": scan_job_id,
                    "scan_attempt": scan_attempt,
                    "reason": reason,
                },
            ),
            outbox_payload={
                "id": str(uuid.uuid4()),
                "aggregate_type": "TICKET_ATTACHMENT",
                "aggregate_id": att.id,
                "event_type": "ATTACHMENT_SCAN_COMPLETED",
                "dedupe_key": f"ATT_SCAN:{att.id}:{scan_job_id}:{scan_attempt}:{scan_status.value}",
                "correlation_id": corr,
                "created_at": now_str,
                "payload": {
                    "attachment_id": att.id,
                    "ticket_id": att.ticket_id,
                    "scan_status": scan_status.value,
                    "object_version": object_version,
                    "scan_job_id": scan_job_id,
                    "scan_attempt": scan_attempt,
                },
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

    async def list_ticket_attachments(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
    ) -> List[TicketAttachment]:
        """List attachments on a ticket filtered strictly by customer, partner, participant & clinical RBAC."""
        verified = require_human_principal(principal)
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")
        if verified.role == SupportRole.CUSTOMER:
            require_customer(verified)
            if ticket.customer_id != verified.actor_id:
                raise EntityNotFoundError("Ticket not found")
        await self._assert_participant_scope_if_scoped(verified, ticket)
        rows = await self.repo.list_ticket_attachments(ticket.id)
        visible: List[TicketAttachment] = []
        for att in rows:
            try:
                self._assert_reader_authorized_before_scan(verified, ticket, att)
                visible.append(att)
            except AuthorizationDeniedError:
                continue
        return visible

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
        await self._assert_participant_scope_if_scoped(verified, ticket)
        if att.scan_status != ScanStatus.CLEAN:
            raise ConcurrencyConflictError(
                f"Attachment download blocked in scan_status '{att.scan_status.value}'"
            )
        if not att.verified_object_version or att.verified_object_version != att.object_version:
            raise ConcurrencyConflictError("Attachment lacks version-pinned verified scan identity")
        if not att.verified_sha256 or att.verified_sha256 != att.sha256:
            raise ConcurrencyConflictError("Attachment lacks SHA-256-pinned verified scan identity")

        provider_scan = await self.storage.get_scan_status(att.object_key)
        if provider_scan != ScanStatus.CLEAN.value:
            raise ConcurrencyConflictError(
                f"Storage scanner reports '{provider_scan}'; download blocked"
            )
        ident_fn = getattr(self.storage, "get_object_identity", None)
        if callable(ident_fn):
            live_ident = ident_fn(att.object_key)
            if live_ident.get("object_version") and str(live_ident["object_version"]) != att.verified_object_version:
                raise ConcurrencyConflictError(
                    "Storage object_version mismatch against verified object; download blocked"
                )
            if live_ident.get("sha256") and str(live_ident["sha256"]).lower() != att.verified_sha256:
                raise ConcurrencyConflictError(
                    "Storage content SHA-256 mismatch against verified object; download blocked"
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
        dl_fn: Any = self.storage.create_presigned_download
        try:
            url = await dl_fn(
                att.object_key,
                ttl_seconds=bounded_ttl,
                expected_object_version=att.verified_object_version,
                expected_sha256=att.verified_sha256,
            )
        except TypeError:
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
        init_obj_ver = str(upload_spec.get("object_version") or f"v1-{staged_id}")
        now_dt = self.clock()
        now_str = _format_utc(now_dt)
        exp_str = _format_utc(now_dt + timedelta(seconds=self.staged_ttl_seconds))

        staged = StagedAttachment(
            id=staged_id,
            customer_id=customer.actor_id,
            session_epoch=customer.session_epoch,
            object_key=object_key,
            object_version=init_obj_ver,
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

        ident_fn = getattr(self.storage, "get_object_identity", None)
        live_ident = ident_fn(staged.object_key) if callable(ident_fn) else {}
        cur_ver = str(live_ident.get("object_version") or staged.object_version or f"v1-{staged.id}")
        sjob = f"sjob_{uuid.uuid4().hex[:12]}"
        return await self.repo.update_staged_scan_status(
            staged.id,
            scan_status=next_scan.value,
            object_version=cur_ver,
            scan_job_id=sjob,
            scan_attempt=staged.scan_attempt + 1,
        )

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
        if self._simulate_inline_promotion_failure:
            raise ConcurrencyConflictError("Simulated inline evidence promotion failure")
        now_str = _format_utc(self.clock())
        return await self.repo.promote_staged_attachments(
            staged_ids,
            ticket_id=ticket_id,
            customer_id=customer.actor_id,
            session_epoch=customer.session_epoch,
            now_utc=now_str,
            post_item_hook=self._post_item_promotion_hook,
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

    async def reconcile_pending_promotions(
        self,
        *,
        limit: int = 50,
        lease_guard: Optional[Tuple[str, int]] = None,
        correlation_id: Optional[str] = None,
    ) -> Dict[str, int]:
        """Durably recover & promote committed tickets' staged evidence without requiring an active session (DEF-3B-02)."""
        now_dt = self.clock()
        now_str = _format_utc(now_dt)
        due = await self.repo.list_due_staged_promotions(now_utc=now_str, limit=limit)
        sys_p = SupportPrincipal(
            actor_id="evidence-promotion-worker",
            actor_type=PrincipalType.INTERNAL_SERVICE,
            role=SupportRole.INTERNAL_SERVICE,
        )
        promoted_count = 0
        retried_count = 0
        failed_manual_count = 0
        corr = correlation_id or uuid.uuid4().hex
        for item in due:
            if not item.intended_ticket_id:
                continue
            try:
                res = await self.repo.promote_staged_attachments(
                    (item.id,),
                    ticket_id=item.intended_ticket_id,
                    customer_id=item.customer_id,
                    session_epoch=item.intended_session_epoch or item.session_epoch,
                    now_utc=now_str,
                    allow_bound_recovery=True,
                    post_item_hook=self._post_item_promotion_hook,
                    lease_guard=lease_guard,
                    audit_entry=build_audit_entry(
                        principal=sys_p,
                        action="STAGED_ATTACHMENT_RECOVERY_PROMOTED",
                        entity_type="TICKET",
                        entity_id=item.intended_ticket_id,
                        ticket_id=item.intended_ticket_id,
                        correlation_id=corr,
                        diff={"staged_id": item.id},
                    ),
                )
                promoted_count += len(res)
            except Exception as exc:
                next_try = _format_utc(
                    now_dt + timedelta(seconds=self.promotion_backoff_seconds * (2 ** item.promotion_attempts))
                )
                upd = await self.repo.record_staged_promotion_failure(
                    item.id,
                    now_utc=now_str,
                    next_attempt_at=next_try,
                    error_message=f"{type(exc).__name__}: {exc}",
                    max_attempts=self.promotion_max_attempts,
                    audit_entry=build_audit_entry(
                        principal=sys_p,
                        action="STAGED_ATTACHMENT_PROMOTION_RETRY",
                        entity_type="STAGED_ATTACHMENT",
                        entity_id=item.id,
                        ticket_id=item.intended_ticket_id,
                        correlation_id=corr,
                        diff={"error": f"{type(exc).__name__}: {exc}", "attempts": item.promotion_attempts + 1},
                    ),
                    outbox_payload={
                        "id": str(uuid.uuid4()),
                        "aggregate_type": "STAGED_ATTACHMENT",
                        "aggregate_id": item.id,
                        "event_type": "STAGED_PROMOTION_FAILED",
                        "dedupe_key": f"STG_PROM_FAIL:{item.id}",
                        "correlation_id": corr,
                        "created_at": now_str,
                        "payload": {
                            "staged_id": item.id,
                            "ticket_id": item.intended_ticket_id,
                            "error": f"{type(exc).__name__}: {exc}"[:200],
                        },
                    },
                )
                if upd.promotion_state == "FAILED_MANUAL_REVIEW":
                    failed_manual_count += 1
                else:
                    retried_count += 1
        return {
            "inspected": len(due),
            "promoted": promoted_count,
            "retried": retried_count,
            "failed_manual_review": failed_manual_count,
        }
