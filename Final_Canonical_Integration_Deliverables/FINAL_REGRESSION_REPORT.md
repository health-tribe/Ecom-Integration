# FINAL REGRESSION & ACCEPTANCE REPORT

All checks reported below were executed after final commits `canonical_repositories/backend @ 1852bba`, `canonical_repositories/app @ 9e46930`, and `canonical_repositories/admin @ 4644516`.

---

## 1. Backend Targeted Core Canonical Regression Suites (**LOCALLY_VERIFIED**)

Command executed with `DATABASE_URL=postgresql://nirmalapanchole@localhost:5432/healthtribe_canonical_final_test`, `LOCAL_AUTH_ENABLED=true`, `LOCAL_STORAGE_ENABLED=true`, `PUBLIC_API_BASE_URL=http://192.168.1.16:8891`:

```
pytest -q --tb=short \
  tests/test_canonical_final_closure.py \
  tests/test_klik_your_meal_challenge.py \
  tests/test_stage3_dynamic_configuration.py \
  tests/test_step_challenges.py \
  tests/test_ucge_phase1.py \
  tests/test_ucge_phase2.py \
  tests/test_ucge_phase10_complete.py \
  tests/test_ucge_phase10_regression.py \
  tests/test_deployed_routes_v1_support_features.py \
  tests/test_running_integrity.py
```

- **Result:** **59 passed, 0 failed, 2 Pydantic field alias warnings in 30.27s** (exit code `0`).

---

## 2. Backend Auth & Cognito Behavioral Suites (**LOCALLY_VERIFIED**)

Command executed with `DATABASE_URL=postgresql://nirmalapanchole@localhost:5432/healthtribe_canonical_final_test`, `LOCAL_AUTH_ENABLED=false` (mocked Cognito session boundary):

```
pytest -q --tb=short \
  tests/test_auth_identity_behavioral_regression.py \
  tests/test_aws_otp_mobile_behavior.py \
  tests/test_chia_login_integration.py
```

- **Result:** **19 passed, 3 subtests passed, 0 failed in 0.54s** (exit code `0`).
- **Note:** These 3 suites intentionally fail if run with `LOCAL_AUTH_ENABLED=true` because local auth bypasses Cognito issuance.

---

## 3. Full Backend `tests/` Directory Sweep (**PARTIAL / ENVIRONMENT-SCOPED**)

Command executed against `healthtribe_canonical_final_test` with `LOCAL_AUTH_ENABLED=true`:

```
pytest tests --ignore=tests/test_moderation_1d_stage5d.py -q --tb=short
```

- **Result:** **751 passed, 60 failed, 34 skipped, 37 errors, 21 subtests passed in 62.26s**.
- **Exact Breakdown of Ignored / Errored / Failed Items (Honest Classification):**
  1. **Excluded Collection (`--ignore=tests/test_moderation_1d_stage5d.py`):** Imports missing module `scripts.moderation_legacy_media_dryrun` (`ModuleNotFoundError`); root-directory collection (`pytest` without `tests/`) also hits binary `artifacts/diagnostics/test_output.txt` (`UnicodeDecodeError`) and interactive `phase8_api_smoke_test.py` / `phase8_user_smoke_test.py` (`stdin` prompt).
  2. **Hardcoded DB Name Guard (`37 errors` + downstream commerce/discovery failures):** Legacy Commerce (`test_commerce_phase1a..1g`, `test_commerce_integration_*`), `test_t01_t03_defect_regressions.py`, `test_w1_currency_valuation.py`, and Discovery Phase 3–5 suites invoke migration runners asserting DB name == `'healthtribe_test'` (`RuntimeError: Refusing Commerce Phase 1A migration on 'healthtribe_canonical_final_test'; expected 'healthtribe_test'`) or expect missing legacy moderation schema `public.moderation_content_state` / `snapshots.image_url`. Agent 1's `healthtribe_test` was deliberately preserved untouched per isolation rules.
  3. **Auth Mode Env Conflict (`9 failures`):** `test_auth_identity_behavioral_regression.py`, `test_aws_otp_mobile_behavior.py`, `test_chia_login_integration.py` (all 19 cases passed once run with `LOCAL_AUTH_ENABLED=false`).
  4. **Running Server Port Mismatch (`2 failures`):** `tests/integration/test_all_endpoints.py::test_bug_reports` & `tests/integration/test_notifications.py::test_notifications` assume hardcoded local server port `8000` instead of canonical `8891`.
  5. **Batch Cross-Suite State Contention (`2 failures`):** `test_ucge_phase1.py::test_08` & `test_ucge_phase10_regression.py::test_02` failed during the full-directory batch after earlier failing suites polluted shared worker/currency rows, then **passed (2/2 and 26/26 across all 4 UCGE suites)** when run in clean UCGE execution.

---

## 4. Live HTTP 10-Journey E2E Acceptance (`http://192.168.1.16:8891`) (**LOCALLY_VERIFIED / SIMULATED_PROVIDER**)

