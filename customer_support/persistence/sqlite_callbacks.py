"""SQLite Reference Repository for Human Support Channels & Callback Requests (3 physical tables, Python 3.9)."""
from datetime import datetime, timezone
import json
import sqlite3
from typing import Any, Dict, List, Optional, Tuple, Union

from customer_support.domain.enums import (
    CallbackAttemptOutcome,
    CallbackStatus,
    DomainCategory,
    HumanChannelType,
    Priority,
)
from customer_support.domain.errors import (
    ConcurrencyConflictError,
    EntityNotFoundError,
    IdempotencyConflictError,
)
from customer_support.domain.models import AuditLogEntry
from customer_support.domain.phase4c_callbacks import (
    CallbackHistoryEntry,
    CallbackRequest,
    HumanSupportChannelConfig,
)
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


CALLBACKS_SQLITE_SCHEMA = """
CREATE TABLE IF NOT EXISTS human_support_channel_configs (
    channel_type TEXT PRIMARY KEY,
    enabled INTEGER NOT NULL,
    operating_timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
    operating_hours_json TEXT NOT NULL DEFAULT '{}',
    holidays_json TEXT NOT NULL DEFAULT '[]',
    sla_target_seconds INTEGER NOT NULL DEFAULT 1800,
    max_attempts INTEGER NOT NULL DEFAULT 3,
    row_version INTEGER NOT NULL DEFAULT 1,
    updated_by TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS callback_requests (
    id TEXT PRIMARY KEY,
    callback_number TEXT NOT NULL UNIQUE,
    customer_id TEXT NOT NULL,
    session_epoch TEXT NOT NULL,
    contact_ref TEXT NOT NULL,
    contact_masked TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'REQUESTED',
    ticket_id TEXT REFERENCES tickets(id),
    chat_session_id TEXT REFERENCES chat_sessions(id),
    domain_category TEXT NOT NULL DEFAULT 'GENERAL',
    priority TEXT NOT NULL DEFAULT 'P2',
    is_safety_urgent INTEGER NOT NULL DEFAULT 0,
    preferred_window_start TEXT,
    preferred_window_end TEXT,
    customer_timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
    issue_summary TEXT,
    explicit_consent_confirmed INTEGER NOT NULL DEFAULT 1,
    assigned_queue_id TEXT,
    assigned_agent_id TEXT,
    attempt_count INTEGER NOT NULL DEFAULT 0,
    last_attempt_outcome TEXT,
    sla_due_at TEXT,
    idempotency_key TEXT NOT NULL,
    payload_hash TEXT NOT NULL,
    row_version INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    completed_at TEXT,
    cancelled_at TEXT,
    cancel_reason TEXT,
    UNIQUE (customer_id, idempotency_key)
);

CREATE INDEX IF NOT EXISTS idx_callback_requests_cust_status
    ON callback_requests (customer_id, status, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_callback_requests_agent_status
    ON callback_requests (assigned_agent_id, status, created_at DESC);

CREATE UNIQUE INDEX IF NOT EXISTS uq_active_callback_per_ticket
    ON callback_requests (ticket_id)
    WHERE ticket_id IS NOT NULL AND status NOT IN ('COMPLETED', 'CANCELLED');

CREATE UNIQUE INDEX IF NOT EXISTS uq_active_callback_per_chat
    ON callback_requests (chat_session_id)
    WHERE chat_session_id IS NOT NULL AND status NOT IN ('COMPLETED', 'CANCELLED');

CREATE TABLE IF NOT EXISTS callback_events (
    id TEXT PRIMARY KEY,
    callback_id TEXT NOT NULL REFERENCES callback_requests(id),
    event_type TEXT NOT NULL,
    actor_id TEXT,
    actor_role TEXT NOT NULL,
    from_status TEXT,
    to_status TEXT NOT NULL,
    attempt_number INTEGER,
    attempt_outcome TEXT,
    preferred_window_start TEXT,
    preferred_window_end TEXT,
    notes_sanitized TEXT,
    occurred_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_callback_events_cb_time
    ON callback_events (callback_id, occurred_at ASC);

CREATE TRIGGER IF NOT EXISTS trg_callback_events_no_update
    BEFORE UPDATE ON callback_events
BEGIN
    SELECT RAISE(ABORT, 'callback_events is append-only');
END;

CREATE TRIGGER IF NOT EXISTS trg_callback_events_no_delete
    BEFORE DELETE ON callback_events
BEGIN
    SELECT RAISE(ABORT, 'callback_events cannot be deleted');
END;
"""

