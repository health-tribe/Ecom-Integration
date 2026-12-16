# Customer Support & Resolution Module — Phase 0B: Architecture Reconciliation

**Date:** 2026-12-15  
**Phase:** Phase 0B (Architecture Reconciliation — Read-Only Planning)  
**Baseline Verified:** Standalone connector in `shopify/` (`51` HTTP endpoints, `23` Phase 0 SQLite tables + `2` opt-in Phase 4 tables; `326 / 326` passing tests at Phase 0 inspection, **`355 / 355` passing tests across `26` allowlisted modules** verified in Phase 0B, Python `3.9.6`, Shopify API `2026-10`)  
**Master Specification:** `customer_support/docs/Health_Tribe_Customer_Support_Module_v4.docx` (internal title: *Customer Support & Resolution Module*, Version 2.0 / V4.0 functional & Flutter annex, 15 Dec 2026)

---

## 1. Executive Reconciliation Summary

Phase 0 (`SUPPORT_SOURCE_INSPECTION.md`) produced an initial 11-table support sketch and 5-phase delivery outline based on inspecting the standalone `shopify/` connector. Reconciling that initial sketch against the authoritative V4.0 specification (`Health_Tribe_Customer_Support_Module_v4.docx`) yields the following architectural conclusions:

1. **Connector Baseline Drift Resolved:**
   - V4.0 Section 1 cites historical figures (*"303 passing connector tests; 43 of 51 planned APIs reported implemented; Phase 2C pending"*).
   - Phase 0 inspection verified `51` implemented HTTP endpoints (`49` admin routes across `40` OpenAPI path templates + `2` webhook app routes), `23` SQLite tables, and `326` passing tests across `24` allowlisted modules.
   - During Phase 0B verification, `shopify/` was observed upgraded through Phase 3A (`+13` = `339`) and Phase 4 (`+16` = `355`): `shopify/run_regression.py` now runs **26 allowlisted modules with 355 / 355 passing tests** in Python `3.9.6` (with `phase3a_recovery.py`, `phase4.py`, `phase4_recovery.py`, and opt-in `p4_schedule` / `p4_ledger_audit` tables; `51` HTTP endpoints unchanged). Both the Phase 0 baseline (`326`) and latest verified connector state (`355`) are preserved in `SUPPORT_MEMORY.md` and `SUPPORT_CONTRACT_MATRIX.json`.
2. **Physical Package Isolation (`customer_support/` Sibling Package):**
   - Support **must not** live inside `shopify/connector/`. It will be built as an independent sibling package `customer_support/` at repository root (`/Users/nirmalapanchole/health-tribe-integrations/customer_support/`), matching V4.0 Section 17 (`api/`, `domain/`, `middleware/`, `integrations/`, `persistence/`, `workers/`, `intelligence/`, `tests/`).
   - Commerce, Shopify, and future Uniware integrations are consumed strictly via provider-agnostic adapter interfaces in `customer_support/integrations/`, alongside parallel domain adapters for Payments, Rewards/Wallet/Challenges, Diagnostics, Smart Devices, Account, Logistics, and Notifications.
3. **Database Reconciliation (Phase 0 11-Table Sketch vs V4.0 "38 Proposed Logical Tables"):**
   - **Exact Discrepancy Caught:** V4.0 Section 5 states *"Total: 38 proposed logical tables"* (line 204), whereas the five tables in Section 5 A–E and Section 28.0–28.4 enumerate **37 distinct logical tables** (`9` Ticket + `7` Routing/Workforce + `7` SLA/Policy + `8` Automation/Resolution + `6` Communication/Intelligence/Audit = `37`).
   - Phase 0's 11-table sketch omitted critical operational tables required by V4.0: entity links, ticket relationships, participants, status/assignment history, queue membership, agent availability, routing rules, partner support configuration, business calendars, escalation rules, resolution policies, SLA instances, automation rules/runs, durable inbox, jobs/DLQ, notification templates/deliveries, knowledge base, classification provenance, and customer feedback.
   - **Reconciliation Decision:** Adopt the full **37 enumerated logical tables** (organized cleanly in PostgreSQL schema `support`, with a mirror SQLite reference adapter for standalone tests), plus model the 38th logical persistence capability (technical incident & recovery linkage) via `ticket_entity_links` (`INTEGRATION_INCIDENT`, `OPERATION_RECOVERY`), and evaluate reuse of canonical Health Tribe backend services for `notification_*` and `jobs` only if verified in Phase 1A handover. Do **not** collapse tables when doing so sacrifices constraints, append-only history, or isolation. See [SUPPORT_DATABASE_DESIGN.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_DATABASE_DESIGN.md).
