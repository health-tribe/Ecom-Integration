"""Isolated SQLite reference repository for Phase 2C Event Inbox, Automation, Jobs & DLQ (Python 3.9)."""
from datetime import datetime, timedelta, timezone
import json
import sqlite3
from typing import Any, Dict, List, Optional, Tuple
import uuid

from customer_support.domain.enums import (
    AutomationRuleStatus,
    AutomationRunState,
    EntityType,
    EventInboxState,
    EventSource,
    JobState,
)
from customer_support.domain.errors import (
    ConcurrencyConflictError,
    EntityNotFoundError,
    PolicyViolationError,
    ValidationError,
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
from customer_support.middleware.audit import redact_diff
from customer_support.persistence.sqlite_phase2b import _write_audit_tx, _write_outbox_tx
from customer_support.persistence.sqlite_reference import (
    SQLiteReferenceTicketRepository,
    assert_lease_fence_tx,
)


PHASE2C_SQLITE_SCHEMA = """
CREATE TABLE IF NOT EXISTS event_inbox (
    id TEXT PRIMARY KEY,
    source TEXT NOT NULL,
    source_event_id TEXT NOT NULL,
    event_type TEXT NOT NULL,
    schema_version INTEGER NOT NULL CHECK (schema_version >= 1),
    entity_type TEXT NOT NULL,
    entity_id TEXT NOT NULL,
    partner_id TEXT,
    source_version INTEGER,
    source_occurred_at TEXT,
    correlation_id TEXT NOT NULL,
    payload_hash TEXT NOT NULL,
    payload_json TEXT NOT NULL,
    state TEXT NOT NULL DEFAULT 'PENDING' CHECK (state IN (
        'PENDING', 'PROCESSED', 'STALE', 'SKIPPED', 'DUPLICATE', 'CONFLICT', 'FAILED', 'DEAD_LETTER'
    )),
    attempts INTEGER NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    last_error TEXT,
    received_at TEXT NOT NULL,
    processed_at TEXT,
    UNIQUE (source, source_event_id)
);

CREATE INDEX IF NOT EXISTS idx_event_inbox_state_received
    ON event_inbox (state, received_at ASC);
CREATE INDEX IF NOT EXISTS idx_event_inbox_cursor
    ON event_inbox (source, entity_type, entity_id, source_version DESC, source_occurred_at DESC);

CREATE TABLE IF NOT EXISTS automation_rules (
    id TEXT PRIMARY KEY,
    code TEXT NOT NULL,
    version INTEGER NOT NULL CHECK (version >= 1),
    name TEXT NOT NULL,
    event_type TEXT NOT NULL,
    conditions_json TEXT NOT NULL,
    actions_json TEXT NOT NULL,
    cooldown_seconds INTEGER NOT NULL DEFAULT 0 CHECK (cooldown_seconds >= 0),
    max_executions_per_ticket INTEGER NOT NULL DEFAULT 5 CHECK (max_executions_per_ticket >= 1),
    status TEXT NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT', 'PUBLISHED', 'RETIRED')),
    active INTEGER NOT NULL DEFAULT 0 CHECK (active IN (0, 1)),
    kill_switch INTEGER NOT NULL DEFAULT 0 CHECK (kill_switch IN (0, 1)),
    row_version INTEGER NOT NULL DEFAULT 1,
    created_by TEXT NOT NULL,
    published_by TEXT,
    published_at TEXT,
    created_at TEXT NOT NULL,
    UNIQUE (code, version)
);

CREATE INDEX IF NOT EXISTS idx_automation_rules_lookup
    ON automation_rules (event_type, status, active, kill_switch, version DESC);

CREATE TRIGGER IF NOT EXISTS trg_automation_rules_immutable_after_draft
BEFORE UPDATE ON automation_rules
WHEN OLD.status != 'DRAFT' AND NOT (
    NEW.code IS OLD.code
    AND NEW.version IS OLD.version
    AND NEW.name IS OLD.name
    AND NEW.event_type IS OLD.event_type
    AND NEW.conditions_json IS OLD.conditions_json
    AND NEW.actions_json IS OLD.actions_json
    AND NEW.cooldown_seconds IS OLD.cooldown_seconds
    AND NEW.max_executions_per_ticket IS OLD.max_executions_per_ticket
    AND NEW.status IN ('PUBLISHED', 'RETIRED')
)
BEGIN
    SELECT RAISE(ABORT, 'published or retired automation_rules logic is immutable');
END;

CREATE TABLE IF NOT EXISTS automation_runs (
    id TEXT PRIMARY KEY,
    rule_id TEXT NOT NULL REFERENCES automation_rules(id),
    event_id TEXT NOT NULL REFERENCES event_inbox(id),
    ticket_id TEXT REFERENCES tickets(id),
    state TEXT NOT NULL CHECK (state IN (
        'MATCHED', 'EXECUTED', 'SKIPPED', 'COOLDOWN', 'FAILED', 'SIMULATED'
    )),
    result_json TEXT NOT NULL DEFAULT '{}',
    executed_at TEXT NOT NULL
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_automation_run_once
    ON automation_runs (rule_id, event_id, COALESCE(ticket_id, ''));
CREATE INDEX IF NOT EXISTS idx_automation_runs_ticket
    ON automation_runs (rule_id, ticket_id, executed_at DESC);

CREATE TRIGGER IF NOT EXISTS trg_automation_runs_no_update
BEFORE UPDATE ON automation_runs
BEGIN
    SELECT RAISE(ABORT, 'automation_runs is append-only');
END;

CREATE TRIGGER IF NOT EXISTS trg_automation_runs_no_delete
BEFORE DELETE ON automation_runs
BEGIN
    SELECT RAISE(ABORT, 'automation_runs is append-only');
END;

CREATE TABLE IF NOT EXISTS jobs (
    id TEXT PRIMARY KEY,
    kind TEXT NOT NULL,
    dedupe_key TEXT NOT NULL UNIQUE,
    state TEXT NOT NULL DEFAULT 'PENDING' CHECK (state IN (
        'PENDING', 'LEASED', 'COMPLETED', 'DEAD_LETTER'
    )),
    run_at TEXT NOT NULL,
    lease_until TEXT,
    lease_owner TEXT,
    fencing_token INTEGER NOT NULL DEFAULT 0 CHECK (fencing_token >= 0),
    attempts INTEGER NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    max_attempts INTEGER NOT NULL DEFAULT 5 CHECK (max_attempts >= 1),
    payload_json TEXT NOT NULL,
    last_error_code TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_jobs_due
    ON jobs (state, run_at ASC);
CREATE INDEX IF NOT EXISTS idx_jobs_lease
    ON jobs (state, lease_until ASC);

CREATE TABLE IF NOT EXISTS dead_letter_jobs (
    id TEXT PRIMARY KEY,
    job_id TEXT NOT NULL REFERENCES jobs(id),
    kind TEXT NOT NULL,
    original_dedupe_key TEXT NOT NULL,
    failure_code TEXT NOT NULL,
    sanitized_error TEXT NOT NULL,
    payload_json TEXT NOT NULL,
    failed_at TEXT NOT NULL,
    replayed_at TEXT,
    replayed_by TEXT
);

CREATE TRIGGER IF NOT EXISTS trg_dead_letter_jobs_no_delete
BEFORE DELETE ON dead_letter_jobs
BEGIN
    SELECT RAISE(ABORT, 'dead_letter_jobs cannot be deleted');
END;

CREATE TABLE IF NOT EXISTS automation_controls (
    id TEXT PRIMARY KEY CHECK (id = 'global'),
    global_kill_switch INTEGER NOT NULL DEFAULT 0 CHECK (global_kill_switch IN (0, 1)),
    updated_by TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    reason TEXT
);

CREATE TABLE IF NOT EXISTS event_outbox_consumers (
    outbox_id TEXT NOT NULL REFERENCES event_outbox(id),
    consumer_name TEXT NOT NULL,
    state TEXT NOT NULL DEFAULT 'PENDING' CHECK (state IN ('PENDING', 'PROCESSED', 'FAILED', 'DEAD_LETTER')),
    attempts INTEGER NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    max_attempts INTEGER NOT NULL DEFAULT 5 CHECK (max_attempts >= 1),
    next_attempt_at TEXT,
    last_error TEXT,
    updated_at TEXT NOT NULL,
    processed_at TEXT,
    PRIMARY KEY (outbox_id, consumer_name)
);

CREATE INDEX IF NOT EXISTS idx_outbox_consumers_due
    ON event_outbox_consumers (consumer_name, state, next_attempt_at ASC);

CREATE TABLE IF NOT EXISTS automation_effect_ledger (
    effect_key TEXT PRIMARY KEY,
    event_id TEXT NOT NULL,
    rule_id TEXT,
    action_index INTEGER NOT NULL DEFAULT 0,
    action_type TEXT NOT NULL,
    target_entity_id TEXT,
    status TEXT NOT NULL,
    result_json TEXT NOT NULL,
    created_at TEXT NOT NULL
);

CREATE TRIGGER IF NOT EXISTS trg_automation_effect_no_delete
BEFORE DELETE ON automation_effect_ledger
BEGIN
    SELECT RAISE(ABORT, 'automation_effect_ledger cannot be deleted');
END;

CREATE TABLE IF NOT EXISTS event_entity_cursors (
    namespace_key TEXT PRIMARY KEY,
    source TEXT NOT NULL,
    partner_id TEXT NOT NULL DEFAULT '',
    entity_type TEXT NOT NULL,
    entity_id TEXT NOT NULL,
    event_type TEXT NOT NULL,
    last_source_version INTEGER,
    last_occurred_at TEXT,
    last_payload_hash TEXT NOT NULL,
    last_event_id TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
"""


def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="microseconds")


