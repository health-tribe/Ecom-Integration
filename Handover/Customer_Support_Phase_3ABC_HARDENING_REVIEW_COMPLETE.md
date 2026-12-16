# Customer Support Module — Phase 3ABC Final Engineering Hardening Review Report

**Generated UTC:** 2026-12-16T08:05:17Z  
**Workspace:** `/Users/nirmalapanchole/health-tribe-integrations`  
**Scope:** Targeted reproduction, root-cause remediation, and verification of external-review concerns **`DEF-3A-01..04`**, **`DEF-3B-01..02`**, and **`DEF-3C-01..03`** prior to Phase 4A/4C authorization.

---

## 1. Verified Runtime, Schema, API & Integrity Metrics

| Metric | Observed Value | Evidence Source |
|---|---|---|
| Python Runtime | `3.9.6` (`./shopify/.venv/bin/python`) | `sys.version` |
| Customer Support Allowlisted Tests | **`72 / 72` passed across `22` modules** (`+6` hardening suites) | `TEST_EXECUTION_EVIDENCE.txt` |
| Shopify Connector Allowlisted Tests | **`364 / 364` passed across `27` modules** (`0` connector edits) | `shopify/run_regression.py` |
| Shopify File Integrity vs `PRE_PHASE3_HARDENING` | **`155 / 155` exact SHA-256 matches** (`0` diffs) | `PRE_PHASE3_HARDENING_MANIFEST.json` |
| Static Analysis (`pyrefly check customer_support`) | **`0 errors`** (`1` pre-existing warning in `sqlite_reference.py:245`) | `TEST_EXECUTION_EVIDENCE.txt` |
| Assembled Support HTTP Endpoints (`/api/v1/support`) | **`111` HTTP operations across `91` paths** (`+1` callback route) | `OPENAPI_IMPLEMENTED.json` |
| Assembled Reference SQLite Schema | **`40` tables, `22` triggers, `59` custom indexes** (`+5` indexes) | `SQLITE_SCHEMA_ACTUAL.sql` |
| Application Code Files Changed vs `PRE_PHASE3_HARDENING` | `1` added (`test_phase3_hardening_defects.py`), `27` modified | `PHASE_3ABC_HARDENING_DIFF.txt` |
| Reconciled Documentation Files Updated | `12` updated | `SUPPORT_MEMORY.md`, `customer_support/docs/` |

---

## 2. Hardening Defect Dispositions (`DEF-3A-01..04`, `DEF-3B-01..02`, `DEF-3C-01..03`)

