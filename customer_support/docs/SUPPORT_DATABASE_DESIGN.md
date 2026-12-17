# Customer Support & Resolution Module — Reconciled Database Design

**Production Target:** PostgreSQL schema `support` (in existing Health Tribe PostgreSQL cluster; zero new database servers)  
**Standalone Test Reference:** SQLite reference implementation in `customer_support/persistence/sqlite_reference/` (never deployed to production)  
**V4.0 Reconciliation Note:** V4.0 Section 5 states *"Total: 38 proposed logical tables"* on line 204, while Section 5 (Groups A–E) and Section 28.0–28.4 enumerate **37 logical tables** (`9 + 7 + 7 + 8 + 6 = 37`). All 37 enumerated V4.0 tables are specified below, plus full mapping from the Phase 0 11-table sketch and existing `shopify/` connector tables.

---

## 1. Phase 0 (11 Tables) → V4.0 (37 Logical Tables) Reconciliation Map

| Phase 0 Proposed Table | Reconciled V4.0 Logical Table(s) | Reconciliation Justification |
|---|---|---|
| `support_tickets` | `tickets`, `ticket_entity_links`, `ticket_relationships`, `ticket_status_history`, `ticket_assignments`, `ticket_participants` | Separates mutable master ticket from multi-entity links (orderless support, multi-domain refs, incident links), ticket graph (`PARENT`/`CHILD`/`DUPLICATE`), immutable transition/assignment logs, and access participants. |
| `support_categories` | `ticket_categories` | Preserves hierarchical category configuration with cycle prevention and soft-retirement. |
| `support_queues` | `queues`, `queue_members`, `routing_rules`, `agent_availability` | Adds explicit agent-queue skill membership, versioned deterministic routing rules, and atomic workload/capacity tracking (`ROU-01`..`ROU-04`). |
| `support_subcases` | `partner_cases`, `partner_case_history`, `partner_profiles` | Adds partner support configuration (`contact_config`, `calendar_id`) and immutable partner action history alongside line-scoped partner subcases. |
| `support_messages` | `ticket_messages` | Retains audience visibility (`CUSTOMER_PUBLIC`, `PARTNER_SHARED`, `INTERNAL_ONLY`) and idempotent `client_message_id`. |
| `support_evidence` | `ticket_attachments` | Retains S3 object key, SHA-256, MIME/size, quarantine scan status, and visibility scoping. |
| `support_policies` | `sla_policies`, `business_calendars`, `escalation_rules`, `resolution_policies`, `policy_versions` | Separates SLA definitions, business calendars, escalation ladders, resolution policies, and immutable `policy_versions` snapshots. |
| `support_sla_events` | `sla_instances`, `sla_events` | Supports 4 independent timers (`FIRST_RESPONSE`, `PARTNER_ACK`, `RESOLUTION`, `CUSTOMER_UPDATE`) with pause/resume/generation tracking (`SLA-01`, `SLA-02`). |
| `support_resolution_actions` | `resolution_actions`, `action_approvals` | Enforces maker-checker separation (`ACT-02`) and immutable payload-hash binding (`action_approvals`) distinct from action execution state. |
| `support_outbox` | `event_inbox`, `event_outbox`, `jobs`, `dead_letter_jobs`, `automation_rules`, `automation_runs` | Completes durable event-driven architecture: verified inbox deduplication, transactional outbox, `SKIP LOCKED` leased jobs/DLQ, and versioned automation rules/runs (`AUT-01`..`AUT-04`). |
| `support_audit_log` | `audit_log` | Append-only business audit independent of `api_transaction_trail`. |
| *(Omitted in Phase 0)* | `notification_templates`, `notification_deliveries`, `knowledge_articles`, `classification_results`, `customer_feedback` | Required by V4.0 for multi-channel notifications, KB self-service/suggested replies, classification provenance, and CSAT feedback (`F26`). |

---

## 2. Schema Conventions & Isolation Standards

- **Identifiers:** `UUID` primary keys (`gen_random_uuid()` / app-generated UUIDv4). External backend IDs whose type is unverified (`customer_id`, `order_id`, `partner_id`, `payment_id`, etc.) are typed `TEXT` or `UUID` with comment noting FK verification against actual Health Tribe PG schema in Phase 1A. (Below, `UUID` is shown where V4.0 specifies `UUID`, with external FK enforcement marked `[VERIFY_EXTERNAL_FK]`.)
- **Timestamps:** `TIMESTAMPTZ NOT NULL DEFAULT NOW()` in UTC.
- **Money:** `NUMERIC(18, 2)` paired with `CHAR(3)` ISO-4217 currency (no floats).
- **Optimistic Concurrency:** `row_version BIGINT NOT NULL DEFAULT 1` on mutable workflow entities (`tickets`, `partner_cases`, `resolution_actions`).
- **Immutability:** `ticket_status_history`, `partner_case_history`, `sla_events`, `policy_versions`, `audit_log` are append-only (`BEFORE UPDATE OR DELETE` PostgreSQL triggers raising exception).
- **Multi-Tenant / Isolation Rule:** Every query from Customer APIs must predicate on `customer_id = :principal_customer_id`. Every query from Partner APIs must predicate on `partner_id = :principal_partner_id` and `visibility IN ('CUSTOMER_PUBLIC', 'PARTNER_SHARED')`.

---

## 3. Complete Table-by-Table Specification (37 Logical Tables in `support` Schema)

### Group A — Ticket Management (9 Tables)

#### A1. `support.tickets`
- **Purpose & Ownership:** Authoritative master customer complaint/request record owned by Support. Order-optional (`order_id` is NOT a column on `tickets`; linked via `ticket_entity_links`).
- **Columns:**
  - `id UUID PRIMARY KEY`
  - `ticket_number VARCHAR(32) NOT NULL`
  - `customer_id UUID NOT NULL` (`[VERIFY_EXTERNAL_FK]`; nullable only if unverified intake is modeled with `intake_contact_ref TEXT` — see Section 4)
  - `intake_verified BOOLEAN NOT NULL DEFAULT TRUE`
  - `category_id UUID NOT NULL REFERENCES support.ticket_categories(id)`
  - `subcategory_id UUID NULL REFERENCES support.ticket_categories(id)`
  - `subject VARCHAR(255) NOT NULL`
  - `description TEXT NOT NULL`
  - `source_channel VARCHAR(32) NOT NULL` (`FLUTTER_APP`, `WEB`, `EMAIL`, `AGENT_PHONE`, `PROACTIVE_EVENT`, `ADMIN`)
  - `status VARCHAR(32) NOT NULL DEFAULT 'NEW'` (`NEW`, `TRIAGED`, `ASSIGNED`, `IN_PROGRESS`, `WAITING_CUSTOMER`, `WAITING_PARTNER`, `WAITING_SYSTEM`, `RESOLUTION_PENDING`, `RESOLVED`, `CLOSED`)
  - `priority VARCHAR(8) NOT NULL` (`P0`, `P1`, `P2`, `P3`, `P4`)
  - `severity VARCHAR(16) NOT NULL` (`CRITICAL`, `HIGH`, `MEDIUM`, `LOW`)
  - `assigned_queue_id UUID NULL REFERENCES support.queues(id)`
  - `assigned_agent_id UUID NULL` (`[VERIFY_EXTERNAL_FK]`)
  - `policy_version_id UUID NOT NULL REFERENCES support.policy_versions(id)`
  - `sla_policy_id UUID NOT NULL REFERENCES support.sla_policies(id)`
  - `escalation_level SMALLINT NOT NULL DEFAULT 0` (`0..3`)
  - `classification_confidence NUMERIC(5,4) NULL` (`0.0000..1.0000`)
  - `resolution_code VARCHAR(64) NULL`
  - `source_event_key VARCHAR(255) NULL` (proactive deduplication key)
  - `metadata JSONB NOT NULL DEFAULT '{}'::jsonb`
  - `idempotency_key VARCHAR(128) NOT NULL`
  - `request_payload_hash VARCHAR(64) NOT NULL` (enforces `INT-03` payload match on retry)
  - `row_version BIGINT NOT NULL DEFAULT 1`
  - `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`
  - `updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`
  - `resolved_at TIMESTAMPTZ NULL`
  - `closed_at TIMESTAMPTZ NULL`
