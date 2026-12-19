# Health Tribe Unified Commerce — H2A.1 Corrective Closure Register

**Worktree:** `/Users/nirmalapanchole/health-tribe-h2a-backend`
**Branch:** `review/h2a-unified-commerce-backend`
**H2A.1 Commit:** `4b1f63938f64488f1c1ede2de3db4f23c8161757`
**Prior H2A Commit:** `38af5d455c9bf22f00bf675e033f2dff0567eb23`
**Protected Canonical RC4.1 Baseline:** `5ab2b1927b811e09fba83ae7669d445ffc242688` (Admin: `fbbffd0a`, App: `13ff06d8` — all canonical repos untouched)
**Cumulative Additive Patch:** `docs/H2A_1_BACKEND_ADDITIVE.patch` (`28` files changed vs `5ab2b192`, `14606 insertions(+)`, `0 deletions`)
**Decision Gate:** **H2A.1 READY FOR INDEPENDENT REVIEW** — await explicit approval before canonical merge, production/staging DB migrations, feature-flag enablement, live provider UAT, or H3 Admin / H4 Flutter implementation.

---

## 1. H2A-R01 .. H2A-R09 Closure Summary (RED -> GREEN)

| Finding ID | Scope & Remediation | Red Evidence | Green Evidence | Status |
| :--- | :--- | :--- | :--- | :--- |
| **H2A-R01** | Explicit channel classification (`INTEGRATION_MANAGED`, `LEGACY_SHOPIFY`, `LEGACY_LOCAL`), strict `PHYSICAL`/`DIGITAL`/`BUNDLE`/unknown `product_type` handling (unknown rejected `422`, direct `BUNDLE` item rejected `COMMERCE_BUNDLE_NOT_SUPPORTED`), `DIGITAL` wellness services excluded from inventory pools & shipment packages. | `test_evidence/h2a_1_red_repro.log` (`test_r01_r02_r03` failed) | `test_evidence/h2a_1_green_closure.log` (`test_r01_r02_r03... PASSED`) | **CLOSED LOCALLY** |
| **H2A-R02** | Fail-closed integration-managed physical allocation, delivery pincode format & route serviceability checks (`serviceable_pincodes` JSONB on `commerce_integration_warehouse_routes`, `COMMERCE_PINCODE_UNSERVICEABLE`), primary -> secondary ATP fallback (`w.priority DESC, inv.facility_id ASC FOR UPDATE`), external authority 24h freshness enforcement, and capability `orders_enabled` check. | `test_evidence/h2a_1_red_repro.log` | `test_evidence/h2a_1_green_closure.log` (`test_r01_r02_r03`, `test_r02_unserviceable_pincode... PASSED`) | **CLOSED LOCALLY** |
| **H2A-R03** | Persisted checkout allocation plan (`facility_route_generation`, `oms_connection_id`, `logistics_connection_id`, `delivery_pincode`, `allocation_plan_json` guarded immutable after reservation) and finalization strictly against the persisted reservation facility without re-selecting a post-checkout changed warehouse. | `test_evidence/h2a_1_red_repro.log` | `test_evidence/h2a_1_green_closure.log` (`test_r01_r02_r03... PASSED`) | **CLOSED LOCALLY** |
| **H2A-R04** | Idempotent reservation (`reserved_qty` incremented ONLY when `INSERT ... ON CONFLICT DO NOTHING RETURNING id` inserts), distinction between active/committed/expired/released/missing reservations (`COMMERCE_ALLOCATION_MISSING` / `COMMERCE_RESERVATION_EXPIRED`), durable `commerce_integration_late_payment_exceptions` escalation, and transaction serialization via `pg_advisory_xact_lock(hashtext('chk_lifecycle:' || checkout_id))`. | `test_evidence/h2a_1_red_repro.log` (`test_r04_r05` failed) | `test_evidence/h2a_1_green_closure.log` (`test_r04_r05`, `test_r02...race PASSED`) | **CLOSED LOCALLY** |
| **H2A-R05** | Collision-free package code generation (`PKG-{order_id_hex12}-{sha256_order_seller_facility12}` + `plan_hash` over order/seller/facility/route_generation/items) and explicit `COMMERCE_PACKAGE_COLLISION` rejection if an unexpected order_id owns that code. | `test_evidence/h2a_1_red_repro.log` | `test_evidence/h2a_1_green_closure.log` (`test_r04_r05... PASSED`) | **CLOSED LOCALLY** |
| **H2A-R06** | Removed client-supplied `valid_rows`/`failed_rows` counters (`ManualBatchApproveBody` rejects extra fields via `extra="forbid"`), validated CSV template headers & UTF-8 bounds before storage, stored private CSV BEFORE DB commit (with object cleanup rollback on DB failure), verified SHA-256 bytes prior to apply, executed idempotent `SAVEPOINT` row-level effects + quarantine (`row_errors_json`), blocked `APPLIED` when `valid_rows <= 0` (SQL CHECK + trigger + repository sets `FAILED`), zero payout/wallet/refund side effects. | `test_evidence/h2a_1_red_repro.log` (`test_r06` failed) | `test_evidence/h2a_1_green_closure.log` (`test_r06_manual_report...`, `test_r06_client_counter... PASSED`) | **CLOSED LOCALLY** |
| **H2A-R07** | Enforced `HT_UNIFIED_WORKERS_ENABLED` at CLI/scheduler (`run_unified_worker_cycle`, `run_unified_worker_loop`) AND every individual worker method (`drain_logistics_webhooks`, `drain_uniware_inbox`, `reconcile_uncertain_operations`, `sweep_expired_reservations`), added durable lease claim (`SKIP LOCKED` + `attempt_count` + `lease_owner`/`lease_until`), expired-lease reclaim, exponential backoff retries, `DEAD_LETTER` after `MAX_ATTEMPTS = 5`, per-package `pg_advisory_xact_lock` + `FOR UPDATE` serialization, persisted `requires_support_review` & `requires_finance_review` flags, and lookup-only `UNCERTAIN` reconciliation (`replayed_mutations = 0`). Canonical runtime scheduling follows `workers/official_challenge_lifecycle_worker.py` (`python -m workers.commerce_unified_worker`). | `test_evidence/h2a_1_red_repro.log` (`test_r07` failed) | `test_evidence/h2a_1_green_closure.log` (`test_r07_worker_flag...`, `test_r07_expired_lease... PASSED`) | **CLOSED LOCALLY** |
| **H2A-R08** | Repaired all 9 semantic IX mismatches (`IX-CI09-05`, `IX-CI10-04`, `IX-CI11-06`, `IX-CM06-01`, `IX-CM09-03`, `IX-PR-CART-03`, `IX-PR-RETURN-04`, `IX-MAN-SCREEN-08`, `IX-SUPPORT-SCREEN-03`) in `H2_IX_BINDING_REGISTER.json`/`.csv`, recomputed classification totals honestly (`navigation_only=67`, `read=53`, `write=57`, `async_event=0`; `177` IX, `36` groups, `29` families), removed duplicate `POST /api/v1/commerce-ops/partners/{partner_id}/pickup-approvals` registration from `admin_router`, and exported live `docs/H2A_1_OPENAPI.json` (`28` unique ops on `27` paths), `docs/CANONICAL_ROUTE_REGISTRY.json`, `docs/H2A_ROUTE_DTO_REPO_DB_TRACEABILITY.json`, and `docs/H2A_1_FIGJAM_SYNC_MANIFEST.json`. | `test_evidence/h2a_1_red_repro.log` (`test_r08` failed on 9 IX bindings & duplicate route) | `test_evidence/h2a_1_green_closure.log` (`test_r08... PASSED`), OpenAPI zero duplicate ops | **CLOSED LOCALLY** |
| **H2A-R09** | Empirically reproduced `klik_wheel_discovery` (`StopIteration`) on untouched canonical RC4.1 baseline `5ab2b192` against identical PG17 cluster (`12 passed, 1 failed`). Confirmed root cause is a pre-existing RC4.1 bug in `services/club_payment_service.py:2735-2746` where `get_user_guide_state()` reads `(snap.get("payload_json") or {}).get("guides") or []` without falling back to `public.club_feature_discovery_guides WHERE status = 'ACTIVE'` when `payload_json` omits `'guides'` (unlike `services/club_config_service.py:324-331`). Kept `services/club_payment_service.py` unmodified per non-regression boundaries; separately reported for canonical RC4.1 remediation. Note: running `tests/test_commerce_integration_host_http.py` also hit a pre-existing mismatch in untouched canonical `routers/commerce_shopify.py` passing `oauth_callback_path=` to `shopify/connector/api_trail.py::TrailMiddleware`. | `test_evidence/h2a_1_rc41_club_repro.log` (`1 failed, 12 passed` on untouched `5ab2b192`) | Verified H2A introduced zero regression; documented separately | **DIAGNOSED (PRE-EXISTING RC4.1 DEFECT — UNTOUCHED)** |

