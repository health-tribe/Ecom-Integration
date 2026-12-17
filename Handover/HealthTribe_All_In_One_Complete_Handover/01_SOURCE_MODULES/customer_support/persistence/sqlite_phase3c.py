"""SQLite Reference Repository for Phase 3C Notification Templates & Deliveries (Python 3.9)."""
import json
import sqlite3
from typing import Any, Dict, List, Optional, Tuple, Union

from customer_support.domain.enums import NotificationChannel, NotificationDeliveryState
from customer_support.domain.errors import (
    ConcurrencyConflictError,
    EntityNotFoundError,
    IdempotencyConflictError,
    ValidationError,
)
from customer_support.domain.models import AuditLogEntry, canonical_json_hash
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
    idempotency_key TEXT NOT NULL DEFAULT '',
    operation_id TEXT,
    attempts INTEGER NOT NULL DEFAULT 0,
    max_attempts INTEGER NOT NULL DEFAULT 4,
    next_attempt_at TEXT,
    claim_owner TEXT,
    lease_expires_at TEXT,
    fencing_token INTEGER NOT NULL DEFAULT 0,
    provider_message_id TEXT,
    provider_ack_status TEXT,
    delivery_confirmation_status TEXT,
    correlation_id TEXT,
    sanitized_error TEXT,
    deep_link_token TEXT,
    metadata_json TEXT NOT NULL DEFAULT '{}',
    row_version INTEGER NOT NULL DEFAULT 1,
    provider_name TEXT,
    callback_history_json TEXT NOT NULL DEFAULT '{}',
    created_at TEXT NOT NULL,
    sent_at TEXT,
    updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_notification_deliveries_due
    ON notification_deliveries (state, next_attempt_at);
CREATE INDEX IF NOT EXISTS idx_notification_deliveries_lease
    ON notification_deliveries (state, lease_expires_at);