- **Constraints:** `UNIQUE (ticket_number)`, `UNIQUE (customer_id, idempotency_key)`, `UNIQUE (source_event_key)` (partial `WHERE source_event_key IS NOT NULL`), `CHECK (escalation_level BETWEEN 0 AND 3)`, `CHECK (classification_confidence IS NULL OR (classification_confidence >= 0 AND classification_confidence <= 1))`.
- **Indexes:** `(assigned_queue_id, status, priority, created_at)`, `(customer_id, created_at DESC)`, `(assigned_agent_id, status)`, `(status, escalation_level)`.
- **Isolation & Tx:** Customer-scoped by `customer_id`; agents via queue/RBAC; partners have **no direct access** to `tickets` except projected safe fields through `partner_cases`. Updated atomically with `ticket_status_history`, `audit_log`, and `event_outbox`.
- **Retention & Phase:** Legal/operational retention (e.g. 7 years financial/safety; configurable); **Phase 1A** (V4 Phase 1).

#### A2. `support.ticket_categories`
- **Purpose & Ownership:** Hierarchical configurable L1/L2/L3 issue taxonomy (`Orders`, `Delivery`, `Product`, `Food safety`, `Cancellation`, `Refunds`, `Payments`, `Rewards`, `Challenges`, `Diagnostics`, `Smart devices`, `Account`, `Technical`, `General`).
- **Columns:** `id UUID PRIMARY KEY`, `parent_id UUID NULL REFERENCES support.ticket_categories(id)`, `code VARCHAR(64) NOT NULL UNIQUE`, `label VARCHAR(128) NOT NULL`, `level SMALLINT NOT NULL` (`1..3`), `default_priority VARCHAR(8) NOT NULL`, `default_severity VARCHAR(16) NOT NULL`, `requires_order BOOLEAN NOT NULL DEFAULT FALSE`, `safety_critical BOOLEAN NOT NULL DEFAULT FALSE`, `form_schema JSONB NOT NULL DEFAULT '{}'::jsonb`, `active BOOLEAN NOT NULL DEFAULT TRUE`, `sort_order INT NOT NULL DEFAULT 0`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `CHECK (id <> parent_id)`, `CHECK (level BETWEEN 1 AND 3)`. Application/DB trigger prevents ancestor cycles; soft-deactivated via `active=FALSE` (`Phase 1B` / V4 Phase 2).
- **Indexes:** `(parent_id, active, sort_order)`.

#### A3. `support.ticket_entity_links`
- **Purpose & Ownership:** Polymorphic links from a ticket to zero or more domain entities (Orders, Order Lines, Shipments, Payments, Rewards, Challenges, Diagnostic Bookings, Smart Devices, Integration Incidents, Operation Recovery).
- **Columns:** `id UUID PRIMARY KEY`, `ticket_id UUID NOT NULL REFERENCES support.tickets(id) ON DELETE CASCADE`, `entity_type VARCHAR(48) NOT NULL` (`ORDER`, `ORDER_LINE`, `SHIPMENT`, `PAYMENT`, `REFUND`, `RETURN`, `REWARD_TX`, `CHALLENGE`, `DIAGNOSTIC_BOOKING`, `DEVICE`, `INTEGRATION_INCIDENT`, `OPERATION_RECOVERY`, `ACCOUNT`), `entity_id VARCHAR(255) NOT NULL`, `partner_id UUID NULL`, `line_id VARCHAR(255) NULL`, `external_ref VARCHAR(255) NULL`, `snapshot JSONB NOT NULL DEFAULT '{}'::jsonb`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `UNIQUE NULLS NOT DISTINCT (ticket_id, entity_type, entity_id, line_id)` (PG 15+; or composite expression index on `COALESCE(line_id, '')` for PG <15 / SQLite compatibility).
- **Indexes:** `(entity_type, entity_id)`, `(partner_id, entity_type)`, `(ticket_id)`.
- **Isolation & Phase:** Partner queries only inspect rows where `partner_id = :partner_id`; **Phase 1A** (core) + **Phase 2A** (commerce/incident enrichment).

#### A4. `support.ticket_messages`
- **Purpose & Ownership:** Audience-scoped conversation thread across customer, agent, partner, system, and AI drafts.
- **Columns:** `id UUID PRIMARY KEY`, `ticket_id UUID NOT NULL REFERENCES support.tickets(id)`, `sender_id UUID NULL`, `sender_type VARCHAR(24) NOT NULL` (`CUSTOMER`, `AGENT`, `PARTNER`, `SYSTEM`, `AI_DRAFT`), `visibility VARCHAR(24) NOT NULL` (`CUSTOMER_PUBLIC`, `PARTNER_SHARED`, `INTERNAL_ONLY`), `partner_case_id UUID NULL REFERENCES support.partner_cases(id)`, `body TEXT NOT NULL`, `channel VARCHAR(24) NOT NULL DEFAULT 'APP'`, `client_message_id VARCHAR(128) NULL`, `metadata JSONB NOT NULL DEFAULT '{}'::jsonb`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `UNIQUE (ticket_id, sender_id, client_message_id)` (where `client_message_id IS NOT NULL`), `CHECK ((partner_case_id IS NULL) OR (visibility IN ('PARTNER_SHARED', 'INTERNAL_ONLY')))`.
- **Indexes:** `(ticket_id, created_at ASC)`, `(partner_case_id, created_at ASC)`.
- **Isolation & Phase:** `SEC-01`/`SEC-02`: Customer reads only `visibility = 'CUSTOMER_PUBLIC'`; Partner reads only `partner_case_id` owned by `partner_id` and `visibility IN ('CUSTOMER_PUBLIC', 'PARTNER_SHARED')` (never `INTERNAL_ONLY`). **Phase 1A** (V4 Phase 1 & 7).

