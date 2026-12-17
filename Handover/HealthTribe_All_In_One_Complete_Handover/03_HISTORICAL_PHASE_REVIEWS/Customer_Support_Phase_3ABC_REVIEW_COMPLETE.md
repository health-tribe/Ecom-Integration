# Customer Support Module — Phase 2C Corrections & Phases 3A + 3B + 3C Engineering Acceptance Review

**Generated:** 2026-12-16T07:36:49Z  
**Workspace:** `/Users/nirmalapanchole/health-tribe-integrations`  
**Scope Completed:** Phase 2C Hardening (`DEF-2C-01..08` + Multi-Gen SLA Replay) + Phase 3A (Resolution, Maker-Checker & Financial Recovery) + Phase 3B (Evidence Storage, Quarantine & Pre-Ticket Staging) + Phase 3C (Notifications, Retries & Zero-PII Deep Links) + Combined Cross-Module E2E (`13` scenarios).

---

## 1. Verified Runtime & Static Analysis Metrics

| Metric | Observed Value | Evidence Source |
|---|---|---|
| Python Runtime | `3.9.6` (`./shopify/.venv/bin/python`) | `sys.version` |
| Customer Support Allowlisted Tests | **`66 / 66` passed across `21` modules** | `run_support_regression.py` |
| Shopify Connector Allowlisted Tests | **`364 / 364` passed across `27` modules** | `shopify/run_regression.py` |
| Shopify File Integrity vs `PRE_PHASE3_BATCH` | **`155 / 155` exact SHA-256 matches** (`0` modified) | `PRE_PHASE3_BATCH_MANIFEST.json` |
| Static Analysis (`pyrefly check customer_support`) | **`0 errors`** (`1` pre-existing warning in `sqlite_reference.py:244`) | Pyrefly `1.5.3` |
| Assembled HTTP Endpoints (`/api/v1/support`) | **`110` HTTP operations across `90` paths** | `OPENAPI_IMPLEMENTED.json` |
| Isolated SQLite Reference Schema | **`40` tables, `22` triggers, `54` indexes** | `SQLITE_SCHEMA_ACTUAL.sql` |
| Added / Modified Support Files vs `PRE_PHASE3_BATCH` | **`30` added, `32` modified, `0` deleted** | `PHASE_3ABC_SOURCE_DIFF.txt` |

---

## 2. Stage-by-Stage Delivery & Hardening Summary

### Stage 1: Phase 2C Targeted Corrections (`DEF-2C-01`..`DEF-2C-08` + Multi-Gen Replay) — `54/54` Gate Passed
- **Transactional Lease Fencing (`DEF-2C-01`):** Added `assert_lease_fence_tx` inside `BEGIN IMMEDIATE` in `sqlite_reference.py`, `sqlite_phase1b.py`, `sqlite_phase2b.py`, and `sqlite_phase2c.py`, rejecting stale-worker ticket, message, entity-link, assignment, partner-case, relationship, SLA, inbox, and automation-run writes.
- **Independent Outbox Consumption & Anti-Starvation (`DEF-2C-02`/`03`):** Added `event_outbox_consumers` with indexed consumer-due queries (`list_due_outbox_for_consumer`) and failure backoff (`record_outbox_consumer_failure`) so `SLA_RECOVERY` and `NOTIFICATION_DISPATCHER` advance independently without starving unrelated rows.
- **Business-Effect Idempotency & Ordering (`DEF-2C-04`/`08`):** Added `automation_effect_ledger` keyed deterministically per `(event, rule_version, action_index, target_entity)` and serialized `event_entity_cursors` across partners/providers.
- **Canonical Scope, Kill Switch & Executed Actions (`DEF-2C-05`/`06`/`07`):** Added producer event-type allowlists, envelope-vs-payload partner consistency, canonical ownership verification prior to mutations, mid-run kill-switch re-evaluation protecting `P0` safety & SLA recovery, honest `INTENT_RECORDED` vs `EXECUTED` status distinction, and full execution of `ASSIGN_QUEUE`, `START_PARTNER_CASE`, `LINK_SHARED_INCIDENT`, `PROPOSE_ACTION`, and `ENQUEUE_NOTIFICATION`.
- **Multi-Gen SLA Replay:** Strict generation-start comparisons ensure delayed historical `MESSAGE_POSTED`/`RESOLVED` events never close or alter a reopened newer generation's SLA clocks.

### Stage 2: Phase 3A — Resolution, Maker-Checker & Financial Recovery (`+12` -> `96` endpoints, `36` tables) — `58/58` Gate Passed
- Implemented channel-agnostic enums (`FinancialAuthority`, `IntegrationMode`, `InventoryOwner`, `FulfilmentResponsibility`), `SupportApprovalBridge`/`FailClosedSupportApprovalBridge`, `resolution_policies` + `resolution_actions` + append-only `action_approvals` (`BEGIN IMMEDIATE` partial unique mutex `uq_active_financial_action_scope` + cumulative minor-unit refund cap & line quantity checks).
- Built `CommandGateway` (`HT_PAYMENTS` -> `PaymentFinancialBridge`; `HT_WALLET` -> `RewardsWalletBridge`; `CANCEL`/`RETURN`/`REPLACEMENT`/`PROVIDER_REFUND_MIRROR` -> `CommerceActionBridge`; `SETTLEMENT_LEDGER` -> `record_partner_recovery_intent`), strictly blocking provider mirrors from executing independent customer monetary refunds.
- Built `ResolutionService` enforcing immutable policy versions, maker-checker separation (`reviewer_id != proposed_by`), exact `payload_hash` + live `context_snapshot_hash` drift invalidation, two-phase `DISPATCHING` persistence before external bridge calls, blocking blind retry on `DISPATCHING`/`SUBMITTED`/`UNCERTAIN` (`409`), read-only reconciliation (including recovery after external success + local persistence failure), partner settlement decoupling, closure guards (blocking unconfirmed financial actions & unresolved P0 safety holds), Group 8 (`10` routes) + customer `/dispute` & `/cancel-request` (`2` routes).

