# Customer Support & Resolution Module — Event & Automation Architecture

**Constraint:** Existing `shopify/connector/event_normalizer.py`, `lifecycle_projection.py`, `lifecycle_processor.py`, and `event_worker.py` **are not modified**. `customer_support/` consumes verified connector outputs and authoritative domain events through an isolated ingestion boundary.

---

## 1. Three-Tier Event Boundary

| Tier | Producer | Examples | Support Interaction |
|---|---|---|---|
| **Tier 1: Normalized Provider Snapshots** | `shopify/connector/event_normalizer.py` & `inventory_event_processor.py` | `ORDER_SNAPSHOT`, `SHIPMENT_SNAPSHOT`, `DELIVERY_MILESTONE`, `REFUND_SNAPSHOT`, `RETURN_SNAPSHOT`, `inventory_levels/update` | Read-only source / mapped into `support.event_inbox` (`source = 'SHOPIFY_PROJECTION'`). |
| **Tier 2: Authoritative Domain Events** | Health Tribe Core Services (Commerce, Payments, Rewards, Diagnostics, Devices) + `IncidentManager` | `PAYMENT_CAPTURED_ORDER_MISSING`, `REFUND_COMPLETED`, `REFUND_FAILED`, `PARTNER_ORDER_DISPATCH_FAILED`, `REWARD_TX_FAILED`, `PARTNER_RECALL_REPORTED`, `INTEGRATION_INCIDENT_CREATED` | Verified & persisted into `support.event_inbox` before ACK (`AUT-01`). |
| **Tier 3: Derived Support Triggers** | `customer_support/` (`automation_worker`, `sla_worker`, API actions) | `PARTNER_RESPONSE_RECEIVED`, `CUSTOMER_EVIDENCE_RECEIVED`, `SLA_WARNING`, `SLA_BREACHED`, `TICKET_STATUS_CHANGED` | Emitted into `support.event_outbox` atomically with DB state changes (`AUT-03`). |

---

## 2. Connector Event vs V4.0 Taxonomy Reconciliation

| V4.0 Section 9 Event Name | Actual Connector / Domain Source | Mapping & Gap Resolution |
|---|---|---|
| `ORDER_ACCEPTED` | Connector `p2_order_route.status == 'SUCCEEDED'` or `ORDER_SNAPSHOT` | Derived when route transitions `IN_PROGRESS -> SUCCEEDED` or `ORDER_SNAPSHOT` arrives. |
| `ORDER_REJECTED` | `p2_order_route.status == 'FAILED'` / `ORDER_CREATION_FAILED` incident | Emitted by Commerce / `IncidentSynchronizer` -> `support.event_inbox`. |
| `SHIPMENT_CREATED` | `SHIPMENT_SNAPSHOT` (`fulfillments/create`, `fulfillments/update`) | Directly mapped; extract `external_shipment_id`, `shipment_status`, `tracking`. |
| `SHIPMENT_DELAYED` | Derived by scheduled SLA/promised-date monitor or logistics `DELIVERY_MILESTONE` (`DELIVERY_ATTEMPTED`/`DELIVERY_FAILED`) | Requires promised delivery timestamp from canonical `OrderContextProvider`. |
| `SHIPMENT_DELIVERED` | `DELIVERY_MILESTONE` (`delivery_status == 'DELIVERED'`) or `SHIPMENT_SNAPSHOT` (`DELIVERED`) | **Guard (`STA-03`):** Updates tracking timeline; **must NOT** auto-close active non-receipt disputes! |
| `CANCELLATION_CONFIRMED` | `ORDER_SNAPSHOT` (`cancelled_at != null`) or `FinancialRecovery.verify_cancellation` (`CANCELLATION_VERIFIED`) | Note: `ShopifyCancellation` initially returns `CANCELLATION_SUBMITTED`; wait for `CANCELLATION_VERIFIED` or `orders/cancelled`. |
| `REFUND_INITIATED` | Health Tribe Payments domain event or `resolution_actions.execution_state == 'SUBMITTED'` | Tracked separately from `REFUND_COMPLETED`. |
| `REFUND_COMPLETED` | Health Tribe Payments confirmation + `REFUND_SNAPSHOT` (`refunds/create`) | **Gap handled:** `REFUND_SNAPSHOT` has `source_updated_at = None`; normalizer/adapter falls back to `data.created_at` and authoritative payment query before advancing ticket. |
| `REFUND_FAILED` | Health Tribe Payments failure event or `REFUND_MISMATCH` incident | Escalates to Finance / triggers controlled reconciliation. |
| `PARTNER_RESPONSE_RECEIVED` | Internal `support` event on `POST /partner/subcases/{id}/messages` or `/propose-resolution` | Resumes `WAITING_PARTNER` -> `IN_PROGRESS` per `automation_rules`. |
| `CUSTOMER_EVIDENCE_RECEIVED` | Internal `support` event on clean attachment scan (`scan_status == 'CLEAN'`) or customer reply | Resumes `WAITING_CUSTOMER` -> `IN_PROGRESS` and eligible paused SLA timers. |
| `SLA_BREACHED` | Internal `support.sla_worker` (`sla_events`) | Triggers escalation ladder & supervisor notification (`SLA-02`). |

