"""Core domain models and identity contracts for Customer Support (Python 3.9)."""
from dataclasses import dataclass, field
from decimal import Decimal, InvalidOperation
import hashlib
import json
import re
from typing import Any, Dict, FrozenSet, Optional, Tuple

from customer_support.domain.enums import (
    ActionType,
    ApprovalDecision,
    ApprovalState,
    DomainCategory,
    EntityType,
    ExecutionState,
    FinancialState,
    MessageVisibility,
    PartnerCaseStatus,
    PartnerRecoveryState,
    PrincipalType,
    Priority,
    SenderType,
    Severity,
    SourceChannel,
    SupportRole,
    TicketStatus,
)
from customer_support.domain.errors import ValidationError


SAFE_ID_RE = re.compile(r"^[A-Za-z0-9_:/.-]{1,200}$")
CURRENCY_RE = re.compile(r"^[A-Z]{3}$")


def validate_safe_id(value: str, label: str = "identifier") -> str:
    if not isinstance(value, str) or not SAFE_ID_RE.fullmatch(value):
        raise ValidationError("Invalid " + label)
    return value


def validate_non_empty_text(value: str, label: str, max_len: int = 4000) -> str:
    if not isinstance(value, str):
        raise ValidationError(label + " must be text")
    stripped = value.strip()
    if not stripped or len(stripped) > max_len:
        raise ValidationError("Invalid " + label)
    return stripped


def canonical_json_hash(payload: Any) -> str:
    encoded = json.dumps(
        payload,
        sort_keys=True,
        separators=(",", ":"),
        allow_nan=False,
    ).encode("utf-8")
    return hashlib.sha256(encoded).hexdigest()


def validate_money_string(amount: str, currency: str) -> Tuple[str, str]:
    if not isinstance(currency, str) or not CURRENCY_RE.fullmatch(currency):
        raise ValidationError("Invalid currency code")
    if not isinstance(amount, str):
        raise ValidationError("Monetary amount must be decimal string")
    try:
        dec = Decimal(amount)
    except (InvalidOperation, ValueError):
        raise ValidationError("Invalid monetary amount") from None
    if not dec.is_finite() or dec < Decimal("0") or dec != dec.quantize(Decimal("0.01")):
        raise ValidationError("Invalid monetary precision or sign")
    return format(dec, ".2f"), currency


@dataclass(frozen=True)
class SupportPrincipal:
    """Authenticated principal across customer, admin, partner, or service boundaries."""

    actor_id: str
    actor_type: PrincipalType
    role: SupportRole
    partner_ids: FrozenSet[str] = field(default_factory=frozenset)
    team_scopes: FrozenSet[str] = field(default_factory=frozenset)
    session_epoch: Optional[str] = None
    verified_channels: FrozenSet[str] = field(default_factory=frozenset)

    def __post_init__(self) -> None:
        validate_safe_id(self.actor_id, "actor_id")
        if not isinstance(self.actor_type, PrincipalType):
            raise ValidationError("Invalid actor_type")
        if not isinstance(self.role, SupportRole):
            raise ValidationError("Invalid role")
        if self.actor_type == PrincipalType.PARTNER and not self.partner_ids:
            raise ValidationError("Partner principal requires at least one partner_id")
        if self.actor_type == PrincipalType.CUSTOMER and self.role != SupportRole.CUSTOMER:
            raise ValidationError("Customer principal role mismatch")
        if self.actor_type == PrincipalType.CUSTOMER and not self.session_epoch:
            raise ValidationError("Customer principal requires session_epoch")
        for pid in self.partner_ids:
            validate_safe_id(pid, "partner_id")


@dataclass(frozen=True)
class PolicyVersionRef:
    """Immutable snapshot reference pinned to a ticket at creation/evaluation time."""

    policy_id: str
    policy_version_id: str
    version: int
    checksum: str
    rules: Dict[str, Any] = field(default_factory=dict)

    def __post_init__(self) -> None:
        validate_safe_id(self.policy_id, "policy_id")
        validate_safe_id(self.policy_version_id, "policy_version_id")
        if type(self.version) is not int or self.version < 1:
            raise ValidationError("Invalid policy version")
        if not isinstance(self.checksum, str) or len(self.checksum) != 64:
            raise ValidationError("Invalid policy checksum")


