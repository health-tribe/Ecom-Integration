# HEALTH TRIBE — THREE-WAY RELEASE COMPARISON & RECONCILIATION REPORT

**Last Verified:** 2026-12-20  
**Scope:** Full comparison across Final UAT, Final Production, Pre-Reconciliation Dev, and Post-Reconciliation Dev for Backend (`htt-flutter`), Web Admin (`learn-hub`), and Flutter App (`Health-Tribe-App`), plus mandatory backend router audit and cross-component compatibility analysis.

---

## 1. Classification Legend

| Class | Meaning | Policy |
|---|---|---|
| **A** | Production-only functional fix | **Required in development baseline** |
| **B** | UAT-specific configuration | Preserve in UAT |
| **C** | Production-specific configuration / CI build wrapper | Preserve in Production; do **not** blindly copy into dev/UAT |
| **D** | Valid unreleased dev / local environment config | Preserve in existing dev branches |
| **E** | Obsolete, conflicting, or duplicated implementation | Flagged for review |
| **F** | Unresolved discrepancy requiring decision | Escalated in [`DEVELOPMENT_BACKLOG.md`](./DEVELOPMENT_BACKLOG.md) |

---

## 2. Three-Way Comparison: UAT vs Production vs Development

In **all three** repositories, **Production is a strict fast-forward descendant of UAT** (`UAT-only commits = 0`).

### 2.1 Backend (`htt-flutter`)
- **UAT:** `aws-staging-migration-uat` @ `13f0183`
- **Production:** `aws-staging-migration` @ `20303f7` (`15` files changed beyond `13f0183`)
- **Pre-Reconcile Dev:** `origin/local-testing` @ `cba761f` (older than both `13f0183` and `20303f7`, missing RC4.4 commerce/legal/club/social/recommendation modules + Series fix)
- **Reconciled Dev:** `local-testing` @ `15227de` (merge of `20303f7` into `cba761f`)

| Changed File / Area | Origin Delta | Class | Functional Impact | Reconciliation Status |
|---|---|---|---|---|
| `routers/series.py`, `main.py` (`/api/v1/series`), `repositories/community_compat.py` (`series_*`), `tests/test_series_production.py` | UAT -> PROD | **A** | Adds 8 Series API endpoints (`GET /api/v1/series`, `/api/v1/series/`, `/api/v1/series/{program_id}`, admin CRUD `/admin/*`). **Missing in UAT `13f0183` and old dev `cba761f`.** | **Integrated in `15227de`** |
| `auth_deps.py` (`_legacy_owner`) | UAT -> PROD | **C** | Gates Supabase `_legacy_owner()` fallback strictly on `APP_ENV == "production"`. | **Integrated in `15227de`** |
| `lambda_handlers/executor.py`, `services/chia_rotation_provisioning.py`, `services/chia_rotation_store.py`, `migrations/20261026_chia_deterministic_reservation_PROPOSED.sql`, `tests/test_chia_*.py` | UAT -> PROD | **C / F** | CHIA canary routing & existing-principal adoption hardening; `.sql` file remains named `*_PROPOSED.sql`. | **Integrated in `15227de`**; `_PROPOSED.sql` flagged for DBA review |
| `ecs-task-definition.json`, `.github/workflows/deploy-production.yml` | UAT -> PROD | **C** | Production ECS env & `build_only` workflow option. | **Preserved** (`local` runs `.env`, never prod secrets) |
| `tests/test_ucge_phase1.py`, `tests/test_rc3_p0_refund_and_provenance_hardening.py` | UAT -> PROD | **A** | Test determinism fixes. | **Integrated in `15227de`** |
| `routers/*.py` (`31` modules), `commerce_integrations/*`, `migrations/sql/*20261218..19*` | Old Dev `cba761f` -> PROD `20303f7` | **A** | Brings `local-testing` up to date with `133` RC4.4 endpoints + `8` Series endpoints. | **Integrated in `15227de`** (`git diff 20303f7 15227de -- main.py routers/ commerce_integrations/ services/` = **0 lines**) |
| `mind-mirrors/*.{mov,mp4,mp3}` (`20` binary media fixtures) | Dev-only in `15227de` | **D** | Local media fixtures present in `local-testing` (`15227de`), absent in PROD (`20303f7`). | **Preserved in `15227de`** |

### 2.2 Web Admin (`learn-hub`)
- **UAT:** `uat/moderation-portal` @ `1cc0f84`
- **Production:** `release/admin-production-33` @ `8ff1b39` (`9` files changed beyond `1cc0f84`)
- **Pre-Reconcile Dev:** `origin/local_testing` @ `4b017b5` (missing RC4.4 Admin panels)
- **Reconciled Dev:** `local_testing` @ `273c5f1` (merge of `1cc0f84` into `4b017b5`, resolving `src/pages/Admin.tsx` conflict)

