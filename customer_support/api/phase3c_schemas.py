"""Pydantic v2 HTTP schemas for Phase 3C Notification & Deep-Link routes (Python 3.9)."""
from typing import Any, Dict, Optional

from pydantic import BaseModel, ConfigDict, Field

from customer_support.domain.enums import NotificationChannel, NotificationDeliveryState


class NotificationTemplateUpsertBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    code: str = Field(..., min_length=2, max_length=64)
    locale: str = Field(default="en-IN", min_length=2, max_length=16)
    version: int = Field(default=1, ge=1)
    channel: NotificationChannel
    subject_template: Optional[str] = Field(default=None, max_length=255)
    body_template: str = Field(..., min_length=1, max_length=2000)
    active: bool = True


class NotificationTemplateView(BaseModel):
    id: str
    code: str
    locale: str
    version: int
    channel: NotificationChannel
    subject_template: Optional[str]
    body_template: str
    active: bool
    created_at: str


class NotificationDeliveryView(BaseModel):
    id: str
    ticket_id: str
    partner_case_id: Optional[str]
    template_id: str
    channel: NotificationChannel
    recipient_ref: str
    recipient_type: str
    partner_id: Optional[str]
    state: NotificationDeliveryState
    dedupe_key: str
    idempotency_key: str = ""
    operation_id: Optional[str] = None
    attempts: int
    max_attempts: int
    next_attempt_at: Optional[str]
    provider_message_id: Optional[str]
    provider_ack_status: Optional[str] = None
    delivery_confirmation_status: Optional[str] = None
    correlation_id: Optional[str] = None
    fencing_token: int = 0
    row_version: int = 1
    provider_name: Optional[str] = None
    sanitized_error: Optional[str]
    metadata: Dict[str, Any]
    created_at: str
    sent_at: Optional[str]
    updated_at: str


class NotificationDispatchResult(BaseModel):
    outbox: Dict[str, int]
    delivery: Dict[str, int]


class NotificationDeliveryCallbackBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    delivery_id: Optional[str] = Field(default=None, max_length=64)
    provider_name: str = Field(..., min_length=2, max_length=64)
    provider_message_id: Optional[str] = Field(default=None, max_length=128)
    operation_id: Optional[str] = Field(default=None, max_length=128)
    attempt_number: int = Field(..., ge=1)
    status: NotificationDeliveryState
    callback_event_id: Optional[str] = Field(default=None, max_length=128)
    error_detail: Optional[str] = Field(default=None, max_length=300)


class DeepLinkResolutionView(BaseModel):
    ticket_id: str
    partner_case_id: Optional[str] = None
    target_screen: str
    recipient_type: str
