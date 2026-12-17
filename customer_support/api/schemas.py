"""Pydantic request/response schemas for Phase 1A APIs (Python 3.9 compatible)."""
from typing import Any, Dict, List, Optional

from pydantic import BaseModel, ConfigDict, Field

from customer_support.domain.enums import (
    DomainCategory,
    EntityType,
    MessageVisibility,
    Priority,
    Severity,
    SourceChannel,
    TicketStatus,
)


class EntityLinkBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    entity_type: EntityType
    entity_id: str = Field(min_length=1, max_length=200)
    partner_id: Optional[str] = Field(default=None, max_length=200)
    line_id: Optional[str] = Field(default=None, max_length=200)
    external_ref: Optional[str] = Field(default=None, max_length=200)


class CustomerTicketCreateBody(BaseModel):
    """Customer payload strictly forbids customer_id/role/actor_id fields (extra='forbid')."""

    model_config = ConfigDict(extra="forbid")

    category_id: str = Field(min_length=1, max_length=200)
    subcategory_id: Optional[str] = Field(default=None, max_length=200)
    domain_category: DomainCategory
    subject: str = Field(min_length=1, max_length=255)
    description: str = Field(min_length=1, max_length=10000)
    source_channel: SourceChannel = SourceChannel.FLUTTER_APP
    priority: Priority = Priority.P3
    severity: Severity = Severity.MEDIUM
    idempotency_key: str = Field(min_length=1, max_length=200)
    entity_links: List[EntityLinkBody] = Field(default_factory=list, max_length=20)
    metadata: Dict[str, Any] = Field(default_factory=dict)


class AdminTicketCreateBody(CustomerTicketCreateBody):
    """Agent-assisted creation explicitly accepts target customer_id."""

    customer_id: str = Field(min_length=1, max_length=200)


class TransitionBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    to_status: TicketStatus
    expected_row_version: int = Field(ge=1)
    reason: Optional[str] = Field(default=None, max_length=2000)
    resolution_code: Optional[str] = Field(default=None, max_length=64)


class MessagePostBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    body: str = Field(min_length=1, max_length=10000)
    visibility: MessageVisibility = MessageVisibility.CUSTOMER_PUBLIC
    client_message_id: Optional[str] = Field(default=None, max_length=128)
    channel: str = Field(default="APP", max_length=24)


class CustomerTicketSummaryView(BaseModel):
    id: str
    ticket_number: str
    domain_category: str
    subject: str
    status_label: str
    status: str
    updated_at: str


class CustomerTicketDetailView(CustomerTicketSummaryView):
    priority: str
    policy_version_id: str
    row_version: int
    created_at: str
    entity_links: List[Dict[str, Any]]
    related_callbacks: List[Dict[str, Any]] = Field(default_factory=list)


class AdminTicketView(BaseModel):
    id: str
    ticket_number: str
    customer_id: str
    intake_verified: bool
    category_id: str
    subcategory_id: Optional[str] = None
    domain_category: str
    subject: str
    description: str
    source_channel: str
    status: str
    priority: str
    severity: str
    assigned_queue_id: Optional[str] = None
    assigned_agent_id: Optional[str] = None
    policy_version_id: str
    row_version: int
    created_at: str
    updated_at: str
    resolved_at: Optional[str] = None
    closed_at: Optional[str] = None
    entity_links: List[Dict[str, Any]]
    related_callbacks: List[Dict[str, Any]] = Field(default_factory=list)


class MessageView(BaseModel):
    id: str
    ticket_id: str
    sender_id: Optional[str] = None
    sender_type: str
    visibility: str
    body: str
    channel: str
    created_at: str


class AuditEntryView(BaseModel):
    id: str
    actor_id: Optional[str] = None
    actor_type: str
    actor_role: str
    action: str
    entity_type: str
    entity_id: str
    ticket_id: Optional[str] = None
    partner_id: Optional[str] = None
    correlation_id: str
    diff: Dict[str, Any]
    occurred_at: str
