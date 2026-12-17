# Final Regression & Verification Report (`integrate/healthtribe-unified-e2e` @ `c336827`)

## 1. Consolidated End-to-End Acceptance Suite (`qa_tools/run_unified_e2e_acceptance.py`)

- **Result**: **28 / 28 Scenarios PASSED** (`exit code 0`, `2026-12-17T04:57:54Z`).
- **Environment**: Isolated spawned instance of `Health-Tribe-App-device-qa/qa_server/run_qa_backend.py` + `qa_tools/local_support_ref_server.py` (port `8794`) + Web Admin Vite preview + Playwright headless Chromium (`port 4176`) + persisted server restart check (`E2E-25`).
- **Traceability Evidence (Shared Order Chain)**:
  - Customer ID: `cust-demo-1` (isolated vs `cust-demo-2`)
  - Common Order ID / Number: `ord_4f48342d9d` / `HT-QA-1001` (2 FORME items: `DEMO_FORME_BCAA_CL_300G` qty 1, `DEMO_FORME_PB_DCC` qty 2)
  - Shopify Webhook Event ID: `wh-partial-1` (HMAC verified; replay deduplicated)
  - Ticket ID: `798ad30a-4f6a-4d7a-ae57-c2ea93e93167`
  - Callback ID: `cb_2bfc3f6737b74f` (`timezone=Asia/Kolkata`)
  - Financial Resolution Action ID: `act_ebbc68b04b7641`

## 2. Backend & Web Admin Regression Suites

| Suite | Command | Result |
|---|---|---|
| Customer Support Python Backend | `PYTHONPATH=. shopify/.venv/bin/python customer_support/run_support_regression.py` | **199 passed** (`36.07s`) |
| Shopify Connector | `.venv/bin/python run_regression.py` (in `shopify/`) | **364 passed** (`7.47s`) |
| Web Admin (`web_admin_customer_support/`) | `npx tsc --noEmit && npm test && npm run build` | **0 TS errors; 8 / 8 Vitest passed; Vite production bundle built (`268.61 kB`)** |
| PostgreSQL 17 Support DDL | `psql -d healthtribe_qa_e2e_verify -v ON_ERROR_STOP=1 -f canonical_integration_kit/migrations/0001_create_support_schema_up.sql` | **52 tables** created in `support.*` schema (`exit code 0`) |

## 3. Standalone Dart/Flutter Packages

| Package | Command | Result |
|---|---|---|
| Engagement Core (`healthtribe_engagement`) | `dart test` | **80 passed** |
| Engagement Flutter Bridge (`healthtribe_engagement/flutter_bridge`) | `flutter test` | **4 passed** |
| Care Intelligence (`healthtribe_care_intelligence`) | `flutter test` | **62 passed** (incl. Top-5 CTA eval `top5_hit_rate=0.9076`, `safety_recall=1.0`, entity precision/recall `1.0`) |

## 4. Integrated Flutter Host Application (`Health-Tribe-App-integration/`)

- **Static Analysis** (`flutter analyze lib/core lib/features/commerce lib/features/discover lib/features/offers lib/features/customer_support test/discover_product_journey_test.dart test/discover_product_live_http_integration_test.dart test/customer_support_care_ml_integration_test.dart`): **No issues found (`3.6s`)**.
- **Discover & Commerce Regression (`--dart-define=FLAVOR=dev`)**:
  - `test/discover_product_journey_test.dart` + `test/commerce_flow_test.dart` + `test/phase1_real_cart_test.dart`: **21 / 21 passed**.
- **Care, ML, Live HTTP, Security, Reconciliation & Meals (`--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8765`)**:
  - `test/customer_support_care_ml_integration_test.dart`, `test/customer_support_care_test.dart`, `test/customer_support_host_integration_test.dart`, `test/discover_product_live_http_integration_test.dart`, `test/phase7_security_lifecycle_test.dart`, `test/shared_support_engagement_reconciliation_test.dart`, `test/running_auth_session_isolation_test.dart`, `test/klik_meal_api_integration_test.dart`: **52 / 52 passed**.
- **Engagement Integration, PRD-042/044/045/046/047/048 Commerce, Running Activity & Local Backend E2E (`--dart-define=FLAVOR=dev`)**:
  - `test/engagement_integration` + `test/prd042..prd048` + `test/running_*` + `test/customer_support_local_backend_e2e_test.dart`: **38 passed, 1 pre-existing skipped**.
- **Pre-Existing Unrelated Host Failure (Documented Honestly)**:
  - `test/challenges_integration_regression_test.dart` -> Flow 2 (`2.1 Active scenario: Days 1-7 complete, Day 8 in progress, 7-day streak`) fails with `Found 0 widgets with text "Day 8 of 30"` identically on clean baseline (`5e07423`), unrelated to Discover Product, Commerce, Support, Care ML, or Engagement consolidation (16 other tests in that file pass).

## 5. Physical Device Verification (`Admin's iPhone`)

- **Build**: `flutter build ios --release --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8765 --dart-define=ENABLE_DISCOVER_PRODUCTS=true --dart-define=ENABLE_CARE_INTELLIGENCE=true --dart-define=QA_CATALOG_MODE=live_local_backend` -> **`Runner.app` (214.2MB), Xcode build `93.9s`, exit code 0**.
- **Install & Launch**: `xcrun devicectl device install app` + `xcrun devicectl device process launch --terminate-existing --activate com.healthtribe.app` succeeded on device `43922FE0-1D3C-56AE-921E-F9B285256AD8`; live LAN backend (`http://192.168.1.16:8765/health`) and Web Admin (`http://127.0.0.1:4173`) confirmed `200 OK`.
- **Interactive Physical iPhone Founder UAT**: Ready for founder sign-off walkthrough (`IPHONE_UAT_RUNBOOK.md`).
