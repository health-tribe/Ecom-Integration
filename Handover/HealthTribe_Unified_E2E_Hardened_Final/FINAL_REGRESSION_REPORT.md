# Final Regression & Hardening Verification Report (`48a3afb`)

- **Branch / Commit**: `integrate/healthtribe-unified-e2e` @ `48a3afb` (baseline pre-hardening: `c336827`)
- **Timestamp (UTC)**: `2026-12-17T05:41:38Z`

## 1. Executed Test Suites (Exact Counts)

| Suite | Command | Result |
|---|---|---|
| Customer Support Python Backend | `./shopify/.venv/bin/pytest -q customer_support/tests` | **199 passed, 0 failed** |
| Hardening & Security Boundaries | `./shopify/.venv/bin/pytest -q qa_tools/tests/test_hardening_boundaries.py` | **6 passed, 0 failed** |
| Shopify Connector Core Hardening | `./shopify/.venv/bin/pytest -q shopify/test_final_hardening.py shopify/test_final_stage.py shopify/test_phase4.py` | **40 passed, 0 failed** |
| Care Intelligence Standalone Package | `flutter test` (in `healthtribe_care_intelligence`) | **62 passed, 0 failed** |
| Engagement Standalone Package | `flutter test` (in `healthtribe_engagement`) | **80 passed, 0 failed** |
| Host Care ML Integration | `flutter test --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8799 test/customer_support_care_ml_integration_test.dart` | **10 passed, 0 failed** |
| Host Engagement Suppression & Regression | `flutter test test/engagement_integration/support_suppression_e2e_test.dart test/engagement_integration/e2e_regression_i8_i9_test.dart` | **5 passed, 0 failed** |
| Host Commerce, Security, Care & Engagement Suite | `flutter test --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8765 test/phase7_security_lifecycle_test.dart test/customer_support_care_test.dart test/customer_support_host_integration_test.dart test/forme_nutrition_qa_test.dart test/commerce_flow_test.dart test/engagement_integration/contract_verification_test.dart test/engagement_integration/notification_and_navigation_test.dart` | **51 passed, 0 failed** |
| Host Discover Product Journey QA | `flutter test --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8799 test/forme_nutrition_qa_test.dart` | **6 passed, 0 failed** |
| Host Meal & Health Sync | `flutter test --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8799 test/klik_meal_api_integration_test.dart test/health_sync_test.dart` | **9 passed, 0 failed** |
| Web Admin Vitest + Build | `npm test && npm run build` (in `web_admin_customer_support`) | **8 passed, 0 failed** (`tsc -b` + Vite 6.4.6 clean) |
| Web Admin 12-Step Chrome Playwright E2E | `node web_admin_customer_support/scripts/run_browser_operational_e2e.mjs` | **9/9 browser steps PASS_BROWSER_UI** (0 page errors, 0 HTTP >=400 errors) |
| Targeted Flutter Static Analysis | `flutter analyze lib/core/providers/app_providers.dart lib/core/services/engagement/ lib/features/commerce/ lib/features/customer_support/ ...` | **No issues found** (3.1s) |

## 2. Unified E2E Matrix Status Breakdown (`unified_e2e_report.json`)

- `PASS_LIVE_HTTP`: **16** (`E2E-01`, `E2E-02`, `E2E-03`, `E2E-04`, `E2E-05`, `E2E-06`, `E2E-08`, `E2E-09`, `E2E-10`, `E2E-11`, `E2E-12`, `E2E-15`, `E2E-20`, `E2E-22`, `E2E-23`, `E2E-24`)
- `PASS_SIMULATED_EXTERNAL_BOUNDARY`: **2** (`E2E-07`, `E2E-27`)
- `PASS_BROWSER_UI`: **3** (`E2E-13`, `E2E-14`, `E2E-19`)
- `PASS_PERSISTENCE`: **1** (`E2E-25`)
- `PASS_AUTOMATED_FLUTTER`: **6** (`E2E-16`, `E2E-17`, `E2E-18`, `E2E-21`, `E2E-26`, `E2E-28`)
- `PENDING_FOUNDER_UAT`: **2** (`UAT-DEVICE-01`, `UAT-DEVICE-02` — physical iPhone interactive & camera/mic hardware UAT, excluded from `passed_automated_e2e`)
- `FAIL` / `BLOCKED`: **0**
- **Interactive QA Isolation**: Verified byte-for-byte identical SHA-256 checksums across all automated runs.

## 3. Pre-Existing Host Regression Preserved Out of Scope

- `test/challenges_integration_regression_test.dart` (`2.1 Active scenario: Found 0 widgets with text "Day 8 of 30"`) remains preserved unmodified for the separate legacy/Challenges audit workstream.