---

## 3. Envelope Contract (`support.event_inbox`, V4.0 Section 36)

```json
{
  "event_id": "uuid",
  "source": "SHOPIFY_PROJECTION | INCIDENT_SYNC | PAYMENTS | REWARDS | DIAGNOSTICS | DEVICES | INTERNAL_SUPPORT",
  "event_type": "DELIVERY_MILESTONE",
  "schema_version": 1,
  "occurred_at": "2026-12-15T17:30:00Z",
  "entity_type": "ORDER | SHIPMENT | PAYMENT | REWARD_TX | INCIDENT | TICKET | PARTNER_CASE",
  "entity_id": "HT-ORD-1028",
  "partner_id": "uuid-or-null",
  "source_version": 42,
  "correlation_id": "trace-or-webhook-corr-id",
  "payload": {}
}
```

### Ordering & Stale-Event Handling (`AUT-02`)
1. Persist into `support.event_inbox` with `UNIQUE (source, source_event_id)` **before** ACKing upstream (`AUT-01`). Duplicate deliveries return `200`/`DUPLICATE` with zero side effects.
2. Compare `(source_version, source_occurred_at)` against the latest processed event for `(source, entity_type, entity_id)` in `event_inbox`:
   - If `incoming.source_version < current_max` (or `source_occurred_at < current_max` when `source_version` absent), mark inbox row `STALE` and skip state mutation.
   - If `source_version` and `source_occurred_at` are missing (e.g., `REFUND_SNAPSHOT` / `RETURN_SNAPSHOT` where `ShopifyEventNormalizer` sets `source_updated_at = None`), use `payload.created_at` if present, else fetch authoritative state from `OrderContextProvider` / `PaymentFinancialBridge` before projecting (`AUT-02`).

---

## 4. Two-Level Deduplication: Event Delivery vs Business-Issue

1. **Event Delivery Deduplication (`event_inbox`):**
   - Key: `(source, source_event_id)` prevents reprocessing the same webhook/domain delivery.
2. **Business-Issue Deduplication (`tickets.source_event_key` & Active Issue Match `INT-04`):**
   - **Proactive Creation Dedupe Key:** `source_event_key = "{trigger_code}:{entity_type}:{entity_id}:{partner_id_or_none}"` (unique partial index on open/non-closed tickets or explicit `source_event_key` constraint) ensures multiple `DELIVERY_ATTEMPTED` / `REFUND_FAILED` / `RECONCILE` events for the same active issue append an update to the existing open ticket rather than creating duplicate tickets.
   - **Mass Outage / Incident Correlation (V4.0 Section 8):** When `N` order failures share an upstream `incident_id` / fingerprint (e.g., Shopify API outage / connector incident), link all affected `ticket_entity_links` to the single `INTEGRATION_INCIDENT` ID (`MASS_INCIDENT_ROOT` relationship if needed) rather than opening duplicate engineering incidents.
   - **Safety Exception (`INT-04`):** Never suppress distinct food safety / adverse reaction / recall reports under duplicate-issue matching.

