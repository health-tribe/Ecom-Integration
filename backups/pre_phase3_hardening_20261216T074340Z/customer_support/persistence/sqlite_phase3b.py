"""SQLite Reference Repository for Phase 3B Ticket Attachments & Staged Evidence (Python 3.9)."""
import json
import sqlite3
import uuid
from typing import Any, Dict, List, Optional, Tuple, Union

from customer_support.domain.enums import AttachmentVisibility, ScanStatus
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    ConcurrencyConflictError,
    EntityNotFoundError,
    OwnershipMismatchError,
    PolicyViolationError,
    SessionInvalidError,
)
from customer_support.domain.models import AuditLogEntry
from customer_support.domain.phase3b_models import StagedAttachment, TicketAttachment
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


PHASE3B_SQLITE_SCHEMA = """
CREATE TABLE IF NOT EXISTS ticket_attachments (
    id TEXT PRIMARY KEY,
    ticket_id TEXT NOT NULL REFERENCES tickets(id),
    message_id TEXT REFERENCES ticket_messages(id),
    partner_case_id TEXT REFERENCES partner_cases(id),
    partner_id TEXT,
    uploaded_by_id TEXT NOT NULL,
    uploaded_by_type TEXT NOT NULL,
    object_key TEXT NOT NULL UNIQUE,
    filename TEXT NOT NULL,
    sha256 TEXT NOT NULL,
    mime_type TEXT NOT NULL,
    size_bytes INTEGER NOT NULL CHECK (size_bytes > 0),
    scan_status TEXT NOT NULL DEFAULT 'QUARANTINED',
    visibility TEXT NOT NULL,
    legal_hold INTEGER NOT NULL DEFAULT 0,
    session_epoch TEXT,
    created_at TEXT NOT NULL,
    expires_at TEXT,
    updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_ticket_attachments_ticket
    ON ticket_attachments (ticket_id, scan_status);
CREATE INDEX IF NOT EXISTS idx_ticket_attachments_cleanup
    ON ticket_attachments (scan_status, created_at);

CREATE TABLE IF NOT EXISTS staged_attachments (
    id TEXT PRIMARY KEY,
    customer_id TEXT NOT NULL,
    session_epoch TEXT NOT NULL,
    object_key TEXT NOT NULL UNIQUE,
    filename TEXT NOT NULL,
    sha256 TEXT NOT NULL,
    mime_type TEXT NOT NULL,
    size_bytes INTEGER NOT NULL CHECK (size_bytes > 0),
    scan_status TEXT NOT NULL DEFAULT 'QUARANTINED',
    visibility TEXT NOT NULL,
    promoted_ticket_id TEXT REFERENCES tickets(id),
    promoted_at TEXT,
    created_at TEXT NOT NULL,
    expires_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_staged_attachments_customer
    ON staged_attachments (customer_id, created_at DESC);
"""


