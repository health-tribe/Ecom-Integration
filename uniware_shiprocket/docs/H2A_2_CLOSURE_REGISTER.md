# Health Tribe Unified Commerce — H2A.2 Final Backend Acceptance & Closure Register

**Worktree:** `/Users/nirmalapanchole/health-tribe-h2a-backend`
**Branch:** `review/h2a-unified-commerce-backend`
**H2A.2 Head Commit:** `175ed22491ce0b111be7f8823ed84acdcd8f366f` (prior H2A.2 commit: `dfb534c`, H2A.1 commit: `4b1f63938f64488f1c1ede2de3db4f23c8161757`, H2A commit: `38af5d455c9bf22f00bf675e033f2dff0567eb23`)
**Protected Canonical RC4.1 Baseline:** `5ab2b1927b811e09fba83ae7669d445ffc242688` (Admin: `fbbffd0a53db60695bc1d663074471847f42c3e4`, App: `13ff06d8de12b28cbc9eb1488eb3dc43adcb7733` — all canonical repos untouched)
**Observed RC4.2 Consolidation Tag:** `14130ab696d3ddb96108d947c452e7e2c2bae64d` (`rc/rc4.2-release-consolidation-20261219` — untouched)
**Cumulative Additive Patch (vs RC4.1 `5ab2b192`):** `docs/H2A_2_BACKEND_ADDITIVE.patch` (`29` files changed, `16342 insertions(+)`, `18 deletions(-)` — `git apply --check` passed on detached `5ab2b192`)
**RC4.2 Companion Delta Migration:** `migrations/rc4_2/20261219_11_unified_oms_h2a_closures.sql` (+ `_down.sql`)
**Decision Gate:** **H2A.2 READY FOR INDEPENDENT ACCEPTANCE REVIEW** — await explicit approval before canonical merge (H2B), staging/production migrations, feature-flag enablement, live provider UAT, or H3 Admin / H4 Flutter implementation.

---

## 1. H2A.1-R01 .. H2A.1-R07 Closure Register (RED -> GREEN & Real Canonical Transactions)

All 7 findings were independently reproduced RED (`7 failed in 0.75s`, `test_evidence/h2a_2_red_repro.log`) against untouched H2A.1 commit `4b1f63938f64488f1c1ede2de3db4f23c8161757`, fixed in `175ed22491ce0b111be7f8823ed84acdcd8f366f`, and verified GREEN (`test_evidence/h2a_2_green_closure.log` `23/23` and `test_evidence/h2a_2_canonical_pg17_flags_on.log` `85/85`).