---

## 2. Manual Operational Workflows Coverage (10 Workflows)

1. `ORDER_REPORT_EXPORT` (`EXPORT`): Validated & audited in `PgManualReportRepository`.
2. `PARTNER_PORTAL_UPLOAD` (`PORTAL_EVIDENCE`): Validated against applied seller `EXPORT` batch & SHA-256 evidence digest in `PgManualReportRepository` (actual browser upload to external partner portal remains human-operated).
3. `ORDER_ACK_IMPORT` (`IMPORT`): Validates seller-owned sub-orders & acknowledgement timestamps in `PgManualReportRepository`.
4. `EXTERNAL_INVENTORY_EXPORT` (`EXPORT`): Validates seller/facility SKU export balances in `PgManualReportRepository`.
5. `INVENTORY_SNAPSHOT_IMPORT` (`IMPORT`, maker-checker): Monotone timestamp update on `commerce_integration_internal_inventory` (never clobbering `reserved_qty`).
6. `AWB_SHIPMENT_IMPORT` (`IMPORT`): Atomic AWB & courier binding (`LABEL_READY`) on seller/facility-owned packages in `commerce_integration_packages`.
7. `SHIPPING_DELIVERY_STATUS_IMPORT` (`IMPORT`, maker-checker): Reconciles via `reconcile_shiprocket_tracking()` and advances owned packages monotonically.
8. `CANCEL_NDR_RTO_RETURN_IMPORT` (`IMPORT`, maker-checker): Inserts validated after-sales evidence into `commerce_integration_manual_after_sales_evidence`.
9. `BILLING_SETTLEMENT_IMPORT` (`IMPORT`, maker-checker): Arithmetic & non-negative integer paise validation; inserts `commerce_integration_manual_settlement_records` with `payout_triggered = false` (no payout/wallet/refund mutation).
10. `PRODUCT_INVENTORY_MAINTAIN`: Interactive internal SKU pool & batch maintenance in `PgInternalInventoryRepository` (not CSV batch; never calls live external APIs).