#### A5. `support.ticket_attachments` *(IMPLEMENTED Phase 3B SQLite Ref + `staged_attachments` — Hardened `DEF-3B-01..02`)*
- **Purpose & Ownership:** Evidence metadata pointing to private object storage (S3 in prod; `LocalSandboxEvidenceStorageProvider` in tests). Phase 3B also includes **`staged_attachments`** (`F06`/`C05` pre-ticket session-bound staging atomically reserved during `create_ticket` via `intended_ticket_id` + `promotion_state='PENDING'` and promoted via idempotent per-item hook or `reconcile_pending_promotions` worker).
- **Columns:** `id UUID PRIMARY KEY`, `ticket_id UUID NOT NULL REFERENCES support.tickets(id)`, `message_id UUID NULL REFERENCES support.ticket_messages(id)`, `partner_case_id UUID NULL REFERENCES support.partner_cases(id)`, `partner_id UUID NULL`, `uploaded_by_id UUID NOT NULL`, `uploaded_by_type VARCHAR(24) NOT NULL`, `object_key VARCHAR(512) NOT NULL UNIQUE`, `object_version VARCHAR(128) NULL`, `filename VARCHAR(120) NOT NULL`, `sha256 CHAR(64) NOT NULL`, `mime_type VARCHAR(128) NOT NULL`, `size_bytes BIGINT NOT NULL`, `scan_status VARCHAR(24) NOT NULL DEFAULT 'QUARANTINED'` (`QUARANTINED`, `CLEAN`, `INFECTED`, `UPLOAD_FAILED`, `DELETED`), `scan_job_id VARCHAR(128) NULL`, `scan_attempt INT NOT NULL DEFAULT 0`, `verified_object_version VARCHAR(128) NULL`, `verified_sha256 CHAR(64) NULL`, `scanner_actor_id VARCHAR(128) NULL`, `visibility VARCHAR(24) NOT NULL` (`CUSTOMER_PUBLIC`, `PARTNER_SHARED`, `INTERNAL_ONLY`, `CLINICAL_RESTRICTED`), `legal_hold BOOLEAN NOT NULL DEFAULT FALSE`, `session_epoch VARCHAR(128) NULL`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `expires_at TIMESTAMPTZ NULL`, `updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `CHECK (size_bytes > 0)`. Scan verdict callback CAS-verifies `(object_key, object_version, sha256, size_bytes, scan_job_id, scan_attempt)`; storage seals verified objects and download re-verifies storage identity (`DEF-3B-01`). `staged_attachments` adds `intended_ticket_id`, `intended_session_epoch`, `promotion_state`, `promotion_attempts`, `next_promotion_attempt_at`, `promotion_error`, `legal_hold`, and `idx_staged_attachments_promotion`.
- **Indexes:** `(ticket_id, scan_status)`, `(scan_status, created_at)` (for orphan cleanup), `(promotion_state, next_promotion_attempt_at)` on `staged_attachments`.
- **Isolation & Tx:** `SEC-03`/`SEC-04`: Quarantine blocks signed download URLs (`409` for authorized users; `403`/`404` before revealing status to unauthorized readers); `CLINICAL_RESTRICTED` restricts access to customer + `COMPLIANCE_OFFICER`/`SUPER_ADMIN`; `legal_hold` blocks purge/deletion (`409`). **IMPLEMENTED Phase 3B** (SQLite ref; S3 prod in `5C`).

#### A6. `support.ticket_status_history`
- **Purpose & Ownership:** Append-only immutable transition log for master ticket status.
- **Columns:** `id UUID PRIMARY KEY`, `ticket_id UUID NOT NULL REFERENCES support.tickets(id)`, `from_status VARCHAR(32) NULL`, `to_status VARCHAR(32) NOT NULL`, `actor_id UUID NULL`, `actor_role VARCHAR(32) NOT NULL`, `reason TEXT NULL`, `correlation_id VARCHAR(128) NOT NULL`, `occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints & Triggers:** Append-only trigger blocking `UPDATE`/`DELETE`.
- **Indexes:** `(ticket_id, occurred_at ASC)`. **Phase 1A**.

#### A7. `support.ticket_assignments`
- **Purpose & Ownership:** Assignment & reassignment history; enforces at most one open assignment per ticket.
- **Columns:** `id UUID PRIMARY KEY`, `ticket_id UUID NOT NULL REFERENCES support.tickets(id)`, `queue_id UUID NOT NULL REFERENCES support.queues(id)`, `agent_id UUID NULL`, `assigned_by UUID NOT NULL`, `assigned_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `ended_at TIMESTAMPTZ NULL`, `end_reason VARCHAR(64) NULL`.
- **Constraints:** Partial unique index `uq_one_active_assignment ON support.ticket_assignments(ticket_id) WHERE ended_at IS NULL`.
- **Indexes:** `(agent_id) WHERE ended_at IS NULL`, `(queue_id) WHERE ended_at IS NULL`. **Phase 1B** (V4 Phase 2).

#### A8. `support.ticket_relationships`
- **Purpose & Ownership:** Directed/typed links (`PARENT`, `CHILD`, `DUPLICATE`, `RELATED`, `MASS_INCIDENT_ROOT`, `FOLLOW_UP`).
- **Columns:** `id UUID PRIMARY KEY`, `ticket_id UUID NOT NULL REFERENCES support.tickets(id)`, `related_ticket_id UUID NOT NULL REFERENCES support.tickets(id)`, `relation_type VARCHAR(32) NOT NULL`, `created_by UUID NOT NULL`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `CHECK (ticket_id <> related_ticket_id)`, `UNIQUE (ticket_id, related_ticket_id, relation_type)`. Cycle prevention for `PARENT`/`CHILD`. **Phase 1B**.

#### A9. `support.ticket_participants`
- **Purpose & Ownership:** Explicit participant authorization roster (watchers, collaborators, compliance reviewers, partner contacts) complementing RBAC.
- **Columns:** `id UUID PRIMARY KEY`, `ticket_id UUID NOT NULL REFERENCES support.tickets(id)`, `principal_id UUID NOT NULL`, `principal_type VARCHAR(24) NOT NULL`, `participant_role VARCHAR(32) NOT NULL`, `partner_case_id UUID NULL REFERENCES support.partner_cases(id)`, `added_by UUID NOT NULL`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `revoked_at TIMESTAMPTZ NULL`.
- **Constraints:** Unique active `(ticket_id, principal_id, participant_role, COALESCE(partner_case_id, '00000000-0000-0000-0000-000000000000'::uuid)) WHERE revoked_at IS NULL`. **Phase 1B**.

---

### Group B — Routing & Workforce (7 Tables)

#### B1. `support.queues`
- **Columns:** `id UUID PRIMARY KEY`, `code VARCHAR(64) NOT NULL UNIQUE`, `name VARCHAR(128) NOT NULL`, `scope VARCHAR(24) NOT NULL` (`PLATFORM`, `PARTNER`, `FINANCE`, `OPS`, `COMPLIANCE`, `ENGINEERING`), `partner_id UUID NULL`, `active BOOLEAN NOT NULL DEFAULT TRUE`, `fallback_queue_id UUID NULL REFERENCES support.queues(id)`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `CHECK ((scope <> 'PARTNER') OR (partner_id IS NOT NULL))`, `CHECK (id <> fallback_queue_id)`. **Phase 1B** (V4 Phase 2).

#### B2. `support.queue_members`
- **Columns:** `id UUID PRIMARY KEY`, `queue_id UUID NOT NULL REFERENCES support.queues(id)`, `agent_id UUID NOT NULL`, `skills JSONB NOT NULL DEFAULT '[]'::jsonb`, `max_concurrent INT NOT NULL DEFAULT 10`, `active BOOLEAN NOT NULL DEFAULT TRUE`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `UNIQUE (queue_id, agent_id)`, `CHECK (max_concurrent > 0)`. **Phase 1B**.

#### B3. `support.routing_rules`
- **Columns:** `id UUID PRIMARY KEY`, `code VARCHAR(64) NOT NULL`, `version INT NOT NULL`, `priority INT NOT NULL`, `is_safety_override BOOLEAN NOT NULL DEFAULT FALSE`, `conditions JSONB NOT NULL`, `target_queue_id UUID NOT NULL REFERENCES support.queues(id)`, `status VARCHAR(16) NOT NULL DEFAULT 'DRAFT'` (`DRAFT`, `PUBLISHED`, `RETIRED`), `active BOOLEAN NOT NULL DEFAULT FALSE`, `published_by UUID NULL`, `published_at TIMESTAMPTZ NULL`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `UNIQUE (code, version)`, `CHECK (priority >= 0)`. Deterministic order (`is_safety_override DESC, priority ASC, id ASC`). **Phase 1B**.

#### B4. `support.agent_availability`
- **Columns:** `id UUID PRIMARY KEY`, `agent_id UUID NOT NULL UNIQUE`, `state VARCHAR(16) NOT NULL` (`ONLINE`, `BUSY`, `AWAY`, `OFFLINE`), `active_tickets_count INT NOT NULL DEFAULT 0`, `capacity INT NOT NULL DEFAULT 10`, `valid_until TIMESTAMPTZ NOT NULL`, `updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `CHECK (capacity >= 0)`, `CHECK (active_tickets_count >= 0)`. Atomic assignment decrements available capacity in same tx as `ticket_assignments`. **Phase 1B**.

