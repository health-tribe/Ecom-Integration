"""Pydantic request/response models for Customer Support Phase 1B APIs (Python 3.9)."""
from typing import Any, Dict, List, Optional

from pydantic import BaseModel, ConfigDict, Field

from customer_support.domain.enums import (
    AgentAvailabilityState,
    AssignmentStrategy,
    DomainCategory,
    ParticipantRole,
    PartnerCaseStatus,
    PortalMode,
    Priority,
    QueueMemberRole,
    QueueScope,
    RelationshipType,
    Severity,
)


class CategoryCreateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    code: str = Field(min_length=2, max_length=64)
    name: str = Field(min_length=1, max_length=200)
    domain_category: DomainCategory
    default_priority: Priority = Priority.P2
    default_severity: Severity = Severity.MEDIUM
    parent_id: Optional[str] = None
    description: Optional[str] = Field(default=None, max_length=1000)
    default_queue_id: Optional[str] = None
    default_policy_id: Optional[str] = None
    form_schema: Optional[Dict[str, Any]] = None
    evidence_required: bool = False
    is_customer_visible: bool = True
    is_internal_only: bool = False
    is_safety_critical: bool = False
    display_order: int = 0
    metadata: Dict[str, Any] = Field(default_factory=dict)


class CategoryUpdateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    name: Optional[str] = Field(default=None, min_length=1, max_length=200)
    parent_id: Optional[str] = None
    clear_parent: bool = False
    default_priority: Optional[Priority] = None
    default_severity: Optional[Severity] = None
    description: Optional[str] = Field(default=None, max_length=1000)
    default_queue_id: Optional[str] = None
    default_policy_id: Optional[str] = None
    form_schema: Optional[Dict[str, Any]] = None
    evidence_required: Optional[bool] = None
    is_customer_visible: Optional[bool] = None
    is_internal_only: Optional[bool] = None
    is_safety_critical: Optional[bool] = None
    active: Optional[bool] = None
    display_order: Optional[int] = None
    metadata: Optional[Dict[str, Any]] = None


class QueueCreateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    code: str = Field(min_length=2, max_length=64)
    name: str = Field(min_length=1, max_length=200)
    scope: QueueScope
    assignment_strategy: AssignmentStrategy = AssignmentStrategy.MANUAL
    partner_id: Optional[str] = None
    team_name: Optional[str] = Field(default=None, max_length=128)
    description: Optional[str] = Field(default=None, max_length=1000)
    default_priority: Priority = Priority.P2
    max_capacity_per_agent: int = Field(default=15, ge=1, le=200)
    escalation_policy_id: Optional[str] = None
    fallback_queue_id: Optional[str] = None


class QueueUpdateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    active: bool


class QueueMemberUpsertBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    agent_id: str = Field(min_length=1, max_length=128)
    role_in_queue: QueueMemberRole = QueueMemberRole.AGENT
    skills: List[str] = Field(default_factory=list)
    partner_scope_id: Optional[str] = None
    max_concurrent: int = Field(default=10, ge=1, le=200)
    is_supervisor: bool = False
    active: bool = True


class AvailabilityUpdateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    state: AgentAvailabilityState
    capacity: Optional[int] = Field(default=None, ge=0, le=200)
    partner_scope_id: Optional[str] = None
    shift_end_at: Optional[str] = None
    expected_row_version: Optional[int] = Field(default=None, ge=0)


class RoutingRuleCreateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    code: str = Field(min_length=2, max_length=64)
    version: int = Field(default=1, ge=1)
    name: str = Field(min_length=1, max_length=200)
    priority: int = Field(ge=0, le=10000)
    conditions: Dict[str, Any]
    target_queue_id: str = Field(min_length=1, max_length=128)
    assignment_strategy: AssignmentStrategy = AssignmentStrategy.MANUAL
    is_safety_override: bool = False
    partner_id: Optional[str] = None
    notes: Optional[str] = Field(default=None, max_length=500)
    publish: bool = False


class RoutingSimulateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    context: Dict[str, Any]
    fallback_queue_id: str = Field(min_length=1, max_length=128)


class TicketRouteBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    fallback_queue_id: str = Field(min_length=1, max_length=128)
    extra_context: Dict[str, Any] = Field(default_factory=dict)


class TicketAssignBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_row_version: int = Field(ge=1)
    queue_id: Optional[str] = None
    agent_id: Optional[str] = None
    reason: str = Field(min_length=1, max_length=500)
    assignment_type: str = Field(default="MANUAL", max_length=32)


class TicketClaimBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_row_version: int = Field(ge=1)
    queue_id: Optional[str] = None
    reason: str = Field(default="Agent self-claim", min_length=1, max_length=500)


class PartnerProfileUpsertBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    partner_name: str = Field(min_length=1, max_length=200)
    portal_mode: PortalMode = PortalMode.PORTAL
    supported_categories: List[str] = Field(default_factory=list)
    supported_resolution_types: List[str] = Field(default_factory=list)
    default_queue_id: Optional[str] = None
    support_contacts: List[Dict[str, str]] = Field(default_factory=list)
    escalation_contacts: List[Dict[str, str]] = Field(default_factory=list)
    business_calendar_ref: Optional[str] = None
    sla_policy_ref: Optional[str] = None
    evidence_requirements: Dict[str, Any] = Field(default_factory=dict)
    active: bool = True


class PartnerCaseCreateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    ticket_id: str = Field(min_length=1, max_length=128)
    scope_key: str = Field(min_length=2, max_length=64)
    issue_category_id: str = Field(min_length=1, max_length=128)
    summary: str = Field(default="", max_length=2000)
    order_id: Optional[str] = None
    fulfilment_unit_id: Optional[str] = None
    assigned_queue_id: Optional[str] = None
    linked_incident_id: Optional[str] = None
    is_blocking: bool = True
    sla_policy_ref: Optional[str] = None


class PartnerCaseAcknowledgeBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_row_version: int = Field(ge=1)
    note: Optional[str] = Field(default=None, max_length=1000)


class PartnerCaseProposeResolutionBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_row_version: int = Field(ge=1)
    proposed_action: str = Field(min_length=1, max_length=64)
    amount: Optional[str] = None
    currency: Optional[str] = Field(default=None, max_length=8)
    reason: str = Field(min_length=1, max_length=1000)


class PartnerCaseTransitionBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    to_status: PartnerCaseStatus
    expected_row_version: int = Field(ge=1)
    note: Optional[str] = Field(default=None, max_length=1000)


class RelationshipCreateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    related_ticket_id: str = Field(min_length=1, max_length=128)
    relation_type: RelationshipType
    notes: Optional[str] = Field(default=None, max_length=1000)
    incident_ref: Optional[str] = Field(default=None, max_length=128)


class ParticipantAddBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    actor_id: str = Field(min_length=1, max_length=128)
    participant_role: ParticipantRole
    partner_id: Optional[str] = None
    can_view_internal_notes: bool = False
    can_reply: bool = True
