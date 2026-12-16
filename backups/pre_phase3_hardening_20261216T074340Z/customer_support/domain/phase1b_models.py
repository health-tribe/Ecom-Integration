"""Phase 1B domain models and declarative rule validators (Python 3.9 compatible)."""
from dataclasses import dataclass, field
import re
from typing import Any, Dict, FrozenSet, List, Optional, Tuple

from customer_support.domain.enums import (
    AgentAvailabilityState,
    AssignmentStrategy,
    DomainCategory,
    EntityType,
    FormFieldType,
    ParticipantRole,
    PartnerCaseStatus,
    PortalMode,
    Priority,
    QueueMemberRole,
    QueueScope,
    RelationshipType,
    RoutingLogic,
    RoutingOperator,
    RoutingRuleStatus,
    Severity,
)
from customer_support.domain.errors import ValidationError
from customer_support.domain.models import validate_non_empty_text, validate_safe_id


ALLOWED_CONDITION_FIELDS = frozenset({
    "category_id",
    "category_code",
    "subcategory_id",
    "domain_category",
    "priority",
    "severity",
    "source_channel",
    "partner_id",
    "product_category",
    "entity_type",
    "linked_entity_types",
    "fulfilment_unit_id",
    "is_safety_incident",
    "is_compliance_incident",
    "intake_verified",
    "customer_tier",
    "country_code",
})

_DANGEROUS_CODE_PATTERNS = (
    re.compile(r"\b(eval|exec|__import__|import|lambda|compile|globals|locals)\b", re.IGNORECASE),
    re.compile(r"\b(select|insert|update|delete|drop|alter|union|create)\b\s+", re.IGNORECASE),
    re.compile(r"[;`]|__[a-zA-Z0-9_]+__"),
)

_SAFE_CODE_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.:/-]{1,63}$")


def validate_safe_code(value: str, label: str = "code") -> str:
    if not isinstance(value, str) or not _SAFE_CODE_RE.match(value):
        raise ValidationError(f"Invalid {label}")
    return value


def reject_executable_payload(value: Any, label: str = "expression") -> None:
    """Reject arbitrary executable code, Python expressions, or SQL fragments in config."""
    if isinstance(value, str):
        for pat in _DANGEROUS_CODE_PATTERNS:
            if pat.search(value):
                raise ValidationError(
                    f"Executable code or SQL-like syntax rejected in {label}"
                )
    elif isinstance(value, dict):
        for k, v in value.items():
            if isinstance(k, str) and (k.startswith("$") or k.startswith("__")):
                raise ValidationError(f"Disallowed key '{k}' in {label}")
            reject_executable_payload(v, label=label)
    elif isinstance(value, (list, tuple)):
        for item in value:
            reject_executable_payload(item, label=label)


def validate_declarative_condition(condition: Dict[str, Any], *, max_depth: int = 4, depth: int = 0) -> None:
    """Validate declarative ALL/ANY condition trees used in forms and routing."""
    if depth > max_depth:
        raise ValidationError("Condition nesting depth exceeds maximum allowed")
    if not isinstance(condition, dict) or not condition:
        raise ValidationError("Condition must be a non-empty dictionary")
    reject_executable_payload(condition, label="condition")

    if "all" in condition or "any" in condition:
        if "all" in condition and "any" in condition:
            raise ValidationError("Condition node cannot combine 'all' and 'any' at same level")
        key = "all" if "all" in condition else "any"
        children = condition.get(key)
        if not isinstance(children, list) or not children:
            raise ValidationError(f"Condition '{key}' must be a non-empty list")
        extra = set(condition.keys()) - {key}
        if extra:
            raise ValidationError(f"Unexpected keys in group condition: {sorted(extra)}")
        for child in children:
            validate_declarative_condition(child, max_depth=max_depth, depth=depth + 1)
        return

    allowed_leaf_keys = {"field", "op", "value"}
    keys = set(condition.keys())
    if keys != allowed_leaf_keys and keys != {"field", "op"}:
        raise ValidationError("Leaf condition must specify 'field', 'op', and optional 'value'")
    field_name = condition.get("field")
    op_name = condition.get("op")
    if not isinstance(field_name, str) or not field_name.strip():
        raise ValidationError("Condition 'field' must be a non-empty string")
    try:
        op = RoutingOperator(str(op_name))
    except ValueError as exc:
        raise ValidationError(f"Unsupported declarative operator: {op_name}") from exc
    if op == RoutingOperator.EXISTS:
        return
    if "value" not in condition:
        raise ValidationError(f"Operator '{op.value}' requires 'value'")


