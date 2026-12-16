-- Health Tribe Customer Support SQLite Reference Schema (Phase 1A + 1B + 2A + 2B)
-- Total Physical Reference Tables Verified: 24
-- Tables: agent_availability, audit_log, business_calendars, classification_results, escalation_rules, event_outbox, partner_case_history, partner_cases, partner_profiles, policy_versions, queue_members, queues, routing_rules, sla_events, sla_instances, sla_policies, ticket_assignments, ticket_categories, ticket_entity_links, ticket_messages, ticket_participants, ticket_relationships, ticket_status_history, tickets
-- Connection Initialization sets: PRAGMA foreign_keys = ON;
PRAGMA foreign_keys = ON;

-- TABLE: agent_availability (table: agent_availability)
CREATE TABLE agent_availability (
    agent_id TEXT PRIMARY KEY,
    state TEXT NOT NULL CHECK (state IN ('AVAILABLE','ONLINE','BUSY','AWAY','OFFLINE','UNAVAILABLE')),
    capacity INTEGER NOT NULL DEFAULT 10 CHECK (capacity >= 0),
    active_tickets_count INTEGER NOT NULL DEFAULT 0 CHECK (active_tickets_count >= 0),
    partner_scope_id TEXT,
    shift_end_at TEXT,
    updated_at TEXT NOT NULL,
    row_version INTEGER NOT NULL DEFAULT 1
);

