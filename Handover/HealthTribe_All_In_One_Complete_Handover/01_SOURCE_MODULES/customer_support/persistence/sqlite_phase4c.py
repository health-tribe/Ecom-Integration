"""SQLite Reference Repository for Phase 4C Conversational Support (5 physical tables, Python 3.9)."""
from datetime import datetime, timezone
import json
import sqlite3
from typing import Any, Dict, List, Optional, Tuple, Union
import uuid

from customer_support.domain.enums import (
    ChatIntentRuleStatus,
    ChatMessageResponseType,
    ChatSenderType,
    ChatSessionStatus,
    DomainCategory,
)
from customer_support.domain.errors import (
    ConcurrencyConflictError,
    EntityNotFoundError,
    IdempotencyConflictError,
)
from customer_support.domain.models import AuditLogEntry, canonical_json_hash
from customer_support.domain.phase4c_models import (
    ChatFlowDefinition,
    ChatFlowVersion,
    ChatIntentRule,
    ChatMessage,
    ChatSession,
)
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


PHASE4C_SQLITE_SCHEMA = """
CREATE TABLE IF NOT EXISTS chat_sessions (
    id TEXT PRIMARY KEY,
    customer_id TEXT NOT NULL,
    session_epoch TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'ACTIVE',
    flow_id TEXT,
    flow_version_id TEXT,
    flow_version INTEGER,
    current_node_key TEXT,
    linked_ticket_id TEXT REFERENCES tickets(id),
    detected_locale TEXT NOT NULL DEFAULT 'en-IN',
    safety_escalated INTEGER NOT NULL DEFAULT 0,
    validated_context_json TEXT NOT NULL DEFAULT '{}',
    collected_fields_json TEXT NOT NULL DEFAULT '{}',
    pending_action_json TEXT,
    confirmation_state_json TEXT,
    handoff_payload_json TEXT,
    idempotency_key TEXT NOT NULL,
    row_version INTEGER NOT NULL DEFAULT 1,
    last_activity_at TEXT NOT NULL,
    expires_at TEXT NOT NULL,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    UNIQUE (customer_id, idempotency_key)
);

CREATE INDEX IF NOT EXISTS idx_chat_sessions_cust_active
    ON chat_sessions (customer_id, status, last_activity_at DESC);

CREATE TABLE IF NOT EXISTS chat_intent_rules (
    id TEXT PRIMARY KEY,
    rule_code TEXT NOT NULL,
    intent_id TEXT NOT NULL,
    version INTEGER NOT NULL,
    status TEXT NOT NULL DEFAULT 'DRAFT',
    locale_patterns_json TEXT NOT NULL,
    entity_hints_json TEXT NOT NULL DEFAULT '[]',
    required_entity_type TEXT,
    required_slots_json TEXT NOT NULL DEFAULT '[]',
    allowed_handler TEXT NOT NULL,
    requires_clarification INTEGER NOT NULL DEFAULT 0,
    safety_flag INTEGER NOT NULL DEFAULT 0,
    priority INTEGER NOT NULL DEFAULT 100,
    target_flow_id TEXT,
    confidence_floor REAL NOT NULL DEFAULT 0.5,
    row_version INTEGER NOT NULL DEFAULT 1,
    created_by TEXT NOT NULL,
    published_by TEXT,
    published_at TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    UNIQUE (rule_code, version)
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_chat_intent_published_code
    ON chat_intent_rules (rule_code)
    WHERE status = 'PUBLISHED';

CREATE TRIGGER IF NOT EXISTS trg_chat_intent_rule_immutable
BEFORE UPDATE ON chat_intent_rules
WHEN OLD.status IN ('PUBLISHED', 'RETIRED')
 AND NOT (
     OLD.status = 'PUBLISHED'
     AND NEW.status = 'RETIRED'
     AND NEW.rule_code = OLD.rule_code
     AND NEW.intent_id = OLD.intent_id
     AND NEW.locale_patterns_json = OLD.locale_patterns_json
     AND NEW.allowed_handler = OLD.allowed_handler
     AND NEW.version = OLD.version
 )
BEGIN
    SELECT RAISE(ABORT, 'Published or retired chat intent rules are immutable');
END;

CREATE TABLE IF NOT EXISTS chat_flow_definitions (
    id TEXT PRIMARY KEY,
    flow_code TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    domain_category TEXT NOT NULL,
    default_category_id TEXT REFERENCES ticket_categories(id),
    status TEXT NOT NULL DEFAULT 'DRAFT',
    draft_graph_json TEXT NOT NULL,
    row_version INTEGER NOT NULL DEFAULT 1,
    created_by TEXT NOT NULL,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS chat_flow_versions (
    id TEXT PRIMARY KEY,
    flow_id TEXT NOT NULL REFERENCES chat_flow_definitions(id),
    version INTEGER NOT NULL,
    snapshot_json TEXT NOT NULL,
    published_by TEXT NOT NULL,
    published_at TEXT NOT NULL,
    UNIQUE (flow_id, version)
);

CREATE TRIGGER IF NOT EXISTS trg_chat_flow_versions_append_only_upd
BEFORE UPDATE ON chat_flow_versions
BEGIN
    SELECT RAISE(ABORT, 'chat_flow_versions is append-only');
END;

CREATE TRIGGER IF NOT EXISTS trg_chat_flow_versions_append_only_del
BEFORE DELETE ON chat_flow_versions
BEGIN
    SELECT RAISE(ABORT, 'chat_flow_versions cannot be deleted');
END;

CREATE TABLE IF NOT EXISTS chat_messages (
    id TEXT PRIMARY KEY,
    chat_session_id TEXT NOT NULL REFERENCES chat_sessions(id),
    customer_id TEXT NOT NULL,
    sender_type TEXT NOT NULL,
    response_type TEXT,
    raw_text TEXT NOT NULL,
    normalized_text TEXT NOT NULL,
    locale TEXT NOT NULL DEFAULT 'en-IN',
    client_message_id TEXT,
    idempotency_hash TEXT,
    structured_response_json TEXT NOT NULL DEFAULT '{}',
    metadata_json TEXT NOT NULL DEFAULT '{}',
    created_at TEXT NOT NULL,
    UNIQUE (chat_session_id, client_message_id)
);

CREATE INDEX IF NOT EXISTS idx_chat_messages_session_time
    ON chat_messages (chat_session_id, created_at ASC);
"""


