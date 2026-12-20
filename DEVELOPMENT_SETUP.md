# HEALTH TRIBE — PORTABLE DEVELOPMENT ENVIRONMENT SETUP

**Last Verified:** 2026-12-20  
**Target Directory:** Run commands from the repository root (`$WORKSPACE_ROOT`, e.g., `cd health-tribe-integrations`).

---

## 1. Verified Reference Toolchains

| Tool | Verified Version | Purpose & Notes |
|---|---|---|
| Python (Backend `.venv`) | `Python 3.12.16` | Backend virtualenv inside `canonical_repositories/backend/.venv` |
| Python (Standalone Suites) | `Python 3.12` / `shopify/.venv` | Runs `customer_support/tests`, `shopify` tests, `uniware_shiprocket` tests |
| Node.js / npm (Web Admin) | `v20.20.2` / `npm 10.8.2` | Runs `canonical_repositories/admin` (`package-lock.json`) |
| Flutter / Dart (Mobile App) | `Flutter 3.44.6 (stable)` | Runs `canonical_repositories/app` (`--no-pub` / `--dart-define=FLAVOR=dev` support) |
| PostgreSQL | `PostgreSQL 17.11` | Local DB server on `127.0.0.1:5432` |

---

## 2. Backend Setup (`canonical_repositories/backend`)

### 2.1 Virtual Environment & Dependencies
```bash
cd canonical_repositories/backend
python3.12 -m venv .venv
.venv/bin/pip install -r requirements.txt pytest
```
> `requirements.txt` installs vendored local wheels `./vendor/healthtribe_shopify_connector-0.1.0-py3-none-any.whl` and `./vendor/healthtribe_customer_support-0.1.0-py3-none-any.whl`.

### 2.2 Local PostgreSQL Databases (Read-Only Inventory & Safety Recommendation)
Local DB inspection (`2026-12-20`, zero schema mutations performed) observed:
- `healthtribe_test`: Only **`21` `public` tables** (lacks `auth.users`, `public.series_programs`, `public.legal_documents`, and `support.*` schema). `5` baseline seed tables contain rows (`ap_notifications: 5`, `notifications: 5`, `profiles: 28`, `stage3_admin_role_assignments: 3`, `user_roles: 18`); all other `16` tables have `0` rows.
- `healthtribe_rc4_4_consolidation_test` & `healthtribe_rc4_4_fresh_mig_test`: Both exist in `tests/conftest.py`'s `_ALLOWED_TEST_DBS` and hold **`392` tables** across `3` schemas (`auth: 1` [`auth.users`], `public: 339` [including `commerce_orders`, `legal_documents`, `profiles`], `support: 52` [`automation_controls`]), though both lack `public.series_programs` (which resides in `migrations/uat/ci/htpostgres17_baseline_schema.sql`).

**Recommended Test DB Targets (Subject to Approval):**
- **Verified on `healthtribe_rc4_4_fresh_mig_test` (`392` tables across `auth`/`public`/`support`):** Passes all `36` RC4.4/UCGE/RC3/Legal/OTP DB tests, but lacks `admin_access.employees`, `public.series_programs`, and still carries legacy `uq_ci_connections_one_active_per_seller` alongside `uq_ci_connections_one_active_per_seller_role` (`26` multi-provider OMS+Logistics tests fail until `_13` index state is clean).
- **For full CI-equivalent all-module runs (`Support`, `Series`, `Unified Commerce`, `RC4.4`):** Bootstrap a fresh disposable local DB from `migrations/uat/ci/htpostgres17_baseline_schema.sql` + `migrations/CANONICAL_POST_MANIFEST_ORDER.json` (matching `.github/workflows/aws.yml`).

**Mandatory DB Safety Rules:**
- **Never** set `DATABASE_URL` or `DIRECT_URL` to UAT or Production RDS. `tests/conftest.py` enforces `localhost`/`127.0.0.1`/`::1`, `_ALLOWED_TEST_DBS`, and blocks `APP_ENV` in `{prod,production,staging,stage}`.
- `tests/conftest.py` defaults `HT_SUPPORT_INTEGRATION_ENABLED=1`. When starting against a DB without the `support` schema (e.g., `healthtribe_test`), override `HT_SUPPORT_INTEGRATION_ENABLED=0`.

