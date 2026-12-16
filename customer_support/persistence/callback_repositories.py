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
        customer_timezone: Optional[str] = None,
        increment_attempt: bool = False,
        last_attempt_outcome: Optional[str] = None,
        completed_at: Optional[str] = None,
        cancelled_at: Optional[str] = None,
        cancel_reason: Optional[str] = None,
        updated_at: str = "",
        history_entry: CallbackHistoryEntry,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_entry: Optional[Dict[str, Any]] = None,
    ) -> CallbackRequest:
        ...
