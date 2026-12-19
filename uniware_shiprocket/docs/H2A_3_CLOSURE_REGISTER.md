# Health Tribe Unified Commerce — H2A.3 Closure Register

- **Date:** 2026-12-19
- **H2A.3 Backend Worktree:** `/Users/nirmalapanchole/health-tribe-h2a-backend` (`review/h2a-unified-commerce-backend` @ `67b670b3570a13df8e63f61417c9c235b6127562`)
- **Prior H2A.2 Commit:** `175ed22491ce0b111be7f8823ed84acdcd8f366f`
- **Protected RC4.1 Base:** `5ab2b1927b811e09fba83ae7669d445ffc242688` (untouched)
- **RC4.2 Consolidation Base:** `14130ab696d3ddb96108d947c452e7e2c2bae64d` (untouched)
- **RC4.3 Consolidation Bases:** Backend `fb1f9d764cb8e7bc8b7c0e9ea81f8cf4f2ec2c9a`, Admin `fbbffd0a53db60695bc1d663074471847f42c3e4`, App `0b39b7ac3f38e91e435e157a41bbb75c364fdceb` (all untouched)

---

## 1. H2A.3 RED → GREEN Finding Closures (`H2A.3-R01` .. `H2A.3-R05`)

| Finding | Test ID | Exact Shipped Test Function | RED Log | GREEN Closure & Fix Summary |
| :--- | :--- | :--- | :--- | :--- |
| **H2A.3-R01** | `T-H2A.3-R01` | `tests/test_h2a3_red_green.py::test_h2a3_r01_provider_verified_serviceability_fails_closed_and_server_provenance` | `test_evidence/h2a_3_red_repro.log` (`FAILED`) | Split `UNRESTRICTED_VERIFIED` vs `PROVIDER_VERIFIED` in `_is_pincode_serviceable()`, `WarehouseMappingBody`, `PgUnifiedAdminRepository.upsert_warehouse_mapping`, `chk_ci_wh_serviceability_allowlist`, and `chk_ci_wh_serviceability_provider_conn`. `PROVIDER_VERIFIED` requires non-empty `serviceable_pincodes`, active `logistics_connection_id`, server-stamped `serviceability_verified_at` (future timestamps rejected), and valid OMS/logistics capabilities. Synced `IX-CI05-04`. |
| **H2A.3-R02** | `T-H2A.3-R02` | `tests/test_h2a3_red_green.py::test_h2a3_r02_elapsed_reservation_expiry_rejects_replay_and_races_safely` | `test_evidence/h2a_3_red_repro.log` (`FAILED`) | Added DB-clock elapsed check `(r.expires_at <= now()) AS is_expired` under `pg_advisory_xact_lock('chk_lifecycle:' \|\| checkout_id)` and `commerce_checkouts FOR UPDATE` in `reserve_unified_pools_for_checkout_in_cur()`, rejecting expired un-swept `RESERVED` rows with `COMMERCE_RESERVATION_EXPIRED` while preserving valid idempotent replays. |
| **H2A.3-R03** | `T-H2A.3-R03` | `tests/test_h2a3_red_green.py::test_h2a3_r03_frozen_oms_logistics_connection_replacement_and_drift_rejected` | `test_evidence/h2a_3_red_repro.log` (`FAILED`) | `finalize_unified_order_allocations_in_cur()` validates frozen `oms_connection_id` and `logistics_connection_id` against current active `commerce_integration_warehouse_routes` & connections/capabilities, rejecting connection replacement or allocation-critical drift (`serviceability_mode`, `pickup_pincode`, unserviceable `delivery_pincode`) with `COMMERCE_ALLOCATION_REPLAN_REQUIRED` while permitting priority-only changes and preserving `late_payment_exceptions` evidence. |
| **H2A.3-R04** | `T-H2A.3-R04` | `tests/test_h2a3_red_green.py::test_h2a3_r04_digital_mixed_fingerprint_and_flags_off_no_legacy_fallback` | `test_evidence/h2a_3_red_repro.log` (`FAILED`) | `_build_request_fingerprint()` includes normalized quantities across BOTH `PHYSICAL` and `DIGITAL` lines; `reserve_unified_pools_for_checkout_in_cur()` validates persisted `unified_channel_plan_json` before overwriting (rejecting digital qty changes and mode transitions with `COMMERCE_RESERVATION_CONFLICT`); `FLAG_OFF_LEGACY` refuses silent `INTEGRATION_MANAGED -> LEGACY_LOCAL` fallback without explicit local approval. Fixed `record_durable_late_payment_exception()` else-branch to only write `commerce_integration_late_payment_exceptions` on `INTEGRATION_MANAGED` or unified `COMMERCE_*` conflicts so legacy Club/Commerce teardown never hits FK blocks. |
| **H2A.3-R05** | `T-H2A.3-R05` | RC4.2 Baseline Investigation + `_11` Delta PG17 Lifecycle + Clean Cleanup | `test_evidence/h2a_3_rc42_baseline_investigation.log` | Audited untouched RC4.2 `14130ab` (`7 failed, 9 passed` in unseeded PG17): verified `klik_wheel_discovery` missing guide fallback & `TrailMiddleware(oauth_callback_path=)` are pre-existing baseline issues outside our diff (not relabelled PASS). Validated `migrations/rc4_2/20261219_11_unified_oms_h2a_closures.sql` (+ `_down.sql`) on PG17 (`UP -> repeat-UP -> clean DOWN -> RE-UP -> 100% parity -> guarded DOWN -> dropdb` exit 0 in `test_evidence/h2a_3_rc42_delta_mig.log`), exported `docs/H2B_RC4_2_BACKEND_CANDIDATE.patch`, and consolidated H2B onto RC4.3 `fb1f9d7` with companion slot `20261219_12_unified_oms_h2a3_closures.sql`. |