CREATE INDEX IF NOT EXISTS idx_notification_deliveries_provider_msg
    ON notification_deliveries (provider_message_id);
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
            claim_owner=r["claim_owner"],
            lease_expires_at=r["lease_expires_at"],
            fencing_token=int(r["fencing_token"] or 0),
            operation_id=r["operation_id"],
            idempotency_key=r["idempotency_key"] or "",
            provider_ack_status=r["provider_ack_status"],
            delivery_confirmation_status=r["delivery_confirmation_status"],
            correlation_id=r["correlation_id"],
            row_version=int(r["row_version"] or 1),
            provider_name=r["provider_name"],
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
                    state, dedupe_key, idempotency_key, operation_id, attempts, max_attempts, next_attempt_at,
                    claim_owner, lease_expires_at, fencing_token,
                    provider_message_id, provider_ack_status, delivery_confirmation_status,
                    correlation_id, sanitized_error, deep_link_token,
                    metadata_json, row_version, provider_name, callback_history_json, created_at, sent_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
                    delivery.idempotency_key or delivery.dedupe_key,
                    delivery.operation_id,
                    delivery.attempts,
                    delivery.max_attempts,
                    delivery.next_attempt_at,
                    delivery.claim_owner,
                    delivery.lease_expires_at,
                    delivery.fencing_token,
                    delivery.provider_message_id,
                    delivery.provider_ack_status,
                    delivery.delivery_confirmation_status,
                    delivery.correlation_id,
                    delivery.sanitized_error,
                    delivery.deep_link_token,
                    json.dumps(delivery.metadata, sort_keys=True),
                    delivery.row_version,
                    delivery.provider_name,
                    "{}",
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

    async def get_delivery_by_provider_message_id(
        self, provider_message_id: str
    ) -> Optional[NotificationDelivery]:
        with self._connect() as conn:
            row = conn.execute(
                "SELECT * FROM notification_deliveries WHERE provider_message_id = ?",
                (provider_message_id,),
            ).fetchone()
            return self._row_to_deliv(row) if row is not None else None

    async def list_due_deliveries(self, *, now_utc: str, limit: int = 50) -> List[NotificationDelivery]:
        with self._connect() as conn:
            rows = conn.execute(
                """
                SELECT * FROM notification_deliveries
                 WHERE (
                     state IN ('PENDING', 'RETRY_PENDING')
                     AND (next_attempt_at IS NULL OR next_attempt_at <= ?)
                 ) OR (
                     state IN ('CLAIMED', 'DISPATCHING')
                     AND lease_expires_at IS NOT NULL
                     AND lease_expires_at <= ?
                 )
                 ORDER BY created_at ASC LIMIT ?
                """,
                (now_utc, now_utc, limit),
            ).fetchall()
            return [self._row_to_deliv(r) for r in rows]

    async def claim_due_deliveries(
        self,
        *,
        worker_id: str,
        lease_expires_at: str,
        now_utc: str,
        limit: int = 50,
    ) -> List[Tuple[NotificationDelivery, bool]]:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            rows = conn.execute(
                """
                SELECT * FROM notification_deliveries
                 WHERE (
                     state IN ('PENDING', 'RETRY_PENDING')
                     AND (next_attempt_at IS NULL OR next_attempt_at <= ?)
                 ) OR (
                     state IN ('CLAIMED', 'DISPATCHING')
                     AND lease_expires_at IS NOT NULL
                     AND lease_expires_at <= ?
                 )
                 ORDER BY created_at ASC LIMIT ?
                """,
                (now_utc, now_utc, limit),
            ).fetchall()
            claimed: List[Tuple[NotificationDelivery, bool]] = []
            for r in rows:
                reclaimed_dispatching = r["state"] == NotificationDeliveryState.DISPATCHING.value
                upd = conn.execute(
                    """
                    UPDATE notification_deliveries
                       SET state = 'CLAIMED',
                           claim_owner = ?,
                           lease_expires_at = ?,
                           fencing_token = fencing_token + 1,
                           row_version = row_version + 1,
                           updated_at = ?
                     WHERE id = ? AND row_version = ? AND state = ?
                    """,
                    (
                        worker_id,
                        lease_expires_at,
                        now_utc,
                        r["id"],
                        int(r["row_version"] or 1),
                        r["state"],
                    ),
                )
                if upd.rowcount == 1:
                    new_r = conn.execute(
                        "SELECT * FROM notification_deliveries WHERE id = ?", (r["id"],)
                    ).fetchone()
                    assert new_r is not None
                    claimed.append((self._row_to_deliv(new_r), reclaimed_dispatching))
            conn.commit()
            return claimed

    async def begin_delivery_dispatch(
        self,
        delivery_id: str,
        *,
        worker_id: str,
        expected_fencing_token: int,
        expected_row_version: int,
        operation_id: str,
        idempotency_key: str,
        updated_at: str,
        provider_name: Optional[str] = None,
    ) -> NotificationDelivery:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                "SELECT * FROM notification_deliveries WHERE id = ?", (delivery_id,)
            ).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Delivery record not found")
            if (
                cur["state"] != NotificationDeliveryState.CLAIMED.value
                or cur["claim_owner"] != worker_id
                or int(cur["fencing_token"] or 0) != expected_fencing_token
                or int(cur["row_version"] or 1) != expected_row_version
            ):
                conn.rollback()
                raise ConcurrencyConflictError("Stale worker lease/fencing token rejected before dispatch")
            if cur["lease_expires_at"] is not None and cur["lease_expires_at"] <= updated_at:
                conn.rollback()
                raise ConcurrencyConflictError("Notification worker claim lease expired before dispatch")
            upd = conn.execute(
                """
                UPDATE notification_deliveries
                   SET state = 'DISPATCHING',
                       attempts = attempts + 1,
                       operation_id = ?,
                       idempotency_key = ?,
                       provider_name = COALESCE(?, provider_name),
                       row_version = row_version + 1,
                       updated_at = ?
                 WHERE id = ? AND claim_owner = ? AND fencing_token = ? AND row_version = ? AND state = 'CLAIMED'
                """,
                (
                    operation_id,
                    idempotency_key,
                    provider_name,
                    updated_at,
                    delivery_id,
                    worker_id,
                    expected_fencing_token,
                    expected_row_version,
                ),
            )
            if upd.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent notification dispatch transition rejected")
            conn.commit()
            row = conn.execute(
                "SELECT * FROM notification_deliveries WHERE id = ?", (delivery_id,)
            ).fetchone()
            assert row is not None
            return self._row_to_deliv(row)

    async def finalize_delivery_outcome(
        self,
        delivery_id: str,
        *,
        worker_id: str,
        expected_fencing_token: int,
        expected_row_version: int,
        next_state: str,
        provider_message_id: Optional[str],
        provider_ack_status: Optional[str],
        delivery_confirmation_status: Optional[str],
        sanitized_error: Optional[str],
        next_attempt_at: Optional[str],
        sent_at: Optional[str],
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> NotificationDelivery:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                "SELECT * FROM notification_deliveries WHERE id = ?", (delivery_id,)
            ).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Delivery record not found")
            if cur["state"] in {
                NotificationDeliveryState.DELIVERED.value,
                NotificationDeliveryState.SENT.value,
                NotificationDeliveryState.ACCEPTED.value,
            }:
                conn.rollback()
                raise ConcurrencyConflictError(
                    f"Monotonic guard: cannot overwrite '{cur['state']}' with '{next_state}'"
                )
            if (
                cur["claim_owner"] != worker_id
                or int(cur["fencing_token"] or 0) != expected_fencing_token
                or int(cur["row_version"] or 1) != expected_row_version
                or cur["state"] not in {NotificationDeliveryState.CLAIMED.value, NotificationDeliveryState.DISPATCHING.value}
            ):
                conn.rollback()
                raise ConcurrencyConflictError("Stale notification worker lease or version conflict rejected")

            final_state = next_state
            if final_state in {NotificationDeliveryState.RETRY_PENDING.value, NotificationDeliveryState.FAILED.value}:
                if int(cur["attempts"] or 0) >= int(cur["max_attempts"] or 4):
                    final_state = NotificationDeliveryState.DEAD_LETTER.value

            upd = conn.execute(
                """
                UPDATE notification_deliveries
                   SET state = ?,
                       provider_message_id = COALESCE(?, provider_message_id),
                       provider_ack_status = COALESCE(?, provider_ack_status),
                       delivery_confirmation_status = COALESCE(?, delivery_confirmation_status),
                       sanitized_error = ?,
                       next_attempt_at = ?,
                       sent_at = COALESCE(?, sent_at),
                       claim_owner = NULL,
                       lease_expires_at = NULL,
                       row_version = row_version + 1,
                       updated_at = ?
                 WHERE id = ? AND claim_owner = ? AND fencing_token = ? AND row_version = ?
                """,
                (
                    final_state,
                    provider_message_id,
                    provider_ack_status,
                    delivery_confirmation_status,
                    sanitized_error[:400] if sanitized_error else None,
                    next_attempt_at,
                    sent_at,
                    updated_at,
                    delivery_id,
                    worker_id,
                    expected_fencing_token,
                    expected_row_version,
                ),
            )
            if upd.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent update conflicted during delivery finalization")
            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM notification_deliveries WHERE id = ?", (delivery_id,)
            ).fetchone()
            assert row is not None
            return self._row_to_deliv(row)

    async def apply_delivery_callback(
        self,
        *,
        delivery_id: Optional[str],
        provider_name: str,
        provider_message_id: Optional[str],
        operation_id: Optional[str],
        attempt_number: int,
        target_state: str,
        callback_event_id: Optional[str],
        sanitized_error: Optional[str],
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> Tuple[NotificationDelivery, bool]:
        progress_rank = {
            NotificationDeliveryState.SUBMITTED.value: 1,
            NotificationDeliveryState.ACCEPTED.value: 2,
            NotificationDeliveryState.SENT.value: 3,
            NotificationDeliveryState.DELIVERED.value: 4,
        }
        clean_provider = (provider_name or "").strip()
        if not clean_provider:
            raise ValidationError("Callback provider_name is required")
        if type(attempt_number) is not int or attempt_number < 1:
            raise ValidationError("Callback attempt_number must be a positive integer")

        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            if delivery_id is not None:
                cur = conn.execute(
                    "SELECT * FROM notification_deliveries WHERE id = ?", (delivery_id,)
                ).fetchone()
            elif provider_message_id is not None:
                cur = conn.execute(
                    "SELECT * FROM notification_deliveries WHERE provider_message_id = ?",
                    (provider_message_id,),
                ).fetchone()
            else:
                conn.rollback()
                raise ValidationError("delivery_id or provider_message_id required for callback")
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Delivery record not found")

            cur_state = cur["state"]
            cur_attempts = int(cur["attempts"] or 0)
            cur_op = cur["operation_id"]
            cur_msg = cur["provider_message_id"]
            cur_prov = cur["provider_name"]

            # 1. Dispatch proof required: never advance PENDING/CLAIMED/RETRY_PENDING or un-attempted rows!
            if cur_attempts < 1 or not cur_op or cur_state not in {
                NotificationDeliveryState.DISPATCHING.value,
                NotificationDeliveryState.SUBMITTED.value,
                NotificationDeliveryState.ACCEPTED.value,
                NotificationDeliveryState.SENT.value,
                NotificationDeliveryState.DELIVERED.value,
                NotificationDeliveryState.UNCERTAIN.value,
            }:
                conn.rollback()
                raise ConcurrencyConflictError(
                    f"Callback rejected: notification has no valid dispatch proof (state={cur_state}, attempts={cur_attempts})"
                )

            # 2. Provider identity must match the dispatch record
            if cur_prov is not None and clean_provider.upper() != str(cur_prov).strip().upper():
                conn.rollback()
                raise ConcurrencyConflictError("Callback provider identity mismatch")

            # 3. Attempt number must match active dispatched attempt (reject stale < and future >)
            if attempt_number != cur_attempts:
                conn.rollback()
                raise ConcurrencyConflictError(
                    f"Callback attempt_number {attempt_number} does not match dispatched attempt {cur_attempts}"
                )

            # 4. Dispatch / provider correlation proof
            if operation_id is not None and operation_id != cur_op:
                conn.rollback()
                raise ConcurrencyConflictError("Callback operation_id mismatch")
            if cur_msg is not None:
                if provider_message_id != cur_msg:
                    conn.rollback()
                    raise ConcurrencyConflictError("Callback provider_message_id missing or mismatched")
            else:
                # Provider legitimately omitted provider_message_id -> require verified operation_id correlation
                if operation_id is None or operation_id != cur_op:
                    conn.rollback()
                    raise ConcurrencyConflictError(
                        "Callback requires verified operation_id when provider_message_id is absent"
                    )

            # 5. Callback event idempotency vs conflicting replay detection
            cb_hist: Dict[str, str] = json.loads(cur["callback_history_json"] or "{}")
            cb_hash = canonical_json_hash(
                {
                    "delivery_id": cur["id"],
                    "provider_name": clean_provider.upper(),
                    "provider_message_id": provider_message_id,
                    "operation_id": operation_id,
                    "attempt_number": attempt_number,
                    "target_state": target_state,
                }
            )
            if callback_event_id:
                prior_hash = cb_hist.get(callback_event_id)
                if prior_hash is not None:
                    if prior_hash != cb_hash:
                        conn.rollback()
                        raise IdempotencyConflictError(
                            f"Conflicting replay for callback_event_id '{callback_event_id}'"
                        )
                    conn.rollback()
                    return self._row_to_deliv(cur), False

            if cur_state == NotificationDeliveryState.DELIVERED.value:
                if target_state == NotificationDeliveryState.DELIVERED.value:
                    if callback_event_id:
                        cb_hist[callback_event_id] = cb_hash
                        conn.execute(
                            "UPDATE notification_deliveries SET callback_history_json = ? WHERE id = ?",
                            (json.dumps(cb_hist, sort_keys=True), cur["id"]),
                        )
                        conn.commit()
                        row = conn.execute("SELECT * FROM notification_deliveries WHERE id = ?", (cur["id"],)).fetchone()
                        assert row is not None
                        return self._row_to_deliv(row), False
                    conn.rollback()
                    return self._row_to_deliv(cur), False
                conn.rollback()
                raise ConcurrencyConflictError(
                    f"Monotonic guard: cannot overwrite DELIVERED notification with '{target_state}'"
                )

            if callback_event_id:
                cb_hist[callback_event_id] = cb_hash
            cb_json = json.dumps(cb_hist, sort_keys=True)

            if target_state in progress_rank:
                cur_rank = progress_rank.get(cur_state, 0)
                nxt_rank = progress_rank[target_state]
                if cur_state == target_state:
                    conn.rollback()
                    return self._row_to_deliv(cur), False
                if nxt_rank < cur_rank:
                    conn.rollback()
                    raise ConcurrencyConflictError(
                        f"Out-of-order callback '{target_state}' rejected behind '{cur_state}'"
                    )
                conf_status = (
                    "CONFIRMED_DELIVERED"
                    if target_state == NotificationDeliveryState.DELIVERED.value
                    else cur["delivery_confirmation_status"]
                )
                conn.execute(
                    """
                    UPDATE notification_deliveries
                       SET state = ?,
                           provider_message_id = COALESCE(?, provider_message_id),
                           delivery_confirmation_status = ?,
                           callback_history_json = ?,
                           claim_owner = NULL,
                           lease_expires_at = NULL,
                           row_version = row_version + 1,
                           updated_at = ?
                     WHERE id = ?
                    """,
                    (target_state, provider_message_id, conf_status, cb_json, updated_at, cur["id"]),
                )
            elif target_state in {
                NotificationDeliveryState.FAILED.value,
                NotificationDeliveryState.DEAD_LETTER.value,
            }:
                if cur_state not in {
                    NotificationDeliveryState.SUBMITTED.value,
                    NotificationDeliveryState.ACCEPTED.value,
                    NotificationDeliveryState.SENT.value,
                    NotificationDeliveryState.UNCERTAIN.value,
                    NotificationDeliveryState.DISPATCHING.value,
                }:
                    conn.rollback()
                    raise ConcurrencyConflictError(
                        f"Invalid callback failure transition from '{cur_state}'"
                    )
                conn.execute(
                    """
                    UPDATE notification_deliveries
                       SET state = ?,
                           delivery_confirmation_status = 'DELIVERY_FAILED',
                           sanitized_error = ?,
                           callback_history_json = ?,
                           claim_owner = NULL,
                           lease_expires_at = NULL,
                           row_version = row_version + 1,
                           updated_at = ?
                     WHERE id = ?
                    """,
                    (
                        target_state,
                        sanitized_error[:400] if sanitized_error else "Provider delivery failure callback",
                        cb_json,
                        updated_at,
                        cur["id"],
                    ),
                )
            else:
                conn.rollback()
                raise ConcurrencyConflictError(f"Unsupported callback target state '{target_state}'")

            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM notification_deliveries WHERE id = ?", (cur["id"],)
            ).fetchone()
            assert row is not None
            return self._row_to_deliv(row), True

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
                NotificationDeliveryState.UNCERTAIN.value,
            }:
                conn.rollback()
                raise ConcurrencyConflictError(
                    f"Only FAILED, DEAD_LETTER, or UNCERTAIN notifications can be replayed (current: {cur['state']})"
                )
            conn.execute(
                """
                UPDATE notification_deliveries
                   SET state = 'PENDING',
                       attempts = 0,
                       next_attempt_at = ?,
                       claim_owner = NULL,
                       lease_expires_at = NULL,
                       sanitized_error = NULL,
                       row_version = row_version + 1,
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
