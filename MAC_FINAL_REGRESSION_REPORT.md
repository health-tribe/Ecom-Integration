# MAC FINAL REGRESSION REPORT — SECURITY, SAFETY & QA CLOSURE

**Date:** 2026-12-17  
**Workspace:** `/Users/nirmalapanchole/health-tribe-integrations`  
**Actual Admin Host:** `/Users/nirmalapanchole/health-tribe-admin-host` (`integrate/customer-support-admin-host`)  
**Pre-Edit Safe State Snapshot:** `backups/pre_combined_host_admin_20261217/`

---

## 1. Interactive QA State Integrity (SHA-256 Verified Post-Final-Run)

| File | Verified SHA-256 (`Pre-Edit == Post-Closure-Run`) |
|---|---|
| `Health-Tribe-App-device-qa/qa_server/qa_commerce_state.json` | `8cac814d88232e5cf13f5b4adb09afb3be637380d7964293b52a19164eae7439` |
| `Health-Tribe-App-device-qa/qa_server/qa_health_state.json` | `96a60513d17aa645e983630893c41c62829f6bf73e35406d1d6070e943e28625` |
| `Health-Tribe-App-device-qa/qa_server/qa_device_uat.db` | `82e8f090cdd28d963ea34e2588a0966e032b3f689268e85537c387d6eeac33da` |
| `Health-Tribe-App-device-qa/qa_server/qa_forme_demo.json` | `1400509a02181e394693ea67b009c46594eac8cc4f6fed71372d0c92b7377c4f` |

---

## 2. Post-Final-Edit Verification Matrix

| Suite / Command Scope | Observed Result | Verified Coverage |
|---|---|---|
| **Python Combined Backend + Hardening + Interactive QA Auth/E2E + Shopify** (`./shopify/.venv/bin/pytest -q customer_support/tests qa_tools/tests/test_hardening_boundaries.py qa_tools/tests/test_interactive_qa_auth_and_journeys.py shopify/test_final_hardening.py shopify/test_final_stage.py shopify/test_phase4.py`) | **247/247 passed** (`50.30s`) | `200` `customer_support` (incl. `test_safety_priority_consistency_and_non_urgent_separation`), `6` hardening boundaries, `1` interactive `:8765`+`:4175` QA auth/rotation/logout/journeys, `40` `shopify` |
| **Actual `learn-hub` Admin Host (`cd ~/health-tribe-admin-host && npm test && npm run build`)** | **11 test files, 78/78 passed**; Vite build succeeded (`8.74s`, PWA 167 entries) | Covers host session isolation (`authGeneration` vs `tokenGeneration`), `downloadBlob`/`stream` cancellation, origin allowlist, cross-tab storage wipe, React `<SupportAdmin />` account switch, and 73 baseline tests |
| **Support Admin Plugin (`cd web_admin_customer_support && npm run typecheck && npm test && npm run build`)** | **10/10 passed** (`tsc` 0 errors, Vite build `1.30s`) | Covers held-adapter isolation, delayed `401` credential reuse, non-idempotent mutation retry block, export download cancel, and React adapter swap |
| **Actual Host E2E (`./shopify/.venv/bin/python qa_tools/run_actual_host_e2e.py`)** | **Scenarios A–F PASS** (Chromium `8/8` checks + live HTTP + Flutter `10/10` E2E; `pageErrors: []`, `refreshPostCount: 1`) | Re-verified after safety P0 fix (`actual_03_ops_dashboard_after_refresh.png`: `P0 Safety Escalations: 1`, `P0 / P1: 1`, ticket `HT-CA778EDB` `Priority: P0`) |
| **Unified Hardened Acceptance (`qa_tools/run_unified_e2e_acceptance.py`)** | **28 passed, 2 `PENDING_FOUNDER_UAT`, 0 failed** (`isolation_verified=True`) | Full commerce/Shopify HMAC/support/Playwright/ML/engagement/suppression acceptance |
| **Care Intelligence & Engagement (`flutter test`)** | **62/62 passed** & **80/80 passed** | Synthetic ML/OCR/barcode (`safety_fn: 0`) + engagement engine/suppression |
| **Flutter Static Analysis** (`flutter analyze` on updated navigation, run page, host tests) | **0 issues** (`2.7s`) | `support_navigation.dart`, `run_challenge_page.dart`, `customer_support_host_integration_test.dart` |
| **Flutter Host Batch 1 (11 files)** | **111/111 passed** | All 17 contracts, OrderHistory picker, General/Challenge/Multi-Run session picker (`openFromRunningSessionSelection`), commerce, security, wallet, engagement |
| **Flutter Host Batch 2 (10 files)** | **57/57 passed** | Reconciliation, ContactSupport, `prd044`–`prd048`, UCGE (`1G=1000S`), RunChallenge, TribeRewards |
| **Flutter Host Batch 3 (4 Discover files)** | **30/30 passed** | `discover_trending_highlights`, `dynamic_discovery`, `phase5_dynamic_discovery`, `discover_product_visual_capture` |
| **Flutter Host Live HTTP Discover (Batch 4)** | **2/2 passed** | Live `:8765` catalog & offline isolation |
| **Flutter Local Support Reference E2E (`customer_support_local_backend_e2e_test.dart`)** | **10/10 passed** (`CARE-E2E-01..10`) | Executed inside `run_actual_host_e2e.py` |
| **Signed iOS Dev Build (`flutter build ios --debug` + `codesign -dv`)** | **Succeeded (`32.0s` Xcode build -> signed `Runner.app`)** | Team `U3DL6N6NNL`, Identity `Apple Development: Nirmala Panchole (95NB52V7GK)`, Bundle `com.healthtribe.app`, LAN `172.20.10.2:8765` (`dev` flavor). *Not installed over founder's existing device app.* |

---

## 3. Pre-Existing Issues Remediation Register (Preserved Untouched)

| Repository | Item | Nature & Owner |
|---|---|---|
| `~/health-tribe-admin-host` | `25` TypeScript errors (`npx tsc --noEmit`) across `11` unrelated untouched `learn-hub` files | Pre-existing baseline (`local_testing` `3b9c131`); zero errors in Support integration files; tracked for `learn-hub` maintainers |
| `~/health-tribe-integrations` | `Health-Tribe-App-integration/test/discover_challenges_cache_test.dart` (`DiscoverPage renders Shimmer skeleton cards during cold load`) | Pre-existing `Pending timers` in `CommerceController.initialize` under `FakeAsync`; tracked for Discovery/Challenge maintainers |
| `~/health-tribe-integrations` | `Health-Tribe-App-integration/test/challenges_integration_regression_test.dart` | Pre-existing documented challenge test bug (`E2E-28`); tracked for Challenge maintainers |
| `~/health-tribe-middleware-reference` | `MW-01..MW-10` canonical backend gaps & `4` legacy disconnected `learn-hub` calls | Owned by Windows Backend Agent & `learn-hub` core maintainers (`WINDOWS_BACKEND_INTEGRATION_HANDOVER.md`) |
