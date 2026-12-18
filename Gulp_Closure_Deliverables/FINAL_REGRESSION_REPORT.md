# FINAL REGRESSION REPORT — GULP HYDRATION CLOSURE

**Execution Date:** 2026-12-18  
**PostgreSQL Infrastructure:** Local PG17 `healthtribe_canonical_final_test` (+ isolated scratch DB `healthtribe_gulp_mig_test` for migration rollback check)

## 1. Backend Regression & Migration Results (`canonical_repositories/backend @ 20dc606`)

| Suite / Check | Environment Mode | Outcome | Exact Cases Passed / Observed Details |
| :--- | :--- | :--- | :--- |
| Gulp Migration Up (`20261218_01_gulp_hydration_closure.sql`) | PG17 `healthtribe_canonical_final_test` | **PASSED** (`exit 0`) | Created `5` `gulp_*` tables + seeded `gulp_hydration_v1` (`v1`, `PUBLISHED`, `rewards_payout_enabled = false`, `cap = 8000` Silver) |
| Reversible Down->Up Migration Test | Isolated scratch PG17 `healthtribe_gulp_mig_test` (schema clone, dropped after) | **PASSED** (`exit 0`) | `_down.sql` dropped all `5` `gulp_*` tables cleanly; `_up.sql` restored all `5` tables + `gulp_hydration_v1` seed row |
| Core Gulp + Canonical Closure + Stage 3 Governance (`pytest -v tests/test_gulp_hydration_closure.py tests/test_canonical_final_closure.py tests/test_stage3_dynamic_configuration.py`) | `APP_ENV=local`, `LOCAL_AUTH_ENABLED=true`, PG17 | **19/19 PASSED** (`4` + `6` + `9`) | Verified clinician limit (`422`), offline idempotent log replay, read-only HealthKit `403`, future-clock rejection, honest pending widget check, 48h timer preservation vs disable reset, Maker-Checker `403` self-approve & `v2` publish pinning, 4-thread concurrent reward settlement (`+2000` Silver once), failed settlement retry |
| AWS Cognito OTP Behavior (`pytest -v tests/test_aws_otp_mobile_behavior.py`) | `APP_ENV=test`, `LOCAL_AUTH_ENABLED=false` | **10/10 PASSED** (`+3` subtests in `0.40s`) | Re-run in Cognito mode (note: running this suite under `LOCAL_AUTH_ENABLED=true` fails 5 Cognito-specific assertions by design) |
| Live FastAPI (`http://192.168.1.16:8891`) OpenAPI & Smoke Check | `APP_ENV=local`, `ENABLE_TEST_LOGIN=true`, PG17 | **PASSED (`200` / `401`)** | Exported `OPENAPI_IMPLEMENTED.json` (`984` total paths, `19` Gulp paths / `20` operations); verified unauthenticated requests fail closed (`401`); verified OTP verify (`9999000018`), `/logs` idempotency, `/reminders`, `/widget/verify` (`NOT_DETECTED`), `/alerts`, `/state`, `/history`, `/rewards/history` |

## 2. Flutter Analysis, Unit & Widget Results (`canonical_repositories/app @ fb24e34`)

| Suite / Check | Outcome | Observed Details |
| :--- | :--- | :--- |
| `flutter analyze` across all `12` Gulp & modified Stage 4 / entry-point targets | **PASSED (`0` issues)** | Verified cleanly after adding `importTodayExternalWater` and all entry-point wiring |
| `flutter test -r expanded` (`8` suites combined) | **58/58 PASSED (`00:15 +58: All tests passed!`)** | Covered: `test/gulp_hydration_integration_test.dart` (`4` tests), `stage4a_live_activities_lifecycle_test.dart`, `stage4a_runtime_closure_test.dart`, `stage4a_shared_state_and_widgets_test.dart`, `stage4a_visual_previews_and_goldens_test.dart`, `stage4a_wallet_rewards_membership_test.dart`, `founder_uat_closure_test.dart`, `p0_ai_quality_regression_test.dart` |
| Physical iOS Release-Flavor Build & Install | **PASSED (`Xcode build 55.9s`, `216.6 MB`)** | Built with `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8891`; installed via `xcrun devicectl device install app` onto `Admin’s iPhone` (`43922FE0-1D3C-56AE-921E-F9B285256AD8`, `databaseSequenceNumber: 9812`) preserving device data |

## 3. Web Admin Results (`canonical_repositories/admin @ 9effac2`)

| Check | Outcome | Observed Details |
| :--- | :--- | :--- |
| TypeScript Check (`npx tsc --noEmit`) | **PASSED (`0` errors)** | Clean compile after mounting `Stage3GulpRewardsPanel` in `PlatformSettings` & `ChallengesManager` |
| Vitest Suite (`npm test -- --run`) | **13 files, 85/85 PASSED** | Includes `src/test/gulp-admin.test.tsx` verifying 4-task Figma config, `1 Gold = 1,000 Silver = INR 1`, and ops dashboard |
| Production Bundle (`npm run build`) | **PASSED (`built in 8.24s`)** | Vite + PWA build completed cleanly |
| Interactive Chrome DevTools Live Session (`http://127.0.0.1:4176/`) | **BLOCKED (`DevToolsActivePort` missing)** | Vite daemon running on `127.0.0.1:4176`, but Chrome remote debugging (`DevToolsActivePort`) was unavailable for the browser subagent; live interactive Admin clicks remain unverified in Chrome until DevTools debugging is enabled |
