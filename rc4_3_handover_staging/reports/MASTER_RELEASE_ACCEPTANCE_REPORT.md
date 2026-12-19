# Health Tribe — RC4.3 Final Consolidation & Commerce Release Acceptance Report

- **Release Candidate Tag (Local Only):** `rc/rc4.3-release-consolidation-20261219`
- **Final Commits on `integrate/rc4.3-final-consolidation`:**
  - `backend`: `7cd1caec5e8e3dfaf2d700769f78b09084feaa0a` (tree `bc2425a156fcc628187851f015fcfb26201867d2`)
  - `app`: `bc3c771f597c9c10db67d2299e58ea710f238f29` (tree `df3f0693341b9cf301c61a91f838124acdceed41`)
  - `admin`: `fbbffd0a53db60695bc1d663074471847f42c3e4` (tree `bf6176ded25c50cbac5e58890eb617e1ce08e776`)
- **Preserved Frozen Tags:**
  - `rc/rc4.2-release-consolidation-20261219`: Backend `14130ab696d3ddb96108d947c452e7e2c2bae64d`, App `1edebe8269a68c2cdb7e6b6827b274436c337d3d`, Admin `fbbffd0a53db60695bc1d663074471847f42c3e4`
  - `rc/rc4.1-freeze-20261219`: Backend `5ab2b1927b811e09fba83ae7669d445ffc242688`, App `13ff06d8de12b28cbc9eb1488eb3dc43adcb7733`, Admin `fbbffd0a53db60695bc1d663074471847f42c3e4`
- **Date:** 2026-12-19

## 1. Consolidated Scope Closed
1. **Agent A Revalidation (`A-F01` .. `A-F19`):** All `19/19` independent social, privacy, alias-block, story reaction locking, consent reciprocity, timezone, notification, Moderation v5 (`STORY_COMMENT`, appeal reversal, buddy report triage), and DB constraint/index findings revalidated on RC4.3 (`tests/test_rc4_3_agent_a_gap_closure.py` `2/2` passed; `adversarial_social_audit_part1/2.py` clean against disposable PG17).
2. **Agent B Audit Closure (`B-F01` .. `B-F34`):** All `34/34` P0–P3 Flutter findings resolved across `0b39b7a` and `bc3c771`: per-reaction-type rollback, account/epoch-scoped story & Hive draft caches, server-confirmed notification & follow mutations, `@handle` UUID resolution + `BLOCKED`/`permitted_actions` fail-closed gating, `challenges` audience preservation, carousel slide reorder + 20-tag picker, `Discovery` / `Ping` / `Poke` / `Dark-Light` theming parity, and `StoryLink` canonical URLs (`test/rc4_3_agent_b_social_fixes_test.dart` `6/6` passed). Internal peer-to-peer DM (`G23`/`S40`) remains intentionally hidden behind `isInternalPeerChatAvailable = false`.
3. **Database Migrations (`20261219_11` .. `20261219_12`):**
   - `20261219_11_oms_h2a_schema_reconciliation.sql` (+ `_down.sql`, order `98`): Reconciles OMS H1/H2A warehouse, inventory, fulfillment, and settlement schema contracts with `20261219_08`.
   - `20261219_12_snapshots_column_reconciliation.sql` (+ `_down.sql`, order `99`): Idempotently reconciles `public.snapshots` (`image_url`, `target`, `target_id`) across fresh/legacy PG17 baselines and backend routers/repos/moderation.
   - Both migrations verified `UP -> idempotent UP -> DOWN -> UP` on `healthtribe_rc4_3_consolidation_test` and `healthtribe_rc4_3_fresh_mig_test` (`CANONICAL_POST_MANIFEST_ORDER.json` updated through order `99`).
4. **Connected Commerce E2E (`C01` .. `C16`):** `tests/test_rc4_3_commerce_c01_c16_e2e.py` (`2/2` passed: `test_c01_to_c15_connected_commerce_e2e`, `test_c16_negative_commerce_controls`) exercises Maker-Checker recommendation & Club Gold publish, all 8 placements, impression/click -> cart -> checkout attribution, verified Razorpay mock payment -> order, OMS `20261219_11` + `PACKED`/`SHIPPED`/`DELIVERED` progression, `/api/v1/support/customer/*` JWT tickets, partial return proportional refund & coin restoration, and negative controls.
5. **Failure Reconciliation (Backend & Flutter):**
   - Fixed stale `INSERT INTO public.tribes (..., created_by)` test fixture (`test_phase5_catalog_media.py`) and missing `snapshots` columns (`20261219_12`); separated 9 `APP_ENV=test` Cognito/OTP tests and 2 standalone CLI HTTP scripts (`test_all_endpoints.py`, `test_notifications.py`), leaving **0 failures** in `APP_ENV=local` (`894 passed`) and `APP_ENV=test` (`19 passed, 3 subtests passed`).
   - Closed **13** Flutter failures across UI overflows (`DiscoverChallengeCard`, `PhonePreviewStage`, `widget_setup_test`), lazy `DioClient.dio`, initial enrollment sync (`OngoingChallengePage` + tests), `FollowService.clearCache()`, `NotificationService.markAllAsRead(throwOnFailure: true)`, and `discover_challenges_cache_test`; separated **4** `FLAVOR=dev`-only commerce/support tests (`+28 All tests passed!` under `FLAVOR=dev`), leaving **7** cataloged pre-existing stale UI/timer/golden items in `FLAVOR=prod` (`matrices/BACKEND_AND_FLUTTER_FAILURE_RECONCILIATION.csv`).