---

## 5. Proactive Ticket Creation Triggers (V4.0 Section 8)

| Trigger Code | Source Event / Condition | Target Ticket Category & Action |
|---|---|---|
| `PROACTIVE_DISPATCH_FAILED` | `p2_order_route` permanent fail / `ORDER_CREATION_FAILED` | Category `Orders`; create/link integration exception ticket + link `OPERATION_RECOVERY`. |
| `PROACTIVE_PARTNER_ACK_OVERDUE` | Order unacknowledged past partner policy threshold | Create/update partner follow-up case (`partner_cases`). |
| `PROACTIVE_PAYMENT_NO_ORDER` | `PAYMENT_CAPTURED_ORDER_MISSING` | Priority `P1`; Category `Payments`; create critical reconciliation ticket (never auto-create duplicate order). |
| `PROACTIVE_DELIVERY_DELAYED` | Promised delivery date exceeded & not `DELIVERED` | Category `Delivery`; start delivery exception + partner/logistics inquiry. |
| `PROACTIVE_INVENTORY_MISMATCH` | `INVENTORY_SYNC_FAILED` / stock block on approved order | Route to Commerce Operations queue. |
| `PROACTIVE_REFUND_FAILED` | `REFUND_FAILED` from Payments | Category `Refunds`; Finance recovery ticket + alert. |
| `PROACTIVE_REFUND_OVERDUE` | Refund `PENDING` past configured deadline | Escalate existing ticket or open Finance SLA escalation. |
| `PROACTIVE_WEBHOOK_DEAD_LETTER` | `IncidentSynchronizer` creates `WEBHOOK` `DEAD_LETTER` incident | Link existing `integration_incidents.id` (`ticket_entity_links`) without duplicating engineering tasks. |
| `PROACTIVE_PARTNER_RECALL` | Partner / compliance recall trigger | Priority `P0`; Compliance incident; identify affected orders via `OrderContextProvider` & open/link customer tickets. |
| `PROACTIVE_EXPIRED_PRODUCT` | Customer or proactive batch expiry flag | Priority `P0`; Food Safety & Partner Support queue (`continuous_clock = TRUE`). |
| `PROACTIVE_REWARD_FAILED` | `REWARD_TX_FAILED` from Rewards service | Category `Rewards`; open rewards reconciliation case. |

---

## 6. Configurable Automation Rules (`AUT-04`)

- **Structure:** `automation_rules(code, version, event_type, conditions JSONB, actions JSONB, cooldown_seconds, max_executions_per_ticket, status, active, kill_switch)`.
- **Allowlisted Actions Only:** `CREATE_PROACTIVE_TICKET`, `ADD_SYSTEM_MESSAGE`, `TRANSITION_STATUS`, `ASSIGN_QUEUE`, `START_PARTNER_CASE`, `ENQUEUE_NOTIFICATION`, `PROPOSE_ACTION` (never bypasses approval gate!).
- **Lifecycle & Governance:**
  1. `DRAFT` -> Admin runs **Dry-Run Simulation** (`POST /api/v1/support/automation/rules/{id}/simulate`) against historical `event_inbox` samples; outputs `automation_runs(state='SIMULATED')` without side effects.
  2. Validation checks: allowlisted actions, valid JSON conditions, `cooldown_seconds >= 0`, anti-loop check (rule cannot trigger on its own emitted `event_type` without `max_executions_per_ticket` guard).
  3. `PUBLISHED` -> Active execution; global/per-rule `kill_switch = TRUE` halts execution immediately.
  4. Every execution records `automation_runs` with `UNIQUE (rule_id, event_id, ticket_id)`.

---

## 7. Transactional Outbox, Distributed Workers & DLQ

