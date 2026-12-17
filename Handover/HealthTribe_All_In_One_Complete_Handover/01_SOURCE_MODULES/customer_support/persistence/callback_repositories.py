"""Repository Protocols for Human Support Channels & Callback Requests (Python 3.9)."""
from typing import Any, Dict, List, Optional, Protocol, Tuple, Union

from customer_support.domain.models import AuditLogEntry
from customer_support.domain.phase4c_callbacks import (
    CallbackHistoryEntry,
    CallbackRequest,
    HumanSupportChannelConfig,
)


class CallbackRepository(Protocol):
    async def list_channel_configs(self) -> List[HumanSupportChannelConfig]:
        ...

    async def get_channel_config(self, channel_type: str) -> Optional[HumanSupportChannelConfig]:
        ...

    async def upsert_channel_config(
        self,
        cfg: HumanSupportChannelConfig,
        *,
        expected_row_version: Optional[int] = None,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> HumanSupportChannelConfig:
        ...

    async def create_or_get_callback(
        self,
        cb: CallbackRequest,
        history_entry: CallbackHistoryEntry,
        *,
        slot_capacity_limit: Optional[int] = None,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_entry: Dict[str, Any],
    ) -> Tuple[CallbackRequest, bool]:
        ...

    async def get_callback(self, callback_id: str) -> Optional[CallbackRequest]:
        ...

    async def list_callbacks(
        self,
        *,
        customer_id: Optional[str] = None,
        ticket_id: Optional[str] = None,
        status: Optional[str] = None,
        assigned_agent_id: Optional[str] = None,
        limit: int = 50,
    ) -> List[CallbackRequest]:
        ...

    async def list_callback_history(self, callback_id: str) -> List[CallbackHistoryEntry]:
        ...

    async def count_active_callbacks_by_slot(
        self,
        *,
        exclude_callback_id: Optional[str] = None,
    ) -> Tuple[Dict[str, int], Dict[Tuple[str, str], int]]:
        ...

    async def update_callback(
        self,
        callback_id: str,
        *,
        expected_row_version: int,
        status: Optional[str] = None,
        assigned_queue_id: Optional[str] = None,
        assigned_agent_id: Optional[str] = None,
        preferred_window_start: Optional[str] = None,
        preferred_window_end: Optional[str] = None,
        preferred_slot_id: Optional[str] = None,
        preferred_slot_code: Optional[str] = None,
        scheduled_slot_id: Optional[str] = None,
        scheduled_slot_code: Optional[str] = None,
        slot_capacity_limit: Optional[int] = None,
        customer_timezone: Optional[str] = None,
        increment_attempt: bool = False,
        last_attempt_outcome: Optional[str] = None,
        ticket_id: Optional[str] = None,
        priority: Optional[str] = None,
        domain_category: Optional[str] = None,
        is_safety_urgent: Optional[bool] = None,
        sla_due_at: Optional[str] = None,
        assigned_team_id: Optional[str] = None,
        assignment_reason: Optional[str] = None,
        next_action: Optional[str] = None,
        last_call_mode: Optional[str] = None,
        last_duration_seconds: Optional[int] = None,
        last_disposition: Optional[str] = None,
        enquiry_closed_without_ticket: Optional[bool] = None,
        completed_at: Optional[str] = None,
        cancelled_at: Optional[str] = None,
        cancel_reason: Optional[str] = None,
        updated_at: str = "",
        history_entry: CallbackHistoryEntry,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_entry: Optional[Dict[str, Any]] = None,
    ) -> CallbackRequest:
        ...

    async def list_callbacks_by_ticket(
        self, ticket_id: str, *, include_history: bool = True
    ) -> List[Tuple[CallbackRequest, List[CallbackHistoryEntry]]]:
        ...

    async def search_admin_callbacks(
        self,
        *,
        actor_id: Optional[str] = None,
        view: str = "ALL_OPEN",
        status: Optional[str] = None,
        priority: Optional[str] = None,
        domain_category: Optional[str] = None,
        source_surface: Optional[str] = None,
        assigned_queue_id: Optional[str] = None,
        assigned_team_id: Optional[str] = None,
        assigned_agent_id: Optional[str] = None,
        slot_code: Optional[str] = None,
        preferred_date: Optional[str] = None,
        is_safety_urgent: Optional[bool] = None,
        has_ticket: Optional[bool] = None,
        ticket_id: Optional[str] = None,
        q: Optional[str] = None,
        sort_by: str = "URGENCY_SLA",
        limit: int = 50,
        offset: int = 0,
        now_utc: Optional[Any] = None,
        max_attempts_default: int = 3,
        tz_name: str = "Asia/Kolkata",
    ) -> Dict[str, Any]:
        ...

    async def append_callback_audit_event(
        self,
        history_entry: CallbackHistoryEntry,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> None:
        ...
