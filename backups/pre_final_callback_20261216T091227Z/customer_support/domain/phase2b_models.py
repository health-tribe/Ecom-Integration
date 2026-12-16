"""Phase 2B SLA, Business Calendar, and Escalation Domain Models (Python 3.9)."""
from dataclasses import dataclass, field
from typing import Any, Dict, List, Optional, Tuple

from customer_support.domain.enums import (
    DomainCategory,
    PolicyLifecycleStatus,
    Priority,
    Severity,
    SlaEventType,
    SlaState,
    SlaTimerType,
)
from customer_support.domain.errors import ValidationError
from customer_support.domain.models import validate_non_empty_text, validate_safe_id
from customer_support.domain.phase1b_models import validate_safe_code
from customer_support.domain.sla.calendar import (
    validate_calendar_exceptions,
    validate_holidays,
    validate_iana_timezone,
    validate_working_hours,
)


@dataclass(frozen=True)
class BusinessCalendar:
    id: str
    code: str
    version: int
    name: str
    timezone: str
    working_hours: Dict[str, List[Tuple[str, str]]] = field(default_factory=dict)
    holidays: Tuple[str, ...] = ()
    exceptions: Tuple[Dict[str, Any], ...] = ()
    is_continuous_24x7: bool = False
    partner_id: Optional[str] = None
    active: bool = True
    created_by: str = ""
    created_at: str = ""

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "calendar_id")
        validate_safe_code(self.code, "calendar.code")
        if self.version < 1:
            raise ValidationError("Calendar version must be >= 1")
        validate_non_empty_text(self.name, "calendar.name", max_len=160)
        validate_iana_timezone(self.timezone)
        if not self.is_continuous_24x7:
            validate_working_hours(self.working_hours)
            validate_holidays(self.holidays)
            validate_calendar_exceptions(self.exceptions)
        if self.partner_id is not None:
            validate_safe_id(self.partner_id, "partner_id")


@dataclass(frozen=True)
class SlaPolicy:
    id: str
    code: str
    version: int
    name: str
    status: PolicyLifecycleStatus
    timers_seconds: Dict[str, int]
    warning_ratio_pct: int = 75
    priority: Optional[Priority] = None
    severity: Optional[Severity] = None
    domain_category: Optional[DomainCategory] = None
    category_id: Optional[str] = None
    partner_id: Optional[str] = None
    calendar_id: Optional[str] = None
    calendar_version: Optional[int] = None
    continuous_clock: bool = False
    pause_rules: Dict[str, bool] = field(default_factory=dict)
    recurrence_rules: Dict[str, Any] = field(default_factory=dict)
    approval_required: bool = False
    escalation_policy_ref: Optional[str] = None
    effective_from: Optional[str] = None
    effective_until: Optional[str] = None
    row_version: int = 1
    created_by: str = ""
    published_by: Optional[str] = None
    published_at: Optional[str] = None
    created_at: str = ""

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "sla_policy_id")
        validate_safe_code(self.code, "sla_policy.code")
        if self.version < 1:
            raise ValidationError("SLA policy version must be >= 1")
        validate_non_empty_text(self.name, "sla_policy.name", max_len=160)
        if not isinstance(self.timers_seconds, dict) or not self.timers_seconds:
            raise ValidationError("SLA policy must configure at least one timer")
        for timer_key, secs in self.timers_seconds.items():
            try:
                SlaTimerType(timer_key)
            except ValueError as exc:
                raise ValidationError("Unsupported SLA timer type: " + timer_key) from exc
            if type(secs) is not int or secs <= 0:
                raise ValidationError("SLA timer duration must be a positive integer in seconds")
        if type(self.warning_ratio_pct) is not int or not (1 <= self.warning_ratio_pct <= 99):
            raise ValidationError("warning_ratio_pct must be between 1 and 99")
        if self.priority == Priority.P0 and not self.continuous_clock:
            raise ValidationError("P0 safety SLA policies must use continuous_clock=True")
        if self.continuous_clock and any(self.pause_rules.values()):
            raise ValidationError("Continuous clock SLA policies cannot enable pause_rules")
        if self.pause_rules.get("pause_on_waiting_partner") and self.priority == Priority.P0:
            raise ValidationError("P0 safety policies cannot pause on partner delay")
        if self.partner_id is not None:
            validate_safe_id(self.partner_id, "partner_id")
        if self.category_id is not None:
            validate_safe_id(self.category_id, "category_id")
        if self.calendar_id is not None:
            validate_safe_id(self.calendar_id, "calendar_id")
        if not self.continuous_clock and self.calendar_id is None:
            raise ValidationError("Non-continuous SLA policy requires a calendar_id")


@dataclass(frozen=True)
class EscalationRule:
    id: str
    policy_id: str
    timer_type: SlaTimerType
    level: int
    threshold_seconds: int
    target_queue_id: Optional[str] = None
    target_partner_id: Optional[str] = None
    target_actor_id: Optional[str] = None
    notify_roles: Tuple[str, ...] = ()
    repeat_interval_seconds: Optional[int] = None
    active: bool = True
    created_by: str = ""
    created_at: str = ""

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "escalation_rule_id")
        validate_safe_id(self.policy_id, "policy_id")
        if type(self.level) is not int or not (1 <= self.level <= 3):
            raise ValidationError("Escalation level must be between 1 and 3")
        if type(self.threshold_seconds) is not int or self.threshold_seconds <= 0:
            raise ValidationError("threshold_seconds must be a positive integer")
        if self.repeat_interval_seconds is not None and (
            type(self.repeat_interval_seconds) is not int or self.repeat_interval_seconds <= 0
        ):
            raise ValidationError("repeat_interval_seconds must be positive when set")
        if self.target_queue_id is not None:
            validate_safe_id(self.target_queue_id, "target_queue_id")
        if self.target_partner_id is not None:
            validate_safe_id(self.target_partner_id, "target_partner_id")
        if self.target_actor_id is not None:
            validate_safe_id(self.target_actor_id, "target_actor_id")
        if self.target_queue_id is None and self.target_actor_id is None and not self.notify_roles:
            raise ValidationError(
                "Escalation rule must configure target_queue_id, target_actor_id, or notify_roles"
            )


@dataclass(frozen=True)
class SlaInstance:
    id: str
    ticket_id: str
    timer_type: SlaTimerType
    policy_id: str
    policy_version: int
    continuous_clock: bool
    started_at: str
    deadline_at: str
    target_seconds: int
    remaining_seconds: int
    state: SlaState
    partner_case_id: Optional[str] = None
    partner_id: Optional[str] = None
    calendar_id: Optional[str] = None
    calendar_version: Optional[int] = None
    last_resumed_at: Optional[str] = None
    warning_at: Optional[str] = None
    paused_at: Optional[str] = None
    warning_triggered_at: Optional[str] = None
    breached_at: Optional[str] = None
    generation: int = 1
    escalation_level: int = 0
    cycle_count: int = 1
    completed_at: Optional[str] = None
    row_version: int = 1
    updated_at: str = ""


@dataclass(frozen=True)
class SlaEvent:
    id: str
    instance_id: str
    ticket_id: str
    event_type: SlaEventType
    idempotency_key: str
    reason: str
    occurred_at: str
    partner_case_id: Optional[str] = None
    escalation_level: Optional[int] = None
    actor_id: Optional[str] = None
    metadata: Dict[str, Any] = field(default_factory=dict)
