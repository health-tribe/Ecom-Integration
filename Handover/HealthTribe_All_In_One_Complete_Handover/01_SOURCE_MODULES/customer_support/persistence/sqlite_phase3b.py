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
from customer_support.persistence.sqlite_reference import (
    SQLiteReferenceTicketRepository,
    assert_lease_fence_tx,
)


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
    object_version TEXT NOT NULL DEFAULT '',
    filename TEXT NOT NULL,
    sha256 TEXT NOT NULL,
    mime_type TEXT NOT NULL,
    size_bytes INTEGER NOT NULL CHECK (size_bytes > 0),
    scan_status TEXT NOT NULL DEFAULT 'QUARANTINED',
    scan_job_id TEXT,
    scan_attempt INTEGER NOT NULL DEFAULT 0,
    verified_object_version TEXT,
    verified_sha256 TEXT,
    scanner_actor_id TEXT,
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
    object_version TEXT NOT NULL DEFAULT '',
    filename TEXT NOT NULL,
    sha256 TEXT NOT NULL,
    mime_type TEXT NOT NULL,
    size_bytes INTEGER NOT NULL CHECK (size_bytes > 0),
    scan_status TEXT NOT NULL DEFAULT 'QUARANTINED',
    scan_job_id TEXT,
    scan_attempt INTEGER NOT NULL DEFAULT 0,
    visibility TEXT NOT NULL,
    intended_ticket_id TEXT REFERENCES tickets(id),
    intended_session_epoch TEXT,
    promotion_state TEXT NOT NULL DEFAULT 'NONE',
    promotion_attempts INTEGER NOT NULL DEFAULT 0,
    next_promotion_attempt_at TEXT,
    promotion_error TEXT,
    legal_hold INTEGER NOT NULL DEFAULT 0,
    promoted_ticket_id TEXT REFERENCES tickets(id),
    promoted_at TEXT,
    created_at TEXT NOT NULL,
    expires_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_staged_attachments_customer
    ON staged_attachments (customer_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_staged_attachments_promotion
    ON staged_attachments (promotion_state, next_promotion_attempt_at);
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
            object_version=r["object_version"] or "",
            scan_job_id=r["scan_job_id"],
            scan_attempt=int(r["scan_attempt"] or 0),
            verified_object_version=r["verified_object_version"],
            verified_sha256=r["verified_sha256"],
            scanner_actor_id=r["scanner_actor_id"],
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
            object_version=r["object_version"] or "",
            scan_job_id=r["scan_job_id"],
            scan_attempt=int(r["scan_attempt"] or 0),
            intended_ticket_id=r["intended_ticket_id"],
            intended_session_epoch=r["intended_session_epoch"],
            promotion_state=str(r["promotion_state"] or "NONE"),
            promotion_attempts=int(r["promotion_attempts"] or 0),
            next_promotion_attempt_at=r["next_promotion_attempt_at"],
            promotion_error=r["promotion_error"],
            legal_hold=bool(r["legal_hold"]),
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
                    uploaded_by_id, uploaded_by_type, object_key, object_version, filename,
                    sha256, mime_type, size_bytes, scan_status, scan_job_id, scan_attempt,
                    verified_object_version, verified_sha256, scanner_actor_id,
                    visibility, legal_hold, session_epoch, created_at, expires_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
                    attachment.object_version,
                    attachment.filename,
                    attachment.sha256,
                    attachment.mime_type,
                    attachment.size_bytes,
                    attachment.scan_status.value,
                    attachment.scan_job_id,
                    attachment.scan_attempt,
                    attachment.verified_object_version,
                    attachment.verified_sha256,
                    attachment.scanner_actor_id,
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
        object_version: Optional[str] = None,
        scan_job_id: Optional[str] = None,
        scan_attempt: Optional[int] = None,
        verified_object_version: Optional[str] = None,
        verified_sha256: Optional[str] = None,
        scanner_actor_id: Optional[str] = None,
        require_expected_binding: Optional[Dict[str, Any]] = None,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> TicketAttachment:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            assert_lease_fence_tx(conn, lease_guard)
            cur = conn.execute(
                "SELECT * FROM ticket_attachments WHERE id = ?", (attachment_id,)
            ).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Attachment not found")
            if cur["scan_status"] == ScanStatus.DELETED.value:
                conn.rollback()
                raise ConcurrencyConflictError("Cannot modify deleted attachment")

            if require_expected_binding is not None:
                exp_key = require_expected_binding["object_key"]
                exp_ver = require_expected_binding["object_version"]
                exp_sha = require_expected_binding["sha256"]
                exp_size = int(require_expected_binding["size_bytes"])
                exp_job = require_expected_binding["scan_job_id"]
                exp_att = int(require_expected_binding["scan_attempt"])
                if cur["object_key"] != exp_key:
                    conn.rollback()
                    raise ConcurrencyConflictError("Scanner callback object_key mismatch")
                if (cur["object_version"] or "") != exp_ver:
                    conn.rollback()
                    raise ConcurrencyConflictError("Scanner callback object_version mismatch (stale or replaced object)")
                if cur["sha256"] != exp_sha or int(cur["size_bytes"]) != exp_size:
                    conn.rollback()
                    raise ConcurrencyConflictError("Scanner callback sha256 or size_bytes mismatch")
                if not cur["scan_job_id"] or cur["scan_job_id"] != exp_job:
                    conn.rollback()
                    raise ConcurrencyConflictError("Scanner callback scan_job_id mismatch")
                if int(cur["scan_attempt"] or 0) != exp_att:
                    conn.rollback()
                    raise ConcurrencyConflictError("Stale or replayed scan_attempt rejected")
                if cur["scan_status"] != ScanStatus.QUARANTINED.value:
                    conn.rollback()
                    raise ConcurrencyConflictError(
                        f"Duplicate or conflicting scan verdict rejected in status '{cur['scan_status']}'"
                    )
                upd_cur = conn.execute(
                    """
                    UPDATE ticket_attachments
                       SET scan_status = ?,
                           verified_object_version = ?,
                           verified_sha256 = ?,
                           scanner_actor_id = ?,
                           updated_at = ?
                     WHERE id = ?
                       AND object_key = ?
                       AND object_version = ?
                       AND sha256 = ?
                       AND size_bytes = ?
                       AND scan_job_id = ?
                       AND scan_attempt = ?
                       AND scan_status = 'QUARANTINED'
                    """,
                    (
                        scan_status,
                        verified_object_version,
                        verified_sha256,
                        scanner_actor_id,
                        updated_at,
                        attachment_id,
                        exp_key,
                        exp_ver,
                        exp_sha,
                        exp_size,
                        exp_job,
                        exp_att,
                    ),
                )
                if upd_cur.rowcount != 1:
                    conn.rollback()
                    raise ConcurrencyConflictError("Concurrent or stale scan verdict rejected by CAS")
            else:
                conn.execute(
                    """
                    UPDATE ticket_attachments
                       SET scan_status = ?,
                           object_version = COALESCE(?, object_version),
                           scan_job_id = COALESCE(?, scan_job_id),
                           scan_attempt = COALESCE(?, scan_attempt),
                           verified_object_version = ?,
                           verified_sha256 = ?,
                           scanner_actor_id = COALESCE(?, scanner_actor_id),
                           updated_at = ?
                     WHERE id = ?
                    """,
                    (
                        scan_status,
                        object_version,
                        scan_job_id,
                        scan_attempt,
                        verified_object_version,
                        verified_sha256,
                        scanner_actor_id,
                        updated_at,
                        attachment_id,
                    ),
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
                    id, customer_id, session_epoch, object_key, object_version, filename,
                    sha256, mime_type, size_bytes, scan_status, scan_job_id, scan_attempt,
                    visibility, intended_ticket_id, intended_session_epoch,
                    promotion_state, promotion_attempts, next_promotion_attempt_at, promotion_error,
                    legal_hold, promoted_ticket_id, promoted_at, created_at, expires_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL, ?, ?)
                """,
                (
                    staged.id,
                    staged.customer_id,
                    staged.session_epoch,
                    staged.object_key,
                    staged.object_version,
                    staged.filename,
                    staged.sha256,
                    staged.mime_type,
                    staged.size_bytes,
                    staged.scan_status.value,
                    staged.scan_job_id,
                    staged.scan_attempt,
                    staged.visibility.value,
                    staged.intended_ticket_id,
                    staged.intended_session_epoch,
                    staged.promotion_state,
                    staged.promotion_attempts,
                    staged.next_promotion_attempt_at,
                    staged.promotion_error,
                    1 if staged.legal_hold else 0,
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
        self,
        staged_id: str,
        *,
        scan_status: str,
        object_version: Optional[str] = None,
        scan_job_id: Optional[str] = None,
        scan_attempt: Optional[int] = None,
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
                """
                UPDATE staged_attachments
                   SET scan_status = ?,
                       object_version = COALESCE(?, object_version),
                       scan_job_id = COALESCE(?, scan_job_id),
                       scan_attempt = COALESCE(?, scan_attempt)
                 WHERE id = ?
                """,
                (scan_status, object_version, scan_job_id, scan_attempt, staged_id),
            )
            conn.commit()
            row = conn.execute(
                "SELECT * FROM staged_attachments WHERE id = ?", (staged_id,)
            ).fetchone()
            assert row is not None
            return self._row_to_staged(row)

    async def set_staged_legal_hold(
        self,
        staged_id: str,
        *,
        legal_hold: bool,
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
                "UPDATE staged_attachments SET legal_hold = ? WHERE id = ?",
                (1 if legal_hold else 0, staged_id),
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
        session_epoch: Optional[str],
        now_utc: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        allow_bound_recovery: bool = False,
        post_item_hook: Optional[Any] = None,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> List[TicketAttachment]:
        if not staged_ids:
            return []
        promoted: List[TicketAttachment] = []
        with self._connect() as conn:
            # First verify ticket existence cleanly
            trow = conn.execute("SELECT id, customer_id FROM tickets WHERE id = ?", (ticket_id,)).fetchone()
            if trow is None:
                raise EntityNotFoundError(f"Ticket '{ticket_id}' not found")
            if trow["customer_id"] != customer_id:
                raise OwnershipMismatchError("Staged promotion customer_id mismatch with ticket")

            for idx, sid in enumerate(staged_ids):
                conn.execute("BEGIN IMMEDIATE")
                assert_lease_fence_tx(conn, lease_guard)
                sr = conn.execute(
                    "SELECT * FROM staged_attachments WHERE id = ?", (sid,)
                ).fetchone()
                if sr is None:
                    conn.rollback()
                    raise EntityNotFoundError(f"Staged attachment '{sid}' not found")
                if sr["customer_id"] != customer_id:
                    conn.rollback()
                    raise OwnershipMismatchError("Staged attachment belongs to another customer")
                bound_tid = sr["intended_ticket_id"]
                if bound_tid is not None and bound_tid != ticket_id:
                    conn.rollback()
                    raise ConcurrencyConflictError("Staged attachment reserved for a different ticket")
                if not allow_bound_recovery:
                    if session_epoch is None or sr["session_epoch"] != session_epoch:
                        conn.rollback()
                        raise SessionInvalidError(
                            "Staged attachment session_epoch mismatch; re-upload under current session"
                        )
                    if sr["expires_at"] < now_utc and sr["promoted_ticket_id"] is None and bound_tid != ticket_id:
                        conn.rollback()
                        raise ConcurrencyConflictError(f"Staged attachment '{sid}' expired before ticket creation")
                else:
                    if bound_tid != ticket_id and (sr["promoted_ticket_id"] != ticket_id):
                        conn.rollback()
                        raise ConcurrencyConflictError("Recovery requires matching durable intended_ticket_id binding")

                if sr["promoted_ticket_id"] is not None:
                    if sr["promoted_ticket_id"] != ticket_id:
                        conn.rollback()
                        raise ConcurrencyConflictError("Staged attachment already promoted to another ticket")
                    existing_att = conn.execute(
                        "SELECT * FROM ticket_attachments WHERE object_key = ?",
                        (sr["object_key"],),
                    ).fetchone()
                    conn.execute(
                        "UPDATE staged_attachments SET promotion_state = 'PROMOTED', promotion_error = NULL WHERE id = ?",
                        (sid,),
                    )
                    conn.commit()
                    if existing_att is not None:
                        promoted.append(self._row_to_att(existing_att))
                    continue

                if post_item_hook is not None:
                    try:
                        post_item_hook(sid, idx)
                    except Exception:
                        conn.rollback()
                        raise

                existing_att = conn.execute(
                    "SELECT * FROM ticket_attachments WHERE object_key = ?",
                    (sr["object_key"],),
                ).fetchone()
                if existing_att is None:
                    att_id = f"att_{uuid.uuid4().hex[:14]}"
                    ver_obj = sr["object_version"] or ""
                    ver_sha = sr["sha256"] if sr["scan_status"] == ScanStatus.CLEAN.value else None
                    ver_ver = ver_obj if sr["scan_status"] == ScanStatus.CLEAN.value else None
                    conn.execute(
                        """
                        INSERT INTO ticket_attachments (
                            id, ticket_id, message_id, partner_case_id, partner_id,
                            uploaded_by_id, uploaded_by_type, object_key, object_version, filename,
                            sha256, mime_type, size_bytes, scan_status, scan_job_id, scan_attempt,
                            verified_object_version, verified_sha256, scanner_actor_id,
                            visibility, legal_hold, session_epoch, created_at, expires_at, updated_at
                        ) VALUES (?, ?, NULL, NULL, NULL, ?, 'CUSTOMER', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, ?, ?, ?, NULL, ?)
                        """,
                        (
                            att_id,
                            ticket_id,
                            customer_id,
                            sr["object_key"],
                            ver_obj,
                            sr["filename"],
                            sr["sha256"],
                            sr["mime_type"],
                            sr["size_bytes"],
                            sr["scan_status"],
                            sr["scan_job_id"],
                            int(sr["scan_attempt"] or 0),
                            ver_ver,
                            ver_sha,
                            sr["visibility"],
                            int(sr["legal_hold"] or 0),
                            sr["intended_session_epoch"] or sr["session_epoch"],
                            sr["created_at"],
                            now_utc,
                        ),
                    )
                    att_row = conn.execute(
                        "SELECT * FROM ticket_attachments WHERE id = ?", (att_id,)
                    ).fetchone()
                else:
                    att_row = existing_att
                conn.execute(
                    """
                    UPDATE staged_attachments
                       SET intended_ticket_id = COALESCE(intended_ticket_id, ?),
                           promoted_ticket_id = ?,
                           promoted_at = ?,
                           promotion_state = 'PROMOTED',
                           promotion_error = NULL
                     WHERE id = ?
                    """,
                    (ticket_id, ticket_id, now_utc, sid),
                )
                assert att_row is not None
                promoted.append(self._row_to_att(att_row))
                conn.commit()

            conn.execute("BEGIN IMMEDIATE")
            self._insert_audit(conn, audit_entry)
            conn.commit()
            return promoted

    async def list_due_staged_promotions(
        self,
        *,
        now_utc: str,
        limit: int = 50,
    ) -> List[StagedAttachment]:
        with self._connect() as conn:
            rows = conn.execute(
                """
                SELECT * FROM staged_attachments
                 WHERE intended_ticket_id IS NOT NULL
                   AND promoted_ticket_id IS NULL
                   AND promotion_state = 'PENDING'
                   AND (next_promotion_attempt_at IS NULL OR next_promotion_attempt_at <= ?)
                 ORDER BY created_at ASC LIMIT ?
                """,
                (now_utc, limit),
            ).fetchall()
            return [self._row_to_staged(r) for r in rows]

    async def record_staged_promotion_failure(
        self,
        staged_id: str,
        *,
        now_utc: str,
        next_attempt_at: Optional[str],
        error_message: str,
        max_attempts: int = 5,
        audit_entry: Optional[Union[AuditLogEntry, Dict[str, Any]]] = None,
        outbox_payload: Optional[Dict[str, Any]] = None,
    ) -> StagedAttachment:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            sr = conn.execute("SELECT * FROM staged_attachments WHERE id = ?", (staged_id,)).fetchone()
            if sr is None:
                conn.rollback()
                raise EntityNotFoundError("Staged attachment not found")
            nxt = int(sr["promotion_attempts"] or 0) + 1
            perm = nxt >= max_attempts
            state = "FAILED_MANUAL_REVIEW" if perm else "PENDING"
            conn.execute(
                """
                UPDATE staged_attachments
                   SET promotion_attempts = ?,
                       promotion_state = ?,
                       next_promotion_attempt_at = ?,
                       promotion_error = ?
                 WHERE id = ?
                """,
                (nxt, state, None if perm else next_attempt_at, error_message[:300], staged_id),
            )
            if audit_entry is not None:
                self._insert_audit(conn, audit_entry)
            if outbox_payload is not None and perm:
                self._insert_outbox(conn, outbox_payload)
            conn.commit()
            row = conn.execute("SELECT * FROM staged_attachments WHERE id = ?", (staged_id,)).fetchone()
            assert row is not None
            return self._row_to_staged(row)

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
                 WHERE promoted_ticket_id IS NULL
                   AND intended_ticket_id IS NULL
                   AND legal_hold = 0
                   AND expires_at < ?
                """,
                (now_utc,),
            )
            conn.commit()
            return {
                "attachments_purged": cur_att.rowcount or 0,
                "staged_purged": cur_staged.rowcount or 0,
            }
