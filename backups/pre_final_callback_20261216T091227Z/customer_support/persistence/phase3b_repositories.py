"""Repository Protocol for Phase 3B Ticket Attachments & Staged Uploads (Python 3.9)."""
from typing import Any, Dict, List, Optional, Protocol, Tuple, Union

from customer_support.domain.models import AuditLogEntry
from customer_support.domain.phase3b_models import StagedAttachment, TicketAttachment


class Phase3BRepository(Protocol):
    async def create_attachment(
        self,
        attachment: TicketAttachment,
        *,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Dict[str, Any],
    ) -> TicketAttachment:
        ...

    async def get_attachment(self, attachment_id: str) -> Optional[TicketAttachment]:
        ...

    async def list_ticket_attachments(self, ticket_id: str) -> List[TicketAttachment]:
        ...

    async def update_attachment_scan_status(
        self,
        attachment_id: str,
        *,
        scan_status: str,
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Dict[str, Any],
        object_version: Optional[str] = None,
        scan_job_id: Optional[str] = None,
        scan_attempt: Optional[int] = None,
        verified_object_version: Optional[str] = None,
        verified_sha256: Optional[str] = None,
        scanner_actor_id: Optional[str] = None,
        require_expected_binding: Optional[Dict[str, Any]] = None,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> TicketAttachment:
        ...

    async def set_legal_hold(
        self,
        attachment_id: str,
        *,
        legal_hold: bool,
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> TicketAttachment:
        ...

    async def mark_attachment_deleted(
        self,
        attachment_id: str,
        *,
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> TicketAttachment:
        ...

    async def record_download_audit(
        self,
        *,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> None:
        ...

    async def create_staged_attachment(
        self,
        staged: StagedAttachment,
        *,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> StagedAttachment:
        ...

    async def get_staged_attachment(self, staged_id: str) -> Optional[StagedAttachment]:
        ...

    async def update_staged_scan_status(
        self,
        staged_id: str,
        *,
        scan_status: str,
        object_version: Optional[str] = None,
        scan_job_id: Optional[str] = None,
        scan_attempt: Optional[int] = None,
    ) -> StagedAttachment:
        ...

    async def set_staged_legal_hold(
        self,
        staged_id: str,
        *,
        legal_hold: bool,
    ) -> StagedAttachment:
        ...

    async def promote_staged_attachments(
        self,
        staged_ids: Tuple[str, ...],
        *,
        ticket_id: str,
        customer_id: str,
        session_epoch: Optional[str],
        now_utc: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        allow_bound_recovery: bool = False,
        post_item_hook: Optional[Any] = None,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> List[TicketAttachment]:
        ...

    async def list_due_staged_promotions(
        self,
        *,
        now_utc: str,
        limit: int = 50,
    ) -> List[StagedAttachment]:
        ...

    async def record_staged_promotion_failure(
        self,
        staged_id: str,
        *,
        now_utc: str,
        next_attempt_at: Optional[str],
        error_message: str,
        max_attempts: int = 5,
        audit_entry: Optional[Union[AuditLogEntry, Dict[str, Any]]] = None,
        outbox_payload: Optional[Dict[str, Any]] = None,
    ) -> StagedAttachment:
        ...

    async def purge_expired_orphans(self, *, now_utc: str) -> Dict[str, int]:
        ...