### 2.3 Local Startup Command
```bash
cd canonical_repositories/backend
APP_ENV=local \
DATABASE_URL="postgresql://<local_user>@127.0.0.1:5432/healthtribe_rc4_4_fresh_mig_test" \
DIRECT_URL="postgresql://<local_user>@127.0.0.1:5432/healthtribe_rc4_4_fresh_mig_test" \
HT_SUPPORT_INTEGRATION_ENABLED=1 \
HT_SHOPIFY_INTEGRATION_ENABLED=1 \
HT_COMMERCE_OPS_ENABLED=1 \
HT_UNIWARE_ENABLED=1 \
.venv/bin/uvicorn main:app --host 127.0.0.1 --port 8000 --reload
```
> **Migrations Inventory:** `canonical_repositories/backend/migrations/` contains root SQL scripts, `runners/` (`22` files), `uat/`, `CANONICAL_POST_MANIFEST_ORDER.json`, and `migrations/sql/` (`209+` sequential `.sql` files through `20261219_14_rc4_4_policy_billing_and_otp_hardening.sql`). **Never copy Production secrets from AWS Secrets Manager into `.env`.**

---

## 3. Web Admin Setup (`canonical_repositories/admin`)

- Node `v20.20.2` / `npm 10.8.2`
- Uses standard `"build": "vite build"` (preserving `/support-admin/*` & local/UAT login flow), separate from Production's isolated `ProductionAuth` wrapper (`scripts/build-production-admin.mjs`).

```bash
cd canonical_repositories/admin
npm ci
npm run dev           # Local Vite dev server
npx tsc --noEmit      # TypeScript check
npx vitest run        # Unit & integration suite
npm run build         # Production Vite bundle + PWA manifest
```

---

## 4. Flutter App Setup (`canonical_repositories/app`)

### 4.1 Safe Recreation of Gitignored `api_endpoints.dart`
`lib/core/constants/api_endpoints.dart` is gitignored (`.gitignore:73`) and excluded from remote history (`edfdfb4`). Recreate it cleanly on any machine from the secret-free tracked template:
```bash
cp canonical_repositories/app/lib/core/constants/api_endpoints.example.dart \
   canonical_repositories/app/lib/core/constants/api_endpoints.dart
```
- `api_endpoints.example.dart` uses `--dart-define=API_BASE_URL=...` (defaulting to `https://api.healthtribe.co.in`), `--dart-define=ONESIGNAL_APP_ID=...`, empty `apiKey`, and `Env.validateApiBaseUrl()` (`lib/core/config/env.dart`).
- **Note on `packages/healthtribe_care_intelligence/pubspec.lock`:** Keep the tracked lockfile clean (`git checkout -- packages/healthtribe_care_intelligence/pubspec.lock`). When running tests on Flutter `3.44.6` (Dart `3.10`), pass `--no-pub` after initial resolution (`flutter pub get --enforce-lockfile`) so implicit resolution does not dirty the submodule lockfile.

### 4.2 Analyze & Test Commands
```bash
cd canonical_repositories/app
flutter analyze lib test
flutter test --no-pub -j 1 -t dev_flavor
flutter test --no-pub -j 1 -x dev_flavor --dart-define=FLAVOR=dev
```
- **Platform notes:** Android release bundles require an Android SDK workstation or GitHub Actions (`sign-uat-26.yml` / `sign-production-33.yml`); physical iOS signing uses `Team U3DL6N6NNL`.

---

## 5. Standalone Integration Modules

- **Customer Support (`customer_support/`):** `shopify/.venv/bin/pytest -q customer_support/tests`
- **Uniware & Shiprocket (`uniware_shiprocket/`):** `PYTHONPATH=uniware_shiprocket canonical_repositories/backend/.venv/bin/python -m pytest -q uniware_shiprocket/commerce_integrations/tests/`
- **Shopify Middleware (`shopify/`):** `cd shopify && .venv/bin/pytest -q tests/test_shopify_phase*.py tests/test_shopify_m*.py tests/test_shopify_connection.py tests/test_shopify_oauth_flow.py tests/test_shopify_webhook_verification.py`

> **Strict Safety Prohibitions:** Never connect automated tests/local dev to UAT/PROD RDS, never commit `.env`/keystores/`api_endpoints.dart`, never trigger live Razorpay/Shopify/Uniware/Shiprocket/push transactions, and never push/merge to UAT/PROD branches or run unapproved DB migrations.