---

## 3. Executed Test & Verification Matrix (Post-Final Edit)

| Suite | Environment & Flags | Result | Evidence Log | Notes / Skips |
| :--- | :--- | :--- | :--- | :--- |
| H2A.1 RED -> GREEN + H2A Canonical PG17 (`test_h2a1_corrective_closures_red_green.py` + `test_h2a_unified_commerce.py`) | Disposable PG17 `55433`, flags toggled per test (`default=0`) | **14 passed, 0 failed, 0 skipped** | `test_evidence/h2a_1_green_closure.log` | Includes concurrency races, pincode rejection, SHA-256 tamper, lease reclaim, DLQ, CAS & RBAC |
| Standalone Uniware + Shiprocket Suite | Python `3.12.16` | **132 passed, 0 failed, 0 skipped** | `test_evidence/h2a_1_uniware_shiprocket_132.log` | Offline mocks/synthetic transports; NOT live UAT |
| Shopify Allowlist Suite (`shopify/run_regression.py`) | Python `3.9.6` (`shopify/.venv`) | **364 passed, 0 failed, 0 skipped** | `test_evidence/h2a_1_shopify_regression.log` | Allowlisted offline regression baseline |
| Customer Support Allowlist Suite (`customer_support/run_support_regression.py`) | Python `3.9.6` (`shopify/.venv`) | **200 passed, 0 failed, 0 skipped** | `test_evidence/h2a_1_customer_support_regression.log` | Allowlisted offline regression baseline |
| Canonical Commerce, M4, After-Sales, Order-Dispatch, Phase 1A-1G, RC3, RC4, Club & UCGE Wallet/Rewards (Flags OFF) | Disposable PG17 `55433`, `APP_ENV=local LOCAL_STORAGE_ENABLED=1 HT_RUN_M4_PG_TESTS=1`, 5 unified flags `0` | **62 passed, 0 failed, 0 skipped** | `test_evidence/h2a_1_canonical_pg17_flags_off.log` | Separate note: `m1..m3` schema/repo files skip unless DB named `healthtribe` + sibling path; `host_http` hits pre-existing `TrailMiddleware(oauth_callback_path=)` signature mismatch on untouched RC4.1 `routers/commerce_shopify.py` |
| Combined Canonical + H2A/H2A.1 PG17 Suite (All 5 Unified Flags ON) | Disposable PG17 `55433`, `HT_UNIWARE_ENABLED=1 HT_SHIPROCKET_WRITES_ENABLED=1 HT_SHIPROCKET_COD_ENABLED=1 HT_COMMERCE_OPS_ENABLED=1 HT_UNIFIED_WORKERS_ENABLED=1` | **76 passed, 0 failed, 0 skipped** | `test_evidence/h2a_1_canonical_pg17_flags_on.log` | Zero regressions across existing commerce, Club, wallet & rewards |
| Disposable PG17 Migration Lifecycle (`20261219_08_unified_oms_logistics.sql` & `_down.sql`) | PG `17.11` `UP -> repeat-UP -> clean DOWN -> baseline parity -> RE-UP -> guarded DOWN` | **PASS (100% baseline parity across 17 core tables; guarded DOWN refused live data)** | `test_evidence/h2a_1_pg17_lifecycle.log` | Cluster cleanly stopped after verification |
| Untouched RC4.1 Club Baseline Repro (`test_club_p0_payments_commerce_governance_adversarial.py`) | Disposable PG17 `55433`, untouched `5ab2b192` | **12 passed, 1 failed (`H2A-R09`)** | `test_evidence/h2a_1_rc41_club_repro.log` | Proves `klik_wheel_discovery` is a pre-existing RC4.1 bug |

