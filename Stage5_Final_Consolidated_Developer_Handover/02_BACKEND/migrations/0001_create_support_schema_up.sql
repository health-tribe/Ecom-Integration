-- Health Tribe Customer Support PostgreSQL 17 Schema Migration (UP)
-- Generated directly from verified 52-table, 76-index, 29-trigger Customer Support persistence model.

BEGIN;

CREATE SCHEMA IF NOT EXISTS support;
SET LOCAL search_path TO support, public;

CREATE TABLE IF NOT EXISTS support.policy_versions (
    id TEXT PRIMARY KEY,
    policy_id TEXT NOT NULL,
    version INTEGER NOT NULL,
    config_json TEXT NOT NULL,
    checksum TEXT NOT NULL,
    published_at TEXT NOT NULL,
    UNIQUE (policy_id, version)
);

CREATE TABLE IF NOT EXISTS support.tickets (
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

CREATE TABLE IF NOT EXISTS support.ticket_entity_links (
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

CREATE TABLE IF NOT EXISTS support.ticket_messages (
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

CREATE TABLE IF NOT EXISTS support.ticket_status_history (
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

CREATE TABLE IF NOT EXISTS support.audit_log (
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

CREATE TABLE IF NOT EXISTS support.event_outbox (
    id TEXT PRIMARY KEY,
    aggregate_type TEXT NOT NULL,
    aggregate_id TEXT NOT NULL,
    event_type TEXT NOT NULL,
    dedupe_key TEXT NOT NULL UNIQUE,
    correlation_id TEXT NOT NULL,
    payload_json TEXT NOT NULL,
    created_at TEXT NOT NULL,
    published_at TEXT
, attempts INTEGER NOT NULL DEFAULT 0, last_error TEXT, next_attempt_at TEXT);

CREATE TABLE IF NOT EXISTS support.ticket_categories (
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

CREATE TABLE IF NOT EXISTS support.queues (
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

CREATE TABLE IF NOT EXISTS support.queue_members (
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

CREATE TABLE IF NOT EXISTS support.agent_availability (
    agent_id TEXT PRIMARY KEY,
    state TEXT NOT NULL CHECK (state IN ('AVAILABLE','ONLINE','BUSY','AWAY','OFFLINE','UNAVAILABLE')),
    capacity INTEGER NOT NULL DEFAULT 10 CHECK (capacity >= 0),
    active_tickets_count INTEGER NOT NULL DEFAULT 0 CHECK (active_tickets_count >= 0),
    partner_scope_id TEXT,
    shift_end_at TEXT,
    updated_at TEXT NOT NULL,
    row_version INTEGER NOT NULL DEFAULT 1
);

CREATE TABLE IF NOT EXISTS support.routing_rules (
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

CREATE TABLE IF NOT EXISTS support.classification_results (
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

CREATE TABLE IF NOT EXISTS support.ticket_assignments (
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

CREATE TABLE IF NOT EXISTS support.partner_profiles (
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

CREATE TABLE IF NOT EXISTS support.partner_cases (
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

CREATE TABLE IF NOT EXISTS support.partner_case_history (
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

CREATE TABLE IF NOT EXISTS support.ticket_relationships (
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

CREATE TABLE IF NOT EXISTS support.ticket_participants (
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

CREATE TABLE IF NOT EXISTS support.business_calendars (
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

CREATE TABLE IF NOT EXISTS support.sla_policies (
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

CREATE TABLE IF NOT EXISTS support.sla_instances (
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

CREATE TABLE IF NOT EXISTS support.sla_events (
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

CREATE TABLE IF NOT EXISTS support.escalation_rules (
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

CREATE TABLE IF NOT EXISTS support.event_inbox (
    id TEXT PRIMARY KEY,
    source TEXT NOT NULL,
    source_event_id TEXT NOT NULL,
    event_type TEXT NOT NULL,
    schema_version INTEGER NOT NULL CHECK (schema_version >= 1),
    entity_type TEXT NOT NULL,
    entity_id TEXT NOT NULL,
    partner_id TEXT,
    source_version INTEGER,
    source_occurred_at TEXT,
    correlation_id TEXT NOT NULL,
    payload_hash TEXT NOT NULL,
    payload_json TEXT NOT NULL,
    state TEXT NOT NULL DEFAULT 'PENDING' CHECK (state IN (
        'PENDING', 'PROCESSED', 'STALE', 'SKIPPED', 'DUPLICATE', 'CONFLICT', 'FAILED', 'DEAD_LETTER'
    )),
    attempts INTEGER NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    last_error TEXT,
    received_at TEXT NOT NULL,
    processed_at TEXT,
    UNIQUE (source, source_event_id)
);

CREATE TABLE IF NOT EXISTS support.automation_rules (
    id TEXT PRIMARY KEY,
    code TEXT NOT NULL,
    version INTEGER NOT NULL CHECK (version >= 1),
    name TEXT NOT NULL,
    event_type TEXT NOT NULL,
    conditions_json TEXT NOT NULL,
    actions_json TEXT NOT NULL,
    cooldown_seconds INTEGER NOT NULL DEFAULT 0 CHECK (cooldown_seconds >= 0),
    max_executions_per_ticket INTEGER NOT NULL DEFAULT 5 CHECK (max_executions_per_ticket >= 1),
    status TEXT NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT', 'PUBLISHED', 'RETIRED')),
    active INTEGER NOT NULL DEFAULT 0 CHECK (active IN (0, 1)),
    kill_switch INTEGER NOT NULL DEFAULT 0 CHECK (kill_switch IN (0, 1)),
    row_version INTEGER NOT NULL DEFAULT 1,
    created_by TEXT NOT NULL,
    published_by TEXT,
    published_at TEXT,
    created_at TEXT NOT NULL,
    UNIQUE (code, version)
);

CREATE TABLE IF NOT EXISTS support.automation_runs (
    id TEXT PRIMARY KEY,
    rule_id TEXT NOT NULL REFERENCES automation_rules(id),
    event_id TEXT NOT NULL REFERENCES event_inbox(id),
    ticket_id TEXT REFERENCES tickets(id),
    state TEXT NOT NULL CHECK (state IN (
        'MATCHED', 'EXECUTED', 'SKIPPED', 'COOLDOWN', 'FAILED', 'SIMULATED'
    )),
    result_json TEXT NOT NULL DEFAULT '{}',
    executed_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS support.jobs (
    id TEXT PRIMARY KEY,
    kind TEXT NOT NULL,
    dedupe_key TEXT NOT NULL UNIQUE,
    state TEXT NOT NULL DEFAULT 'PENDING' CHECK (state IN (
        'PENDING', 'LEASED', 'COMPLETED', 'DEAD_LETTER'
    )),
    run_at TEXT NOT NULL,
    lease_until TEXT,
    lease_owner TEXT,
    fencing_token INTEGER NOT NULL DEFAULT 0 CHECK (fencing_token >= 0),
    attempts INTEGER NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    max_attempts INTEGER NOT NULL DEFAULT 5 CHECK (max_attempts >= 1),
    payload_json TEXT NOT NULL,
    last_error_code TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS support.dead_letter_jobs (
    id TEXT PRIMARY KEY,
    job_id TEXT NOT NULL REFERENCES jobs(id),
    kind TEXT NOT NULL,
    original_dedupe_key TEXT NOT NULL,
    failure_code TEXT NOT NULL,
    sanitized_error TEXT NOT NULL,
    payload_json TEXT NOT NULL,
    failed_at TEXT NOT NULL,
    replayed_at TEXT,
    replayed_by TEXT
);

CREATE TABLE IF NOT EXISTS support.automation_controls (
    id TEXT PRIMARY KEY CHECK (id = 'global'),
    global_kill_switch INTEGER NOT NULL DEFAULT 0 CHECK (global_kill_switch IN (0, 1)),
    updated_by TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    reason TEXT
);

CREATE TABLE IF NOT EXISTS support.event_outbox_consumers (
    outbox_id TEXT NOT NULL REFERENCES event_outbox(id),
    consumer_name TEXT NOT NULL,
    state TEXT NOT NULL DEFAULT 'PENDING' CHECK (state IN ('PENDING', 'PROCESSED', 'FAILED', 'DEAD_LETTER')),
    attempts INTEGER NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    max_attempts INTEGER NOT NULL DEFAULT 5 CHECK (max_attempts >= 1),
    next_attempt_at TEXT,
    last_error TEXT,
    updated_at TEXT NOT NULL,
    processed_at TEXT,
    PRIMARY KEY (outbox_id, consumer_name)
);

CREATE TABLE IF NOT EXISTS support.automation_effect_ledger (
    effect_key TEXT PRIMARY KEY,
    event_id TEXT NOT NULL,
    rule_id TEXT,
    action_index INTEGER NOT NULL DEFAULT 0,
    action_type TEXT NOT NULL,
    target_entity_id TEXT,
    status TEXT NOT NULL,
    result_json TEXT NOT NULL,
    created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS support.event_entity_cursors (
    namespace_key TEXT PRIMARY KEY,
    source TEXT NOT NULL,
    partner_id TEXT NOT NULL DEFAULT '',
    entity_type TEXT NOT NULL,
    entity_id TEXT NOT NULL,
    event_type TEXT NOT NULL,
    last_source_version INTEGER,
    last_occurred_at TEXT,
    last_payload_hash TEXT NOT NULL,
    last_event_id TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS support.resolution_policies (
    id TEXT PRIMARY KEY,
    code TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    category_id TEXT,
    domain_category TEXT,
    partner_id TEXT,
    priority_precedence INTEGER NOT NULL DEFAULT 100,
    active INTEGER NOT NULL DEFAULT 1,
    current_version INTEGER NOT NULL DEFAULT 0,
    row_version INTEGER NOT NULL DEFAULT 1,
    created_by TEXT NOT NULL,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS support.resolution_actions (
    id TEXT PRIMARY KEY,
    ticket_id TEXT NOT NULL REFERENCES tickets(id),
    partner_case_id TEXT REFERENCES partner_cases(id),
    policy_version_id TEXT NOT NULL REFERENCES policy_versions(id),
    action_type TEXT NOT NULL,
    approval_state TEXT NOT NULL DEFAULT 'NOT_REQUIRED',
    execution_state TEXT NOT NULL DEFAULT 'PROPOSED',
    financial_state TEXT NOT NULL DEFAULT 'NONE',
    partner_recovery_state TEXT NOT NULL DEFAULT 'NOT_APPLICABLE',
    financial_authority TEXT NOT NULL DEFAULT 'NONE',
    order_id TEXT,
    line_id TEXT,
    quantity INTEGER,
    payment_id TEXT,
    partner_id TEXT,
    amount TEXT,
    amount_minor INTEGER,
    currency TEXT,
    command_key TEXT NOT NULL UNIQUE,
    canonical_action_id TEXT,
    operation_id TEXT,
    external_ref TEXT,
    context_snapshot_hash TEXT NOT NULL,
    payload_json TEXT NOT NULL,
    payload_hash TEXT NOT NULL,
    proposed_by TEXT NOT NULL,
    expires_at TEXT,
    last_error_code TEXT,
    last_error TEXT,
    row_version INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    CHECK (amount_minor IS NULL OR amount_minor > 0),
    CHECK ((amount IS NULL) = (currency IS NULL)),
    CHECK ((amount IS NULL) = (amount_minor IS NULL)),
    CHECK (quantity IS NULL OR quantity > 0)
);

CREATE TABLE IF NOT EXISTS support.action_approvals (
    id TEXT PRIMARY KEY,
    action_id TEXT NOT NULL REFERENCES resolution_actions(id),
    reviewer_id TEXT NOT NULL,
    reviewer_role TEXT NOT NULL,
    decision TEXT NOT NULL CHECK (decision IN ('APPROVED', 'REJECTED')),
    payload_hash TEXT NOT NULL,
    context_snapshot_hash TEXT NOT NULL,
    policy_version_id TEXT NOT NULL,
    remarks TEXT,
    decided_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS support.ticket_attachments (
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

CREATE TABLE IF NOT EXISTS support.staged_attachments (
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

CREATE TABLE IF NOT EXISTS support.notification_templates (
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

CREATE TABLE IF NOT EXISTS support.notification_deliveries (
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

CREATE TABLE IF NOT EXISTS support.knowledge_articles (
    id TEXT PRIMARY KEY,
    slug TEXT NOT NULL,
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    summary TEXT NOT NULL DEFAULT '',
    keywords_json TEXT NOT NULL DEFAULT '[]',
    category_id TEXT REFERENCES ticket_categories(id),
    domain_category TEXT,
    locale TEXT NOT NULL DEFAULT 'en-IN',
    version INTEGER NOT NULL,
    state TEXT NOT NULL DEFAULT 'DRAFT',
    audience TEXT NOT NULL DEFAULT 'CUSTOMER',
    related_actions_json TEXT NOT NULL DEFAULT '[]',
    effective_from TEXT,
    effective_until TEXT,
    review_notes TEXT,
    is_test_content INTEGER NOT NULL DEFAULT 0,
    row_version INTEGER NOT NULL DEFAULT 1,
    created_by TEXT NOT NULL,
    published_by TEXT,
    published_at TEXT,
    retired_at TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    UNIQUE (slug, locale, version)
);

CREATE TABLE IF NOT EXISTS support.customer_feedback (
    id TEXT PRIMARY KEY,
    ticket_id TEXT NOT NULL REFERENCES tickets(id),
    customer_id TEXT NOT NULL,
    resolution_cycle INTEGER NOT NULL DEFAULT 1,
    score INTEGER NOT NULL CHECK (score >= 1),
    feedback_category TEXT NOT NULL DEFAULT 'OVERALL',
    comment TEXT,
    resolved_confirmed INTEGER NOT NULL DEFAULT 0,
    dissatisfied_flag INTEGER NOT NULL DEFAULT 0,
    policy_version_id TEXT NOT NULL,
    idempotency_key TEXT NOT NULL,
    metadata_json TEXT NOT NULL DEFAULT '{}',
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    UNIQUE (ticket_id, resolution_cycle),
    UNIQUE (customer_id, idempotency_key)
);

CREATE TABLE IF NOT EXISTS support.chat_sessions (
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

CREATE TABLE IF NOT EXISTS support.chat_intent_rules (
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

CREATE TABLE IF NOT EXISTS support.chat_flow_definitions (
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

CREATE TABLE IF NOT EXISTS support.chat_flow_versions (
    id TEXT PRIMARY KEY,
    flow_id TEXT NOT NULL REFERENCES chat_flow_definitions(id),
    version INTEGER NOT NULL,
    snapshot_json TEXT NOT NULL,
    published_by TEXT NOT NULL,
    published_at TEXT NOT NULL,
    UNIQUE (flow_id, version)
);

CREATE TABLE IF NOT EXISTS support.chat_messages (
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

CREATE TABLE IF NOT EXISTS support.human_support_channel_configs (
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

CREATE TABLE IF NOT EXISTS support.callback_requests (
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

CREATE TABLE IF NOT EXISTS support.callback_events (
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

CREATE TABLE IF NOT EXISTS support.admin_saved_views (
    id TEXT PRIMARY KEY,
    owner_actor_id TEXT NOT NULL,
    scope_type TEXT NOT NULL CHECK (scope_type IN ('TICKET_QUEUE', 'REPORT')),
    name TEXT NOT NULL,
    is_personal_default INTEGER NOT NULL DEFAULT 0,
    filters_json TEXT NOT NULL DEFAULT '{}',
    grouping_json TEXT NOT NULL DEFAULT '{}',
    columns_json TEXT NOT NULL DEFAULT '[]',
    shared_roles_json TEXT NOT NULL DEFAULT '[]',
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    UNIQUE (owner_actor_id, scope_type, name)
);

CREATE TABLE IF NOT EXISTS support.admin_export_jobs (
    id TEXT PRIMARY KEY,
    requested_by TEXT NOT NULL,
    actor_role TEXT NOT NULL,
    partner_scope_json TEXT NOT NULL DEFAULT '[]',
    dataset TEXT NOT NULL,
    export_format TEXT NOT NULL CHECK (export_format IN ('CSV', 'XLSX', 'PDF', 'JSON')),
    filters_json TEXT NOT NULL DEFAULT '{}',
    selected_ids_json TEXT NOT NULL DEFAULT '[]',
    columns_json TEXT NOT NULL DEFAULT '[]',
    status TEXT NOT NULL CHECK (status IN ('PROCESSING', 'READY', 'FAILED', 'EXPIRED', 'CANCELLED')),
    row_count INTEGER NOT NULL DEFAULT 0,
    content_bytes BYTEA,
    content_sha256 TEXT,
    mime_type TEXT,
    expires_at TEXT NOT NULL,
    error_message TEXT,
    metadata_json TEXT NOT NULL DEFAULT '{}',
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

-- Indexes & Partial Unique Constraints (76)
CREATE INDEX IF NOT EXISTS idx_action_approvals_action ON support.action_approvals (action_id, decided_at ASC);
CREATE INDEX IF NOT EXISTS idx_admin_export_jobs_actor ON support.admin_export_jobs (requested_by, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_admin_export_jobs_status ON support.admin_export_jobs (status, expires_at);
CREATE INDEX IF NOT EXISTS idx_admin_saved_views_owner ON support.admin_saved_views (owner_actor_id, scope_type, is_personal_default);
CREATE INDEX IF NOT EXISTS idx_assignments_agent ON support.ticket_assignments(agent_id, ended_at);
CREATE INDEX IF NOT EXISTS idx_assignments_queue ON support.ticket_assignments(queue_id, ended_at);
CREATE INDEX IF NOT EXISTS idx_automation_rules_lookup ON support.automation_rules (event_type, status, active, kill_switch, version DESC);
CREATE INDEX IF NOT EXISTS idx_automation_runs_ticket ON support.automation_runs (rule_id, ticket_id, executed_at DESC);
CREATE INDEX IF NOT EXISTS idx_calendars_code_ver ON support.business_calendars (code, version DESC);
CREATE INDEX IF NOT EXISTS idx_calendars_partner ON support.business_calendars (partner_id, active);
CREATE INDEX IF NOT EXISTS idx_callback_events_cb_time ON support.callback_events (callback_id, occurred_at ASC);
CREATE INDEX IF NOT EXISTS idx_callback_requests_agent_status ON support.callback_requests (assigned_agent_id, status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_callback_requests_cust_status ON support.callback_requests (customer_id, status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_callback_requests_sla ON support.callback_requests (status, sla_due_at, created_at ASC);
CREATE INDEX IF NOT EXISTS idx_callback_requests_slot ON support.callback_requests (COALESCE(scheduled_slot_id, preferred_slot_id), status);
CREATE INDEX IF NOT EXISTS idx_callback_requests_ticket_created ON support.callback_requests (ticket_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_callback_requests_prio_status ON support.callback_requests (priority, status, created_at ASC);
CREATE INDEX IF NOT EXISTS idx_categories_active_vis ON support.ticket_categories(active, is_customer_visible, is_internal_only);
CREATE INDEX IF NOT EXISTS idx_categories_parent ON support.ticket_categories(parent_id, display_order);
CREATE INDEX IF NOT EXISTS idx_chat_messages_session_time ON support.chat_messages (chat_session_id, created_at ASC);
CREATE INDEX IF NOT EXISTS idx_chat_sessions_cust_active ON support.chat_sessions (customer_id, status, last_activity_at DESC);
CREATE INDEX IF NOT EXISTS idx_classification_ticket ON support.classification_results(ticket_id, created_at);
CREATE INDEX IF NOT EXISTS idx_customer_feedback_created ON support.customer_feedback (created_at DESC, score);
CREATE INDEX IF NOT EXISTS idx_event_inbox_cursor ON support.event_inbox (source, entity_type, entity_id, source_version DESC, source_occurred_at DESC);
CREATE INDEX IF NOT EXISTS idx_event_inbox_state_received ON support.event_inbox (state, received_at ASC);
CREATE INDEX IF NOT EXISTS idx_jobs_due ON support.jobs (state, run_at ASC);
CREATE INDEX IF NOT EXISTS idx_jobs_lease ON support.jobs (state, lease_until ASC);
CREATE INDEX IF NOT EXISTS idx_kb_retrieval ON support.knowledge_articles (state, audience, locale, category_id);
CREATE INDEX IF NOT EXISTS idx_notification_deliveries_due ON support.notification_deliveries (state, next_attempt_at);
CREATE INDEX IF NOT EXISTS idx_notification_deliveries_lease ON support.notification_deliveries (state, lease_expires_at);
CREATE INDEX IF NOT EXISTS idx_notification_deliveries_provider_msg ON support.notification_deliveries (provider_message_id);
CREATE INDEX IF NOT EXISTS idx_notification_deliveries_ticket ON support.notification_deliveries (ticket_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_notification_templates_lookup ON support.notification_templates (code, channel, locale, active, version DESC);
CREATE INDEX IF NOT EXISTS idx_outbox_consumers_due ON support.event_outbox_consumers (consumer_name, state, next_attempt_at ASC);
CREATE INDEX IF NOT EXISTS idx_outbox_event_type_created ON support.event_outbox (event_type, created_at ASC);
CREATE INDEX IF NOT EXISTS idx_outbox_unpublished ON support.event_outbox (published_at, created_at ASC);
CREATE INDEX IF NOT EXISTS idx_participants_ticket ON support.ticket_participants(ticket_id, revoked_at);
CREATE INDEX IF NOT EXISTS idx_partner_cases_partner ON support.partner_cases(partner_id, status, updated_at);
CREATE INDEX IF NOT EXISTS idx_partner_cases_ticket ON support.partner_cases(ticket_id, status);
CREATE INDEX IF NOT EXISTS idx_queue_members_agent ON support.queue_members(agent_id, active);
CREATE INDEX IF NOT EXISTS idx_queues_scope_active ON support.queues(scope, partner_id, active);
CREATE INDEX IF NOT EXISTS idx_relationships_related ON support.ticket_relationships(related_ticket_id, relation_type);
CREATE INDEX IF NOT EXISTS idx_relationships_ticket ON support.ticket_relationships(ticket_id, relation_type);
CREATE INDEX IF NOT EXISTS idx_resolution_actions_approval ON support.resolution_actions (approval_state, partner_id, created_at ASC);
CREATE INDEX IF NOT EXISTS idx_resolution_actions_order_cap ON support.resolution_actions (order_id, action_type, execution_state);
CREATE INDEX IF NOT EXISTS idx_resolution_actions_payment_cap ON support.resolution_actions (payment_id, action_type, execution_state);
CREATE INDEX IF NOT EXISTS idx_resolution_actions_ticket ON support.resolution_actions (ticket_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_resolution_policies_lookup ON support.resolution_policies (active, priority_precedence ASC, partner_id, domain_category);
CREATE INDEX IF NOT EXISTS idx_routing_rules_eval ON support.routing_rules(active, status, is_safety_override DESC, priority ASC, id ASC);
CREATE INDEX IF NOT EXISTS idx_sla_events_instance ON support.sla_events (instance_id, occurred_at ASC);
CREATE INDEX IF NOT EXISTS idx_sla_events_ticket ON support.sla_events (ticket_id, occurred_at ASC);
CREATE INDEX IF NOT EXISTS idx_sla_instances_due ON support.sla_instances (state, deadline_at);
CREATE INDEX IF NOT EXISTS idx_sla_instances_partner ON support.sla_instances (partner_id, state);
CREATE INDEX IF NOT EXISTS idx_sla_instances_ticket ON support.sla_instances (ticket_id, generation DESC, timer_type);
CREATE INDEX IF NOT EXISTS idx_sla_instances_warn ON support.sla_instances (state, warning_at);
CREATE INDEX IF NOT EXISTS idx_sla_policies_lookup ON support.sla_policies (status, priority, partner_id, category_id, version DESC);
CREATE INDEX IF NOT EXISTS idx_staged_attachments_customer ON support.staged_attachments (customer_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_staged_attachments_promotion ON support.staged_attachments (promotion_state, next_promotion_attempt_at);
CREATE INDEX IF NOT EXISTS idx_tel_brand ON support.ticket_entity_links (brand_id, ticket_id);
CREATE INDEX IF NOT EXISTS idx_tel_product ON support.ticket_entity_links (product_id, ticket_id);
CREATE INDEX IF NOT EXISTS idx_tel_sku ON support.ticket_entity_links (sku_id, ticket_id);
CREATE INDEX IF NOT EXISTS idx_ticket_attachments_cleanup ON support.ticket_attachments (scan_status, created_at);
CREATE INDEX IF NOT EXISTS idx_ticket_attachments_ticket ON support.ticket_attachments (ticket_id, scan_status);
CREATE INDEX IF NOT EXISTS idx_ticket_entity_links_entity ON support.ticket_entity_links (entity_type, entity_id);
CREATE INDEX IF NOT EXISTS idx_ticket_entity_links_partner ON support.ticket_entity_links (partner_id, entity_type);
CREATE INDEX IF NOT EXISTS idx_tickets_customer ON support.tickets (customer_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_tickets_status_priority ON support.tickets (status, priority, created_at);
CREATE UNIQUE INDEX IF NOT EXISTS uq_active_callback_per_chat ON support.callback_requests (chat_session_id)
    WHERE chat_session_id IS NOT NULL AND status NOT IN ('COMPLETED', 'CANCELLED');
CREATE UNIQUE INDEX IF NOT EXISTS uq_active_callback_per_ticket ON support.callback_requests (ticket_id)
    WHERE ticket_id IS NOT NULL AND status NOT IN ('COMPLETED', 'CANCELLED');
CREATE UNIQUE INDEX IF NOT EXISTS uq_active_financial_action_scope ON support.resolution_actions (COALESCE(order_id, ''), COALESCE(line_id, ''), action_type)
    WHERE order_id IS NOT NULL
      AND action_type IN ('CUSTOMER_REFUND', 'CANCEL', 'WALLET_CREDIT')
      AND execution_state IN ('DISPATCHING', 'SUBMITTED', 'UNCERTAIN');
CREATE UNIQUE INDEX IF NOT EXISTS uq_active_payment_refund_scope ON support.resolution_actions (payment_id, action_type)
    WHERE payment_id IS NOT NULL
      AND action_type = 'CUSTOMER_REFUND'
      AND execution_state IN ('DISPATCHING', 'SUBMITTED', 'UNCERTAIN');
CREATE UNIQUE INDEX IF NOT EXISTS uq_active_sla_timer ON support.sla_instances (ticket_id, COALESCE(partner_case_id, ''), timer_type)
    WHERE state IN ('RUNNING', 'PAUSED', 'AT_RISK');
CREATE UNIQUE INDEX IF NOT EXISTS uq_automation_run_once ON support.automation_runs (rule_id, event_id, COALESCE(ticket_id, ''));
CREATE UNIQUE INDEX IF NOT EXISTS uq_chat_intent_published_code ON support.chat_intent_rules (rule_code)
    WHERE status = 'PUBLISHED';
CREATE UNIQUE INDEX IF NOT EXISTS uq_kb_approved_slug_locale ON support.knowledge_articles (slug, locale)
    WHERE state = 'APPROVED';
CREATE UNIQUE INDEX IF NOT EXISTS uq_one_active_assignment ON support.ticket_assignments(ticket_id) WHERE ended_at IS NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_routing_rule_active_code ON support.routing_rules(code) WHERE active = 1;
CREATE UNIQUE INDEX IF NOT EXISTS uq_ticket_entity_link_scope ON support.ticket_entity_links (ticket_id, entity_type, entity_id, COALESCE(line_id, ''));
CREATE UNIQUE INDEX IF NOT EXISTS uq_ticket_messages_client_id ON support.ticket_messages (ticket_id, COALESCE(sender_id, ''), client_message_id)
    WHERE client_message_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_ticket_participant_active ON support.ticket_participants(ticket_id, actor_id, participant_role) WHERE revoked_at IS NULL;

-- Immutability & Conditional Lifecycle Trigger Functions
CREATE OR REPLACE FUNCTION support._ht_raise_immutable()
RETURNS TRIGGER AS $$
BEGIN
  RAISE EXCEPTION '%: %', TG_ARGV[0], TG_TABLE_NAME;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION support._ht_trg_automation_rules_immutable()
RETURNS TRIGGER AS $$
BEGIN
  IF OLD.status IS DISTINCT FROM 'DRAFT' AND NOT (
    NEW.code IS NOT DISTINCT FROM OLD.code
    AND NEW.version IS NOT DISTINCT FROM OLD.version
    AND NEW.name IS NOT DISTINCT FROM OLD.name
    AND NEW.event_type IS NOT DISTINCT FROM OLD.event_type
    AND NEW.conditions_json IS NOT DISTINCT FROM OLD.conditions_json
    AND NEW.actions_json IS NOT DISTINCT FROM OLD.actions_json
    AND NEW.cooldown_seconds IS NOT DISTINCT FROM OLD.cooldown_seconds
    AND NEW.max_executions_per_ticket IS NOT DISTINCT FROM OLD.max_executions_per_ticket
    AND NEW.status IN ('PUBLISHED', 'RETIRED')
  ) THEN
    RAISE EXCEPTION 'published or retired automation_rules logic is immutable';
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION support._ht_trg_chat_intent_rule_immutable()
RETURNS TRIGGER AS $$
BEGIN
  IF OLD.status IN ('PUBLISHED', 'RETIRED') AND NOT (
    OLD.status = 'PUBLISHED' AND NEW.status = 'RETIRED'
    AND NEW.rule_code = OLD.rule_code
    AND NEW.intent_id = OLD.intent_id
    AND NEW.locale_patterns_json = OLD.locale_patterns_json
    AND NEW.allowed_handler = OLD.allowed_handler
    AND NEW.version = OLD.version
  ) THEN
    RAISE EXCEPTION 'Published or retired chat intent rules are immutable';
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION support._ht_trg_escalation_rules_require_draft()
RETURNS TRIGGER AS $$
DECLARE
  pol_status TEXT;
  target_pol_id TEXT;
BEGIN
  target_pol_id := CASE WHEN TG_OP = 'INSERT' THEN NEW.policy_id ELSE OLD.policy_id END;
  SELECT status INTO pol_status FROM support.sla_policies WHERE id = target_pol_id;
  IF COALESCE(pol_status, '') IS DISTINCT FROM 'DRAFT' THEN
    RAISE EXCEPTION 'escalation_rules immutable once sla_policy leaves DRAFT';
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION support._ht_trg_kb_immutable()
RETURNS TRIGGER AS $$
BEGIN
  IF OLD.state IN ('APPROVED', 'RETIRED') AND NOT (
    OLD.state = 'APPROVED' AND NEW.state = 'RETIRED'
    AND NEW.slug = OLD.slug
    AND NEW.title = OLD.title
    AND NEW.body = OLD.body
    AND NEW.summary = OLD.summary
    AND NEW.keywords_json = OLD.keywords_json
    AND NEW.audience = OLD.audience
    AND NEW.version = OLD.version
  ) THEN
    RAISE EXCEPTION 'Published or retired knowledge article versions are immutable';
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION support._ht_trg_sla_policies_immutable()
RETURNS TRIGGER AS $$
BEGIN
  IF OLD.status IS DISTINCT FROM 'DRAFT' AND NOT (
    OLD.status = 'PUBLISHED' AND NEW.status = 'RETIRED'
    AND NEW.code IS NOT DISTINCT FROM OLD.code
    AND NEW.version IS NOT DISTINCT FROM OLD.version
    AND NEW.name IS NOT DISTINCT FROM OLD.name
    AND NEW.priority IS NOT DISTINCT FROM OLD.priority
    AND NEW.severity IS NOT DISTINCT FROM OLD.severity
    AND NEW.domain_category IS NOT DISTINCT FROM OLD.domain_category
    AND NEW.category_id IS NOT DISTINCT FROM OLD.category_id
    AND NEW.partner_id IS NOT DISTINCT FROM OLD.partner_id
    AND NEW.calendar_id IS NOT DISTINCT FROM OLD.calendar_id
    AND NEW.calendar_version IS NOT DISTINCT FROM OLD.calendar_version
    AND NEW.continuous_clock IS NOT DISTINCT FROM OLD.continuous_clock
    AND NEW.timers_json IS NOT DISTINCT FROM OLD.timers_json
    AND NEW.warning_ratio_pct IS NOT DISTINCT FROM OLD.warning_ratio_pct
    AND NEW.pause_rules_json IS NOT DISTINCT FROM OLD.pause_rules_json
    AND NEW.recurrence_rules_json IS NOT DISTINCT FROM OLD.recurrence_rules_json
    AND NEW.approval_required IS NOT DISTINCT FROM OLD.approval_required
    AND NEW.escalation_policy_ref IS NOT DISTINCT FROM OLD.escalation_policy_ref
    AND NEW.effective_from IS NOT DISTINCT FROM OLD.effective_from
    AND NEW.effective_until IS NOT DISTINCT FROM OLD.effective_until
  ) THEN
    RAISE EXCEPTION 'published or retired sla_policies are immutable';
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Triggers (29)
DROP TRIGGER IF EXISTS trg_action_approvals_no_delete ON support.action_approvals;
CREATE TRIGGER trg_action_approvals_no_delete BEFORE DELETE ON support.action_approvals FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('action_approvals is append-only');
DROP TRIGGER IF EXISTS trg_action_approvals_no_update ON support.action_approvals;
CREATE TRIGGER trg_action_approvals_no_update BEFORE UPDATE ON support.action_approvals FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('action_approvals is append-only');
DROP TRIGGER IF EXISTS trg_audit_log_no_delete ON support.audit_log;
CREATE TRIGGER trg_audit_log_no_delete BEFORE DELETE ON support.audit_log FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('audit_log is append-only');
DROP TRIGGER IF EXISTS trg_audit_log_no_update ON support.audit_log;
CREATE TRIGGER trg_audit_log_no_update BEFORE UPDATE ON support.audit_log FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('audit_log is append-only');
DROP TRIGGER IF EXISTS trg_automation_effect_no_delete ON support.automation_effect_ledger;
CREATE TRIGGER trg_automation_effect_no_delete BEFORE DELETE ON support.automation_effect_ledger FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('automation_effect_ledger cannot be deleted');
DROP TRIGGER IF EXISTS trg_automation_rules_immutable_after_draft ON support.automation_rules;
CREATE TRIGGER trg_automation_rules_immutable_after_draft BEFORE UPDATE ON support.automation_rules FOR EACH ROW EXECUTE FUNCTION support._ht_trg_automation_rules_immutable();
DROP TRIGGER IF EXISTS trg_automation_runs_no_delete ON support.automation_runs;
CREATE TRIGGER trg_automation_runs_no_delete BEFORE DELETE ON support.automation_runs FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('automation_runs is append-only');
DROP TRIGGER IF EXISTS trg_automation_runs_no_update ON support.automation_runs;
CREATE TRIGGER trg_automation_runs_no_update BEFORE UPDATE ON support.automation_runs FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('automation_runs is append-only');
DROP TRIGGER IF EXISTS trg_business_calendars_no_update ON support.business_calendars;
CREATE TRIGGER trg_business_calendars_no_update BEFORE UPDATE ON support.business_calendars FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('business_calendars versions are immutable');
DROP TRIGGER IF EXISTS trg_callback_events_no_delete ON support.callback_events;
CREATE TRIGGER trg_callback_events_no_delete BEFORE DELETE ON support.callback_events FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('callback_events cannot be deleted');
DROP TRIGGER IF EXISTS trg_callback_events_no_update ON support.callback_events;
CREATE TRIGGER trg_callback_events_no_update BEFORE UPDATE ON support.callback_events FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('callback_events is append-only');
DROP TRIGGER IF EXISTS trg_chat_flow_versions_append_only_del ON support.chat_flow_versions;
CREATE TRIGGER trg_chat_flow_versions_append_only_del BEFORE DELETE ON support.chat_flow_versions FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('chat_flow_versions cannot be deleted');
DROP TRIGGER IF EXISTS trg_chat_flow_versions_append_only_upd ON support.chat_flow_versions;
CREATE TRIGGER trg_chat_flow_versions_append_only_upd BEFORE UPDATE ON support.chat_flow_versions FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('chat_flow_versions is append-only');
DROP TRIGGER IF EXISTS trg_chat_intent_rule_immutable ON support.chat_intent_rules;
CREATE TRIGGER trg_chat_intent_rule_immutable BEFORE UPDATE ON support.chat_intent_rules FOR EACH ROW EXECUTE FUNCTION support._ht_trg_chat_intent_rule_immutable();
DROP TRIGGER IF EXISTS trg_dead_letter_jobs_no_delete ON support.dead_letter_jobs;
CREATE TRIGGER trg_dead_letter_jobs_no_delete BEFORE DELETE ON support.dead_letter_jobs FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('dead_letter_jobs cannot be deleted');
DROP TRIGGER IF EXISTS trg_escalation_rules_no_delete ON support.escalation_rules;
CREATE TRIGGER trg_escalation_rules_no_delete BEFORE DELETE ON support.escalation_rules FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('escalation_rules cannot be deleted');
DROP TRIGGER IF EXISTS trg_escalation_rules_require_draft_insert ON support.escalation_rules;
CREATE TRIGGER trg_escalation_rules_require_draft_insert BEFORE INSERT ON support.escalation_rules FOR EACH ROW EXECUTE FUNCTION support._ht_trg_escalation_rules_require_draft();
DROP TRIGGER IF EXISTS trg_escalation_rules_require_draft_update ON support.escalation_rules;
CREATE TRIGGER trg_escalation_rules_require_draft_update BEFORE UPDATE ON support.escalation_rules FOR EACH ROW EXECUTE FUNCTION support._ht_trg_escalation_rules_require_draft();
DROP TRIGGER IF EXISTS trg_kb_block_delete ON support.knowledge_articles;
CREATE TRIGGER trg_kb_block_delete BEFORE DELETE ON support.knowledge_articles FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('Knowledge articles cannot be hard-deleted; use RETIRED state');
DROP TRIGGER IF EXISTS trg_kb_immutable_update ON support.knowledge_articles;
CREATE TRIGGER trg_kb_immutable_update BEFORE UPDATE ON support.knowledge_articles FOR EACH ROW EXECUTE FUNCTION support._ht_trg_kb_immutable();
DROP TRIGGER IF EXISTS trg_partner_case_history_no_delete ON support.partner_case_history;
CREATE TRIGGER trg_partner_case_history_no_delete BEFORE DELETE ON support.partner_case_history FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('partner_case_history is append-only');
DROP TRIGGER IF EXISTS trg_partner_case_history_no_update ON support.partner_case_history;
CREATE TRIGGER trg_partner_case_history_no_update BEFORE UPDATE ON support.partner_case_history FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('partner_case_history is append-only');
DROP TRIGGER IF EXISTS trg_policy_versions_no_delete ON support.policy_versions;
CREATE TRIGGER trg_policy_versions_no_delete BEFORE DELETE ON support.policy_versions FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('policy_versions is append-only');
DROP TRIGGER IF EXISTS trg_policy_versions_no_update ON support.policy_versions;
CREATE TRIGGER trg_policy_versions_no_update BEFORE UPDATE ON support.policy_versions FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('policy_versions is append-only');
DROP TRIGGER IF EXISTS trg_sla_events_no_delete ON support.sla_events;
CREATE TRIGGER trg_sla_events_no_delete BEFORE DELETE ON support.sla_events FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('sla_events is append-only');
DROP TRIGGER IF EXISTS trg_sla_events_no_update ON support.sla_events;
CREATE TRIGGER trg_sla_events_no_update BEFORE UPDATE ON support.sla_events FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('sla_events is append-only');
DROP TRIGGER IF EXISTS trg_sla_policies_immutable_after_draft ON support.sla_policies;
CREATE TRIGGER trg_sla_policies_immutable_after_draft BEFORE UPDATE ON support.sla_policies FOR EACH ROW EXECUTE FUNCTION support._ht_trg_sla_policies_immutable();
DROP TRIGGER IF EXISTS trg_ticket_status_history_no_delete ON support.ticket_status_history;
CREATE TRIGGER trg_ticket_status_history_no_delete BEFORE DELETE ON support.ticket_status_history FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('ticket_status_history is append-only');
DROP TRIGGER IF EXISTS trg_ticket_status_history_no_update ON support.ticket_status_history;
CREATE TRIGGER trg_ticket_status_history_no_update BEFORE UPDATE ON support.ticket_status_history FOR EACH ROW EXECUTE FUNCTION support._ht_raise_immutable('ticket_status_history is append-only');

COMMIT;