-- TABLE: audit_log (table: audit_log)
CREATE TABLE audit_log (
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

-- TABLE: business_calendars (table: business_calendars)
CREATE TABLE business_calendars (
    id TEXT PRIMARY KEY,
    code TEXT NOT NULL,
    version INTEGER NOT NULL CHECK (version >= 1),
    name TEXT NOT NULL,
    timezone TEXT NOT NULL,
    working_hours_json TEXT NOT NULL,
    holidays_json TEXT NOT NULL DEFAULT '[]',
    exceptions_json TEXT NOT NULL DEFAULT '[]',
    is_continuous_24x7 INTEGER NOT NULL DEFAULT 0 CHECK (is_continuous_24x7 IN (0, 1)),
    partner_id TEXT,
    active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
    created_by TEXT NOT NULL,
    created_at TEXT NOT NULL,
    UNIQUE (code, version)
);

-- TABLE: classification_results (table: classification_results)
CREATE TABLE classification_results (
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

-- TABLE: escalation_rules (table: escalation_rules)
CREATE TABLE escalation_rules (
    id TEXT PRIMARY KEY,
    policy_id TEXT NOT NULL REFERENCES sla_policies(id),
    timer_type TEXT NOT NULL CHECK (timer_type IN (
        'FIRST_RESPONSE', 'PARTNER_ACK', 'PARTNER_RESPONSE', 'RESOLUTION', 'CUSTOMER_UPDATE'
    )),
    level INTEGER NOT NULL CHECK (level BETWEEN 1 AND 3),
    threshold_seconds INTEGER NOT NULL CHECK (threshold_seconds > 0),
    target_queue_id TEXT,
    target_partner_id TEXT,
    target_actor_id TEXT,
    notify_roles_json TEXT NOT NULL DEFAULT '[]',
    repeat_interval_seconds INTEGER,
    active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
    created_by TEXT NOT NULL,
    created_at TEXT NOT NULL,
    UNIQUE (policy_id, timer_type, level)
);

-- TABLE: event_outbox (table: event_outbox)
CREATE TABLE event_outbox (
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

-- TABLE: partner_case_history (table: partner_case_history)
CREATE TABLE partner_case_history (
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

-- TABLE: partner_cases (table: partner_cases)
CREATE TABLE partner_cases (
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

-- TABLE: partner_profiles (table: partner_profiles)
CREATE TABLE partner_profiles (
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

-- TABLE: policy_versions (table: policy_versions)
CREATE TABLE policy_versions (
    id TEXT PRIMARY KEY,
    policy_id TEXT NOT NULL,
    version INTEGER NOT NULL,
    config_json TEXT NOT NULL,
    checksum TEXT NOT NULL,
    published_at TEXT NOT NULL,
    UNIQUE (policy_id, version)
);

-- TABLE: queue_members (table: queue_members)
CREATE TABLE queue_members (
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

-- TABLE: queues (table: queues)
CREATE TABLE queues (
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

-- TABLE: routing_rules (table: routing_rules)
CREATE TABLE routing_rules (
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

-- TABLE: sla_events (table: sla_events)
CREATE TABLE sla_events (
    id TEXT PRIMARY KEY,
    instance_id TEXT NOT NULL REFERENCES sla_instances(id),
    ticket_id TEXT NOT NULL REFERENCES tickets(id),
    partner_case_id TEXT,
    event_type TEXT NOT NULL CHECK (event_type IN (
        'STARTED', 'PAUSED', 'RESUMED', 'WARNING_TRIGGERED',
        'BREACHED', 'ESCALATED', 'COMPLETED', 'CYCLE_RESET', 'CANCELLED'
    )),
    escalation_level INTEGER,
    idempotency_key TEXT NOT NULL UNIQUE,
    actor_id TEXT,
    reason TEXT NOT NULL,
    metadata_json TEXT NOT NULL DEFAULT '{}',
    occurred_at TEXT NOT NULL
);

-- TABLE: sla_instances (table: sla_instances)
CREATE TABLE sla_instances (
    id TEXT PRIMARY KEY,
    ticket_id TEXT NOT NULL REFERENCES tickets(id),
    partner_case_id TEXT,
    partner_id TEXT,
    timer_type TEXT NOT NULL CHECK (timer_type IN (
        'FIRST_RESPONSE', 'PARTNER_ACK', 'PARTNER_RESPONSE', 'RESOLUTION', 'CUSTOMER_UPDATE'
    )),
    policy_id TEXT NOT NULL REFERENCES sla_policies(id),
    policy_version INTEGER NOT NULL,
    calendar_id TEXT REFERENCES business_calendars(id),
    calendar_version INTEGER,
    continuous_clock INTEGER NOT NULL DEFAULT 0 CHECK (continuous_clock IN (0, 1)),
    started_at TEXT NOT NULL,
    last_resumed_at TEXT,
    deadline_at TEXT NOT NULL,
    warning_at TEXT,
    paused_at TEXT,
    target_seconds INTEGER NOT NULL CHECK (target_seconds > 0),
    remaining_seconds INTEGER NOT NULL CHECK (remaining_seconds >= 0),
    warning_triggered_at TEXT,
    breached_at TEXT,
    state TEXT NOT NULL CHECK (state IN (
        'RUNNING', 'PAUSED', 'AT_RISK', 'BREACHED', 'COMPLETED', 'CANCELLED'
    )),
    generation INTEGER NOT NULL DEFAULT 1 CHECK (generation >= 1),
    escalation_level INTEGER NOT NULL DEFAULT 0 CHECK (escalation_level BETWEEN 0 AND 3),
    cycle_count INTEGER NOT NULL DEFAULT 1 CHECK (cycle_count >= 1),
    completed_at TEXT,
    row_version INTEGER NOT NULL DEFAULT 1,
    updated_at TEXT NOT NULL
);

-- TABLE: sla_policies (table: sla_policies)
CREATE TABLE sla_policies (
    id TEXT PRIMARY KEY,
    code TEXT NOT NULL,
    version INTEGER NOT NULL CHECK (version >= 1),
    name TEXT NOT NULL,
    status TEXT NOT NULL CHECK (status IN ('DRAFT', 'PUBLISHED', 'RETIRED')),
    priority TEXT,
    severity TEXT,
    domain_category TEXT,
    category_id TEXT,
    partner_id TEXT,
    calendar_id TEXT REFERENCES business_calendars(id),
    calendar_version INTEGER,
    continuous_clock INTEGER NOT NULL DEFAULT 0 CHECK (continuous_clock IN (0, 1)),
    timers_json TEXT NOT NULL,
    warning_ratio_pct INTEGER NOT NULL CHECK (warning_ratio_pct BETWEEN 1 AND 99),
    pause_rules_json TEXT NOT NULL DEFAULT '{}',
    recurrence_rules_json TEXT NOT NULL DEFAULT '{}',
    approval_required INTEGER NOT NULL DEFAULT 0 CHECK (approval_required IN (0, 1)),
    escalation_policy_ref TEXT,
    effective_from TEXT,
    effective_until TEXT,
    row_version INTEGER NOT NULL DEFAULT 1,
    created_by TEXT NOT NULL,
    published_by TEXT,
    published_at TEXT,
    created_at TEXT NOT NULL,
    UNIQUE (code, version)
);

-- TABLE: ticket_assignments (table: ticket_assignments)
CREATE TABLE ticket_assignments (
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

-- TABLE: ticket_categories (table: ticket_categories)
CREATE TABLE ticket_categories (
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

-- TABLE: ticket_entity_links (table: ticket_entity_links)
CREATE TABLE ticket_entity_links (
    id TEXT PRIMARY KEY,
    ticket_id TEXT NOT NULL REFERENCES tickets(id) ON DELETE CASCADE,
    entity_type TEXT NOT NULL,
    entity_id TEXT NOT NULL,
    partner_id TEXT,
    line_id TEXT,
    external_ref TEXT,
    snapshot_json TEXT NOT NULL,
    created_at TEXT NOT NULL
);

-- TABLE: ticket_messages (table: ticket_messages)
CREATE TABLE ticket_messages (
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

-- TABLE: ticket_participants (table: ticket_participants)
CREATE TABLE ticket_participants (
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

-- TABLE: ticket_relationships (table: ticket_relationships)
CREATE TABLE ticket_relationships (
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

-- TABLE: ticket_status_history (table: ticket_status_history)
CREATE TABLE ticket_status_history (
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

-- TABLE: tickets (table: tickets)
CREATE TABLE tickets (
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

-- INDEX: idx_assignments_agent (table: ticket_assignments)
CREATE INDEX idx_assignments_agent ON ticket_assignments(agent_id, ended_at);

-- INDEX: idx_assignments_queue (table: ticket_assignments)
CREATE INDEX idx_assignments_queue ON ticket_assignments(queue_id, ended_at);

-- INDEX: idx_calendars_code_ver (table: business_calendars)
CREATE INDEX idx_calendars_code_ver
    ON business_calendars (code, version DESC);

-- INDEX: idx_calendars_partner (table: business_calendars)
CREATE INDEX idx_calendars_partner
    ON business_calendars (partner_id, active);

-- INDEX: idx_categories_active_vis (table: ticket_categories)
CREATE INDEX idx_categories_active_vis ON ticket_categories(active, is_customer_visible, is_internal_only);

-- INDEX: idx_categories_parent (table: ticket_categories)
CREATE INDEX idx_categories_parent ON ticket_categories(parent_id, display_order);

-- INDEX: idx_classification_ticket (table: classification_results)
CREATE INDEX idx_classification_ticket ON classification_results(ticket_id, created_at);

-- INDEX: idx_participants_ticket (table: ticket_participants)
CREATE INDEX idx_participants_ticket ON ticket_participants(ticket_id, revoked_at);

-- INDEX: idx_partner_cases_partner (table: partner_cases)
CREATE INDEX idx_partner_cases_partner ON partner_cases(partner_id, status, updated_at);

-- INDEX: idx_partner_cases_ticket (table: partner_cases)
CREATE INDEX idx_partner_cases_ticket ON partner_cases(ticket_id, status);

-- INDEX: idx_queue_members_agent (table: queue_members)
CREATE INDEX idx_queue_members_agent ON queue_members(agent_id, active);

-- INDEX: idx_queues_scope_active (table: queues)
CREATE INDEX idx_queues_scope_active ON queues(scope, partner_id, active);

-- INDEX: idx_relationships_related (table: ticket_relationships)
CREATE INDEX idx_relationships_related ON ticket_relationships(related_ticket_id, relation_type);

-- INDEX: idx_relationships_ticket (table: ticket_relationships)
CREATE INDEX idx_relationships_ticket ON ticket_relationships(ticket_id, relation_type);

-- INDEX: idx_routing_rules_eval (table: routing_rules)
CREATE INDEX idx_routing_rules_eval
    ON routing_rules(active, status, is_safety_override DESC, priority ASC, id ASC);

-- INDEX: idx_sla_events_instance (table: sla_events)
CREATE INDEX idx_sla_events_instance
    ON sla_events (instance_id, occurred_at ASC);

-- INDEX: idx_sla_events_ticket (table: sla_events)
CREATE INDEX idx_sla_events_ticket
    ON sla_events (ticket_id, occurred_at ASC);

-- INDEX: idx_sla_instances_due (table: sla_instances)
CREATE INDEX idx_sla_instances_due
    ON sla_instances (state, deadline_at);

-- INDEX: idx_sla_instances_partner (table: sla_instances)
CREATE INDEX idx_sla_instances_partner
    ON sla_instances (partner_id, state);

-- INDEX: idx_sla_instances_ticket (table: sla_instances)
CREATE INDEX idx_sla_instances_ticket
    ON sla_instances (ticket_id, generation DESC, timer_type);

-- INDEX: idx_sla_instances_warn (table: sla_instances)
CREATE INDEX idx_sla_instances_warn
    ON sla_instances (state, warning_at);

-- INDEX: idx_sla_policies_lookup (table: sla_policies)
CREATE INDEX idx_sla_policies_lookup
    ON sla_policies (status, priority, partner_id, category_id, version DESC);

-- INDEX: idx_ticket_entity_links_entity (table: ticket_entity_links)
CREATE INDEX idx_ticket_entity_links_entity
    ON ticket_entity_links (entity_type, entity_id);

-- INDEX: idx_ticket_entity_links_partner (table: ticket_entity_links)
CREATE INDEX idx_ticket_entity_links_partner
    ON ticket_entity_links (partner_id, entity_type);

-- INDEX: idx_tickets_customer (table: tickets)
CREATE INDEX idx_tickets_customer
    ON tickets (customer_id, created_at DESC);

-- INDEX: idx_tickets_status_priority (table: tickets)
CREATE INDEX idx_tickets_status_priority
    ON tickets (status, priority, created_at);

-- INDEX: uq_active_sla_timer (table: sla_instances)
CREATE UNIQUE INDEX uq_active_sla_timer
    ON sla_instances (ticket_id, COALESCE(partner_case_id, ''), timer_type)
    WHERE state IN ('RUNNING', 'PAUSED', 'AT_RISK');

-- INDEX: uq_one_active_assignment (table: ticket_assignments)
CREATE UNIQUE INDEX uq_one_active_assignment
    ON ticket_assignments(ticket_id) WHERE ended_at IS NULL;

-- INDEX: uq_routing_rule_active_code (table: routing_rules)
CREATE UNIQUE INDEX uq_routing_rule_active_code
    ON routing_rules(code) WHERE active = 1;

-- INDEX: uq_ticket_entity_link_scope (table: ticket_entity_links)
CREATE UNIQUE INDEX uq_ticket_entity_link_scope
    ON ticket_entity_links (ticket_id, entity_type, entity_id, COALESCE(line_id, ''));

-- INDEX: uq_ticket_messages_client_id (table: ticket_messages)
CREATE UNIQUE INDEX uq_ticket_messages_client_id
    ON ticket_messages (ticket_id, COALESCE(sender_id, ''), client_message_id)
    WHERE client_message_id IS NOT NULL;

-- INDEX: uq_ticket_participant_active (table: ticket_participants)
CREATE UNIQUE INDEX uq_ticket_participant_active
    ON ticket_participants(ticket_id, actor_id, participant_role) WHERE revoked_at IS NULL;

-- TRIGGER: trg_audit_log_no_delete (table: audit_log)
CREATE TRIGGER trg_audit_log_no_delete
BEFORE DELETE ON audit_log
BEGIN
    SELECT RAISE(ABORT, 'audit_log is append-only');
END;

-- TRIGGER: trg_audit_log_no_update (table: audit_log)
CREATE TRIGGER trg_audit_log_no_update
BEFORE UPDATE ON audit_log
BEGIN
    SELECT RAISE(ABORT, 'audit_log is append-only');
END;

-- TRIGGER: trg_business_calendars_no_update (table: business_calendars)
CREATE TRIGGER trg_business_calendars_no_update
BEFORE UPDATE ON business_calendars
BEGIN
    SELECT RAISE(ABORT, 'business_calendars versions are immutable');
END;

-- TRIGGER: trg_escalation_rules_no_delete (table: escalation_rules)
CREATE TRIGGER trg_escalation_rules_no_delete
BEFORE DELETE ON escalation_rules
BEGIN
    SELECT RAISE(ABORT, 'escalation_rules cannot be deleted');
END;

-- TRIGGER: trg_escalation_rules_require_draft_insert (table: escalation_rules)
CREATE TRIGGER trg_escalation_rules_require_draft_insert
BEFORE INSERT ON escalation_rules
WHEN COALESCE((SELECT status FROM sla_policies WHERE id = NEW.policy_id), '') != 'DRAFT'
BEGIN
    SELECT RAISE(ABORT, 'escalation_rules can only be added to DRAFT sla_policies');
END;

-- TRIGGER: trg_escalation_rules_require_draft_update (table: escalation_rules)
CREATE TRIGGER trg_escalation_rules_require_draft_update
BEFORE UPDATE ON escalation_rules
WHEN COALESCE((SELECT status FROM sla_policies WHERE id = OLD.policy_id), '') != 'DRAFT'
BEGIN
    SELECT RAISE(ABORT, 'escalation_rules are immutable once policy leaves DRAFT');
END;

-- TRIGGER: trg_partner_case_history_no_delete (table: partner_case_history)
CREATE TRIGGER trg_partner_case_history_no_delete
BEFORE DELETE ON partner_case_history
BEGIN
    SELECT RAISE(ABORT, 'partner_case_history is append-only');
END;

-- TRIGGER: trg_partner_case_history_no_update (table: partner_case_history)
CREATE TRIGGER trg_partner_case_history_no_update
BEFORE UPDATE ON partner_case_history
BEGIN
    SELECT RAISE(ABORT, 'partner_case_history is append-only');
END;

-- TRIGGER: trg_policy_versions_no_delete (table: policy_versions)
CREATE TRIGGER trg_policy_versions_no_delete
BEFORE DELETE ON policy_versions
BEGIN
    SELECT RAISE(ABORT, 'policy_versions is append-only');
END;

-- TRIGGER: trg_policy_versions_no_update (table: policy_versions)
CREATE TRIGGER trg_policy_versions_no_update
BEFORE UPDATE ON policy_versions
BEGIN
    SELECT RAISE(ABORT, 'policy_versions is append-only');
END;

-- TRIGGER: trg_sla_events_no_delete (table: sla_events)
CREATE TRIGGER trg_sla_events_no_delete
BEFORE DELETE ON sla_events
BEGIN
    SELECT RAISE(ABORT, 'sla_events is append-only');
END;

-- TRIGGER: trg_sla_events_no_update (table: sla_events)
CREATE TRIGGER trg_sla_events_no_update
BEFORE UPDATE ON sla_events
BEGIN
    SELECT RAISE(ABORT, 'sla_events is append-only');
END;

-- TRIGGER: trg_sla_policies_immutable_after_draft (table: sla_policies)
CREATE TRIGGER trg_sla_policies_immutable_after_draft
BEFORE UPDATE ON sla_policies
WHEN OLD.status != 'DRAFT' AND NOT (
    OLD.status = 'PUBLISHED'
    AND NEW.status = 'RETIRED'
    AND NEW.code IS OLD.code
    AND NEW.version IS OLD.version
    AND NEW.name IS OLD.name
    AND NEW.priority IS OLD.priority
    AND NEW.severity IS OLD.severity
    AND NEW.domain_category IS OLD.domain_category
    AND NEW.category_id IS OLD.category_id
    AND NEW.partner_id IS OLD.partner_id
    AND NEW.calendar_id IS OLD.calendar_id
    AND NEW.calendar_version IS OLD.calendar_version
    AND NEW.continuous_clock IS OLD.continuous_clock
    AND NEW.timers_json IS OLD.timers_json
    AND NEW.warning_ratio_pct IS OLD.warning_ratio_pct
    AND NEW.pause_rules_json IS OLD.pause_rules_json
    AND NEW.recurrence_rules_json IS OLD.recurrence_rules_json
    AND NEW.approval_required IS OLD.approval_required
    AND NEW.escalation_policy_ref IS OLD.escalation_policy_ref
    AND NEW.effective_from IS OLD.effective_from
    AND NEW.effective_until IS OLD.effective_until
)
BEGIN
    SELECT RAISE(ABORT, 'published or retired sla_policies are immutable');
END;

-- TRIGGER: trg_ticket_status_history_no_delete (table: ticket_status_history)
CREATE TRIGGER trg_ticket_status_history_no_delete
BEFORE DELETE ON ticket_status_history
BEGIN
    SELECT RAISE(ABORT, 'ticket_status_history is append-only');
END;

-- TRIGGER: trg_ticket_status_history_no_update (table: ticket_status_history)
CREATE TRIGGER trg_ticket_status_history_no_update
BEFORE UPDATE ON ticket_status_history
BEGIN
    SELECT RAISE(ABORT, 'ticket_status_history is append-only');
END;