Script: `/Users/nirmalapanchole/.gemini/antigravity/brain/254f118e-2cb7-4293-a18f-8fe3e31aa55a/scratch/run_live_10_journeys_e2e.py` using disposable PostgreSQL users (`user_id`, `maker_id`, `checker_id`, `_SYSTEM_OPS_ID` `00000000-0000-4000-8000-000000000001`), cleaned up via transaction savepoints at exit:

| Journey | Verified Flow | Result | Live Evidence / Notes |
|---|---|---|---|
| **J1** KliK Camera & Diary | `POST /api/nutrition/scan-food` + diary entry confirm | **PASS** (Honest AI `503`) | `AI_SERVICE_UNAVAILABLE` (`simulated_inference: false`, `retryable: true`) + persisted diary ID `424dfbec-...` |
| **J2** YAP Voice & Diary | `POST /api/nutrition/parse-voice` (Hinglish multi-item) + diary entry | **PASS** (Honest AI `503`) | `AI_SERVICE_UNAVAILABLE` (`simulated_inference: false`) + persisted diary ID `04af473a-...` |
| **J3** Saved Meals & History | Save reusable meal -> reuse/log -> fetch diary history | **PASS** | `saved_meal_id: 17a9fc2e-...`, `logged_days: 1` |
| **J4** Meal Plan Concurrency & Grocery | Upsert plan v1 -> confirm missing `expected_version` fails `409` -> update v2 + grocery bind | **PASS** | `confirmed_version: 2`, `missing_ev_rejected: 409` |
| **J5** Apple Health Provenance & Read-Only | `POST /api/health/sync-hub` mixed automatic/manual -> overwrite attempt blocked `403` | **PASS** | `vitals_upserted: 5`, `manual_overwrite_http: 403` |
| **J6** GPS Run & History | `POST /api/v1/activity/running/start` -> `/complete` -> `/history` | **PASS** | `session_status: COMPLETED`, `validation_status: REJECTED` (short/synthetic test trace), `history_count: 1` |
| **J7** UCGE Challenge & Wallet Currency | `GET /api/wallet/balance` + create/publish/join Step Challenge v2 | **PASS** | `silver_per_gold: 1000` (1 Gold = 1,000 Silver = INR 1), `challenge_id: d4733410-...` |
| **J8** Widgets, Flags & Push | `GET /api/config/features`, `/api/config/widgets`, `POST/DELETE /api/push/*` | **PASS** | `flags_http: 200`, push register/unregister lifecycle verified |
| **J9** Commerce & Support E2E | `GET /api/commerce/{products,orders}` -> create ticket -> Admin queue -> Admin public reply -> Customer callback -> Ticket transitions (`NEW->TRIAGED->IN_PROGRESS->WAITING_CUSTOMER`) | **PASS** (`products_count: 0` in isolated DB) | `orders_http: 200`, `callback_http: 201`, `admin_reply_http: 201`, `customer_visible_status: WAITING_CUSTOMER` (**SIMULATED_PROVIDER** / empty product catalog in isolated DB; checkout-with-SKU flow verified by unit suites only, not live product row in `healthtribe_canonical_final_test`) |
| **J10** Admin RBAC & Stage 3 Maker-Checker | Non-admin blocked `403` -> Maker draft & submit -> Maker self-approve blocked `403` -> Checker approve `200` | **PASS** | `non_admin_blocked: 403`, `self_approval_blocked: 403`, `checker_approved_status: APPROVED` |

---

## 5. Flutter Client Verification (**LOCALLY_VERIFIED**)

Command:
```
flutter test \
  test/founder_uat_closure_test.dart \
  test/p0_ai_quality_regression_test.dart \
  test/api_environment_test.dart \
  test/health_sync_test.dart \
  test/klik_stage1b_closure_verification_test.dart \
  test/klik_stage1b_engines_and_security_test.dart \
  test/stage4a_wallet_rewards_membership_test.dart
```
- **Result:** **77 passed, 0 failed in 20s** (exit code `0`).

iOS Device Build & Install:
- `flutter build ios --release --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8891` -> **PASSED** (`build/ios/iphoneos/Runner.app`, `216.4 MB`, `205.3s`).
- `xcrun devicectl device install app --device 43922FE0-1D3C-56AE-921E-F9B285256AD8 .../Runner.app` -> **PASSED** (`com.healthtribe.app` installed on `Admin’s iPhone`, exit `0`).
- Physical on-device camera, mic, HealthKit, GPS, PDF, push, checkout interactions: **PENDING_FOUNDER_UAT**.

---

## 6. Web Admin SPA Verification (`canonical_repositories/admin`) (**LOCALLY_VERIFIED / BLOCKED LIVE BROWSER**)

- `npm test` (`vitest run`): **12/12 test files passed, 84/84 tests passed in 13.26s** (after final re-run; earlier run under heavy CPU load hit a `waitFor` timeout in `delivery-policy-approval.test.tsx`, which passed cleanly both isolated `2/2` and full suite `84/84`).
- Vite Dev Server (`http://127.0.0.1:4176/` proxying `VITE_API_BASE_URL=http://127.0.0.1:8891`): HTTP `200` verified.
- Live automated Chrome inspection: **BLOCKED** (`DevToolsActivePort` remote debugging unavailable in this session's user Chrome profile).
