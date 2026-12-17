# STAGE 5 FINAL REGRESSION & E2E VERIFICATION REPORT

All checks below were executed freshly after final Stage 5 consolidation edits:

| Verification Suite | Scope | Exact Executed Result | Log File |
|---|---|---|---|
| **Flutter Static Analysis** | `lib/` & `test/stage4a_*.dart` (`integrate/stage5-final-app` @ `bf5f4ce8`) | **`0 issues`** | `logs/flutter_analyze.log` |
| **Flutter Unified 28 Suites** | Widgets, Live Activities, Runtime Closure, Wallet 1000:1, Security/Push, Run, KliK/YAP, Care/ML, Discover/Commerce, Challenges (`--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8799 -j 1`) | **`193/193 passed`** (`0 failed`) | `logs/flutter_unified_28suites.log` |
| **Care Intelligence Package** | `packages/healthtribe_care_intelligence` | **`62/62 passed`** | `logs/care_intelligence_test.log` |
| **Engagement Engine Package** | `packages/healthtribe_engagement` | **`80/80 passed`** | `logs/engagement_test.log` |
| **iOS Debug Build (--no-codesign)** | `Runner.app` + `NutritionWidgetExtension.appex` + `OneSignalNotificationServiceExtension.appex` | **`Xcode build done 80.1s`, exit `0`** | `logs/flutter_ios_build.log` |
| **Android XML/Manifest Lint** | `AndroidManifest.xml`, widget layout & info XMLs | **`ANDROID_XML_LINT_OK`** (Gradle blocked locally: no Android SDK) | — |
| **Canonical Web Admin Portal** | `integrate/stage5-final-admin` (`npx tsc --noEmit && npm test -- --run && npm run build`) | **`0 TS errors`, `84/84 Vitest`, `vite build OK`** | `logs/admin_tsc_vitest_build.log` |
| **Support Admin Plugin Package** | `web_admin_customer_support` (`npm run typecheck && npm test`) | **`0 TS errors`, `10/10 Vitest`** | `logs/support_plugin_vitest.log` |
| **Canonical Backend (`integrate/stage5-final-backend`)** | Stage 3 PG17 disposable DB + Auth Security + Cognito Lookup + AWS Import Boundaries + Wallet 1000:1 Contract | **`27 passed, 3 subtests passed`** | `logs/canonical_backend_pytest.log` |
| **Customer Support Python 3.9** | `customer_support/tests` | **`200/200 passed`** | `logs/support_python_pytest.log` |
| **QA Tools & Unified Extensions** | `qa_tools/tests/*` (`test_hardening_boundaries`, `test_interactive_qa_auth_and_journeys`, `test_unified_qa_extensions`) | **`8/8 passed`** | `logs/qa_tools_pytest.log` |
| **Unified E2E Acceptance Suite** | `qa_tools/run_unified_e2e_acceptance.py` (Ports 8799/4177, temp DB, SHA-256 isolation check) | **`28/28 passed`, `2 pending founder UAT`, `0 failed`, `isolation_verified=True`** | `logs/unified_e2e_report.json` |
| **PostgreSQL 17.11 Migration Audit** | Clean `support.*` (52 tables/167 indexes) UP/DOWN/RE-UP + Exist DB coexistence (Support 52 + Stage3 10 + Shopify 26) & DOWN rollback | **All assertions PASS, pre-existing data preserved** | `logs/pg17_migration_audit.log` |

## Pre-Existing Unrelated Items & Clarifications Preserved Untouched
- `running_group2_group3_ui_test.dart` (`step3b1` macOS Skia pixel golden diff) & `running_meal_widget_w2_test.dart` (macOS golden raster tolerance in prior baseline `2f88270`), plus legacy `Health-Tribe-App-integration` timer cases remained outside this consolidated pass without altering golden masters.
- Interactive QA state files (`qa_device_uat.db`, `qa_commerce_state.json`, `qa_health_state.json`, `qa_forme_demo.json`) verified bit-identical SHA-256 before and after all Stage 5 automated tests.