def evaluate_declarative_condition(condition: Dict[str, Any], context: Dict[str, Any]) -> bool:
    """Safely evaluate a validated declarative ALL/ANY condition against context."""
    validate_declarative_condition(condition)
    if "all" in condition:
        return all(evaluate_declarative_condition(c, context) for c in condition["all"])
    if "any" in condition:
        return any(evaluate_declarative_condition(c, context) for c in condition["any"])

    field_name = str(condition["field"])
    op = RoutingOperator(str(condition["op"]))
    expected = condition.get("value")
    actual = context.get(field_name)

    if op == RoutingOperator.EXISTS:
        return field_name in context and actual is not None and actual != "" and actual != []
    if op == RoutingOperator.BOOL:
        return bool(actual) is bool(expected)
    if op == RoutingOperator.EQ:
        return actual == expected
    if op == RoutingOperator.NEQ:
        return actual != expected
    if op == RoutingOperator.IN:
        return isinstance(expected, (list, tuple, set, frozenset)) and actual in expected
    if op == RoutingOperator.NOT_IN:
        return isinstance(expected, (list, tuple, set, frozenset)) and actual not in expected
    if op == RoutingOperator.CONTAINS:
        if isinstance(actual, str) and isinstance(expected, str):
            return expected.lower() in actual.lower()
        if isinstance(actual, (list, tuple, set, frozenset)):
            return expected in actual
        return False
    if op in (RoutingOperator.GT, RoutingOperator.GTE, RoutingOperator.LT, RoutingOperator.LTE):
        if actual is None or expected is None or isinstance(actual, bool) or isinstance(expected, bool):
            return False
        try:
            a_num = float(actual)
            e_num = float(expected)
        except (TypeError, ValueError):
            return False
        if op == RoutingOperator.GT:
            return a_num > e_num
        if op == RoutingOperator.GTE:
            return a_num >= e_num
        if op == RoutingOperator.LT:
            return a_num < e_num
        return a_num <= e_num
    return False


@dataclass(frozen=True)
class FormFieldDef:
    name: str
    label: str
    field_type: FormFieldType
    required: bool = False
    options: Tuple[str, ...] = ()
    visible_when: Optional[Dict[str, Any]] = None
    required_when: Optional[Dict[str, Any]] = None
    min_length: Optional[int] = None
    max_length: Optional[int] = None
    min_value: Optional[float] = None
    max_value: Optional[float] = None

    def __post_init__(self) -> None:
        validate_safe_code(self.name, "field.name")
        validate_non_empty_text(self.label, "field.label", max_len=200)
        if not isinstance(self.field_type, FormFieldType):
            raise ValidationError("Invalid form field_type")
        if self.field_type in (FormFieldType.SINGLE_SELECT, FormFieldType.MULTI_SELECT):
            if not self.options:
                raise ValidationError(f"Field '{self.name}' select type requires non-empty options")
        if self.visible_when is not None:
            validate_declarative_condition(self.visible_when)
        if self.required_when is not None:
            validate_declarative_condition(self.required_when)
        if self.min_length is not None and self.max_length is not None and self.min_length > self.max_length:
            raise ValidationError(f"Field '{self.name}' min_length > max_length")
        if self.min_value is not None and self.max_value is not None and self.min_value > self.max_value:
            raise ValidationError(f"Field '{self.name}' min_value > max_value")