@dataclass(frozen=True)
class TicketEntityLink:
    """Order-optional typed entity reference attached to a ticket."""

    entity_type: EntityType
    entity_id: str
    partner_id: Optional[str] = None
    line_id: Optional[str] = None
    external_ref: Optional[str] = None
    snapshot: Dict[str, Any] = field(default_factory=dict)

    def __post_init__(self) -> None:
        if not isinstance(self.entity_type, EntityType):
            raise ValidationError("Invalid entity_type")
        validate_safe_id(self.entity_id, "entity_id")
        if self.partner_id is not None:
            validate_safe_id(self.partner_id, "partner_id")
        if self.line_id is not None:
            validate_safe_id(self.line_id, "line_id")


@dataclass(frozen=True)
class TicketCreateRequest:
    """Validated intake command for creating an orderless or entity-linked ticket."""

    customer_id: str
    category_id: str
    domain_category: DomainCategory
    subject: str
    description: str
    source_channel: SourceChannel
    priority: Priority
    severity: Severity
    idempotency_key: str
    subcategory_id: Optional[str] = None
    intake_verified: bool = True
    entity_links: Tuple[TicketEntityLink, ...] = ()
    metadata: Dict[str, Any] = field(default_factory=dict)

    def __post_init__(self) -> None:
        validate_safe_id(self.customer_id, "customer_id")
        validate_safe_id(self.category_id, "category_id")
        if not isinstance(self.domain_category, DomainCategory):
            raise ValidationError("Invalid domain_category")
        validate_non_empty_text(self.subject, "subject", 255)
        validate_non_empty_text(self.description, "description", 10000)
        if not isinstance(self.source_channel, SourceChannel):
            raise ValidationError("Invalid source_channel")
        if not isinstance(self.priority, Priority):
            raise ValidationError("Invalid priority")
        if not isinstance(self.severity, Severity):
            raise ValidationError("Invalid severity")
        validate_safe_id(self.idempotency_key, "idempotency_key")
        if self.subcategory_id is not None:
            validate_safe_id(self.subcategory_id, "subcategory_id")
        if type(self.intake_verified) is not bool:
            raise ValidationError("intake_verified must be boolean")

    def payload_hash(self) -> str:
        canonical = {
            "customer_id": self.customer_id,
            "category_id": self.category_id,
            "subcategory_id": self.subcategory_id,
            "domain_category": self.domain_category.value,
            "subject": self.subject.strip(),
            "description": self.description.strip(),
            "source_channel": self.source_channel.value,
            "entity_links": [
                {
                    "entity_type": link.entity_type.value,
                    "entity_id": link.entity_id,
                    "partner_id": link.partner_id,
                    "line_id": link.line_id,
                }
                for link in self.entity_links
            ],
        }
        return canonical_json_hash(canonical)


@dataclass(frozen=True)
class Ticket:
    """Authoritative master ticket record."""

    id: str
    ticket_number: str
    customer_id: str
    intake_verified: bool
    category_id: str
    subcategory_id: Optional[str]
    domain_category: DomainCategory
    subject: str
    description: str
    source_channel: SourceChannel
    status: TicketStatus
    priority: Priority
    severity: Severity
    policy_version_id: str
    assigned_queue_id: Optional[str]
    assigned_agent_id: Optional[str]
    escalation_level: int
    idempotency_key: str
    request_payload_hash: str
    row_version: int
    created_at: str
    updated_at: str
    resolved_at: Optional[str] = None
    closed_at: Optional[str] = None
    resolution_code: Optional[str] = None
    entity_links: Tuple[TicketEntityLink, ...] = ()
    metadata: Dict[str, Any] = field(default_factory=dict)