4. **Non-Commerce & Orderless Support:**
   - Support tickets **must not require `order_id`**. Tickets can originate from Orders, Shipments, Payments (e.g., debit without order), Rewards/Challenges, Diagnostics, Smart Devices, Account issues, Food Safety/Recalls, or unlinked general inquiries, using `ticket_entity_links` (`0..N` typed references).
5. **Financial Authority & Controlled Mirroring:**
   - Health Tribe Payments is the sole authority for real customer refunds, wallet adjustments, and partner settlement adjustments.
   - The `shopify/` connector performs provider operations and controlled mirroring (`OrderService.action` with `ApprovedAction`), never an independent second customer refund. See [SUPPORT_DOMAIN_CONTRACTS.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_DOMAIN_CONTRACTS.md).
6. **Roadmap Reconciliation (Phase 0 5-Phase Plan vs V4.0 11-Phase Roadmap):**
   - Preserve all V4.0 deliverables across Phases 0–11 by mapping them into one authoritative roadmap (`Phase 1A`..`Phase 5B`) with zero premature UI redesigns or unapproved backend mutations. See [SUPPORT_IMPLEMENTATION_PLAN.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_IMPLEMENTATION_PLAN.md).

---

## 2. Package & Module Topology (`customer_support/` Sibling Architecture)

```text
health-tribe-integrations/
├── Handover/                         # Existing connector handover docs (untouched)
├── shopify/                          # Existing standalone Shopify connector (untouched, Py 3.9, API 2026-10)
└── customer_support/                 # Independent module root (docs consolidated in Phase 0B; code PLANNED for Phase 1A+)
    ├── SUPPORT_MEMORY.md             # Authoritative project memory at module root
    ├── docs/                         # Consolidated Phase 0 / 0B documentation & V4.0 master spec
    ├── api/                          # PLANNED (Phase 1A+): customer.py, admin.py, partner.py, configuration.py, internal.py
    ├── domain/                       # tickets/, routing/, queues/, sla/, escalation/, resolution/, approvals/, automation/
    ├── middleware/                   # context_resolver.py, partner_resolver.py, command_gateway.py,
    │                                 # status_mapper.py, policy_evaluator.py, authorization.py, audit.py
    ├── integrations/                 # contracts.py, commerce/, payments/, rewards/, diagnostics/,
    │                                 # devices/, logistics/, notifications/, storage/, incidents/
    ├── persistence/                  # models/, repositories/, migrations/ (PG) + sqlite_reference/
    ├── workers/                      # event_worker.py, sla_worker.py, automation_worker.py,
    │                                 # reconciliation_worker.py, notification_worker.py, cleanup_worker.py
    ├── intelligence/                 # classifier.py, summarizer.py, retrieval.py, model_provider.py
    ├── tests/                        # unit/, integration/, contracts/, security/, e2e/
    ├── memory.md
    └── README.md
```

### Middleware Reconciliation (V4.0 Section 7 vs `shopify/connector`)

| V4.0 Middleware Component | Responsibility in `customer_support/` | Reused `shopify/connector` Component / Gap |
|---|---|---|
| `Context Resolver` | Hydrates customer, order, line items, shipment, payment, rewards, diagnostic, or device context via canonical Protocols. | Reuses `OrderService.route`/`read`, `LifecycleProjection.get` for Shopify-backed orders; requires new backend Protocols for Commerce/Payments/Rewards/Diagnostics/Devices. |
| `Partner Resolver` | Determines historical order-line partner ownership (`ROU-03`), active/draining `connection_id`, and partner support profile. | Reuses `OrderService.route`/`historical` (`p2_order_route`) + `Phase2AService.snapshot`; gap: multi-partner parent checkout split. |
| `Event Normalizer` | Maps incoming connector snapshots (`ORDER_SNAPSHOT`, `SHIPMENT_SNAPSHOT`, `DELIVERY_MILESTONE`, `REFUND_SNAPSHOT`, `RETURN_SNAPSHOT`) and domain events into `support.event_inbox`. | Consumes output of `ShopifyEventNormalizer` & `IncidentSynchronizer` without modifying `shopify/connector/event_normalizer.py`. |
| `Policy Evaluator` | Evaluates versioned `resolution_policies` & `sla_policies` pinned via `policy_versions` on the ticket. | New in `customer_support/` (no policy engine in `shopify/`). |
| `Command Gateway` | Executes idempotent commands with payload-hash verification (`command_key`) against Commerce (`OrderService.action`), Payments, or Rewards. | Wraps `OrderService.action` + `FinancialRecovery` (`UNCERTAIN`/`CANCELLATION_SUBMITTED` reconciliation). |
| `Status Mapper` | Projects internal 7-dimension states (`ticket`, `partner`, `resolution`, `financial`, `sla`, `customer_confirmation`, `escalation_level`) into safe customer-facing statuses (`F10`–`F14`). | New in `customer_support/`; maps `ORDER_FINANCIAL_STATUS` and `SHIPMENT_STATUS` into customer-safe labels. |
| `Reconciliation Worker` | Periodically polls/verifies `UNCERTAIN` and `CANCELLATION_SUBMITTED` resolution actions before allowing retries or closure. | Integrates with `FinancialRecovery.inspect_order_creation`, `FinancialRecovery.verify_cancellation`, and `OrderService.actions`. |
| `Security Middleware` | Enforces `CustomerPrincipal` ownership (`INT-01`/`INT-02`), partner scoping (`SEC-02`), RBAC, and message/attachment visibility (`SEC-01`, `SEC-03`, `SEC-04`). | Extends `AdminPrincipal` pattern (`admin_api.py`); closes `CUSTOMER_CARE` and customer-auth gaps. |
| `Audit Middleware` | Writes immutable append-only records to `support.audit_log` independently of `api_transaction_trail` 100 MiB quota. | Separate from `LocalTrail`; attaches `correlation_id` via `trace_context` for cross-service debugging. |
| `Notification Dispatcher` | Renders `notification_templates` and delivers via `notification_deliveries` from `event_outbox`. | New in `customer_support/` (no notification service in `shopify/`). |