@dataclass(frozen=True)
class FormSchemaDef:
    schema_id: str
    version: int
    fields: Tuple[FormFieldDef, ...] = ()
    allowed_entity_types: Tuple[EntityType, ...] = ()
    evidence_required: bool = False
    min_evidence_count: int = 0

    def __post_init__(self) -> None:
        validate_safe_id(self.schema_id, "schema_id")
        if self.version < 1:
            raise ValidationError("Form schema version must be >= 1")
        seen_names = set()  # type: ignore[var-annotated]
        for f in self.fields:
            if not isinstance(f, FormFieldDef):
                raise ValidationError("Invalid field definition")
            if f.name in seen_names:
                raise ValidationError(f"Duplicate form field '{f.name}'")
            seen_names.add(f.name)
        for et in self.allowed_entity_types:
            if not isinstance(et, EntityType):
                raise ValidationError("Invalid entity type in form schema")
        if self.min_evidence_count < 0:
            raise ValidationError("min_evidence_count cannot be negative")
        if self.evidence_required and self.min_evidence_count < 1:
            object.__setattr__(self, "min_evidence_count", 1)

    def to_dict(self) -> Dict[str, Any]:
        return {
            "schema_id": self.schema_id,
            "version": self.version,
            "evidence_required": self.evidence_required,
            "min_evidence_count": self.min_evidence_count,
            "allowed_entity_types": [e.value for e in self.allowed_entity_types],
            "fields": [
                {
                    "name": f.name,
                    "label": f.label,
                    "field_type": f.field_type.value,
                    "required": f.required,
                    "options": list(f.options),
                    "visible_when": f.visible_when,
                    "required_when": f.required_when,
                    "min_length": f.min_length,
                    "max_length": f.max_length,
                    "min_value": f.min_value,
                    "max_value": f.max_value,
                }
                for f in self.fields
            ],
        }

    @classmethod
    def from_dict(cls, raw: Dict[str, Any]) -> "FormSchemaDef":
        if not isinstance(raw, dict):
            raise ValidationError("form_schema must be an object")
        reject_executable_payload(raw, label="form_schema")
        disallowed_keys = set(raw.keys()) - {
            "schema_id",
            "version",
            "fields",
            "allowed_entity_types",
            "evidence_required",
            "min_evidence_count",
        }
        if disallowed_keys:
            raise ValidationError(f"Unsupported form schema keys: {sorted(disallowed_keys)}")
        schema_id = str(raw.get("schema_id") or "")
        version = int(raw.get("version", 1))
        fields_raw = raw.get("fields", [])
        if not isinstance(fields_raw, list):
            raise ValidationError("form_schema.fields must be a list")
        parsed_fields = []
        for item in fields_raw:
            if not isinstance(item, dict):
                raise ValidationError("Each form field must be a dict")
            ft_raw = item.get("field_type")
            try:
                ft = FormFieldType(str(ft_raw))
            except ValueError as exc:
                raise ValidationError(f"Invalid form field_type: {ft_raw}") from exc
            parsed_fields.append(
                FormFieldDef(
                    name=str(item.get("name") or ""),
                    label=str(item.get("label") or ""),
                    field_type=ft,
                    required=bool(item.get("required", False)),
                    options=tuple(str(o) for o in item.get("options", [])),
                    visible_when=item.get("visible_when"),
                    required_when=item.get("required_when"),
                    min_length=item.get("min_length"),
                    max_length=item.get("max_length"),
                    min_value=item.get("min_value"),
                    max_value=item.get("max_value"),
                )
            )
        allowed_raw = raw.get("allowed_entity_types", [])
        if not isinstance(allowed_raw, list):
            raise ValidationError("allowed_entity_types must be a list")
        allowed_ets = tuple(EntityType(str(et)) for et in allowed_raw)
        return cls(
            schema_id=schema_id,
            version=version,
            fields=tuple(parsed_fields),
            allowed_entity_types=allowed_ets,
            evidence_required=bool(raw.get("evidence_required", False)),
            min_evidence_count=int(raw.get("min_evidence_count", 0)),
        )