_DEFAULT_HOURS_JSON = json.dumps(
    {
        "mon": [["09:00", "20:00"]],
        "tue": [["09:00", "20:00"]],
        "wed": [["09:00", "20:00"]],
        "thu": [["09:00", "20:00"]],
        "fri": [["09:00", "20:00"]],
        "sat": [["09:00", "18:00"]],
        "sun": [],
    },
    sort_keys=True,
)


class SQLiteCallbackRepository:
    """Atomic SQLite reference persistence for Human Support Channels & Callbacks."""

    is_test_only = True

    def __init__(self, core_repo: SQLiteReferenceTicketRepository) -> None:
        self._core = core_repo
        now = datetime.now(timezone.utc).isoformat()
        with self._core._connect() as conn:
            conn.executescript(CALLBACKS_SQLITE_SCHEMA)
            conn.execute(
                """
                INSERT OR IGNORE INTO human_support_channel_configs (
                    channel_type, enabled, operating_timezone, operating_hours_json,
                    holidays_json, sla_target_seconds, max_attempts, row_version,
                    updated_by, updated_at
                ) VALUES ('CALLBACK_REQUEST', 1, 'Asia/Kolkata', ?, '[]', 1800, 3, 1, 'LAUNCH_DEFAULT', ?)
                """,
                (_DEFAULT_HOURS_JSON, now),
            )
            conn.execute(
                """
                INSERT OR IGNORE INTO human_support_channel_configs (
                    channel_type, enabled, operating_timezone, operating_hours_json,
                    holidays_json, sla_target_seconds, max_attempts, row_version,
                    updated_by, updated_at
                ) VALUES ('LIVE_AGENT_CHAT', 0, 'Asia/Kolkata', ?, '[]', 300, 1, 1, 'LAUNCH_DEFAULT', ?)
                """,
                (_DEFAULT_HOURS_JSON, now),
            )
            conn.commit()

    def _connect(self) -> sqlite3.Connection:
        return self._core._connect()

    @staticmethod
    def _insert_audit(conn: sqlite3.Connection, audit_entry: Union[AuditLogEntry, Dict[str, Any]]) -> None:
        if isinstance(audit_entry, dict):
            vals = (
                audit_entry["id"],
                audit_entry.get("actor_id"),
                audit_entry["actor_type"],
                audit_entry["actor_role"],
                audit_entry["action"],
                audit_entry["entity_type"],
                audit_entry["entity_id"],
                audit_entry.get("ticket_id"),
                audit_entry.get("partner_id"),
                audit_entry["correlation_id"],
                json.dumps(audit_entry.get("diff", {}), sort_keys=True, allow_nan=False),
                audit_entry["occurred_at"],
            )
        else:
            vals = (
                audit_entry.id,
                audit_entry.actor_id,
                audit_entry.actor_type,
                audit_entry.actor_role,
                audit_entry.action,
                audit_entry.entity_type,
                audit_entry.entity_id,
                audit_entry.ticket_id,
                audit_entry.partner_id,
                audit_entry.correlation_id,
                json.dumps(audit_entry.diff, sort_keys=True, allow_nan=False),
                audit_entry.occurred_at,
            )
        conn.execute(
            """
            INSERT INTO audit_log (
                id, actor_id, actor_type, actor_role, action,
                entity_type, entity_id, ticket_id, partner_id,
                correlation_id, diff_json, occurred_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            vals,
        )

    @staticmethod
    def _insert_outbox(conn: sqlite3.Connection, outbox_entry: Dict[str, Any]) -> None:
        conn.execute(
            """
            INSERT OR IGNORE INTO event_outbox (
                id, aggregate_type, aggregate_id, event_type,
                dedupe_key, correlation_id, payload_json, created_at, published_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL)
            """,
            (
                outbox_entry["id"],
                outbox_entry["aggregate_type"],
                outbox_entry["aggregate_id"],
                outbox_entry["event_type"],
                outbox_entry["dedupe_key"],
                outbox_entry["correlation_id"],
                json.dumps(outbox_entry.get("payload", {}), sort_keys=True, allow_nan=False),
                outbox_entry["created_at"],
            ),
        )

    @staticmethod
    def _row_to_cfg(r: sqlite3.Row) -> HumanSupportChannelConfig:
        return HumanSupportChannelConfig(
            channel_type=HumanChannelType(r["channel_type"]),
            enabled=bool(r["enabled"]),
            operating_timezone=r["operating_timezone"],
            operating_hours=json.loads(r["operating_hours_json"]),
            holidays=tuple(json.loads(r["holidays_json"] or "[]")),
            sla_target_seconds=int(r["sla_target_seconds"]),
            max_attempts=int(r["max_attempts"]),
            row_version=int(r["row_version"]),
            updated_by=r["updated_by"],
            updated_at=r["updated_at"],
        )

    @staticmethod
    def _row_to_cb(r: sqlite3.Row) -> CallbackRequest:
        return CallbackRequest(
            id=r["id"],
            callback_number=r["callback_number"],
            customer_id=r["customer_id"],
            session_epoch=r["session_epoch"],
            contact_ref=r["contact_ref"],
            contact_masked=r["contact_masked"],
            status=CallbackStatus(r["status"]),
            ticket_id=r["ticket_id"],
            chat_session_id=r["chat_session_id"],
            domain_category=DomainCategory(r["domain_category"]),
            priority=Priority(r["priority"]),
            is_safety_urgent=bool(r["is_safety_urgent"]),
            preferred_window_start=r["preferred_window_start"],
            preferred_window_end=r["preferred_window_end"],
            customer_timezone=r["customer_timezone"],
            issue_summary=r["issue_summary"],
            explicit_consent_confirmed=bool(r["explicit_consent_confirmed"]),
            assigned_queue_id=r["assigned_queue_id"],
            assigned_agent_id=r["assigned_agent_id"],
            attempt_count=int(r["attempt_count"]),
            last_attempt_outcome=r["last_attempt_outcome"],
            sla_due_at=r["sla_due_at"],
            idempotency_key=r["idempotency_key"],
            payload_hash=r["payload_hash"],
            row_version=int(r["row_version"]),
            created_at=r["created_at"],
            updated_at=r["updated_at"],
            completed_at=r["completed_at"],
            cancelled_at=r["cancelled_at"],
            cancel_reason=r["cancel_reason"],
        )

    @staticmethod
    def _row_to_hist(r: sqlite3.Row) -> CallbackHistoryEntry:
        return CallbackHistoryEntry(
            id=r["id"],
            callback_id=r["callback_id"],
            event_type=r["event_type"],
            actor_id=r["actor_id"],
            actor_role=r["actor_role"],
            from_status=r["from_status"],
            to_status=r["to_status"],
            attempt_number=int(r["attempt_number"]) if r["attempt_number"] is not None else None,
            attempt_outcome=CallbackAttemptOutcome(r["attempt_outcome"]) if r["attempt_outcome"] else None,
            preferred_window_start=r["preferred_window_start"],
            preferred_window_end=r["preferred_window_end"],
            notes_sanitized=r["notes_sanitized"],
            occurred_at=r["occurred_at"],
        )

    async def list_channel_configs(self) -> List[HumanSupportChannelConfig]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT * FROM human_support_channel_configs ORDER BY channel_type ASC"
            ).fetchall()
            return [self._row_to_cfg(r) for r in rows]

    async def get_channel_config(self, channel_type: str) -> Optional[HumanSupportChannelConfig]:
        with self._connect() as conn:
            row = conn.execute(
                "SELECT * FROM human_support_channel_configs WHERE channel_type = ?",
                (channel_type,),
            ).fetchone()
            return self._row_to_cfg(row) if row is not None else None

    async def upsert_channel_config(
        self,
        cfg: HumanSupportChannelConfig,
        *,
        expected_row_version: Optional[int] = None,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> HumanSupportChannelConfig:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                "SELECT * FROM human_support_channel_configs WHERE channel_type = ?",
                (cfg.channel_type.value,),
            ).fetchone()
            if cur is None:
                conn.execute(
                    """
                    INSERT INTO human_support_channel_configs (
                        channel_type, enabled, operating_timezone, operating_hours_json,
                        holidays_json, sla_target_seconds, max_attempts, row_version,
                        updated_by, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        cfg.channel_type.value,
                        1 if cfg.enabled else 0,
                        cfg.operating_timezone,
                        json.dumps(cfg.operating_hours, sort_keys=True),
                        json.dumps(list(cfg.holidays)),
                        cfg.sla_target_seconds,
                        cfg.max_attempts,
                        1,
                        cfg.updated_by,
                        cfg.updated_at,
                    ),
                )
            else:
                if expected_row_version is not None and int(cur["row_version"]) != expected_row_version:
                    conn.rollback()
                    raise ConcurrencyConflictError("Channel config row_version conflict")
                conn.execute(
                    """
                    UPDATE human_support_channel_configs
                       SET enabled = ?,
                           operating_timezone = ?,
                           operating_hours_json = ?,
                           holidays_json = ?,
                           sla_target_seconds = ?,
                           max_attempts = ?,
                           row_version = row_version + 1,
                           updated_by = ?,
                           updated_at = ?
                     WHERE channel_type = ?
                    """,
                    (
                        1 if cfg.enabled else 0,
                        cfg.operating_timezone,
                        json.dumps(cfg.operating_hours, sort_keys=True),
                        json.dumps(list(cfg.holidays)),
                        cfg.sla_target_seconds,
                        cfg.max_attempts,
                        cfg.updated_by,
                        cfg.updated_at,
                        cfg.channel_type.value,
                    ),
                )
            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM human_support_channel_configs WHERE channel_type = ?",
                (cfg.channel_type.value,),
            ).fetchone()
            assert row is not None
            return self._row_to_cfg(row)

    async def create_or_get_callback(
        self,
        cb: CallbackRequest,
        history_entry: CallbackHistoryEntry,
        *,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_entry: Dict[str, Any],
    ) -> Tuple[CallbackRequest, bool]:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            existing = conn.execute(
                "SELECT * FROM callback_requests WHERE customer_id = ? AND idempotency_key = ?",
                (cb.customer_id, cb.idempotency_key),
            ).fetchone()
            if existing is not None:
                if existing["payload_hash"] != cb.payload_hash:
                    conn.rollback()
                    raise IdempotencyConflictError("idempotency_key reused with modified callback payload")
                conn.rollback()
                return self._row_to_cb(existing), False

            if cb.ticket_id is not None:
                dup_t = conn.execute(
                    """
                    SELECT id FROM callback_requests
                     WHERE ticket_id = ? AND status NOT IN ('COMPLETED', 'CANCELLED')
                    """,
                    (cb.ticket_id,),
                ).fetchone()
                if dup_t is not None:
                    conn.rollback()
                    raise IdempotencyConflictError("An active callback already exists for this ticket")

            if cb.chat_session_id is not None:
                dup_c = conn.execute(
                    """
                    SELECT id FROM callback_requests
                     WHERE chat_session_id = ? AND status NOT IN ('COMPLETED', 'CANCELLED')
                    """,
                    (cb.chat_session_id,),
                ).fetchone()
                if dup_c is not None:
                    conn.rollback()
                    raise IdempotencyConflictError("An active callback already exists for this chat session")

            conn.execute(
                """
                INSERT INTO callback_requests (
                    id, callback_number, customer_id, session_epoch, contact_ref, contact_masked,
                    status, ticket_id, chat_session_id, domain_category, priority, is_safety_urgent,
                    preferred_window_start, preferred_window_end, customer_timezone, issue_summary,
                    explicit_consent_confirmed, assigned_queue_id, assigned_agent_id,
                    attempt_count, last_attempt_outcome, sla_due_at, idempotency_key,
                    payload_hash, row_version, created_at, updated_at, completed_at,
                    cancelled_at, cancel_reason
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    cb.id,
                    cb.callback_number,
                    cb.customer_id,
                    cb.session_epoch,
                    cb.contact_ref,
                    cb.contact_masked,
                    cb.status.value,
                    cb.ticket_id,
                    cb.chat_session_id,
                    cb.domain_category.value,
                    cb.priority.value,
                    1 if cb.is_safety_urgent else 0,
                    cb.preferred_window_start,
                    cb.preferred_window_end,
                    cb.customer_timezone,
                    cb.issue_summary,
                    1 if cb.explicit_consent_confirmed else 0,
                    cb.assigned_queue_id,
                    cb.assigned_agent_id,
                    cb.attempt_count,
                    cb.last_attempt_outcome,
                    cb.sla_due_at,
                    cb.idempotency_key,
                    cb.payload_hash,
                    1,
                    cb.created_at,
                    cb.updated_at,
                    cb.completed_at,
                    cb.cancelled_at,
                    cb.cancel_reason,
                ),
            )
            conn.execute(
                """
                INSERT INTO callback_events (
                    id, callback_id, event_type, actor_id, actor_role, from_status,
                    to_status, attempt_number, attempt_outcome, preferred_window_start,
                    preferred_window_end, notes_sanitized, occurred_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    history_entry.id,
                    history_entry.callback_id,
                    history_entry.event_type,
                    history_entry.actor_id,
                    history_entry.actor_role,
                    history_entry.from_status,
                    history_entry.to_status,
                    history_entry.attempt_number,
                    history_entry.attempt_outcome.value if history_entry.attempt_outcome else None,
                    history_entry.preferred_window_start,
                    history_entry.preferred_window_end,
                    history_entry.notes_sanitized,
                    history_entry.occurred_at,
                ),
            )
            self._insert_audit(conn, audit_entry)
            self._insert_outbox(conn, outbox_entry)
            conn.commit()
            row = conn.execute("SELECT * FROM callback_requests WHERE id = ?", (cb.id,)).fetchone()
            assert row is not None
            return self._row_to_cb(row), True

    async def get_callback(self, callback_id: str) -> Optional[CallbackRequest]:
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM callback_requests WHERE id = ?", (callback_id,)).fetchone()
            return self._row_to_cb(row) if row is not None else None

    async def list_callbacks(
        self,
        *,
        customer_id: Optional[str] = None,
        ticket_id: Optional[str] = None,
        status: Optional[str] = None,
        assigned_agent_id: Optional[str] = None,
        limit: int = 50,
    ) -> List[CallbackRequest]:
        clauses: List[str] = []
        params: List[Any] = []
        if customer_id:
            clauses.append("customer_id = ?")
            params.append(customer_id)
        if ticket_id:
            clauses.append("ticket_id = ?")
            params.append(ticket_id)
        if status:
            clauses.append("status = ?")
            params.append(status)
        if assigned_agent_id:
            clauses.append("assigned_agent_id = ?")
            params.append(assigned_agent_id)
        where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        params.append(min(200, max(1, limit)))
        with self._connect() as conn:
            rows = conn.execute(
                f"SELECT * FROM callback_requests {where} ORDER BY created_at DESC LIMIT ?",
                params,
            ).fetchall()
            return [self._row_to_cb(r) for r in rows]

    async def list_callback_history(self, callback_id: str) -> List[CallbackHistoryEntry]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT * FROM callback_events WHERE callback_id = ? ORDER BY occurred_at ASC, rowid ASC",
                (callback_id,),
            ).fetchall()
            return [self._row_to_hist(r) for r in rows]

    async def update_callback(
        self,
        callback_id: str,
        *,
        expected_row_version: int,
        status: Optional[str] = None,
        assigned_queue_id: Optional[str] = None,
        assigned_agent_id: Optional[str] = None,
        preferred_window_start: Optional[str] = None,
        preferred_window_end: Optional[str] = None,
        customer_timezone: Optional[str] = None,
        increment_attempt: bool = False,
        last_attempt_outcome: Optional[str] = None,
        completed_at: Optional[str] = None,
        cancelled_at: Optional[str] = None,
        cancel_reason: Optional[str] = None,
        updated_at: str = "",
        history_entry: CallbackHistoryEntry,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_entry: Optional[Dict[str, Any]] = None,
    ) -> CallbackRequest:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute("SELECT * FROM callback_requests WHERE id = ?", (callback_id,)).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Callback request not found")
            if int(cur["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Callback request row_version conflict")
            upd = conn.execute(
                """
                UPDATE callback_requests
                   SET status = COALESCE(?, status),
                       assigned_queue_id = COALESCE(?, assigned_queue_id),
                       assigned_agent_id = COALESCE(?, assigned_agent_id),
                       preferred_window_start = COALESCE(?, preferred_window_start),
                       preferred_window_end = COALESCE(?, preferred_window_end),
                       customer_timezone = COALESCE(?, customer_timezone),
                       attempt_count = attempt_count + ?,
                       last_attempt_outcome = COALESCE(?, last_attempt_outcome),
                       completed_at = COALESCE(?, completed_at),
                       cancelled_at = COALESCE(?, cancelled_at),
                       cancel_reason = COALESCE(?, cancel_reason),
                       updated_at = ?,
                       row_version = row_version + 1
                 WHERE id = ? AND row_version = ?
                """,
                (
                    status,
                    assigned_queue_id,
                    assigned_agent_id,
                    preferred_window_start,
                    preferred_window_end,
                    customer_timezone,
                    1 if increment_attempt else 0,
                    last_attempt_outcome,
                    completed_at,
                    cancelled_at,
                    cancel_reason,
                    updated_at,
                    callback_id,
                    expected_row_version,
                ),
            )
            if upd.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent callback request update conflicted")
            conn.execute(
                """
                INSERT INTO callback_events (
                    id, callback_id, event_type, actor_id, actor_role, from_status,
                    to_status, attempt_number, attempt_outcome, preferred_window_start,
                    preferred_window_end, notes_sanitized, occurred_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    history_entry.id,
                    history_entry.callback_id,
                    history_entry.event_type,
                    history_entry.actor_id,
                    history_entry.actor_role,
                    history_entry.from_status,
                    history_entry.to_status,
                    history_entry.attempt_number,
                    history_entry.attempt_outcome.value if history_entry.attempt_outcome else None,
                    history_entry.preferred_window_start,
                    history_entry.preferred_window_end,
                    history_entry.notes_sanitized,
                    history_entry.occurred_at,
                ),
            )
            self._insert_audit(conn, audit_entry)
            if outbox_entry is not None:
                self._insert_outbox(conn, outbox_entry)
            conn.commit()
            row = conn.execute("SELECT * FROM callback_requests WHERE id = ?", (callback_id,)).fetchone()
            assert row is not None
            return self._row_to_cb(row)
