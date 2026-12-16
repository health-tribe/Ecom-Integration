"""Repository Protocols for Customer Support Phase 1A persistence (Python 3.9)."""
from typing import Any, Dict, List, Optional, Protocol, Tuple

from customer_support.domain.enums import TicketStatus
from customer_support.domain.models import (
    AuditLogEntry,
    PolicyVersionRef,
    Ticket,
    TicketCreateRequest,
    TicketMessage,
    TicketStatusHistoryEntry,
)


class TicketRepository(Protocol):
    async def create_ticket(
        self,
        request: TicketCreateRequest,
        policy_ref: PolicyVersionRef,
        *,
        ticket_id: str,
        ticket_number: str,
        payload_hash: str,
        correlation_id: str,
        actor_id: str,
        actor_type: str,
        actor_role: str,
        audit_entry: AuditLogEntry,
        outbox_payload: Dict[str, Any],
    ) -> Tuple[Ticket, bool]:
        ...

    async def get_ticket(self, ticket_id: str) -> Optional[Ticket]:
        ...

    async def list_customer_tickets(
        self, customer_id: str, *, limit: int = 50, offset: int = 0
    ) -> List[Ticket]:
        ...

    async def list_admin_tickets(
        self,
        *,
        status: Optional[TicketStatus] = None,
        partner_id: Optional[str] = None,
        limit: int = 50,
        offset: int = 0,
    ) -> List[Ticket]:
        ...

    async def transition_ticket(
        self,
        ticket_id: str,
        to_status: TicketStatus,
        *,
        expected_row_version: int,
        actor_id: Optional[str],
        actor_role: str,
        reason: Optional[str],
        correlation_id: str,
        audit_entry: AuditLogEntry,
        outbox_payload: Dict[str, Any],
        resolution_code: Optional[str] = None,
    ) -> Ticket:
        ...

    async def add_message(
        self,
        message: TicketMessage,
        *,
        audit_entry: AuditLogEntry,
        outbox_payload: Dict[str, Any],
    ) -> Tuple[TicketMessage, bool]:
        ...

    async def list_messages(self, ticket_id: str) -> List[TicketMessage]:
        ...

    async def list_status_history(self, ticket_id: str) -> List[TicketStatusHistoryEntry]:
        ...

    async def list_audit_entries(
        self,
        *,
        ticket_id: Optional[str] = None,
        partner_id: Optional[str] = None,
        limit: int = 100,
    ) -> List[AuditLogEntry]:
        ...
