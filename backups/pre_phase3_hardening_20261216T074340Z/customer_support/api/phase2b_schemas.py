"""Pydantic HTTP schemas for Phase 2B SLA, Business Calendars & Escalation endpoints (Python 3.9)."""
from typing import Any, Dict, List, Optional, Tuple

from pydantic import BaseModel, ConfigDict, Field

from customer_support.domain.enums import (
    DomainCategory,
    Priority,
    Severity,
    SlaTimerType,
)


class CalendarCreateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    code: str = Field(..., min_length=2, max_length=64)
    name: str = Field(..., min_length=1, max_length=160)
    timezone: str = Field(..., min_length=1, max_length=64)
    working_hours: Dict[str, List[Tuple[str, str]]] = Field(default_factory=dict)
    holidays: List[str] = Field(default_factory=list, max_length=500)
    exceptions: List[Dict[str, Any]] = Field(default_factory=list, max_length=500)
    is_continuous_24x7: bool = False
    partner_id: Optional[str] = Field(default=None, max_length=128)


class SlaPolicyCreateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    code: str = Field(..., min_length=2, max_length=64)
    name: str = Field(..., min_length=1, max_length=160)
    timers_seconds: Dict[str, int]
    warning_ratio_pct: int = Field(default=75, ge=1, le=99)
    priority: Optional[Priority] = None
    severity: Optional[Severity] = None
    domain_category: Optional[DomainCategory] = None
    category_id: Optional[str] = Field(default=None, max_length=128)
    partner_id: Optional[str] = Field(default=None, max_length=128)
    calendar_id: Optional[str] = Field(default=None, max_length=128)
    continuous_clock: bool = False
    pause_rules: Dict[str, bool] = Field(default_factory=dict)
    recurrence_rules: Dict[str, Any] = Field(default_factory=dict)
    approval_required: bool = False
    escalation_policy_ref: Optional[str] = Field(default=None, max_length=128)
    effective_from: Optional[str] = Field(default=None, max_length=64)
    effective_until: Optional[str] = Field(default=None, max_length=64)


class SlaPolicyUpdateDraftBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_row_version: int = Field(..., ge=1)
    name: Optional[str] = Field(default=None, min_length=1, max_length=160)
    timers_seconds: Optional[Dict[str, int]] = None
    warning_ratio_pct: Optional[int] = Field(default=None, ge=1, le=99)
    pause_rules: Optional[Dict[str, bool]] = None
    recurrence_rules: Optional[Dict[str, Any]] = None
    calendar_id: Optional[str] = Field(default=None, max_length=128)


class SlaPolicyActionBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_row_version: int = Field(..., ge=1)


class SlaSimulateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    policy_id: str = Field(..., min_length=1, max_length=128)
    started_at_utc: str = Field(..., min_length=10, max_length=64)


class EscalationRuleCreateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    policy_id: str = Field(..., min_length=1, max_length=128)
    timer_type: SlaTimerType
    level: int = Field(..., ge=1, le=3)
    threshold_seconds: int = Field(..., ge=1)
    target_queue_id: Optional[str] = Field(default=None, max_length=128)
    target_partner_id: Optional[str] = Field(default=None, max_length=128)
    target_actor_id: Optional[str] = Field(default=None, max_length=128)
    notify_roles: List[str] = Field(default_factory=list, max_length=20)
    repeat_interval_seconds: Optional[int] = Field(default=None, ge=1)
