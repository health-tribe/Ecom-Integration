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
    DEFAULT_CALLBACK_WINDOWS,
    CallbackHistoryEntry,
    CallbackRequest,
    HumanSupportChannelConfig,
    default_callback_operating_hours,
)
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


CALLBACKS_SQLITE_SCHEMA = """
CREATE TABLE IF NOT EXISTS human_support_channel_configs (
    channel_type TEXT PRIMARY KEY,
    enabled INTEGER NOT NULL,
    operating_timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
    operating_hours_json TEXT NOT NULL DEFAULT '{}',
    holidays_json TEXT NOT NULL DEFAULT '[]',
    callback_windows_json TEXT NOT NULL DEFAULT '[]',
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
    preferred_slot_id TEXT,
    preferred_slot_code TEXT,
    scheduled_slot_id TEXT,
    scheduled_slot_code TEXT,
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
    source_surface TEXT NOT NULL DEFAULT 'CUSTOMER_CARE',
    assigned_team_id TEXT,
    assignment_reason TEXT,
    next_action TEXT,
    last_call_mode TEXT,
    last_duration_seconds INTEGER,
    last_disposition TEXT,
    enquiry_closed_without_ticket INTEGER NOT NULL DEFAULT 0,
    UNIQUE (customer_id, idempotency_key)
);

CREATE INDEX IF NOT EXISTS idx_callback_requests_cust_status
    ON callback_requests (customer_id, status, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_callback_requests_agent_status
    ON callback_requests (assigned_agent_id, status, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_callback_requests_sla
    ON callback_requests (status, sla_due_at, created_at ASC);

CREATE INDEX IF NOT EXISTS idx_callback_requests_slot
    ON callback_requests (COALESCE(scheduled_slot_id, preferred_slot_id), status);

CREATE INDEX IF NOT EXISTS idx_callback_requests_ticket_created
    ON callback_requests (ticket_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_callback_requests_prio_status
    ON callback_requests (priority, status, created_at ASC);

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
    duration_seconds INTEGER,
    disposition TEXT,
    next_action TEXT,
    call_mode TEXT,
    linked_ticket_id TEXT,
    assigned_queue_id TEXT,
    assigned_agent_id TEXT,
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

_DEFAULT_HOURS_JSON = json.dumps(default_callback_operating_hours(), sort_keys=True)
_DEFAULT_WINDOWS_JSON = json.dumps(list(DEFAULT_CALLBACK_WINDOWS), sort_keys=True)


class SQLiteCallbackRepository:
    """Atomic SQLite reference persistence for Human Support Channels & Callbacks."""

    is_test_only = True

    def __init__(self, core_repo: SQLiteReferenceTicketRepository) -> None:
        self._core = core_repo
        now = datetime.now(timezone.utc).isoformat()
        with self._core._connect() as conn:
            conn.executescript(CALLBACKS_SQLITE_SCHEMA)
            cfg_cols = {r["name"] for r in conn.execute("PRAGMA table_info(human_support_channel_configs)").fetchall()}
            if "callback_windows_json" not in cfg_cols:
                conn.execute("ALTER TABLE human_support_channel_configs ADD COLUMN callback_windows_json TEXT NOT NULL DEFAULT '[]'")
            cb_cols = {r["name"] for r in conn.execute("PRAGMA table_info(callback_requests)").fetchall()}
            for col in ("preferred_slot_id", "preferred_slot_code", "scheduled_slot_id", "scheduled_slot_code", "assigned_team_id", "assignment_reason", "next_action", "last_call_mode", "last_disposition"):
                if col not in cb_cols:
                    conn.execute(f"ALTER TABLE callback_requests ADD COLUMN {col} TEXT")
            if "source_surface" not in cb_cols:
                conn.execute("ALTER TABLE callback_requests ADD COLUMN source_surface TEXT NOT NULL DEFAULT 'CUSTOMER_CARE'")
            if "last_duration_seconds" not in cb_cols:
                conn.execute("ALTER TABLE callback_requests ADD COLUMN last_duration_seconds INTEGER")
            if "enquiry_closed_without_ticket" not in cb_cols:
                conn.execute("ALTER TABLE callback_requests ADD COLUMN enquiry_closed_without_ticket INTEGER NOT NULL DEFAULT 0")
            ev_cols = {r["name"] for r in conn.execute("PRAGMA table_info(callback_events)").fetchall()}
            for col in ("disposition", "next_action", "call_mode", "linked_ticket_id", "assigned_queue_id", "assigned_agent_id"):
                if col not in ev_cols:
                    conn.execute(f"ALTER TABLE callback_events ADD COLUMN {col} TEXT")
            if "duration_seconds" not in ev_cols:
                conn.execute("ALTER TABLE callback_events ADD COLUMN duration_seconds INTEGER")
            conn.execute(
                """
                INSERT OR IGNORE INTO human_support_channel_configs (
                    channel_type, enabled, operating_timezone, operating_hours_json,
                    holidays_json, callback_windows_json, sla_target_seconds, max_attempts,
                    row_version, updated_by, updated_at
                ) VALUES ('CALLBACK_REQUEST', 1, 'Asia/Kolkata', ?, '[]', ?, 1800, 3, 1, 'LAUNCH_DEFAULT', ?)
                """,
                (_DEFAULT_HOURS_JSON, _DEFAULT_WINDOWS_JSON, now),
            )
            conn.execute(
                """
                INSERT OR IGNORE INTO human_support_channel_configs (
                    channel_type, enabled, operating_timezone, operating_hours_json,
                    holidays_json, callback_windows_json, sla_target_seconds, max_attempts,
                    row_version, updated_by, updated_at
                ) VALUES ('LIVE_AGENT_CHAT', 0, 'Asia/Kolkata', ?, '[]', ?, 300, 1, 1, 'LAUNCH_DEFAULT', ?)
                """,
                (_DEFAULT_HOURS_JSON, _DEFAULT_WINDOWS_JSON, now),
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
        raw_win = []
        try:
            raw_win = json.loads(r["callback_windows_json"] or "[]")
        except Exception:
            raw_win = []
        windows = tuple(raw_win) if raw_win else DEFAULT_CALLBACK_WINDOWS
        return HumanSupportChannelConfig(
            channel_type=HumanChannelType(r["channel_type"]),
            enabled=bool(r["enabled"]),
            operating_timezone=r["operating_timezone"],
            operating_hours=json.loads(r["operating_hours_json"]),
            holidays=tuple(json.loads(r["holidays_json"] or "[]")),
            callback_windows=windows,
            sla_target_seconds=int(r["sla_target_seconds"]),
            max_attempts=int(r["max_attempts"]),
            row_version=int(r["row_version"]),
            updated_by=r["updated_by"],
            updated_at=r["updated_at"],
        )

    @staticmethod
    def _row_to_cb(r: sqlite3.Row) -> CallbackRequest:
        keys = set(r.keys())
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
            preferred_slot_id=r["preferred_slot_id"] if "preferred_slot_id" in keys else None,
            preferred_slot_code=r["preferred_slot_code"] if "preferred_slot_code" in keys else None,
            scheduled_slot_id=r["scheduled_slot_id"] if "scheduled_slot_id" in keys else None,
            scheduled_slot_code=r["scheduled_slot_code"] if "scheduled_slot_code" in keys else None,
            source_surface=r["source_surface"] if "source_surface" in keys and r["source_surface"] else "CUSTOMER_CARE",
            assigned_team_id=r["assigned_team_id"] if "assigned_team_id" in keys else None,
            assignment_reason=r["assignment_reason"] if "assignment_reason" in keys else None,
            next_action=r["next_action"] if "next_action" in keys else None,
            last_call_mode=r["last_call_mode"] if "last_call_mode" in keys else None,
            last_duration_seconds=int(r["last_duration_seconds"]) if "last_duration_seconds" in keys and r["last_duration_seconds"] is not None else None,
            last_disposition=r["last_disposition"] if "last_disposition" in keys else None,
            enquiry_closed_without_ticket=bool(r["enquiry_closed_without_ticket"]) if "enquiry_closed_without_ticket" in keys else False,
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
        keys = set(r.keys())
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
            duration_seconds=int(r["duration_seconds"]) if "duration_seconds" in keys and r["duration_seconds"] is not None else None,
            disposition=r["disposition"] if "disposition" in keys else None,
            next_action=r["next_action"] if "next_action" in keys else None,
            call_mode=r["call_mode"] if "call_mode" in keys else None,
            linked_ticket_id=r["linked_ticket_id"] if "linked_ticket_id" in keys else None,
            assigned_queue_id=r["assigned_queue_id"] if "assigned_queue_id" in keys else None,
            assigned_agent_id=r["assigned_agent_id"] if "assigned_agent_id" in keys else None,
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
                        holidays_json, callback_windows_json, sla_target_seconds, max_attempts,
                        row_version, updated_by, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        cfg.channel_type.value,
                        1 if cfg.enabled else 0,
                        cfg.operating_timezone,
                        json.dumps(cfg.operating_hours, sort_keys=True),
                        json.dumps(list(cfg.holidays)),
                        json.dumps(list(cfg.callback_windows), sort_keys=True),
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
                           callback_windows_json = ?,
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
                        json.dumps(list(cfg.callback_windows), sort_keys=True),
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
        slot_capacity_limit: Optional[int] = None,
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

            if slot_capacity_limit is not None and cb.preferred_window_start and cb.preferred_window_end:
                eff_sid = cb.scheduled_slot_id or cb.preferred_slot_id
                booked_row = conn.execute(
                    """
                    SELECT COUNT(*) AS cnt FROM callback_requests
                     WHERE status NOT IN ('COMPLETED', 'CANCELLED')
                       AND (
                           (? IS NOT NULL AND COALESCE(scheduled_slot_id, preferred_slot_id) = ?)
                           OR (
                               COALESCE(scheduled_slot_id, preferred_slot_id) IS NULL
                               AND preferred_window_start = ?
                               AND preferred_window_end = ?
                           )
                       )
                    """,
                    (
                        eff_sid,
                        eff_sid,
                        cb.preferred_window_start,
                        cb.preferred_window_end,
                    ),
                ).fetchone()
                if booked_row is not None and int(booked_row["cnt"]) >= slot_capacity_limit:
                    conn.rollback()
                    raise ConcurrencyConflictError("Selected callback window has reached configured capacity")

            conn.execute(
                """
                INSERT INTO callback_requests (
                    id, callback_number, customer_id, session_epoch, contact_ref, contact_masked,
                    status, ticket_id, chat_session_id, domain_category, priority, is_safety_urgent,
                    preferred_window_start, preferred_window_end, preferred_slot_id, preferred_slot_code,
                    scheduled_slot_id, scheduled_slot_code, customer_timezone, issue_summary,
                    explicit_consent_confirmed, assigned_queue_id, assigned_agent_id,
                    attempt_count, last_attempt_outcome, sla_due_at, idempotency_key,
                    payload_hash, row_version, created_at, updated_at, completed_at,
                    cancelled_at, cancel_reason, source_surface, assigned_team_id,
                    assignment_reason, next_action, last_call_mode, last_duration_seconds,
                    last_disposition, enquiry_closed_without_ticket
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
                    cb.preferred_slot_id,
                    cb.preferred_slot_code,
                    cb.scheduled_slot_id,
                    cb.scheduled_slot_code,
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
                    cb.source_surface,
                    cb.assigned_team_id,
                    cb.assignment_reason,
                    cb.next_action,
                    cb.last_call_mode,
                    cb.last_duration_seconds,
                    cb.last_disposition,
                    1 if cb.enquiry_closed_without_ticket else 0,
                ),
            )
            conn.execute(
                """
                INSERT INTO callback_events (
                    id, callback_id, event_type, actor_id, actor_role, from_status,
                    to_status, attempt_number, attempt_outcome, preferred_window_start,
                    preferred_window_end, notes_sanitized, duration_seconds, disposition,
                    next_action, call_mode, linked_ticket_id, assigned_queue_id,
                    assigned_agent_id, occurred_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
                    history_entry.duration_seconds,
                    history_entry.disposition,
                    history_entry.next_action,
                    history_entry.call_mode,
                    history_entry.linked_ticket_id,
                    history_entry.assigned_queue_id,
                    history_entry.assigned_agent_id,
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

    async def count_active_callbacks_by_slot(
        self,
        *,
        exclude_callback_id: Optional[str] = None,
    ) -> Tuple[Dict[str, int], Dict[Tuple[str, str], int]]:
        where = "status NOT IN ('COMPLETED', 'CANCELLED')"
        params: List[Any] = []
        if exclude_callback_id:
            where += " AND id != ?"
            params.append(exclude_callback_id)
        slot_counts: Dict[str, int] = {}
        win_counts: Dict[Tuple[str, str], int] = {}
        with self._connect() as conn:
            for r in conn.execute(
                f"""
                SELECT COALESCE(scheduled_slot_id, preferred_slot_id) AS eff_sid, COUNT(*) AS cnt
                  FROM callback_requests
                 WHERE {where}
                   AND COALESCE(scheduled_slot_id, preferred_slot_id) IS NOT NULL
                 GROUP BY eff_sid
                """,
                params,
            ).fetchall():
                if r["eff_sid"]:
                    slot_counts[str(r["eff_sid"])] = int(r["cnt"])
            for r in conn.execute(
                f"""
                SELECT preferred_window_start, preferred_window_end, COUNT(*) AS cnt
                  FROM callback_requests
                 WHERE {where}
                   AND COALESCE(scheduled_slot_id, preferred_slot_id) IS NULL
                   AND preferred_window_start IS NOT NULL
                   AND preferred_window_end IS NOT NULL
                 GROUP BY preferred_window_start, preferred_window_end
                """,
                params,
            ).fetchall():
                try:
                    ws = datetime.fromisoformat(str(r["preferred_window_start"]).replace("Z", "+00:00")).astimezone(timezone.utc).isoformat()
                    we = datetime.fromisoformat(str(r["preferred_window_end"]).replace("Z", "+00:00")).astimezone(timezone.utc).isoformat()
                    key = (ws, we)
                    win_counts[key] = win_counts.get(key, 0) + int(r["cnt"])
                except Exception:
                    pass
        return slot_counts, win_counts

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
        preferred_slot_id: Optional[str] = None,
        preferred_slot_code: Optional[str] = None,
        scheduled_slot_id: Optional[str] = None,
        scheduled_slot_code: Optional[str] = None,
        slot_capacity_limit: Optional[int] = None,
        customer_timezone: Optional[str] = None,
        increment_attempt: bool = False,
        last_attempt_outcome: Optional[str] = None,
        ticket_id: Optional[str] = None,
        priority: Optional[str] = None,
        domain_category: Optional[str] = None,
        is_safety_urgent: Optional[bool] = None,
        sla_due_at: Optional[str] = None,
        assigned_team_id: Optional[str] = None,
        assignment_reason: Optional[str] = None,
        next_action: Optional[str] = None,
        last_call_mode: Optional[str] = None,
        last_duration_seconds: Optional[int] = None,
        last_disposition: Optional[str] = None,
        enquiry_closed_without_ticket: Optional[bool] = None,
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
            eff_status = status or cur["status"]
            if ticket_id is not None and ticket_id != cur["ticket_id"] and eff_status not in ("COMPLETED", "CANCELLED"):
                dup_t = conn.execute(
                    """
                    SELECT id FROM callback_requests
                     WHERE id != ? AND ticket_id = ? AND status NOT IN ('COMPLETED', 'CANCELLED')
                    """,
                    (callback_id, ticket_id),
                ).fetchone()
                if dup_t is not None:
                    conn.rollback()
                    raise ConcurrencyConflictError("An active callback is already linked to that ticket")
            target_sid = scheduled_slot_id or preferred_slot_id
            if slot_capacity_limit is not None and preferred_window_start and preferred_window_end:
                booked_row = conn.execute(
                    """
                    SELECT COUNT(*) AS cnt FROM callback_requests
                     WHERE id != ?
                       AND status NOT IN ('COMPLETED', 'CANCELLED')
                       AND (
                           (? IS NOT NULL AND COALESCE(scheduled_slot_id, preferred_slot_id) = ?)
                           OR (
                               COALESCE(scheduled_slot_id, preferred_slot_id) IS NULL
                               AND preferred_window_start = ?
                               AND preferred_window_end = ?
                           )
                       )
                    """,
                    (
                        callback_id,
                        target_sid,
                        target_sid,
                        preferred_window_start,
                        preferred_window_end,
                    ),
                ).fetchone()
                if booked_row is not None and int(booked_row["cnt"]) >= slot_capacity_limit:
                    conn.rollback()
                    raise ConcurrencyConflictError("Selected callback window has reached configured capacity")
            upd = conn.execute(
                """
                UPDATE callback_requests
                   SET status = COALESCE(?, status),
                       assigned_queue_id = COALESCE(?, assigned_queue_id),
                       assigned_agent_id = COALESCE(?, assigned_agent_id),
                       preferred_window_start = COALESCE(?, preferred_window_start),
                       preferred_window_end = COALESCE(?, preferred_window_end),
                       preferred_slot_id = COALESCE(?, preferred_slot_id),
                       preferred_slot_code = COALESCE(?, preferred_slot_code),
                       scheduled_slot_id = COALESCE(?, scheduled_slot_id),
                       scheduled_slot_code = COALESCE(?, scheduled_slot_code),
                       customer_timezone = COALESCE(?, customer_timezone),
                       attempt_count = attempt_count + ?,
                       last_attempt_outcome = COALESCE(?, last_attempt_outcome),
                       ticket_id = COALESCE(?, ticket_id),
                       priority = COALESCE(?, priority),
                       domain_category = COALESCE(?, domain_category),
                       is_safety_urgent = COALESCE(?, is_safety_urgent),
                       sla_due_at = COALESCE(?, sla_due_at),
                       assigned_team_id = COALESCE(?, assigned_team_id),
                       assignment_reason = COALESCE(?, assignment_reason),
                       next_action = COALESCE(?, next_action),
                       last_call_mode = COALESCE(?, last_call_mode),
                       last_duration_seconds = COALESCE(?, last_duration_seconds),
                       last_disposition = COALESCE(?, last_disposition),
                       enquiry_closed_without_ticket = COALESCE(?, enquiry_closed_without_ticket),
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
                    preferred_slot_id,
                    preferred_slot_code,
                    scheduled_slot_id,
                    scheduled_slot_code,
                    customer_timezone,
                    1 if increment_attempt else 0,
                    last_attempt_outcome,
                    ticket_id,
                    priority,
                    domain_category,
                    (1 if is_safety_urgent else 0) if is_safety_urgent is not None else None,
                    sla_due_at,
                    assigned_team_id,
                    assignment_reason,
                    next_action,
                    last_call_mode,
                    last_duration_seconds,
                    last_disposition,
                    (1 if enquiry_closed_without_ticket else 0) if enquiry_closed_without_ticket is not None else None,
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
                    preferred_window_end, notes_sanitized, duration_seconds, disposition,
                    next_action, call_mode, linked_ticket_id, assigned_queue_id,
                    assigned_agent_id, occurred_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
                    history_entry.duration_seconds,
                    history_entry.disposition,
                    history_entry.next_action,
                    history_entry.call_mode,
                    history_entry.linked_ticket_id,
                    history_entry.assigned_queue_id,
                    history_entry.assigned_agent_id,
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

    async def append_callback_audit_event(
        self,
        history_entry: CallbackHistoryEntry,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> None:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            conn.execute(
                """
                INSERT INTO callback_events (
                    id, callback_id, event_type, actor_id, actor_role, from_status,
                    to_status, attempt_number, attempt_outcome, preferred_window_start,
                    preferred_window_end, notes_sanitized, duration_seconds, disposition,
                    next_action, call_mode, linked_ticket_id, assigned_queue_id,
                    assigned_agent_id, occurred_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
                    history_entry.duration_seconds,
                    history_entry.disposition,
                    history_entry.next_action,
                    history_entry.call_mode,
                    history_entry.linked_ticket_id,
                    history_entry.assigned_queue_id,
                    history_entry.assigned_agent_id,
                    history_entry.occurred_at,
                ),
            )
            self._insert_audit(conn, audit_entry)
            conn.commit()

    async def list_callbacks_by_ticket(
        self, ticket_id: str, *, include_history: bool = True
    ) -> List[Tuple[CallbackRequest, List[CallbackHistoryEntry]]]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT * FROM callback_requests WHERE ticket_id = ? ORDER BY created_at DESC",
                (ticket_id,),
            ).fetchall()
            out: List[Tuple[CallbackRequest, List[CallbackHistoryEntry]]] = []
            for r in rows:
                cb = self._row_to_cb(r)
                if include_history:
                    ev_rows = conn.execute(
                        "SELECT * FROM callback_events WHERE callback_id = ? ORDER BY occurred_at ASC, rowid ASC",
                        (cb.id,),
                    ).fetchall()
                    hist = [self._row_to_hist(er) for er in ev_rows]
                else:
                    hist = []
                out.append((cb, hist))
            return out

    async def search_admin_callbacks(
        self,
        *,
        actor_id: Optional[str] = None,
        view: str = "ALL_OPEN",
        status: Optional[str] = None,
        priority: Optional[str] = None,
        domain_category: Optional[str] = None,
        source_surface: Optional[str] = None,
        assigned_queue_id: Optional[str] = None,
        assigned_team_id: Optional[str] = None,
        assigned_agent_id: Optional[str] = None,
        slot_code: Optional[str] = None,
        preferred_date: Optional[str] = None,
        is_safety_urgent: Optional[bool] = None,
        has_ticket: Optional[bool] = None,
        ticket_id: Optional[str] = None,
        q: Optional[str] = None,
        sort_by: str = "URGENCY_SLA",
        limit: int = 50,
        offset: int = 0,
        now_utc: Optional[Any] = None,
        max_attempts_default: int = 3,
        tz_name: str = "Asia/Kolkata",
    ) -> Dict[str, Any]:
        from zoneinfo import ZoneInfo

        now_dt = now_utc if isinstance(now_utc, datetime) else datetime.now(timezone.utc)
        if now_dt.tzinfo is None:
            now_dt = now_dt.replace(tzinfo=timezone.utc)
        tz = ZoneInfo(tz_name or "Asia/Kolkata")
        today_local = now_dt.astimezone(tz).date().isoformat()
        now_iso = now_dt.isoformat()

        def _parse_iso_opt(val: Optional[str]) -> Optional[datetime]:
            if not val:
                return None
            try:
                d = datetime.fromisoformat(val.replace("Z", "+00:00"))
                return d if d.tzinfo is not None else d.replace(tzinfo=timezone.utc)
            except Exception:
                return None

        with self._connect() as conn:
            all_rows = conn.execute("SELECT * FROM callback_requests ORDER BY created_at DESC").fetchall()

        all_cbs = [self._row_to_cb(r) for r in all_rows]

        def _is_overdue(cb: CallbackRequest) -> bool:
            if cb.status in {CallbackStatus.COMPLETED, CallbackStatus.CANCELLED}:
                return False
            due = _parse_iso_opt(cb.sla_due_at)
            return due is not None and due < now_dt

        def _is_due_today(cb: CallbackRequest) -> bool:
            if cb.status in {CallbackStatus.COMPLETED, CallbackStatus.CANCELLED}:
                return False
            for ts in (cb.preferred_window_start, cb.sla_due_at):
                dt = _parse_iso_opt(ts)
                if dt is not None and dt.astimezone(tz).date().isoformat() == today_local:
                    return True
            return False

        # Aggregate KPIs & workloads across complete dataset (never capped to limit=200)
        kpis = {
            "all_open": 0,
            "my_assigned": 0,
            "unassigned": 0,
            "due_now_today": 0,
            "overdue_breached": 0,
            "high_priority_p0": 0,
            "follow_up_scheduled": 0,
            "failed_retry_exhausted": 0,
            "completed": 0,
            "cancelled": 0,
            "total": len(all_cbs),
        }
        exec_work: Dict[str, Dict[str, Any]] = {}
        slot_work: Dict[str, Dict[str, Any]] = {}

        for cb in all_cbs:
            is_open = cb.status not in {CallbackStatus.COMPLETED, CallbackStatus.CANCELLED}
            ov = _is_overdue(cb)
            dt_today = _is_due_today(cb)
            if is_open:
                kpis["all_open"] += 1
                if actor_id and cb.assigned_agent_id == actor_id:
                    kpis["my_assigned"] += 1
                if not cb.assigned_agent_id:
                    kpis["unassigned"] += 1
                if dt_today:
                    kpis["due_now_today"] += 1
                if ov:
                    kpis["overdue_breached"] += 1
                if cb.is_safety_urgent or cb.priority in {Priority.P0, Priority.P1}:
                    kpis["high_priority_p0"] += 1
                if cb.status == CallbackStatus.SCHEDULED or (cb.status == CallbackStatus.ATTEMPTED and cb.attempt_count < max_attempts_default):
                    kpis["follow_up_scheduled"] += 1
                if cb.attempt_count >= max_attempts_default:
                    kpis["failed_retry_exhausted"] += 1
            elif cb.status == CallbackStatus.COMPLETED:
                kpis["completed"] += 1
            elif cb.status == CallbackStatus.CANCELLED:
                kpis["cancelled"] += 1

            ag_key = cb.assigned_agent_id or "UNASSIGNED"
            ex = exec_work.setdefault(
                ag_key,
                {
                    "agent_id": cb.assigned_agent_id,
                    "label": cb.assigned_agent_id or "Unassigned Queue",
                    "open_count": 0,
                    "overdue_count": 0,
                    "completed_count": 0,
                    "attempts_total": 0,
                },
            )
            ex["attempts_total"] += cb.attempt_count
            if is_open:
                ex["open_count"] += 1
                if ov:
                    ex["overdue_count"] += 1
            elif cb.status == CallbackStatus.COMPLETED:
                ex["completed_count"] += 1

            if is_open:
                eff_slot = cb.scheduled_slot_id or cb.preferred_slot_id or "UNSLOTTED"
                eff_code = cb.scheduled_slot_code or cb.preferred_slot_code or "ANY_OR_UNSLOTTED"
                win_dt = _parse_iso_opt(cb.preferred_window_start)
                d_str = win_dt.astimezone(tz).date().isoformat() if win_dt else "UNSCHEDULED"
                sw = slot_work.setdefault(
                    eff_slot,
                    {
                        "slot_id": None if eff_slot == "UNSLOTTED" else eff_slot,
                        "slot_code": eff_code,
                        "date_local": d_str,
                        "booked_count": 0,
                        "safety_urgent_count": 0,
                    },
                )
                sw["booked_count"] += 1
                if cb.is_safety_urgent:
                    sw["safety_urgent_count"] += 1

        view_norm = (view or "ALL_OPEN").strip().upper()
        q_norm = (q or "").strip().lower()

        filtered: List[CallbackRequest] = []
        for cb in all_cbs:
            is_open = cb.status not in {CallbackStatus.COMPLETED, CallbackStatus.CANCELLED}
            if view_norm == "ALL_OPEN" and not is_open:
                continue
            elif view_norm == "MY_ASSIGNED" and (not is_open or not actor_id or cb.assigned_agent_id != actor_id):
                continue
            elif view_norm == "UNASSIGNED" and (not is_open or cb.assigned_agent_id is not None):
                continue
            elif view_norm == "DUE_NOW_TODAY" and not _is_due_today(cb):
                continue
            elif view_norm == "OVERDUE_BREACHED" and not _is_overdue(cb):
                continue
            elif view_norm == "HIGH_PRIORITY_P0" and (not is_open or (not cb.is_safety_urgent and cb.priority not in {Priority.P0, Priority.P1})):
                continue
            elif view_norm == "FOLLOW_UP_SCHEDULED" and (not is_open or cb.status not in {CallbackStatus.SCHEDULED, CallbackStatus.ATTEMPTED}):
                continue
            elif view_norm == "FAILED_RETRY_EXHAUSTED" and (not is_open or cb.attempt_count < max_attempts_default):
                continue
            elif view_norm == "COMPLETED" and cb.status != CallbackStatus.COMPLETED:
                continue
            elif view_norm == "CANCELLED" and cb.status != CallbackStatus.CANCELLED:
                continue

            if status and cb.status.value != status.strip().upper():
                continue
            if priority and cb.priority.value != priority.strip().upper():
                continue
            if domain_category and cb.domain_category.value != domain_category.strip().upper():
                continue
            if source_surface and cb.source_surface.upper() != source_surface.strip().upper():
                continue
            if assigned_queue_id and (cb.assigned_queue_id or "") != assigned_queue_id:
                continue
            if assigned_team_id and (cb.assigned_team_id or "") != assigned_team_id:
                continue
            if assigned_agent_id and (cb.assigned_agent_id or "") != assigned_agent_id:
                continue
            eff_code = cb.scheduled_slot_code or cb.preferred_slot_code or ""
            if slot_code and eff_code != slot_code:
                continue
            if preferred_date:
                win_dt = _parse_iso_opt(cb.preferred_window_start)
                if win_dt is None or win_dt.astimezone(tz).date().isoformat() != preferred_date:
                    continue
            if is_safety_urgent is not None and cb.is_safety_urgent != is_safety_urgent:
                continue
            if has_ticket is True and not cb.ticket_id:
                continue
            if has_ticket is False and cb.ticket_id is not None:
                continue
            if ticket_id and cb.ticket_id != ticket_id:
                continue
            if q_norm:
                hay = " ".join(
                    v or ""
                    for v in (
                        cb.id,
                        cb.callback_number,
                        cb.ticket_id,
                        cb.customer_id,
                        cb.issue_summary,
                        cb.contact_masked,
                        cb.last_attempt_outcome,
                        cb.last_disposition,
                    )
                ).lower()
                if q_norm not in hay:
                    continue
            filtered.append(cb)

        prio_rank = {"P0": 0, "P1": 1, "P2": 2, "P3": 3}
        sort_norm = (sort_by or "URGENCY_SLA").strip().upper()
        if sort_norm == "CREATED_DESC":
            filtered.sort(key=lambda c: c.created_at, reverse=True)
        elif sort_norm == "CREATED_ASC":
            filtered.sort(key=lambda c: c.created_at)
        elif sort_norm == "ATTEMPT_COUNT_DESC":
            filtered.sort(key=lambda c: (-c.attempt_count, c.created_at))
        elif sort_norm == "NEXT_WINDOW_ASC":
            filtered.sort(key=lambda c: (c.preferred_window_start or "9999", c.created_at))
        else:
            filtered.sort(
                key=lambda c: (
                    0 if c.is_safety_urgent else 1,
                    0 if _is_overdue(c) else 1,
                    prio_rank.get(c.priority.value, 9),
                    c.sla_due_at or "9999",
                    c.created_at,
                )
            )

        safe_limit = min(200, max(1, limit))
        safe_offset = max(0, offset)
        page_items = filtered[safe_offset : safe_offset + safe_limit]

        return {
            "items": page_items,
            "total": len(filtered),
            "limit": safe_limit,
            "offset": safe_offset,
            "kpis": kpis,
            "executive_workload": sorted(
                exec_work.values(), key=lambda x: (-x["overdue_count"], -x["open_count"], str(x["label"]))
            ),
            "slot_workload": sorted(
                slot_work.values(), key=lambda x: (str(x["date_local"]), str(x["slot_code"]))
            ),
            "computed_at": now_iso,
        }