## 2. Independent Verification Results (Post-Final Edit)
| Suite / Check | Result | Notes / Evidence File |
|---|---|---|
| Backend `APP_ENV=local` (`tests/ auth_isolated/tests/ --ignore=tests/integration` & 3 Cognito files) | **894 passed, 35 skipped, 0 failed, 18 subtests passed** (`159.07s`) | `evidence/rc4_3_backend_final_local.log` |
| Backend `APP_ENV=test` (Cognito/OTP behavioral 3 files) | **19 passed, 0 failed, 3 subtests passed** (`0.58s`) | `evidence/rc4_3_backend_final_cognito.log` |
| Backend `tests/integration/` (excl. 2 live-HTTP CLI scripts) | **5 passed, 0 failed** (`7.63s`) | `test_bulk_exercises.py`, `test_otp_auth.py`, `test_transformation_api.py` |
| Backend Targeted RC4.3 / RC4.2 / RC4.1 / RC4 / Club P0 PG17 (5 files, post-doc commit `7cd1caec`) | **25 passed, 0 failed** (`8.96s`) | `evidence/rc4_3_targeted_regression.log` |
| OMS H1 Standalone (`uniware_shiprocket/commerce_integrations/tests`) | **132 passed, 0 failed** (`4.82s`) | `evidence/rc4_3_oms_h1_tests.log` |
| Shopify Standalone (`shopify/run_regression.py`) | **364 passed, 0 failed** (`6.52s`) | `evidence/rc4_3_shopify_regression.log` |
| Customer Support Standalone (`customer_support/run_support_regression.py` w/ Python 3.9.6) | **200 passed, 0 failed** (`34.02s`) | `evidence/rc4_3_support_regression.log` |
| Web Admin (`npx tsc --noEmit && npm test && npm run build`) | **0 TS errors; 18 files / 107 passed (`7.04s`); Vite `8.45s` (`167` PWA entries)** | `evidence/rc4_3_admin_verify.log` |
| Flutter Static (`flutter analyze lib/ test/`) | **No issues found!** (`7.0s`) | `evidence/rc4_3_flutter_analyze.log` |
| Flutter Full Suite (`flutter test -j 1`, default `FLAVOR=prod`) | **992 passed, 2 skipped, 11 failed** (`6m55s`) | `evidence/rc4_3_flutter_final_prod.log` (`7` pre-existing UI/timer/golden + `4` `FLAVOR=dev` commerce/support) |
| Flutter `FLAVOR=dev` Commerce/Support Suite + RC4.3 Agent B Suite | **28 passed (`5s`) + 6 passed (`1s`), 0 failed** | `evidence/rc4_3_flutter_flavor_dev_commerce.log`, `evidence/rc4_3_flutter_social_fixes.log` |
| Flutter iOS Build (`flutter build ios --debug --no-codesign`) | **Xcode build done (`229.5s`), `Runner.app` built** | `evidence/rc4_3_flutter_ios_build.log` |
| OpenAPI & PostgreSQL Schema Snapshots | **1,147 paths / 1,393 ops; 326 public / 52 support / 1 auth tables** | `contracts/openapi_rc4_3.json`, `contracts/pg17_schema_rc4_3.sql`, `matrices/ENDPOINT_AND_SCHEMA_INVENTORY.csv` |

## 3. Explicit Remaining External & Device Hold Gates (`PENDING`)
1. **Physical Mobile Device UAT (`DEVICE_UAT_PENDING`):** Android SDK/Gradle/ADB are absent locally; no physical iOS or Android devices are attached. Physical verification of HealthKit, Health Connect, camera/selfie, GPS tracking, native widgets, Live Activities, push notifications, and Razorpay native SDK remains required before production release (`reports/EXTERNAL_AND_DEVICE_UAT_RUNBOOK.md`).
2. **Android App Links & CloudFront (`EXTERNAL_INTEGRATION_PENDING`, `G22`):** `https://healthtribe.co.in/.well-known/assetlinks.json` returns CloudFront `302 -> /index.html`; `healthtribe.app` returns `NXDOMAIN`. Ops must configure CloudFront bypass for `/.well-known/*` + `/invite/buddy/*` and supply production Play App Signing SHA-256 fingerprints.
3. **Live External Providers & OMS Approval (`EXTERNAL_INTEGRATION_PENDING`):** AWS Cognito/MSG91 live SMS OTP, live Gemini Flash API key, live Razorpay sandbox/prod capture & webhooks, `HT_RUN_EXTERNAL_STORE_ACCEPTANCE=1` Shopify acceptance, Unicommerce/Shiprocket live credentials, and OMS H2–H4 host-router approval.
4. **CLI Audit Tooling (`TOOL_ABSENT`):** `opencode`, `cline`, and `codex` CLIs are absent from local PATH; independent assurance conducted via direct source inspection and PG17 adversarial test suites (`A-F01..A-F19`, `B-F01..B-F34`, `C01..C16`).
5. **Approved Product Deferral (`DEFERRED_APPROVED`):** Internal peer-to-peer chat (`G23`/`S40`) remains hidden via `isInternalPeerChatAvailable = false`.