#### B5. `support.partner_profiles`
- **Purpose & Ownership:** Support-domain configuration per Health Tribe partner (never duplicates partner registry master or Shopify OAuth credentials).
- **Columns:** `id UUID PRIMARY KEY`, `partner_id UUID NOT NULL UNIQUE`, `portal_mode VARCHAR(24) NOT NULL DEFAULT 'PORTAL'` (`PORTAL`, `API`, `EMAIL_LINK`), `contact_config JSONB NOT NULL DEFAULT '{}'::jsonb`, `calendar_id UUID NULL REFERENCES support.business_calendars(id)`, `default_sla_policy_id UUID NULL REFERENCES support.sla_policies(id)`, `active BOOLEAN NOT NULL DEFAULT TRUE`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`. **Phase 1B**.

#### B6. `support.partner_cases`
- **Purpose & Ownership:** Line-scoped partner subcase linked to master `tickets` (`1:N` when one order spans multiple partners). Enforces strict `partner_id` isolation.
- **Columns:** `id UUID PRIMARY KEY`, `ticket_id UUID NOT NULL REFERENCES support.tickets(id)`, `partner_id UUID NOT NULL`, `connection_id VARCHAR(128) NULL` (from `p2_order_route`), `provider VARCHAR(32) NULL`, `order_id VARCHAR(128) NULL`, `external_order_id VARCHAR(255) NULL`, `linked_incident_id VARCHAR(128) NULL` (FK-like reference to `integration_incidents.id`), `status VARCHAR(32) NOT NULL DEFAULT 'OPEN'` (`OPEN`, `ACKNOWLEDGED`, `IN_PROGRESS`, `PROPOSED_RESOLUTION`, `DISPUTED`, `ACTION_PENDING`, `RESOLVED`, `CLOSED`), `external_case_id VARCHAR(255) NULL`, `acknowledged_at TIMESTAMPTZ NULL`, `scope JSONB NOT NULL` (isolated line IDs, SKUs, quantities — never unrelated lines or customer health data), `scope_key VARCHAR(128) NOT NULL`, `row_version BIGINT NOT NULL DEFAULT 1`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `closed_at TIMESTAMPTZ NULL`.
- **Constraints:** `UNIQUE (ticket_id, partner_id, scope_key)`.
- **Indexes:** `(partner_id, status, updated_at DESC)`, `(ticket_id)`, `(linked_incident_id)`. **Phase 1B** (core) + **Phase 2A** (route/incident binding).

#### B7. `support.partner_case_history`
- **Columns:** `id UUID PRIMARY KEY`, `partner_case_id UUID NOT NULL REFERENCES support.partner_cases(id)`, `from_state VARCHAR(32) NULL`, `to_state VARCHAR(32) NOT NULL`, `actor_id UUID NOT NULL`, `actor_type VARCHAR(24) NOT NULL`, `note TEXT NULL`, `occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** Append-only trigger. **Phase 1B**.

---

### Group C — SLA & Policy (7 Tables)

#### C1. `support.business_calendars`
- **Columns:** `id UUID PRIMARY KEY`, `code VARCHAR(64) NOT NULL`, `version INT NOT NULL`, `timezone VARCHAR(64) NOT NULL` (IANA tz, e.g. `Asia/Kolkata`), `working_hours JSONB NOT NULL`, `holidays JSONB NOT NULL DEFAULT '[]'::jsonb`, `date_exceptions JSONB NOT NULL DEFAULT '{}'::jsonb`, `continuous_clock BOOLEAN NOT NULL DEFAULT FALSE`, `partner_id UUID NULL`, `active BOOLEAN NOT NULL DEFAULT TRUE`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `UNIQUE (code, version)`. **Phase 2B (Implemented in SQLite reference)** (V4 Phase 4).

#### C2. `support.sla_policies`
- **Columns:** `id UUID PRIMARY KEY`, `code VARCHAR(64) NOT NULL`, `name VARCHAR(120) NOT NULL`, `version INT NOT NULL`, `domain VARCHAR(32) NULL`, `category_code VARCHAR(64) NULL`, `priority VARCHAR(8) NULL`, `severity VARCHAR(16) NULL`, `partner_id UUID NULL`, `calendar_id UUID NULL REFERENCES support.business_calendars(id)` (`NULL` allowed, continuous 24x7 clock mandatory for `P0` safety), `continuous_clock BOOLEAN NOT NULL DEFAULT FALSE`, `timers_seconds JSONB NOT NULL`, `warning_ratio NUMERIC(5,4) NOT NULL DEFAULT 0.75`, `pause_rules JSONB NOT NULL`, `escalation_policy_ref VARCHAR(128) NULL`, `reopen_grace_seconds INT NOT NULL DEFAULT 0`, `status VARCHAR(16) NOT NULL DEFAULT 'DRAFT'` (`DRAFT`, `PUBLISHED`, `RETIRED`), `row_version BIGINT NOT NULL DEFAULT 1`, `published_at TIMESTAMPTZ NULL`, `retired_at TIMESTAMPTZ NULL`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `UNIQUE (code, version)`, immutable once `status IN ('PUBLISHED', 'RETIRED')`. **Phase 2B (Implemented in SQLite reference)**.

#### C3. `support.sla_instances`
- **Columns:** `id UUID PRIMARY KEY`, `ticket_id UUID NOT NULL REFERENCES support.tickets(id)`, `partner_case_id UUID NULL REFERENCES support.partner_cases(id)`, `partner_id UUID NULL`, `timer_type VARCHAR(32) NOT NULL` (`FIRST_RESPONSE`, `PARTNER_ACK`, `PARTNER_RESPONSE`, `RESOLUTION`, `CUSTOMER_UPDATE`), `policy_id UUID NOT NULL REFERENCES support.sla_policies(id)`, `policy_version INT NOT NULL`, `calendar_id UUID NULL REFERENCES support.business_calendars(id)`, `continuous_clock BOOLEAN NOT NULL DEFAULT FALSE`, `started_at TIMESTAMPTZ NOT NULL`, `deadline_at TIMESTAMPTZ NOT NULL`, `paused_at TIMESTAMPTZ NULL`, `last_resumed_at TIMESTAMPTZ NOT NULL`, `target_seconds BIGINT NOT NULL`, `remaining_seconds BIGINT NOT NULL`, `warning_at TIMESTAMPTZ NULL`, `breached_at TIMESTAMPTZ NULL`, `escalation_level SMALLINT NOT NULL DEFAULT 0`, `last_escalated_at TIMESTAMPTZ NULL`, `state VARCHAR(24) NOT NULL` (`RUNNING`, `PAUSED`, `AT_RISK`, `BREACHED`, `COMPLETED`, `CANCELLED`), `generation INT NOT NULL DEFAULT 1`, `row_version BIGINT NOT NULL DEFAULT 1`, `completed_at TIMESTAMPTZ NULL`, `updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** Partial unique index `uq_active_sla_timer ON support.sla_instances(ticket_id, COALESCE(partner_case_id, ''), timer_type) WHERE state IN ('RUNNING', 'PAUSED', 'AT_RISK', 'BREACHED')` (preserves completed/historical breach generations).
- **Indexes:** `(state, deadline_at)`, `(ticket_id, generation)`, `(partner_id, state)`. **Phase 2B (Implemented in SQLite reference)**.

#### C4. `support.sla_events`
- **Columns:** `id UUID PRIMARY KEY`, `instance_id UUID NOT NULL REFERENCES support.sla_instances(id)`, `ticket_id UUID NOT NULL REFERENCES support.tickets(id)`, `partner_case_id UUID NULL REFERENCES support.partner_cases(id)`, `event_type VARCHAR(32) NOT NULL` (`STARTED`, `PAUSED`, `RESUMED`, `WARNING_TRIGGERED`, `BREACHED`, `ESCALATED`, `COMPLETED`, `CANCELLED`, `CYCLE_RESET`), `idempotency_key VARCHAR(128) NOT NULL UNIQUE`, `escalation_level SMALLINT NULL`, `target_queue_id UUID NULL`, `actor_id UUID NULL`, `reason TEXT NULL`, `occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** Append-only trigger blocking `UPDATE`/`DELETE`. **Phase 2B (Implemented in SQLite reference)**.