### Stage 3: Phase 3B — Evidence Storage, Quarantine & Pre-Ticket Staging (`+8` -> `104` endpoints, `38` tables) — `61/61` Gate Passed
- Implemented `ticket_attachments` & session-bound pre-ticket `staged_attachments`, `LocalSandboxEvidenceStorageProvider` (sandbox root containment, path-traversal prevention, SHA-256 verification, magic-byte MIME header validation against spoofing, EICAR malware signature check), and `EvidenceService`.
- Enforced `SEC-03` quarantine blocking signed downloads (`409` for authorized users; `403`/`404` before disclosing existence/scan state to unauthorized readers), trusted scanner callback RBAC (`/internal/attachments/{id}/scan-result`), `SEC-04` `CLINICAL_RESTRICTED` isolation (`CUSTOMER` + `COMPLIANCE_OFFICER` / `SUPER_ADMIN` only) with immutable download audit, `COMPLIANCE_OFFICER` legal hold blocking deletion & orphan cleanup, `F06` staged upload promotion across `create_ticket` with `session_epoch` enforcement, and evidence-less `P0` Food Safety ticket intake.

### Stage 4: Phase 3C — Notifications, Retries & Deep Links (`+6` -> `110` endpoints, `40` tables) — `64/64` Gate Passed
- Implemented `notification_templates` (validated non-executable placeholders), `notification_deliveries` (tokenized `recipient_ref`, zero PII/clinical/internal-note scrubbing, `dedupe_key UNIQUE`), `NotificationTemplateService`, and `NotificationDispatcher` consuming `event_outbox` via independent `NOTIFICATION_DISPATCHER` cursor alongside `SLA_RECOVERY`.
- Enforced `INTERNAL_ONLY` message suppression, exponential backoff retries, permanent/exhausted `DEAD_LETTER` isolation (never rolling back committed ticket or refund state), Group 13 `/admin/notifications/deliveries` + replay preserving `dedupe_key`, `InMemoryNotificationDeliveryProvider`, HMAC zero-PII deep links with canonical ownership/expiry/tamper verification (`M06`), and full wiring into `AutomationAndRecoveryWorker`.

---

## 3. Financial State Transition & Failure Injection Evidence (Observed in Executed Tests)
1. **Concurrent Partial Refunds (`M03`):** Two independent WAL threads race `350.00 + 350.00` on a `500.00` captured order -> `BEGIN IMMEDIATE` sum check allows exactly 1 winner (`OK`) and blocks the second (`BLOCKED` / `PolicyViolationError`).
2. **External Refund Success + Local Persistence Crash (`M07`):** `claim_action_dispatch` persists `DISPATCHING`/`PENDING`; `PaymentFinancialBridge.execute_customer_refund` commits externally (`execute_call_count=1`); injected local DB exception aborts finalization; blind `execute_action` retry is rejected (`409`); `reconcile_action` queries read-only `reconcile_refund` and finalizes `SUCCEEDED` / `CUSTOMER_REFUNDED` with `execute_call_count == 1`.
3. **Gateway Timeout (`M10`):** Downstream returns `UNCERTAIN` -> stored `UNCERTAIN` + `RECONCILE_REQUIRED` -> blind retry rejected (`409`) -> `reconcile_action` converges to `SUCCEEDED` without duplicate refund.
4. **Partner Rejection Decoupled from Customer Refund:** Setting `partner_recovery_state = 'DISPUTED'` leaves `financial_state = 'CUSTOMER_REFUNDED'` untouched.
5. **Dispatch vs Cancel Race:** `CANCEL` on a `Uniware`-profile `DISPATCHED` line fails cleanly with `ALREADY_DISPATCHED` while sibling `HEALTH_TRIBE` `INTERNAL_WMS` line cancels cleanly.

---

## 4. Remaining Dependencies, Deferrals & Acceptance Recommendation
- **Remaining Canonical Production Dependencies (`DEP-01`..`DEP-13`):** Canonical PG FKs (`DEP-01`), auth/order/payment/rewards/diagnostics/device prod adapters (`DEP-02..06`), private S3 + ClamAV webhook (`DEP-07`), messaging provider + KMS deep-link secret (`DEP-08`), commercial & SLA policies (`DEC-02/03`), and Web Admin/Flutter repos (`DEP-12/13`).
- **Explicitly Deferred Scope:** Phase `4A` (Knowledge Base, CSAT feedback, Reports/Dashboards), Phase `4C` (Deterministic EN/HI/Hinglish Conversational Support), deferred post-release Phase `4B` (Advanced AI), Phase `5A`/`5B` UI, and Phase `5C` PostgreSQL cutover (`SELECT ... FOR UPDATE SKIP LOCKED` & canonical FK verification).
- **Acceptance Recommendation:** **ACCEPT Phase 2C Corrections + Phases 3A, 3B & 3C.** All `66/66` Customer Support allowlisted tests, `364/364` Shopify regression tests (`155/155` SHA-256 unchanged), and `0`-error Pyrefly checks pass on Python `3.9.6`.