def _parse_utc(value: str) -> datetime:
    dt = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def _format_utc(dt: datetime) -> str:
    return dt.astimezone(timezone.utc).isoformat(timespec="microseconds")


class SQLitePhase2CRepository:
    """SQLite reference persistence for Phase 2C sharing DB & event_outbox with Phases 1A–2B."""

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
            conn.executescript(PHASE2C_SQLITE_SCHEMA)
            # Extend existing event_outbox safely without duplicating the table
            cols = {
                row["name"]
                for row in conn.execute("PRAGMA table_info(event_outbox)").fetchall()
            }
            if "attempts" not in cols:
                conn.execute("ALTER TABLE event_outbox ADD COLUMN attempts INTEGER NOT NULL DEFAULT 0")
            if "last_error" not in cols:
                conn.execute("ALTER TABLE event_outbox ADD COLUMN last_error TEXT")
            if "next_attempt_at" not in cols:
                conn.execute("ALTER TABLE event_outbox ADD COLUMN next_attempt_at TEXT")
            conn.execute(
                "CREATE INDEX IF NOT EXISTS idx_outbox_unpublished ON event_outbox (published_at, created_at ASC)"
            )
            conn.execute(
                "CREATE INDEX IF NOT EXISTS idx_outbox_event_type_created ON event_outbox (event_type, created_at ASC)"
            )
            now = _now_iso()
            conn.execute(
                """
                INSERT OR IGNORE INTO automation_controls (id, global_kill_switch, updated_by, updated_at, reason)
                VALUES ('global', 0, 'system-init', ?, 'Initial state')
                """,
                (now,),
            )
            conn.commit()
        finally:
            self._finish_conn(conn)

    def _row_to_inbox(self, r: sqlite3.Row) -> EventInboxEntry:
        return EventInboxEntry(
            id=r["id"],
            source=EventSource(r["source"]),
            source_event_id=r["source_event_id"],
            event_type=r["event_type"],
            schema_version=int(r["schema_version"]),
            entity_type=EntityType(r["entity_type"]),
            entity_id=r["entity_id"],
            partner_id=r["partner_id"],
            source_version=int(r["source_version"]) if r["source_version"] is not None else None,
            source_occurred_at=r["source_occurred_at"],
            correlation_id=r["correlation_id"],
            payload_hash=r["payload_hash"],
            payload=dict(json.loads(r["payload_json"])),
            state=EventInboxState(r["state"]),
            attempts=int(r["attempts"]),
            last_error=r["last_error"],
            received_at=r["received_at"],
            processed_at=r["processed_at"],
        )

    def _row_to_outbox(self, r: sqlite3.Row) -> EventOutboxEntry:
        return EventOutboxEntry(
            id=r["id"],
            aggregate_type=r["aggregate_type"],
            aggregate_id=r["aggregate_id"],
            event_type=r["event_type"],
            dedupe_key=r["dedupe_key"],
            correlation_id=r["correlation_id"],
            payload=dict(json.loads(r["payload_json"])),
            created_at=r["created_at"],
            published_at=r["published_at"],
            attempts=int(r["attempts"]) if "attempts" in r.keys() and r["attempts"] is not None else 0,
            last_error=r["last_error"] if "last_error" in r.keys() else None,
            next_attempt_at=r["next_attempt_at"] if "next_attempt_at" in r.keys() else None,
        )

    def _row_to_rule(self, r: sqlite3.Row) -> AutomationRule:
        return AutomationRule(
            id=r["id"],
            code=r["code"],
            version=int(r["version"]),
            name=r["name"],
            event_type=r["event_type"],
            conditions=dict(json.loads(r["conditions_json"])),
            actions=tuple(dict(a) for a in json.loads(r["actions_json"])),
            cooldown_seconds=int(r["cooldown_seconds"]),
            max_executions_per_ticket=int(r["max_executions_per_ticket"]),
            status=AutomationRuleStatus(r["status"]),
            active=bool(r["active"]),
            kill_switch=bool(r["kill_switch"]),
            row_version=int(r["row_version"]),
            created_by=r["created_by"],
            published_by=r["published_by"],
            published_at=r["published_at"],
            created_at=r["created_at"],
        )

    def _row_to_run(self, r: sqlite3.Row) -> AutomationRun:
        return AutomationRun(
            id=r["id"],
            rule_id=r["rule_id"],
            event_id=r["event_id"],
            ticket_id=r["ticket_id"],
            state=AutomationRunState(r["state"]),
            result=dict(json.loads(r["result_json"])),
            executed_at=r["executed_at"],
        )

    def _row_to_job(self, r: sqlite3.Row) -> SupportJob:
        return SupportJob(
            id=r["id"],
            kind=r["kind"],
            dedupe_key=r["dedupe_key"],
            state=JobState(r["state"]),
            run_at=r["run_at"],
            lease_until=r["lease_until"],
            lease_owner=r["lease_owner"],
            fencing_token=int(r["fencing_token"]),
            attempts=int(r["attempts"]),
            max_attempts=int(r["max_attempts"]),
            payload=dict(json.loads(r["payload_json"])),
            last_error_code=r["last_error_code"],
            created_at=r["created_at"],
            updated_at=r["updated_at"],
        )

    def _row_to_dlq(self, r: sqlite3.Row) -> DeadLetterJob:
        return DeadLetterJob(
            id=r["id"],
            job_id=r["job_id"],
            kind=r["kind"],
            original_dedupe_key=r["original_dedupe_key"],
            failure_code=r["failure_code"],
            sanitized_error=r["sanitized_error"],
            payload=dict(json.loads(r["payload_json"])),
            failed_at=r["failed_at"],
            replayed_at=r["replayed_at"],
            replayed_by=r["replayed_by"],
        )

    def _insert_job_tx(self, conn: sqlite3.Connection, job: SupportJob) -> Tuple[SupportJob, bool]:
        existing = conn.execute(
            "SELECT * FROM jobs WHERE dedupe_key = ?", (job.dedupe_key,)
        ).fetchone()
        if existing is not None:
            return self._row_to_job(existing), False
        norm_run_at = _format_utc(_parse_utc(job.run_at))
        norm_lease = _format_utc(_parse_utc(job.lease_until)) if job.lease_until else None
        norm_created = _format_utc(_parse_utc(job.created_at)) if job.created_at else _now_iso()
        norm_updated = _format_utc(_parse_utc(job.updated_at)) if job.updated_at else norm_created
        conn.execute(
            """
            INSERT INTO jobs (
                id, kind, dedupe_key, state, run_at, lease_until, lease_owner,
                fencing_token, attempts, max_attempts, payload_json, last_error_code,
                created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                job.id,
                job.kind,
                job.dedupe_key,
                job.state.value,
                norm_run_at,
                norm_lease,
                job.lease_owner,
                job.fencing_token,
                job.attempts,
                job.max_attempts,
                json.dumps(job.payload, sort_keys=True, allow_nan=False),
                job.last_error_code,
                norm_created,
                norm_updated,
            ),
        )
        return SupportJob(
            id=job.id,
            kind=job.kind,
            dedupe_key=job.dedupe_key,
            state=job.state,
            run_at=norm_run_at,
            lease_until=norm_lease,
            lease_owner=job.lease_owner,
            fencing_token=job.fencing_token,
            attempts=job.attempts,
            max_attempts=job.max_attempts,
            payload=job.payload,
            last_error_code=job.last_error_code,
            created_at=norm_created,
            updated_at=norm_updated,
        ), True

    async def ingest_event_and_enqueue_job(
        self,
        entry: EventInboxEntry,
        job: SupportJob,
        *,
        audit_entry: Optional[AuditLogEntry] = None,
    ) -> Tuple[EventInboxEntry, str]:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            existing = conn.execute(
                "SELECT * FROM event_inbox WHERE source = ? AND source_event_id = ?",
                (entry.source.value, entry.source_event_id),
            ).fetchone()
            if existing is not None:
                stored = self._row_to_inbox(existing)
                if stored.payload_hash != entry.payload_hash:
                    if audit_entry is not None:
                        _write_audit_tx(conn, audit_entry)
                    conn.commit()
                    return stored, "CONFLICT"
                conn.rollback()
                return stored, "DUPLICATE"

            conn.execute(
                """
                INSERT INTO event_inbox (
                    id, source, source_event_id, event_type, schema_version,
                    entity_type, entity_id, partner_id, source_version,
                    source_occurred_at, correlation_id, payload_hash, payload_json,
                    state, attempts, last_error, received_at, processed_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    entry.id,
                    entry.source.value,
                    entry.source_event_id,
                    entry.event_type,
                    entry.schema_version,
                    entry.entity_type.value,
                    entry.entity_id,
                    entry.partner_id,
                    entry.source_version,
                    entry.source_occurred_at,
                    entry.correlation_id,
                    entry.payload_hash,
                    json.dumps(entry.payload, sort_keys=True, allow_nan=False),
                    entry.state.value,
                    entry.attempts,
                    entry.last_error,
                    entry.received_at,
                    entry.processed_at,
                ),
            )
            if entry.state == EventInboxState.PENDING:
                self._insert_job_tx(conn, job)
            if audit_entry is not None:
                _write_audit_tx(conn, audit_entry)
            conn.commit()
            return entry, "INGESTED"
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def get_inbox_event(self, event_id: str) -> Optional[EventInboxEntry]:
        conn = self._connect()
        try:
            r = conn.execute("SELECT * FROM event_inbox WHERE id = ?", (event_id,)).fetchone()
            return self._row_to_inbox(r) if r is not None else None
        finally:
            self._finish_conn(conn)

    async def get_latest_processed_cursor(
        self,
        *,
        source: EventSource,
        entity_type: EntityType,
        entity_id: str,
    ) -> Optional[EventInboxEntry]:
        conn = self._connect()
        try:
            r = conn.execute(
                """
                SELECT * FROM event_inbox
                WHERE source = ? AND entity_type = ? AND entity_id = ?
                  AND state IN ('PROCESSED', 'PENDING')
                ORDER BY COALESCE(source_version, -1) DESC, COALESCE(source_occurred_at, '') DESC, received_at DESC
                LIMIT 1
                """,
                (source.value, entity_type.value, entity_id),
            ).fetchone()
            return self._row_to_inbox(r) if r is not None else None
        finally:
            self._finish_conn(conn)

    async def mark_inbox_event_state(
        self,
        event_id: str,
        state: EventInboxState,
        *,
        processed_at: Optional[str] = None,
        last_error: Optional[str] = None,
        audit_entry: Optional[AuditLogEntry] = None,
        outbox_payload: Optional[Dict[str, Any]] = None,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> EventInboxEntry:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            assert_lease_fence_tx(conn, lease_guard)
            cur = conn.execute(
                """
                UPDATE event_inbox
                SET state = ?, processed_at = COALESCE(?, processed_at),
                    last_error = ?, attempts = attempts + 1
                WHERE id = ?
                """,
                (state.value, processed_at, last_error, event_id),
            )
            if cur.rowcount != 1:
                conn.rollback()
                raise EntityNotFoundError("Inbox event not found: " + event_id)
            if audit_entry is not None:
                _write_audit_tx(conn, audit_entry)
            if outbox_payload is not None:
                _write_outbox_tx(
                    conn,
                    outbox_id=str(outbox_payload.get("id") or uuid.uuid4()),
                    event_type=str(outbox_payload.get("event_type") or "INBOX_STATE_CHANGED"),
                    aggregate_type="EVENT_INBOX",
                    aggregate_id=event_id,
                    payload=outbox_payload,
                    created_at=processed_at or _now_iso(),
                )
            row = conn.execute("SELECT * FROM event_inbox WHERE id = ?", (event_id,)).fetchone()
            conn.commit()
            assert row is not None
            return self._row_to_inbox(row)
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def list_inbox_events(
        self, *, state: Optional[EventInboxState] = None, limit: int = 100
    ) -> List[EventInboxEntry]:
        conn = self._connect()
        try:
            if state is not None:
                rows = conn.execute(
                    "SELECT * FROM event_inbox WHERE state = ? ORDER BY received_at ASC LIMIT ?",
                    (state.value, limit),
                ).fetchall()
            else:
                rows = conn.execute(
                    "SELECT * FROM event_inbox ORDER BY received_at ASC LIMIT ?", (limit,)
                ).fetchall()
            return [self._row_to_inbox(r) for r in rows]
        finally:
            self._finish_conn(conn)

    async def list_unpublished_outbox(self, *, limit: int = 100) -> List[EventOutboxEntry]:
        conn = self._connect()
        try:
            rows = conn.execute(
                """
                SELECT * FROM event_outbox
                WHERE published_at IS NULL
                ORDER BY created_at ASC, rowid ASC
                LIMIT ?
                """,
                (limit,),
            ).fetchall()
            return [self._row_to_outbox(r) for r in rows]
        finally:
            self._finish_conn(conn)

    async def mark_outbox_published(
        self,
        outbox_id: str,
        *,
        published_at: str,
        enqueue_job: Optional[SupportJob] = None,
    ) -> bool:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            if enqueue_job is not None:
                self._insert_job_tx(conn, enqueue_job)
            cur = conn.execute(
                "UPDATE event_outbox SET published_at = ? WHERE id = ? AND published_at IS NULL",
                (published_at, outbox_id),
            )
            conn.commit()
            return cur.rowcount == 1
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def check_and_advance_entity_cursor(
        self,
        entry: EventInboxEntry,
        *,
        now_utc: str,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Tuple[bool, str]:
        """Serialized atomic cursor check & advance per (source, partner, entity, event_type)."""
        ns = f"{entry.source.value}:{entry.partner_id or ''}:{entry.entity_type.value}:{entry.entity_id}:{entry.event_type}"
        in_ts = entry.source_occurred_at or (
            entry.payload.get("created_at") if isinstance(entry.payload.get("created_at"), str) else None
        )
        in_ts_norm = _format_utc(_parse_utc(in_ts)) if in_ts else None
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            assert_lease_fence_tx(conn, lease_guard)
            cur = conn.execute(
                "SELECT * FROM event_entity_cursors WHERE namespace_key = ?",
                (ns,),
            ).fetchone()
            if cur is None:
                conn.execute(
                    """
                    INSERT INTO event_entity_cursors (
                        namespace_key, source, partner_id, entity_type, entity_id,
                        event_type, last_source_version, last_occurred_at,
                        last_payload_hash, last_event_id, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        ns,
                        entry.source.value,
                        entry.partner_id or "",
                        entry.entity_type.value,
                        entry.entity_id,
                        entry.event_type,
                        entry.source_version,
                        in_ts_norm,
                        entry.payload_hash,
                        entry.id,
                        _format_utc(_parse_utc(now_utc)),
                    ),
                )
                conn.commit()
                return True, "ADVANCE"

            last_ver = cur["last_source_version"]
            last_ts = cur["last_occurred_at"]
            last_hash = cur["last_payload_hash"]
            last_ev_id = cur["last_event_id"]

            if last_ev_id == entry.id:
                conn.rollback()
                return True, "ADVANCE"

            if entry.source_version is not None and last_ver is not None:
                lver = int(last_ver)
                if entry.source_version < lver:
                    conn.rollback()
                    return False, "STALE"
                if entry.source_version == lver:
                    if entry.payload_hash != last_hash:
                        conn.rollback()
                        return False, "VERSION_CONFLICT"
                    conn.rollback()
                    return False, "STALE"
            elif in_ts_norm is not None and last_ts is not None:
                if _parse_utc(in_ts_norm) < _parse_utc(last_ts):
                    conn.rollback()
                    return False, "STALE"

            conn.execute(
                """
                UPDATE event_entity_cursors
                SET last_source_version = ?, last_occurred_at = ?,
                    last_payload_hash = ?, last_event_id = ?, updated_at = ?
                WHERE namespace_key = ?
                """,
                (
                    entry.source_version if entry.source_version is not None else last_ver,
                    in_ts_norm if in_ts_norm is not None else last_ts,
                    entry.payload_hash,
                    entry.id,
                    _format_utc(_parse_utc(now_utc)),
                    ns,
                ),
            )
            conn.commit()
            return True, "ADVANCE"
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def list_due_outbox_for_consumer(
        self,
        consumer_name: str,
        *,
        event_types: Tuple[str, ...],
        now_utc: str,
        limit: int = 100,
    ) -> List[EventOutboxEntry]:
        if not event_types:
            return []
        now_norm = _format_utc(_parse_utc(now_utc))
        placeholders = ", ".join("?" for _ in event_types)
        conn = self._connect()
        try:
            rows = conn.execute(
                f"""
                SELECT e.*
                FROM event_outbox e
                LEFT JOIN event_outbox_consumers c
                  ON c.outbox_id = e.id AND c.consumer_name = ?
                WHERE e.event_type IN ({placeholders})
                  AND (
                    c.outbox_id IS NULL
                    OR (c.state IN ('PENDING', 'FAILED') AND COALESCE(c.next_attempt_at, '') <= ?)
                  )
                ORDER BY COALESCE(c.attempts, 0) ASC, e.created_at ASC, e.rowid ASC
                LIMIT ?
                """,
                [consumer_name, *event_types, now_norm, limit],
            ).fetchall()
            return [self._row_to_outbox(r) for r in rows]
        finally:
            self._finish_conn(conn)

    async def mark_outbox_consumer_processed(
        self,
        outbox_id: str,
        *,
        consumer_name: str,
        processed_at: str,
    ) -> None:
        ts_norm = _format_utc(_parse_utc(processed_at))
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            conn.execute(
                """
                INSERT INTO event_outbox_consumers (
                    outbox_id, consumer_name, state, attempts, max_attempts,
                    next_attempt_at, last_error, updated_at, processed_at
                ) VALUES (?, ?, 'PROCESSED', 0, 5, NULL, NULL, ?, ?)
                ON CONFLICT(outbox_id, consumer_name) DO UPDATE SET
                    state = 'PROCESSED',
                    next_attempt_at = NULL,
                    last_error = NULL,
                    updated_at = excluded.updated_at,
                    processed_at = excluded.processed_at
                """,
                (outbox_id, consumer_name, ts_norm, ts_norm),
            )
            conn.commit()
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def record_outbox_consumer_failure(
        self,
        outbox_id: str,
        *,
        consumer_name: str,
        now_utc: str,
        next_attempt_at: str,
        last_error: str,
        max_attempts: int = 5,
    ) -> str:
        now_norm = _format_utc(_parse_utc(now_utc))
        next_norm = _format_utc(_parse_utc(next_attempt_at))
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            existing = conn.execute(
                "SELECT attempts FROM event_outbox_consumers WHERE outbox_id = ? AND consumer_name = ?",
                (outbox_id, consumer_name),
            ).fetchone()
            attempts = (int(existing["attempts"]) if existing is not None else 0) + 1
            new_state = "DEAD_LETTER" if attempts >= max_attempts else "FAILED"
            conn.execute(
                """
                INSERT INTO event_outbox_consumers (
                    outbox_id, consumer_name, state, attempts, max_attempts,
                    next_attempt_at, last_error, updated_at, processed_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL)
                ON CONFLICT(outbox_id, consumer_name) DO UPDATE SET
                    state = excluded.state,
                    attempts = excluded.attempts,
                    max_attempts = excluded.max_attempts,
                    next_attempt_at = excluded.next_attempt_at,
                    last_error = excluded.last_error,
                    updated_at = excluded.updated_at
                """,
                (
                    outbox_id,
                    consumer_name,
                    new_state,
                    attempts,
                    max_attempts,
                    None if new_state == "DEAD_LETTER" else next_norm,
                    last_error[:400],
                    now_norm,
                ),
            )
            conn.commit()
            return new_state
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def get_automation_effect(self, effect_key: str) -> Optional[Dict[str, Any]]:
        conn = self._connect()
        try:
            r = conn.execute(
                "SELECT * FROM automation_effect_ledger WHERE effect_key = ?",
                (effect_key,),
            ).fetchone()
            if r is None:
                return None
            return {
                "effect_key": r["effect_key"],
                "event_id": r["event_id"],
                "rule_id": r["rule_id"],
                "action_index": int(r["action_index"]),
                "action_type": r["action_type"],
                "target_entity_id": r["target_entity_id"],
                "status": r["status"],
                "result": dict(json.loads(r["result_json"])),
                "created_at": r["created_at"],
            }
        finally:
            self._finish_conn(conn)

    async def record_automation_effect(
        self,
        *,
        effect_key: str,
        event_id: str,
        rule_id: Optional[str],
        action_index: int,
        action_type: str,
        target_entity_id: Optional[str],
        status: str,
        result: Dict[str, Any],
        created_at: str,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> bool:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            assert_lease_fence_tx(conn, lease_guard)
            existing = conn.execute(
                "SELECT 1 FROM automation_effect_ledger WHERE effect_key = ?",
                (effect_key,),
            ).fetchone()
            if existing is not None:
                conn.rollback()
                return False
            conn.execute(
                """
                INSERT INTO automation_effect_ledger (
                    effect_key, event_id, rule_id, action_index, action_type,
                    target_entity_id, status, result_json, created_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    effect_key,
                    event_id,
                    rule_id,
                    action_index,
                    action_type,
                    target_entity_id,
                    status,
                    json.dumps(result, sort_keys=True, allow_nan=False),
                    created_at,
                ),
            )
            conn.commit()
            return True
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def create_automation_rule(
        self, rule: AutomationRule, *, audit_entry: AuditLogEntry
    ) -> AutomationRule:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            try:
                conn.execute(
                    """
                    INSERT INTO automation_rules (
                        id, code, version, name, event_type, conditions_json,
                        actions_json, cooldown_seconds, max_executions_per_ticket,
                        status, active, kill_switch, row_version, created_by,
                        published_by, published_at, created_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        rule.id,
                        rule.code,
                        rule.version,
                        rule.name,
                        rule.event_type,
                        json.dumps(rule.conditions, sort_keys=True),
                        json.dumps(list(rule.actions), sort_keys=True),
                        rule.cooldown_seconds,
                        rule.max_executions_per_ticket,
                        rule.status.value,
                        1 if rule.active else 0,
                        1 if rule.kill_switch else 0,
                        rule.row_version,
                        rule.created_by,
                        rule.published_by,
                        rule.published_at,
                        rule.created_at,
                    ),
                )
            except sqlite3.IntegrityError as exc:
                conn.rollback()
                raise ValidationError("Duplicate automation rule code/version") from exc
            _write_audit_tx(conn, audit_entry)
            conn.commit()
            return rule
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def update_automation_rule(
        self,
        rule: AutomationRule,
        *,
        expected_row_version: int,
        audit_entry: AuditLogEntry,
    ) -> AutomationRule:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            existing = conn.execute(
                "SELECT row_version FROM automation_rules WHERE id = ?", (rule.id,)
            ).fetchone()
            if existing is None:
                conn.rollback()
                raise EntityNotFoundError("Automation rule not found: " + rule.id)
            if int(existing["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Automation rule row_version conflict")
            cur = conn.execute(
                """
                UPDATE automation_rules
                SET name = ?, event_type = ?, conditions_json = ?, actions_json = ?,
                    cooldown_seconds = ?, max_executions_per_ticket = ?,
                    status = ?, active = ?, kill_switch = ?,
                    row_version = row_version + 1, published_by = ?, published_at = ?
                WHERE id = ? AND row_version = ?
                """,
                (
                    rule.name,
                    rule.event_type,
                    json.dumps(rule.conditions, sort_keys=True),
                    json.dumps(list(rule.actions), sort_keys=True),
                    rule.cooldown_seconds,
                    rule.max_executions_per_ticket,
                    rule.status.value,
                    1 if rule.active else 0,
                    1 if rule.kill_switch else 0,
                    rule.published_by,
                    rule.published_at,
                    rule.id,
                    expected_row_version,
                ),
            )
            if cur.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent automation rule update conflict")
            _write_audit_tx(conn, audit_entry)
            row = conn.execute("SELECT * FROM automation_rules WHERE id = ?", (rule.id,)).fetchone()
            conn.commit()
            assert row is not None
            return self._row_to_rule(row)
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def get_automation_rule(self, rule_id: str) -> Optional[AutomationRule]:
        conn = self._connect()
        try:
            r = conn.execute("SELECT * FROM automation_rules WHERE id = ?", (rule_id,)).fetchone()
            return self._row_to_rule(r) if r is not None else None
        finally:
            self._finish_conn(conn)

    async def get_automation_rule_by_code(
        self, code: str, *, version: Optional[int] = None
    ) -> Optional[AutomationRule]:
        conn = self._connect()
        try:
            if version is not None:
                r = conn.execute(
                    "SELECT * FROM automation_rules WHERE code = ? AND version = ?",
                    (code, version),
                ).fetchone()
            else:
                r = conn.execute(
                    "SELECT * FROM automation_rules WHERE code = ? ORDER BY version DESC LIMIT 1",
                    (code,),
                ).fetchone()
            return self._row_to_rule(r) if r is not None else None
        finally:
            self._finish_conn(conn)

    async def list_automation_rules(
        self,
        *,
        status: Optional[AutomationRuleStatus] = None,
        event_type: Optional[str] = None,
        active_only: bool = False,
    ) -> List[AutomationRule]:
        conn = self._connect()
        try:
            clauses: List[str] = []
            params: List[Any] = []
            if status is not None:
                clauses.append("status = ?")
                params.append(status.value)
            if event_type is not None:
                clauses.append("event_type = ?")
                params.append(event_type)
            if active_only:
                clauses.append("active = 1 AND kill_switch = 0")
            sql = "SELECT * FROM automation_rules"
            if clauses:
                sql += " WHERE " + " AND ".join(clauses)
            sql += " ORDER BY code ASC, version DESC"
            return [self._row_to_rule(r) for r in conn.execute(sql, params).fetchall()]
        finally:
            self._finish_conn(conn)

    async def get_global_control(self) -> AutomationGlobalControl:
        conn = self._connect()
        try:
            r = conn.execute("SELECT * FROM automation_controls WHERE id = 'global'").fetchone()
            if r is None:
                return AutomationGlobalControl()
            return AutomationGlobalControl(
                global_kill_switch=bool(r["global_kill_switch"]),
                updated_by=r["updated_by"],
                updated_at=r["updated_at"],
                reason=r["reason"],
            )
        finally:
            self._finish_conn(conn)

    async def set_global_control(
        self, control: AutomationGlobalControl, *, audit_entry: AuditLogEntry
    ) -> AutomationGlobalControl:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            conn.execute(
                """
                INSERT INTO automation_controls (id, global_kill_switch, updated_by, updated_at, reason)
                VALUES ('global', ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    global_kill_switch = excluded.global_kill_switch,
                    updated_by = excluded.updated_by,
                    updated_at = excluded.updated_at,
                    reason = excluded.reason
                """,
                (
                    1 if control.global_kill_switch else 0,
                    control.updated_by,
                    control.updated_at,
                    control.reason,
                ),
            )
            _write_audit_tx(conn, audit_entry)
            conn.commit()
            return control
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def record_automation_run(
        self,
        run: AutomationRun,
        *,
        audit_entry: Optional[AuditLogEntry] = None,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Tuple[AutomationRun, bool]:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            assert_lease_fence_tx(conn, lease_guard)
            existing = conn.execute(
                """
                SELECT * FROM automation_runs
                WHERE rule_id = ? AND event_id = ? AND COALESCE(ticket_id, '') = COALESCE(?, '')
                """,
                (run.rule_id, run.event_id, run.ticket_id),
            ).fetchone()
            if existing is not None:
                conn.rollback()
                return self._row_to_run(existing), False
            conn.execute(
                """
                INSERT INTO automation_runs (
                    id, rule_id, event_id, ticket_id, state, result_json, executed_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    run.id,
                    run.rule_id,
                    run.event_id,
                    run.ticket_id,
                    run.state.value,
                    json.dumps(run.result, sort_keys=True),
                    run.executed_at,
                ),
            )
            if audit_entry is not None:
                _write_audit_tx(conn, audit_entry)
            conn.commit()
            return run, True
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def list_automation_runs(
        self,
        *,
        rule_id: Optional[str] = None,
        ticket_id: Optional[str] = None,
        state: Optional[AutomationRunState] = None,
        limit: int = 100,
    ) -> List[AutomationRun]:
        conn = self._connect()
        try:
            clauses: List[str] = []
            params: List[Any] = []
            if rule_id is not None:
                clauses.append("rule_id = ?")
                params.append(rule_id)
            if ticket_id is not None:
                clauses.append("ticket_id = ?")
                params.append(ticket_id)
            if state is not None:
                clauses.append("state = ?")
                params.append(state.value)
            sql = "SELECT * FROM automation_runs"
            if clauses:
                sql += " WHERE " + " AND ".join(clauses)
            sql += " ORDER BY executed_at DESC, rowid DESC LIMIT ?"
            params.append(limit)
            return [self._row_to_run(r) for r in conn.execute(sql, params).fetchall()]
        finally:
            self._finish_conn(conn)

    async def count_rule_executions_for_ticket(self, rule_id: str, ticket_id: str) -> int:
        conn = self._connect()
        try:
            r = conn.execute(
                """
                SELECT COUNT(*) AS cnt FROM automation_runs
                WHERE rule_id = ? AND ticket_id = ? AND state = 'EXECUTED'
                """,
                (rule_id, ticket_id),
            ).fetchone()
            return int(r["cnt"]) if r is not None else 0
        finally:
            self._finish_conn(conn)

    async def get_last_rule_execution_for_ticket(
        self, rule_id: str, ticket_id: str
    ) -> Optional[AutomationRun]:
        conn = self._connect()
        try:
            r = conn.execute(
                """
                SELECT * FROM automation_runs
                WHERE rule_id = ? AND ticket_id = ? AND state = 'EXECUTED'
                ORDER BY executed_at DESC, rowid DESC LIMIT 1
                """,
                (rule_id, ticket_id),
            ).fetchone()
            return self._row_to_run(r) if r is not None else None
        finally:
            self._finish_conn(conn)

    async def enqueue_job(self, job: SupportJob) -> Tuple[SupportJob, bool]:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            saved, created = self._insert_job_tx(conn, job)
            conn.commit()
            return saved, created
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def claim_due_jobs(
        self,
        *,
        worker_id: str,
        now_utc: str,
        lease_ttl_seconds: int = 60,
        limit: int = 50,
        kinds: Optional[Tuple[str, ...]] = None,
    ) -> List[SupportJob]:
        conn = self._connect()
        try:
            now_norm = _format_utc(_parse_utc(now_utc))
            lease_until = _format_utc(
                _parse_utc(now_utc) + timedelta(seconds=lease_ttl_seconds)
            )
            conn.execute("BEGIN IMMEDIATE")
            clauses = [
                "((state = 'PENDING' AND run_at <= ?) OR (state = 'LEASED' AND lease_until < ?))"
            ]
            params: List[Any] = [now_norm, now_norm]
            if kinds:
                placeholders = ", ".join("?" for _ in kinds)
                clauses.append(f"kind IN ({placeholders})")
                params.extend(kinds)
            sql = (
                "SELECT * FROM jobs WHERE "
                + " AND ".join(clauses)
                + " ORDER BY run_at ASC, rowid ASC LIMIT ?"
            )
            params.append(limit)
            due = conn.execute(sql, params).fetchall()
            claimed: List[SupportJob] = []
            for row in due:
                cur = conn.execute(
                    """
                    UPDATE jobs
                    SET state = 'LEASED', lease_until = ?, lease_owner = ?,
                        fencing_token = fencing_token + 1, updated_at = ?
                    WHERE id = ? AND fencing_token = ?
                    """,
                    (lease_until, worker_id, now_utc, row["id"], int(row["fencing_token"])),
                )
                if cur.rowcount == 1:
                    upd = conn.execute(
                        "SELECT * FROM jobs WHERE id = ?", (row["id"],)
                    ).fetchone()
                    if upd is not None:
                        claimed.append(self._row_to_job(upd))
            conn.commit()
            return claimed
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def get_job(self, job_id: str) -> Optional[SupportJob]:
        conn = self._connect()
        try:
            r = conn.execute("SELECT * FROM jobs WHERE id = ?", (job_id,)).fetchone()
            return self._row_to_job(r) if r is not None else None
        finally:
            self._finish_conn(conn)

    async def complete_leased_job(
        self,
        job_id: str,
        *,
        fencing_token: int,
        now_utc: str,
    ) -> SupportJob:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                """
                UPDATE jobs
                SET state = 'COMPLETED', lease_until = NULL, lease_owner = NULL, updated_at = ?
                WHERE id = ? AND state = 'LEASED' AND fencing_token = ?
                """,
                (now_utc, job_id, fencing_token),
            )
            if cur.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError(
                    f"Stale worker fencing_token={fencing_token} or expired lease rejected for job {job_id}"
                )
            r = conn.execute("SELECT * FROM jobs WHERE id = ?", (job_id,)).fetchone()
            conn.commit()
            assert r is not None
            return self._row_to_job(r)
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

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
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            existing = conn.execute(
                "SELECT * FROM jobs WHERE id = ? AND state = 'LEASED' AND fencing_token = ?",
                (job_id, fencing_token),
            ).fetchone()
            if existing is None:
                conn.rollback()
                raise ConcurrencyConflictError(
                    f"Stale fencing_token={fencing_token} rejected on fail/dead-letter for job {job_id}"
                )
            new_attempts = int(existing["attempts"]) + 1
            max_att = int(existing["max_attempts"])
            clean_err = sanitized_error[:500]
            dlq_row: Optional[DeadLetterJob] = None

            if new_attempts >= max_att:
                cur = conn.execute(
                    """
                    UPDATE jobs
                    SET state = 'DEAD_LETTER', attempts = ?, lease_until = NULL,
                        lease_owner = NULL, last_error_code = ?, updated_at = ?
                    WHERE id = ? AND state = 'LEASED' AND fencing_token = ?
                    """,
                    (new_attempts, failure_code, now_utc, job_id, fencing_token),
                )
                if cur.rowcount != 1:
                    conn.rollback()
                    raise ConcurrencyConflictError("Concurrent lease change during dead-letter")
                raw_payload = dict(json.loads(existing["payload_json"]))
                safe_payload = redact_diff(raw_payload)
                dlq_id = "dlq_" + uuid.uuid4().hex[:12]
                conn.execute(
                    """
                    INSERT INTO dead_letter_jobs (
                        id, job_id, kind, original_dedupe_key, failure_code,
                        sanitized_error, payload_json, failed_at, replayed_at, replayed_by
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL)
                    """,
                    (
                        dlq_id,
                        job_id,
                        existing["kind"],
                        existing["dedupe_key"],
                        failure_code,
                        clean_err,
                        json.dumps(safe_payload, sort_keys=True),
                        now_utc,
                    ),
                )
                dlq_row = DeadLetterJob(
                    id=dlq_id,
                    job_id=job_id,
                    kind=existing["kind"],
                    original_dedupe_key=existing["dedupe_key"],
                    failure_code=failure_code,
                    sanitized_error=clean_err,
                    payload=safe_payload,
                    failed_at=now_utc,
                )
                if audit_entry is not None:
                    _write_audit_tx(conn, audit_entry)
                if dlq_outbox_payload is not None:
                    _write_outbox_tx(
                        conn,
                        outbox_id=str(dlq_outbox_payload.get("id") or uuid.uuid4()),
                        event_type="JOB_DEAD_LETTERED",
                        aggregate_type="JOB",
                        aggregate_id=job_id,
                        payload=dlq_outbox_payload,
                        created_at=now_utc,
                    )
            else:
                now_norm = _format_utc(_parse_utc(now_utc))
                next_norm = _format_utc(_parse_utc(next_run_at))
                cur = conn.execute(
                    """
                    UPDATE jobs
                    SET state = 'PENDING', attempts = ?, run_at = ?,
                        lease_until = NULL, lease_owner = NULL,
                        last_error_code = ?, updated_at = ?
                    WHERE id = ? AND state = 'LEASED' AND fencing_token = ?
                    """,
                    (new_attempts, next_norm, failure_code, now_norm, job_id, fencing_token),
                )
                if cur.rowcount != 1:
                    conn.rollback()
                    raise ConcurrencyConflictError("Concurrent lease change during backoff schedule")
            upd = conn.execute("SELECT * FROM jobs WHERE id = ?", (job_id,)).fetchone()
            conn.commit()
            assert upd is not None
            return self._row_to_job(upd), dlq_row
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def list_dead_letter_jobs(self, *, limit: int = 100) -> List[DeadLetterJob]:
        conn = self._connect()
        try:
            rows = conn.execute(
                "SELECT * FROM dead_letter_jobs ORDER BY failed_at DESC, rowid DESC LIMIT ?",
                (limit,),
            ).fetchall()
            return [self._row_to_dlq(r) for r in rows]
        finally:
            self._finish_conn(conn)

    async def get_dead_letter_job(self, dlq_id: str) -> Optional[DeadLetterJob]:
        conn = self._connect()
        try:
            r = conn.execute("SELECT * FROM dead_letter_jobs WHERE id = ?", (dlq_id,)).fetchone()
            return self._row_to_dlq(r) if r is not None else None
        finally:
            self._finish_conn(conn)

    async def replay_dead_letter_job(
        self,
        dlq_id: str,
        *,
        actor_id: str,
        now_utc: str,
        audit_entry: AuditLogEntry,
    ) -> SupportJob:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            dlq = conn.execute(
                "SELECT * FROM dead_letter_jobs WHERE id = ?", (dlq_id,)
            ).fetchone()
            if dlq is None:
                conn.rollback()
                raise EntityNotFoundError("Dead-letter job not found: " + dlq_id)
            job = conn.execute("SELECT * FROM jobs WHERE id = ?", (dlq["job_id"],)).fetchone()
            if job is None:
                conn.rollback()
                raise EntityNotFoundError("Backing job not found for DLQ entry")
            if job["state"] != JobState.DEAD_LETTER.value:
                conn.rollback()
                raise PolicyViolationError(
                    f"DLQ job cannot be replayed while backing job is in state '{job['state']}'"
                )
            now_norm = _format_utc(_parse_utc(now_utc))
            conn.execute(
                """
                UPDATE jobs
                SET state = 'PENDING', attempts = 0, run_at = ?,
                    lease_until = NULL, lease_owner = NULL,
                    last_error_code = NULL, updated_at = ?
                WHERE id = ?
                """,
                (now_norm, now_norm, job["id"]),
            )
            conn.execute(
                "UPDATE dead_letter_jobs SET replayed_at = ?, replayed_by = ? WHERE id = ?",
                (now_norm, actor_id, dlq_id),
            )
            _write_audit_tx(conn, audit_entry)
            upd = conn.execute("SELECT * FROM jobs WHERE id = ?", (job["id"],)).fetchone()
            conn.commit()
            assert upd is not None
            return self._row_to_job(upd)
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def get_health_counts(self) -> Dict[str, int]:
        conn = self._connect()
        try:
            inbox_pending = conn.execute(
                "SELECT COUNT(*) AS c FROM event_inbox WHERE state = 'PENDING'"
            ).fetchone()["c"]
            jobs_pending = conn.execute(
                "SELECT COUNT(*) AS c FROM jobs WHERE state = 'PENDING'"
            ).fetchone()["c"]
            jobs_leased = conn.execute(
                "SELECT COUNT(*) AS c FROM jobs WHERE state = 'LEASED'"
            ).fetchone()["c"]
            dlq_open = conn.execute(
                "SELECT COUNT(*) AS c FROM jobs WHERE state = 'DEAD_LETTER'"
            ).fetchone()["c"]
            outbox_unpub = conn.execute(
                "SELECT COUNT(*) AS c FROM event_outbox WHERE published_at IS NULL"
            ).fetchone()["c"]
            return {
                "inbox_pending": int(inbox_pending),
                "jobs_pending": int(jobs_pending),
                "jobs_leased": int(jobs_leased),
                "jobs_dead_letter": int(dlq_open),
                "outbox_unpublished": int(outbox_unpub),
            }
        finally:
            self._finish_conn(conn)