- **Outbox Pattern (`AUT-03`):** Every state mutation (`tickets`, `partner_cases`, `resolution_actions`, `sla_instances`) inserts into `support.event_outbox` inside the **same PostgreSQL transaction**.
- **Distributed-Lease Worker (`support.jobs`):**
  - Replaces `shopify/connector/event_worker.py`'s local `fcntl.flock` with PostgreSQL `SELECT ... FROM support.jobs WHERE state = 'PENDING' AND run_at <= NOW() ORDER BY run_at FOR UPDATE SKIP LOCKED LIMIT :batch`.
  - Sets `state = 'LEASED'`, `lease_until = NOW() + :lease_ttl`, `lease_owner = :worker_id`, `fencing_token = fencing_token + 1`.
  - Any completion/update checks `WHERE id = :job_id AND fencing_token = :token`.
  - Expired leases (`state = 'LEASED' AND lease_until < NOW()`) are reclaimed by a sweeper.
- **Retry & Dead-Letter (`support.dead_letter_jobs`):**
  - Exponential backoff up to `max_attempts` (configurable, e.g. `5`, mirroring `RetryQueue` defaults), then moves to `DEAD_LETTER` + inserts sanitized row into `dead_letter_jobs` + alerts supervisor.
  - Authorized admin replay preserves the original `dedupe_key` and records `replayed_at` / `replayed_by`.

---

## 8. Phase 2A–2C Implementation Status

In **Phase 2A**, [connector_bridges.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/integrations/connector_bridges.py) (`ConnectorShipmentTrackingBridge`, `ConnectorTechnicalIncidentBridge`) consumes read-only `LifecycleProjection` snapshots (`DELIVERY_MILESTONE`, `SHIPMENT_SNAPSHOT`), `IncidentManager`, `FinancialRecovery`, and `MonitoringService` via structural `Protocol` ports without modifying `shopify/connector/*`.

In **Phase 2B**, `SlaEngine` and `SlaEscalationWorker` ([worker.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/sla/worker.py)) atomically append `SLA_WARNING`, `SLA_BREACHED`, `SLA_ESCALATED`, and lifecycle transition events into `event_outbox` using deterministic `dedupe_key`s (`ESC:{instance_id}:{generation}:{level}`) inside `BEGIN IMMEDIATE` transactions, without dispatching real notifications.

In **Phase 2C**, `EventIngestionService`, `AutomationRuleService`, `AutomationAndRecoveryWorker` ([domain/automation/](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/automation/__init__.py)), and `SQLitePhase2CRepository` ([sqlite_phase2c.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/persistence/sqlite_phase2c.py)) implement durable `event_inbox`, extended `event_outbox` publishing & cross-transaction SLA lifecycle recovery across all 9 lifecycle mutations, versioned `automation_rules` (allowlisted non-financial actions, anti-loop checks, dry-run simulation, per-rule & global kill switches), `jobs` leasing w/ `fencing_token` CAS protection (`M02`), backoff retries, sanitized `dead_letter_jobs`, `AUT-01..04`, `INT-04` dedupe/recurrence, `STA-03` DNR/partner/safety non-closure guards, mass-incident linking, and all `13` Group 9/10 endpoints (`84` cumulative routes). Following **Phase 2C targeted hardening (`DEF-2C-01..08`)**, **Phases 3A–3C**, and **Phase 3ABC Final Hardening (`DEF-3B-02`, `DEF-3C-01`)**, [worker.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/automation/worker.py) enforces repository-level `assert_lease_fence_tx`, independent per-consumer outbox progress (`SLA_RECOVERY` and `NOTIFICATION_DISPATCHER` via `event_outbox_consumers`), non-starving consumer failure backoff, serialized `event_entity_cursors`, `automation_effect_ledger` idempotency, mid-run kill-switch re-evaluation (preserving mandatory SLA & staged evidence promotion recovery), multi-generation delayed SLA replay protection, full wiring of `PROPOSE_ACTION` -> [ResolutionService](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/resolution/service.py) and `ENQUEUE_NOTIFICATION` -> [NotificationDispatcher](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/notifications/service.py), and atomic leased notification claim/dispatch. PG `FOR UPDATE SKIP LOCKED` remains targeted for `Phase 5C` cutover.
