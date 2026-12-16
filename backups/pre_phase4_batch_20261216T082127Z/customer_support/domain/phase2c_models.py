"""Phase 2C Event Inbox, Outbox, Automation, Durable Jobs & DLQ Domain Models (Python 3.9)."""
from dataclasses import dataclass, field
from typing import Any, Dict, List, Optional, Tuple

from customer_support.domain.enums import (
    AutomationActionType,
    AutomationRuleStatus,
    AutomationRunState,
    EntityType,
    EventInboxState,
    EventSource,
    JobState,
)
from customer_support.domain.errors import PolicyViolationError, ValidationError
from customer_support.domain.models import validate_non_empty_text, validate_safe_id
from customer_support.domain.phase1b_models import (
    reject_executable_payload,
    validate_declarative_condition,
    validate_safe_code,
)

FORBIDDEN_FINANCIAL_ACTION_KEYWORDS: Tuple[str, ...] = (
    "REFUND",
    "CANCEL",
    "WALLET_CREDIT",
    "SETTLEMENT",
    "EXECUTE_PAYOUT",
)


def validate_automation_actions(actions: Tuple[Dict[str, Any], ...], *, trigger_event_type: str) -> None:
    """Enforce strictly allowlisted non-financial actions and block self-trigger loops."""
    if not isinstance(actions, tuple) or not actions:
        raise ValidationError("Automation rule must configure at least one allowlisted action")
    for act in actions:
        if not isinstance(act, dict):
            raise ValidationError("Automation action entry must be an object")
        reject_executable_payload(act, "automation.action")
        raw_type = str(act.get("type") or "").strip()
        for bad in FORBIDDEN_FINANCIAL_ACTION_KEYWORDS:
            if bad in raw_type.upper():
                raise PolicyViolationError(
                    f"Automation action '{raw_type}' forbidden: direct financial/cancellation mutations require Phase 3A approval"
                )
        try:
            parsed = AutomationActionType(raw_type)
        except ValueError as exc:
            raise ValidationError("Unsupported automation action type: " + raw_type) from exc
        if parsed == AutomationActionType.TRANSITION_STATUS:
            target = str(act.get("to_status") or "").strip()
            if not target:
                raise ValidationError("TRANSITION_STATUS automation requires target to_status")
            if target in {"RESOLVED", "CLOSED"}:
                raise PolicyViolationError(
                    "Automation cannot blindly close/resolve tickets without resolution/dispute/safety guards"
                )
        emitted_ev = str(act.get("emit_event_type") or "").strip()
        if emitted_ev and emitted_ev == trigger_event_type:
            raise PolicyViolationError(
                "Self-triggering automation loop rejected: action emits same trigger event_type"
            )


@dataclass(frozen=True)
class EventInboxEntry:
    id: str
    source: EventSource
    source_event_id: str
    event_type: str
    schema_version: int
    entity_type: EntityType
    entity_id: str
    correlation_id: str
    payload_hash: str
    payload: Dict[str, Any] = field(default_factory=dict)
    partner_id: Optional[str] = None
    source_version: Optional[int] = None
    source_occurred_at: Optional[str] = None
    state: EventInboxState = EventInboxState.PENDING
    attempts: int = 0
    last_error: Optional[str] = None
    received_at: str = ""
    processed_at: Optional[str] = None

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "event_inbox_id")
        validate_non_empty_text(self.source_event_id, "source_event_id", max_len=255)
        validate_safe_code(self.event_type, "event_type")
        if self.schema_version < 1:
            raise ValidationError("schema_version must be >= 1")
        validate_non_empty_text(self.entity_id, "entity_id", max_len=255)
        validate_non_empty_text(self.correlation_id, "correlation_id", max_len=128)
        validate_non_empty_text(self.payload_hash, "payload_hash", max_len=128)
        if self.partner_id is not None:
            validate_safe_id(self.partner_id, "partner_id")
        if self.attempts < 0:
            raise ValidationError("attempts must be >= 0")


@dataclass(frozen=True)
class EventOutboxEntry:
    id: str
    aggregate_type: str
    aggregate_id: str
    event_type: str
    dedupe_key: str
    correlation_id: str
    payload: Dict[str, Any]
    created_at: str
    published_at: Optional[str] = None
    attempts: int = 0
    last_error: Optional[str] = None
    next_attempt_at: Optional[str] = None


@dataclass(frozen=True)
class AutomationRule:
    id: str
    code: str
    version: int
    name: str
    event_type: str
    conditions: Dict[str, Any]
    actions: Tuple[Dict[str, Any], ...]
    cooldown_seconds: int = 0
    max_executions_per_ticket: int = 5
    status: AutomationRuleStatus = AutomationRuleStatus.DRAFT
    active: bool = False
    kill_switch: bool = False
    row_version: int = 1
    created_by: str = ""
    published_by: Optional[str] = None
    published_at: Optional[str] = None
    created_at: str = ""

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "automation_rule_id")
        validate_safe_code(self.code, "automation_rule.code")
        if self.version < 1:
            raise ValidationError("Automation rule version must be >= 1")
        validate_non_empty_text(self.name, "automation_rule.name", max_len=160)
        validate_safe_code(self.event_type, "automation_rule.event_type")
        validate_declarative_condition(self.conditions)
        validate_automation_actions(self.actions, trigger_event_type=self.event_type)
        if type(self.cooldown_seconds) is not int or self.cooldown_seconds < 0:
            raise ValidationError("cooldown_seconds must be >= 0")
        if type(self.max_executions_per_ticket) is not int or self.max_executions_per_ticket < 1:
            raise ValidationError("max_executions_per_ticket must be >= 1")


@dataclass(frozen=True)
class AutomationRun:
    id: str
    rule_id: str
    event_id: str
    state: AutomationRunState
    executed_at: str
    ticket_id: Optional[str] = None
    result: Dict[str, Any] = field(default_factory=dict)


@dataclass(frozen=True)
class SupportJob:
    id: str
    kind: str
    dedupe_key: str
    state: JobState
    run_at: str
    payload: Dict[str, Any]
    lease_until: Optional[str] = None
    lease_owner: Optional[str] = None
    fencing_token: int = 0
    attempts: int = 0
    max_attempts: int = 5
    last_error_code: Optional[str] = None
    created_at: str = ""
    updated_at: str = ""

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "job_id")
        validate_safe_code(self.kind, "job.kind")
        validate_non_empty_text(self.dedupe_key, "job.dedupe_key", max_len=255)
        if self.max_attempts < 1:
            raise ValidationError("max_attempts must be >= 1")


@dataclass(frozen=True)
class DeadLetterJob:
    id: str
    job_id: str
    kind: str
    original_dedupe_key: str
    failure_code: str
    sanitized_error: str
    payload: Dict[str, Any]
    failed_at: str
    replayed_at: Optional[str] = None
    replayed_by: Optional[str] = None


@dataclass(frozen=True)
class AutomationGlobalControl:
    global_kill_switch: bool = False
    updated_by: str = ""
    updated_at: str = ""
    reason: Optional[str] = None