| Finding ID | Root Cause & Implemented Remediation | Red Evidence | Green Evidence | Status |
| :--- | :--- | :--- | :--- | :--- |
| **H2A.1-R01** | Added immutable `request_fingerprint` (`SHA-256` of checkout, user, pincode, aggregated `(seller_id, sku_id, quantity)`) + `allocation_plan_json` on `commerce_integration_inventory_reservations`, SQL trigger immutability, repeated-SKU aggregation (`agg_qty`), deterministic conflict (`COMMERCE_ALLOCATION_CONFLICT`) when retry request/pincode/quantity/plan diverges, expired/released replay rejection (`COMMERCE_RESERVATION_EXPIRED`), and package identity/`plan_hash`/`quantity` conflict verification (`COMMERCE_PACKAGE_COLLISION`). | `h2a_2_red_repro.log` (`test_h2a1_r01` failed) | `test_h2a1_r01_reservation_fingerprint_aggregation_and_conflicts` (`PASSED`, exact identical retries idempotent, qty/pincode/expiry/duplicate-SKU verified) | **CLOSED LOCALLY** |
| **H2A.1-R02** | Eliminated silent `NULL -> unrestricted` fallback on `commerce_integration_warehouse_routes`. Added explicit `serviceability_mode` (`UNCONFIGURED` \| `ALLOWLIST` \| `UNRESTRICTED_VERIFIED` \| `PROVIDER_VERIFIED`), `serviceable_pincodes`, `serviceability_verified_at`, `serviceability_source` with SQL CHECK constraints; updated `WarehouseMappingBody` (`commerce_integrations/admin_contracts.py`), `PgUnifiedAdminRepository.upsert_warehouse_mapping` (active OMS/logistics connection check + `expected_generation` CAS + audit trail), and updated `IX-CI05-04`. | `h2a_2_red_repro.log` (`test_h2a1_r02` failed) | `test_h2a1_r02_serviceability_contracts_and_admin_cas` (`PASSED`, `UNCONFIGURED` rejected `COMMERCE_SERVICEABILITY_UNCONFIGURED`, malformed PIN/stale CAS rejected, verified secondary fallback) | **CLOSED LOCALLY** |
| **H2A.1-R03** | Persisted `unified_channel_plan_json` on `commerce_checkouts` (`create_checkout` -> `reserve_unified_pools_for_checkout_in_cur`) for every physical + digital SKU line and froze `fulfilment_channel` on reservations (`INTEGRATION_MANAGED`, `LEGACY_SHOPIFY`, `LEGACY_LOCAL`). Finalization strictly obeys the frozen channel and persisted plan, rejects disabled/reconfigured route or suspended OMS/logistics connections with `COMMERCE_ALLOCATION_REPLAN_REQUIRED`, and refuses absent-connection fallback to `LEGACY_LOCAL` for new unconfigured sellers (preserving pre-unified canonical direct-SQL test compatibility). | `h2a_2_red_repro.log` (`test_h2a1_r03` failed) | `test_h2a1_r03_channel_freeze_no_blind_legacy_fallback_and_replan_exception` (`PASSED`, both `EXTERNAL_ERP` and `LOCAL`+`PARTNER` unconfigured checkouts fail closed; disabled route raises replan conflict) | **CLOSED LOCALLY** |
| **H2A.1-R04** | Made `record_durable_late_payment_exception` commit on an isolated independent PostgreSQL connection inside `except CommerceConflict` across `finalize_checkout`, `process_razorpay_webhook`, and `verify_and_finalize_checkout_payment` (surviving main transaction rollback), expanded `_is_inventory_exhaustion_or_expiry_conflict`, relaxed `reservation_id` nullable with `conflict_code` + partial unique indexes `uq_ci_late_pay_res` & `uq_ci_late_pay_chk_ref`, preventing double capture, wallet debit, refund, or orphaned shipment. | `h2a_2_red_repro.log` (`test_h2a1_r04` failed) | `test_h2a1_r04_durable_late_payment_exception_across_finalize_rollback` (`PASSED`, repeated Razorpay webhooks & `verify_and_finalize` produce 1 durable committed exception, 0 orders, 0 double wallet/refund debits) | **CLOSED LOCALLY** |
| **H2A.1-R05** | Classified SKU `product_type` (`PHYSICAL`, `DIGITAL`, `BUNDLE`, unknown) BEFORE mandatory shipping address checks in `repositories/commerce_checkout.py` and `services/commerce_unified_checkout.py`. Pure `DIGITAL` wellness service checkouts freeze `mode="DIGITAL_ONLY"` with `delivery_address_id=None`, mixed physical+digital checkouts allocate/ship ONLY physical SKUs, and direct `BUNDLE` / unknown product types fail explicitly (`COMMERCE_BUNDLE_NOT_SUPPORTED` / `422`). | `h2a_2_red_repro.log` (`test_h2a1_r05` failed) | `test_h2a1_r05_digital_only_mixed_and_bundle_preservation` (`PASSED`) | **CLOSED LOCALLY** |
| **H2A.1-R06** | Completed genuine row-level persistence & isolation across all manual workflows in `PgManualReportRepository`: added `commerce_integration_manual_order_acks` & `commerce_integration_manual_portal_evidence`, generated sanitized export CSV artifacts (`ORDER_REPORT_EXPORT` via `commerce_seller_listings`, `EXTERNAL_INVENTORY_EXPORT`), rejected external `INVENTORY_SNAPSHOT_IMPORT` overwrites on `INTERNAL`-authoritative pools, enforced `SAVEPOINT` isolation on SQL constraint errors, and quarantined duplicate within-batch keys without false `APPLIED` status. | `h2a_2_red_repro.log` (`test_h2a1_r06` failed) | `test_h2a1_r06_manual_workflows_export_ack_portal_and_savepoint_isolation` (`PASSED`) | **CLOSED LOCALLY** |
| **H2A.1-R07** | Unified transaction lock acquisition order across `finalize_checkout`, `cancel_checkout`, and the REAL scheduled worker method `PgInternalInventoryRepository.expire_overdue_reservations_and_escalate()` via `CommerceUnifiedWorker.sweep_expired_reservations()` (`pg_advisory_xact_lock('chk_lifecycle:' || checkout_id)` -> `commerce_checkouts FOR UPDATE` -> `reservations FOR UPDATE` -> `internal_inventory FOR UPDATE`), eliminating AB/BA deadlocks. Verified 2-thread race (exactly 0 vs 1 winner, conserved `on_hand` & `reserved_qty`, durable late-payment exception on loser) plus in-flight unified reservation protection when flags turn OFF. | `h2a_2_red_repro.log` (`test_h2a1_r07` failed) | `test_h2a1_r07_real_finalize_vs_real_worker_expiry_race` & `test_h2a1_r07_inflight_reservation_protected_when_flags_off` (`PASSED`) | **CLOSED LOCALLY** |

