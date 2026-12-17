# MAC FINAL REGRESSION REPORT — CONSOLIDATED VERIFICATION

**Date:** 2026-12-17  
**Mac Consolidation Workspace:** `/Users/nirmalapanchole/health-tribe-integrations`  
**Actual Admin Host Workspace:** `/Users/nirmalapanchole/health-tribe-admin-host` (`integrate/customer-support-admin-host`)  
**Pre-Edit Safe State Snapshot:** `backups/pre_combined_host_admin_20261217/`

---

## 1. Interactive QA State Integrity (SHA-256 Verified Before & After All Runs)

Verified zero mutation against `backups/pre_combined_host_admin_20261217/interactive_qa_sha256.txt`:

| File | Verified SHA-256 (`Pre-Edit == Post-Final-Run`) |
|---|---|
| `Health-Tribe-App-device-qa/qa_server/qa_commerce_state.json` | `8cac814d88232e5cf13f5b4adb09afb3be637380d7964293b52a19164eae7439` |
| `Health-Tribe-App-device-qa/qa_server/qa_health_state.json` | `96a60513d17aa645e983630893c41c62829f6bf73e35406d1d6070e943e28625` |
| `Health-Tribe-App-device-qa/qa_server/qa_device_uat.db` | `82e8f090cdd28d963ea34e2588a0966e032b3f689268e85537c387d6eeac33da` |
| `Health-Tribe-App-device-qa/qa_server/qa_forme_demo.json` | `1400509a02181e394693ea67b009c46594eac8cc4f6fed71372d0c92b7377c4f` |

---

## 2. Post-Final-Edit Automated Regression & Build Results