| ID | Severity | Status | Root Cause Summary | Remediation Implemented & Verified |
|---|---|---|---|---|
| **DEF-3A-01** | High | **Confirmed & Fixed** | `ResolutionService` omitted `PARTICIPANT_SCOPED` revocation checks, leaked `act.partner_id is None` items in `list_ticket_actions`, lacked ticket/partner authorization in `update_partner_recovery`, and skipped live `ActorAuthorizationProvider.validate_actor_role` re-verification across proposal/approval/execution/recovery. Also `InMemoryReferenceActorProvider.validate_actor_role` checked only participant roles instead of `SupportRole`. | Added `_assert_participant_scope_for_ticket`, `_assert_live_actor_role` (supporting multi-partner actor intersections safely), `list_ticket_actions` explicit partner filtering, `update_partner_recovery` ticket/partner scope check in [resolution/service.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/resolution/service.py), and exact `SupportRole` validation in [reference_adapters.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/integrations/reference_adapters.py). |
| **DEF-3A-02** | Critical | **Confirmed & Fixed** | `_build_live_context_snapshot` caught `CanonicalContractUnavailableError` without failing closed when mandatory bridges failed, `WALLET_CREDIT` skipped live wallet/reward verification, and canonical dependency outages during approved execution risked losing recoverability or masking alerts. | Implemented strict fail-closed `_verify_canonical_action_context` / `_verify_canonical_context_inner` with currency, staleness, wallet eligibility, and persistent `RESOLUTION_CONTEXT_VERIFICATION_FAILED` operational alerts (`record_operational_alert`) while preserving `APPROVED` recoverable action state across transient dependency outages; extended `create_production_support_router` guards in [router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/router.py). |
| **DEF-3A-03** | Critical | **Confirmed & Fixed** | Missing payment-to-order link validation, missing line existence/duplicate guards, and orderless refunds lacked `payment_id`-level cumulative refund cap & partial-unique mutual exclusion. | Added `idx_resolution_actions_payment_cap` & `uq_active_payment_refund_scope` partial unique index and `payment_id` cumulative balance checks in [sqlite_phase3a.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/persistence/sqlite_phase3a.py), plus strict payment/order/line validation in [resolution/service.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/resolution/service.py) and `_payment_remaining_minor` in [phase3a_adapters.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/integrations/phase3a_adapters.py). |
| **DEF-3A-04** | High | **Confirmed & Fixed** | Partner scope validation ran before order/line/partner attribution resolution in `propose_action`, allowing multi-partner tickets without narrowing or `HEALTH_TRIBE` inventory items to bypass partner checks. | Added `_assert_ticket_partner_scope` re-checking resolved partner attribution and blocking un-narrowed multi-partner or `HEALTH_TRIBE` inventory proposals by partner-scoped actors. |
| **DEF-3B-01** | High | **Confirmed & Fixed** | `record_scan_result` accepted verdict without exact `(object_key, object_version, sha256, size_bytes, scan_job_id, scan_attempt)` binding; storage allowed unsealed mutation after verification and download omitted live identity check. | Bound `TicketAttachment` & `ScanResultBody` to exact scan identity + monotonic `scan_attempt`, added CAS check in `update_attachment_scan_status`, and added `get_object_identity` + immutable object sealing + download identity verification in [evidence_sandbox.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/integrations/evidence_sandbox.py) and [evidence/service.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/evidence/service.py). |
| **DEF-3B-02** | High | **Confirmed & Fixed** | Pre-ticket `staged_attachments` promotion executed in Transaction 2 without Transaction-1 reservation or durable recovery, risking orphan purge or evidence loss on partial promotion crash. | Reserved `intended_ticket_id` / `intended_session_epoch` / `promotion_state='PENDING'` inside `create_ticket` Transaction 1 (`BEGIN IMMEDIATE`), protected intended/legal-hold rows in `purge_expired_orphans`, added idempotent per-item `promote_staged_attachments`, and added `EvidenceService.reconcile_pending_promotions` invoked by [worker.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/automation/worker.py) even when the automation kill switch is enabled. |
| **DEF-3C-01** | High | **Confirmed & Fixed** | `dispatch_pending_deliveries` read `PENDING` rows without atomic leased claims, fencing tokens, or two-phase `DISPATCHING` tracking, allowing concurrent duplicate sends or blind resends on non-idempotent providers. | Added `claim_due_deliveries` (`fencing_token` + lease TTL), `begin_delivery_dispatch` (`DISPATCHING` + `operation_id`), idempotent `reconcile_delivery` recovery on crash, non-idempotent abandoned-`DISPATCHING` fail-closed `UNCERTAIN` transition, and narrowed provider send `try` block in [sqlite_phase3c.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/persistence/sqlite_phase3c.py) and [notifications/service.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/notifications/service.py). |
| **DEF-3C-02** | High | **Confirmed & Fixed** | `notification_deliveries` lacked `row_version` OCC, monotonic state transition guards, and an authenticated provider delivery callback endpoint (`DELIVERED` / bounce handling). | Added `row_version` OCC, monotonic transition guards blocking downgrade from `DELIVERED`/`SENT`, idempotent `POST /api/v1/support/internal/notifications/callbacks` in [phase3c_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/phase3c_router.py), and removed permanent `FAILED` rows from automatic due polling. |
| **DEF-3C-03** | Medium | **Confirmed & Fixed** | `notifications/service.py` previously synthesized `sent-{uuid}` when provider omitted `provider_message_id` and needed full 11-state `NotificationDeliveryState` fidelity. | Reconciled `NotificationDeliveryState` to all 11 states in [enums.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/enums.py); implemented `_interpret_provider_response` preserving `None` for `provider_message_id`, mapping empty/malformed/timeout to `UNCERTAIN`, permanent `REJECTED` to `FAILED`, and never marking `DELIVERED` synchronously. |

---

## 3. File Inventory Modified/Added in Hardening

**Added (`1` Python test suite):**
- `customer_support/tests/test_phase3_hardening_defects.py`

