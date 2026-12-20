# HEALTH TRIBE — CANONICAL MASTER MEMORY & BASELINE HANDOVER

**Last Consolidated:** 2026-12-20 (Final Closure: All 4 repositories synchronized on existing development branches)  
**Workspace Root:** Repository `https://github.com/health-tribe/Ecom-Integration.git` (`main` @ `d8642d88` + final handover docs commit) containing three submodules under `canonical_repositories/`  
**Canonical Principle:** Production (`20303f7`, `8ff1b39`, `a97afd0`) is the **canonical functional baseline**. UAT and Production commits were verified against GitHub (`0` remote advances on any release branch), reconciled into existing development branches, **0** new branches created, **0** UAT/PROD pushes performed, **0** deployments triggered, **0** DB schema mutations performed, and **~45.9 GiB** disk space recovered (`52 GiB` free on `/`).

---

## 1. Component Readiness & Sync Decisions

| Component | Readiness & Sync Status | Summary & Exact Next Action |
|---|---|---|
| **Backend (`canonical_repositories/backend` / `local-testing` @ `5cad837`)** | **READY WITH LIMITATIONS — SYNCHRONIZED (`local == remote`)** | **Reason:** Synchronized to `origin/local-testing` (`cba761f -> 15227de -> 5cad837`); 100% source-aligned with Production `20303f7` (`8` Series endpoints restored + `133` RC4.4 endpoints integrated), `main.app` imports cleanly (`1,521` all-flag ops / `1,264` runtime paths / `1,258` OpenAPI paths; UAT = `1,513`), `125` non-DB unit/CHIA/AWS/OTP tests pass, offline commerce passes (`22` pass / `34` skip), and `36` RC4.4/UCGE/RC3/Legal/OTP DB tests pass on `healthtribe_rc4_4_fresh_mig_test`. **Limitation:** `healthtribe_test` has `21` tables (`0` writes); `healthtribe_rc4_4_fresh_mig_test` lacks `admin_access.employees`, `public.series_programs`, and clean `_13` index state; `8` Legal docs are `DRAFT` and `COMMERCE_OPS`/`UNIWARE`/`NATIVE_BILLING` flags are `0` in Prod ECS. **Next Action:** Bootstrap CI-equivalent local test DB when approved and schedule `routers/series.py` UAT promotion. |
| **Web Admin (`canonical_repositories/admin` / `local_testing` @ `5091211`)** | **READY WITH LIMITATIONS — SYNCHRONIZED (`local == remote`)** | **Reason:** Read-only AWS Amplify check (`dioz40hpm5w12`, `ap-south-1`) verified `0` auto-build triggers on `local_testing`; pushed cleanly (`4b017b5 -> 273c5f1 -> 5091211`). Preserves dev/UAT `vite build`, `tsc` (`0` errors), `vitest` (`165/165` pass), `npm run build` (`174` PWA entries), and `/support-admin/*`. **Limitation:** `GAP-01` (`ProgramSessionManager.tsx:126` calls missing `PUT /api/programs/mark-complete/{participantId}`). **Next Action:** Resolve `GAP-01` in next feature sprint. |
| **Flutter App (`canonical_repositories/app` / `aws-production-migration` @ `ee33271`)** | **READY WITH LIMITATIONS — SYNCHRONIZED (`local == remote`)** | **Reason:** Synchronized to `origin/aws-production-migration` (`091ea8c -> 336dc80 -> edfdfb4 -> ee33271`); aligned with UAT/PROD code, `Env.validateApiBaseUrl()` + gitignored recreatable `api_endpoints.dart` (`FLAVOR=dev` blocks silent Production fallback), `pubspec.lock` clean, `flutter analyze` (`0`), `api_environment_test` (`17/17`), `-t dev_flavor` (`28/28`). **Limitation:** `-x dev_flavor` has `2` pre-existing failures + `1` `ApiConstants.normalizeMediaUrl` dev-origin failure + `2` `:8765` skips; `GAP-02` & `GAP-03` in backlog; Android SDK absent on macOS host; physical iPhone UAT pending. **Next Action:** Schedule defect/test sprint + Android CI / iPhone UAT. |
| **Root & Cross-Component (`Ecom-Integration/main`)** | **READY WITH LIMITATIONS — SYNCHRONIZED (`local == remote`)** | **Reason:** Cleanup (`1e48ff8d`), consolidated `qa_tools/qa_server/` (`14/14` tests pass + `wallet_currency_contract_test.py` OK), updated `.gitmodules` & submodule pointers (`d8642d88`), and handover docs committed & pushed to `origin/main`. Standalone suites green (`uniware_shiprocket` `132/132`, `customer_support` `200/200`, `shopify` offline `148/148`). **Limitation:** `GAP-01..03` and CI-bootstrapped test DB remain pending in `DEVELOPMENT_BACKLOG.md`. |

---

## 2. Canonical Document Map (Portable Single Source of Truth)

