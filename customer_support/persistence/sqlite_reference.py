"""Isolated SQLite reference repository for Phase 1A standalone tests ONLY.

Never use in production. Never point at Shopify runtime databases or canonical
Health Tribe PostgreSQL databases.
"""
from contextlib import closing
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import sqlite3
from typing import Any, Dict, List, Optional, Tuple
import uuid

from customer_support.domain.enums import (
    DomainCategory,
    EntityType,
    MessageVisibility,
    Priority,
    SenderType,
    Severity,
    SourceChannel,
    TicketStatus,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    ConcurrencyConflictError,
    EntityNotFoundError,
    IdempotencyConflictError,
    ReferenceAdapterMisuseError,
)
from customer_support.domain.models import (
    AuditLogEntry,
    PolicyVersionRef,
    Ticket,
    TicketCreateRequest,
    TicketEntityLink,
    TicketMessage,
    TicketStatusHistoryEntry,
)


FORBIDDEN_DB_NAMES = frozenset({
    "webhook_events.db",
    "live_operations.db",
    "api_trail.db",
})

PHASE1A_SQLITE_SCHEMA = """
CREATE TABLE IF NOT EXISTS policy_versions (
    id TEXT PRIMARY KEY,
    policy_id TEXT NOT NULL,
    version INTEGER NOT NULL,
    config_json TEXT NOT NULL,
    checksum TEXT NOT NULL,
    published_at TEXT NOT NULL,
    UNIQUE (policy_id, version)
);

CREATE TRIGGER IF NOT EXISTS trg_policy_versions_no_update
BEFORE UPDATE ON policy_versions
BEGIN
    SELECT RAISE(ABORT, 'policy_versions is append-only');
END;

CREATE TRIGGER IF NOT EXISTS trg_policy_versions_no_delete
BEFORE DELETE ON policy_versions
BEGIN
    SELECT RAISE(ABORT, 'policy_versions is append-only');
END;

CREATE TABLE IF NOT EXISTS tickets (
    id TEXT PRIMARY KEY,
    ticket_number TEXT NOT NULL UNIQUE,
    customer_id TEXT NOT NULL,
    intake_verified INTEGER NOT NULL DEFAULT 1,
    category_id TEXT NOT NULL,
    subcategory_id TEXT,
    domain_category TEXT NOT NULL,
    subject TEXT NOT NULL,
    description TEXT NOT NULL,
    source_channel TEXT NOT NULL,
    status TEXT NOT NULL,
    priority TEXT NOT NULL,
    severity TEXT NOT NULL,
    assigned_queue_id TEXT,
    assigned_agent_id TEXT,
    policy_version_id TEXT NOT NULL REFERENCES policy_versions(id),
    escalation_level INTEGER NOT NULL DEFAULT 0,
    resolution_code TEXT,
    metadata_json TEXT NOT NULL,
    idempotency_key TEXT NOT NULL,
    request_payload_hash TEXT NOT NULL,
    row_version INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    resolved_at TEXT,
    closed_at TEXT,
    UNIQUE (customer_id, idempotency_key)
);

CREATE INDEX IF NOT EXISTS idx_tickets_customer
    ON tickets (customer_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_tickets_status_priority
    ON tickets (status, priority, created_at);

CREATE TABLE IF NOT EXISTS ticket_entity_links (
    id TEXT PRIMARY KEY,
    ticket_id TEXT NOT NULL REFERENCES tickets(id) ON DELETE CASCADE,
    entity_type TEXT NOT NULL,
    entity_id TEXT NOT NULL,
    partner_id TEXT,
    line_id TEXT,
    external_ref TEXT,
    brand_id TEXT,
    brand_name TEXT,
    product_id TEXT,
    product_name TEXT,
    sku_id TEXT,
    batch_number TEXT,
    fulfilment_provider TEXT,
    shipment_id TEXT,
    snapshot_json TEXT NOT NULL,
    created_at TEXT NOT NULL
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_ticket_entity_link_scope
    ON ticket_entity_links (ticket_id, entity_type, entity_id, COALESCE(line_id, ''));
CREATE INDEX IF NOT EXISTS idx_ticket_entity_links_entity
    ON ticket_entity_links (entity_type, entity_id);
CREATE INDEX IF NOT EXISTS idx_ticket_entity_links_partner
    ON ticket_entity_links (partner_id, entity_type);
CREATE INDEX IF NOT EXISTS idx_tel_brand
    ON ticket_entity_links (brand_id, ticket_id);
CREATE INDEX IF NOT EXISTS idx_tel_sku
    ON ticket_entity_links (sku_id, ticket_id);
CREATE INDEX IF NOT EXISTS idx_tel_product
    ON ticket_entity_links (product_id, ticket_id);

CREATE TABLE IF NOT EXISTS ticket_messages (
    id TEXT PRIMARY KEY,
    ticket_id TEXT NOT NULL REFERENCES tickets(id),
    sender_id TEXT,
    sender_type TEXT NOT NULL,
    visibility TEXT NOT NULL,
    partner_case_id TEXT,
    body TEXT NOT NULL,
    channel TEXT NOT NULL,
    client_message_id TEXT,
    created_at TEXT NOT NULL
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_ticket_messages_client_id
    ON ticket_messages (ticket_id, COALESCE(sender_id, ''), client_message_id)
    WHERE client_message_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS ticket_status_history (
    id TEXT PRIMARY KEY,
    ticket_id TEXT NOT NULL REFERENCES tickets(id),
    from_status TEXT,
    to_status TEXT NOT NULL,
    actor_id TEXT,
    actor_role TEXT NOT NULL,
    reason TEXT,
    correlation_id TEXT NOT NULL,
    occurred_at TEXT NOT NULL
);

CREATE TRIGGER IF NOT EXISTS trg_ticket_status_history_no_update
BEFORE UPDATE ON ticket_status_history
BEGIN
    SELECT RAISE(ABORT, 'ticket_status_history is append-only');
END;

CREATE TRIGGER IF NOT EXISTS trg_ticket_status_history_no_delete
BEFORE DELETE ON ticket_status_history
BEGIN
    SELECT RAISE(ABORT, 'ticket_status_history is append-only');
END;

CREATE TABLE IF NOT EXISTS audit_log (
    id TEXT PRIMARY KEY,
    actor_id TEXT,
    actor_type TEXT NOT NULL,
    actor_role TEXT NOT NULL,
    action TEXT NOT NULL,
    entity_type TEXT NOT NULL,
    entity_id TEXT NOT NULL,
    ticket_id TEXT,
    partner_id TEXT,
    correlation_id TEXT NOT NULL,
    diff_json TEXT NOT NULL,
    occurred_at TEXT NOT NULL
);

CREATE TRIGGER IF NOT EXISTS trg_audit_log_no_update
BEFORE UPDATE ON audit_log
BEGIN
    SELECT RAISE(ABORT, 'audit_log is append-only');
END;

CREATE TRIGGER IF NOT EXISTS trg_audit_log_no_delete
BEFORE DELETE ON audit_log
BEGIN
    SELECT RAISE(ABORT, 'audit_log is append-only');
END;

CREATE TABLE IF NOT EXISTS event_outbox (
    id TEXT PRIMARY KEY,
    aggregate_type TEXT NOT NULL,
    aggregate_id TEXT NOT NULL,
    event_type TEXT NOT NULL,
    dedupe_key TEXT NOT NULL UNIQUE,
    correlation_id TEXT NOT NULL,
    payload_json TEXT NOT NULL,
    created_at TEXT NOT NULL,
    published_at TEXT
);
"""