@dataclass(frozen=True)
class TicketCategory:
    id: str
    code: str
    name: str
    domain_category: DomainCategory
    default_priority: Priority
    default_severity: Severity
    parent_id: Optional[str] = None
    level: int = 1
    description: Optional[str] = None
    default_queue_id: Optional[str] = None
    default_policy_id: Optional[str] = None
    form_schema: Optional[FormSchemaDef] = None
    form_schema_version: int = 1
    evidence_required: bool = False
    is_customer_visible: bool = True
    is_internal_only: bool = False
    is_safety_critical: bool = False
    active: bool = True
    display_order: int = 0
    metadata: Dict[str, Any] = field(default_factory=dict)
    created_at: str = ""
    updated_at: str = ""

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "category_id")
        validate_safe_code(self.code, "category.code")
        validate_non_empty_text(self.name, "category.name", max_len=200)
        if not isinstance(self.domain_category, DomainCategory):
            raise ValidationError("Invalid domain_category")
        if not isinstance(self.default_priority, Priority):
            raise ValidationError("Invalid default_priority")
        if not isinstance(self.default_severity, Severity):
            raise ValidationError("Invalid default_severity")
        if self.parent_id is not None:
            validate_safe_id(self.parent_id, "parent_id")
            if self.parent_id == self.id:
                raise ValidationError("Category cannot be its own parent")
        if self.default_queue_id is not None:
            validate_safe_id(self.default_queue_id, "default_queue_id")
        if self.default_policy_id is not None:
            validate_safe_id(self.default_policy_id, "default_policy_id")
        if self.level < 1 or self.level > 5:
            raise ValidationError("Category hierarchy level must be between 1 and 5")
        if self.is_internal_only and self.is_customer_visible:
            raise ValidationError("Internal-only category cannot be customer-visible")
        reject_executable_payload(self.metadata, label="category.metadata")


@dataclass(frozen=True)
class SupportQueue:
    id: str
    code: str
    name: str
    scope: QueueScope
    assignment_strategy: AssignmentStrategy = AssignmentStrategy.MANUAL
    partner_id: Optional[str] = None
    team_name: Optional[str] = None
    description: Optional[str] = None
    default_priority: Priority = Priority.P2
    max_capacity_per_agent: int = 15
    escalation_policy_id: Optional[str] = None
    fallback_queue_id: Optional[str] = None
    active: bool = True
    created_at: str = ""
    updated_at: str = ""

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "queue_id")
        validate_safe_code(self.code, "queue.code")
        validate_non_empty_text(self.name, "queue.name", max_len=200)
        if not isinstance(self.scope, QueueScope):
            raise ValidationError("Invalid queue scope")
        if not isinstance(self.assignment_strategy, AssignmentStrategy):
            raise ValidationError("Invalid assignment_strategy")
        if not isinstance(self.default_priority, Priority):
            raise ValidationError("Invalid default_priority")
        if self.scope == QueueScope.PARTNER and not self.partner_id:
            raise ValidationError("Partner-scoped queue requires partner_id")
        if self.partner_id is not None:
            validate_safe_id(self.partner_id, "partner_id")
        if self.fallback_queue_id is not None:
            validate_safe_id(self.fallback_queue_id, "fallback_queue_id")
            if self.fallback_queue_id == self.id:
                raise ValidationError("Queue cannot designate itself as fallback")
        if self.escalation_policy_id is not None:
            validate_safe_id(self.escalation_policy_id, "escalation_policy_id")
        if self.max_capacity_per_agent < 1:
            raise ValidationError("max_capacity_per_agent must be positive")


@dataclass(frozen=True)
class QueueMember:
    id: str
    queue_id: str
    agent_id: str
    role_in_queue: QueueMemberRole = QueueMemberRole.AGENT
    skills: Tuple[str, ...] = ()
    partner_scope_id: Optional[str] = None
    max_concurrent: int = 10
    is_supervisor: bool = False
    active: bool = True
    joined_at: str = ""
    updated_at: str = ""

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "member_id")
        validate_safe_id(self.queue_id, "queue_id")
        validate_safe_id(self.agent_id, "agent_id")
        if not isinstance(self.role_in_queue, QueueMemberRole):
            raise ValidationError("Invalid role_in_queue")
        if self.partner_scope_id is not None:
            validate_safe_id(self.partner_scope_id, "partner_scope_id")
        if self.max_concurrent <= 0:
            raise ValidationError("max_concurrent must be > 0")


@dataclass(frozen=True)
class AgentAvailability:
    agent_id: str
    state: AgentAvailabilityState
    capacity: int = 10
    active_tickets_count: int = 0
    partner_scope_id: Optional[str] = None
    shift_end_at: Optional[str] = None
    updated_at: str = ""
    row_version: int = 1

    def __post_init__(self) -> None:
        validate_safe_id(self.agent_id, "agent_id")
        if not isinstance(self.state, AgentAvailabilityState):
            raise ValidationError("Invalid AgentAvailabilityState")
        if self.capacity < 0:
            raise ValidationError("capacity must be >= 0")
        if self.active_tickets_count < 0:
            raise ValidationError("active_tickets_count must be >= 0")
        if self.partner_scope_id is not None:
            validate_safe_id(self.partner_scope_id, "partner_scope_id")


