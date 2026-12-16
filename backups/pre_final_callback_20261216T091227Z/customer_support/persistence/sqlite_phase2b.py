"""Isolated SQLite reference repository for Phase 2B SLA, Calendars & Escalation (Python 3.9)."""
from datetime import datetime, timezone
import json
import sqlite3
from typing import Any, Dict, List, Optional, Tuple
import uuid

from customer_support.domain.enums import (
    DomainCategory,
    PolicyLifecycleStatus,
    Priority,
    Severity,
    SlaEventType,
    SlaState,
    SlaTimerType,
)
from customer_support.domain.errors import (
    ConcurrencyConflictError,
    EntityNotFoundError,
    ValidationError,
)
from customer_support.domain.models import AuditLogEntry
from customer_support.domain.phase2b_models import (
    BusinessCalendar,
    EscalationRule,
    SlaEvent,
    SlaInstance,
    SlaPolicy,
)
from customer_support.persistence.sqlite_reference import (
    SQLiteReferenceTicketRepository,
    assert_lease_fence_tx,
)


PHASE2B_SQLITE_SCHEMA = """
CREATE TABLE IF NOT EXISTS business_calendars (
    id TEXT PRIMARY KEY,
    code TEXT NOT NULL,
    version INTEGER NOT NULL CHECK (version >= 1),
    name TEXT NOT NULL,
    timezone TEXT NOT NULL,
    working_hours_json TEXT NOT NULL,
    holidays_json TEXT NOT NULL DEFAULT '[]',
    exceptions_json TEXT NOT NULL DEFAULT '[]',
    is_continuous_24x7 INTEGER NOT NULL DEFAULT 0 CHECK (is_continuous_24x7 IN (0, 1)),
    partner_id TEXT,
    active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
    created_by TEXT NOT NULL,
    created_at TEXT NOT NULL,
    UNIQUE (code, version)
);

CREATE TRIGGER IF NOT EXISTS trg_business_calendars_no_update
BEFORE UPDATE ON business_calendars
BEGIN
    SELECT RAISE(ABORT, 'business_calendars versions are immutable');
END;

CREATE INDEX IF NOT EXISTS idx_calendars_code_ver
    ON business_calendars (code, version DESC);
CREATE INDEX IF NOT EXISTS idx_calendars_partner
    ON business_calendars (partner_id, active);

CREATE TABLE IF NOT EXISTS sla_policies (
    id TEXT PRIMARY KEY,
    code TEXT NOT NULL,
    version INTEGER NOT NULL CHECK (version >= 1),
    name TEXT NOT NULL,
    status TEXT NOT NULL CHECK (status IN ('DRAFT', 'PUBLISHED', 'RETIRED')),
    priority TEXT,
    severity TEXT,
    domain_category TEXT,
    category_id TEXT,
    partner_id TEXT,
    calendar_id TEXT REFERENCES business_calendars(id),
    calendar_version INTEGER,
    continuous_clock INTEGER NOT NULL DEFAULT 0 CHECK (continuous_clock IN (0, 1)),
    timers_json TEXT NOT NULL,
    warning_ratio_pct INTEGER NOT NULL CHECK (warning_ratio_pct BETWEEN 1 AND 99),
    pause_rules_json TEXT NOT NULL DEFAULT '{}',
    recurrence_rules_json TEXT NOT NULL DEFAULT '{}',
    approval_required INTEGER NOT NULL DEFAULT 0 CHECK (approval_required IN (0, 1)),
    escalation_policy_ref TEXT,
    effective_from TEXT,
    effective_until TEXT,
    row_version INTEGER NOT NULL DEFAULT 1,
    created_by TEXT NOT NULL,
    published_by TEXT,
    published_at TEXT,
    created_at TEXT NOT NULL,
    UNIQUE (code, version)
);

CREATE TRIGGER IF NOT EXISTS trg_sla_policies_immutable_after_draft
BEFORE UPDATE ON sla_policies
WHEN OLD.status != 'DRAFT' AND NOT (
    OLD.status = 'PUBLISHED'
    AND NEW.status = 'RETIRED'
    AND NEW.code IS OLD.code
    AND NEW.version IS OLD.version
    AND NEW.name IS OLD.name
    AND NEW.priority IS OLD.priority
    AND NEW.severity IS OLD.severity
    AND NEW.domain_category IS OLD.domain_category
    AND NEW.category_id IS OLD.category_id
    AND NEW.partner_id IS OLD.partner_id
    AND NEW.calendar_id IS OLD.calendar_id
    AND NEW.calendar_version IS OLD.calendar_version
    AND NEW.continuous_clock IS OLD.continuous_clock
    AND NEW.timers_json IS OLD.timers_json
    AND NEW.warning_ratio_pct IS OLD.warning_ratio_pct
    AND NEW.pause_rules_json IS OLD.pause_rules_json
    AND NEW.recurrence_rules_json IS OLD.recurrence_rules_json
    AND NEW.approval_required IS OLD.approval_required
    AND NEW.escalation_policy_ref IS OLD.escalation_policy_ref
    AND NEW.effective_from IS OLD.effective_from
    AND NEW.effective_until IS OLD.effective_until
)
BEGIN
    SELECT RAISE(ABORT, 'published or retired sla_policies are immutable');
END;

CREATE INDEX IF NOT EXISTS idx_sla_policies_lookup
    ON sla_policies (status, priority, partner_id, category_id, version DESC);

CREATE TABLE IF NOT EXISTS sla_instances (
    id TEXT PRIMARY KEY,
    ticket_id TEXT NOT NULL REFERENCES tickets(id),
    partner_case_id TEXT,
    partner_id TEXT,
    timer_type TEXT NOT NULL CHECK (timer_type IN (
        'FIRST_RESPONSE', 'PARTNER_ACK', 'PARTNER_RESPONSE', 'RESOLUTION', 'CUSTOMER_UPDATE'
    )),
    policy_id TEXT NOT NULL REFERENCES sla_policies(id),
    policy_version INTEGER NOT NULL,
    calendar_id TEXT REFERENCES business_calendars(id),
    calendar_version INTEGER,
    continuous_clock INTEGER NOT NULL DEFAULT 0 CHECK (continuous_clock IN (0, 1)),
    started_at TEXT NOT NULL,
    last_resumed_at TEXT,
    deadline_at TEXT NOT NULL,
    warning_at TEXT,
    paused_at TEXT,
    target_seconds INTEGER NOT NULL CHECK (target_seconds > 0),
    remaining_seconds INTEGER NOT NULL CHECK (remaining_seconds >= 0),
    warning_triggered_at TEXT,
    breached_at TEXT,
    state TEXT NOT NULL CHECK (state IN (
        'RUNNING', 'PAUSED', 'AT_RISK', 'BREACHED', 'COMPLETED', 'CANCELLED'
    )),
    generation INTEGER NOT NULL DEFAULT 1 CHECK (generation >= 1),
    escalation_level INTEGER NOT NULL DEFAULT 0 CHECK (escalation_level BETWEEN 0 AND 3),
    cycle_count INTEGER NOT NULL DEFAULT 1 CHECK (cycle_count >= 1),
    completed_at TEXT,
    row_version INTEGER NOT NULL DEFAULT 1,
    updated_at TEXT NOT NULL
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_active_sla_timer
    ON sla_instances (ticket_id, COALESCE(partner_case_id, ''), timer_type)
    WHERE state IN ('RUNNING', 'PAUSED', 'AT_RISK');

CREATE INDEX IF NOT EXISTS idx_sla_instances_due
    ON sla_instances (state, deadline_at);
CREATE INDEX IF NOT EXISTS idx_sla_instances_warn
    ON sla_instances (state, warning_at);
CREATE INDEX IF NOT EXISTS idx_sla_instances_ticket
    ON sla_instances (ticket_id, generation DESC, timer_type);
CREATE INDEX IF NOT EXISTS idx_sla_instances_partner
    ON sla_instances (partner_id, state);

CREATE TABLE IF NOT EXISTS sla_events (
    id TEXT PRIMARY KEY,
    instance_id TEXT NOT NULL REFERENCES sla_instances(id),
    ticket_id TEXT NOT NULL REFERENCES tickets(id),
    partner_case_id TEXT,
    event_type TEXT NOT NULL CHECK (event_type IN (
        'STARTED', 'PAUSED', 'RESUMED', 'WARNING_TRIGGERED',
        'BREACHED', 'ESCALATED', 'COMPLETED', 'CYCLE_RESET', 'CANCELLED'
    )),
    escalation_level INTEGER,
    idempotency_key TEXT NOT NULL UNIQUE,
    actor_id TEXT,
    reason TEXT NOT NULL,
    metadata_json TEXT NOT NULL DEFAULT '{}',
    occurred_at TEXT NOT NULL
);

CREATE TRIGGER IF NOT EXISTS trg_sla_events_no_update
BEFORE UPDATE ON sla_events
BEGIN
    SELECT RAISE(ABORT, 'sla_events is append-only');
END;

CREATE TRIGGER IF NOT EXISTS trg_sla_events_no_delete
BEFORE DELETE ON sla_events
BEGIN
    SELECT RAISE(ABORT, 'sla_events is append-only');
END;

CREATE INDEX IF NOT EXISTS idx_sla_events_ticket
    ON sla_events (ticket_id, occurred_at ASC);
CREATE INDEX IF NOT EXISTS idx_sla_events_instance
    ON sla_events (instance_id, occurred_at ASC);

CREATE TABLE IF NOT EXISTS escalation_rules (
    id TEXT PRIMARY KEY,
    policy_id TEXT NOT NULL REFERENCES sla_policies(id),
    timer_type TEXT NOT NULL CHECK (timer_type IN (
        'FIRST_RESPONSE', 'PARTNER_ACK', 'PARTNER_RESPONSE', 'RESOLUTION', 'CUSTOMER_UPDATE'
    )),
    level INTEGER NOT NULL CHECK (level BETWEEN 1 AND 3),
    threshold_seconds INTEGER NOT NULL CHECK (threshold_seconds > 0),
    target_queue_id TEXT,
    target_partner_id TEXT,
    target_actor_id TEXT,
    notify_roles_json TEXT NOT NULL DEFAULT '[]',
    repeat_interval_seconds INTEGER,
    active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
    created_by TEXT NOT NULL,
    created_at TEXT NOT NULL,
    UNIQUE (policy_id, timer_type, level)
);

CREATE TRIGGER IF NOT EXISTS trg_escalation_rules_require_draft_insert
BEFORE INSERT ON escalation_rules
WHEN COALESCE((SELECT status FROM sla_policies WHERE id = NEW.policy_id), '') != 'DRAFT'
BEGIN
    SELECT RAISE(ABORT, 'escalation_rules can only be added to DRAFT sla_policies');
END;

CREATE TRIGGER IF NOT EXISTS trg_escalation_rules_require_draft_update
BEFORE UPDATE ON escalation_rules
WHEN COALESCE((SELECT status FROM sla_policies WHERE id = OLD.policy_id), '') != 'DRAFT'
BEGIN
    SELECT RAISE(ABORT, 'escalation_rules are immutable once policy leaves DRAFT');
END;

CREATE TRIGGER IF NOT EXISTS trg_escalation_rules_no_delete
BEFORE DELETE ON escalation_rules
BEGIN
    SELECT RAISE(ABORT, 'escalation_rules cannot be deleted');
END;
"""


