"""Pydantic Schemas for Human Support Channels & Callback Requests (Python 3.9)."""
from typing import Any, Dict, List, Optional
from pydantic import BaseModel, ConfigDict, Field


class LiveAgentChatRequestBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    chat_session_id: Optional[str] = Field(None, max_length=64)
    ticket_id: Optional[str] = Field(None, max_length=64)
    reason: str = Field(default="Customer requested live agent", min_length=1, max_length=1000)
    is_safety_urgent: bool = False


class CallbackCreateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    contact_ref: str = Field(..., min_length=2, max_length=128)
    contact_masked_hint: Optional[str] = Field(None, max_length=32)
    explicit_consent_confirmed: bool
    preferred_window_start: Optional[str] = None
    preferred_window_end: Optional[str] = None
    preferred_slot_id: Optional[str] = Field(None, max_length=64)
    customer_timezone: str = Field(default="Asia/Kolkata", min_length=2, max_length=64)
    ticket_id: Optional[str] = Field(None, max_length=64)
    chat_session_id: Optional[str] = Field(None, max_length=64)
    domain_category: str = Field(default="GENERAL", max_length=40)
    priority: str = Field(default="P2", max_length=8)
    is_safety_urgent: bool = False
    issue_summary: Optional[str] = Field(None, max_length=1000)
    source_surface: str = Field(default="CUSTOMER_CARE", max_length=40)
    create_ticket: bool = True
    enquiry_only: bool = False
    idempotency_key: str = Field(..., min_length=1, max_length=128)


class CallbackRescheduleBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    preferred_window_start: Optional[str] = None
    preferred_window_end: Optional[str] = None
    preferred_slot_id: Optional[str] = Field(None, max_length=64)
    customer_timezone: str = Field(default="Asia/Kolkata", min_length=2, max_length=64)
    expected_row_version: int = Field(..., ge=1)
    reason: Optional[str] = Field(None, max_length=300)


class CallbackCancelBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_row_version: int = Field(..., ge=1)
    reason: str = Field(default="Cancelled by customer", min_length=1, max_length=300)


class HumanChannelConfigUpdateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    enabled: bool
    operating_timezone: str = Field(..., min_length=2, max_length=64)
    operating_hours: Dict[str, Any]
    holidays: List[str] = Field(default_factory=list)
    callback_windows: Optional[List[Dict[str, Any]]] = None
    sla_target_seconds: int = Field(default=1800, ge=60, le=604800)
    max_attempts: int = Field(default=3, ge=1, le=10)
    expected_row_version: Optional[int] = Field(None, ge=1)


class CallbackAssignBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    assigned_agent_id: str = Field(..., min_length=1, max_length=64)
    assigned_queue_id: Optional[str] = Field(None, max_length=64)
    assigned_team_id: Optional[str] = Field(None, max_length=64)
    assignment_reason: Optional[str] = Field(None, max_length=240)
    next_action: Optional[str] = Field(None, max_length=40)
    scheduled_window_start: Optional[str] = None
    scheduled_window_end: Optional[str] = None
    scheduled_slot_id: Optional[str] = Field(None, max_length=64)
    expected_row_version: int = Field(..., ge=1)


class CallbackBulkAssignItemBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    callback_id: str = Field(..., min_length=1, max_length=64)
    expected_row_version: int = Field(..., ge=1)


class CallbackBulkAssignBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    items: List[CallbackBulkAssignItemBody] = Field(..., min_length=1, max_length=100)
    assigned_agent_id: str = Field(..., min_length=1, max_length=64)
    assigned_queue_id: Optional[str] = Field(None, max_length=64)
    assigned_team_id: Optional[str] = Field(None, max_length=64)
    reason: str = Field(..., min_length=3, max_length=240)


class CallbackAttemptBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    outcome: str = Field(..., min_length=2, max_length=48)
    notes: Optional[str] = Field(None, max_length=500)
    duration_seconds: Optional[int] = Field(None, ge=0, le=86400)
    disposition: Optional[str] = Field(None, max_length=64)
    next_action: Optional[str] = Field(None, max_length=40)
    call_mode: Optional[str] = Field(None, max_length=32)
    close_as_enquiry: bool = False
    link_ticket_id: Optional[str] = Field(None, max_length=64)
    create_follow_up_ticket: bool = False
    follow_up_subject: Optional[str] = Field(None, max_length=255)
    escalate_to_safety: bool = False
    next_window_start: Optional[str] = None
    next_window_end: Optional[str] = None
    next_slot_id: Optional[str] = Field(None, max_length=64)
    expected_row_version: int = Field(..., ge=1)


class CallbackTicketLinkBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    mode: str = Field(default="LINK_EXISTING", max_length=32)
    ticket_id: Optional[str] = Field(None, max_length=64)
    subject: Optional[str] = Field(None, max_length=255)
    description: Optional[str] = Field(None, max_length=4000)
    domain_category: str = Field(default="GENERAL", max_length=40)
    priority: str = Field(default="P2", max_length=8)
    expected_row_version: int = Field(..., ge=1)


class CallbackContactRevealBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    reason: str = Field(..., min_length=5, max_length=240)