@dataclass(frozen=True)
class TicketMessage:
    id: str
    ticket_id: str
    sender_id: Optional[str]
    sender_type: SenderType
    visibility: MessageVisibility
    body: str
    created_at: str
    partner_case_id: Optional[str] = None
    channel: str = "APP"
    client_message_id: Optional[str] = None

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "message_id")
        validate_safe_id(self.ticket_id, "ticket_id")
        if self.sender_id is not None:
            validate_safe_id(self.sender_id, "sender_id")
        if not isinstance(self.sender_type, SenderType):
            raise ValidationError("Invalid sender_type")
        if not isinstance(self.visibility, MessageVisibility):
            raise ValidationError("Invalid visibility")
        validate_non_empty_text(self.body, "message body", 10000)
        if self.partner_case_id is not None and self.visibility == MessageVisibility.CUSTOMER_PUBLIC:
            raise ValidationError("Partner-scoped message cannot use CUSTOMER_PUBLIC directly")


@dataclass(frozen=True)
class TicketStatusHistoryEntry:
    id: str
    ticket_id: str
    from_status: Optional[TicketStatus]
    to_status: TicketStatus
    actor_id: Optional[str]
    actor_role: str
    reason: Optional[str]
    correlation_id: str
    occurred_at: str


@dataclass(frozen=True)
class PartnerCaseContract:
    """Line-isolated partner subcase contract (full persistence in Phase 1B)."""

    id: str
    ticket_id: str
    partner_id: str
    status: PartnerCaseStatus
    scope_key: str
    scope: Dict[str, Any]
    row_version: int
    order_id: Optional[str] = None
    connection_id: Optional[str] = None
    provider: Optional[str] = None
    linked_incident_id: Optional[str] = None

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "partner_case_id")
        validate_safe_id(self.ticket_id, "ticket_id")
        validate_safe_id(self.partner_id, "partner_id")
        if not isinstance(self.status, PartnerCaseStatus):
            raise ValidationError("Invalid partner case status")
        validate_safe_id(self.scope_key, "scope_key")


@dataclass(frozen=True)
class ResolutionIntent:
    """Phase 1A contract for proposing a resolution without direct financial execution."""

    id: str
    ticket_id: str
    policy_version_id: str
    action_type: ActionType
    command_key: str
    proposed_by: str
    payload: Dict[str, Any]
    payload_hash: str
    approval_state: ApprovalState = ApprovalState.PENDING
    execution_state: ExecutionState = ExecutionState.PROPOSED
    financial_state: FinancialState = FinancialState.NONE
    partner_recovery_state: PartnerRecoveryState = PartnerRecoveryState.NOT_APPLICABLE
    amount: Optional[str] = None
    currency: Optional[str] = None
    partner_case_id: Optional[str] = None
    row_version: int = 1

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "resolution_id")
        validate_safe_id(self.ticket_id, "ticket_id")
        validate_safe_id(self.policy_version_id, "policy_version_id")
        if not isinstance(self.action_type, ActionType):
            raise ValidationError("Invalid action_type")
        validate_safe_id(self.command_key, "command_key")
        validate_safe_id(self.proposed_by, "proposed_by")
        if (self.amount is None) != (self.currency is None):
            raise ValidationError("amount and currency must both be set or both omitted")
        if self.amount is not None and self.currency is not None:
            validate_money_string(self.amount, self.currency)
        if not isinstance(self.payload_hash, str) or len(self.payload_hash) != 64:
            raise ValidationError("Invalid payload_hash")


@dataclass(frozen=True)
class ActionApprovalRecord:
    """Immutable maker-checker approval record bound to exact payload_hash."""

    id: str
    action_id: str
    reviewer_id: str
    reviewer_role: SupportRole
    decision: ApprovalDecision
    payload_hash: str
    decided_at: str
    remarks: Optional[str] = None

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "approval_id")
        validate_safe_id(self.action_id, "action_id")
        validate_safe_id(self.reviewer_id, "reviewer_id")
        if not isinstance(self.reviewer_role, SupportRole):
            raise ValidationError("Invalid reviewer_role")
        if not isinstance(self.decision, ApprovalDecision):
            raise ValidationError("Invalid decision")
        if not isinstance(self.payload_hash, str) or len(self.payload_hash) != 64:
            raise ValidationError("Invalid payload_hash")


@dataclass(frozen=True)
class AuditLogEntry:
    id: str
    actor_id: Optional[str]
    actor_type: str
    actor_role: str
    action: str
    entity_type: str
    entity_id: str
    correlation_id: str
    diff: Dict[str, Any]
    occurred_at: str
    ticket_id: Optional[str] = None
    partner_id: Optional[str] = None
