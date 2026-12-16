"""Repository Protocol for Customer Support Phase 2C Event Inbox, Outbox, Automation, Jobs & DLQ (Python 3.9)."""
from typing import Any, Dict, List, Optional, Protocol, Tuple

from customer_support.domain.enums import (
    AutomationRuleStatus,
    AutomationRunState,
    EntityType,
    EventInboxState,
    EventSource,
)
from customer_support.domain.models import AuditLogEntry
from customer_support.domain.phase2c_models import (
    AutomationGlobalControl,
    AutomationRule,
    AutomationRun,
    DeadLetterJob,
    EventInboxEntry,
    EventOutboxEntry,
    SupportJob,
)


class Phase2CRepository(Protocol):
    async def ingest_event_and_enqueue_job(
        self,
        entry: EventInboxEntry,
        job: SupportJob,
        *,
        audit_entry: Optional[AuditLogEntry] = None,
    ) -> Tuple[EventInboxEntry, str]:
        """Returns (stored_entry, outcome) where outcome in {'INGESTED', 'DUPLICATE', 'CONFLICT'}."""
        ...

    async def get_inbox_event(self, event_id: str) -> Optional[EventInboxEntry]:
        ...

    async def get_latest_processed_cursor(
        self,
        *,
        source: EventSource,
        entity_type: EntityType,
        entity_id: str,
    ) -> Optional[EventInboxEntry]:
        ...

    async def mark_inbox_event_state(
        self,
        event_id: str,
        state: EventInboxState,
        *,
        processed_at: Optional[str] = None,
        last_error: Optional[str] = None,
        audit_entry: Optional[AuditLogEntry] = None,
        outbox_payload: Optional[Dict[str, Any]] = None,
    ) -> EventInboxEntry:
        ...

    async def list_inbox_events(
        self, *, state: Optional[EventInboxState] = None, limit: int = 100
    ) -> List[EventInboxEntry]:
        ...

    async def list_unpublished_outbox(self, *, limit: int = 100) -> List[EventOutboxEntry]:
        ...

    async def mark_outbox_published(
        self,
        outbox_id: str,
        *,
        published_at: str,
        enqueue_job: Optional[SupportJob] = None,
    ) -> bool:
        ...

    async def create_automation_rule(
        self, rule: AutomationRule, *, audit_entry: AuditLogEntry
    ) -> AutomationRule:
        ...

    async def update_automation_rule(
        self,
        rule: AutomationRule,
        *,
        expected_row_version: int,
        audit_entry: AuditLogEntry,
    ) -> AutomationRule:
        ...

    async def get_automation_rule(self, rule_id: str) -> Optional[AutomationRule]:
        ...

    async def get_automation_rule_by_code(
        self, code: str, *, version: Optional[int] = None
    ) -> Optional[AutomationRule]:
        ...

    async def list_automation_rules(
        self,
        *,
        status: Optional[AutomationRuleStatus] = None,
        event_type: Optional[str] = None,
        active_only: bool = False,
    ) -> List[AutomationRule]:
        ...

    async def get_global_control(self) -> AutomationGlobalControl:
        ...

    async def set_global_control(
        self, control: AutomationGlobalControl, *, audit_entry: AuditLogEntry
    ) -> AutomationGlobalControl:
        ...

    async def record_automation_run(
        self, run: AutomationRun, *, audit_entry: Optional[AuditLogEntry] = None
    ) -> Tuple[AutomationRun, bool]:
        ...

    async def list_automation_runs(
        self,
        *,
        rule_id: Optional[str] = None,
        ticket_id: Optional[str] = None,
        state: Optional[AutomationRunState] = None,
        limit: int = 100,
    ) -> List[AutomationRun]:
        ...

    async def count_rule_executions_for_ticket(self, rule_id: str, ticket_id: str) -> int:
        ...

    async def get_last_rule_execution_for_ticket(
        self, rule_id: str, ticket_id: str
    ) -> Optional[AutomationRun]:
        ...

    async def enqueue_job(self, job: SupportJob) -> Tuple[SupportJob, bool]:
        ...

    async def claim_due_jobs(
        self,
        *,
        worker_id: str,
        now_utc: str,
        lease_ttl_seconds: int = 60,
        limit: int = 50,
        kinds: Optional[Tuple[str, ...]] = None,
    ) -> List[SupportJob]:
        ...

    async def get_job(self, job_id: str) -> Optional[SupportJob]:
        ...

    async def complete_leased_job(
        self,
        job_id: str,
        *,
        fencing_token: int,
        now_utc: str,
    ) -> SupportJob:
        ...

    async def fail_or_dead_letter_job(
        self,
        job_id: str,
        *,
        fencing_token: int,
        now_utc: str,
        next_run_at: str,
        failure_code: str,
        sanitized_error: str,
        audit_entry: Optional[AuditLogEntry] = None,
        dlq_outbox_payload: Optional[Dict[str, Any]] = None,
    ) -> Tuple[SupportJob, Optional[DeadLetterJob]]:
        ...

    async def list_dead_letter_jobs(self, *, limit: int = 100) -> List[DeadLetterJob]:
        ...

    async def get_dead_letter_job(self, dlq_id: str) -> Optional[DeadLetterJob]:
        ...

    async def replay_dead_letter_job(
        self,
        dlq_id: str,
        *,
        actor_id: str,
        now_utc: str,
        audit_entry: AuditLogEntry,
    ) -> SupportJob:
        ...

    async def get_health_counts(self) -> Dict[str, int]:
        ...