| Document | Purpose |
|---|---|
| [`REPOSITORY_BASELINE.md`](./REPOSITORY_BASELINE.md) | Relative paths, GitHub URLs, dev/UAT/PROD hashes (`0` remote advances), submodule gitlink warning, standalone necessity, CI trigger audit |
| [`RELEASE_RECONCILIATION.md`](./RELEASE_RECONCILIATION.md) | Three-way UAT vs PROD vs Dev diff, Class A–F breakdown, `1,521`/`1,264`/`1,258` route count reconciliation, `GAP-01..03` |
| [`API_AND_ROUTER_INVENTORY.csv`](./API_AND_ROUTER_INVENTORY.csv) | `1,521` HTTP method+path rows (`1,264` paths / `1,258` OpenAPI) comparing UAT, PROD, Pre-Reconcile Dev, and Reconciled Dev |
| [`DEVELOPMENT_SETUP.md`](./DEVELOPMENT_SETUP.md) | Portable setup (`Python 3.12.16`, `Node v20.20.2`, `Flutter 3.44.6`, `Postgres 17.11`), `api_endpoints.example.dart`, safe DB recommendation (`healthtribe_rc4_4_fresh_mig_test`) |
| [`TEST_BASELINE.md`](./TEST_BASELINE.md) | Post-reconciliation test baselines (including `132/132` Uniware/Shiprocket, `200/200` Support, `165/165` Admin, Flutter `-t/-x dev_flavor`), DB write audit (`0` mutations) |
| [`DEVELOPMENT_BACKLOG.md`](./DEVELOPMENT_BACKLOG.md) | Prioritized `GAP-01..03` (deferred), disabled Prod ECS flags, Legal `DRAFT` docs, `PROPOSED` SQL, and DB/device approvals |
| [`RELEASE_SOP.md`](./RELEASE_SOP.md) | Pre/post-task workflow, Admin Prod vs UAT build isolation, **4-step safe push sequence**, safety prohibitions, and rollback policy |
| [`CLEANUP_REPORT.md`](./CLEANUP_REPORT.md) | Storage cleanup log (`6.1 GiB -> 52 GiB` free), removed scopes `1–4`, retained standalone package justification |
| [`DESIGN_AND_METHODOLOGY_HANDOVER.md`](./DESIGN_AND_METHODOLOGY_HANDOVER.md) | Supplementary Figma (`G4mbhkDGnL0x50vlNR5MmI`), FigJam (`coxhDtMBHHY7pvY0rfvIg9`), Phases A–G workflow & validation standards *(2026-12-20)* |

Component-level references (keep updated on component changes):
- Backend: [`canonical_repositories/backend/memory.md`](./canonical_repositories/backend/memory.md), [`canonical_repositories/backend/README.md`](./canonical_repositories/backend/README.md)
- Admin: [`canonical_repositories/admin/AGENTS.md`](./canonical_repositories/admin/AGENTS.md), [`canonical_repositories/admin/memory.md`](./canonical_repositories/admin/memory.md)
- Flutter App: [`canonical_repositories/app/memory.md`](./canonical_repositories/app/memory.md), [`canonical_repositories/app/API.md`](./canonical_repositories/app/API.md), [`canonical_repositories/app/FLUTTER_API_NAVIGATION_GUIDE.md`](./canonical_repositories/app/FLUTTER_API_NAVIGATION_GUIDE.md), [`canonical_repositories/app/TODO.md`](./canonical_repositories/app/TODO.md)

---

## 3. Verification Status by Tier

| Tier | Verified Scope |
|---|---|
| **Production-Verified (Deployed Ref)** | Backend `aws-staging-migration` @ `20303f7` (`routers/series.py`, CHIA canary fixes, ECS flags `HT_SUPPORT=1`, `HT_SHOPIFY=1`, `DISCOVER_PRODUCTS=true`, `COMMERCE_OPS/UNIWARE/NATIVE_BILLING=0`), Admin `release/admin-production-33` @ `8ff1b39` (`ProductionApp`), Flutter `release/android-sign-33` @ `a97afd0` (`sign-production-33.yml`). |
| **UAT-Verified (Deployed Ref)** | Backend `aws-staging-migration-uat` @ `13f0183` *(missing `/api/v1/series*`)*, Admin `uat/moderation-portal` @ `1cc0f84`, Flutter `uat/android-sign-26` @ `336dc80`. |
| **Local-Tested (Post-Reconciliation `2026-12-20`)** | Admin (`tsc` `0`, `vitest` `165/165`, `vite build`), App (`flutter analyze` `0`, `api_environment_test` `17/17`, `-t dev_flavor` `28/28`, `-x dev_flavor` `1,158` pass / `3` fail / `2` skip), Backend OpenAPI (`1,258` OpenAPI paths / `1,521` all-flag ops), non-DB/CHIA/commerce tests (`125` pass + `22` offline commerce pass), RC4.4/UCGE/RC3/Legal/OTP DB batch (`36` pass / `2` `admin_access` fail / `1` skip on `healthtribe_rc4_4_fresh_mig_test`), `qa_tools/tests` (`14/14` + `wallet_currency_contract_test` OK), `uniware_shiprocket` (`132/132`), `customer_support/tests` (`200/200`), `shopify` offline (`148/148`). |
| **Implemented, Env/Runtime-Unverified** | Full Backend DB regressions needing CI bootstrap (`admin_access.employees`, `public.series_programs`, clean `_13` index state without `uq_ci_connections_one_active_per_seller`); live AWS Cognito/S3/Razorpay/Shopify/Shiprocket calls; Android APK build; physical iPhone UAT (`IPHONE_UAT_RUNBOOK.md`). |
| **Pending Backlog / Decisions** | `GAP-01..03`, bootstrapping CI-equivalent local test DB, Legal `8` `DRAFT` docs publish, `COMMERCE_OPS`/`UNIWARE`/`NATIVE_BILLING` flag rollout, CHIA `_PROPOSED.sql`, periodic erasure worker, and `2` existing Flutter test failures. |
| **Blocked / Prohibited Actions** | Pushing/merging to UAT or Production branches; unapproved pushes or DB migrations; executing live commerce/payment/notification transactions. |