class SQLitePhase4CRepository:
    """Atomic SQLite reference persistence for Phase 4C deterministic conversational support."""

    is_test_only = True

    def __init__(self, core_repo: SQLiteReferenceTicketRepository) -> None:
        self._core = core_repo
        with self._core._connect() as conn:
            conn.executescript(PHASE4C_SQLITE_SCHEMA)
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
    def _row_to_rule(r: sqlite3.Row) -> ChatIntentRule:
        return ChatIntentRule(
            id=r["id"],
            rule_code=r["rule_code"],
            intent_id=r["intent_id"],
            version=int(r["version"]),
            status=ChatIntentRuleStatus(r["status"]),
            locale_patterns=json.loads(r["locale_patterns_json"]),
            entity_hints=tuple(json.loads(r["entity_hints_json"] or "[]")),
            required_entity_type=r["required_entity_type"],
            required_slots=tuple(json.loads(r["required_slots_json"] or "[]")),
            allowed_handler=r["allowed_handler"],
            requires_clarification=bool(r["requires_clarification"]),
            safety_flag=bool(r["safety_flag"]),
            priority=int(r["priority"]),
            target_flow_id=r["target_flow_id"],
            confidence_floor=float(r["confidence_floor"]),
            row_version=int(r["row_version"] or 1),
            created_by=r["created_by"],
            published_by=r["published_by"],
            published_at=r["published_at"],
            created_at=r["created_at"],
            updated_at=r["updated_at"],
        )

    @staticmethod
    def _row_to_flow(r: sqlite3.Row) -> ChatFlowDefinition:
        return ChatFlowDefinition(
            id=r["id"],
            flow_code=r["flow_code"],
            name=r["name"],
            domain_category=DomainCategory(r["domain_category"]),
            default_category_id=r["default_category_id"],
            status=ChatIntentRuleStatus(r["status"]),
            draft_graph=json.loads(r["draft_graph_json"]),
            row_version=int(r["row_version"] or 1),
            created_by=r["created_by"],
            created_at=r["created_at"],
            updated_at=r["updated_at"],
        )

    @staticmethod
    def _row_to_flow_ver(r: sqlite3.Row) -> ChatFlowVersion:
        return ChatFlowVersion(
            id=r["id"],
            flow_id=r["flow_id"],
            version=int(r["version"]),
            snapshot=json.loads(r["snapshot_json"]),
            published_by=r["published_by"],
            published_at=r["published_at"],
        )

    @staticmethod
    def _row_to_session(r: sqlite3.Row) -> ChatSession:
        return ChatSession(
            id=r["id"],
            customer_id=r["customer_id"],
            session_epoch=r["session_epoch"],
            status=ChatSessionStatus(r["status"]),
            flow_id=r["flow_id"],
            flow_version_id=r["flow_version_id"],
            flow_version=int(r["flow_version"]) if r["flow_version"] is not None else None,
            current_node_key=r["current_node_key"],
            linked_ticket_id=r["linked_ticket_id"],
            detected_locale=r["detected_locale"],
            safety_escalated=bool(r["safety_escalated"]),
            validated_context=json.loads(r["validated_context_json"] or "{}"),
            collected_fields=json.loads(r["collected_fields_json"] or "{}"),
            pending_action=json.loads(r["pending_action_json"]) if r["pending_action_json"] else None,
            confirmation_state=json.loads(r["confirmation_state_json"]) if r["confirmation_state_json"] else None,
            handoff_payload=json.loads(r["handoff_payload_json"]) if r["handoff_payload_json"] else None,
            idempotency_key=r["idempotency_key"],
            row_version=int(r["row_version"] or 1),
            last_activity_at=r["last_activity_at"],
            expires_at=r["expires_at"],
            created_at=r["created_at"],
            updated_at=r["updated_at"],
        )

    @staticmethod
    def _row_to_msg(r: sqlite3.Row) -> ChatMessage:
        return ChatMessage(
            id=r["id"],
            chat_session_id=r["chat_session_id"],
            customer_id=r["customer_id"],
            sender_type=ChatSenderType(r["sender_type"]),
            response_type=ChatMessageResponseType(r["response_type"]) if r["response_type"] else None,
            raw_text=r["raw_text"],
            normalized_text=r["normalized_text"],
            locale=r["locale"],
            client_message_id=r["client_message_id"],
            structured_response=json.loads(r["structured_response_json"] or "{}"),
            metadata=json.loads(r["metadata_json"] or "{}"),
            created_at=r["created_at"],
        )

    async def create_intent_rule(
        self,
        rule: ChatIntentRule,
        *,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> ChatIntentRule:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            mv = conn.execute(
                "SELECT COALESCE(MAX(version), 0) AS mv FROM chat_intent_rules WHERE rule_code = ?",
                (rule.rule_code,),
            ).fetchone()
            ver = max(rule.version, (int(mv["mv"]) + 1) if mv else 1)
            conn.execute(
                """
                INSERT INTO chat_intent_rules (
                    id, rule_code, intent_id, version, status,
                    locale_patterns_json, entity_hints_json, required_entity_type,
                    required_slots_json, allowed_handler, requires_clarification,
                    safety_flag, priority, target_flow_id, confidence_floor,
                    row_version, created_by, published_by, published_at, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    rule.id,
                    rule.rule_code,
                    rule.intent_id,
                    ver,
                    ChatIntentRuleStatus.DRAFT.value,
                    json.dumps(rule.locale_patterns, sort_keys=True),
                    json.dumps(list(rule.entity_hints)),
                    rule.required_entity_type,
                    json.dumps(list(rule.required_slots)),
                    rule.allowed_handler,
                    1 if rule.requires_clarification else 0,
                    1 if rule.safety_flag else 0,
                    rule.priority,
                    rule.target_flow_id,
                    rule.confidence_floor,
                    1,
                    rule.created_by,
                    None,
                    None,
                    rule.created_at,
                    rule.updated_at,
                ),
            )
            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute("SELECT * FROM chat_intent_rules WHERE id = ?", (rule.id,)).fetchone()
            assert row is not None
            return self._row_to_rule(row)

    async def publish_intent_rule(
        self,
        rule_id: str,
        *,
        published_by: str,
        published_at: str,
        expected_row_version: int,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> ChatIntentRule:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute("SELECT * FROM chat_intent_rules WHERE id = ?", (rule_id,)).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Chat intent rule not found")
            if cur["status"] != ChatIntentRuleStatus.DRAFT.value:
                conn.rollback()
                raise ConcurrencyConflictError("Only DRAFT chat intent rules can be published")
            if int(cur["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Chat intent rule version conflict")
            conn.execute(
                """
                UPDATE chat_intent_rules
                   SET status = 'RETIRED', updated_at = ?
                 WHERE rule_code = ? AND status = 'PUBLISHED' AND id != ?
                """,
                (published_at, cur["rule_code"], rule_id),
            )
            upd = conn.execute(
                """
                UPDATE chat_intent_rules
                   SET status = 'PUBLISHED',
                       published_by = ?,
                       published_at = ?,
                       row_version = row_version + 1,
                       updated_at = ?
                 WHERE id = ? AND status = 'DRAFT' AND row_version = ?
                """,
                (published_by, published_at, published_at, rule_id, expected_row_version),
            )
            if upd.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent rule publish conflicted")
            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute("SELECT * FROM chat_intent_rules WHERE id = ?", (rule_id,)).fetchone()
            assert row is not None
            return self._row_to_rule(row)

    async def retire_intent_rule(
        self,
        rule_id: str,
        *,
        updated_at: str,
        expected_row_version: int,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> ChatIntentRule:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute("SELECT * FROM chat_intent_rules WHERE id = ?", (rule_id,)).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Chat intent rule not found")
            if cur["status"] != ChatIntentRuleStatus.PUBLISHED.value:
                conn.rollback()
                raise ConcurrencyConflictError("Only PUBLISHED chat intent rules can be retired")
            if int(cur["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Chat intent rule version conflict")
            upd = conn.execute(
                "UPDATE chat_intent_rules SET status = 'RETIRED', updated_at = ? WHERE id = ? AND status = 'PUBLISHED'",
                (updated_at, rule_id),
            )
            if upd.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent rule retire conflicted")
            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute("SELECT * FROM chat_intent_rules WHERE id = ?", (rule_id,)).fetchone()
            assert row is not None
            return self._row_to_rule(row)

    async def list_intent_rules(
        self,
        *,
        status: Optional[str] = None,
        locale: Optional[str] = None,
        limit: int = 100,
    ) -> List[ChatIntentRule]:
        clauses: List[str] = []
        params: List[Any] = []
        if status:
            clauses.append("status = ?")
            params.append(status)
        where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        params.append(min(200, max(1, limit)))
        with self._connect() as conn:
            rows = conn.execute(
                f"SELECT * FROM chat_intent_rules {where} ORDER BY priority ASC, version DESC LIMIT ?",
                params,
            ).fetchall()
        out = [self._row_to_rule(r) for r in rows]
        if locale:
            loc_l = locale.strip().lower()
            out = [r for r in out if not r.locale_patterns.get("locales") or loc_l in [str(x).lower() for x in r.locale_patterns.get("locales", [])]]
        return out

    async def create_flow_definition(
        self,
        flow: ChatFlowDefinition,
        *,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> ChatFlowDefinition:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            existing = conn.execute(
                "SELECT id FROM chat_flow_definitions WHERE flow_code = ?", (flow.flow_code,)
            ).fetchone()
            if existing is not None:
                conn.rollback()
                raise ConcurrencyConflictError(f"Flow code '{flow.flow_code}' already exists")
            conn.execute(
                """
                INSERT INTO chat_flow_definitions (
                    id, flow_code, name, domain_category, default_category_id,
                    status, draft_graph_json, row_version, created_by, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    flow.id,
                    flow.flow_code,
                    flow.name,
                    flow.domain_category.value,
                    flow.default_category_id,
                    flow.status.value,
                    json.dumps(flow.draft_graph, sort_keys=True),
                    1,
                    flow.created_by,
                    flow.created_at,
                    flow.updated_at,
                ),
            )
            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute("SELECT * FROM chat_flow_definitions WHERE id = ?", (flow.id,)).fetchone()
            assert row is not None
            return self._row_to_flow(row)

    async def get_flow_definition(self, flow_id: str) -> Optional[ChatFlowDefinition]:
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM chat_flow_definitions WHERE id = ?", (flow_id,)).fetchone()
            return self._row_to_flow(row) if row is not None else None

    async def list_flow_definitions(
        self, *, domain_category: Optional[str] = None, status: Optional[str] = None, limit: int = 100
    ) -> List[ChatFlowDefinition]:
        clauses: List[str] = []
        params: List[Any] = []
        if domain_category:
            clauses.append("domain_category = ?")
            params.append(domain_category)
        if status:
            clauses.append("status = ?")
            params.append(status)
        where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        params.append(min(200, max(1, limit)))
        with self._connect() as conn:
            rows = conn.execute(
                f"SELECT * FROM chat_flow_definitions {where} ORDER BY updated_at DESC LIMIT ?",
                params,
            ).fetchall()
            return [self._row_to_flow(r) for r in rows]

    async def publish_flow(
        self,
        flow_id: str,
        *,
        published_by: str,
        published_at: str,
        expected_row_version: int,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> Tuple[ChatFlowDefinition, ChatFlowVersion]:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute("SELECT * FROM chat_flow_definitions WHERE id = ?", (flow_id,)).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Chat flow definition not found")
            if int(cur["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Chat flow row_version conflict")
            mv = conn.execute(
                "SELECT COALESCE(MAX(version), 0) AS mv FROM chat_flow_versions WHERE flow_id = ?",
                (flow_id,),
            ).fetchone()
            next_v = int(mv["mv"]) + 1 if mv else 1
            ver_id = f"cfver_{uuid.uuid4().hex[:14]}"
            conn.execute(
                """
                INSERT INTO chat_flow_versions (
                    id, flow_id, version, snapshot_json, published_by, published_at
                ) VALUES (?, ?, ?, ?, ?, ?)
                """,
                (ver_id, flow_id, next_v, cur["draft_graph_json"], published_by, published_at),
            )
            upd = conn.execute(
                """
                UPDATE chat_flow_definitions
                   SET status = 'PUBLISHED', row_version = row_version + 1, updated_at = ?
                 WHERE id = ? AND row_version = ?
                """,
                (published_at, flow_id, expected_row_version),
            )
            if upd.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent flow publish conflicted")
            self._insert_audit(conn, audit_entry)
            conn.commit()
            f_row = conn.execute("SELECT * FROM chat_flow_definitions WHERE id = ?", (flow_id,)).fetchone()
            v_row = conn.execute("SELECT * FROM chat_flow_versions WHERE id = ?", (ver_id,)).fetchone()
            assert f_row is not None and v_row is not None
            return self._row_to_flow(f_row), self._row_to_flow_ver(v_row)

    async def get_flow_version(self, flow_version_id: str) -> Optional[ChatFlowVersion]:
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM chat_flow_versions WHERE id = ?", (flow_version_id,)).fetchone()
            return self._row_to_flow_ver(row) if row is not None else None

    async def list_flow_versions(self, flow_id: str) -> List[ChatFlowVersion]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT * FROM chat_flow_versions WHERE flow_id = ? ORDER BY version ASC",
                (flow_id,),
            ).fetchall()
            return [self._row_to_flow_ver(r) for r in rows]

    async def update_flow_draft(
        self,
        flow_id: str,
        *,
        draft_graph: Dict[str, Any],
        expected_row_version: int,
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> ChatFlowDefinition:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            upd = conn.execute(
                """
                UPDATE chat_flow_definitions
                   SET draft_graph_json = ?, row_version = row_version + 1, updated_at = ?
                 WHERE id = ? AND row_version = ?
                """,
                (json.dumps(draft_graph, sort_keys=True), updated_at, flow_id, expected_row_version),
            )
            if upd.rowcount != 1:
                cur = conn.execute("SELECT id FROM chat_flow_definitions WHERE id = ?", (flow_id,)).fetchone()
                conn.rollback()
                if cur is None:
                    raise EntityNotFoundError("Chat flow definition not found")
                raise ConcurrencyConflictError("Chat flow row_version conflict")
            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute("SELECT * FROM chat_flow_definitions WHERE id = ?", (flow_id,)).fetchone()
            assert row is not None
            return self._row_to_flow(row)

    async def create_or_get_session(
        self,
        session: ChatSession,
        *,
        audit_entry: Optional[Union[AuditLogEntry, Dict[str, Any]]] = None,
    ) -> Tuple[ChatSession, bool]:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            existing = conn.execute(
                "SELECT * FROM chat_sessions WHERE customer_id = ? AND idempotency_key = ?",
                (session.customer_id, session.idempotency_key),
            ).fetchone()
            if existing is not None:
                conn.rollback()
                return self._row_to_session(existing), False
            conn.execute(
                """
                INSERT INTO chat_sessions (
                    id, customer_id, session_epoch, status, flow_id, flow_version_id, flow_version,
                    current_node_key, linked_ticket_id, detected_locale, safety_escalated,
                    validated_context_json, collected_fields_json, pending_action_json,
                    confirmation_state_json, handoff_payload_json, idempotency_key,
                    row_version, last_activity_at, expires_at, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    session.id,
                    session.customer_id,
                    session.session_epoch,
                    session.status.value,
                    session.flow_id,
                    session.flow_version_id,
                    session.flow_version,
                    session.current_node_key,
                    session.linked_ticket_id,
                    session.detected_locale,
                    1 if session.safety_escalated else 0,
                    json.dumps(session.validated_context, sort_keys=True),
                    json.dumps(session.collected_fields, sort_keys=True),
                    json.dumps(session.pending_action, sort_keys=True) if session.pending_action is not None else None,
                    json.dumps(session.confirmation_state, sort_keys=True) if session.confirmation_state is not None else None,
                    json.dumps(session.handoff_payload, sort_keys=True) if session.handoff_payload is not None else None,
                    session.idempotency_key,
                    1,
                    session.last_activity_at,
                    session.expires_at,
                    session.created_at,
                    session.updated_at,
                ),
            )
            if audit_entry is not None:
                self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute("SELECT * FROM chat_sessions WHERE id = ?", (session.id,)).fetchone()
            assert row is not None
            return self._row_to_session(row), True

    async def get_session(self, session_id: str) -> Optional[ChatSession]:
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM chat_sessions WHERE id = ?", (session_id,)).fetchone()
            return self._row_to_session(row) if row is not None else None

    async def list_sessions_for_handoff(
        self,
        *,
        status: Optional[str] = None,
        ticket_id: Optional[str] = None,
        limit: int = 50,
    ) -> List[ChatSession]:
        clauses: List[str] = []
        params: List[Any] = []
        if status:
            clauses.append("status = ?")
            params.append(status)
        else:
            clauses.append("(status = 'ESCALATED' OR linked_ticket_id IS NOT NULL)")
        if ticket_id:
            clauses.append("linked_ticket_id = ?")
            params.append(ticket_id)
        where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        params.append(min(200, max(1, limit)))
        with self._connect() as conn:
            rows = conn.execute(
                f"SELECT * FROM chat_sessions {where} ORDER BY last_activity_at DESC LIMIT ?",
                params,
            ).fetchall()
            return [self._row_to_session(r) for r in rows]

    async def update_session_state(
        self,
        session_id: str,
        *,
        expected_row_version: int,
        status: Optional[str] = None,
        current_node_key: Optional[str] = None,
        linked_ticket_id: Optional[str] = None,
        detected_locale: Optional[str] = None,
        safety_escalated: Optional[bool] = None,
        validated_context: Optional[Dict[str, Any]] = None,
        collected_fields: Optional[Dict[str, Any]] = None,
        pending_action: Optional[Dict[str, Any]] = None,
        clear_pending_action: bool = False,
        confirmation_state: Optional[Dict[str, Any]] = None,
        clear_confirmation_state: bool = False,
        handoff_payload: Optional[Dict[str, Any]] = None,
        updated_at: str = "",
        expires_at: Optional[str] = None,
        audit_entry: Optional[Union[AuditLogEntry, Dict[str, Any]]] = None,
    ) -> ChatSession:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute("SELECT * FROM chat_sessions WHERE id = ?", (session_id,)).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Chat session not found")
            if int(cur["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Chat session revision conflict; reload required")
            pending_sql = None if clear_pending_action else (
                json.dumps(pending_action, sort_keys=True) if pending_action is not None else cur["pending_action_json"]
            )
            conf_sql = None if clear_confirmation_state else (
                json.dumps(confirmation_state, sort_keys=True) if confirmation_state is not None else cur["confirmation_state_json"]
            )
            upd = conn.execute(
                """
                UPDATE chat_sessions
                   SET status = COALESCE(?, status),
                       current_node_key = COALESCE(?, current_node_key),
                       linked_ticket_id = COALESCE(?, linked_ticket_id),
                       detected_locale = COALESCE(?, detected_locale),
                       safety_escalated = COALESCE(?, safety_escalated),
                       validated_context_json = COALESCE(?, validated_context_json),
                       collected_fields_json = COALESCE(?, collected_fields_json),
                       pending_action_json = ?,
                       confirmation_state_json = ?,
                       handoff_payload_json = COALESCE(?, handoff_payload_json),
                       expires_at = COALESCE(?, expires_at),
                       last_activity_at = COALESCE(?, last_activity_at),
                       updated_at = COALESCE(?, updated_at),
                       row_version = row_version + 1
                 WHERE id = ? AND row_version = ?
                """,
                (
                    status,
                    current_node_key,
                    linked_ticket_id,
                    detected_locale,
                    (1 if safety_escalated else 0) if safety_escalated is not None else None,
                    json.dumps(validated_context, sort_keys=True) if validated_context is not None else None,
                    json.dumps(collected_fields, sort_keys=True) if collected_fields is not None else None,
                    pending_sql,
                    conf_sql,
                    json.dumps(handoff_payload, sort_keys=True) if handoff_payload is not None else None,
                    expires_at,
                    updated_at or None,
                    updated_at or None,
                    session_id,
                    expected_row_version,
                ),
            )
            if upd.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent session update conflicted")
            if audit_entry is not None:
                self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute("SELECT * FROM chat_sessions WHERE id = ?", (session_id,)).fetchone()
            assert row is not None
            return self._row_to_session(row)

    async def append_message_pair_idempotent(
        self,
        customer_msg: Optional[ChatMessage],
        bot_msg: ChatMessage,
        *,
        session_id: str,
        expected_row_version: int,
        new_status: Optional[str] = None,
        new_node_key: Optional[str] = None,
        detected_locale: Optional[str] = None,
        safety_escalated: Optional[bool] = None,
        validated_context: Optional[Dict[str, Any]] = None,
        collected_fields: Optional[Dict[str, Any]] = None,
        pending_action: Optional[Dict[str, Any]] = None,
        clear_pending_action: bool = False,
        confirmation_state: Optional[Dict[str, Any]] = None,
        clear_confirmation_state: bool = False,
        handoff_payload: Optional[Dict[str, Any]] = None,
        updated_at: str = "",
        audit_entry: Optional[Union[AuditLogEntry, Dict[str, Any]]] = None,
        outbox_entry: Optional[Dict[str, Any]] = None,
    ) -> Tuple[ChatSession, ChatMessage, bool]:
        cust_hash = (
            canonical_json_hash(
                {
                    "raw_text": customer_msg.raw_text,
                    "locale": customer_msg.locale,
                }
            )
            if customer_msg is not None
            else None
        )
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute("SELECT * FROM chat_sessions WHERE id = ?", (session_id,)).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Chat session not found")

            # Check duplicate client_message_id FIRST for safe offline retry regardless of incremented row_version!
            if customer_msg is not None and customer_msg.client_message_id:
                dup = conn.execute(
                    "SELECT * FROM chat_messages WHERE chat_session_id = ? AND client_message_id = ?",
                    (session_id, customer_msg.client_message_id),
                ).fetchone()
                if dup is not None:
                    if dup["idempotency_hash"] != cust_hash:
                        conn.rollback()
                        raise IdempotencyConflictError("client_message_id reused with modified text")
                    # Find associated bot reply immediately after dup
                    bot_dup = conn.execute(
                        """
                        SELECT * FROM chat_messages
                         WHERE chat_session_id = ? AND sender_type = 'BOT' AND created_at >= ?
                         ORDER BY created_at ASC, rowid ASC LIMIT 1
                        """,
                        (session_id, dup["created_at"]),
                    ).fetchone()
                    conn.rollback()
                    return self._row_to_session(cur), (self._row_to_msg(bot_dup) if bot_dup else self._row_to_msg(dup)), False

            if int(cur["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Chat session revision conflict; reload required")

            if customer_msg is not None:
                conn.execute(
                    """
                    INSERT INTO chat_messages (
                        id, chat_session_id, customer_id, sender_type, response_type,
                        raw_text, normalized_text, locale, client_message_id,
                        idempotency_hash, structured_response_json, metadata_json, created_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        customer_msg.id,
                        session_id,
                        customer_msg.customer_id,
                        customer_msg.sender_type.value,
                        customer_msg.response_type.value if customer_msg.response_type else None,
                        customer_msg.raw_text,
                        customer_msg.normalized_text,
                        customer_msg.locale,
                        customer_msg.client_message_id,
                        cust_hash,
                        json.dumps(customer_msg.structured_response, sort_keys=True),
                        json.dumps(customer_msg.metadata, sort_keys=True),
                        customer_msg.created_at,
                    ),
                )

            conn.execute(
                """
                INSERT INTO chat_messages (
                    id, chat_session_id, customer_id, sender_type, response_type,
                    raw_text, normalized_text, locale, client_message_id,
                    idempotency_hash, structured_response_json, metadata_json, created_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    bot_msg.id,
                    session_id,
                    bot_msg.customer_id,
                    bot_msg.sender_type.value,
                    bot_msg.response_type.value if bot_msg.response_type else None,
                    bot_msg.raw_text,
                    bot_msg.normalized_text,
                    bot_msg.locale,
                    bot_msg.client_message_id,
                    None,
                    json.dumps(bot_msg.structured_response, sort_keys=True),
                    json.dumps(bot_msg.metadata, sort_keys=True),
                    bot_msg.created_at,
                ),
            )

            if clear_pending_action:
                pending_sql: Optional[str] = None
            elif pending_action is not None:
                pending_sql = json.dumps(pending_action, sort_keys=True)
            else:
                pending_sql = cur["pending_action_json"]

            if clear_confirmation_state:
                conf_sql: Optional[str] = None
            elif confirmation_state is not None:
                conf_sql = json.dumps(confirmation_state, sort_keys=True)
            else:
                conf_sql = cur["confirmation_state_json"]

            upd = conn.execute(
                """
                UPDATE chat_sessions
                   SET status = COALESCE(?, status),
                       current_node_key = COALESCE(?, current_node_key),
                       detected_locale = COALESCE(?, detected_locale),
                       safety_escalated = COALESCE(?, safety_escalated),
                       validated_context_json = COALESCE(?, validated_context_json),
                       collected_fields_json = COALESCE(?, collected_fields_json),
                       pending_action_json = ?,
                       confirmation_state_json = ?,
                       handoff_payload_json = COALESCE(?, handoff_payload_json),
                       last_activity_at = ?,
                       updated_at = ?,
                       row_version = row_version + 1
                 WHERE id = ? AND row_version = ?
                """,
                (
                    new_status,
                    new_node_key,
                    detected_locale,
                    (1 if safety_escalated else 0) if safety_escalated is not None else None,
                    json.dumps(validated_context, sort_keys=True) if validated_context is not None else None,
                    json.dumps(collected_fields, sort_keys=True) if collected_fields is not None else None,
                    pending_sql,
                    conf_sql,
                    json.dumps(handoff_payload, sort_keys=True) if handoff_payload is not None else None,
                    updated_at,
                    updated_at,
                    session_id,
                    expected_row_version,
                ),
            )
            if upd.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent session update conflicted")
            if audit_entry is not None:
                self._insert_audit(conn, audit_entry)
            if outbox_entry is not None:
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
                        json.dumps(outbox_entry.get("payload", {}), sort_keys=True),
                        outbox_entry["created_at"],
                    ),
                )
            conn.commit()
            s_row = conn.execute("SELECT * FROM chat_sessions WHERE id = ?", (session_id,)).fetchone()
            b_row = conn.execute("SELECT * FROM chat_messages WHERE id = ?", (bot_msg.id,)).fetchone()
            assert s_row is not None and b_row is not None
            return self._row_to_session(s_row), self._row_to_msg(b_row), True

    async def list_pending_p0_escalations(self, *, limit: int = 50) -> List[Dict[str, Any]]:
        with self._connect() as conn:
            has_consumers = (
                conn.execute(
                    "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'event_outbox_consumers'"
                ).fetchone()
                is not None
            )
            if has_consumers:
                rows = conn.execute(
                    """
                    SELECT cs.id AS session_id, cs.customer_id, eo.dedupe_key, eo.correlation_id, eo.payload_json
                      FROM chat_sessions cs
                      LEFT JOIN event_outbox eo
                        ON eo.aggregate_type = 'CHAT_SESSION'
                       AND eo.aggregate_id = cs.id
                       AND eo.event_type = 'CHAT_P0_ESCALATION_PENDING'
                      LEFT JOIN event_outbox_consumers eoc
                        ON eoc.outbox_id = eo.id
                       AND eoc.consumer_name = 'P0_ESCALATION_RECOVERY'
                     WHERE cs.safety_escalated = 1
                       AND (
                           (eo.id IS NOT NULL AND (eoc.state IS NULL OR eoc.state != 'PROCESSED'))
                           OR (eo.id IS NULL AND cs.linked_ticket_id IS NULL)
                       )
                     ORDER BY cs.created_at ASC, COALESCE(eo.created_at, cs.created_at) ASC
                     LIMIT ?
                    """,
                    (min(200, max(1, limit)),),
                ).fetchall()
            else:
                rows = conn.execute(
                    """
                    SELECT cs.id AS session_id, cs.customer_id, eo.dedupe_key, eo.correlation_id, eo.payload_json
                      FROM chat_sessions cs
                      LEFT JOIN event_outbox eo
                        ON eo.aggregate_type = 'CHAT_SESSION'
                       AND eo.aggregate_id = cs.id
                       AND eo.event_type = 'CHAT_P0_ESCALATION_PENDING'
                     WHERE cs.safety_escalated = 1
                       AND cs.linked_ticket_id IS NULL
                     ORDER BY cs.created_at ASC
                     LIMIT ?
                    """,
                    (min(200, max(1, limit)),),
                ).fetchall()
            out: List[Dict[str, Any]] = []
            for r in rows:
                payload = json.loads(r["payload_json"]) if r["payload_json"] else {}
                out.append(
                    {
                        "session_id": r["session_id"],
                        "customer_id": r["customer_id"],
                        "dedupe_key": r["dedupe_key"] or f"CHAT_P0_ESC:{r['session_id']}",
                        "correlation_id": r["correlation_id"],
                        "payload": payload,
                    }
                )
            return out

    async def ack_p0_escalation_outbox(
        self, dedupe_key: str, *, consumer_name: str = "P0_ESCALATION_RECOVERY", acked_at: str = ""
    ) -> None:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            has_consumers = (
                conn.execute(
                    "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'event_outbox_consumers'"
                ).fetchone()
                is not None
            )
            now_str = acked_at or datetime.now(timezone.utc).isoformat()
            if has_consumers:
                row = conn.execute(
                    "SELECT id FROM event_outbox WHERE dedupe_key = ?", (dedupe_key,)
                ).fetchone()
                if row is not None:
                    outbox_id = row["id"]
                    conn.execute(
                        """
                        INSERT INTO event_outbox_consumers (
                            outbox_id, consumer_name, state, attempts, updated_at, processed_at
                        ) VALUES (?, ?, 'PROCESSED', 1, ?, ?)
                        ON CONFLICT (outbox_id, consumer_name) DO UPDATE SET
                            state = 'PROCESSED',
                            processed_at = COALESCE(processed_at, excluded.processed_at),
                            updated_at = excluded.updated_at
                        """,
                        (outbox_id, consumer_name, now_str, now_str),
                    )
            conn.commit()

    async def list_messages(
        self, session_id: str, *, limit: int = 100
    ) -> List[ChatMessage]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT * FROM chat_messages WHERE chat_session_id = ? ORDER BY created_at ASC, rowid ASC LIMIT ?",
                (session_id, min(500, max(1, limit))),
            ).fetchall()
            return [self._row_to_msg(r) for r in rows]