---

## 2. All 10 Manual Operational Workflows Implementation Matrix

| # | Workflow Type | Classification & Actual Backend Effect | Repository & DB Tables | Human / Pending Scope |
| :--- | :--- | :--- | :--- | :--- |
| 1 | `ORDER_REPORT_EXPORT` | **Actual Export Generation + Audit** (`export_artifact_key`, `export_artifact_sha256`, CSV formula neutralization, privacy-minimized order data joined with `commerce_seller_listings`) | `PgManualReportRepository` -> `commerce_integration_report_batches` | Download artifact wired to Ops endpoint |
| 2 | `PARTNER_PORTAL_UPLOAD` | **Immutable Evidence Recording** (requires valid applied seller `EXPORT` batch; links `portal_submission_ref` + SHA-256) | `PgManualReportRepository` -> `commerce_integration_manual_portal_evidence` | Human browser upload to external portal |
| 3 | `ORDER_ACK_IMPORT` | **Canonical Data Import** (`SAVEPOINT`-isolated insert enforcing seller/facility ownership, unique `sub_order_id` & `partner_order_ref`, monotone timestamps) | `PgManualReportRepository` -> `commerce_integration_manual_order_acks` | Live seller CSV samples in UAT |
| 4 | `EXTERNAL_INVENTORY_EXPORT` | **Actual Export Generation + Audit** (generates ATP/quarantine snapshot CSV artifact + SHA-256 for owned seller/facility) | `PgManualReportRepository` -> `commerce_integration_report_batches` | Ops UI trigger in H3 |
| 5 | `INVENTORY_SNAPSHOT_IMPORT` | **Approval & Commit (Maker-Checker)** (rejects `INTERNAL`-authoritative pools, monotone observation timestamp guard, preserves `reserved_qty`) | `PgManualReportRepository` -> `commerce_integration_internal_inventory` | H3 maker/checker UI wiring |
| 6 | `AWB_SHIPMENT_IMPORT` | **Canonical Data Import** (atomic seller/facility package AWB & courier binding -> `LABEL_READY` when label artifact ready) | `PgManualReportRepository` -> `commerce_integration_packages` | Partner CSV samples in UAT |
| 7 | `SHIPPING_DELIVERY_STATUS_IMPORT` | **Approval & Commit (Maker-Checker)** (reconciles tracking state transitions via `reconcile_shiprocket_tracking()` within `SAVEPOINT`) | `PgManualReportRepository` -> `commerce_integration_packages`, `commerce_integration_lifecycle_events` | H3 review queue UI |
| 8 | `CANCEL_NDR_RTO_RETURN_IMPORT` | **Approval & Commit (Maker-Checker)** (records immutable evidence + strict trigger FSM `PENDING_REVIEW -> APPROVED -> RESOLVED` / `REJECTED`; zero direct wallet/refund payout) | `PgManualReportRepository` -> `commerce_integration_manual_after_sales_evidence` | Separate Support/Finance refund action |
| 9 | `BILLING_SETTLEMENT_IMPORT` | **Approval & Commit (Maker-Checker)** (integer-paise arithmetic check; inserts `commerce_integration_manual_settlement_records` with `payout_triggered=false`; zero payout) | `PgManualReportRepository` -> `commerce_integration_manual_settlement_records` | Separate Finance settlement disburse |
| 10 | `PRODUCT_INVENTORY_MAINTAIN` | **Interactive Stock & Batch Maintenance** (non-CSV API/repository maintenance: expiry, quarantine, recall, authority generation CAS, lot transfer) | `PgInternalInventoryRepository` -> `commerce_integration_internal_inventory`, `commerce_integration_inventory_batches` | H3 Admin inventory panel (`CI*` / `INV-SCREEN`) |