def assert_lease_fence_tx(
    conn: sqlite3.Connection, lease_guard: Optional[Tuple[str, int]]
) -> None:
    """Enforce DEF-2C-01 transactional fencing inside BEGIN IMMEDIATE mutations."""
    if lease_guard is None:
        return
    job_id, fencing_token = lease_guard
    row = conn.execute(
        "SELECT 1 FROM jobs WHERE id = ? AND state = 'LEASED' AND fencing_token = ?",
        (job_id, fencing_token),
    ).fetchone()
    if row is None:
        conn.rollback()
        raise ConcurrencyConflictError(
            f"Stale or expired worker lease rejected inside transaction (job={job_id}, token={fencing_token})"
        )


def _utc_now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="microseconds")


class SQLiteReferenceTicketRepository:
    """Isolated SQLite reference store for Phase 1A standalone tests."""

    is_test_only = True

    def __init__(self, db_path: str, *, allow_test_reference: bool = False) -> None:
        if allow_test_reference is not True:
            raise ReferenceAdapterMisuseError(
                "SQLiteReferenceTicketRepository requires allow_test_reference=True"
            )
        env = (os.environ.get("HT_ENV") or os.environ.get("ENVIRONMENT") or "").strip().lower()
        if env in {"prod", "production", "staging"}:
            raise ReferenceAdapterMisuseError(
                "SQLite reference repository forbidden in staging/production"
            )
        path_str = str(db_path)
        if path_str != ":memory:":
            resolved = Path(path_str).resolve()
            if resolved.name in FORBIDDEN_DB_NAMES or "shopify" in resolved.parts:
                raise ReferenceAdapterMisuseError(
                    "Refusing to touch Shopify or forbidden runtime database path"
                )
        self.db_path = path_str
        self._memory_conn: Optional[sqlite3.Connection] = None
        if self.db_path == ":memory:":
            self._memory_conn = sqlite3.connect(":memory:", check_same_thread=False)
            self._memory_conn.row_factory = sqlite3.Row
            self._memory_conn.execute("PRAGMA foreign_keys = ON")
            self._memory_conn.executescript(PHASE1A_SQLITE_SCHEMA)
            self._ensure_entity_link_attribution_columns(self._memory_conn)
            self._memory_conn.commit()
        else:
            with closing(self._connect()) as conn:
                conn.executescript(PHASE1A_SQLITE_SCHEMA)
                self._ensure_entity_link_attribution_columns(conn)
                conn.commit()
            os.chmod(self.db_path, 0o600)

    @staticmethod
    def _ensure_entity_link_attribution_columns(conn: sqlite3.Connection) -> None:
        existing = {
            r[1] for r in conn.execute("PRAGMA table_info(ticket_entity_links)").fetchall()
        }
        for col in (
            "brand_id",
            "brand_name",
            "product_id",
            "product_name",
            "sku_id",
            "batch_number",
            "fulfilment_provider",
            "shipment_id",
        ):
            if col not in existing:
                conn.execute(f"ALTER TABLE ticket_entity_links ADD COLUMN {col} TEXT")
        conn.execute(
            "CREATE INDEX IF NOT EXISTS idx_tel_brand ON ticket_entity_links (brand_id, ticket_id)"
        )
        conn.execute(
            "CREATE INDEX IF NOT EXISTS idx_tel_sku ON ticket_entity_links (sku_id, ticket_id)"
        )
        conn.execute(
            "CREATE INDEX IF NOT EXISTS idx_tel_product ON ticket_entity_links (product_id, ticket_id)"
        )

    def _connect(self) -> sqlite3.Connection:
        if self._memory_conn is not None:
            return self._memory_conn
        conn = sqlite3.connect(self.db_path, timeout=5, check_same_thread=False)
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA foreign_keys = ON")
        return conn

    def _close_if_needed(self, conn: sqlite3.Connection) -> None:
        if self._memory_conn is None:
            conn.close()

    def _load_ticket(self, conn: sqlite3.Connection, ticket_id: str) -> Optional[Ticket]:
        row = conn.execute("SELECT * FROM tickets WHERE id = ?", (ticket_id,)).fetchone()
        if row is None:
            return None
        link_rows = conn.execute(
            "SELECT * FROM ticket_entity_links WHERE ticket_id = ? ORDER BY rowid",
            (ticket_id,),
        ).fetchall()
        links = tuple(
            TicketEntityLink(
                entity_type=EntityType(lr["entity_type"]),
                entity_id=lr["entity_id"],
                partner_id=lr["partner_id"],
                line_id=lr["line_id"],
                external_ref=lr["external_ref"],
                snapshot=json.loads(lr["snapshot_json"]),
            )
            for lr in link_rows
        )
        return Ticket(
            id=row["id"],
            ticket_number=row["ticket_number"],
            customer_id=row["customer_id"],
            intake_verified=bool(row["intake_verified"]),
            category_id=row["category_id"],
            subcategory_id=row["subcategory_id"],
            domain_category=DomainCategory(row["domain_category"]),
            subject=row["subject"],
            description=row["description"],
            source_channel=SourceChannel(row["source_channel"]),
            status=TicketStatus(row["status"]),
            priority=Priority(row["priority"]),
            severity=Severity(row["severity"]),
            policy_version_id=row["policy_version_id"],
            assigned_queue_id=row["assigned_queue_id"],
            assigned_agent_id=row["assigned_agent_id"],
            escalation_level=row["escalation_level"],
            idempotency_key=row["idempotency_key"],
            request_payload_hash=row["request_payload_hash"],
            row_version=row["row_version"],
            created_at=row["created_at"],
            updated_at=row["updated_at"],
            resolved_at=row["resolved_at"],
            closed_at=row["closed_at"],
            resolution_code=row["resolution_code"],
            entity_links=links,
            metadata=json.loads(row["metadata_json"]),
        )

    def _insert_audit_and_outbox(
        self,
        conn: sqlite3.Connection,
        audit_entry: AuditLogEntry,
        outbox_payload: Dict[str, Any],
    ) -> None:
        conn.execute(
            """
            INSERT INTO audit_log (
                id, actor_id, actor_type, actor_role, action,
                entity_type, entity_id, ticket_id, partner_id,
                correlation_id, diff_json, occurred_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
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
            ),
        )
        conn.execute(
            """
            INSERT INTO event_outbox (
                id, aggregate_type, aggregate_id, event_type,
                dedupe_key, correlation_id, payload_json, created_at, published_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL)
            """,
            (
                outbox_payload["id"],
                outbox_payload["aggregate_type"],
                outbox_payload["aggregate_id"],
                outbox_payload["event_type"],
                outbox_payload["dedupe_key"],
                outbox_payload["correlation_id"],
                json.dumps(outbox_payload["payload"], sort_keys=True, allow_nan=False),
                outbox_payload["created_at"],
            ),
        )

    async def create_ticket(
        self,
        request: TicketCreateRequest,
        policy_ref: PolicyVersionRef,
        *,
        ticket_id: str,
        ticket_number: str,
        payload_hash: str,
        correlation_id: str,
        actor_id: str,
        actor_type: str,
        actor_role: str,
        audit_entry: AuditLogEntry,
        outbox_payload: Dict[str, Any],
        lease_guard: Optional[Tuple[str, int]] = None,
        staged_now_utc: Optional[str] = None,
    ) -> Tuple[Ticket, bool]:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            assert_lease_fence_tx(conn, lease_guard)
            existing = conn.execute(
                "SELECT id, request_payload_hash FROM tickets WHERE customer_id = ? AND idempotency_key = ?",
                (request.customer_id, request.idempotency_key),
            ).fetchone()
            if existing is not None:
                if existing["request_payload_hash"] != payload_hash:
                    conn.rollback()
                    raise IdempotencyConflictError(
                        "Idempotency key already used with different request payload"
                    )
                ticket = self._load_ticket(conn, existing["id"])
                conn.rollback()
                assert ticket is not None
                return ticket, False

            now = _utc_now()
            conn.execute(
                """
                INSERT OR IGNORE INTO policy_versions (
                    id, policy_id, version, config_json, checksum, published_at
                ) VALUES (?, ?, ?, ?, ?, ?)
                """,
                (
                    policy_ref.policy_version_id,
                    policy_ref.policy_id,
                    policy_ref.version,
                    json.dumps(policy_ref.rules, sort_keys=True, allow_nan=False),
                    policy_ref.checksum,
                    now,
                ),
            )
            conn.execute(
                """
                INSERT INTO tickets (
                    id, ticket_number, customer_id, intake_verified,
                    category_id, subcategory_id, domain_category,
                    subject, description, source_channel, status,
                    priority, severity, policy_version_id, escalation_level,
                    metadata_json, idempotency_key, request_payload_hash,
                    row_version, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?, ?, 1, ?, ?)
                """,
                (
                    ticket_id,
                    ticket_number,
                    request.customer_id,
                    int(request.intake_verified),
                    request.category_id,
                    request.subcategory_id,
                    request.domain_category.value,
                    request.subject.strip(),
                    request.description.strip(),
                    request.source_channel.value,
                    TicketStatus.NEW.value,
                    request.priority.value,
                    request.severity.value,
                    policy_ref.policy_version_id,
                    json.dumps(request.metadata, sort_keys=True, allow_nan=False),
                    request.idempotency_key,
                    payload_hash,
                    now,
                    now,
                ),
            )
            for link in request.entity_links:
                snap = dict(link.snapshot or {})
                conn.execute(
                    """
                    INSERT INTO ticket_entity_links (
                        id, ticket_id, entity_type, entity_id,
                        partner_id, line_id, external_ref,
                        brand_id, brand_name, product_id, product_name,
                        sku_id, batch_number, fulfilment_provider, shipment_id,
                        snapshot_json, created_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        str(uuid.uuid4()),
                        ticket_id,
                        link.entity_type.value,
                        link.entity_id,
                        link.partner_id,
                        link.line_id,
                        link.external_ref,
                        snap.get("brand_id"),
                        snap.get("brand_name"),
                        snap.get("product_id"),
                        snap.get("product_name"),
                        snap.get("sku_id"),
                        snap.get("batch_number"),
                        snap.get("fulfilment_provider"),
                        snap.get("shipment_id"),
                        json.dumps(snap, sort_keys=True, allow_nan=False),
                        now,
                    ),
                )
            raw_staged = request.metadata.get("staged_attachment_ids")
            if isinstance(raw_staged, (list, tuple)) and raw_staged:
                has_staged_tbl = conn.execute(
                    "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'staged_attachments'"
                ).fetchone()
                if has_staged_tbl is not None:
                    for raw_sid in raw_staged:
                        sid = str(raw_sid)
                        sr = conn.execute(
                            "SELECT * FROM staged_attachments WHERE id = ?", (sid,)
                        ).fetchone()
                        if sr is None:
                            conn.rollback()
                            raise EntityNotFoundError(f"Staged attachment '{sid}' not found")
                        if sr["customer_id"] != request.customer_id:
                            conn.rollback()
                            raise AuthorizationDeniedError("Staged attachment belongs to another customer")
                        if sr["promoted_ticket_id"] is not None and sr["promoted_ticket_id"] != ticket_id:
                            conn.rollback()
                            raise ConcurrencyConflictError("Staged attachment already promoted to another ticket")
                        if sr["intended_ticket_id"] is not None and sr["intended_ticket_id"] != ticket_id:
                            conn.rollback()
                            raise ConcurrencyConflictError("Staged attachment already reserved for another ticket")
                        staged_now = staged_now_utc or now
                        if sr["expires_at"] < staged_now and sr["promoted_ticket_id"] is None:
                            conn.rollback()
                            raise ConcurrencyConflictError(f"Staged attachment '{sid}' expired before ticket creation")
                        conn.execute(
                            """
                            UPDATE staged_attachments
                               SET intended_ticket_id = ?,
                                   intended_session_epoch = COALESCE(intended_session_epoch, session_epoch),
                                   promotion_state = CASE WHEN promoted_ticket_id IS NOT NULL THEN 'PROMOTED' ELSE 'PENDING' END,
                                   next_promotion_attempt_at = COALESCE(next_promotion_attempt_at, ?)
                             WHERE id = ?
                            """,
                            (ticket_id, staged_now, sid),
                        )
            conn.execute(
                """
                INSERT INTO ticket_status_history (
                    id, ticket_id, from_status, to_status,
                    actor_id, actor_role, reason, correlation_id, occurred_at
                ) VALUES (?, ?, NULL, ?, ?, ?, ?, ?, ?)
                """,
                (
                    str(uuid.uuid4()),
                    ticket_id,
                    TicketStatus.NEW.value,
                    actor_id,
                    actor_role,
                    "Ticket created",
                    correlation_id,
                    now,
                ),
            )
            self._insert_audit_and_outbox(conn, audit_entry, outbox_payload)
            ticket = self._load_ticket(conn, ticket_id)
            conn.commit()
            assert ticket is not None
            return ticket, True
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._close_if_needed(conn)

    async def get_ticket(self, ticket_id: str) -> Optional[Ticket]:
        conn = self._connect()
        try:
            return self._load_ticket(conn, ticket_id)
        finally:
            self._close_if_needed(conn)

    async def list_customer_tickets(
        self, customer_id: str, *, limit: int = 50, offset: int = 0
    ) -> List[Ticket]:
        conn = self._connect()
        try:
            rows = conn.execute(
                "SELECT id FROM tickets WHERE customer_id = ? ORDER BY created_at DESC LIMIT ? OFFSET ?",
                (customer_id, limit, offset),
            ).fetchall()
            out: List[Ticket] = []
            for r in rows:
                t = self._load_ticket(conn, r["id"])
                if t is not None:
                    out.append(t)
            return out
        finally:
            self._close_if_needed(conn)

    async def list_admin_tickets(
        self,
        *,
        status: Optional[TicketStatus] = None,
        partner_id: Optional[str] = None,
        limit: int = 50,
        offset: int = 0,
    ) -> List[Ticket]:
        conn = self._connect()
        try:
            sql = "SELECT DISTINCT t.id, t.created_at FROM tickets t"
            params: List[Any] = []
            clauses: List[str] = []
            if partner_id is not None:
                sql += " JOIN ticket_entity_links l ON l.ticket_id = t.id"
                clauses.append("l.partner_id = ?")
                params.append(partner_id)
            if status is not None:
                clauses.append("t.status = ?")
                params.append(status.value)
            if clauses:
                sql += " WHERE " + " AND ".join(clauses)
            sql += " ORDER BY t.created_at DESC LIMIT ? OFFSET ?"
            params.extend([limit, offset])
            rows = conn.execute(sql, params).fetchall()
            out: List[Ticket] = []
            for r in rows:
                t = self._load_ticket(conn, r["id"])
                if t is not None:
                    out.append(t)
            return out
        finally:
            self._close_if_needed(conn)

    async def transition_ticket(
        self,
        ticket_id: str,
        to_status: TicketStatus,
        *,
        expected_row_version: int,
        actor_id: Optional[str],
        actor_role: str,
        reason: Optional[str],
        correlation_id: str,
        audit_entry: AuditLogEntry,
        outbox_payload: Dict[str, Any],
        resolution_code: Optional[str] = None,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Ticket:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            assert_lease_fence_tx(conn, lease_guard)
            row = conn.execute(
                "SELECT status, row_version FROM tickets WHERE id = ?",
                (ticket_id,),
            ).fetchone()
            if row is None:
                raise EntityNotFoundError("Ticket not found")
            if row["row_version"] != expected_row_version:
                raise ConcurrencyConflictError("Ticket row_version mismatch; reload required")
            now = _utc_now()
            resolved_at = now if to_status == TicketStatus.RESOLVED else None
            closed_at = now if to_status == TicketStatus.CLOSED else None
            cursor = conn.execute(
                """
                UPDATE tickets
                SET status = ?,
                    row_version = row_version + 1,
                    updated_at = ?,
                    resolved_at = COALESCE(?, resolved_at),
                    closed_at = COALESCE(?, closed_at),
                    resolution_code = COALESCE(?, resolution_code)
                WHERE id = ? AND row_version = ?
                """,
                (
                    to_status.value,
                    now,
                    resolved_at,
                    closed_at,
                    resolution_code,
                    ticket_id,
                    expected_row_version,
                ),
            )
            if cursor.rowcount != 1:
                raise ConcurrencyConflictError("Ticket row_version mismatch; reload required")
            conn.execute(
                """
                INSERT INTO ticket_status_history (
                    id, ticket_id, from_status, to_status,
                    actor_id, actor_role, reason, correlation_id, occurred_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    str(uuid.uuid4()),
                    ticket_id,
                    row["status"],
                    to_status.value,
                    actor_id,
                    actor_role,
                    reason,
                    correlation_id,
                    now,
                ),
            )
            self._insert_audit_and_outbox(conn, audit_entry, outbox_payload)
            updated = self._load_ticket(conn, ticket_id)
            conn.commit()
            assert updated is not None
            return updated
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._close_if_needed(conn)

    async def add_message(
        self,
        message: TicketMessage,
        *,
        audit_entry: AuditLogEntry,
        outbox_payload: Dict[str, Any],
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Tuple[TicketMessage, bool]:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            assert_lease_fence_tx(conn, lease_guard)
            if message.client_message_id is not None:
                existing = conn.execute(
                    """
                    SELECT * FROM ticket_messages
                    WHERE ticket_id = ?
                      AND COALESCE(sender_id, '') = COALESCE(?, '')
                      AND client_message_id = ?
                    """,
                    (message.ticket_id, message.sender_id, message.client_message_id),
                ).fetchone()
                if existing is not None:
                    conn.rollback()
                    return (
                        TicketMessage(
                            id=existing["id"],
                            ticket_id=existing["ticket_id"],
                            sender_id=existing["sender_id"],
                            sender_type=SenderType(existing["sender_type"]),
                            visibility=MessageVisibility(existing["visibility"]),
                            body=existing["body"],
                            created_at=existing["created_at"],
                            partner_case_id=existing["partner_case_id"],
                            channel=existing["channel"],
                            client_message_id=existing["client_message_id"],
                        ),
                        False,
                    )
            conn.execute(
                """
                INSERT INTO ticket_messages (
                    id, ticket_id, sender_id, sender_type, visibility,
                    partner_case_id, body, channel, client_message_id, created_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    message.id,
                    message.ticket_id,
                    message.sender_id,
                    message.sender_type.value,
                    message.visibility.value,
                    message.partner_case_id,
                    message.body,
                    message.channel,
                    message.client_message_id,
                    message.created_at,
                ),
            )
            self._insert_audit_and_outbox(conn, audit_entry, outbox_payload)
            conn.commit()
            return message, True
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._close_if_needed(conn)

    async def list_messages(self, ticket_id: str) -> List[TicketMessage]:
        conn = self._connect()
        try:
            rows = conn.execute(
                "SELECT * FROM ticket_messages WHERE ticket_id = ? ORDER BY created_at ASC, rowid ASC",
                (ticket_id,),
            ).fetchall()
            return [
                TicketMessage(
                    id=r["id"],
                    ticket_id=r["ticket_id"],
                    sender_id=r["sender_id"],
                    sender_type=SenderType(r["sender_type"]),
                    visibility=MessageVisibility(r["visibility"]),
                    body=r["body"],
                    created_at=r["created_at"],
                    partner_case_id=r["partner_case_id"],
                    channel=r["channel"],
                    client_message_id=r["client_message_id"],
                )
                for r in rows
            ]
        finally:
            self._close_if_needed(conn)

    async def list_status_history(self, ticket_id: str) -> List[TicketStatusHistoryEntry]:
        conn = self._connect()
        try:
            rows = conn.execute(
                "SELECT * FROM ticket_status_history WHERE ticket_id = ? ORDER BY occurred_at ASC, rowid ASC",
                (ticket_id,),
            ).fetchall()
            return [
                TicketStatusHistoryEntry(
                    id=r["id"],
                    ticket_id=r["ticket_id"],
                    from_status=TicketStatus(r["from_status"]) if r["from_status"] else None,
                    to_status=TicketStatus(r["to_status"]),
                    actor_id=r["actor_id"],
                    actor_role=r["actor_role"],
                    reason=r["reason"],
                    correlation_id=r["correlation_id"],
                    occurred_at=r["occurred_at"],
                )
                for r in rows
            ]
        finally:
            self._close_if_needed(conn)

    async def list_audit_entries(
        self,
        *,
        ticket_id: Optional[str] = None,
        partner_id: Optional[str] = None,
        limit: int = 100,
    ) -> List[AuditLogEntry]:
        conn = self._connect()
        try:
            sql = "SELECT * FROM audit_log"
            clauses: List[str] = []
            params: List[Any] = []
            if ticket_id is not None:
                clauses.append("ticket_id = ?")
                params.append(ticket_id)
            if partner_id is not None:
                clauses.append("partner_id = ?")
                params.append(partner_id)
            if clauses:
                sql += " WHERE " + " AND ".join(clauses)
            sql += " ORDER BY occurred_at DESC, rowid DESC LIMIT ?"
            params.append(limit)
            rows = conn.execute(sql, params).fetchall()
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
                    diff=json.loads(r["diff_json"]),
                    occurred_at=r["occurred_at"],
                    ticket_id=r["ticket_id"],
                    partner_id=r["partner_id"],
                )
                for r in rows
            ]
        finally:
            self._close_if_needed(conn)

    def count_outbox_events(self, aggregate_id: Optional[str] = None) -> int:
        conn = self._connect()
        try:
            if aggregate_id is None:
                return int(conn.execute("SELECT COUNT(*) FROM event_outbox").fetchone()[0])
            return int(
                conn.execute(
                    "SELECT COUNT(*) FROM event_outbox WHERE aggregate_id = ?",
                    (aggregate_id,),
                ).fetchone()[0]
            )
        finally:
            self._close_if_needed(conn)

    async def link_entity(
        self,
        ticket_id: str,
        link: TicketEntityLink,
        *,
        expected_row_version: int,
        correlation_id: str,
        audit_entry: AuditLogEntry,
        outbox_payload: Dict[str, Any],
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Ticket:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            assert_lease_fence_tx(conn, lease_guard)
            row = conn.execute(
                "SELECT row_version FROM tickets WHERE id = ?",
                (ticket_id,),
            ).fetchone()
            if row is None:
                conn.rollback()
                raise EntityNotFoundError("Ticket not found: " + ticket_id)
            if int(row["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Ticket row_version mismatch")

            now = _utc_now()
            existing_link = conn.execute(
                """
                SELECT id FROM ticket_entity_links
                WHERE ticket_id = ?
                  AND entity_type = ?
                  AND entity_id = ?
                  AND COALESCE(line_id, '') = COALESCE(?, '')
                """,
                (ticket_id, link.entity_type.value, link.entity_id, link.line_id),
            ).fetchone()
            if existing_link is not None:
                snap = dict(link.snapshot or {})
                conn.execute(
                    """
                    UPDATE ticket_entity_links
                    SET partner_id = COALESCE(partner_id, ?),
                        external_ref = COALESCE(?, external_ref),
                        brand_id = COALESCE(brand_id, ?),
                        brand_name = COALESCE(brand_name, ?),
                        product_id = COALESCE(product_id, ?),
                        product_name = COALESCE(product_name, ?),
                        sku_id = COALESCE(sku_id, ?),
                        batch_number = COALESCE(batch_number, ?),
                        fulfilment_provider = COALESCE(fulfilment_provider, ?),
                        shipment_id = COALESCE(shipment_id, ?),
                        snapshot_json = ?
                    WHERE id = ?
                    """,
                    (
                        link.partner_id,
                        link.external_ref,
                        snap.get("brand_id"),
                        snap.get("brand_name"),
                        snap.get("product_id"),
                        snap.get("product_name"),
                        snap.get("sku_id"),
                        snap.get("batch_number"),
                        snap.get("fulfilment_provider"),
                        snap.get("shipment_id"),
                        json.dumps(snap, sort_keys=True),
                        existing_link["id"],
                    ),
                )
            else:
                snap = dict(link.snapshot or {})
                conn.execute(
                    """
                    INSERT INTO ticket_entity_links (
                        id, ticket_id, entity_type, entity_id,
                        partner_id, line_id, external_ref,
                        brand_id, brand_name, product_id, product_name,
                        sku_id, batch_number, fulfilment_provider, shipment_id,
                        snapshot_json, created_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        str(uuid.uuid4()),
                        ticket_id,
                        link.entity_type.value,
                        link.entity_id,
                        link.partner_id,
                        link.line_id,
                        link.external_ref,
                        snap.get("brand_id"),
                        snap.get("brand_name"),
                        snap.get("product_id"),
                        snap.get("product_name"),
                        snap.get("sku_id"),
                        snap.get("batch_number"),
                        snap.get("fulfilment_provider"),
                        snap.get("shipment_id"),
                        json.dumps(snap, sort_keys=True),
                        now,
                    ),
                )
            cur = conn.execute(
                """
                UPDATE tickets
                SET row_version = row_version + 1, updated_at = ?
                WHERE id = ? AND row_version = ?
                """,
                (now, ticket_id, expected_row_version),
            )
            if cur.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent ticket link_entity conflict")
            outbox = dict(outbox_payload)
            outbox.setdefault("id", str(uuid.uuid4()))
            outbox.setdefault("aggregate_type", "TICKET")
            outbox.setdefault("aggregate_id", ticket_id)
            outbox.setdefault("event_type", "TICKET_ENTITY_LINKED")
            outbox.setdefault(
                "dedupe_key",
                f"link:{ticket_id}:{link.entity_type.value}:{link.entity_id}:{expected_row_version}",
            )
            outbox.setdefault("correlation_id", correlation_id)
            outbox.setdefault("created_at", now)
            outbox.setdefault("payload", dict(outbox_payload))
            self._insert_audit_and_outbox(conn, audit_entry, outbox)
            ticket = self._load_ticket(conn, ticket_id)
            conn.commit()
            assert ticket is not None
            return ticket
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._close_if_needed(conn)

    async def reclassify_ticket(
        self,
        ticket_id: str,
        *,
        category_id: str,
        subcategory_id: Optional[str],
        domain_category: str,
        priority: Priority,
        expected_row_version: int,
        correlation_id: str,
        audit_entry: AuditLogEntry,
        outbox_payload: Dict[str, Any],
        classification: Optional[Dict[str, Any]] = None,
        severity: Optional[Severity] = None,
        safety_critical: Optional[bool] = None,
    ) -> Ticket:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            row = conn.execute(
                "SELECT row_version, assigned_queue_id FROM tickets WHERE id = ?",
                (ticket_id,),
            ).fetchone()
            if row is None:
                conn.rollback()
                raise EntityNotFoundError("Ticket not found: " + ticket_id)
            if int(row["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Ticket row_version mismatch")

            now = _utc_now()
            cur = conn.execute(
                """
                UPDATE tickets
                SET category_id = ?, subcategory_id = ?, domain_category = ?,
                    priority = ?,
                    severity = COALESCE(?, severity),
                    row_version = row_version + 1,
                    updated_at = ?
                WHERE id = ? AND row_version = ?
                """,
                (
                    category_id,
                    subcategory_id,
                    domain_category,
                    priority.value,
                    severity.value if severity is not None else None,
                    now,
                    ticket_id,
                    expected_row_version,
                ),
            )
            if cur.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent ticket reclassify conflict")

            queue_id = row["assigned_queue_id"]
            if classification is not None and queue_id:
                tbl = conn.execute(
                    "SELECT name FROM sqlite_master WHERE type='table' AND name='classification_results'"
                ).fetchone()
                if tbl is not None:
                    conn.execute(
                        """
                        INSERT INTO classification_results (
                            id, ticket_id, rule_id, rule_code, rule_version,
                            selected_queue_id, used_fallback, safety_override_applied,
                            reason, simulated, created_at
                        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                        """,
                        (
                            str(classification.get("id") or uuid.uuid4()),
                            ticket_id,
                            None,
                            str(classification.get("engine") or "MANUAL_OVERRIDE"),
                            1,
                            str(queue_id),
                            0,
                            1 if priority == Priority.P0 else 0,
                            str(audit_entry.diff.get("reason") or "Manual reclassification"),
                            0,
                            now,
                        ),
                    )

            outbox = dict(outbox_payload)
            outbox.setdefault("id", str(uuid.uuid4()))
            outbox.setdefault("aggregate_type", "TICKET")
            outbox.setdefault("aggregate_id", ticket_id)
            outbox.setdefault("event_type", "TICKET_RECLASSIFIED")
            outbox.setdefault(
                "dedupe_key",
                f"reclassify:{ticket_id}:{expected_row_version}",
            )
            outbox.setdefault("correlation_id", correlation_id)
            outbox.setdefault("created_at", now)
            outbox.setdefault("payload", dict(outbox_payload))
            self._insert_audit_and_outbox(conn, audit_entry, outbox)
            ticket = self._load_ticket(conn, ticket_id)
            conn.commit()
            assert ticket is not None
            return ticket
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._close_if_needed(conn)

    async def find_active_tickets_for_customer(
        self,
        customer_id: str,
        *,
        entity_refs: Optional[List[Tuple[str, str]]] = None,
        category_id: Optional[str] = None,
    ) -> List[Ticket]:
        conn = self._connect()
        try:
            rows = conn.execute(
                """
                SELECT id FROM tickets
                WHERE customer_id = ? AND status NOT IN ('RESOLVED', 'CLOSED')
                ORDER BY created_at DESC, rowid DESC
                """,
                (customer_id,),
            ).fetchall()
            wanted_entities = set(entity_refs or [])
            matches: List[Ticket] = []
            for r in rows:
                t = self._load_ticket(conn, r["id"])
                if t is None:
                    continue
                if wanted_entities:
                    t_pairs = {(lnk.entity_type.value, lnk.entity_id) for lnk in t.entity_links}
                    if t_pairs & wanted_entities:
                        matches.append(t)
                        continue
                if category_id is not None and t.category_id == category_id:
                    matches.append(t)
            return matches
        finally:
            self._close_if_needed(conn)

    async def record_audit_entry(self, audit_entry: AuditLogEntry) -> None:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            conn.execute(
                """
                INSERT INTO audit_log (
                    id, actor_id, actor_type, actor_role, action,
                    entity_type, entity_id, ticket_id, partner_id,
                    correlation_id, diff_json, occurred_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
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
                    json.dumps(audit_entry.diff, sort_keys=True),
                    audit_entry.occurred_at,
                ),
            )
            conn.commit()
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._close_if_needed(conn)