| Changed File / Area | Origin Delta | Class | Functional Impact | Reconciliation Status |
|---|---|---|---|---|
| `PRODUCTION-ADMIN.md`, `production.config.ts`, `scripts/build-production-admin.mjs`, `src/ProductionApp.tsx`, `src/pages/ProductionAuth.tsx`, `src/production.tsx`, stripped `index.html`, `package.json` (`build:production`), `public/robots.txt` | UAT -> PROD (`8ff1b39`) | **C** | Production-only isolated auth portal build (`ProductionAuth` / `ProductionApp`) replacing dev/UAT login shell. | **Deliberately excluded from `local_testing`** (`git diff 8ff1b39 273c5f1` affects **only** those 9 Prod-wrapper files) |
| `src/components/admin/{ClubEcosystemPanel,LegalPolicyManagerPanel,recommendations/*,trek/*}`, `src/components/commerce-ops/*`, `src/App.tsx`, `src/components/ProtectedRoute.tsx` | Old Dev `4b017b5` -> `1cc0f84` | **A / D** | Adds all UAT/PROD functional Admin panels + Commerce Ops into `local_testing`. | **Integrated in `273c5f1`** |

### 2.3 Flutter App (`Health-Tribe-App`)
- **UAT:** `uat/android-sign-26` @ `336dc80`
- **Production:** `release/android-sign-33` @ `a97afd0` (`1` file changed beyond `336dc80`)
- **Pre-Reconcile Dev:** `origin/aws-production-migration` @ `091ea8c`
- **Reconciled Dev:** `aws-production-migration` @ `edfdfb4` (fast-forward to `336dc80` + local safety config commit `edfdfb4`)

| Changed File / Area | Origin Delta | Class | Functional Impact | Reconciliation Status |
|---|---|---|---|---|
| `.github/workflows/sign-production-33.yml` | UAT -> PROD (`a97afd0`) | **C** | Production Play signing workflow (`android-sign-33`). All Dart/native code is **100% identical** between UAT (`336dc80`) and PROD (`a97afd0`). | **Excluded**; UAT/dev retains `.github/workflows/sign-uat-26.yml` |
| `.gitignore`, `lib/core/config/env.dart`, `lib/core/constants/api_endpoints.dart` (gitignored), `test/api_environment_test.dart` | `336dc80` -> `edfdfb4` | **D** | Restores `Env.validateApiBaseUrl()` + `isStaging`, untracks/gitignores `api_endpoints.dart` (recreatable cleanly from tracked `api_endpoints.example.dart`), and aligns `api_environment_test.dart`. | **Committed in `edfdfb4`** (`17/17` tests pass) |

---

## 3. Mandatory Backend Router & API Audit (Exact Count Reconciliation)

Full route matrix: [`API_AND_ROUTER_INVENTORY.csv`](./API_AND_ROUTER_INVENTORY.csv).

### 3.1 Count Reconciliation (`1,521` vs `1,264` vs `1,258`)
- **`1,521` CSV rows:** Unique **`HTTP Method + Path`** operations registered in FastAPI on `local-testing` (`15227de`) with all integration feature flags enabled (`HT_SUPPORT_INTEGRATION_ENABLED=1`, `HT_SHOPIFY_INTEGRATION_ENABLED=1`, `HT_COMMERCE_OPS_ENABLED=1`, `HT_UNIWARE_ENABLED=1`, `HT_SHIPROCKET_WRITES_ENABLED=1`, `HT_SHIPROCKET_COD_ENABLED=1`, `HT_UNIFIED_WORKERS_ENABLED=1`). Some paths support multiple HTTP methods (e.g., `GET`/`PUT` `/local-media/...`, `GET`/`POST`/`PUT`/`DELETE`).
- **`1,264` distinct runtime paths (in CSV):** Deduplicating HTTP methods across the `1,521` operations (and normalizing FastAPI `:path` converters) yields **`1,264`** unique registered paths at runtime.
- **`1,258` OpenAPI-visible paths (`all flags=1`):** Exactly **`6`** runtime paths are intentionally hidden from OpenAPI via `include_in_schema=False`:
  1. `/api/bug-reports/screenshots/file/{object_path}`
  2. `/api/debug/admin-check`
  3. `/api/health/documents/file/{object_path}`
  4. `/api/v1/media/{source_bucket}/{object_path}`
  5. `/local-media/{source_bucket}/{object_path}`
  6. `/swagger`

### 3.2 Availability by Release Tier & Production Feature Flags

| Category / Flag (`ecs-task-definition.json` @ `20303f7`) | Registered Method+Path Ops | Production ECS State (`20303f7`) | Reconciled Dev (`15227de`, all flags `=1`) | UAT (`13f0183`) |
|---|---:|---|---:|---:|
| Always-On core routers (`main.py`) | `1,253` | **Enabled** | `1,253` | `1,245` *(missing `8` Series ops)* |
| `HT_SUPPORT_INTEGRATION_ENABLED` (`/api/v1/support/*`) | `189` | **`1` (Enabled)** | `189` *(requires `support.*` DB schema)* | `189` |
| `HT_SHOPIFY_INTEGRATION_ENABLED` (`/api/v1/integration/*`) | `51` | **`1` (Enabled)** | `51` | `51` |
| **Total Production-Active Operations (`20303f7`)** | **`1,493`** | **Active in PROD** | `1,493` | `1,485` |
| `HT_COMMERCE_OPS_ENABLED` (`/api/v1/commerce-ops/*`) | `17` | **`0` (Gated OFF)** | `17` | `17` (`flag-gated`) |
| `HT_UNIWARE_ENABLED` (`/api/uniware/*`) | `10` | **`0` (Gated OFF)** | `10` | `10` (`flag-gated`) |
| `HT_COMMERCE_OPS_ENABLED / HT_SHIPROCKET_WRITES_ENABLED` (`shipping_webhook`) | `1` | **`0` (Gated OFF)** | `1` | `1` (`flag-gated`) |
| **All-Flags-Enabled Total (`API_AND_ROUTER_INVENTORY.csv`)** | **`1,521`** | `1,493` active / `28` off | **`1,521`** | **`1,513`** *(in CSV; exact `-8` Series)* |