---

## 3. Executed Test & Verification Matrix (Post-Final Edit)

| Suite | Environment & Configuration | Executed Result | Evidence Log | Notes / Explicit Exclusions |
| :--- | :--- | :--- | :--- | :--- |
| **H2A.2 RED Baseline Reproduction** | Disposable PG 17.11 (`55433`) on H2A.1 `4b1f639` | **7 failed in 0.75s** | `test_evidence/h2a_2_red_repro.log` | Proves all 7 findings failed prior to H2A.2 fixes |
| **H2A + H2A.1 + H2A.2 PG17 Suite** | Disposable PG 17.11 (`55433`), `175ed22`, `LOCAL_STORAGE_ENABLED=1` | **23 passed, 0 failed, 0 skipped** | `test_evidence/h2a_2_green_closure.log` | Covers R01–R07, real 2-thread finalize vs worker expiry race, Razorpay late capture, manual workflows |
| **Canonical PG17 Combined Suite (Flags ON)** | PG 17.11 (`55433`), all 5 unified flags `= 1` | **85 passed, 0 failed, 0 skipped** | `test_evidence/h2a_2_canonical_pg17_flags_on.log` | M4, After-Sales, Dispatch, Phase 1A–1G, RC3, RC4, Club, UCGE Wallet/Rewards + 23 H2A tests |
| **Canonical PG17 Baseline Parity (Flags OFF)** | PG 17.11 (`55433`), all 5 unified flags `= 0` | **62 passed, 0 failed, 0 skipped** | `test_evidence/h2a_2_canonical_pg17_flags_off.log` | Zero canonical regressions when unified flags OFF |
| **Uniware + Shiprocket Standalone Suite** | Python `3.12.16` | **132 passed, 0 failed, 0 skipped** | `test_evidence/h2a_2_uniware_shiprocket_132.log` | Offline mocks & synthetic pinned transport (NOT live UAT) |
| **Shopify Allowlist Regression (`run_regression.py`)** | Python `3.9.6` (`shopify/.venv`) | **364 passed, 0 failed, 0 skipped** | `test_evidence/h2a_2_shopify_regression.log` | Untouched baseline preserved |
| **Customer Support Allowlist (`run_support_regression.py`)** | Python `3.9.6` (`shopify/.venv`) | **200 passed, 0 failed, 0 skipped** | `test_evidence/h2a_2_customer_support_regression.log` | Note: 1 test asserts `sys.version_info[:2] == (3, 9)` cleanly |
| **PG17 Lifecycle (`20261219_08` on RC4.1)** | `UP -> repeat-UP -> clean DOWN -> parity -> RE-UP -> guarded DOWN` | **PASS (46 `commerce_integration_*` tables, 100% parity, guarded DOWN blocked)** | `test_evidence/h2a_2_pg17_lifecycle.log` | Clean disposable cluster stopped after test |
| **PG17 RC4.2 Delta Migration (`14130ab` + `20261219_11`)** | Isolated PG17 DB with RC4.2 slots `_08, _09, _10` + delta `_11` | **PASS (UP/repeat-UP/DOWN/RE-UP, 0 column/function diffs vs `_08`, guarded DOWN blocked)** | `test_evidence/h2a_2_rc42_delta_mig.log` | Clean temporary DB verified |

---

## 4. RC4.2 (`14130ab`) Compatibility & Unresolved Baseline Report