---

## 3. Deviations, Consolidations, and Deferrals from V4.0

| Item | V4.0 Specification | Reconciled Phase 0B Decision | Justification / Gate |
|---|---|---|---|
| Logical table count | Section 5 states *"38 proposed logical tables"* but enumerates **37 tables** (9+7+7+8+6). | Model all **37 enumerated V4.0 tables** explicitly; rename/reconcile Phase 0's `support_subcases` -> `partner_cases`, `support_resolution_actions` -> `resolution_actions`, etc. | Prevents silent omission of any V4.0 capability while flagging the V4.0 37-vs-38 count discrepancy transparently. |
| `incident_links` / `ticket_entity_links` | No separate `ticket_incidents` table in V4.0; `ticket_entity_links` links external entities. | Reuse `ticket_entity_links` with `entity_type = 'INTEGRATION_INCIDENT'` (and `OPERATION_RECOVERY`) pointing to `integration_incidents.id` / `operation_id`. | Preserves single polymorphic entity-link model without extra tables, while supporting mass-incident linking (`1 incident : N tickets`). |
| `notification_*` & `jobs` | V4.0 includes `notification_templates`, `notification_deliveries`, `jobs`, `dead_letter_jobs` in `support` schema. | Define full schemas in `support` now; if Phase 1A backend handover reveals canonical platform notification/job tables, swap repository implementations behind `NotificationDeliveryProvider` / `JobQueue` Protocols. | Avoids duplicating existing backend infrastructure while ensuring standalone testability. |
| `knowledge_articles` / `pgvector` | V4.0 includes `knowledge_articles` and optional `pgvector` semantic search. | Keep `knowledge_articles` + PostgreSQL `tsvector` full-text search in core schema; defer `pgvector` & ONNX AI inference to AI phase (`Phase 4B` / V4 Phase 8). | Core support works deterministically without AI or vector extensions (`V4 Section 15`). |
| `api_transaction_trail` reuse | V4.0 Section 12 & 18 reference existing `api_transaction_trail`. | **Do not** write support audit or customer messages into `api_transaction_trail` (100 MiB quota, 30d/90d expiry, free-text redaction). Use `support.audit_log` for business audit and `MonitoringService` read-only for technical API correlation. | Prevents quota exhaustion from blocking monitoring/support audits and preserves PII separation. |
| `CUSTOMER_CARE` incident action | `shopify/connector/admin_api.py` blocks `CUSTOMER_CARE` on `POST /incidents/{id}/actions`. | Support agents operate on `support.tickets` and `support.partner_cases`; technical incident mutations remain in `OPERATIONS_ADMIN`/`TECHNICAL_ADMIN`/`FINANCE_ADMIN`/`SUPER_ADMIN` unless backend team approves expanding `admin_api.py`. | Zero changes to `shopify/connector/` in Phase 0B; preserves connector security boundaries. |
| Unapproved commercial/SLA numbers | V4.0 Sections 11, 30, 31 list example times (`15m`, `2h`, `24h`, `₹649`) and thresholds. | Treat all numeric SLA targets, auto-refund caps, and auto-close windows as **database-configured policy values**, never hardcoded constants. | Enforces Phase 0B restriction against hardcoding unapproved policies. |