**Modified Python Modules (`27`):**
- `customer_support/api/phase3b_router.py`
- `customer_support/api/phase3b_schemas.py`
- `customer_support/api/phase3c_router.py`
- `customer_support/api/phase3c_schemas.py`
- `customer_support/api/router.py`
- `customer_support/domain/automation/worker.py`
- `customer_support/domain/enums.py`
- `customer_support/domain/evidence/service.py`
- `customer_support/domain/notifications/service.py`
- `customer_support/domain/phase3b_models.py`
- `customer_support/domain/phase3c_models.py`
- `customer_support/domain/resolution/service.py`
- `customer_support/domain/tickets/service.py`
- `customer_support/integrations/evidence_sandbox.py`
- `customer_support/integrations/notification_adapters.py`
- `customer_support/integrations/phase3a_adapters.py`
- `customer_support/integrations/reference_adapters.py`
- `customer_support/persistence/phase3a_repositories.py`
- `customer_support/persistence/phase3b_repositories.py`
- `customer_support/persistence/phase3c_repositories.py`
- `customer_support/persistence/sqlite_phase3a.py`
- `customer_support/persistence/sqlite_phase3b.py`
- `customer_support/persistence/sqlite_phase3c.py`
- `customer_support/persistence/sqlite_reference.py`
- `customer_support/run_support_regression.py`
- `customer_support/tests/test_phase3a_resolution_and_finance.py`
- `customer_support/tests/test_phase3b_evidence_and_quarantine.py`

**Updated Support Documentation (`12`):**
- `customer_support/SUPPORT_MEMORY.md`
- `customer_support/docs/SUPPORT_API_REGISTRY.md`
- `customer_support/docs/SUPPORT_CONTRACT_MATRIX.json`
- `customer_support/docs/SUPPORT_DATABASE_DESIGN.md`
- `customer_support/docs/SUPPORT_DEPENDENCY_BACKLOG.md`
- `customer_support/docs/SUPPORT_EVENT_AUTOMATION_DESIGN.md`
- `customer_support/docs/SUPPORT_FRONTEND_INTEGRATION_MATRIX.md`
- `customer_support/docs/SUPPORT_FUNCTIONAL_TRACEABILITY.md`
- `customer_support/docs/SUPPORT_IMPLEMENTATION_PLAN.md`
- `customer_support/docs/SUPPORT_RBAC_MATRIX.md`
- `customer_support/docs/SUPPORT_SLA_DESIGN.md`
- `customer_support/docs/SUPPORT_TEST_MATRIX.md`

---

## 4. Known Boundaries & Acceptance Recommendation

- **SQLite Reference vs Production PostgreSQL:** Concurrency, uniqueness, and fencing proofs executed against multi-thread SQLite WAL temp databases (`BEGIN IMMEDIATE` + `row_version` + partial unique indexes + triggers). Production PostgreSQL migrations (`FOR UPDATE SKIP LOCKED`, `SERIALIZABLE` / row-locked settlement checks, canonical backend FK verification `DEP-01`) remain scheduled for **Phase 5C**.
- **External Canonical Interfaces:** Canonical backend extraction is underway externally (`DEP-01..DEP-13`). Zero missing canonical backend interfaces were invented; all unavailable production adapters fail closed (`503`/`401`/`403`) under `create_production_support_router`.
- **Gate Compliance:** `Phase 4A`, `Phase 4C`, and deferred `Phase 4B` remain unstarted; `shopify/` remains bit-for-bit identical (`155/155` hashes, `364/364` passing tests).
- **Recommendation:** **ACCEPT Phase 3ABC Final Engineering Hardening.** Authorize transition to **Phase 4A** only when ready.

---

## 5. Package Contents (`Customer_Support_Phase_3ABC_HARDENING_Review.zip`)

- `REVIEW_REPORT.md` — Consolidated hardening acceptance report
- `HARDENING_SOURCE.txt` — Complete line-numbered source code for all added and modified `.py` files
- `PHASE_3ABC_HARDENING_DIFF.txt` — Unified diffs vs `PRE_PHASE3_HARDENING` (`20261216T074340Z`)
- `TEST_EXECUTION_EVIDENCE.txt` — Executed pytest (`72/72` support, `364/364` Shopify) & Pyrefly (`0` errors) outputs
- `SCENARIO_TEST_MATRIX.csv` — Defect-to-assertion verification matrix (`DEF-3A-01..04`, `DEF-3B-01..02`, `DEF-3C-01..03`)
- `OPENAPI_IMPLEMENTED.json` — Assembled `111`-operation (`91`-path) FastAPI OpenAPI spec
- `SQLITE_SCHEMA_ACTUAL.sql` — Clean temporary SQLite schema DDL (`40` tables, `22` triggers, `59` custom indexes)
- `MANIFESTS/` — `PRE_PHASE3_HARDENING_MANIFEST.json` & `FINAL_PHASE3ABC_HARDENING_MANIFEST.json`