#### C5. `support.escalation_rules`
- **Columns:** `id UUID PRIMARY KEY`, `policy_id UUID NOT NULL REFERENCES support.sla_policies(id)`, `timer_type VARCHAR(32) NOT NULL`, `threshold_seconds INT NOT NULL`, `repeat_interval_seconds INT NULL`, `target_queue_id UUID NOT NULL REFERENCES support.queues(id)`, `target_actor_id UUID NULL`, `notify_roles JSONB NOT NULL DEFAULT '[]'::jsonb`, `level SMALLINT NOT NULL` (`1..3`), `active BOOLEAN NOT NULL DEFAULT TRUE`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `UNIQUE (policy_id, timer_type, level)`, `CHECK (level BETWEEN 1 AND 3)`, `CHECK (threshold_seconds >= 0)`. **Phase 2B (Implemented in SQLite reference)**.

#### C6. `support.resolution_policies` *(IMPLEMENTED Phase 3A SQLite Ref)*
- **Columns:** `id UUID PRIMARY KEY`, `code VARCHAR(64) NOT NULL UNIQUE`, `name VARCHAR(120) NOT NULL`, `category_id UUID NULL`, `domain_category VARCHAR(48) NULL`, `partner_id UUID NULL`, `priority_precedence INT NOT NULL DEFAULT 100`, `active BOOLEAN NOT NULL DEFAULT TRUE`, `current_version INT NOT NULL DEFAULT 0`, `row_version BIGINT NOT NULL DEFAULT 1`, `created_by UUID NOT NULL`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`. **IMPLEMENTED Phase 3A** (reuses Phase 1A append-only `policy_versions`).

#### C7. `support.policy_versions`
- **Columns:** `id UUID PRIMARY KEY`, `policy_id UUID NOT NULL REFERENCES support.resolution_policies(id)`, `version INT NOT NULL`, `config JSONB NOT NULL` (evidence rules, auto-action thresholds, maker-checker rules, closure window, form overrides), `checksum CHAR(64) NOT NULL`, `published_by UUID NOT NULL`, `published_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `UNIQUE (policy_id, version)`, append-only immutable snapshot once published. **Phase 1A**.

---

### Group D — Automation & Resolution (8 Tables)

#### D1. `support.automation_rules` *(IMPLEMENTED Phase 2C SQLite Ref)*
- **Columns:** `id UUID PRIMARY KEY`, `code VARCHAR(64) NOT NULL`, `version INT NOT NULL`, `name VARCHAR(160) NOT NULL`, `event_type VARCHAR(64) NOT NULL`, `conditions JSONB NOT NULL`, `actions JSONB NOT NULL` (allowlisted action names only), `cooldown_seconds INT NOT NULL DEFAULT 0`, `max_executions_per_ticket INT NOT NULL DEFAULT 5`, `status VARCHAR(16) NOT NULL DEFAULT 'DRAFT'` (`DRAFT`, `PUBLISHED`, `RETIRED`), `active BOOLEAN NOT NULL DEFAULT FALSE`, `kill_switch BOOLEAN NOT NULL DEFAULT FALSE`, `row_version BIGINT NOT NULL DEFAULT 1`, `created_by UUID NOT NULL`, `published_by UUID NULL`, `published_at TIMESTAMPTZ NULL`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `UNIQUE (code, version)`, `CHECK (cooldown_seconds >= 0)`. **IMPLEMENTED Phase 2C** (SQLite ref w/ `automation_controls` single-row global kill switch table -> `30` cumulative SQLite ref tables; PG in Phase 5C).

#### D2. `support.automation_runs` *(IMPLEMENTED Phase 2C SQLite Ref)*
- **Columns:** `id UUID PRIMARY KEY`, `rule_id UUID NOT NULL REFERENCES support.automation_rules(id)`, `event_id UUID NOT NULL REFERENCES support.event_inbox(id)`, `ticket_id UUID NULL REFERENCES support.tickets(id)`, `state VARCHAR(24) NOT NULL` (`MATCHED`, `EXECUTED`, `SKIPPED`, `COOLDOWN`, `FAILED`, `SIMULATED`), `result JSONB NOT NULL DEFAULT '{}'::jsonb`, `executed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `UNIQUE NULLS NOT DISTINCT (rule_id, event_id, ticket_id)` (prevents duplicate execution per event+ticket). Append-only delete-blocked in SQLite ref. **IMPLEMENTED Phase 2C**.

#### D3. `support.resolution_actions` *(IMPLEMENTED Phase 3A SQLite Ref)*
- **Purpose & Ownership:** Support resolution command & reconciliation ledger (never overwrites commerce/payment authoritative state).
- **Columns:** `id UUID PRIMARY KEY`, `ticket_id UUID NOT NULL REFERENCES support.tickets(id)`, `partner_case_id UUID NULL REFERENCES support.partner_cases(id)`, `policy_version_id UUID NOT NULL REFERENCES support.policy_versions(id)`, `action_type VARCHAR(32) NOT NULL`, `approval_state VARCHAR(24) NOT NULL DEFAULT 'NOT_REQUIRED'`, `execution_state VARCHAR(32) NOT NULL DEFAULT 'PROPOSED'`, `financial_state VARCHAR(32) NOT NULL DEFAULT 'NONE'`, `partner_recovery_state VARCHAR(32) NOT NULL DEFAULT 'NOT_APPLICABLE'`, `financial_authority VARCHAR(32) NOT NULL DEFAULT 'NONE'`, `order_id VARCHAR(128) NULL`, `line_id VARCHAR(128) NULL`, `quantity INT NULL`, `payment_id VARCHAR(128) NULL`, `partner_id UUID NULL`, `amount TEXT NULL`, `amount_minor BIGINT NULL`, `currency CHAR(3) NULL`, `command_key VARCHAR(128) NOT NULL UNIQUE`, `canonical_action_id VARCHAR(128) NULL`, `operation_id VARCHAR(128) NULL`, `external_ref VARCHAR(255) NULL`, `context_snapshot_hash CHAR(64) NOT NULL`, `payload JSONB NOT NULL`, `payload_hash CHAR(64) NOT NULL`, `proposed_by UUID NOT NULL`, `expires_at TIMESTAMPTZ NULL`, `last_error_code VARCHAR(64) NULL`, `last_error TEXT NULL`, `row_version BIGINT NOT NULL DEFAULT 1`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `CHECK (amount_minor IS NULL OR amount_minor > 0)`, `CHECK ((amount IS NULL) = (currency IS NULL))`, `CHECK (quantity IS NULL OR quantity > 0)`. Partial unique indexes `uq_active_financial_action_scope` on `(order_id, line_id, action_type)` and `uq_active_payment_refund_scope` (`DEF-3A-03`) on `(payment_id, action_type)`, indexed `idx_resolution_actions_payment_cap`, + transactional order-line & payment-level cumulative balance/qty checks inside `BEGIN IMMEDIATE`. **IMPLEMENTED Phase 3A + Hardened**.

#### D4. `support.action_approvals` *(IMPLEMENTED Phase 3A SQLite Ref)*
- **Columns:** `id UUID PRIMARY KEY`, `action_id UUID NOT NULL REFERENCES support.resolution_actions(id)`, `reviewer_id UUID NOT NULL`, `reviewer_role VARCHAR(32) NOT NULL`, `decision VARCHAR(16) NOT NULL` (`APPROVED`, `REJECTED`), `payload_hash CHAR(64) NOT NULL`, `context_snapshot_hash CHAR(64) NOT NULL`, `policy_version_id UUID NOT NULL`, `remarks TEXT NULL`, `decided_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `CHECK (decision IN ('APPROVED', 'REJECTED'))`, append-only triggers blocking `UPDATE`/`DELETE`, service/DB maker-checker enforcing `reviewer_id <> proposed_by` (`ACT-02`). **IMPLEMENTED Phase 3A**.