| Suite / Verification Command | Observed Result | Scope & Conditions |
|---|---|---|
| **Actual `learn-hub` Admin Host Tests & Build** (`cd ~/health-tribe-admin-host && npm test && npm run build`) | **11 test files, 77/77 passed**; Vite build succeeded (`9.49s`, PWA 167 entries) | Covers baseline `learn-hub` (73) + `src/test/support-admin-host.test.tsx` (4 tests for RBAC, single-flight `401` refresh, logout guard, `/support-admin/finance`). `0` TS errors in integrated/modified files (`25` pre-existing `tsc` errors in `11` unrelated untouched `learn-hub` files). |
| **Actual Host E2E Verification (`qa_tools/run_actual_host_e2e.py` + `qa_tools/run_actual_host_browser_e2e.mjs`)** | **Scenarios A–F PASS** (Chromium `8/8` checks + live HTTP + Flutter `10/10` E2E; `pageErrors: []`, `refreshPostCount: 1`) | Executed against built `learn-hub` preview (`http://127.0.0.1:4175`) + isolated temp QA backend (`http://127.0.0.1:8791`). Evidence in `Handover/HealthTribe_Actual_Host_E2E_Evidence/` (`9` PNGs + JSON reports). |
| **Web Admin Plugin Standalone Package (`web_admin_customer_support`)** (`npm run typecheck && npm test && npm run build`) | **`9/9` passed** (`tsc --noEmit` 0 errors; Vite build `693ms`) | Verifies `SupportAdminClient` single-flight `401` refresh, `IDENTITY_CHANGED` cancellation, `downloadExportBlob`, and `CustomerSupportAdminPlugin`. |
| **Python Combined Backend + Hardening + Shopify** (`./shopify/.venv/bin/pytest -q customer_support/tests qa_tools/tests/test_hardening_boundaries.py shopify/test_final_hardening.py shopify/test_final_stage.py shopify/test_phase4.py`) | **245/245 passed** (`44.73s`) | `199` customer_support + `6` hardening boundaries + `40` shopify (`2026-10` contract & guards). |
| **Care Intelligence Package** (`cd healthtribe_care_intelligence && flutter test`) | **62/62 passed** | Synthetic multilingual/OCR/barcode suite (`safety_fn: 0`). |
| **Engagement Engine Package** (`cd healthtribe_engagement && flutter test`) | **80/80 passed** | Suppression, recovery, cap enforcement, cold start & crash recovery. |
| **Unified Hardened E2E Acceptance (`qa_tools/run_unified_e2e_acceptance.py`)** | **28 passed, 2 `PENDING_FOUNDER_UAT`, 0 failed** (`isolation_verified=True`) | Covers live HTTP, standalone Web Admin Playwright, Shopify HMAC, and Flutter suites on isolated temp DBs. |
| **Flutter Static Analysis** (`flutter analyze` on all modified host files) | **0 issues** (`No issues found!`, `2.9s`) | Executed after `order_screens.dart`, `commerce_models.dart`, `run_challenge_page.dart`, `api_care_repository.dart`, `support_navigation.dart`, and test updates. |
| **Flutter Host Suite — Batch 1 (11 files)** | **111/111 passed** | Includes `customer_support_host_integration_test.dart` (0/1/multi-order picker + multi-partner line + general Run vs qualified Challenge), `customer_support_care_test`, `customer_support_care_ml_integration_test`, `discover_product_journey_test`, `commerce_flow_test`, `phase7_security_lifecycle_test`, `wallet_conversion_test`, `stage3c_management_test`, and `engagement_integration/*`. |
| **Flutter Host Suite — Batch 2 (10 files)** | **57/57 passed** | Includes `shared_support_engagement_reconciliation_test`, `contact_support_page_test`, `prd044`..`prd048`, `ucge_dynamic_challenge_test`, `run_challenge_test`, `tribe_rewards_test`. |
| **Flutter Host Suite — Batch 3 (4 Discover files)** | **30/30 passed** | `discover_trending_highlights_test`, `dynamic_discovery_test`, `phase5_dynamic_discovery_test`, `discover_product_visual_capture_test`. |
| **Flutter Host Live HTTP Discovery — Batch 4** | **2/2 passed** | Against `http://127.0.0.1:8765` (`FORME` SKU check + offline check). |
| **Flutter Local Support Reference E2E (`customer_support_local_backend_e2e_test.dart`)** | **10/10 passed** (`CARE-E2E-01..10`) | Executed inside `run_actual_host_e2e.py` against isolated local QA backend (`http://127.0.0.1:8791`). |
| **Real Integrated iOS Dev Build (`flutter build ios --debug --no-codesign`)** | **Succeeded (`77.9s` Xcode build -> `build/ios/iphoneos/Runner.app`)** | Built from `Health-Tribe-App-integration/` (`com.healthtribe.app`, `--dart-define=FLAVOR=dev`, `API_BASE_URL=http://172.20.10.2:8765`, `ENABLE_CARE_INTELLIGENCE=true`, `ENABLE_DISCOVER_PRODUCTS=true`, `ENABLE_DISCOVER_TRENDING_POSTS=true`, `QA_CATALOG_MODE=live_local_backend`). |

---

## 3. Pre-Existing Issues Preserved Untouched (Not Regression-Masked)

1. **`~/health-tribe-admin-host` (`local_testing` baseline):** `npx tsc --noEmit` reports `25` pre-existing type errors across `11` unrelated untouched `learn-hub` files; `0` errors in any newly added or modified `/support-admin/*` integration files, and `vite build` + `vitest run` (`77/77`) pass cleanly.
2. **`Health-Tribe-App-integration/test/discover_challenges_cache_test.dart`:** Pre-existing `Pending timers` failure in `DiscoverPage renders Shimmer skeleton cards during cold load` (`FakeAsync` vs `CommerceController.initialize`).
3. **`Health-Tribe-App-integration/test/challenges_integration_regression_test.dart`:** Pre-existing challenge test bug preserved untouched (`E2E-28`).
4. **Canonical Staging Runtime & Physical Hardware:** Canonical `htt-flutter` (`local-testing` `07817b3f`) has `0` `/api/v1/support/*` routes mounted yet (`PENDING_CANONICAL_BACKEND`), and `UAT-DEVICE-01` / `UAT-DEVICE-02` stay `PENDING_FOUNDER_UAT`.
