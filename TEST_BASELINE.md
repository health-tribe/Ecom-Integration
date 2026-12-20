# HEALTH TRIBE — POST-RECONCILIATION TEST & BUILD BASELINE

**Last Executed:** 2026-12-20 (after all Git reconciliations `15227de`, `273c5f1`, `edfdfb4`, cleanup `1e48ff8d`, and `pubspec.lock` restore)

---

## 1. Summary Matrix

| Component | Command | Passed | Failed | Skipped | Category / Notes |
|---|---|---|---|---|---|
| **Backend (`15227de`)** | Offline OpenAPI (`HT_SUPPORT=0`, commerce flags `=1`) | `1,096` paths (`1,325` ops) | `0` | — | **PASS** |
| **Backend (`15227de`)** | Offline route walk (`HT_SUPPORT=1`, DB `_connect` mocked) | `1,521` ops (`1,264` paths / `1,258` OpenAPI) | `0` | — | **PASS** — `6` hidden `include_in_schema=False` routes accounted for |
| **Backend (`15227de`)** | Non-DB unit/CHIA/AWS/Gemini/OTP suite (`.venv/bin/python -m pytest`) | `125` (`44+79+2`) | `0` | `10` (`9+1`) | **PASS** (`+ 3 subtests passed`); skips are conditional flag/live-S3 guards |
| **Backend (`15227de`)** | Offline Uniware/Shiprocket commerce suite (`8` files under `tests/test_commerce_integration_*`) | `22` | `0` | `34` | **PASS offline** (`34` skipped on missing PG `HT_RUN_M*_PG_TESTS=1` / DB fixture guards) |
| **Backend (`15227de`)** | `tests/test_h2a_unified_commerce.py` on un-migrated `healthtribe_test` | `+0` | `5` | `0` | **Environment Limitation** (`auth.users` absent in `healthtribe_test`) |
| **Backend (`15227de`)** | Batch 1 (`8` files: RC4.4 / UCGE / RC3 / Support / Series) vs `healthtribe_rc4_4_fresh_mig_test` (`HT_SUPPORT=1`) | **`36`** | `2` | `1` | **PASS for RC4.4/UCGE/RC3/Legal/OTP**; `2` `test_deployed_routes_v1_support_features.py` failures due to missing `admin_access.employees`; `1` skip (`test_series_production` `dbname != healthtribe_test`) |
| **Backend (`15227de`)** | Batch 2 (`11` files: H2A/H2A1-3/H2B/RC4.3 C01-C16/M1-M4/Offline) vs `healthtribe_rc4_4_fresh_mig_test` | `3` | `28` | `33` | **Schema Gap (`healthtribe_rc4_4_fresh_mig_test`)** — `26` failed on stale `uq_ci_connections_one_active_per_seller`, `2` failed on missing `admin_access.employees`; `33` skipped (`HT_RUN_M*_PG_TESTS` opt-in guards) |
| **Backend (`15227de`)** | DB-dependent RC4.4/UCGE/RC3/Series suites vs `healthtribe_test` (`HT_SUPPORT=0`) | `51` | `3` | `1` (+`22` errors) | **Environment Limitation** (`healthtribe_test` has `21` `public` tables only; `0` rows modified) |
| **Web Admin (`273c5f1`)** | `npx tsc --noEmit` | `0` TS errors | `0` | — | **PASS** |
| **Web Admin (`273c5f1`)** | `npx vitest run` | `165` (`27` files) | `0` | `0` | **PASS** (`12.14s`) |
| **Web Admin (`273c5f1`)** | `npm run build` (`vite build`) | `1` PWA bundle (`174` entries) | `0` | — | **PASS** (`8.30s`) |
| **Flutter App (`edfdfb4`)** | `flutter analyze lib test` | `0` issues | `0` | — | **PASS** (`3.6s`) |
| **Flutter App (`edfdfb4`)** | `flutter test --no-pub -j 1 test/api_environment_test.dart` *(after `pubspec.lock` restore)* | `17` | `0` | `0` | **PASS** (clean working tree) |
| **Flutter App (`edfdfb4`)** | `flutter test -j 1 -t dev_flavor` | `28` | `0` | `0` | **PASS** (`1m31s`) |
| **Flutter App (`edfdfb4`)** | `flutter test -j 1 -x dev_flavor` | `1,158` | `3` | `2` | **2 baseline failures + 1 `FLAVOR=dev` env mismatch + 2 `:8765` skips** |
| **Standalone: Uniware/Shiprocket** | `PYTHONPATH=uniware_shiprocket backend/.venv/bin/python -m pytest -q uniware_shiprocket/commerce_integrations/tests/` | `132` | `0` | `0` | **PASS** (`2.25s`, matches previous baseline `132/132`) |
| **Standalone: Customer Support** | `shopify/.venv/bin/pytest -q customer_support/tests` | `200` | `0` | `0` | **PASS** (`32.44s`, matches previous `200/200`) |
| **Standalone: Shopify** | `shopify/.venv/bin/pytest -q` (`9` offline phase/OAuth/webhook suites) | `148` | `0` | `0` | **PASS** (`4.04s`; wider previous `364/364` suite lives in `shopify/`) |
| **Standalone: Consolidated QA Harness** | `shopify/.venv/bin/pytest -q qa_tools/tests/` + `canonical_integration_kit/patches/wallet_currency_contract_test.py` | **`14` + `1` contract** | `0` | `0` | **PASS** (`6.81s`; uses consolidated `qa_tools/qa_server/` and canonical `backend/services/wallet_service.py`) |