@dataclass(frozen=True)
class RoutingRule:
    id: str
    code: str
    version: int
    name: str
    priority: int
    conditions: Dict[str, Any]
    target_queue_id: str
    assignment_strategy: AssignmentStrategy = AssignmentStrategy.MANUAL
    is_safety_override: bool = False
    status: RoutingRuleStatus = RoutingRuleStatus.DRAFT
    active: bool = False
    partner_id: Optional[str] = None
    notes: Optional[str] = None
    created_by: str = ""
    created_at: str = ""
    published_at: Optional[str] = None

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "rule_id")
        validate_safe_code(self.code, "rule.code")
        validate_non_empty_text(self.name, "rule.name", max_len=200)
        validate_safe_id(self.target_queue_id, "target_queue_id")
        if self.version < 1:
            raise ValidationError("RoutingRule version must be >= 1")
        if self.priority < 0 or self.priority > 10000:
            raise ValidationError("RoutingRule priority must be between 0 and 10000")
        if not isinstance(self.assignment_strategy, AssignmentStrategy):
            raise ValidationError("Invalid assignment_strategy")
        if not isinstance(self.status, RoutingRuleStatus):
            raise ValidationError("Invalid RoutingRuleStatus")
        if self.partner_id is not None:
            validate_safe_id(self.partner_id, "partner_id")
        validate_declarative_condition(self.conditions)


@dataclass(frozen=True)
class RoutingDecision:
    matched: bool
    rule_id: Optional[str]
    rule_code: Optional[str]
    rule_version: Optional[int]
    target_queue_id: str
    assignment_strategy: AssignmentStrategy
    used_fallback: bool
    safety_override_applied: bool
    reason: str
    evaluated_rule_count: int
    candidate_agent_id: Optional[str] = None


@dataclass(frozen=True)
class ClassificationResult:
    id: str
    ticket_id: str
    rule_id: Optional[str]
    rule_code: Optional[str]
    rule_version: Optional[int]
    selected_queue_id: str
    used_fallback: bool
    safety_override_applied: bool
    reason: str
    simulated: bool
    created_at: str


@dataclass(frozen=True)
class TicketAssignment:
    id: str
    ticket_id: str
    queue_id: Optional[str]
    agent_id: Optional[str]
    assigned_by: str
    assignment_type: str
    reason: str
    assigned_at: str
    ended_at: Optional[str] = None

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "assignment_id")
        validate_safe_id(self.ticket_id, "ticket_id")
        if self.queue_id is None and self.agent_id is None:
            raise ValidationError("Assignment requires at least queue_id or agent_id")
        if self.queue_id is not None:
            validate_safe_id(self.queue_id, "queue_id")
        if self.agent_id is not None:
            validate_safe_id(self.agent_id, "agent_id")
        validate_safe_id(self.assigned_by, "assigned_by")
        validate_non_empty_text(self.reason, "reason", max_len=500)


@dataclass(frozen=True)
class PartnerProfile:
    id: str
    partner_id: str
    partner_name: str
    portal_mode: PortalMode = PortalMode.PORTAL
    supported_categories: Tuple[str, ...] = ()
    supported_resolution_types: Tuple[str, ...] = ()
    default_queue_id: Optional[str] = None
    support_contacts: Tuple[Dict[str, str], ...] = ()
    escalation_contacts: Tuple[Dict[str, str], ...] = ()
    business_calendar_ref: Optional[str] = None
    sla_policy_ref: Optional[str] = None
    evidence_requirements: Dict[str, Any] = field(default_factory=dict)
    active: bool = True
    created_at: str = ""
    updated_at: str = ""

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "profile_id")
        validate_safe_id(self.partner_id, "partner_id")
        validate_non_empty_text(self.partner_name, "partner_name", max_len=200)
        if not isinstance(self.portal_mode, PortalMode):
            raise ValidationError("Invalid portal_mode")
        if self.default_queue_id is not None:
            validate_safe_id(self.default_queue_id, "default_queue_id")
        reject_executable_payload(self.evidence_requirements, label="evidence_requirements")


