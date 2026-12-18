# FINAL REGRESSION REPORT — GULP SECURITY, CONFIGURATION & NATIVE UAT CLOSURE

**Release Candidate Tag:** `rc/gulp-security-uat-closure-20261218`  
**Commits Tested:** Backend `6fa79e0` | Flutter `6435a47` | Admin `a0397e4`  
**Database Target:** Isolated local PostgreSQL 17 `healthtribe_canonical_final_test` (migrations `20261218_01` + `20261218_02` applied cleanly)

---

## 1. Automated Verification Matrix (All Executed on Final Committed Checkpoints)

| Layer | Command / Scope | Exact Outcome | Evidence Log (`test_evidence/`) | Status |
|---|---|---|---|---|
| **Backend PG17 Security & Core Regression** | `pytest -v` across 8 suites (`test_gulp_hydration_closure.py`, `test_canonical_final_closure.py`, `test_stage3_dynamic_configuration.py`, `test_ucge_phase3_wallet.py`, `test_ucge_currency_config.py`, `test_ucge_final_closure.py`, `test_running_ucge_rewards.py`, `test_deployed_routes_v1_support_features.py`) | **`39 passed in 15.40s`** (`exit 0`) | `backend_security_and_regression.log` | `IMPLEMENTED_AND_VERIFIED` |
| **Backend Cognito / Mobile OTP Behavior** | `pytest -v tests/test_aws_otp_mobile_behavior.py` (`LOCAL_AUTH_ENABLED=false`) | **`10 passed, 3 subtests passed in 0.42s`** (`exit 0`) | `backend_cognito_otp_behavior.log` | `IMPLEMENTED_AND_VERIFIED` |
| **PostgreSQL Migration Up / Down / Up** | Isolated PG17 temp DB (`healthtribe_gulp_mig_test`): `20261218_02_gulp_security_hardening_down.sql` -> `up.sql` | **clean `exit 0`** (temp DB dropped after test) | `migrations/20261218_02_*.sql` | `IMPLEMENTED_AND_VERIFIED` |
| **Live FastAPI Security Smoke (`192.168.1.16:8891`)** | Unauthorized `simulate:true` (`GULP_ENABLE_QA_SIMULATION` unset), generic `"gulp"` widget identifier, premature `retry-settlement` | **Simulation `403`, Generic Widget `PENDING_VERIFICATION` (not `ACTIVE`/`EARNED`), Retry `409`** | `live_security_and_db_checks.log` | `IMPLEMENTED_AND_VERIFIED` |
| **Flutter Static Analysis** | `flutter analyze` on `lib/features/hydration`, `hydration_tracking_service.dart`, `stage4_runtime_binding_coordinator.dart`, `host_external_notification_inventory.dart` | **`No issues found!`** (`exit 0`) | `flutter_gulp_regression.log` | `IMPLEMENTED_AND_VERIFIED` |
| **Flutter Application Regression** | `flutter test -j 1 --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8891` across **15 suites** (`gulp_hydration_integration_test.dart`, all 5 `stage4a_*`, `founder_uat_closure_test.dart`, `p0_ai_quality_regression_test.dart`, `tribe_matching_onboarding_test.dart`, `shared_support_engagement_reconciliation_test.dart`, 3 `engagement_integration/*`, `customer_support_care_ml_integration_test.dart`, `customer_support_care_test.dart`) | **`+121: All tests passed!`** (`exit 0`) | `flutter_gulp_regression.log` | `IMPLEMENTED_AND_VERIFIED` |
| **Flutter Engagement & Care Packages** | `flutter test` in `packages/healthtribe_engagement` and `packages/healthtribe_care_intelligence` | **Engagement `80/80` passed**, **Care Intelligence `62/62` passed** (`exit 0`) | `flutter_packages_regression.log` | `IMPLEMENTED_AND_VERIFIED` |
| **Web Admin Typecheck, Vitest & Build** | `npx tsc --noEmit && npm test -- --run && npm run build` | **Typecheck `exit 0`, Vitest `13 files / 85 tests passed`, Vite build `✓ built in 9.39s`** | `admin_vitest_and_build.log` | `IMPLEMENTED_AND_VERIFIED` |
| **Playwright Live Admin UI & Flutter Sync** | Isolated Chromium against `http://127.0.0.1:4176` & `http://192.168.1.16:8891` (Maker draft `2000 SILVER` -> In Review -> Checker Publish `v2` -> `/api/hydration/state`) | **`policy_version: 2`, `daily_goal_denomination: SILVER`, `daily_goal_display_amount: 2000`, `0` pageErrors, `0` HTTP 5xx** (`2` pre-existing console errors from sibling unseeded `/api/v1/series/admin/all` & `PlatformSettings`) | `playwright_admin_browser_uat.log` + `screenshots/01..04.png` | `IMPLEMENTED_AND_VERIFIED` |
| **iOS Release-Flavor Dev Install** | `flutter build ios --release --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8891` + `xcrun devicectl device install app --device 43922FE0-1D3C-56AE-921E-F9B285256AD8` | **Built `Runner.app` (216.6MB), installed in-place (`databaseSequenceNumber: 9820`)** | Device UAT steps remain for founder | `PENDING_FOUNDER_UAT` |

---

## 2. Clean Post-Test Local Database State

Synthetic Gulp profiles/qualifications created during smoke tests were cleaned from `healthtribe_canonical_final_test`:
- `gulp_hydration_profiles` remaining rows: `0`
- `gulp_reward_campaigns` active policy: `version_number = 1`, `status = 'PUBLISHED'`, `rewards_payout_enabled = false`, `campaign_cap_silver = 8000`, `tasks_config->'alerts'->>'enabled' = 'false'`