#### D5. `support.event_inbox` *(IMPLEMENTED Phase 2C SQLite Ref)*
- **Columns:** `id UUID PRIMARY KEY`, `source VARCHAR(64) NOT NULL` (`SHOPIFY_PROJECTION`, `INCIDENT_SYNC`, `PAYMENTS`, `REWARDS`, `DIAGNOSTICS`, `DEVICES`, `INTERNAL_SUPPORT`, `INTERNAL_SLA`), `source_event_id VARCHAR(255) NOT NULL`, `event_type VARCHAR(64) NOT NULL`, `schema_version INT NOT NULL`, `entity_type VARCHAR(48) NOT NULL`, `entity_id VARCHAR(255) NOT NULL`, `partner_id UUID NULL`, `source_version BIGINT NULL`, `source_occurred_at TIMESTAMPTZ NULL`, `correlation_id VARCHAR(128) NOT NULL`, `payload_hash CHAR(64) NOT NULL`, `payload JSONB NOT NULL`, `state VARCHAR(24) NOT NULL DEFAULT 'PENDING'` (`PENDING`, `PROCESSED`, `STALE`, `SKIPPED`, `DUPLICATE`, `CONFLICT`, `FAILED`, `DEAD_LETTER`), `attempts INT NOT NULL DEFAULT 0`, `last_error TEXT NULL`, `received_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `processed_at TIMESTAMPTZ NULL`.
- **Constraints:** `UNIQUE (source, source_event_id)`.
- **Indexes:** `(state, received_at)` (`WHERE state = 'PENDING'`), `(entity_type, entity_id, source_occurred_at DESC)`. **IMPLEMENTED Phase 2C**.

#### D6. `support.event_outbox` *(Extended In Place — Phase 1A + Phase 2C)*
- **Columns:** `id UUID PRIMARY KEY`, `aggregate_type VARCHAR(48) NOT NULL`, `aggregate_id UUID NOT NULL`, `event_type VARCHAR(64) NOT NULL`, `dedupe_key VARCHAR(255) NOT NULL UNIQUE`, `correlation_id VARCHAR(128) NOT NULL`, `payload JSONB NOT NULL`, `attempts INT NOT NULL DEFAULT 0`, `last_error TEXT NULL`, `next_attempt_at TIMESTAMPTZ NULL`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `published_at TIMESTAMPTZ NULL`.
- **Indexes:** `(created_at) WHERE published_at IS NULL`. Inserted in exact same DB transaction as ticket/action/SLA state changes (`AUT-03`). **IMPLEMENTED Phase 1A (table) + Phase 2C (extended retry cols & SLA lifecycle recovery publisher)**.

#### D7. `support.jobs` *(IMPLEMENTED Phase 2C SQLite Ref; PG `SKIP LOCKED` in 5C)*
- **Columns:** `id UUID PRIMARY KEY`, `kind VARCHAR(64) NOT NULL`, `dedupe_key VARCHAR(255) NOT NULL UNIQUE`, `state VARCHAR(24) NOT NULL DEFAULT 'PENDING'` (`PENDING`, `LEASED`, `COMPLETED`, `DEAD_LETTER`), `run_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `lease_until TIMESTAMPTZ NULL`, `lease_owner VARCHAR(128) NULL`, `fencing_token BIGINT NOT NULL DEFAULT 0`, `attempts INT NOT NULL DEFAULT 0`, `max_attempts INT NOT NULL DEFAULT 5`, `payload JSONB NOT NULL`, `last_error_code VARCHAR(64) NULL`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Indexes:** `(state, run_at) WHERE state = 'PENDING'`, `(lease_until) WHERE state = 'LEASED'`. Claimed with `FOR UPDATE SKIP LOCKED` in PG (`BEGIN IMMEDIATE` CAS fencing in SQLite). **IMPLEMENTED Phase 2C**.

#### D8. `support.dead_letter_jobs` *(IMPLEMENTED Phase 2C SQLite Ref)*
- **Columns:** `id UUID PRIMARY KEY`, `job_id UUID NOT NULL REFERENCES support.jobs(id)`, `kind VARCHAR(64) NOT NULL`, `original_dedupe_key VARCHAR(255) NOT NULL`, `failure_code VARCHAR(64) NOT NULL`, `sanitized_error TEXT NOT NULL`, `payload JSONB NOT NULL`, `failed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `replayed_at TIMESTAMPTZ NULL`, `replayed_by UUID NULL`. **IMPLEMENTED Phase 2C** (append-only delete-blocked).

> **Note:** Cumulative standalone SQLite reference schema now implements **`50` physical tables, `29` triggers, and `70` custom indexes**: baseline `40` tables (Phases `1A`–`3C` + Hardening), plus Phase 4A (`knowledge_articles`, `customer_feedback` -> `42`), plus Phase 4C (`chat_sessions`, `chat_intent_rules`, `chat_flow_definitions`, `chat_flow_versions`, `chat_messages` -> `47`), plus Human Support Channels & Callback Extension (`human_support_channel_configs`, `callback_requests`, `callback_events` -> **`50`**). Production PostgreSQL `support` schema DDL & `tsvector` FTS (`DEP-01`) remain deferred to `Phase 5C`.

---

### Group E — Communication, Intelligence & Audit (6 Tables)

#### E1. `support.notification_templates` *(IMPLEMENTED Phase 3C SQLite Ref)*
- **Columns:** `id UUID PRIMARY KEY`, `code VARCHAR(64) NOT NULL`, `locale VARCHAR(16) NOT NULL DEFAULT 'en-IN'`, `version INT NOT NULL`, `channel VARCHAR(24) NOT NULL` (`IN_APP`, `IN_APP_PUSH`, `EMAIL`, `SMS`, `WHATSAPP`, `PARTNER_EMAIL_LINK`, `PARTNER_WEBHOOK`, `IN_APP_CHAT`), `subject_template TEXT NULL`, `body_template TEXT NOT NULL`, `active BOOLEAN NOT NULL DEFAULT TRUE`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `UNIQUE (code, locale, version, channel)`. Safe placeholder validation rejects executable scripts. **IMPLEMENTED Phase 3C**.

#### E2. `support.notification_deliveries` *(IMPLEMENTED Phase 3C SQLite Ref — Hardened `DEF-3C-01..03`)*
- **Columns:** `id UUID PRIMARY KEY`, `ticket_id UUID NOT NULL REFERENCES support.tickets(id)`, `partner_case_id UUID NULL REFERENCES support.partner_cases(id)`, `template_id UUID NOT NULL REFERENCES support.notification_templates(id)`, `channel VARCHAR(24) NOT NULL`, `recipient_ref VARCHAR(255) NOT NULL` (tokenized/masked ref, zero PII), `recipient_type VARCHAR(24) NOT NULL`, `recipient_id VARCHAR(128) NOT NULL`, `partner_id UUID NULL`, `state VARCHAR(24) NOT NULL DEFAULT 'PENDING'` (`PENDING`, `CLAIMED`, `DISPATCHING`, `SUBMITTED`, `ACCEPTED`, `SENT`, `DELIVERED`, `RETRY_PENDING`, `UNCERTAIN`, `FAILED`, `DEAD_LETTER`), `dedupe_key VARCHAR(255) NOT NULL UNIQUE`, `idempotency_key VARCHAR(255) NOT NULL DEFAULT ''`, `operation_id VARCHAR(128) NULL`, `attempts INT NOT NULL DEFAULT 0`, `max_attempts INT NOT NULL DEFAULT 4`, `next_attempt_at TIMESTAMPTZ NULL`, `claim_owner VARCHAR(128) NULL`, `lease_expires_at TIMESTAMPTZ NULL`, `fencing_token BIGINT NOT NULL DEFAULT 0`, `provider_message_id VARCHAR(255) NULL`, `provider_ack_status VARCHAR(64) NULL`, `delivery_confirmation_status VARCHAR(64) NULL`, `sanitized_error TEXT NULL`, `deep_link_token TEXT NULL`, `metadata_json JSONB NOT NULL DEFAULT '{}'::jsonb`, `row_version BIGINT NOT NULL DEFAULT 1`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `sent_at TIMESTAMPTZ NULL`, `updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Indexes & Constraints:** `idx_notification_deliveries_lease ON notification_deliveries(state, lease_expires_at, next_attempt_at)` and `idx_notification_deliveries_provider_msg ON notification_deliveries(provider_message_id)`. Enforces atomic lease claiming + `fencing_token` + `row_version` OCC, two-phase `DISPATCHING`, non-idempotent abandoned-`DISPATCHING` `UNCERTAIN` guard, monotonic state transitions (`DELIVERED` protected), and truthful `provider_message_id` (`NULL` preserved). **IMPLEMENTED Phase 3C + Hardened**.

