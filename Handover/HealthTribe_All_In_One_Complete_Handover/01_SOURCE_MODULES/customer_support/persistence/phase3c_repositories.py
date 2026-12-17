"""Repository Protocol for Phase 3C Notification Templates & Deliveries (Python 3.9)."""
from typing import Any, Dict, List, Optional, Protocol, Tuple, Union

from customer_support.domain.models import AuditLogEntry
from customer_support.domain.phase3c_models import NotificationDelivery, NotificationTemplate


class Phase3CRepository(Protocol):
    async def upsert_template(
        self,
        template: NotificationTemplate,
        *,
        audit_entry: Optional[Union[AuditLogEntry, Dict[str, Any]]] = None,
    ) -> NotificationTemplate:
        ...

    async def get_active_template(
        self, *, code: str, channel: str, locale: str = "en-IN"
    ) -> Optional[NotificationTemplate]:
        ...

    async def get_template(self, template_id: str) -> Optional[NotificationTemplate]:
        ...

    async def list_templates(self, *, active_only: bool = False) -> List[NotificationTemplate]:
        ...

    async def enqueue_delivery(
        self,
        delivery: NotificationDelivery,
        *,
        audit_entry: Optional[Union[AuditLogEntry, Dict[str, Any]]] = None,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Tuple[NotificationDelivery, bool]:
        ...

    async def get_delivery(self, delivery_id: str) -> Optional[NotificationDelivery]:
        ...

    async def list_deliveries(
        self,
        *,
        ticket_id: Optional[str] = None,
        state: Optional[str] = None,
        partner_id: Optional[str] = None,
        limit: int = 100,
    ) -> List[NotificationDelivery]:
        ...

    async def list_due_deliveries(self, *, now_utc: str, limit: int = 50) -> List[NotificationDelivery]:
        ...

    async def get_delivery_by_provider_message_id(
        self, provider_message_id: str
    ) -> Optional[NotificationDelivery]:
        ...

    async def claim_due_deliveries(
        self,
        *,
        worker_id: str,
        lease_expires_at: str,
        now_utc: str,
        limit: int = 50,
    ) -> List[Tuple[NotificationDelivery, bool]]:
        ...

    async def begin_delivery_dispatch(
        self,
        delivery_id: str,
        *,
        worker_id: str,
        expected_fencing_token: int,
        expected_row_version: int,
        operation_id: str,
        idempotency_key: str,
        updated_at: str,
        provider_name: Optional[str] = None,
    ) -> NotificationDelivery:
        ...

    async def finalize_delivery_outcome(
        self,
        delivery_id: str,
        *,
        worker_id: str,
        expected_fencing_token: int,
        expected_row_version: int,
        next_state: str,
        provider_message_id: Optional[str],
        provider_ack_status: Optional[str],
        delivery_confirmation_status: Optional[str],
        sanitized_error: Optional[str],
        next_attempt_at: Optional[str],
        sent_at: Optional[str],
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> NotificationDelivery:
        ...

    async def apply_delivery_callback(
        self,
        *,
        delivery_id: Optional[str],
        provider_name: str,
        provider_message_id: Optional[str],
        operation_id: Optional[str],
        attempt_number: int,
        target_state: str,
        callback_event_id: Optional[str],
        sanitized_error: Optional[str],
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> Tuple[NotificationDelivery, bool]:
        ...

    async def replay_delivery(
        self,
        delivery_id: str,
        *,
        now_utc: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> NotificationDelivery:
        ...
