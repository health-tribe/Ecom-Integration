"""SQLite Reference Repository for Phase 3C Notification Templates & Deliveries (Python 3.9)."""
import json
import sqlite3
from typing import Any, Dict, List, Optional, Tuple, Union

from customer_support.domain.enums import NotificationChannel, NotificationDeliveryState
from customer_support.domain.errors import ConcurrencyConflictError, EntityNotFoundError
from customer_support.domain.models import AuditLogEntry
from customer_support.domain.phase3c_models import NotificationDelivery, NotificationTemplate
from customer_support.persistence.sqlite_reference import (
    SQLiteReferenceTicketRepository,
    assert_lease_fence_tx,
)


PHASE3C_SQLITE_SCHEMA = """
CREATE TABLE IF NOT EXISTS notification_templates (
    id TEXT PRIMARY KEY,
    code TEXT NOT NULL,
    locale TEXT NOT NULL DEFAULT 'en-IN',
    version INTEGER NOT NULL,
    channel TEXT NOT NULL,
    subject_template TEXT,
    body_template TEXT NOT NULL,
    active INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL,
    UNIQUE (code, locale, version, channel)
);

CREATE INDEX IF NOT EXISTS idx_notification_templates_lookup
    ON notification_templates (code, channel, locale, active, version DESC);

CREATE TABLE IF NOT EXISTS notification_deliveries (
    id TEXT PRIMARY KEY,
    ticket_id TEXT NOT NULL REFERENCES tickets(id),
    partner_case_id TEXT REFERENCES partner_cases(id),
    template_id TEXT NOT NULL REFERENCES notification_templates(id),
    channel TEXT NOT NULL,
    recipient_ref TEXT NOT NULL,
    recipient_type TEXT NOT NULL,
    recipient_id TEXT NOT NULL,
    partner_id TEXT,
    state TEXT NOT NULL DEFAULT 'PENDING',
    dedupe_key TEXT NOT NULL UNIQUE,
    attempts INTEGER NOT NULL DEFAULT 0,
    max_attempts INTEGER NOT NULL DEFAULT 4,
    next_attempt_at TEXT,
    provider_message_id TEXT,
    sanitized_error TEXT,
    deep_link_token TEXT,
    metadata_json TEXT NOT NULL DEFAULT '{}',
    created_at TEXT NOT NULL,
    sent_at TEXT,
    updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_notification_deliveries_due
    ON notification_deliveries (state, next_attempt_at);
CREATE INDEX IF NOT EXISTS idx_notification_deliveries_ticket
    ON notification_deliveries (ticket_id, created_at DESC);
"""


