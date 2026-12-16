"""Repository Protocol for Customer Support Phase 2B SLA, Calendars, and Escalation (Python 3.9)."""
from typing import Any, Dict, List, Optional, Protocol, Tuple

from customer_support.domain.enums import (
    PolicyLifecycleStatus,
    SlaState,
    SlaTimerType,
)
from customer_support.domain.models import AuditLogEntry
from customer_support.domain.phase2b_models import (
    BusinessCalendar,
    EscalationRule,
    SlaEvent,
    SlaInstance,
    SlaPolicy,
)


class Phase2BRepository(Protocol):
    async def create_calendar(
        self,
        calendar: BusinessCalendar,
        *,
        audit_entry: AuditLogEntry,
    ) -> BusinessCalendar:
        ...

    async def get_calendar(self, calendar_id: str) -> Optional[BusinessCalendar]:
        ...

    async def get_calendar_by_code(
        self, code: str, *, version: Optional[int] = None
    ) -> Optional[BusinessCalendar]:
        ...

    async def list_calendars(
        self, *, partner_id: Optional[str] = None, active_only: bool = False
    ) -> List[BusinessCalendar]:
        ...

    async def create_sla_policy(
        self,
        policy: SlaPolicy,
        *,
        audit_entry: AuditLogEntry,
    ) -> SlaPolicy:
        ...

    async def update_sla_policy(
        self,
        policy: SlaPolicy,
        *,
        expected_row_version: int,
        audit_entry: AuditLogEntry,
    ) -> SlaPolicy:
        ...

    async def get_sla_policy(self, policy_id: str) -> Optional[SlaPolicy]:
        ...

    async def get_sla_policy_by_code(
        self, code: str, *, version: Optional[int] = None
    ) -> Optional[SlaPolicy]:
        ...

    async def list_sla_policies(
        self,
        *,
        status: Optional[PolicyLifecycleStatus] = None,
        partner_id: Optional[str] = None,
    ) -> List[SlaPolicy]:
        ...

    async def create_escalation_rule(
        self,
        rule: EscalationRule,
        *,
        audit_entry: AuditLogEntry,
    ) -> EscalationRule:
        ...

    async def list_escalation_rules(
        self,
        *,
        policy_id: Optional[str] = None,
        timer_type: Optional[SlaTimerType] = None,
        active_only: bool = True,
    ) -> List[EscalationRule]:
        ...

    async def create_sla_instance(
        self,
        instance: SlaInstance,
        event: SlaEvent,
        *,
        audit_entry: Optional[AuditLogEntry] = None,
        outbox_payload: Optional[Dict[str, Any]] = None,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Tuple[SlaInstance, bool]:
        ...

    async def get_sla_instance(self, instance_id: str) -> Optional[SlaInstance]:
        ...

    async def list_sla_instances_for_ticket(
        self,
        ticket_id: str,
        *,
        partner_case_id: Optional[str] = None,
    ) -> List[SlaInstance]:
        ...

    async def list_sla_instances_by_state(
        self,
        *,
        states: Tuple[SlaState, ...],
        partner_id: Optional[str] = None,
        timer_type: Optional[SlaTimerType] = None,
        limit: int = 100,
    ) -> List[SlaInstance]:
        ...

    async def transition_sla_instance(
        self,
        instance: SlaInstance,
        event: SlaEvent,
        *,
        expected_row_version: int,
        audit_entry: Optional[AuditLogEntry] = None,
        outbox_payload: Optional[Dict[str, Any]] = None,
        update_ticket_escalation_level: Optional[int] = None,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Tuple[SlaInstance, bool]:
        ...

    async def list_sla_events_for_ticket(
        self,
        ticket_id: str,
        *,
        instance_id: Optional[str] = None,
        partner_case_id: Optional[str] = None,
    ) -> List[SlaEvent]:
        ...

    async def max_generation_for_ticket(
        self,
        ticket_id: str,
        *,
        partner_case_id: Optional[str] = None,
    ) -> int:
        ...

    async def record_sla_alert(
        self,
        audit_entry: AuditLogEntry,
        *,
        outbox_payload: Optional[Dict[str, Any]] = None,
    ) -> None:
        ...

    async def list_ticket_config_alerts(self, ticket_id: str) -> List[AuditLogEntry]:
        ...