---

## 2. Uniware & Shiprocket Regression Details (Zero Live API Writes)

- **Previous Baseline (recorded in `uniware_shiprocket/memory.md`, RC4.4 stage):** `132/132` standalone tests pass.
- **Current Reconciled Baseline (`2026-12-20`, `15227de` + `uniware_shiprocket/`):**
  - `uniware_shiprocket/commerce_integrations/tests/` (`15` test files): **`132 passed` in `2.25s`** (`0` failed, `0` skipped, zero external API calls).
  - `canonical_repositories/backend` offline commerce unit & schema tests (`test_commerce_integration_m1..m4_schema.py`, `after_sales`, `order_dispatch`, `host_http`, `offline_acceptance` with `HT_COMMERCE_OPS_ENABLED=1`, `HT_UNIWARE_ENABLED=1`, `HT_SHIPROCKET_WRITES_ENABLED=1`, `HT_SUPPORT_INTEGRATION_ENABLED=0`): **`22 passed, 34 skipped` in `0.62s`** (skips occur cleanly on optional PG execution guards). Adding `test_h2a_unified_commerce.py` on `healthtribe_test` triggers `5` `UndefinedTable` failures (`auth.users` missing in `healthtribe_test`).

---

## 3. Database Testing Write Audit & Failure Categories

1. **Zero Data Modification Confirmed on `healthtribe_test`:**
   - All `22` errors + `3` failures in the DB-dependent test batch (plus the `5` failures in `test_h2a_unified_commerce.py`) aborted immediately on `UndefinedTable` (`auth.users`, `public.series_programs`, or `public.legal_documents`) prior to committing any rows.
   - Read-only row inspection across all `21` `public` tables of `healthtribe_test` confirmed **only** the `5` pre-existing seed tables remain non-empty (`ap_notifications: 5`, `notifications: 5`, `profiles: 28`, `stage3_admin_role_assignments: 3`, `user_roles: 18`), while the remaining `16` tables have `0` rows.
2. **Executed Safe DB Regressions on `healthtribe_rc4_4_fresh_mig_test` (Approved Target, Zero Schema DDL):**
   - **Batch 1 (RC4.4 / AI Consent / Store Review / Legal Hub / OTP / UCGE Phase 1 / RC3 Refunds / Deployed Routes / Series):** **`36 passed, 2 failed, 1 skipped` in `7.21s`**. All `36` RC4.4/Legal/AI-Consent/UCGE/RC3 tests passed; `test_series_retains_production_contract` skipped (`dbname != healthtribe_test`); `test_support_routes_auth_and_flows` & `test_challenges_v1_adapter_contract` failed solely on `UndefinedTable: relation "admin_access.employees" does not exist`.
   - **Batch 2 (H2A / H2A1-3 / H2B / RC4.3 C01–C16 / M1–M4 Repository / Offline Acceptance):** **`3 passed, 28 failed, 33 skipped` in `4.97s`**. Inspection of `pg_indexes` on `healthtribe_rc4_4_fresh_mig_test` confirmed `26` tests failed on legacy partial unique index `uq_ci_connections_one_active_per_seller` *(co-existing alongside `uq_ci_connections_one_active_per_seller_role` from `_13_unified_oms_h2a3_closures.sql`)* and `2` E2E tests failed on missing `admin_access.employees`.
3. **Full All-Module CI Bootstrap Recommendation (`DEVELOPMENT_SETUP.md`):**
   - For full Backend regressions (covering `admin_access.employees`, `public.series_programs`, and clean `_13` index constraints without legacy unique index residue), bootstrap a fresh local test DB from `migrations/uat/ci/htpostgres17_baseline_schema.sql` + `migrations/CANONICAL_POST_MANIFEST_ORDER.json` (matching `.github/workflows/aws.yml`).

---

## 4. Flutter App Non-Dev Test Breakdown (`-x dev_flavor`: `+1,158 ~2 -3`)

| Outcome | Test File & Case | Classification | Exact Cause |
|---|---|---|---|
| **FAILED (1/3)** | `test/run_v2_closure_and_screenshots_test.dart`: `Fitness overview omits redundant Source badge even when dataSourceLabel is populated` | **Existing baseline failure** | UI assertion mismatch in `InsightCardResolver.resolveFitness` |
| **FAILED (2/3)** | `test/klik_challenge_persistence_test.dart:477`: `3. Atomic SQLite Transaction & Rollback on Failure in saveCompleteMeal` | **Existing baseline failure** | `NutritionLocalStore.saveCompleteMeal` returned cleanly instead of throwing `FormatException` on malformed `local_cache` JSON |
| **FAILED (3/3)** | `test/official_challenge_overview_test.dart`: `ApiConstants.normalizeMediaUrl Tests resolves relative paths to apiBaseUrl and preserves explicit dev origins` | **Environment / dart-define mismatch** | Expected `http://127.0.0.1:8000/...`; `ApiConstants` defaults to Prod `https://api.healthtribe.co.in` unless `--dart-define=FLAVOR=dev` is passed |
| **SKIPPED (1/2)** | `test/discover_product_live_http_integration_test.dart` | **Environment limitation** | Local QA backend not running at `http://127.0.0.1:8765` |
| **SKIPPED (2/2)** | `test/customer_support_local_backend_e2e_test.dart` | **Environment limitation** | `HT_TEST_BACKEND_URL` env var unset |