1. **Migration Slot Occupation:** RC4.2 consolidation tag `14130ab696d3ddb96108d947c452e7e2c2bae64d` ALREADY landed base H1 `20261219_08_unified_oms_logistics.sql`, plus `20261219_09_story_reactions_closure.sql` and `20261219_10_moderation_v5_core.sql`.
2. **Exact Conflict Inventory (`5ab2b192..14130ab` vs `5ab2b192..175ed22`):** ONLY `migrations/sql/20261219_08_unified_oms_logistics.sql` and `_down.sql` overlap (`docs/H2A_2_WORKTREE_INVENTORY.txt`). Zero application code overlaps (`commerce_integrations/*`, `routers/commerce_unified_ops.py`, `services/commerce_unified_checkout.py`, `workers/commerce_unified_worker.py` have zero conflicts).
3. **Upgrade Resolution:** Prepared and PG17-verified companion delta migration `migrations/rc4_2/20261219_11_unified_oms_h2a_closures.sql` (+ `_down.sql`), achieving 100% schema & PL/pgSQL trigger function parity on top of RC4.2 `_08.._10`.
4. **Original Failing Baseline Recheck (`test_evidence/h2a_2_rc42_club_and_shopify_recheck.log`):**
   - `tests/test_club_p0_gates.py` / Club guide state: `services/club_payment_service.py` was NOT modified between `5ab2b192` and `14130ab` — `klik_wheel_discovery` missing guide fallback remains a pre-existing RC4.1/RC4.2 baseline defect (`H2A-R09`).
   - `tests/test_commerce_integration_host_http.py`: Untouched canonical `routers/commerce_shopify.py` passes `oauth_callback_path=` to `shopify/connector/api_trail.py::TrailMiddleware.__init__()`, raising `TypeError` identically on RC4.1 and RC4.2.
   - `tests/test_commerce_integration_m1.py..m3.py`: Require database literally named `healthtribe_test` per canonical `conftest.py` safety guard.
   - Per project boundaries, untouched canonical `services/club_payment_service.py` and `routers/commerce_shopify.py` were NOT modified; owners must resolve before RC4.2 release sign-off.

---

## 5. Contracts, Traceability & FigJam Synchronization

- **Mounted Operations:** **28 unique `(method, path)` HTTP operations** across **27 unique paths** behind default-OFF feature flags (`HT_UNIWARE_ENABLED=0`, `HT_SHIPROCKET_WRITES_ENABLED=0`, `HT_SHIPROCKET_COD_ENABLED=0`, `HT_COMMERCE_OPS_ENABLED=0`, `HT_UNIFIED_WORKERS_ENABLED=0`), plus **239** existing canonical host commerce routes with flags OFF (`docs/H2A_2_OPENAPI.json`, `docs/CANONICAL_ROUTE_REGISTRY.json`, `docs/H2A_ROUTE_DTO_REPO_DB_TRACEABILITY.json`).
- **Interaction Register (`docs/H2_IX_BINDING_REGISTER.json` & `.csv`):** Version `2026-12-19-H2A.2`, preserving all **177** `IX-*` IDs (`navigation_only=67`, `read=53`, `write=57`, `async_event=0`), **36** screen groups, **29** contract families, and **172** `IQ-*` specs (updated `IX-CI05-04` with `serviceability_mode`, `serviceable_pincodes`, `serviceability_source`, and `expected_generation` CAS).
- **FigJam Sync Manifest:** `docs/H2A_2_FIGJAM_SYNC_MANIFEST.json` mapped to Master FigJam `https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=87-114` (`41-114`, `64-114`, `71-244`, `71-398`, `72-114`).

---

## 6. Independent Verification Instructions

1. Verify cumulative additive patch vs RC4.1 `5ab2b192`:
   `git -C /Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/backend archive 5ab2b1927b811e09fba83ae7669d445ffc242688 | ...` and `git apply --check uniware_shiprocket/docs/H2A_2_BACKEND_ADDITIVE.patch`.
2. Verify disposable PG 17.11 lifecycle (`_08`) and RC4.2 delta (`_11`) using `/Users/nirmalapanchole/.gemini/antigravity/brain/6485b7e1-82b9-4177-9987-b7334438143c/scratch/pg17_h2a_runner.py`.
3. Execute Flags-OFF (`62/62`), Combined Flags-ON (`85/85`), H2A suite (`23/23`), Uniware/Shiprocket (`132/132`), Shopify (`364/364`), and Customer Support (`200/200`) per Section 3 evidence logs.
4. Verify package integrity via `shasum -a 256 -c HealthTribe_Uniware_Shiprocket_H2A_2_Final_Backend_Acceptance_Handover.zip.sha256` and `docs/SHA256SUMS.txt`.