class SQLitePhase3CRepository:
    """Atomic SQLite reference persistence for notification templates & outbox-backed deliveries."""

    is_test_only = True

    def __init__(self, core_repo: SQLiteReferenceTicketRepository) -> None:
        self._core = core_repo
        with self._core._connect() as conn:
            conn.executescript(PHASE3C_SQLITE_SCHEMA)
            conn.commit()

    def _connect(self) -> sqlite3.Connection:
        return self._core._connect()

    @staticmethod
    def _insert_audit(conn: sqlite3.Connection, audit_entry: Any) -> None:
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
    def _row_to_tpl(r: sqlite3.Row) -> NotificationTemplate:
        return NotificationTemplate(
            id=r["id"],
            code=r["code"],
            locale=r["locale"],
            version=int(r["version"]),
            channel=NotificationChannel(r["channel"]),
            subject_template=r["subject_template"],
            body_template=r["body_template"],
            active=bool(r["active"]),
            created_at=r["created_at"],
        )

    @staticmethod
    def _row_to_deliv(r: sqlite3.Row) -> NotificationDelivery:
        return NotificationDelivery(
            id=r["id"],
            ticket_id=r["ticket_id"],
            partner_case_id=r["partner_case_id"],
            template_id=r["template_id"],
            channel=NotificationChannel(r["channel"]),
            recipient_ref=r["recipient_ref"],
            recipient_type=r["recipient_type"],
            recipient_id=r["recipient_id"],
            partner_id=r["partner_id"],
            state=NotificationDeliveryState(r["state"]),
            dedupe_key=r["dedupe_key"],
            attempts=int(r["attempts"]),
            max_attempts=int(r["max_attempts"]),
            next_attempt_at=r["next_attempt_at"],
            provider_message_id=r["provider_message_id"],
            sanitized_error=r["sanitized_error"],
            deep_link_token=r["deep_link_token"],
            metadata=json.loads(r["metadata_json"]),
            created_at=r["created_at"],
            sent_at=r["sent_at"],
            updated_at=r["updated_at"],
        )

    async def upsert_template(
        self,
        template: NotificationTemplate,
        *,
        audit_entry: Optional[Union[AuditLogEntry, Dict[str, Any]]] = None,
    ) -> NotificationTemplate:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            conn.execute(
                """
                INSERT INTO notification_templates (
                    id, code, locale, version, channel, subject_template,
                    body_template, active, created_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(code, locale, version, channel) DO UPDATE SET
                    subject_template = excluded.subject_template,
                    body_template = excluded.body_template,
                    active = excluded.active
                """,
                (
                    template.id,
                    template.code,
                    template.locale,
                    template.version,
                    template.channel.value,
                    template.subject_template,
                    template.body_template,
                    1 if template.active else 0,
                    template.created_at,
                ),
            )
            if audit_entry is not None:
                self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute(
                """
                SELECT * FROM notification_templates
                 WHERE code = ? AND locale = ? AND version = ? AND channel = ?
                """,
                (template.code, template.locale, template.version, template.channel.value),
            ).fetchone()
            assert row is not None
            return self._row_to_tpl(row)

    async def get_active_template(
        self, *, code: str, channel: str, locale: str = "en-IN"
    ) -> Optional[NotificationTemplate]:
        with self._connect() as conn:
            row = conn.execute(
                """
                SELECT * FROM notification_templates
                 WHERE code = ? AND channel = ? AND locale = ? AND active = 1
                 ORDER BY version DESC LIMIT 1
                """,
                (code, channel, locale),
            ).fetchone()
            if row is None:
                row = conn.execute(
                    """
                    SELECT * FROM notification_templates
                     WHERE code = ? AND channel = ? AND active = 1
                     ORDER BY version DESC LIMIT 1
                    """,
                    (code, channel),
                ).fetchone()
            return self._row_to_tpl(row) if row is not None else None

    async def get_template(self, template_id: str) -> Optional[NotificationTemplate]:
        with self._connect() as conn:
            row = conn.execute(
                "SELECT * FROM notification_templates WHERE id = ?", (template_id,)
            ).fetchone()
            return self._row_to_tpl(row) if row is not None else None

    async def list_templates(self, *, active_only: bool = False) -> List[NotificationTemplate]:
        where = "WHERE active = 1" if active_only else ""
        with self._connect() as conn:
            rows = conn.execute(
                f"SELECT * FROM notification_templates {where} ORDER BY code ASC, version DESC"
            ).fetchall()
            return [self._row_to_tpl(r) for r in rows]

    async def enqueue_delivery(
        self,
        delivery: NotificationDelivery,
        *,
        audit_entry: Optional[Union[AuditLogEntry, Dict[str, Any]]] = None,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Tuple[NotificationDelivery, bool]:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            assert_lease_fence_tx(conn, lease_guard)
            existing = conn.execute(
                "SELECT * FROM notification_deliveries WHERE dedupe_key = ?",
                (delivery.dedupe_key,),
            ).fetchone()
            if existing is not None:
                conn.rollback()
                return self._row_to_deliv(existing), False

            conn.execute(
                """
                INSERT INTO notification_deliveries (
                    id, ticket_id, partner_case_id, template_id, channel,
                    recipient_ref, recipient_type, recipient_id, partner_id,
                    state, dedupe_key, attempts, max_attempts, next_attempt_at,
                    provider_message_id, sanitized_error, deep_link_token,
                    metadata_json, created_at, sent_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    delivery.id,
                    delivery.ticket_id,
                    delivery.partner_case_id,
                    delivery.template_id,
                    delivery.channel.value,
                    delivery.recipient_ref,
                    delivery.recipient_type,
                    delivery.recipient_id,
                    delivery.partner_id,
                    delivery.state.value,
                    delivery.dedupe_key,
                    delivery.attempts,
                    delivery.max_attempts,
                    delivery.next_attempt_at,
                    delivery.provider_message_id,
                    delivery.sanitized_error,
                    delivery.deep_link_token,
                    json.dumps(delivery.metadata, sort_keys=True),
                    delivery.created_at,
                    delivery.sent_at,
                    delivery.updated_at,
                ),
            )
            if audit_entry is not None:
                self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM notification_deliveries WHERE id = ?", (delivery.id,)
            ).fetchone()
            assert row is not None
            return self._row_to_deliv(row), True

    async def get_delivery(self, delivery_id: str) -> Optional[NotificationDelivery]:
        with self._connect() as conn:
            row = conn.execute(
                "SELECT * FROM notification_deliveries WHERE id = ?", (delivery_id,)
            ).fetchone()
            return self._row_to_deliv(row) if row is not None else None

    async def list_deliveries(
        self,
        *,
        ticket_id: Optional[str] = None,
        state: Optional[str] = None,
        partner_id: Optional[str] = None,
        limit: int = 100,
    ) -> List[NotificationDelivery]:
        clauses: List[str] = []
        params: List[Any] = []
        if ticket_id is not None:
            clauses.append("ticket_id = ?")
            params.append(ticket_id)
        if state is not None:
            clauses.append("state = ?")
            params.append(state)
        if partner_id is not None:
            clauses.append("partner_id = ?")
            params.append(partner_id)
        where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        params.append(limit)
        with self._connect() as conn:
            rows = conn.execute(
                f"SELECT * FROM notification_deliveries {where} ORDER BY created_at DESC LIMIT ?",
                params,
            ).fetchall()
            return [self._row_to_deliv(r) for r in rows]

    async def list_due_deliveries(self, *, now_utc: str, limit: int = 50) -> List[NotificationDelivery]:
        with self._connect() as conn:
            rows = conn.execute(
                """
                SELECT * FROM notification_deliveries
                 WHERE state IN ('PENDING', 'FAILED')
                   AND (next_attempt_at IS NULL OR next_attempt_at <= ?)
                 ORDER BY created_at ASC LIMIT ?
                """,
                (now_utc, limit),
            ).fetchall()
            return [self._row_to_deliv(r) for r in rows]

    async def mark_delivery_sent(
        self,
        delivery_id: str,
        *,
        provider_message_id: str,
        sent_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> NotificationDelivery:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                "SELECT id FROM notification_deliveries WHERE id = ?", (delivery_id,)
            ).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Delivery record not found")
            conn.execute(
                """
                UPDATE notification_deliveries
                   SET state = 'SENT',
                       attempts = attempts + 1,
                       provider_message_id = ?,
                       sanitized_error = NULL,
                       sent_at = ?,
                       updated_at = ?
                 WHERE id = ?
                """,
                (provider_message_id, sent_at, sent_at, delivery_id),
            )
            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM notification_deliveries WHERE id = ?", (delivery_id,)
            ).fetchone()
            assert row is not None
            return self._row_to_deliv(row)

    async def mark_delivery_failed(
        self,
        delivery_id: str,
        *,
        permanent: bool,
        sanitized_error: str,
        next_attempt_at: Optional[str],
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> NotificationDelivery:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                "SELECT attempts, max_attempts FROM notification_deliveries WHERE id = ?",
                (delivery_id,),
            ).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Delivery record not found")
            next_attempts = int(cur["attempts"]) + 1
            dead = permanent or next_attempts >= int(cur["max_attempts"])
            next_state = (
                NotificationDeliveryState.DEAD_LETTER.value
                if dead
                else NotificationDeliveryState.FAILED.value
            )
            conn.execute(
                """
                UPDATE notification_deliveries
                   SET state = ?,
                       attempts = ?,
                       sanitized_error = ?,
                       next_attempt_at = ?,
                       updated_at = ?
                 WHERE id = ?
                """,
                (next_state, next_attempts, sanitized_error[:400], next_attempt_at, updated_at, delivery_id),
            )
            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM notification_deliveries WHERE id = ?", (delivery_id,)
            ).fetchone()
            assert row is not None
            return self._row_to_deliv(row)

    async def replay_delivery(
        self,
        delivery_id: str,
        *,
        now_utc: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> NotificationDelivery:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                "SELECT state FROM notification_deliveries WHERE id = ?", (delivery_id,)
            ).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Delivery record not found")
            if cur["state"] not in {
                NotificationDeliveryState.FAILED.value,
                NotificationDeliveryState.DEAD_LETTER.value,
            }:
                conn.rollback()
                raise ConcurrencyConflictError(
                    f"Only FAILED or DEAD_LETTER notifications can be replayed (current: {cur['state']})"
                )
            conn.execute(
                """
                UPDATE notification_deliveries
                   SET state = 'PENDING',
                       attempts = 0,
                       next_attempt_at = ?,
                       sanitized_error = NULL,
                       updated_at = ?
                 WHERE id = ?
                """,
                (now_utc, now_utc, delivery_id),
            )
            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM notification_deliveries WHERE id = ?", (delivery_id,)
            ).fetchone()
            assert row is not None
            return self._row_to_deliv(row)
