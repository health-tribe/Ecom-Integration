"""Isolated SQLite Phase 1B reference repository for standalone tests ONLY.

Shares the isolated connection/DB guard from SQLiteReferenceTicketRepository.
Never use in production or against live Shopify/Health Tribe databases.
"""
from collections import deque
from contextlib import closing
from datetime import datetime, timezone
import json
import sqlite3
from typing import Any, Dict, List, Optional, Set, Tuple

from customer_support.domain.enums import (
    AgentAvailabilityState,
    AssignmentStrategy,
    DomainCategory,
    PartnerCaseStatus,
    PortalMode,
    Priority,
    QueueMemberRole,
    QueueScope,
    RelationshipType,
    RoutingRuleStatus,
    Severity,
    ParticipantRole,
)
from customer_support.domain.errors import (
    ConcurrencyConflictError,
    EntityNotFoundError,
    IdempotencyConflictError,
    ValidationError,
)
from customer_support.domain.models import AuditLogEntry
from customer_support.domain.phase1b_models import (
    AgentAvailability,
    ClassificationResult,
    FormSchemaDef,
    PartnerCase,
    PartnerCaseHistoryEntry,
    PartnerProfile,
    QueueMember,
    RoutingRule,
    SupportQueue,
    TicketAssignment,
    TicketCategory,
    TicketParticipant,
    TicketRelationship,
)
from customer_support.persistence.sqlite_reference import (
    SQLiteReferenceTicketRepository,
    assert_lease_fence_tx,
)


PHASE1B_SQLITE_SCHEMA = """
CREATE TABLE IF NOT EXISTS ticket_categories (
    id TEXT PRIMARY KEY,
    code TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    parent_id TEXT REFERENCES ticket_categories(id),
    level INTEGER NOT NULL DEFAULT 1 CHECK (level BETWEEN 1 AND 5),
    domain_category TEXT NOT NULL,
    default_priority TEXT NOT NULL,
    default_severity TEXT NOT NULL,
    description TEXT,
    default_queue_id TEXT,
    default_policy_id TEXT,
    form_schema_json TEXT,
    form_schema_version INTEGER NOT NULL DEFAULT 1,
    evidence_required INTEGER NOT NULL DEFAULT 0 CHECK (evidence_required IN (0, 1)),
    is_customer_visible INTEGER NOT NULL DEFAULT 1 CHECK (is_customer_visible IN (0, 1)),
    is_internal_only INTEGER NOT NULL DEFAULT 0 CHECK (is_internal_only IN (0, 1)),
    is_safety_critical INTEGER NOT NULL DEFAULT 0 CHECK (is_safety_critical IN (0, 1)),
    active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
    display_order INTEGER NOT NULL DEFAULT 0,
    metadata_json TEXT NOT NULL DEFAULT '{}',
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    CHECK (parent_id IS NULL OR parent_id <> id),
    CHECK (NOT (is_internal_only = 1 AND is_customer_visible = 1))
);

CREATE INDEX IF NOT EXISTS idx_categories_parent ON ticket_categories(parent_id, display_order);
CREATE INDEX IF NOT EXISTS idx_categories_active_vis ON ticket_categories(active, is_customer_visible, is_internal_only);

CREATE TABLE IF NOT EXISTS queues (
    id TEXT PRIMARY KEY,
    code TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    scope TEXT NOT NULL CHECK (scope IN ('PLATFORM','PARTNER','FINANCE','OPS','COMPLIANCE','ENGINEERING')),
    assignment_strategy TEXT NOT NULL CHECK (assignment_strategy IN ('MANUAL','ROUND_ROBIN','LEAST_LOADED')),
    partner_id TEXT,
    team_name TEXT,
    description TEXT,
    default_priority TEXT NOT NULL DEFAULT 'P2',
    max_capacity_per_agent INTEGER NOT NULL DEFAULT 15 CHECK (max_capacity_per_agent > 0),
    escalation_policy_id TEXT,
    fallback_queue_id TEXT REFERENCES queues(id),
    active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    CHECK ((scope <> 'PARTNER') OR (partner_id IS NOT NULL)),
    CHECK (fallback_queue_id IS NULL OR fallback_queue_id <> id)
);

CREATE INDEX IF NOT EXISTS idx_queues_scope_active ON queues(scope, partner_id, active);

CREATE TABLE IF NOT EXISTS queue_members (
    id TEXT PRIMARY KEY,
    queue_id TEXT NOT NULL REFERENCES queues(id),
    agent_id TEXT NOT NULL,
    role_in_queue TEXT NOT NULL CHECK (role_in_queue IN ('AGENT','LEAD','SUPERVISOR')),
    skills_json TEXT NOT NULL DEFAULT '[]',
    partner_scope_id TEXT,
    max_concurrent INTEGER NOT NULL DEFAULT 10 CHECK (max_concurrent > 0),
    is_supervisor INTEGER NOT NULL DEFAULT 0 CHECK (is_supervisor IN (0, 1)),
    active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
    joined_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    UNIQUE (queue_id, agent_id)
);

CREATE INDEX IF NOT EXISTS idx_queue_members_agent ON queue_members(agent_id, active);

CREATE TABLE IF NOT EXISTS agent_availability (
    agent_id TEXT PRIMARY KEY,
    state TEXT NOT NULL CHECK (state IN ('AVAILABLE','ONLINE','BUSY','AWAY','OFFLINE','UNAVAILABLE')),
    capacity INTEGER NOT NULL DEFAULT 10 CHECK (capacity >= 0),
    active_tickets_count INTEGER NOT NULL DEFAULT 0 CHECK (active_tickets_count >= 0),
    partner_scope_id TEXT,
    shift_end_at TEXT,
    updated_at TEXT NOT NULL,
    row_version INTEGER NOT NULL DEFAULT 1
);

CREATE TABLE IF NOT EXISTS routing_rules (
    id TEXT PRIMARY KEY,
    code TEXT NOT NULL,
    version INTEGER NOT NULL CHECK (version >= 1),
    name TEXT NOT NULL,
    priority INTEGER NOT NULL CHECK (priority BETWEEN 0 AND 10000),
    conditions_json TEXT NOT NULL,
    target_queue_id TEXT NOT NULL REFERENCES queues(id),
    assignment_strategy TEXT NOT NULL CHECK (assignment_strategy IN ('MANUAL','ROUND_ROBIN','LEAST_LOADED')),
    is_safety_override INTEGER NOT NULL DEFAULT 0 CHECK (is_safety_override IN (0, 1)),
    status TEXT NOT NULL CHECK (status IN ('DRAFT','PUBLISHED','RETIRED')),
    active INTEGER NOT NULL DEFAULT 0 CHECK (active IN (0, 1)),
    partner_id TEXT,
    notes TEXT,
    created_by TEXT NOT NULL,
    created_at TEXT NOT NULL,
    published_at TEXT,
    UNIQUE (code, version)
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_routing_rule_active_code
    ON routing_rules(code) WHERE active = 1;
CREATE INDEX IF NOT EXISTS idx_routing_rules_eval
    ON routing_rules(active, status, is_safety_override DESC, priority ASC, id ASC);

CREATE TABLE IF NOT EXISTS classification_results (
    id TEXT PRIMARY KEY,
    ticket_id TEXT NOT NULL REFERENCES tickets(id),
    rule_id TEXT REFERENCES routing_rules(id),
    rule_code TEXT,
    rule_version INTEGER,
    selected_queue_id TEXT NOT NULL REFERENCES queues(id),
    used_fallback INTEGER NOT NULL CHECK (used_fallback IN (0, 1)),
    safety_override_applied INTEGER NOT NULL CHECK (safety_override_applied IN (0, 1)),
    reason TEXT NOT NULL,
    simulated INTEGER NOT NULL DEFAULT 0 CHECK (simulated IN (0, 1)),
    created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_classification_ticket ON classification_results(ticket_id, created_at);

CREATE TABLE IF NOT EXISTS ticket_assignments (
    id TEXT PRIMARY KEY,
    ticket_id TEXT NOT NULL REFERENCES tickets(id),
    queue_id TEXT REFERENCES queues(id),
    agent_id TEXT,
    assigned_by TEXT NOT NULL,
    assignment_type TEXT NOT NULL,
    reason TEXT NOT NULL,
    assigned_at TEXT NOT NULL,
    ended_at TEXT
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_one_active_assignment
    ON ticket_assignments(ticket_id) WHERE ended_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_assignments_agent ON ticket_assignments(agent_id, ended_at);
CREATE INDEX IF NOT EXISTS idx_assignments_queue ON ticket_assignments(queue_id, ended_at);

CREATE TABLE IF NOT EXISTS partner_profiles (
    id TEXT PRIMARY KEY,
    partner_id TEXT NOT NULL UNIQUE,
    partner_name TEXT NOT NULL,
    portal_mode TEXT NOT NULL CHECK (portal_mode IN ('PORTAL','API','EMAIL_LINK')),
    supported_categories_json TEXT NOT NULL DEFAULT '[]',
    supported_resolution_types_json TEXT NOT NULL DEFAULT '[]',
    default_queue_id TEXT REFERENCES queues(id),
    support_contacts_json TEXT NOT NULL DEFAULT '[]',
    escalation_contacts_json TEXT NOT NULL DEFAULT '[]',
    business_calendar_ref TEXT,
    sla_policy_ref TEXT,
    evidence_requirements_json TEXT NOT NULL DEFAULT '{}',
    active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS partner_cases (
    id TEXT PRIMARY KEY,
    ticket_id TEXT NOT NULL REFERENCES tickets(id),
    partner_id TEXT NOT NULL,
    scope_key TEXT NOT NULL,
    issue_category_id TEXT NOT NULL,
    status TEXT NOT NULL CHECK (status IN (
        'OPEN','ACKNOWLEDGED','IN_PROGRESS','PROPOSED_RESOLUTION',
        'DISPUTED','ACTION_PENDING','RESOLVED','CLOSED'
    )),
    order_id TEXT,
    fulfilment_unit_id TEXT,
    connection_id TEXT,
    provider TEXT,
    assigned_queue_id TEXT REFERENCES queues(id),
    assigned_partner_actor_id TEXT,
    linked_incident_id TEXT,
    entity_refs_json TEXT NOT NULL DEFAULT '[]',
    summary TEXT NOT NULL DEFAULT '',
    is_blocking INTEGER NOT NULL DEFAULT 1 CHECK (is_blocking IN (0, 1)),
    proposed_resolution_json TEXT,
    acknowledged_at TEXT,
    responded_at TEXT,
    resolved_at TEXT,
    sla_policy_ref TEXT,
    first_response_due_at TEXT,
    resolution_due_at TEXT,
    row_version INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    UNIQUE (ticket_id, partner_id, scope_key)
);

CREATE INDEX IF NOT EXISTS idx_partner_cases_partner ON partner_cases(partner_id, status, updated_at);
CREATE INDEX IF NOT EXISTS idx_partner_cases_ticket ON partner_cases(ticket_id, status);

CREATE TABLE IF NOT EXISTS partner_case_history (
    id TEXT PRIMARY KEY,
    partner_case_id TEXT NOT NULL REFERENCES partner_cases(id),
    ticket_id TEXT NOT NULL REFERENCES tickets(id),
    partner_id TEXT NOT NULL,
    from_status TEXT,
    to_status TEXT NOT NULL,
    actor_id TEXT NOT NULL,
    actor_role TEXT NOT NULL,
    note TEXT,
    changed_at TEXT NOT NULL
);

CREATE TRIGGER IF NOT EXISTS trg_partner_case_history_no_update
BEFORE UPDATE ON partner_case_history
BEGIN
    SELECT RAISE(ABORT, 'partner_case_history is append-only');
END;

CREATE TRIGGER IF NOT EXISTS trg_partner_case_history_no_delete
BEFORE DELETE ON partner_case_history
BEGIN
    SELECT RAISE(ABORT, 'partner_case_history is append-only');
END;

CREATE TABLE IF NOT EXISTS ticket_relationships (
    id TEXT PRIMARY KEY,
    ticket_id TEXT NOT NULL REFERENCES tickets(id),
    related_ticket_id TEXT NOT NULL REFERENCES tickets(id),
    relation_type TEXT NOT NULL CHECK (relation_type IN (
        'PARENT','CHILD','DUPLICATE','RELATED','RECURRENCE','MASS_INCIDENT_ROOT'
    )),
    created_by TEXT NOT NULL,
    notes TEXT,
    incident_ref TEXT,
    created_at TEXT NOT NULL,
    CHECK (ticket_id <> related_ticket_id),
    UNIQUE (ticket_id, related_ticket_id, relation_type)
);

CREATE INDEX IF NOT EXISTS idx_relationships_ticket ON ticket_relationships(ticket_id, relation_type);
CREATE INDEX IF NOT EXISTS idx_relationships_related ON ticket_relationships(related_ticket_id, relation_type);

CREATE TABLE IF NOT EXISTS ticket_participants (
    id TEXT PRIMARY KEY,
    ticket_id TEXT NOT NULL REFERENCES tickets(id),
    actor_id TEXT NOT NULL,
    participant_role TEXT NOT NULL CHECK (participant_role IN (
        'CUSTOMER','ASSIGNED_AGENT','SUPERVISOR','INTERNAL_SPECIALIST',
        'PARTNER_REPRESENTATIVE','COMPLIANCE_OFFICER','WATCHER'
    )),
    partner_id TEXT,
    can_view_internal_notes INTEGER NOT NULL DEFAULT 0 CHECK (can_view_internal_notes IN (0, 1)),
    can_reply INTEGER NOT NULL DEFAULT 1 CHECK (can_reply IN (0, 1)),
    added_by TEXT NOT NULL,
    added_at TEXT NOT NULL,
    revoked_at TEXT,
    revoked_by TEXT
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_ticket_participant_active
    ON ticket_participants(ticket_id, actor_id, participant_role) WHERE revoked_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_participants_ticket ON ticket_participants(ticket_id, revoked_at);
"""