---

## 2. Verification Matrix (Post-Final Edits — Reported Exact)

| Suite / Scope | Command / Evidence File | Passed | Failed / Error | Skipped / Notes |
| :--- | :--- | :---: | :---: | :--- |
| **H2A..H2A.3 Combined PG17 (`67b670b`)** | `pytest -q tests/test_h2a*.py` -> `test_evidence/h2a_3_green_closure.log` | **27** | **0** | `0` skipped; disposable PG17 (`_08`) dropped cleanly (`CLEANUP_EC=0`). |
| **H2B RC4.3 Consolidated Flags-OFF** | `test_evidence/h2b_rc43_flags_off.log` | **62** | **0** | `0` skipped across canonical Commerce M4, After-Sales, Dispatch, Phase 1A–1G, RC3, RC4, Club, UCGE on PG17. |
| **H2B RC4.3 Consolidated Flags-ON** | `test_evidence/h2b_rc43_flags_on.log` (`6abd8de`) | **104** | **0** | `0` skipped; includes `test_rc4_3_commerce_c01_c16_e2e.py` (2), `test_club_p0_payments_commerce_governance_adversarial.py` (13), and `test_h2a*` (27). |
| **H2B+H3+H4 Cross-Workstream E2E** | `pytest -v tests/test_h2b_rc_integrated_e2e.py` -> `test_evidence/h2b_rc_integrated_e2e.log` | **2** | **0** | `0` skipped; Flags-OFF host/worker gate + full Flags-ON Admin -> PG17 -> Flutter Checkout -> Razorpay -> Package -> Private PDF -> Manual CSV -> Return. |
| **Uniware & Shiprocket Standalone** | `commerce_integrations/tests` -> `test_evidence/h2a_3_uniware_shiprocket_132.log` | **132** | **0** | `0` skipped (offline/synthetic transport mocks; live UAT pending). |
| **Shopify Regression Allowlist** | `shopify/run_regression.py` -> `test_evidence/h2a_3_shopify_regression.log` | **364** | **0** | `0` skipped. |
| **Customer Support Allowlist** | `customer_support/run_support_regression.py` -> `test_evidence/h2a_3_customer_support_regression.log` | **200** | **0** | `0` skipped. |
| **H3 Web Admin (`1955dcd`)** | `npx tsc --noEmit && npx vitest run && npm run build` -> `test_evidence/h3_admin_vitest_and_build.log` | **120** | **0** | `20` Vitest files + TypeScript + Vite PWA production build; uses mocked `fetch` against `H2A_2_OPENAPI.json` contracts (`VITE_COMMERCE_OPS_UI_ENABLED` defaults OFF). |
| **H4 Flutter App (`2570ab2`)** | `flutter analyze && flutter test --dart-define=FLAVOR=dev` -> `test_evidence/h4_flutter_analyze_and_test.log` | **70** | **0** | Zero analyze issues; mocked `CommerceRequest` HTTP layer matching canonical & H2B schemas. |
| **PG17 `_12` RC4.3 Lifecycle & Cleanup** | `pg17_h2b_rc43_runner.py verify-lifecycle` -> `test_evidence/h2b_rc43_pg17_lifecycle.log` | **PASS** | **0** | `UP -> repeat-UP -> clean DOWN -> 100% parity -> RE-UP -> guarded DOWN refused on PROVIDER_VERIFIED & manual_order_acks`. |
| **Clean-Base `git apply --check`** | `docs/H2A_3_H2B_WORKTREE_INVENTORY.txt` | **5/5** | **0** | All 5 patches (`H2A_3_BACKEND_ADDITIVE`, `H2B_RC4_2_BACKEND_CANDIDATE`, `H2B_RC4_3_BACKEND_CANDIDATE`, `H3_ADMIN_RC_ADDITIVE`, `H4_FLUTTER_RC_ADDITIVE`) apply cleanly on detached base commits. |

### Pre-Existing Untouched Canonical Findings (Reported Transparently)
- `routers/commerce_shopify.py` in untouched canonical RC4.1 (`5ab2b19`), RC4.2 (`14130ab`), and RC4.3 (`fb1f9d7`) passes `oauth_callback_path=` to `TrailMiddleware.__init__()`, causing `test_02` and `test_03` in `tests/test_commerce_integration_host_http.py` to fail until upstream Shopify host wiring removes/accepts that parameter.
- `tests/test_rc4_3_agent_a_gap_closure.py::test_gap3_4_6_notifications_directional_consent_and_concurrent_reactions` requires Supabase `ap_notifications` RPC/table extensions beyond minimal disposable test stubs.
- `tests/test_commerce_integration_m1..m3` enforce strict `healthtribe_test` DB-name guards by design.