@dataclass(frozen=True)
class PartnerCase:
    id: str
    ticket_id: str
    partner_id: str
    scope_key: str
    issue_category_id: str
    status: PartnerCaseStatus = PartnerCaseStatus.OPEN
    order_id: Optional[str] = None
    fulfilment_unit_id: Optional[str] = None
    connection_id: Optional[str] = None
    provider: Optional[str] = None
    assigned_queue_id: Optional[str] = None
    assigned_partner_actor_id: Optional[str] = None
    linked_incident_id: Optional[str] = None
    entity_refs: Tuple[Dict[str, Any], ...] = ()
    summary: str = ""
    is_blocking: bool = True
    proposed_resolution: Optional[Dict[str, Any]] = None
    acknowledged_at: Optional[str] = None
    responded_at: Optional[str] = None
    resolved_at: Optional[str] = None
    sla_policy_ref: Optional[str] = None
    first_response_due_at: Optional[str] = None
    resolution_due_at: Optional[str] = None
    row_version: int = 1
    created_at: str = ""
    updated_at: str = ""

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "partner_case_id")
        validate_safe_id(self.ticket_id, "ticket_id")
        validate_safe_id(self.partner_id, "partner_id")
        validate_safe_code(self.scope_key, "scope_key")
        validate_safe_id(self.issue_category_id, "issue_category_id")
        if not isinstance(self.status, PartnerCaseStatus):
            raise ValidationError("Invalid PartnerCaseStatus")
        if self.order_id is not None:
            validate_safe_id(self.order_id, "order_id")
        if self.fulfilment_unit_id is not None:
            validate_safe_id(self.fulfilment_unit_id, "fulfilment_unit_id")
        if self.assigned_queue_id is not None:
            validate_safe_id(self.assigned_queue_id, "assigned_queue_id")
        if self.assigned_partner_actor_id is not None:
            validate_safe_id(self.assigned_partner_actor_id, "assigned_partner_actor_id")
        if self.proposed_resolution is not None:
            reject_executable_payload(self.proposed_resolution, label="proposed_resolution")


@dataclass(frozen=True)
class PartnerCaseHistoryEntry:
    id: str
    partner_case_id: str
    ticket_id: str
    partner_id: str
    from_status: Optional[PartnerCaseStatus]
    to_status: PartnerCaseStatus
    actor_id: str
    actor_role: str
    note: Optional[str]
    changed_at: str


@dataclass(frozen=True)
class TicketRelationship:
    id: str
    ticket_id: str
    related_ticket_id: str
    relation_type: RelationshipType
    created_by: str
    notes: Optional[str] = None
    incident_ref: Optional[str] = None
    created_at: str = ""

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "relationship_id")
        validate_safe_id(self.ticket_id, "ticket_id")
        validate_safe_id(self.related_ticket_id, "related_ticket_id")
        if self.ticket_id == self.related_ticket_id:
            raise ValidationError("Ticket cannot have a relationship with itself")
        if not isinstance(self.relation_type, RelationshipType):
            raise ValidationError("Invalid relation_type")
        validate_safe_id(self.created_by, "created_by")


@dataclass(frozen=True)
class TicketParticipant:
    id: str
    ticket_id: str
    actor_id: str
    participant_role: ParticipantRole
    partner_id: Optional[str] = None
    can_view_internal_notes: bool = False
    can_reply: bool = True
    added_by: str = ""
    added_at: str = ""
    revoked_at: Optional[str] = None
    revoked_by: Optional[str] = None

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "participant_id")
        validate_safe_id(self.ticket_id, "ticket_id")
        validate_safe_id(self.actor_id, "actor_id")
        if not isinstance(self.participant_role, ParticipantRole):
            raise ValidationError("Invalid participant_role")
        if self.partner_id is not None:
            validate_safe_id(self.partner_id, "partner_id")
        if (
            self.participant_role == ParticipantRole.PARTNER_REPRESENTATIVE
            and not self.partner_id
        ):
            raise ValidationError("Partner participant requires partner_id scope")
        if (
            self.participant_role in (ParticipantRole.CUSTOMER, ParticipantRole.PARTNER_REPRESENTATIVE)
            and self.can_view_internal_notes
        ):
            raise ValidationError("Customers and partners cannot be granted internal note access")