---

## 4. Security & Data Integrity Audit Summary
- **Ownership & Tenant Isolation:** Enforced at route (`build_unified_admin_principal_dependency` + `_authorize`), service/repository (`seller_id`, `facility_id`, `connection_id`), and SQL composite FK / trigger levels.
- **RBAC, Maker-Checker & CAS:** Creator cannot approve maker-checker batches (`SQL CHECK + trigger + repository`), `expected_generation`/`expected_version` enforced on route updates, pickup approvals (`provider_pickup_dispatched=False`), capabilities, exception resolutions, and policy approvals.
- **Private Documents & CSVs:** Stored via `integrations/storage.py` private buckets (`commerce-labels`, `commerce-reports`) with mandatory SHA-256 verification and `Cache-Control: no-store`; storage rollback cleans orphan objects if DB fails.
- **Integer Paise & Snapshot Immutability:** All prices/settlements stored and validated as non-negative integer paise; commercial policy snapshots frozen per order item at checkout finalization.

---

## 5. Pending Prerequisites (Blocked Until Explicit User Approval)
1. **Canonical RC4.1 Fixes (Separate Decision):** Patch `services/club_payment_service.py::get_user_guide_state()` fallback for `guides is None` (`H2A-R09`) and reconcile `TrailMiddleware` `oauth_callback_path` arg on `routers/commerce_shopify.py` / `shopify/connector/api_trail.py`.
2. **H1/H2 Canonical Merge & DB Migration:** Merge `review/h2a-unified-commerce-backend` after independent sign-off; confirm next migration slot at merge time (`20261219_08` currently free after RC4.1 `20261219_07`).
3. **H3 Admin & H4 Flutter Implementation:** Wire Admin `CI01–CI15` and Flutter `CM01–CM09` screens to the 28 mounted flag-gated APIs and corrected 177-IX bindings.
4. **AWS & Live Provider UAT:** Provision `PRIVATE_S3_BUCKET`, ECS/EventBridge schedule for `workers.commerce_unified_worker`, KMS/Secrets Manager credentials, and execute sandbox/UAT verification with Uniware, Shiprocket & Razorpay before flipping any of the 5 default-OFF feature flags.

---

## 6. Independent Verification Instructions
1. Inspect additive patch: `git -C /Users/nirmalapanchole/health-tribe-h2a-backend apply --check /Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/docs/H2A_1_BACKEND_ADDITIVE.patch` on a clean worktree of `5ab2b1927b811e09fba83ae7669d445ffc242688`.
2. Run PG17 lifecycle check (`pg17_h2a_runner.py verify-lifecycle`) and bootstrap (`pg17_h2a_runner.py bootstrap`).
3. Execute `pytest -v tests/test_h2a1_corrective_closures_red_green.py tests/test_h2a_unified_commerce.py` on disposable PG17 (`14/14`), followed by canonical OFF (`62/62`), combined ON (`76/76`), Uniware/Shiprocket (`132/132`), Shopify (`364/364`), and Customer Support (`200/200`).
4. Verify SHA-256 manifests (`shasum -a 256 -c SHA256SUMS.txt` and ZIP `.sha256`).