#### E3. `support.knowledge_articles`
- **Columns:** `id UUID PRIMARY KEY`, `slug VARCHAR(128) NOT NULL`, `title VARCHAR(255) NOT NULL`, `body TEXT NOT NULL`, `locale VARCHAR(16) NOT NULL DEFAULT 'en-IN'`, `category_id UUID NULL REFERENCES support.ticket_categories(id)`, `version INT NOT NULL`, `state VARCHAR(24) NOT NULL DEFAULT 'DRAFT'` (`DRAFT`, `APPROVED`, `ARCHIVED`), `audience VARCHAR(24) NOT NULL` (`CUSTOMER`, `AGENT`, `PARTNER`), `search_vector TSVECTOR` (PG generated column for FTS), `published_by UUID NULL`, `published_at TIMESTAMPTZ NULL`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `UNIQUE (slug, locale, version)`. GIN index on `search_vector`. **Phase 4A** / **Phase 4B** (V4 Phase 8).

#### E4. `support.classification_results`
- **Columns:** `id UUID PRIMARY KEY`, `ticket_id UUID NOT NULL REFERENCES support.tickets(id)`, `engine VARCHAR(24) NOT NULL` (`DETERMINISTIC`, `AI_MODEL`), `model_version VARCHAR(64) NOT NULL`, `predicted_category_id UUID NOT NULL REFERENCES support.ticket_categories(id)`, `predicted_priority VARCHAR(8) NULL`, `confidence NUMERIC(5,4) NOT NULL`, `overridden_by UUID NULL`, `override_category_id UUID NULL REFERENCES support.ticket_categories(id)`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `CHECK (confidence >= 0 AND confidence <= 1)`. **Phase 1B** (rule provenance) + **Phase 4B** (optional AI).