def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="microseconds")


def _write_audit_tx(conn: sqlite3.Connection, entry: AuditLogEntry) -> None:
    conn.execute(
        """
        INSERT INTO audit_log (
            id, actor_id, actor_type, actor_role, action,
            entity_type, entity_id, ticket_id, partner_id,
            correlation_id, diff_json, occurred_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
        (
            entry.id,
            entry.actor_id,
            entry.actor_type,
            entry.actor_role,
            entry.action,
            entry.entity_type,
            entry.entity_id,
            entry.ticket_id,
            entry.partner_id,
            entry.correlation_id,
            json.dumps(entry.diff, sort_keys=True, allow_nan=False),
            entry.occurred_at,
        ),
    )


def _write_outbox_tx(
    conn: sqlite3.Connection,
    *,
    outbox_id: str,
    event_type: str,
    aggregate_type: str,
    aggregate_id: str,
    payload: Dict[str, Any],
    created_at: str,
) -> None:
    corr = str(payload.get("correlation_id") or outbox_id)
    dedupe_key = str(payload.get("dedupe_key") or f"{event_type}:{aggregate_id}:{outbox_id}")
    conn.execute(
        """
        INSERT INTO event_outbox (
            id, aggregate_type, aggregate_id, event_type,
            dedupe_key, correlation_id, payload_json, created_at, published_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL)
        """,
        (
            outbox_id,
            aggregate_type,
            aggregate_id,
            event_type,
            dedupe_key,
            corr,
            json.dumps(payload, sort_keys=True, allow_nan=False),
            created_at,
        ),
    )


class SQLitePhase2BRepository:
    """SQLite reference persistence for Phase 2B SLA tables sharing DB with Phase 1A/1B."""

    is_test_only = True

    def __init__(self, ticket_repo: SQLiteReferenceTicketRepository) -> None:
        self.ticket_repo = ticket_repo
        self._init_schema()

    def _connect(self) -> sqlite3.Connection:
        return self.ticket_repo._connect()

    def _finish_conn(self, conn: sqlite3.Connection) -> None:
        self.ticket_repo._close_if_needed(conn)

    def _init_schema(self) -> None:
        conn = self._connect()
        try:
            conn.executescript(PHASE2B_SQLITE_SCHEMA)
            conn.commit()
        finally:
            self._finish_conn(conn)

    def _row_to_calendar(self, r: sqlite3.Row) -> BusinessCalendar:
        raw_wh = json.loads(r["working_hours_json"])
        working_hours = {
            k: [(str(iv[0]), str(iv[1])) for iv in v] for k, v in raw_wh.items()
        }
        return BusinessCalendar(
            id=r["id"],
            code=r["code"],
            version=int(r["version"]),
            name=r["name"],
            timezone=r["timezone"],
            working_hours=working_hours,
            holidays=tuple(str(h) for h in json.loads(r["holidays_json"])),
            exceptions=tuple(dict(ex) for ex in json.loads(r["exceptions_json"])),
            is_continuous_24x7=bool(r["is_continuous_24x7"]),
            partner_id=r["partner_id"],
            active=bool(r["active"]),
            created_by=r["created_by"],
            created_at=r["created_at"],
        )

    def _row_to_policy(self, r: sqlite3.Row) -> SlaPolicy:
        return SlaPolicy(
            id=r["id"],
            code=r["code"],
            version=int(r["version"]),
            name=r["name"],
            status=PolicyLifecycleStatus(r["status"]),
            priority=Priority(r["priority"]) if r["priority"] else None,
            severity=Severity(r["severity"]) if r["severity"] else None,
            domain_category=DomainCategory(r["domain_category"]) if r["domain_category"] else None,
            category_id=r["category_id"],
            partner_id=r["partner_id"],
            calendar_id=r["calendar_id"],
            calendar_version=int(r["calendar_version"]) if r["calendar_version"] is not None else None,
            continuous_clock=bool(r["continuous_clock"]),
            timers_seconds={str(k): int(v) for k, v in json.loads(r["timers_json"]).items()},
            warning_ratio_pct=int(r["warning_ratio_pct"]),
            pause_rules={str(k): bool(v) for k, v in json.loads(r["pause_rules_json"]).items()},
            recurrence_rules=dict(json.loads(r["recurrence_rules_json"])),
            approval_required=bool(r["approval_required"]),
            escalation_policy_ref=r["escalation_policy_ref"],
            effective_from=r["effective_from"],
            effective_until=r["effective_until"],
            row_version=int(r["row_version"]),
            created_by=r["created_by"],
            published_by=r["published_by"],
            published_at=r["published_at"],
            created_at=r["created_at"],
        )

    def _row_to_rule(self, r: sqlite3.Row) -> EscalationRule:
        return EscalationRule(
            id=r["id"],
            policy_id=r["policy_id"],
            timer_type=SlaTimerType(r["timer_type"]),
            level=int(r["level"]),
            threshold_seconds=int(r["threshold_seconds"]),
            target_queue_id=r["target_queue_id"],
            target_partner_id=r["target_partner_id"],
            target_actor_id=r["target_actor_id"],
            notify_roles=tuple(str(x) for x in json.loads(r["notify_roles_json"])),
            repeat_interval_seconds=(
                int(r["repeat_interval_seconds"])
                if r["repeat_interval_seconds"] is not None
                else None
            ),
            active=bool(r["active"]),
            created_by=r["created_by"],
            created_at=r["created_at"],
        )

    def _row_to_instance(self, r: sqlite3.Row) -> SlaInstance:
        return SlaInstance(
            id=r["id"],
            ticket_id=r["ticket_id"],
            partner_case_id=r["partner_case_id"],
            partner_id=r["partner_id"],
            timer_type=SlaTimerType(r["timer_type"]),
            policy_id=r["policy_id"],
            policy_version=int(r["policy_version"]),
            calendar_id=r["calendar_id"],
            calendar_version=int(r["calendar_version"]) if r["calendar_version"] is not None else None,
            continuous_clock=bool(r["continuous_clock"]),
            started_at=r["started_at"],
            last_resumed_at=r["last_resumed_at"],
            deadline_at=r["deadline_at"],
            warning_at=r["warning_at"],
            paused_at=r["paused_at"],
            target_seconds=int(r["target_seconds"]),
            remaining_seconds=int(r["remaining_seconds"]),
            warning_triggered_at=r["warning_triggered_at"],
            breached_at=r["breached_at"],
            state=SlaState(r["state"]),
            generation=int(r["generation"]),
            escalation_level=int(r["escalation_level"]),
            cycle_count=int(r["cycle_count"]),
            completed_at=r["completed_at"],
            row_version=int(r["row_version"]),
            updated_at=r["updated_at"],
        )

    def _row_to_event(self, r: sqlite3.Row) -> SlaEvent:
        return SlaEvent(
            id=r["id"],
            instance_id=r["instance_id"],
            ticket_id=r["ticket_id"],
            partner_case_id=r["partner_case_id"],
            event_type=SlaEventType(r["event_type"]),
            escalation_level=int(r["escalation_level"]) if r["escalation_level"] is not None else None,
            idempotency_key=r["idempotency_key"],
            actor_id=r["actor_id"],
            reason=r["reason"],
            metadata=dict(json.loads(r["metadata_json"])),
            occurred_at=r["occurred_at"],
        )

    async def create_calendar(
        self,
        calendar: BusinessCalendar,
        *,
        audit_entry: AuditLogEntry,
    ) -> BusinessCalendar:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            try:
                conn.execute(
                    """
                    INSERT INTO business_calendars (
                        id, code, version, name, timezone, working_hours_json,
                        holidays_json, exceptions_json, is_continuous_24x7,
                        partner_id, active, created_by, created_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        calendar.id,
                        calendar.code,
                        calendar.version,
                        calendar.name,
                        calendar.timezone,
                        json.dumps(calendar.working_hours, sort_keys=True),
                        json.dumps(list(calendar.holidays)),
                        json.dumps(list(calendar.exceptions), sort_keys=True),
                        1 if calendar.is_continuous_24x7 else 0,
                        calendar.partner_id,
                        1 if calendar.active else 0,
                        calendar.created_by,
                        calendar.created_at,
                    ),
                )
            except sqlite3.IntegrityError as exc:
                conn.rollback()
                raise ValidationError("Duplicate calendar code and version") from exc
            _write_audit_tx(conn, audit_entry)
            conn.commit()
            return calendar
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def get_calendar(self, calendar_id: str) -> Optional[BusinessCalendar]:
        conn = self._connect()
        try:
            row = conn.execute(
                "SELECT * FROM business_calendars WHERE id = ?", (calendar_id,)
            ).fetchone()
            return self._row_to_calendar(row) if row is not None else None
        finally:
            self._finish_conn(conn)

    async def get_calendar_by_code(
        self, code: str, *, version: Optional[int] = None
    ) -> Optional[BusinessCalendar]:
        conn = self._connect()
        try:
            if version is not None:
                row = conn.execute(
                    "SELECT * FROM business_calendars WHERE code = ? AND version = ?",
                    (code, version),
                ).fetchone()
            else:
                row = conn.execute(
                    "SELECT * FROM business_calendars WHERE code = ? ORDER BY version DESC LIMIT 1",
                    (code,),
                ).fetchone()
            return self._row_to_calendar(row) if row is not None else None
        finally:
            self._finish_conn(conn)

    async def list_calendars(
        self, *, partner_id: Optional[str] = None, active_only: bool = False
    ) -> List[BusinessCalendar]:
        conn = self._connect()
        try:
            clauses: List[str] = []
            params: List[Any] = []
            if partner_id is not None:
                clauses.append("partner_id = ?")
                params.append(partner_id)
            if active_only:
                clauses.append("active = 1")
            sql = "SELECT * FROM business_calendars"
            if clauses:
                sql += " WHERE " + " AND ".join(clauses)
            sql += " ORDER BY code ASC, version DESC"
            return [self._row_to_calendar(r) for r in conn.execute(sql, params).fetchall()]
        finally:
            self._finish_conn(conn)

    async def create_sla_policy(
        self,
        policy: SlaPolicy,
        *,
        audit_entry: AuditLogEntry,
    ) -> SlaPolicy:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            try:
                conn.execute(
                    """
                    INSERT INTO sla_policies (
                        id, code, version, name, status, priority, severity,
                        domain_category, category_id, partner_id, calendar_id,
                        calendar_version, continuous_clock, timers_json,
                        warning_ratio_pct, pause_rules_json, recurrence_rules_json,
                        approval_required, escalation_policy_ref, effective_from,
                        effective_until, row_version, created_by, published_by,
                        published_at, created_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        policy.id,
                        policy.code,
                        policy.version,
                        policy.name,
                        policy.status.value,
                        policy.priority.value if policy.priority else None,
                        policy.severity.value if policy.severity else None,
                        policy.domain_category.value if policy.domain_category else None,
                        policy.category_id,
                        policy.partner_id,
                        policy.calendar_id,
                        policy.calendar_version,
                        1 if policy.continuous_clock else 0,
                        json.dumps(policy.timers_seconds, sort_keys=True),
                        policy.warning_ratio_pct,
                        json.dumps(policy.pause_rules, sort_keys=True),
                        json.dumps(policy.recurrence_rules, sort_keys=True),
                        1 if policy.approval_required else 0,
                        policy.escalation_policy_ref,
                        policy.effective_from,
                        policy.effective_until,
                        policy.row_version,
                        policy.created_by,
                        policy.published_by,
                        policy.published_at,
                        policy.created_at,
                    ),
                )
            except sqlite3.IntegrityError as exc:
                conn.rollback()
                raise ValidationError("Duplicate or invalid SLA policy reference") from exc
            _write_audit_tx(conn, audit_entry)
            conn.commit()
            return policy
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def update_sla_policy(
        self,
        policy: SlaPolicy,
        *,
        expected_row_version: int,
        audit_entry: AuditLogEntry,
    ) -> SlaPolicy:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            existing = conn.execute(
                "SELECT row_version, status FROM sla_policies WHERE id = ?",
                (policy.id,),
            ).fetchone()
            if existing is None:
                conn.rollback()
                raise EntityNotFoundError("SLA policy not found: " + policy.id)
            if int(existing["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("SLA policy row_version conflict")
            if existing["status"] == PolicyLifecycleStatus.RETIRED.value:
                conn.rollback()
                raise ValidationError("Retired SLA policy cannot be modified")
            cur = conn.execute(
                """
                UPDATE sla_policies
                SET name = ?, status = ?, priority = ?, severity = ?,
                    domain_category = ?, category_id = ?, partner_id = ?,
                    calendar_id = ?, calendar_version = ?, continuous_clock = ?,
                    timers_json = ?, warning_ratio_pct = ?, pause_rules_json = ?,
                    recurrence_rules_json = ?, approval_required = ?,
                    escalation_policy_ref = ?, effective_from = ?, effective_until = ?,
                    row_version = row_version + 1, published_by = ?, published_at = ?
                WHERE id = ? AND row_version = ?
                """,
                (
                    policy.name,
                    policy.status.value,
                    policy.priority.value if policy.priority else None,
                    policy.severity.value if policy.severity else None,
                    policy.domain_category.value if policy.domain_category else None,
                    policy.category_id,
                    policy.partner_id,
                    policy.calendar_id,
                    policy.calendar_version,
                    1 if policy.continuous_clock else 0,
                    json.dumps(policy.timers_seconds, sort_keys=True),
                    policy.warning_ratio_pct,
                    json.dumps(policy.pause_rules, sort_keys=True),
                    json.dumps(policy.recurrence_rules, sort_keys=True),
                    1 if policy.approval_required else 0,
                    policy.escalation_policy_ref,
                    policy.effective_from,
                    policy.effective_until,
                    policy.published_by,
                    policy.published_at,
                    policy.id,
                    expected_row_version,
                ),
            )
            if cur.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent SLA policy update conflict")
            _write_audit_tx(conn, audit_entry)
            row = conn.execute("SELECT * FROM sla_policies WHERE id = ?", (policy.id,)).fetchone()
            conn.commit()
            assert row is not None
            return self._row_to_policy(row)
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def get_sla_policy(self, policy_id: str) -> Optional[SlaPolicy]:
        conn = self._connect()
        try:
            row = conn.execute(
                "SELECT * FROM sla_policies WHERE id = ?", (policy_id,)
            ).fetchone()
            return self._row_to_policy(row) if row is not None else None
        finally:
            self._finish_conn(conn)

    async def get_sla_policy_by_code(
        self, code: str, *, version: Optional[int] = None
    ) -> Optional[SlaPolicy]:
        conn = self._connect()
        try:
            if version is not None:
                row = conn.execute(
                    "SELECT * FROM sla_policies WHERE code = ? AND version = ?",
                    (code, version),
                ).fetchone()
            else:
                row = conn.execute(
                    "SELECT * FROM sla_policies WHERE code = ? ORDER BY version DESC LIMIT 1",
                    (code,),
                ).fetchone()
            return self._row_to_policy(row) if row is not None else None
        finally:
            self._finish_conn(conn)

    async def list_sla_policies(
        self,
        *,
        status: Optional[PolicyLifecycleStatus] = None,
        partner_id: Optional[str] = None,
    ) -> List[SlaPolicy]:
        conn = self._connect()
        try:
            clauses: List[str] = []
            params: List[Any] = []
            if status is not None:
                clauses.append("status = ?")
                params.append(status.value)
            if partner_id is not None:
                clauses.append("partner_id = ?")
                params.append(partner_id)
            sql = "SELECT * FROM sla_policies"
            if clauses:
                sql += " WHERE " + " AND ".join(clauses)
            sql += " ORDER BY code ASC, version DESC"
            return [self._row_to_policy(r) for r in conn.execute(sql, params).fetchall()]
        finally:
            self._finish_conn(conn)

    async def create_escalation_rule(
        self,
        rule: EscalationRule,
        *,
        audit_entry: AuditLogEntry,
    ) -> EscalationRule:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            try:
                conn.execute(
                    """
                    INSERT INTO escalation_rules (
                        id, policy_id, timer_type, level, threshold_seconds,
                        target_queue_id, target_partner_id, target_actor_id,
                        notify_roles_json, repeat_interval_seconds, active,
                        created_by, created_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        rule.id,
                        rule.policy_id,
                        rule.timer_type.value,
                        rule.level,
                        rule.threshold_seconds,
                        rule.target_queue_id,
                        rule.target_partner_id,
                        rule.target_actor_id,
                        json.dumps(list(rule.notify_roles)),
                        rule.repeat_interval_seconds,
                        1 if rule.active else 0,
                        rule.created_by,
                        rule.created_at,
                    ),
                )
            except sqlite3.IntegrityError as exc:
                conn.rollback()
                raise ValidationError(
                    "Duplicate or invalid escalation rule for policy/timer/level"
                ) from exc
            _write_audit_tx(conn, audit_entry)
            conn.commit()
            return rule
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def list_escalation_rules(
        self,
        *,
        policy_id: Optional[str] = None,
        timer_type: Optional[SlaTimerType] = None,
        active_only: bool = True,
    ) -> List[EscalationRule]:
        conn = self._connect()
        try:
            clauses: List[str] = []
            params: List[Any] = []
            if policy_id is not None:
                clauses.append("policy_id = ?")
                params.append(policy_id)
            if timer_type is not None:
                clauses.append("timer_type = ?")
                params.append(timer_type.value)
            if active_only:
                clauses.append("active = 1")
            sql = "SELECT * FROM escalation_rules"
            if clauses:
                sql += " WHERE " + " AND ".join(clauses)
            sql += " ORDER BY level ASC, threshold_seconds ASC"
            return [self._row_to_rule(r) for r in conn.execute(sql, params).fetchall()]
        finally:
            self._finish_conn(conn)

    async def create_sla_instance(
        self,
        instance: SlaInstance,
        event: SlaEvent,
        *,
        audit_entry: Optional[AuditLogEntry] = None,
        outbox_payload: Optional[Dict[str, Any]] = None,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Tuple[SlaInstance, bool]:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            assert_lease_fence_tx(conn, lease_guard)
            existing = conn.execute(
                """
                SELECT * FROM sla_instances
                WHERE ticket_id = ?
                  AND COALESCE(partner_case_id, '') = COALESCE(?, '')
                  AND timer_type = ?
                  AND state IN ('RUNNING', 'PAUSED', 'AT_RISK')
                """,
                (instance.ticket_id, instance.partner_case_id, instance.timer_type.value),
            ).fetchone()
            if existing is not None:
                conn.rollback()
                return self._row_to_instance(existing), False

            conn.execute(
                """
                INSERT INTO sla_instances (
                    id, ticket_id, partner_case_id, partner_id, timer_type,
                    policy_id, policy_version, calendar_id, calendar_version,
                    continuous_clock, started_at, last_resumed_at, deadline_at,
                    warning_at, paused_at, target_seconds, remaining_seconds,
                    warning_triggered_at, breached_at, state, generation,
                    escalation_level, cycle_count, completed_at, row_version, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    instance.id,
                    instance.ticket_id,
                    instance.partner_case_id,
                    instance.partner_id,
                    instance.timer_type.value,
                    instance.policy_id,
                    instance.policy_version,
                    instance.calendar_id,
                    instance.calendar_version,
                    1 if instance.continuous_clock else 0,
                    instance.started_at,
                    instance.last_resumed_at,
                    instance.deadline_at,
                    instance.warning_at,
                    instance.paused_at,
                    instance.target_seconds,
                    instance.remaining_seconds,
                    instance.warning_triggered_at,
                    instance.breached_at,
                    instance.state.value,
                    instance.generation,
                    instance.escalation_level,
                    instance.cycle_count,
                    instance.completed_at,
                    instance.row_version,
                    instance.updated_at,
                ),
            )
            conn.execute(
                """
                INSERT INTO sla_events (
                    id, instance_id, ticket_id, partner_case_id, event_type,
                    escalation_level, idempotency_key, actor_id, reason,
                    metadata_json, occurred_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    event.id,
                    event.instance_id,
                    event.ticket_id,
                    event.partner_case_id,
                    event.event_type.value,
                    event.escalation_level,
                    event.idempotency_key,
                    event.actor_id,
                    event.reason,
                    json.dumps(event.metadata, sort_keys=True, allow_nan=False),
                    event.occurred_at,
                ),
            )
            if audit_entry is not None:
                _write_audit_tx(conn, audit_entry)
            if outbox_payload is not None:
                _write_outbox_tx(
                    conn,
                    outbox_id=str(outbox_payload.get("id") or uuid.uuid4()),
                    event_type=str(outbox_payload.get("event_type") or "SLA_STARTED"),
                    aggregate_type="SLA_INSTANCE",
                    aggregate_id=instance.id,
                    payload=outbox_payload,
                    created_at=instance.updated_at or _now_iso(),
                )
            conn.commit()
            return instance, True
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def get_sla_instance(self, instance_id: str) -> Optional[SlaInstance]:
        conn = self._connect()
        try:
            row = conn.execute(
                "SELECT * FROM sla_instances WHERE id = ?", (instance_id,)
            ).fetchone()
            return self._row_to_instance(row) if row is not None else None
        finally:
            self._finish_conn(conn)

    async def list_sla_instances_for_ticket(
        self,
        ticket_id: str,
        *,
        partner_case_id: Optional[str] = None,
    ) -> List[SlaInstance]:
        conn = self._connect()
        try:
            if partner_case_id is not None:
                rows = conn.execute(
                    """
                    SELECT * FROM sla_instances
                    WHERE ticket_id = ? AND partner_case_id = ?
                    ORDER BY generation DESC, started_at ASC
                    """,
                    (ticket_id, partner_case_id),
                ).fetchall()
            else:
                rows = conn.execute(
                    """
                    SELECT * FROM sla_instances
                    WHERE ticket_id = ?
                    ORDER BY generation DESC, started_at ASC
                    """,
                    (ticket_id,),
                ).fetchall()
            return [self._row_to_instance(r) for r in rows]
        finally:
            self._finish_conn(conn)

    async def list_sla_instances_by_state(
        self,
        *,
        states: Tuple[SlaState, ...],
        partner_id: Optional[str] = None,
        timer_type: Optional[SlaTimerType] = None,
        limit: int = 100,
    ) -> List[SlaInstance]:
        conn = self._connect()
        try:
            placeholders = ", ".join("?" for _ in states)
            clauses = [f"state IN ({placeholders})"]
            params: List[Any] = [s.value for s in states]
            if partner_id is not None:
                clauses.append("partner_id = ?")
                params.append(partner_id)
            if timer_type is not None:
                clauses.append("timer_type = ?")
                params.append(timer_type.value)
            sql = (
                "SELECT * FROM sla_instances WHERE "
                + " AND ".join(clauses)
                + " ORDER BY deadline_at ASC LIMIT ?"
            )
            params.append(limit)
            return [self._row_to_instance(r) for r in conn.execute(sql, params).fetchall()]
        finally:
            self._finish_conn(conn)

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
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            assert_lease_fence_tx(conn, lease_guard)
            current = conn.execute(
                "SELECT * FROM sla_instances WHERE id = ?", (instance.id,)
            ).fetchone()
            if current is None:
                conn.rollback()
                raise EntityNotFoundError("SLA instance not found: " + instance.id)
            if int(current["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent SLA instance update conflict")

            dup_ev = conn.execute(
                "SELECT id FROM sla_events WHERE idempotency_key = ?",
                (event.idempotency_key,),
            ).fetchone()
            if dup_ev is not None:
                conn.rollback()
                return self._row_to_instance(current), False

            cur = conn.execute(
                """
                UPDATE sla_instances
                SET state = ?, last_resumed_at = ?, deadline_at = ?,
                    warning_at = ?, paused_at = ?, remaining_seconds = ?,
                    warning_triggered_at = ?, breached_at = ?,
                    escalation_level = ?, cycle_count = ?, completed_at = ?,
                    row_version = row_version + 1, updated_at = ?
                WHERE id = ? AND row_version = ?
                """,
                (
                    instance.state.value,
                    instance.last_resumed_at,
                    instance.deadline_at,
                    instance.warning_at,
                    instance.paused_at,
                    instance.remaining_seconds,
                    instance.warning_triggered_at,
                    instance.breached_at,
                    instance.escalation_level,
                    instance.cycle_count,
                    instance.completed_at,
                    instance.updated_at,
                    instance.id,
                    expected_row_version,
                ),
            )
            if cur.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent SLA state update race")

            conn.execute(
                """
                INSERT INTO sla_events (
                    id, instance_id, ticket_id, partner_case_id, event_type,
                    escalation_level, idempotency_key, actor_id, reason,
                    metadata_json, occurred_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    event.id,
                    event.instance_id,
                    event.ticket_id,
                    event.partner_case_id,
                    event.event_type.value,
                    event.escalation_level,
                    event.idempotency_key,
                    event.actor_id,
                    event.reason,
                    json.dumps(event.metadata, sort_keys=True, allow_nan=False),
                    event.occurred_at,
                ),
            )
            if update_ticket_escalation_level is not None and instance.partner_case_id is None:
                conn.execute(
                    """
                    UPDATE tickets
                    SET escalation_level = CASE
                        WHEN escalation_level < ? THEN ?
                        ELSE escalation_level
                    END
                    WHERE id = ?
                    """,
                    (
                        update_ticket_escalation_level,
                        update_ticket_escalation_level,
                        instance.ticket_id,
                    ),
                )
            if audit_entry is not None:
                _write_audit_tx(conn, audit_entry)
            if outbox_payload is not None:
                _write_outbox_tx(
                    conn,
                    outbox_id=str(outbox_payload.get("id") or uuid.uuid4()),
                    event_type=str(outbox_payload.get("event_type") or event.event_type.value),
                    aggregate_type="SLA_INSTANCE",
                    aggregate_id=instance.id,
                    payload=outbox_payload,
                    created_at=instance.updated_at or _now_iso(),
                )
            updated = conn.execute(
                "SELECT * FROM sla_instances WHERE id = ?", (instance.id,)
            ).fetchone()
            conn.commit()
            assert updated is not None
            return self._row_to_instance(updated), True
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def list_sla_events_for_ticket(
        self,
        ticket_id: str,
        *,
        instance_id: Optional[str] = None,
        partner_case_id: Optional[str] = None,
    ) -> List[SlaEvent]:
        conn = self._connect()
        try:
            clauses = ["ticket_id = ?"]
            params: List[Any] = [ticket_id]
            if instance_id is not None:
                clauses.append("instance_id = ?")
                params.append(instance_id)
            if partner_case_id is not None:
                clauses.append("partner_case_id = ?")
                params.append(partner_case_id)
            sql = (
                "SELECT * FROM sla_events WHERE "
                + " AND ".join(clauses)
                + " ORDER BY occurred_at ASC, rowid ASC"
            )
            return [self._row_to_event(r) for r in conn.execute(sql, params).fetchall()]
        finally:
            self._finish_conn(conn)

    async def max_generation_for_ticket(
        self,
        ticket_id: str,
        *,
        partner_case_id: Optional[str] = None,
    ) -> int:
        conn = self._connect()
        try:
            if partner_case_id is not None:
                row = conn.execute(
                    """
                    SELECT COALESCE(MAX(generation), 0) AS max_gen
                    FROM sla_instances
                    WHERE ticket_id = ? AND partner_case_id = ?
                    """,
                    (ticket_id, partner_case_id),
                ).fetchone()
            else:
                row = conn.execute(
                    """
                    SELECT COALESCE(MAX(generation), 0) AS max_gen
                    FROM sla_instances
                    WHERE ticket_id = ? AND partner_case_id IS NULL
                    """,
                    (ticket_id,),
                ).fetchone()
            return int(row["max_gen"]) if row is not None else 0
        finally:
            self._finish_conn(conn)

    async def record_sla_alert(
        self,
        audit_entry: AuditLogEntry,
        *,
        outbox_payload: Optional[Dict[str, Any]] = None,
    ) -> None:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            _write_audit_tx(conn, audit_entry)
            if outbox_payload is not None:
                corr = str(outbox_payload.get("correlation_id") or audit_entry.correlation_id or uuid.uuid4())
                outbox_id = str(outbox_payload.get("id") or uuid.uuid4())
                dedupe_key = str(outbox_payload.get("dedupe_key") or f"SLA_ALERT:{audit_entry.entity_id}:{outbox_id}")
                conn.execute(
                    """
                    INSERT OR IGNORE INTO event_outbox (
                        id, aggregate_type, aggregate_id, event_type,
                        dedupe_key, correlation_id, payload_json, created_at, published_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL)
                    """,
                    (
                        outbox_id,
                        "TICKET",
                        audit_entry.ticket_id or audit_entry.entity_id,
                        str(outbox_payload.get("event_type") or "SLA_CONFIG_ALERT"),
                        dedupe_key,
                        corr,
                        json.dumps(outbox_payload, sort_keys=True, allow_nan=False),
                        audit_entry.occurred_at or _now_iso(),
                    ),
                )
            conn.commit()
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def list_ticket_config_alerts(self, ticket_id: str) -> List[AuditLogEntry]:
        conn = self._connect()
        try:
            rows = conn.execute(
                """
                SELECT * FROM audit_log
                WHERE ticket_id = ?
                  AND action IN (
                      'SAFETY_SLA_POLICY_MISSING',
                      'SAFETY_SLA_CONFIG_FAILURE',
                      'SAFETY_SLA_ENGINE_UNWIRED',
                      'SLA_POLICY_MISSING',
                      'PARTNER_SLA_POLICY_MISSING',
                      'SLA_MANDATORY_TIMER_MISSING',
                      'SLA_RECOVERY_FAILED',
                      'SLA_INIT_FAILED',
                      'PARTNER_SLA_INIT_FAILED'
                  )
                ORDER BY occurred_at ASC, rowid ASC
                """,
                (ticket_id,),
            ).fetchall()
            return [
                AuditLogEntry(
                    id=r["id"],
                    actor_id=r["actor_id"],
                    actor_type=r["actor_type"],
                    actor_role=r["actor_role"],
                    action=r["action"],
                    entity_type=r["entity_type"],
                    entity_id=r["entity_id"],
                    correlation_id=r["correlation_id"],
                    diff=dict(json.loads(r["diff_json"])),
                    occurred_at=r["occurred_at"],
                    ticket_id=r["ticket_id"],
                    partner_id=r["partner_id"],
                )
                for r in rows
            ]
        finally:
            self._finish_conn(conn)