> **Reconciliation Note (`1,513` CSV UAT ops vs earlier `1,502` static AST figure):** Early AST-only scanning of top-level `@router` decorators counted `1,502` UAT operations because `11` UAT endpoints are either inline `@app.*` decorators in `main.py` (`/` `/swagger`, `/api-docs`, `/API.md`, `/api/metadata/goals`, `/api/metadata/levels`, `/api/debug/admin-check`, `GET`/`PUT` `/local-media/{source_bucket}/{object_path:path}` = `9`), `add_api_route` (`GET /api/nutrition/meal-activity/your-activity` in `routers/nutrition_meals.py` = `1`), or nested `POST /api/commerce/logistics/events/{endpoint_id}` (`commerce_integrations/shipping_webhook.py` = `1`). All `11` were directly verified in `13f0183` via `git show`, bringing UAT (`13f0183`) to **`1,513`** (`1,521 - 8` Production Series routes). Also note with `HT_SUPPORT_INTEGRATION_ENABLED=0` and commerce flags `=1` locally, OpenAPI exposes `1,096` paths (`1,325` OpenAPI operations), because enabling `HT_SUPPORT_INTEGRATION_ENABLED=1` adds `162` OpenAPI paths (`189` operations) -> `1,096 + 162 = 1,258` OpenAPI paths!

**Verified UAT -> PROD Missing Router Bug:** `routers/series.py` + `app.include_router(series_router, prefix="/api/v1/series")` (`8` operations) was missing in UAT `13f0183` and pre-reconcile Dev `cba761f`. Restored in PROD `20303f7` and reconciled into `local-testing` (`15227de`).

---

## 4. Cross-Component Compatibility Findings (Prioritized Backlog)

| Consumer File | Endpoint / Action Called | Backend Status (`15227de`) | Classification | Status |
|---|---|---|---|---|
| **Admin:** `canonical_repositories/admin/src/components/expert/ProgramSessionManager.tsx:126` | `PUT /api/programs/mark-complete/${participantId}` | **MISSING** in `routers/programs.py` | **F** (`GAP-01`) | Preserved in backlog |
| **Flutter App:** `canonical_repositories/app/lib/features/challenges/services/challenges_repository.dart:483` & `lib/features/rewards/services/tribe_rewards_service.dart:23` | `POST /api/v1/gamification/award` | **MISSING** in `routers/xp.py` (non-fatal; caught locally) | **F** (`GAP-02`) | Preserved in backlog |
| **Flutter App:** `canonical_repositories/app/lib/core/services/api_service.dart:320` | String check references `/api/messaging/verify-otp` alongside `/api/auth/verify-otp` | Backend mounts `/api/messaging/otp/verify` & `/api/auth/verify-otp` | **E** (`GAP-03`) | Preserved in backlog |
| **Admin:** `canonical_repositories/admin/src/services/commerceUnifiedOps.ts` | `/api/v1/commerce-ops/*`, `/api/uniware/*` | Mounted only when `HT_COMMERCE_OPS_ENABLED=1` / `HT_UNIWARE_ENABLED=1` (**`0` in Prod ECS**) | **D** | Enable flags locally when testing OMS |
| **Backend:** `migrations/sql/20261219_14_rc4_4_policy_billing_and_otp_hardening.sql` | 8 Legal Policy docs (`/api/legal/*`, `/api/admin/legal/*`) | Seeded as `DRAFT` (not `PUBLISHED`) | **F** | Pending legal copy & publish |

---

## 5. Local Reconciliation Commits (`0` Remote Pushes Performed)

1. **Backend (`local-testing`):** `cba761f` -> `15227de` (`Merge Production aws-staging-migration (20303f7) functional baseline into local-testing`).
2. **Admin (`local_testing`):** `4b017b5` -> `273c5f1` (`Merge UAT/Production 1cc0f84 feature baseline into local_testing`).
3. **Flutter App (`aws-production-migration`):** `091ea8c` -> `336dc80` -> `edfdfb4` (`chore(config): enforce Env.validateApiBaseUrl and gitignore local api_endpoints.dart`).
4. **Root Workspace (`main`):** `1bcfbef4` -> `1e48ff8d` (`chore(cleanup): remove redundant legacy handover bundles, backups, and pre-canonical app copies`).