#### E5. `support.customer_feedback`
- **Columns:** `id UUID PRIMARY KEY`, `ticket_id UUID NOT NULL REFERENCES support.tickets(id)`, `customer_id UUID NOT NULL`, `resolution_cycle INT NOT NULL DEFAULT 1`, `score SMALLINT NOT NULL`, `comment TEXT NULL`, `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`, `updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints:** `UNIQUE (ticket_id, resolution_cycle)`, `CHECK (score BETWEEN 1 AND 5)`. **Phase 4A** (V4 Phase 10).

#### E6. `support.audit_log`
- **Purpose & Ownership:** Append-only immutable business & security audit trail for all support operations, approvals, policy edits, attachment reads, and status transitions. Completely independent of `shopify` `api_transaction_trail`.
- **Columns:** `id UUID PRIMARY KEY`, `actor_id UUID NULL`, `actor_type VARCHAR(24) NOT NULL`, `actor_role VARCHAR(32) NOT NULL`, `action VARCHAR(64) NOT NULL`, `entity_type VARCHAR(48) NOT NULL`, `entity_id VARCHAR(255) NOT NULL`, `ticket_id UUID NULL`, `partner_id UUID NULL`, `correlation_id VARCHAR(128) NOT NULL`, `diff JSONB NOT NULL DEFAULT '{}'::jsonb` (secrets/PII redacted), `occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`.
- **Constraints & Triggers:** Append-only trigger blocking `UPDATE`/`DELETE`.
- **Indexes:** `(ticket_id, occurred_at)`, `(partner_id, occurred_at)`, `(correlation_id)`, `(entity_type, entity_id)`. **Phase 1A**.

---

## 4. Reuse of Existing `shopify/` Tables & Handling of Unverified External FKs

- **No Direct SQL Writes to `shopify/` Tables:** `customer_support/` must NEVER execute SQL against `p2_*`, `operations`, `operation_recovery`, `webhook_events`, `lifecycle_projection`, `integration_incidents`, or `api_transaction_trail`. Access goes strictly through Python domain interfaces (`OrderService`, `Phase2AService`, `LifecycleProjection`, `IncidentManager`, `FinancialRecovery`, `MonitoringService`).
- **Unverified Intake (`INT-02`):** If Health Tribe permits unauthenticated/unverified email/phone intake before `customer_id` is verified, either store a placeholder sentinel/nullable `customer_id` with `intake_verified = FALSE` and `intake_contact_hash` (with zero entity/order links permitted until verified), or require OTP/session verification prior to `tickets` insert. Flagged in `SUPPORT_DEPENDENCY_BACKLOG.md`.
- **SQLite Reference Implementation:** During standalone tests (`customer_support/tests/`), SQLite reference repositories implement `TicketRepository` ([sqlite_reference.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/persistence/sqlite_reference.py), `7` Phase 1A tables, extended in Phase 2A with atomic `link_entity`, `reclassify_ticket`, `find_active_tickets_for_customer`, and `record_audit_entry` methods), `Phase1BRepository` ([sqlite_phase1b.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/persistence/sqlite_phase1b.py), `12` Phase 1B tables), and `Phase2BRepository` ([sqlite_phase2b.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/persistence/sqlite_phase2b.py), `5` Phase 2B tables: `business_calendars`, `sla_policies`, `sla_instances`, `sla_events`, `escalation_rules`), giving **24 implemented SQLite reference tables** total, using `TEXT` UUIDs, ISO-8601 UTC strings, `BEGIN IMMEDIATE`, `PRAGMA foreign_keys = ON`, partial unique indexes (`uq_one_active_assignment`, `uq_routing_rule_active_code`, `uq_ticket_participant_active`, `uq_active_sla_timer`), and append-only triggers (`policy_versions`, `ticket_status_history`, `audit_log`, `partner_case_history`, `sla_events`). Production PostgreSQL DDL migrations (`FOR UPDATE SKIP LOCKED` jobs, schema FK verification) remain deferred to Phase 5C pending `DEP-01` canonical FK verification, and `support.jobs` / `event_inbox` / `dead_letter_jobs` remain deferred to Phase 2C.

---

## 5. Scope Addendum Reconciliation — Deterministic Conversational Persistence *(IMPLEMENTED — Phase 4C SQLite Ref)*

The Phase 1B Scope Addendum (`Sections C–D`) introduces 6 logical conversational capabilities for deterministic, LLM-free customer chat, self-service enquiries, and human handoff. Reconciled against Groups A–E to avoid redundant tables:

| Addendum Logical Capability | Proposed Physical Persistence (Phase 4C) | Key Columns, Constraints & Isolation | Reuse / Consolidation Justification |
|---|---|---|---|
| **1. Chat sessions & session recovery** | `support.chat_sessions` *(new table)* | `id UUID PK`, `customer_id UUID NOT NULL`, `session_epoch BIGINT NOT NULL DEFAULT 1`, `status VARCHAR(24)` (`ACTIVE`, `AWAITING_CONFIRMATION`, `ESCALATED`, `SELF_SERVED`, `CLOSED`, `EXPIRED`), `flow_version_id UUID NULL REFERENCES support.chat_flow_versions(id)`, `current_node_key VARCHAR(64) NULL`, `linked_ticket_id UUID NULL REFERENCES support.tickets(id)`, `detected_locale VARCHAR(16)` (`en`, `hi`, `hi-Latn`), `safety_escalated BOOLEAN NOT NULL DEFAULT FALSE`, `validated_context_json JSONB NOT NULL DEFAULT '{}'::jsonb`, `row_version BIGINT NOT NULL DEFAULT 1`, `last_activity_at TIMESTAMPTZ`, `expires_at TIMESTAMPTZ`. Indexed `(customer_id, status, last_activity_at)`. Cross-customer isolated via `customer_id`. | Cannot reuse `support.tickets` directly because pre-ticket self-service enquiries resolve without opening a ticket (`linked_ticket_id NULL`), and offline Flutter clients need resumable cursor/epoch recovery. |
| **2. Configurable intent rules (EN / HI / Hinglish)** | `support.chat_intent_rules` *(new table)* | `id UUID PK`, `rule_code VARCHAR(64) NOT NULL`, `version INT NOT NULL`, `status VARCHAR(16)` (`DRAFT`, `PUBLISHED`, `RETIRED`), `locale_patterns JSONB NOT NULL` (normalized EN/HI/Hinglish keywords, phrase patterns & regex/alias maps), `entity_hints JSONB NOT NULL`, `safety_flag BOOLEAN NOT NULL DEFAULT FALSE`, `priority INT NOT NULL`, `target_flow_id UUID NULL REFERENCES support.chat_flow_definitions(id)`, `confidence_floor NUMERIC(5,4)`. `UNIQUE (rule_code, version)`; partial unique active code on `PUBLISHED`. | Separate from `support.routing_rules` because ticket routing classifies post-intake tickets to queues, whereas intent rules classify free-text pre-ticket chat turns and multi-lingual Hinglish phrases without arbitrary code execution. |
| **3. Intent matching history** | **Reuses `support.classification_results`** *(Group E4 — extended)* | Add nullable `chat_session_id UUID NULL REFERENCES support.chat_sessions(id)`, nullable `chat_message_id UUID NULL`, `matched_rule_id UUID NULL REFERENCES support.chat_intent_rules(id)`, relax `ticket_id` to `NULL` with `CHECK (ticket_id IS NOT NULL OR chat_session_id IS NOT NULL)`, add engine `'DETERMINISTIC_CHAT'`. | Reuses existing audited classification & confidence schema with override tracking rather than creating a duplicate `chat_intent_matches` table. |
| **4. Conversation flows** | `support.chat_flow_definitions` *(new table)* | `id UUID PK`, `flow_code VARCHAR(64) NOT NULL UNIQUE`, `name VARCHAR(120) NOT NULL`, `domain VARCHAR(32) NOT NULL`, `default_category_id UUID NULL REFERENCES support.ticket_categories(id)`, `status VARCHAR(16)`, `draft_graph_json JSONB NOT NULL`, `row_version BIGINT NOT NULL`. | Follows the editable-definition pattern of `support.resolution_policies` and `support.queues` for Admin draft editing & simulation. |
| **5. Published conversation flow versions** | `support.chat_flow_versions` *(new table)* | `id UUID PK`, `flow_id UUID NOT NULL REFERENCES support.chat_flow_definitions(id)`, `version INT NOT NULL`, `snapshot_json JSONB NOT NULL` (immutable conditional steps, prompt template refs, validation rules, handoff/compliance exits), `published_by UUID NOT NULL`, `published_at TIMESTAMPTZ NOT NULL`. `UNIQUE (flow_id, version)`; append-only trigger blocking `UPDATE`/`DELETE`. | Mirrors `support.policy_versions` so active `chat_sessions` complete deterministically against the published version pinned at session start. |
| **6. Validated chat context & pre-ticket transcript** | **Consolidated:** `chat_sessions.validated_context_json` + slim `support.chat_messages` *(pre-ticket turns)* -> materialized into `ticket_entity_links` & `ticket_messages` | `chat_sessions.validated_context_json` records candidate entities (`untrusted_candidates`) separately from server-verified, customer-confirmed objects (`confirmed_verified_entities` with verifier bridge & timestamp), prioritized screen/conversation/entity/recent context, and dynamic quick-action bindings referencing **allowlisted backend Intent-to-API handlers** (zero arbitrary URLs). `support.chat_messages` (`id UUID PK`, `chat_session_id UUID NOT NULL REFERENCES support.chat_sessions(id)`, `sender_type`, `raw_text`, `normalized_text`, `locale`, `metadata_json`, `created_at`) preserves original customer text when preprocessed/translated; copied/linked into `support.ticket_messages` atomically on ticket creation/handoff, while response templates reuse `support.notification_templates` (`channel = 'IN_APP_CHAT'`). | Avoids duplicating `ticket_entity_links` in a standalone verified-context table while honoring `ticket_messages.ticket_id NOT NULL` safely before ticket creation. |

**Net Schema Delta (Implemented Phase 4C + Human Channels, Callback Operations & Admin Ops):** Implemented `5` Phase 4C SQLite physical tables (`chat_sessions`, `chat_intent_rules`, `chat_flow_definitions`, `chat_flow_versions`, `chat_messages`) in [sqlite_phase4c.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/persistence/sqlite_phase4c.py), `3` Human Support Channel & Callback tables (`human_support_channel_configs` w/ `callback_windows_json` defaulting Mon–Fri `09:00–18:00` IST and `09_12`/`12_15`/`15_18` windows; `callback_requests` w/ canonical `contact_ref` + masked display, IANA timezone, `preferred_slot_id`/`preferred_slot_code`/`scheduled_slot_id`/`scheduled_slot_code`, `source_channel`, `issue_domain`, `sla_due_at`, `assigned_at`, `assigned_by`, `last_disposition`, `last_call_notes_sanitized`, `next_action`, `enquiry_only`, `last_revealed_at`, `uq_active_callback_per_ticket` & `uq_active_callback_per_chat` partial unique indexes, `(customer_id, idempotency_key)` uniqueness, `row_version` OCC; append-only `callback_events` w/ `attempt_outcome`, `disposition`, `next_action`, `notes_sanitized`, `trg_callback_events_no_update` & `trg_callback_events_no_delete` triggers) in [sqlite_callbacks.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/persistence/sqlite_callbacks.py), plus `2` Admin Ops tables (`admin_saved_views`, `admin_export_jobs` w/ `metadata_json` `_auth_manifest`) in [sqlite_admin_ops.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/persistence/sqlite_admin_ops.py), bringing the verified SQLite reference store and PostgreSQL 17 `support.*` schema ([0001_create_support_schema_up.sql](file:///Users/nirmalapanchole/health-tribe-integrations/canonical_integration_kit/migrations/0001_create_support_schema_up.sql)) to **`52` physical tables, `29` triggers, and `80` custom indexes**.