class SQLitePhase3BRepository:
    """Atomic SQLite reference persistence for ticket evidence, quarantine & session-bound staging."""

    is_test_only = True

    def __init__(self, core_repo: SQLiteReferenceTicketRepository) -> None:
        self._core = core_repo
        with self._core._connect() as conn:
            conn.executescript(PHASE3B_SQLITE_SCHEMA)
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
    def _insert_outbox(conn: sqlite3.Connection, outbox_payload: Dict[str, Any]) -> None:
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

    @staticmethod
    def _row_to_att(r: sqlite3.Row) -> TicketAttachment:
        return TicketAttachment(
            id=r["id"],
            ticket_id=r["ticket_id"],
            message_id=r["message_id"],
            partner_case_id=r["partner_case_id"],
            partner_id=r["partner_id"],
            uploaded_by_id=r["uploaded_by_id"],
            uploaded_by_type=r["uploaded_by_type"],
            object_key=r["object_key"],
            filename=r["filename"],
            sha256=r["sha256"],
            mime_type=r["mime_type"],
            size_bytes=int(r["size_bytes"]),
            scan_status=ScanStatus(r["scan_status"]),
            visibility=AttachmentVisibility(r["visibility"]),
            legal_hold=bool(r["legal_hold"]),
            session_epoch=r["session_epoch"],
            created_at=r["created_at"],
            expires_at=r["expires_at"],
            updated_at=r["updated_at"],
        )

    @staticmethod
    def _row_to_staged(r: sqlite3.Row) -> StagedAttachment:
        return StagedAttachment(
            id=r["id"],
            customer_id=r["customer_id"],
            session_epoch=r["session_epoch"],
            object_key=r["object_key"],
            filename=r["filename"],
            sha256=r["sha256"],
            mime_type=r["mime_type"],
            size_bytes=int(r["size_bytes"]),
            scan_status=ScanStatus(r["scan_status"]),
            visibility=AttachmentVisibility(r["visibility"]),
            promoted_ticket_id=r["promoted_ticket_id"],
            promoted_at=r["promoted_at"],
            created_at=r["created_at"],
            expires_at=r["expires_at"],
        )

    async def create_attachment(
        self,
        attachment: TicketAttachment,
        *,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Dict[str, Any],
    ) -> TicketAttachment:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            conn.execute(
                """
                INSERT INTO ticket_attachments (
                    id, ticket_id, message_id, partner_case_id, partner_id,
                    uploaded_by_id, uploaded_by_type, object_key, filename,
                    sha256, mime_type, size_bytes, scan_status, visibility,
                    legal_hold, session_epoch, created_at, expires_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    attachment.id,
                    attachment.ticket_id,
                    attachment.message_id,
                    attachment.partner_case_id,
                    attachment.partner_id,
                    attachment.uploaded_by_id,
                    attachment.uploaded_by_type,
                    attachment.object_key,
                    attachment.filename,
                    attachment.sha256,
                    attachment.mime_type,
                    attachment.size_bytes,
                    attachment.scan_status.value,
                    attachment.visibility.value,
                    1 if attachment.legal_hold else 0,
                    attachment.session_epoch,
                    attachment.created_at,
                    attachment.expires_at,
                    attachment.updated_at,
                ),
            )
            self._insert_audit(conn, audit_entry)
            self._insert_outbox(conn, outbox_payload)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM ticket_attachments WHERE id = ?", (attachment.id,)
            ).fetchone()
            assert row is not None
            return self._row_to_att(row)

    async def get_attachment(self, attachment_id: str) -> Optional[TicketAttachment]:
        with self._connect() as conn:
            row = conn.execute(
                "SELECT * FROM ticket_attachments WHERE id = ?", (attachment_id,)
            ).fetchone()
            return self._row_to_att(row) if row is not None else None

    async def list_ticket_attachments(self, ticket_id: str) -> List[TicketAttachment]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT * FROM ticket_attachments WHERE ticket_id = ? ORDER BY created_at ASC",
                (ticket_id,),
            ).fetchall()
            return [self._row_to_att(r) for r in rows]

    async def update_attachment_scan_status(
        self,
        attachment_id: str,
        *,
        scan_status: str,
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Dict[str, Any],
    ) -> TicketAttachment:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                "SELECT * FROM ticket_attachments WHERE id = ?", (attachment_id,)
            ).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Attachment not found")
            if cur["scan_status"] == ScanStatus.DELETED.value:
                conn.rollback()
                raise ConcurrencyConflictError("Cannot modify deleted attachment")
            conn.execute(
                "UPDATE ticket_attachments SET scan_status = ?, updated_at = ? WHERE id = ?",
                (scan_status, updated_at, attachment_id),
            )
            self._insert_audit(conn, audit_entry)
            self._insert_outbox(conn, outbox_payload)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM ticket_attachments WHERE id = ?", (attachment_id,)
            ).fetchone()
            assert row is not None
            return self._row_to_att(row)

    async def set_legal_hold(
        self,
        attachment_id: str,
        *,
        legal_hold: bool,
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> TicketAttachment:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                "SELECT id FROM ticket_attachments WHERE id = ?", (attachment_id,)
            ).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Attachment not found")
            conn.execute(
                "UPDATE ticket_attachments SET legal_hold = ?, updated_at = ? WHERE id = ?",
                (1 if legal_hold else 0, updated_at, attachment_id),
            )
            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM ticket_attachments WHERE id = ?", (attachment_id,)
            ).fetchone()
            assert row is not None
            return self._row_to_att(row)

    async def mark_attachment_deleted(
        self,
        attachment_id: str,
        *,
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> TicketAttachment:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                "SELECT * FROM ticket_attachments WHERE id = ?", (attachment_id,)
            ).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Attachment not found")
            if int(cur["legal_hold"]) == 1:
                conn.rollback()
                raise PolicyViolationError(
                    "Attachment is under legal hold and cannot be deleted or purged"
                )
            conn.execute(
                "UPDATE ticket_attachments SET scan_status = 'DELETED', updated_at = ? WHERE id = ?",
                (updated_at, attachment_id),
            )
            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM ticket_attachments WHERE id = ?", (attachment_id,)
            ).fetchone()
            assert row is not None
            return self._row_to_att(row)

    async def record_download_audit(
        self,
        *,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> None:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            self._insert_audit(conn, audit_entry)
            conn.commit()

    async def create_staged_attachment(
        self,
        staged: StagedAttachment,
        *,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> StagedAttachment:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            conn.execute(
                """
                INSERT INTO staged_attachments (
                    id, customer_id, session_epoch, object_key, filename,
                    sha256, mime_type, size_bytes, scan_status, visibility,
                    promoted_ticket_id, promoted_at, created_at, expires_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL, ?, ?)
                """,
                (
                    staged.id,
                    staged.customer_id,
                    staged.session_epoch,
                    staged.object_key,
                    staged.filename,
                    staged.sha256,
                    staged.mime_type,
                    staged.size_bytes,
                    staged.scan_status.value,
                    staged.visibility.value,
                    staged.created_at,
                    staged.expires_at,
                ),
            )
            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM staged_attachments WHERE id = ?", (staged.id,)
            ).fetchone()
            assert row is not None
            return self._row_to_staged(row)

    async def get_staged_attachment(self, staged_id: str) -> Optional[StagedAttachment]:
        with self._connect() as conn:
            row = conn.execute(
                "SELECT * FROM staged_attachments WHERE id = ?", (staged_id,)
            ).fetchone()
            return self._row_to_staged(row) if row is not None else None

    async def update_staged_scan_status(
        self, staged_id: str, *, scan_status: str
    ) -> StagedAttachment:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                "SELECT id FROM staged_attachments WHERE id = ?", (staged_id,)
            ).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Staged attachment not found")
            conn.execute(
                "UPDATE staged_attachments SET scan_status = ? WHERE id = ?",
                (scan_status, staged_id),
            )
            conn.commit()
            row = conn.execute(
                "SELECT * FROM staged_attachments WHERE id = ?", (staged_id,)
            ).fetchone()
            assert row is not None
            return self._row_to_staged(row)

    async def promote_staged_attachments(
        self,
        staged_ids: Tuple[str, ...],
        *,
        ticket_id: str,
        customer_id: str,
        session_epoch: str,
        now_utc: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> List[TicketAttachment]:
        if not staged_ids:
            return []
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            promoted: List[TicketAttachment] = []
            for sid in staged_ids:
                sr = conn.execute(
                    "SELECT * FROM staged_attachments WHERE id = ?", (sid,)
                ).fetchone()
                if sr is None:
                    conn.rollback()
                    raise EntityNotFoundError(f"Staged attachment '{sid}' not found")
                if sr["customer_id"] != customer_id:
                    conn.rollback()
                    raise OwnershipMismatchError("Staged attachment belongs to another customer")
                if sr["session_epoch"] != session_epoch:
                    conn.rollback()
                    raise SessionInvalidError(
                        "Staged attachment session_epoch mismatch; re-upload under current session"
                    )
                if sr["expires_at"] < now_utc and sr["promoted_ticket_id"] is None:
                    conn.rollback()
                    raise ConcurrencyConflictError(f"Staged attachment '{sid}' expired before ticket creation")
                if sr["promoted_ticket_id"] is not None:
                    if sr["promoted_ticket_id"] != ticket_id:
                        conn.rollback()
                        raise ConcurrencyConflictError("Staged attachment already promoted to another ticket")
                    existing_att = conn.execute(
                        "SELECT * FROM ticket_attachments WHERE object_key = ?",
                        (sr["object_key"],),
                    ).fetchone()
                    if existing_att is not None:
                        promoted.append(self._row_to_att(existing_att))
                    continue

                att_id = f"att_{uuid.uuid4().hex[:14]}"
                conn.execute(
                    """
                    INSERT INTO ticket_attachments (
                        id, ticket_id, message_id, partner_case_id, partner_id,
                        uploaded_by_id, uploaded_by_type, object_key, filename,
                        sha256, mime_type, size_bytes, scan_status, visibility,
                        legal_hold, session_epoch, created_at, expires_at, updated_at
                    ) VALUES (?, ?, NULL, NULL, NULL, ?, 'CUSTOMER', ?, ?, ?, ?, ?, ?, ?, 0, ?, ?, NULL, ?)
                    """,
                    (
                        att_id,
                        ticket_id,
                        customer_id,
                        sr["object_key"],
                        sr["filename"],
                        sr["sha256"],
                        sr["mime_type"],
                        sr["size_bytes"],
                        sr["scan_status"],
                        sr["visibility"],
                        session_epoch,
                        sr["created_at"],
                        now_utc,
                    ),
                )
                conn.execute(
                    "UPDATE staged_attachments SET promoted_ticket_id = ?, promoted_at = ? WHERE id = ?",
                    (ticket_id, now_utc, sid),
                )
                att_row = conn.execute(
                    "SELECT * FROM ticket_attachments WHERE id = ?", (att_id,)
                ).fetchone()
                assert att_row is not None
                promoted.append(self._row_to_att(att_row))

            self._insert_audit(conn, audit_entry)
            conn.commit()
            return promoted

    async def purge_expired_orphans(self, *, now_utc: str) -> Dict[str, int]:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur_att = conn.execute(
                """
                UPDATE ticket_attachments
                   SET scan_status = 'DELETED', updated_at = ?
                 WHERE legal_hold = 0
                   AND scan_status IN ('QUARANTINED', 'UPLOAD_FAILED')
                   AND expires_at IS NOT NULL
                   AND expires_at < ?
                """,
                (now_utc, now_utc),
            )
            cur_staged = conn.execute(
                """
                DELETE FROM staged_attachments
                 WHERE promoted_ticket_id IS NULL AND expires_at < ?
                """,
                (now_utc,),
            )
            conn.commit()
            return {
                "attachments_purged": cur_att.rowcount or 0,
                "staged_purged": cur_staged.rowcount or 0,
            }
