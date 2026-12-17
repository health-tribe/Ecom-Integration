# STAGE 1 PHYSICAL DEVICE & LOCAL QA CLOSURE
## FINAL REGRESSION REPORT

All tests below were executed **after the final commit (`4e3db94`)** on **`canonical_repositories/app` (`integrate/healthtribe-unified-stage1`)** and **`canonical_repositories/admin` (`integrate/healthtribe-admin-stage1` @ `6e75ea3`)**, using isolated temporary databases/Hive/SharedPreferences stores.

---

## 1. Post-Final-Commit Test Verification (`4e3db94` / `6e75ea3`)

| Suite / Tool | Repository & Scope | Result | Evidence |
|---|---|---|---|
| **Flutter Static Analysis (`lib/`)** | `canonical_repositories/app` (`flutter analyze lib/`) | **0 issues** (`3.3s`) | `evidence/tests/flutter_analyze.log` |
| **Stage 1 Closure Flutter Suites (10 files)** | `notification_session_security_stage1` (11), `widget_repair_stage1` (3), `phase7_security_lifecycle`, `phase4_readiness_splash`, `challenge_widget_service`, `running_stage1a_final_hardening` (10 incl. Run/Trek/Ping), `klik_stage1b_closure_verification`, `klik_stage1b_review_findings`, `customer_support_care`, `customer_support_host_integration` | **80 / 80 passed** (`12s`) | `evidence/tests/flutter_closure_suites.log` |
| **Python Support + Unified QA Suites** | `./shopify/.venv/bin/python -m pytest -q customer_support/tests qa_tools/` (includes `test_unified_qa_extensions.py`) | **208 / 208 passed** (`55.97s`) | `evidence/tests/python_qa_all.log` |
| **Care Intelligence Package** *(verified cleanly in Stage 1 consolidation)* | `packages/healthtribe_care_intelligence` (`flutter test`, unchanged since `39b7f98`) | **62 / 62 passed** | Verified unchanged |
| **Engagement Engine Package** *(verified cleanly in Stage 1 consolidation)* | `packages/healthtribe_engagement` (`flutter test`, unchanged since `39b7f98`) | **80 / 80 passed** | Verified unchanged |
| **Canonical Web Admin Host** | `canonical_repositories/admin` (`6e75ea3`, unchanged during device closure) | **78 / 78 passed** (11 files), `0` TS errors, `vite build` clean | `integrate/healthtribe-admin-stage1` live on `:4175` |
| **Standalone Support Admin Plugin** | `web_admin_customer_support` (`npm test`, unchanged) | **10 / 10 passed** | Synchronized |
| **Signed AOT Profile iOS Build** | `flutter build ios --profile --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8765 --dart-define=ENABLE_DISCOVER_PRODUCTS=true` | **Built (`51.8s`, 228.7 MB) + `CODESIGN_PROFILE_STRICT_OK`** | Installed & launched on `Admin’s iPhone` |

---

## 2. Pre-Existing Baseline Items Kept Unmasked (Unrelated to Stage 1 Closure)
- `test/onboarding_unification_test.dart`: `KlikInsightPage renders Nutrition card directly...` has a pre-existing failure (`Found 2 widgets with text "kcal"` expecting 1) because both Nutrition and Fitness cards display `"kcal"`.
- `test/running_group2_group3_ui_test.dart`: 6/7 functional UI tests pass; 1 preview golden diff (`goldens/step3b1/*`, `0.78%–1.83%` macOS Skia diff).
- `test/running_meal_widget_w2_test.dart`: 8/8 logic pass; 1 `DESIGN_PREVIEW_ONLY` macOS pixel diff (`0.94%–3.29%`).
- Previously catalogued upstream pre-existing failures: `running_step3b3_3b5_test.dart`, `bottomnavigation_test.dart`, `challenges_integration_regression_test.dart`, `discover_challenges_cache_test.dart`.

---

## 3. Baseline File Integrity & Device Live Health State
- **Untouched throughout automated tests & closure:**
  - `qa_commerce_state.json`: `8cac814d88232e5cf13f5b4adb09afb3be637380d7964293b52a19164eae7439`
  - `qa_device_uat.db`: `82e8f090cdd28d963ea34e2588a0966e032b3f689268e85537c387d6eeac33da`
  - `qa_forme_demo.json`: `1400509a02181e394693ea67b009c46594eac8cc4f6fed71372d0c92b7377c4f`
  - `~/health-tribe-partner-demo/Health-Tribe-App-device-qa/qa_server/partner_demo_state/partner_demo_uat.db` (untouched).
- **Updated intentionally by physical iPhone live session (`192.168.1.18` -> `POST /api/health/sync-hub`):**
  - `qa_health_state.json`: updated from `49bd7c2...` to `ca0235baec884cbb95d761c8b288348e9fb1b151af843e2500712422c0f2af0b` during live iPhone connectivity.
- **Dev-only isolated state created for unified KliK/YAP/Challenges QA:** `Health-Tribe-App-device-qa/qa_server/qa_unified_extras_state.json`.