def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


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
            json.dumps(entry.diff, sort_keys=True),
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
    dedupe_key = f"{event_type}:{aggregate_id}:{outbox_id}"
    conn.execute(
        """
        INSERT INTO event_outbox (
            id, aggregate_type, aggregate_id, event_type,
            dedupe_key, correlation_id, payload_json, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        """,
        (
            outbox_id,
            aggregate_type,
            aggregate_id,
            event_type,
            dedupe_key,
            corr,
            json.dumps(payload, sort_keys=True),
            created_at,
        ),
    )


class SQLitePhase1BRepository:
    """SQLite reference persistence for Phase 1B tables sharing DB with Phase 1A repo."""

    is_test_only = True

    def __init__(self, ticket_repo: SQLiteReferenceTicketRepository) -> None:
        self.ticket_repo = ticket_repo
        self._init_schema()

    def _connect(self) -> sqlite3.Connection:
        return self.ticket_repo._connect()

    def _finish_conn(self, conn: sqlite3.Connection) -> None:
        if self.ticket_repo._memory_conn is None:
            conn.close()

    def _init_schema(self) -> None:
        conn = self._connect()
        try:
            exists = conn.execute(
                "SELECT 1 FROM sqlite_master WHERE type='table' AND name='ticket_participants'"
            ).fetchone()
            if exists is None:
                conn.executescript(PHASE1B_SQLITE_SCHEMA)
                conn.commit()
        finally:
            self._finish_conn(conn)

    # --- Helpers for mapping rows ---
    @staticmethod
    def _row_to_category(row: sqlite3.Row) -> TicketCategory:
        schema_obj = None
        if row["form_schema_json"]:
            schema_obj = FormSchemaDef.from_dict(json.loads(row["form_schema_json"]))
        return TicketCategory(
            id=row["id"],
            code=row["code"],
            name=row["name"],
            parent_id=row["parent_id"],
            level=row["level"],
            domain_category=DomainCategory(row["domain_category"]),
            default_priority=Priority(row["default_priority"]),
            default_severity=Severity(row["default_severity"]),
            description=row["description"],
            default_queue_id=row["default_queue_id"],
            default_policy_id=row["default_policy_id"],
            form_schema=schema_obj,
            form_schema_version=row["form_schema_version"],
            evidence_required=bool(row["evidence_required"]),
            is_customer_visible=bool(row["is_customer_visible"]),
            is_internal_only=bool(row["is_internal_only"]),
            is_safety_critical=bool(row["is_safety_critical"]),
            active=bool(row["active"]),
            display_order=row["display_order"],
            metadata=json.loads(row["metadata_json"] or "{}"),
            created_at=row["created_at"],
            updated_at=row["updated_at"],
        )

    @staticmethod
    def _row_to_queue(row: sqlite3.Row) -> SupportQueue:
        return SupportQueue(
            id=row["id"],
            code=row["code"],
            name=row["name"],
            scope=QueueScope(row["scope"]),
            assignment_strategy=AssignmentStrategy(row["assignment_strategy"]),
            partner_id=row["partner_id"],
            team_name=row["team_name"],
            description=row["description"],
            default_priority=Priority(row["default_priority"]),
            max_capacity_per_agent=row["max_capacity_per_agent"],
            escalation_policy_id=row["escalation_policy_id"],
            fallback_queue_id=row["fallback_queue_id"],
            active=bool(row["active"]),
            created_at=row["created_at"],
            updated_at=row["updated_at"],
        )

    @staticmethod
    def _row_to_member(row: sqlite3.Row) -> QueueMember:
        return QueueMember(
            id=row["id"],
            queue_id=row["queue_id"],
            agent_id=row["agent_id"],
            role_in_queue=QueueMemberRole(row["role_in_queue"]),
            skills=tuple(json.loads(row["skills_json"] or "[]")),
            partner_scope_id=row["partner_scope_id"],
            max_concurrent=row["max_concurrent"],
            is_supervisor=bool(row["is_supervisor"]),
            active=bool(row["active"]),
            joined_at=row["joined_at"],
            updated_at=row["updated_at"],
        )

    @staticmethod
    def _row_to_availability(row: sqlite3.Row) -> AgentAvailability:
        return AgentAvailability(
            agent_id=row["agent_id"],
            state=AgentAvailabilityState(row["state"]),
            capacity=row["capacity"],
            active_tickets_count=row["active_tickets_count"],
            partner_scope_id=row["partner_scope_id"],
            shift_end_at=row["shift_end_at"],
            updated_at=row["updated_at"],
            row_version=row["row_version"],
        )

    @staticmethod
    def _row_to_rule(row: sqlite3.Row) -> RoutingRule:
        return RoutingRule(
            id=row["id"],
            code=row["code"],
            version=row["version"],
            name=row["name"],
            priority=row["priority"],
            conditions=json.loads(row["conditions_json"]),
            target_queue_id=row["target_queue_id"],
            assignment_strategy=AssignmentStrategy(row["assignment_strategy"]),
            is_safety_override=bool(row["is_safety_override"]),
            status=RoutingRuleStatus(row["status"]),
            active=bool(row["active"]),
            partner_id=row["partner_id"],
            notes=row["notes"],
            created_by=row["created_by"],
            created_at=row["created_at"],
            published_at=row["published_at"],
        )

    @staticmethod
    def _row_to_assignment(row: sqlite3.Row) -> TicketAssignment:
        return TicketAssignment(
            id=row["id"],
            ticket_id=row["ticket_id"],
            queue_id=row["queue_id"],
            agent_id=row["agent_id"],
            assigned_by=row["assigned_by"],
            assignment_type=row["assignment_type"],
            reason=row["reason"],
            assigned_at=row["assigned_at"],
            ended_at=row["ended_at"],
        )

    @staticmethod
    def _row_to_profile(row: sqlite3.Row) -> PartnerProfile:
        return PartnerProfile(
            id=row["id"],
            partner_id=row["partner_id"],
            partner_name=row["partner_name"],
            portal_mode=PortalMode(row["portal_mode"]),
            supported_categories=tuple(json.loads(row["supported_categories_json"] or "[]")),
            supported_resolution_types=tuple(
                json.loads(row["supported_resolution_types_json"] or "[]")
            ),
            default_queue_id=row["default_queue_id"],
            support_contacts=tuple(json.loads(row["support_contacts_json"] or "[]")),
            escalation_contacts=tuple(json.loads(row["escalation_contacts_json"] or "[]")),
            business_calendar_ref=row["business_calendar_ref"],
            sla_policy_ref=row["sla_policy_ref"],
            evidence_requirements=json.loads(row["evidence_requirements_json"] or "{}"),
            active=bool(row["active"]),
            created_at=row["created_at"],
            updated_at=row["updated_at"],
        )

    @staticmethod
    def _row_to_partner_case(row: sqlite3.Row) -> PartnerCase:
        proposed = (
            json.loads(row["proposed_resolution_json"])
            if row["proposed_resolution_json"]
            else None
        )
        return PartnerCase(
            id=row["id"],
            ticket_id=row["ticket_id"],
            partner_id=row["partner_id"],
            scope_key=row["scope_key"],
            issue_category_id=row["issue_category_id"],
            status=PartnerCaseStatus(row["status"]),
            order_id=row["order_id"],
            fulfilment_unit_id=row["fulfilment_unit_id"],
            connection_id=row["connection_id"],
            provider=row["provider"],
            assigned_queue_id=row["assigned_queue_id"],
            assigned_partner_actor_id=row["assigned_partner_actor_id"],
            linked_incident_id=row["linked_incident_id"],
            entity_refs=tuple(json.loads(row["entity_refs_json"] or "[]")),
            summary=row["summary"],
            is_blocking=bool(row["is_blocking"]),
            proposed_resolution=proposed,
            acknowledged_at=row["acknowledged_at"],
            responded_at=row["responded_at"],
            resolved_at=row["resolved_at"],
            sla_policy_ref=row["sla_policy_ref"],
            first_response_due_at=row["first_response_due_at"],
            resolution_due_at=row["resolution_due_at"],
            row_version=row["row_version"],
            created_at=row["created_at"],
            updated_at=row["updated_at"],
        )

    @staticmethod
    def _row_to_case_history(row: sqlite3.Row) -> PartnerCaseHistoryEntry:
        return PartnerCaseHistoryEntry(
            id=row["id"],
            partner_case_id=row["partner_case_id"],
            ticket_id=row["ticket_id"],
            partner_id=row["partner_id"],
            from_status=PartnerCaseStatus(row["from_status"]) if row["from_status"] else None,
            to_status=PartnerCaseStatus(row["to_status"]),
            actor_id=row["actor_id"],
            actor_role=row["actor_role"],
            note=row["note"],
            changed_at=row["changed_at"],
        )

    @staticmethod
    def _row_to_relationship(row: sqlite3.Row) -> TicketRelationship:
        return TicketRelationship(
            id=row["id"],
            ticket_id=row["ticket_id"],
            related_ticket_id=row["related_ticket_id"],
            relation_type=RelationshipType(row["relation_type"]),
            created_by=row["created_by"],
            notes=row["notes"],
            incident_ref=row["incident_ref"],
            created_at=row["created_at"],
        )

    @staticmethod
    def _row_to_participant(row: sqlite3.Row) -> TicketParticipant:
        return TicketParticipant(
            id=row["id"],
            ticket_id=row["ticket_id"],
            actor_id=row["actor_id"],
            participant_role=ParticipantRole(row["participant_role"]),
            partner_id=row["partner_id"],
            can_view_internal_notes=bool(row["can_view_internal_notes"]),
            can_reply=bool(row["can_reply"]),
            added_by=row["added_by"],
            added_at=row["added_at"],
            revoked_at=row["revoked_at"],
            revoked_by=row["revoked_by"],
        )

    # --- Categories ---
    async def create_category(
        self, category: TicketCategory, *, audit_entry: AuditLogEntry
    ) -> TicketCategory:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            schema_json = json.dumps(category.form_schema.to_dict(), sort_keys=True) if category.form_schema else None
            try:
                conn.execute(
                    """
                    INSERT INTO ticket_categories (
                        id, code, name, parent_id, level, domain_category,
                        default_priority, default_severity, description,
                        default_queue_id, default_policy_id,
                        form_schema_json, form_schema_version,
                        evidence_required, is_customer_visible, is_internal_only,
                        is_safety_critical, active, display_order, metadata_json,
                        created_at, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        category.id,
                        category.code,
                        category.name,
                        category.parent_id,
                        category.level,
                        category.domain_category.value,
                        category.default_priority.value,
                        category.default_severity.value,
                        category.description,
                        category.default_queue_id,
                        category.default_policy_id,
                        schema_json,
                        category.form_schema_version,
                        1 if category.evidence_required else 0,
                        1 if category.is_customer_visible else 0,
                        1 if category.is_internal_only else 0,
                        1 if category.is_safety_critical else 0,
                        1 if category.active else 0,
                        category.display_order,
                        json.dumps(category.metadata, sort_keys=True),
                        category.created_at,
                        category.updated_at,
                    ),
                )
            except sqlite3.IntegrityError as exc:
                conn.rollback()
                raise IdempotencyConflictError(f"Category constraint violation: {exc}") from exc
            _write_audit_tx(conn, audit_entry)
            conn.commit()
            return category
        finally:
            self._finish_conn(conn)

    async def update_category(
        self, category: TicketCategory, *, audit_entry: AuditLogEntry
    ) -> TicketCategory:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            schema_json = json.dumps(category.form_schema.to_dict(), sort_keys=True) if category.form_schema else None
            try:
                cur = conn.execute(
                    """
                    UPDATE ticket_categories
                    SET code = ?, name = ?, parent_id = ?, level = ?,
                        domain_category = ?, default_priority = ?, default_severity = ?,
                        description = ?, default_queue_id = ?, default_policy_id = ?,
                        form_schema_json = ?, form_schema_version = ?,
                        evidence_required = ?, is_customer_visible = ?, is_internal_only = ?,
                        is_safety_critical = ?, active = ?, display_order = ?,
                        metadata_json = ?, updated_at = ?
                    WHERE id = ?
                    """,
                    (
                        category.code,
                        category.name,
                        category.parent_id,
                        category.level,
                        category.domain_category.value,
                        category.default_priority.value,
                        category.default_severity.value,
                        category.description,
                        category.default_queue_id,
                        category.default_policy_id,
                        schema_json,
                        category.form_schema_version,
                        1 if category.evidence_required else 0,
                        1 if category.is_customer_visible else 0,
                        1 if category.is_internal_only else 0,
                        1 if category.is_safety_critical else 0,
                        1 if category.active else 0,
                        category.display_order,
                        json.dumps(category.metadata, sort_keys=True),
                        category.updated_at,
                        category.id,
                    ),
                )
            except sqlite3.IntegrityError as exc:
                conn.rollback()
                raise IdempotencyConflictError(f"Category update violation: {exc}") from exc
            if cur.rowcount != 1:
                conn.rollback()
                raise EntityNotFoundError(f"Category not found: {category.id}")
            _write_audit_tx(conn, audit_entry)
            conn.commit()
            return category
        finally:
            self._finish_conn(conn)

    async def get_category(self, category_id: str) -> Optional[TicketCategory]:
        conn = self._connect()
        try:
            row = conn.execute(
                "SELECT * FROM ticket_categories WHERE id = ?", (category_id,)
            ).fetchone()
            return self._row_to_category(row) if row else None
        finally:
            self._finish_conn(conn)

    async def get_category_by_code(self, code: str) -> Optional[TicketCategory]:
        conn = self._connect()
        try:
            row = conn.execute(
                "SELECT * FROM ticket_categories WHERE code = ?", (code,)
            ).fetchone()
            return self._row_to_category(row) if row else None
        finally:
            self._finish_conn(conn)

    async def list_categories(
        self,
        *,
        active_only: bool = False,
        customer_visible_only: bool = False,
    ) -> List[TicketCategory]:
        conn = self._connect()
        try:
            clauses: List[str] = []
            if active_only:
                clauses.append("active = 1")
            if customer_visible_only:
                clauses.append("is_customer_visible = 1 AND is_internal_only = 0")
            where_sql = ("WHERE " + " AND ".join(clauses)) if clauses else ""
            rows = conn.execute(
                f"SELECT * FROM ticket_categories {where_sql} ORDER BY level ASC, display_order ASC, code ASC"
            ).fetchall()
            return [self._row_to_category(r) for r in rows]
        finally:
            self._finish_conn(conn)

    async def count_tickets_for_category(self, category_id: str) -> int:
        conn = self._connect()
        try:
            row = conn.execute(
                "SELECT COUNT(1) AS cnt FROM tickets WHERE category_id = ? OR subcategory_id = ?",
                (category_id, category_id),
            ).fetchone()
            return int(row["cnt"]) if row else 0
        finally:
            self._finish_conn(conn)

    # --- Queues & Membership & Availability ---
    async def create_queue(
        self, queue: SupportQueue, *, audit_entry: AuditLogEntry
    ) -> SupportQueue:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            try:
                conn.execute(
                    """
                    INSERT INTO queues (
                        id, code, name, scope, assignment_strategy, partner_id,
                        team_name, description, default_priority, max_capacity_per_agent,
                        escalation_policy_id, fallback_queue_id, active, created_at, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        queue.id,
                        queue.code,
                        queue.name,
                        queue.scope.value,
                        queue.assignment_strategy.value,
                        queue.partner_id,
                        queue.team_name,
                        queue.description,
                        queue.default_priority.value,
                        queue.max_capacity_per_agent,
                        queue.escalation_policy_id,
                        queue.fallback_queue_id,
                        1 if queue.active else 0,
                        queue.created_at,
                        queue.updated_at,
                    ),
                )
            except sqlite3.IntegrityError as exc:
                conn.rollback()
                raise IdempotencyConflictError(f"Queue constraint violation: {exc}") from exc
            _write_audit_tx(conn, audit_entry)
            conn.commit()
            return queue
        finally:
            self._finish_conn(conn)

    async def update_queue(
        self, queue: SupportQueue, *, audit_entry: AuditLogEntry
    ) -> SupportQueue:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                """
                UPDATE queues
                SET name = ?, scope = ?, assignment_strategy = ?, partner_id = ?,
                    team_name = ?, description = ?, default_priority = ?,
                    max_capacity_per_agent = ?, escalation_policy_id = ?,
                    fallback_queue_id = ?, active = ?, updated_at = ?
                WHERE id = ?
                """,
                (
                    queue.name,
                    queue.scope.value,
                    queue.assignment_strategy.value,
                    queue.partner_id,
                    queue.team_name,
                    queue.description,
                    queue.default_priority.value,
                    queue.max_capacity_per_agent,
                    queue.escalation_policy_id,
                    queue.fallback_queue_id,
                    1 if queue.active else 0,
                    queue.updated_at,
                    queue.id,
                ),
            )
            if cur.rowcount != 1:
                conn.rollback()
                raise EntityNotFoundError(f"Queue not found: {queue.id}")
            _write_audit_tx(conn, audit_entry)
            conn.commit()
            return queue
        finally:
            self._finish_conn(conn)

    async def get_queue(self, queue_id: str) -> Optional[SupportQueue]:
        conn = self._connect()
        try:
            row = conn.execute("SELECT * FROM queues WHERE id = ?", (queue_id,)).fetchone()
            return self._row_to_queue(row) if row else None
        finally:
            self._finish_conn(conn)

    async def get_queue_by_code(self, code: str) -> Optional[SupportQueue]:
        conn = self._connect()
        try:
            row = conn.execute("SELECT * FROM queues WHERE code = ?", (code,)).fetchone()
            return self._row_to_queue(row) if row else None
        finally:
            self._finish_conn(conn)

    async def list_queues(self, *, active_only: bool = False) -> List[SupportQueue]:
        conn = self._connect()
        try:
            sql = "SELECT * FROM queues WHERE active = 1 ORDER BY code ASC" if active_only else "SELECT * FROM queues ORDER BY code ASC"
            rows = conn.execute(sql).fetchall()
            return [self._row_to_queue(r) for r in rows]
        finally:
            self._finish_conn(conn)

    async def count_active_tickets_in_queue(self, queue_id: str) -> int:
        conn = self._connect()
        try:
            row = conn.execute(
                """
                SELECT COUNT(1) AS cnt FROM tickets
                WHERE assigned_queue_id = ?
                  AND status NOT IN ('CLOSED', 'RESOLVED')
                """,
                (queue_id,),
            ).fetchone()
            return int(row["cnt"]) if row else 0
        finally:
            self._finish_conn(conn)

    async def upsert_queue_member(
        self, member: QueueMember, *, audit_entry: AuditLogEntry
    ) -> QueueMember:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            existing = conn.execute(
                "SELECT id, joined_at FROM queue_members WHERE queue_id = ? AND agent_id = ?",
                (member.queue_id, member.agent_id),
            ).fetchone()
            if existing:
                conn.execute(
                    """
                    UPDATE queue_members
                    SET role_in_queue = ?, skills_json = ?, partner_scope_id = ?,
                        max_concurrent = ?, is_supervisor = ?, active = ?, updated_at = ?
                    WHERE queue_id = ? AND agent_id = ?
                    """,
                    (
                        member.role_in_queue.value,
                        json.dumps(list(member.skills)),
                        member.partner_scope_id,
                        member.max_concurrent,
                        1 if member.is_supervisor else 0,
                        1 if member.active else 0,
                        member.updated_at,
                        member.queue_id,
                        member.agent_id,
                    ),
                )
                persisted = QueueMember(
                    id=existing["id"],
                    queue_id=member.queue_id,
                    agent_id=member.agent_id,
                    role_in_queue=member.role_in_queue,
                    skills=member.skills,
                    partner_scope_id=member.partner_scope_id,
                    max_concurrent=member.max_concurrent,
                    is_supervisor=member.is_supervisor,
                    active=member.active,
                    joined_at=existing["joined_at"],
                    updated_at=member.updated_at,
                )
            else:
                conn.execute(
                    """
                    INSERT INTO queue_members (
                        id, queue_id, agent_id, role_in_queue, skills_json,
                        partner_scope_id, max_concurrent, is_supervisor, active,
                        joined_at, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        member.id,
                        member.queue_id,
                        member.agent_id,
                        member.role_in_queue.value,
                        json.dumps(list(member.skills)),
                        member.partner_scope_id,
                        member.max_concurrent,
                        1 if member.is_supervisor else 0,
                        1 if member.active else 0,
                        member.joined_at,
                        member.updated_at,
                    ),
                )
                persisted = member
            _write_audit_tx(conn, audit_entry)
            conn.commit()
            return persisted
        finally:
            self._finish_conn(conn)

    async def get_queue_member(
        self, queue_id: str, agent_id: str
    ) -> Optional[QueueMember]:
        conn = self._connect()
        try:
            row = conn.execute(
                "SELECT * FROM queue_members WHERE queue_id = ? AND agent_id = ?",
                (queue_id, agent_id),
            ).fetchone()
            return self._row_to_member(row) if row else None
        finally:
            self._finish_conn(conn)

    async def list_queue_members(
        self, queue_id: str, *, active_only: bool = True
    ) -> List[QueueMember]:
        conn = self._connect()
        try:
            if active_only:
                rows = conn.execute(
                    "SELECT * FROM queue_members WHERE queue_id = ? AND active = 1 ORDER BY agent_id ASC",
                    (queue_id,),
                ).fetchall()
            else:
                rows = conn.execute(
                    "SELECT * FROM queue_members WHERE queue_id = ? ORDER BY agent_id ASC",
                    (queue_id,),
                ).fetchall()
            return [self._row_to_member(r) for r in rows]
        finally:
            self._finish_conn(conn)

    async def list_agent_queues(self, agent_id: str) -> List[QueueMember]:
        conn = self._connect()
        try:
            rows = conn.execute(
                "SELECT * FROM queue_members WHERE agent_id = ? AND active = 1 ORDER BY queue_id ASC",
                (agent_id,),
            ).fetchall()
            return [self._row_to_member(r) for r in rows]
        finally:
            self._finish_conn(conn)

    async def upsert_agent_availability(
        self,
        availability: AgentAvailability,
        *,
        expected_row_version: Optional[int] = None,
        audit_entry: AuditLogEntry,
    ) -> AgentAvailability:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            existing = conn.execute(
                "SELECT * FROM agent_availability WHERE agent_id = ?",
                (availability.agent_id,),
            ).fetchone()
            if existing is None:
                if expected_row_version is not None and expected_row_version != 0:
                    conn.rollback()
                    raise ConcurrencyConflictError("Availability row version mismatch")
                conn.execute(
                    """
                    INSERT INTO agent_availability (
                        agent_id, state, capacity, active_tickets_count,
                        partner_scope_id, shift_end_at, updated_at, row_version
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, 1)
                    """,
                    (
                        availability.agent_id,
                        availability.state.value,
                        availability.capacity,
                        availability.active_tickets_count,
                        availability.partner_scope_id,
                        availability.shift_end_at,
                        availability.updated_at,
                    ),
                )
                persisted = AgentAvailability(
                    agent_id=availability.agent_id,
                    state=availability.state,
                    capacity=availability.capacity,
                    active_tickets_count=availability.active_tickets_count,
                    partner_scope_id=availability.partner_scope_id,
                    shift_end_at=availability.shift_end_at,
                    updated_at=availability.updated_at,
                    row_version=1,
                )
            else:
                if expected_row_version is not None and int(existing["row_version"]) != expected_row_version:
                    conn.rollback()
                    raise ConcurrencyConflictError("Agent availability optimistic lock conflict")
                new_ver = int(existing["row_version"]) + 1
                conn.execute(
                    """
                    UPDATE agent_availability
                    SET state = ?, capacity = ?, partner_scope_id = ?,
                        shift_end_at = ?, updated_at = ?, row_version = ?
                    WHERE agent_id = ?
                    """,
                    (
                        availability.state.value,
                        availability.capacity,
                        availability.partner_scope_id,
                        availability.shift_end_at,
                        availability.updated_at,
                        new_ver,
                        availability.agent_id,
                    ),
                )
                persisted = AgentAvailability(
                    agent_id=availability.agent_id,
                    state=availability.state,
                    capacity=availability.capacity,
                    active_tickets_count=int(existing["active_tickets_count"]),
                    partner_scope_id=availability.partner_scope_id,
                    shift_end_at=availability.shift_end_at,
                    updated_at=availability.updated_at,
                    row_version=new_ver,
                )
            _write_audit_tx(conn, audit_entry)
            conn.commit()
            return persisted
        finally:
            self._finish_conn(conn)

    async def get_agent_availability(
        self, agent_id: str
    ) -> Optional[AgentAvailability]:
        conn = self._connect()
        try:
            row = conn.execute(
                "SELECT * FROM agent_availability WHERE agent_id = ?", (agent_id,)
            ).fetchone()
            return self._row_to_availability(row) if row else None
        finally:
            self._finish_conn(conn)

    async def list_agent_availability(
        self, *, state: Optional[AgentAvailabilityState] = None
    ) -> List[AgentAvailability]:
        conn = self._connect()
        try:
            if state is not None:
                rows = conn.execute(
                    "SELECT * FROM agent_availability WHERE state = ? ORDER BY agent_id ASC",
                    (state.value,),
                ).fetchall()
            else:
                rows = conn.execute(
                    "SELECT * FROM agent_availability ORDER BY agent_id ASC"
                ).fetchall()
            return [self._row_to_availability(r) for r in rows]
        finally:
            self._finish_conn(conn)

    # --- Routing Rules ---
    async def create_routing_rule(
        self, rule: RoutingRule, *, audit_entry: AuditLogEntry
    ) -> RoutingRule:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            try:
                conn.execute(
                    """
                    INSERT INTO routing_rules (
                        id, code, version, name, priority, conditions_json,
                        target_queue_id, assignment_strategy, is_safety_override,
                        status, active, partner_id, notes, created_by, created_at, published_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        rule.id,
                        rule.code,
                        rule.version,
                        rule.name,
                        rule.priority,
                        json.dumps(rule.conditions, sort_keys=True),
                        rule.target_queue_id,
                        rule.assignment_strategy.value,
                        1 if rule.is_safety_override else 0,
                        rule.status.value,
                        1 if rule.active else 0,
                        rule.partner_id,
                        rule.notes,
                        rule.created_by,
                        rule.created_at,
                        rule.published_at,
                    ),
                )
            except sqlite3.IntegrityError as exc:
                conn.rollback()
                raise IdempotencyConflictError(f"Routing rule constraint violation: {exc}") from exc
            _write_audit_tx(conn, audit_entry)
            conn.commit()
            return rule
        finally:
            self._finish_conn(conn)

    async def update_routing_rule_status(
        self,
        rule_id: str,
        *,
        status: RoutingRuleStatus,
        active: bool,
        published_at: Optional[str],
        audit_entry: AuditLogEntry,
    ) -> RoutingRule:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            row = conn.execute(
                "SELECT * FROM routing_rules WHERE id = ?", (rule_id,)
            ).fetchone()
            if not row:
                conn.rollback()
                raise EntityNotFoundError(f"Routing rule not found: {rule_id}")
            if active:
                conn.execute(
                    "UPDATE routing_rules SET active = 0, status = 'RETIRED' WHERE code = ? AND id <> ? AND active = 1",
                    (row["code"], rule_id),
                )
            conn.execute(
                """
                UPDATE routing_rules
                SET status = ?, active = ?, published_at = COALESCE(?, published_at)
                WHERE id = ?
                """,
                (status.value, 1 if active else 0, published_at, rule_id),
            )
            _write_audit_tx(conn, audit_entry)
            conn.commit()
            updated = conn.execute(
                "SELECT * FROM routing_rules WHERE id = ?", (rule_id,)
            ).fetchone()
            return self._row_to_rule(updated)
        finally:
            self._finish_conn(conn)

    async def get_routing_rule(self, rule_id: str) -> Optional[RoutingRule]:
        conn = self._connect()
        try:
            row = conn.execute(
                "SELECT * FROM routing_rules WHERE id = ?", (rule_id,)
            ).fetchone()
            return self._row_to_rule(row) if row else None
        finally:
            self._finish_conn(conn)

    async def list_routing_rules(
        self, *, active_only: bool = False
    ) -> List[RoutingRule]:
        conn = self._connect()
        try:
            if active_only:
                rows = conn.execute(
                    """
                    SELECT * FROM routing_rules
                    WHERE active = 1 AND status = 'PUBLISHED'
                    ORDER BY is_safety_override DESC, priority ASC, id ASC
                    """
                ).fetchall()
            else:
                rows = conn.execute(
                    "SELECT * FROM routing_rules ORDER BY is_safety_override DESC, priority ASC, code ASC, version DESC"
                ).fetchall()
            return [self._row_to_rule(r) for r in rows]
        finally:
            self._finish_conn(conn)

    async def record_classification(
        self, result: ClassificationResult
    ) -> ClassificationResult:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            conn.execute(
                """
                INSERT INTO classification_results (
                    id, ticket_id, rule_id, rule_code, rule_version,
                    selected_queue_id, used_fallback, safety_override_applied,
                    reason, simulated, created_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    result.id,
                    result.ticket_id,
                    result.rule_id,
                    result.rule_code,
                    result.rule_version,
                    result.selected_queue_id,
                    1 if result.used_fallback else 0,
                    1 if result.safety_override_applied else 0,
                    result.reason,
                    1 if result.simulated else 0,
                    result.created_at,
                ),
            )
            conn.commit()
            return result
        finally:
            self._finish_conn(conn)

    async def list_classifications(
        self, ticket_id: str
    ) -> List[ClassificationResult]:
        conn = self._connect()
        try:
            rows = conn.execute(
                "SELECT * FROM classification_results WHERE ticket_id = ? ORDER BY created_at ASC",
                (ticket_id,),
            ).fetchall()
            return [
                ClassificationResult(
                    id=r["id"],
                    ticket_id=r["ticket_id"],
                    rule_id=r["rule_id"],
                    rule_code=r["rule_code"],
                    rule_version=r["rule_version"],
                    selected_queue_id=r["selected_queue_id"],
                    used_fallback=bool(r["used_fallback"]),
                    safety_override_applied=bool(r["safety_override_applied"]),
                    reason=r["reason"],
                    simulated=bool(r["simulated"]),
                    created_at=r["created_at"],
                )
                for r in rows
            ]
        finally:
            self._finish_conn(conn)

    # --- Assignments & Atomic Optimistic Concurrency ---
    async def assign_ticket(
        self,
        *,
        ticket_id: str,
        expected_row_version: int,
        queue_id: Optional[str],
        agent_id: Optional[str],
        assignment: TicketAssignment,
        audit_entry: AuditLogEntry,
        outbox_payload: Dict[str, Any],
        simulate_post_update_error: bool = False,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Tuple[TicketAssignment, int]:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            assert_lease_fence_tx(conn, lease_guard)
            trow = conn.execute(
                "SELECT id, assigned_agent_id, row_version FROM tickets WHERE id = ?",
                (ticket_id,),
            ).fetchone()
            if trow is None:
                conn.rollback()
                raise EntityNotFoundError(f"Ticket not found: {ticket_id}")
            if int(trow["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError(
                    f"Ticket optimistic lock conflict: expected {expected_row_version}, got {trow['row_version']}"
                )
            prev_agent_id = trow["assigned_agent_id"]
            new_row_version = expected_row_version + 1
            now = assignment.assigned_at

            cur = conn.execute(
                """
                UPDATE tickets
                SET assigned_queue_id = ?, assigned_agent_id = ?,
                    row_version = ?, updated_at = ?
                WHERE id = ? AND row_version = ?
                """,
                (
                    queue_id,
                    agent_id,
                    new_row_version,
                    now,
                    ticket_id,
                    expected_row_version,
                ),
            )
            if cur.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent ticket assignment lost race")

            conn.execute(
                "UPDATE ticket_assignments SET ended_at = ? WHERE ticket_id = ? AND ended_at IS NULL",
                (now, ticket_id),
            )
            try:
                conn.execute(
                    """
                    INSERT INTO ticket_assignments (
                        id, ticket_id, queue_id, agent_id, assigned_by,
                        assignment_type, reason, assigned_at, ended_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL)
                    """,
                    (
                        assignment.id,
                        assignment.ticket_id,
                        assignment.queue_id,
                        assignment.agent_id,
                        assignment.assigned_by,
                        assignment.assignment_type,
                        assignment.reason,
                        assignment.assigned_at,
                    ),
                )
            except sqlite3.IntegrityError as exc:
                conn.rollback()
                raise ConcurrencyConflictError(f"Active assignment conflict: {exc}") from exc

            if prev_agent_id and prev_agent_id != agent_id:
                conn.execute(
                    """
                    UPDATE agent_availability
                    SET active_tickets_count = CASE
                        WHEN active_tickets_count > 0 THEN active_tickets_count - 1
                        ELSE 0 END,
                        updated_at = ?
                    WHERE agent_id = ?
                    """,
                    (now, prev_agent_id),
                )
            if agent_id and agent_id != prev_agent_id:
                conn.execute(
                    """
                    UPDATE agent_availability
                    SET active_tickets_count = active_tickets_count + 1,
                        updated_at = ?
                    WHERE agent_id = ?
                    """,
                    (now, agent_id),
                )

            _write_audit_tx(conn, audit_entry)
            _write_outbox_tx(
                conn,
                outbox_id=f"ob_{assignment.id}",
                event_type=str(outbox_payload.get("event_type", "support.ticket.assigned")),
                aggregate_type="TICKET",
                aggregate_id=ticket_id,
                payload=outbox_payload,
                created_at=now,
            )
            if simulate_post_update_error:
                raise RuntimeError("Simulated mid-transaction persistence failure")
            conn.commit()
            return assignment, new_row_version
        except Exception:
            conn.rollback()
            raise
        finally:
            self._finish_conn(conn)

    async def get_active_assignment(
        self, ticket_id: str
    ) -> Optional[TicketAssignment]:
        conn = self._connect()
        try:
            row = conn.execute(
                "SELECT * FROM ticket_assignments WHERE ticket_id = ? AND ended_at IS NULL",
                (ticket_id,),
            ).fetchone()
            return self._row_to_assignment(row) if row else None
        finally:
            self._finish_conn(conn)

    async def list_assignment_history(
        self, ticket_id: str
    ) -> List[TicketAssignment]:
        conn = self._connect()
        try:
            rows = conn.execute(
                "SELECT * FROM ticket_assignments WHERE ticket_id = ? ORDER BY assigned_at ASC, rowid ASC",
                (ticket_id,),
            ).fetchall()
            return [self._row_to_assignment(r) for r in rows]
        finally:
            self._finish_conn(conn)

    # --- Partner Profiles & Partner Cases ---
    async def upsert_partner_profile(
        self, profile: PartnerProfile, *, audit_entry: AuditLogEntry
    ) -> PartnerProfile:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            existing = conn.execute(
                "SELECT id, created_at FROM partner_profiles WHERE partner_id = ?",
                (profile.partner_id,),
            ).fetchone()
            if existing:
                conn.execute(
                    """
                    UPDATE partner_profiles
                    SET partner_name = ?, portal_mode = ?, supported_categories_json = ?,
                        supported_resolution_types_json = ?, default_queue_id = ?,
                        support_contacts_json = ?, escalation_contacts_json = ?,
                        business_calendar_ref = ?, sla_policy_ref = ?,
                        evidence_requirements_json = ?, active = ?, updated_at = ?
                    WHERE partner_id = ?
                    """,
                    (
                        profile.partner_name,
                        profile.portal_mode.value,
                        json.dumps(list(profile.supported_categories)),
                        json.dumps(list(profile.supported_resolution_types)),
                        profile.default_queue_id,
                        json.dumps(list(profile.support_contacts)),
                        json.dumps(list(profile.escalation_contacts)),
                        profile.business_calendar_ref,
                        profile.sla_policy_ref,
                        json.dumps(profile.evidence_requirements, sort_keys=True),
                        1 if profile.active else 0,
                        profile.updated_at,
                        profile.partner_id,
                    ),
                )
                persisted = PartnerProfile(
                    id=existing["id"],
                    partner_id=profile.partner_id,
                    partner_name=profile.partner_name,
                    portal_mode=profile.portal_mode,
                    supported_categories=profile.supported_categories,
                    supported_resolution_types=profile.supported_resolution_types,
                    default_queue_id=profile.default_queue_id,
                    support_contacts=profile.support_contacts,
                    escalation_contacts=profile.escalation_contacts,
                    business_calendar_ref=profile.business_calendar_ref,
                    sla_policy_ref=profile.sla_policy_ref,
                    evidence_requirements=profile.evidence_requirements,
                    active=profile.active,
                    created_at=existing["created_at"],
                    updated_at=profile.updated_at,
                )
            else:
                conn.execute(
                    """
                    INSERT INTO partner_profiles (
                        id, partner_id, partner_name, portal_mode,
                        supported_categories_json, supported_resolution_types_json,
                        default_queue_id, support_contacts_json, escalation_contacts_json,
                        business_calendar_ref, sla_policy_ref, evidence_requirements_json,
                        active, created_at, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        profile.id,
                        profile.partner_id,
                        profile.partner_name,
                        profile.portal_mode.value,
                        json.dumps(list(profile.supported_categories)),
                        json.dumps(list(profile.supported_resolution_types)),
                        profile.default_queue_id,
                        json.dumps(list(profile.support_contacts)),
                        json.dumps(list(profile.escalation_contacts)),
                        profile.business_calendar_ref,
                        profile.sla_policy_ref,
                        json.dumps(profile.evidence_requirements, sort_keys=True),
                        1 if profile.active else 0,
                        profile.created_at,
                        profile.updated_at,
                    ),
                )
                persisted = profile
            _write_audit_tx(conn, audit_entry)
            conn.commit()
            return persisted
        finally:
            self._finish_conn(conn)

    async def get_partner_profile(
        self, partner_id: str
    ) -> Optional[PartnerProfile]:
        conn = self._connect()
        try:
            row = conn.execute(
                "SELECT * FROM partner_profiles WHERE partner_id = ?", (partner_id,)
            ).fetchone()
            return self._row_to_profile(row) if row else None
        finally:
            self._finish_conn(conn)

    async def list_partner_profiles(
        self, *, active_only: bool = False
    ) -> List[PartnerProfile]:
        conn = self._connect()
        try:
            sql = (
                "SELECT * FROM partner_profiles WHERE active = 1 ORDER BY partner_name ASC"
                if active_only
                else "SELECT * FROM partner_profiles ORDER BY partner_name ASC"
            )
            rows = conn.execute(sql).fetchall()
            return [self._row_to_profile(r) for r in rows]
        finally:
            self._finish_conn(conn)

    async def create_partner_case(
        self,
        case: PartnerCase,
        history: PartnerCaseHistoryEntry,
        *,
        audit_entry: AuditLogEntry,
        outbox_payload: Dict[str, Any],
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> PartnerCase:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            assert_lease_fence_tx(conn, lease_guard)
            try:
                conn.execute(
                    """
                    INSERT INTO partner_cases (
                        id, ticket_id, partner_id, scope_key, issue_category_id,
                        status, order_id, fulfilment_unit_id, connection_id, provider,
                        assigned_queue_id, assigned_partner_actor_id, linked_incident_id,
                        entity_refs_json, summary, is_blocking, proposed_resolution_json,
                        acknowledged_at, responded_at, resolved_at,
                        sla_policy_ref, first_response_due_at, resolution_due_at,
                        row_version, created_at, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        case.id,
                        case.ticket_id,
                        case.partner_id,
                        case.scope_key,
                        case.issue_category_id,
                        case.status.value,
                        case.order_id,
                        case.fulfilment_unit_id,
                        case.connection_id,
                        case.provider,
                        case.assigned_queue_id,
                        case.assigned_partner_actor_id,
                        case.linked_incident_id,
                        json.dumps(list(case.entity_refs)),
                        case.summary,
                        1 if case.is_blocking else 0,
                        json.dumps(case.proposed_resolution, sort_keys=True)
                        if case.proposed_resolution is not None
                        else None,
                        case.acknowledged_at,
                        case.responded_at,
                        case.resolved_at,
                        case.sla_policy_ref,
                        case.first_response_due_at,
                        case.resolution_due_at,
                        case.row_version,
                        case.created_at,
                        case.updated_at,
                    ),
                )
            except sqlite3.IntegrityError as exc:
                conn.rollback()
                raise IdempotencyConflictError(
                    f"Partner case constraint or duplicate scope violation: {exc}"
                ) from exc

            conn.execute(
                """
                INSERT INTO partner_case_history (
                    id, partner_case_id, ticket_id, partner_id,
                    from_status, to_status, actor_id, actor_role, note, changed_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    history.id,
                    history.partner_case_id,
                    history.ticket_id,
                    history.partner_id,
                    history.from_status.value if history.from_status else None,
                    history.to_status.value,
                    history.actor_id,
                    history.actor_role,
                    history.note,
                    history.changed_at,
                ),
            )
            _write_audit_tx(conn, audit_entry)
            _write_outbox_tx(
                conn,
                outbox_id=f"ob_{case.id}",
                event_type=str(outbox_payload.get("event_type", "support.partner_case.created")),
                aggregate_type="PARTNER_CASE",
                aggregate_id=case.id,
                payload=outbox_payload,
                created_at=case.created_at,
            )
            conn.commit()
            return case
        finally:
            self._finish_conn(conn)

    async def get_partner_case(self, case_id: str) -> Optional[PartnerCase]:
        conn = self._connect()
        try:
            row = conn.execute(
                "SELECT * FROM partner_cases WHERE id = ?", (case_id,)
            ).fetchone()
            return self._row_to_partner_case(row) if row else None
        finally:
            self._finish_conn(conn)

    async def list_partner_cases_for_ticket(
        self, ticket_id: str
    ) -> List[PartnerCase]:
        conn = self._connect()
        try:
            rows = conn.execute(
                "SELECT * FROM partner_cases WHERE ticket_id = ? ORDER BY created_at ASC",
                (ticket_id,),
            ).fetchall()
            return [self._row_to_partner_case(r) for r in rows]
        finally:
            self._finish_conn(conn)

    async def list_partner_cases_for_partner(
        self,
        partner_id: str,
        *,
        status: Optional[PartnerCaseStatus] = None,
        limit: int = 50,
        offset: int = 0,
    ) -> List[PartnerCase]:
        conn = self._connect()
        try:
            if status is not None:
                rows = conn.execute(
                    """
                    SELECT * FROM partner_cases
                    WHERE partner_id = ? AND status = ?
                    ORDER BY updated_at DESC LIMIT ? OFFSET ?
                    """,
                    (partner_id, status.value, limit, offset),
                ).fetchall()
            else:
                rows = conn.execute(
                    """
                    SELECT * FROM partner_cases
                    WHERE partner_id = ?
                    ORDER BY updated_at DESC LIMIT ? OFFSET ?
                    """,
                    (partner_id, limit, offset),
                ).fetchall()
            return [self._row_to_partner_case(r) for r in rows]
        finally:
            self._finish_conn(conn)

    async def update_partner_case(
        self,
        case: PartnerCase,
        *,
        expected_row_version: int,
        history: PartnerCaseHistoryEntry,
        audit_entry: AuditLogEntry,
        outbox_payload: Dict[str, Any],
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> PartnerCase:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            assert_lease_fence_tx(conn, lease_guard)
            new_ver = expected_row_version + 1
            cur = conn.execute(
                """
                UPDATE partner_cases
                SET status = ?, assigned_partner_actor_id = ?,
                    proposed_resolution_json = ?, acknowledged_at = ?,
                    responded_at = ?, resolved_at = ?, summary = ?,
                    row_version = ?, updated_at = ?
                WHERE id = ? AND row_version = ?
                """,
                (
                    case.status.value,
                    case.assigned_partner_actor_id,
                    json.dumps(case.proposed_resolution, sort_keys=True)
                    if case.proposed_resolution is not None
                    else None,
                    case.acknowledged_at,
                    case.responded_at,
                    case.resolved_at,
                    case.summary,
                    new_ver,
                    case.updated_at,
                    case.id,
                    expected_row_version,
                ),
            )
            if cur.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Partner case optimistic lock conflict")

            conn.execute(
                """
                INSERT INTO partner_case_history (
                    id, partner_case_id, ticket_id, partner_id,
                    from_status, to_status, actor_id, actor_role, note, changed_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    history.id,
                    history.partner_case_id,
                    history.ticket_id,
                    history.partner_id,
                    history.from_status.value if history.from_status else None,
                    history.to_status.value,
                    history.actor_id,
                    history.actor_role,
                    history.note,
                    history.changed_at,
                ),
            )
            _write_audit_tx(conn, audit_entry)
            _write_outbox_tx(
                conn,
                outbox_id=f"ob_{history.id}",
                event_type=str(outbox_payload.get("event_type", "support.partner_case.updated")),
                aggregate_type="PARTNER_CASE",
                aggregate_id=case.id,
                payload=outbox_payload,
                created_at=case.updated_at,
            )
            conn.commit()
            updated = conn.execute(
                "SELECT * FROM partner_cases WHERE id = ?", (case.id,)
            ).fetchone()
            return self._row_to_partner_case(updated)
        finally:
            self._finish_conn(conn)

    async def list_partner_case_history(
        self, partner_case_id: str
    ) -> List[PartnerCaseHistoryEntry]:
        conn = self._connect()
        try:
            rows = conn.execute(
                "SELECT * FROM partner_case_history WHERE partner_case_id = ? ORDER BY changed_at ASC, rowid ASC",
                (partner_case_id,),
            ).fetchall()
            return [self._row_to_case_history(r) for r in rows]
        finally:
            self._finish_conn(conn)

    # --- Relationships & Participants ---
    async def create_relationship(
        self,
        relationship: TicketRelationship,
        *,
        audit_entry: AuditLogEntry,
        check_cycle_types: Tuple[RelationshipType, ...] = (),
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> TicketRelationship:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            assert_lease_fence_tx(conn, lease_guard)
            if check_cycle_types:
                placeholders = ",".join("?" for _ in check_cycle_types)
                rows = conn.execute(
                    f"SELECT ticket_id, related_ticket_id, relation_type FROM ticket_relationships WHERE relation_type IN ({placeholders})",
                    tuple(rt.value for rt in check_cycle_types),
                ).fetchall()
                adj: Dict[str, Set[str]] = {}
                for row in rows:
                    if row["relation_type"] == RelationshipType.CHILD.value:
                        u, v = str(row["related_ticket_id"]), str(row["ticket_id"])
                    else:
                        u, v = str(row["ticket_id"]), str(row["related_ticket_id"])
                    adj.setdefault(u, set()).add(v)
                if relationship.relation_type == RelationshipType.CHILD:
                    new_u, new_v = relationship.related_ticket_id, relationship.ticket_id
                else:
                    new_u, new_v = relationship.ticket_id, relationship.related_ticket_id
                queue: deque = deque([new_v])
                visited: Set[str] = set()
                while queue:
                    cur = queue.popleft()
                    if cur == new_u:
                        conn.rollback()
                        raise ValidationError("Circular ticket relationship hierarchy rejected")
                    if cur in visited:
                        continue
                    visited.add(cur)
                    for nxt in adj.get(cur, ()):
                        queue.append(nxt)
            try:
                conn.execute(
                    """
                    INSERT INTO ticket_relationships (
                        id, ticket_id, related_ticket_id, relation_type,
                        created_by, notes, incident_ref, created_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        relationship.id,
                        relationship.ticket_id,
                        relationship.related_ticket_id,
                        relationship.relation_type.value,
                        relationship.created_by,
                        relationship.notes,
                        relationship.incident_ref,
                        relationship.created_at,
                    ),
                )
            except sqlite3.IntegrityError as exc:
                conn.rollback()
                raise IdempotencyConflictError(
                    f"Ticket relationship violation: {exc}"
                ) from exc
            _write_audit_tx(conn, audit_entry)
            conn.commit()
            return relationship
        finally:
            self._finish_conn(conn)

    async def list_relationships(
        self, ticket_id: str
    ) -> List[TicketRelationship]:
        conn = self._connect()
        try:
            rows = conn.execute(
                """
                SELECT * FROM ticket_relationships
                WHERE ticket_id = ? OR related_ticket_id = ?
                ORDER BY created_at ASC
                """,
                (ticket_id, ticket_id),
            ).fetchall()
            return [self._row_to_relationship(r) for r in rows]
        finally:
            self._finish_conn(conn)

    async def delete_relationship(
        self,
        relationship_id: str,
        *,
        audit_entry: AuditLogEntry,
    ) -> None:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                "DELETE FROM ticket_relationships WHERE id = ?", (relationship_id,)
            )
            if cur.rowcount != 1:
                conn.rollback()
                raise EntityNotFoundError(f"Relationship not found: {relationship_id}")
            _write_audit_tx(conn, audit_entry)
            conn.commit()
        finally:
            self._finish_conn(conn)

    async def list_all_relationships_of_types(
        self, relation_types: Tuple[RelationshipType, ...]
    ) -> List[TicketRelationship]:
        conn = self._connect()
        try:
            placeholders = ",".join("?" for _ in relation_types)
            rows = conn.execute(
                f"SELECT * FROM ticket_relationships WHERE relation_type IN ({placeholders})",
                tuple(rt.value for rt in relation_types),
            ).fetchall()
            return [self._row_to_relationship(r) for r in rows]
        finally:
            self._finish_conn(conn)

    async def add_participant(
        self,
        participant: TicketParticipant,
        *,
        audit_entry: AuditLogEntry,
    ) -> TicketParticipant:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            try:
                conn.execute(
                    """
                    INSERT INTO ticket_participants (
                        id, ticket_id, actor_id, participant_role,
                        partner_id, can_view_internal_notes, can_reply,
                        added_by, added_at, revoked_at, revoked_by
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL)
                    """,
                    (
                        participant.id,
                        participant.ticket_id,
                        participant.actor_id,
                        participant.participant_role.value,
                        participant.partner_id,
                        1 if participant.can_view_internal_notes else 0,
                        1 if participant.can_reply else 0,
                        participant.added_by,
                        participant.added_at,
                    ),
                )
            except sqlite3.IntegrityError as exc:
                conn.rollback()
                raise IdempotencyConflictError(
                    f"Participant constraint violation: {exc}"
                ) from exc
            _write_audit_tx(conn, audit_entry)
            conn.commit()
            return participant
        finally:
            self._finish_conn(conn)

    async def revoke_participant(
        self,
        participant_id: str,
        *,
        revoked_by: str,
        revoked_at: str,
        audit_entry: AuditLogEntry,
    ) -> TicketParticipant:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                """
                UPDATE ticket_participants
                SET revoked_at = ?, revoked_by = ?
                WHERE id = ? AND revoked_at IS NULL
                """,
                (revoked_at, revoked_by, participant_id),
            )
            if cur.rowcount != 1:
                conn.rollback()
                raise EntityNotFoundError(
                    f"Active participant not found: {participant_id}"
                )
            _write_audit_tx(conn, audit_entry)
            conn.commit()
            row = conn.execute(
                "SELECT * FROM ticket_participants WHERE id = ?", (participant_id,)
            ).fetchone()
            return self._row_to_participant(row)
        finally:
            self._finish_conn(conn)

    async def list_participants(
        self, ticket_id: str, *, include_revoked: bool = False
    ) -> List[TicketParticipant]:
        conn = self._connect()
        try:
            if include_revoked:
                rows = conn.execute(
                    "SELECT * FROM ticket_participants WHERE ticket_id = ? ORDER BY added_at ASC",
                    (ticket_id,),
                ).fetchall()
            else:
                rows = conn.execute(
                    "SELECT * FROM ticket_participants WHERE ticket_id = ? AND revoked_at IS NULL ORDER BY added_at ASC",
                    (ticket_id,),
                ).fetchall()
            return [self._row_to_participant(r) for r in rows]
        finally:
            self._finish_conn(conn)

    async def get_participant(
        self, participant_id: str
    ) -> Optional[TicketParticipant]:
        conn = self._connect()
        try:
            row = conn.execute(
                "SELECT * FROM ticket_participants WHERE id = ?", (participant_id,)
            ).fetchone()
            return self._row_to_participant(row) if row else None
        finally:
            self._finish_conn(conn)
