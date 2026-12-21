# HEALTH TRIBE — DEVELOPMENT BACKLOG & ESCALATED DECISIONS

**Last Verified:** 2026-12-20  
**Scope:** Prioritized compatibility gaps (`GAP-01`..`GAP-03`), unresolved reconciliations (Class E/F), baseline failures, and pending release gates identified during consolidation. **Do not start implementing these fixes during handover closure.**

---

## 1. Prioritized Cross-Component Compatibility Backlog (`GAP-01`..`GAP-03`)

| Priority | ID | Area | Gap & Source Evidence | Recommended Resolution |
|---|---|---|---|---|
| **P1** | **GAP-01** *(Class F)* | **Web Admin -> Backend (`programs`)** | `canonical_repositories/admin/src/components/expert/ProgramSessionManager.tsx:126` calls `PUT /api/programs/mark-complete/${participantId}`, which is **missing** from `canonical_repositories/backend/routers/programs.py`. | Confirm whether endpoint belongs in `routers/programs.py` or Admin caller should use an existing completion endpoint. |
| **P2** | **GAP-02** *(Class F)* | **Flutter App -> Backend (`xp` / `gamification`)** | `canonical_repositories/app/lib/features/challenges/services/challenges_repository.dart:483` & `lib/features/rewards/services/tribe_rewards_service.dart:23` call `POST /api/v1/gamification/award`, which is **missing** from `routers/xp.py` (currently non-fatal; swallowed in `catch`). | Implement route or remove client call after verifying server-side XP award ownership. |
| **P3** | **GAP-03** *(Class E)* | **Flutter App -> Backend (`otp`)** | `canonical_repositories/app/lib/core/services/api_service.dart:320` references stale string `/api/messaging/verify-otp` alongside `/api/auth/verify-otp`; backend mounts `/api/messaging/otp/verify` and `/api/auth/verify-otp`. | Clean up stale `/api/messaging/verify-otp` string check in `api_service.dart`. |

---

## 2. Production Rollout & Governance Gates (Implemented in Code, Pending Operations)

1. **UAT Missing Router Fix (`routers/series.py`) — PENDING UAT PROMOTION:**
   - UAT (`aws-staging-migration-uat` @ `13f0183`) lacks the `8` `/api/v1/series*` endpoints fixed in Production (`20303f7`) and merged into `local-testing` (`15227de`). Promote via approved release process.
2. **Feature-Flag Disabled Production Modules (`ecs-task-definition.json` @ `20303f7`):**
   - `HT_COMMERCE_OPS_ENABLED=0`, `HT_UNIWARE_ENABLED=0`, `HT_UNIFIED_WORKERS_ENABLED=0`, `HT_SHIPROCKET_WRITES_ENABLED=0`, `HT_SHIPROCKET_COD_ENABLED=0` -> Commerce Ops & Uniware/Shiprocket live writes (`28` backend operations) remain gated OFF in Production ECS (`1,493` active vs `1,521` all-flags total).
   - `HT_NATIVE_BILLING_PRODUCTION_ENABLED=0`, `HT_APPLE_BILLING_ENABLED=0`, `HT_GOOGLE_BILLING_ENABLED=0`, `SELLER_APP_SUBMISSION_ENABLED=false` -> Native billing and public seller submission remain gated OFF in Production ECS.
3. **Legal Documents (`DRAFT` State):**
   - `canonical_repositories/backend/migrations/sql/20261219_14_rc4_4_policy_billing_and_otp_hardening.sql` seeds **8** canonical Legal documents as `DRAFT` (not `PUBLISHED`). Finalize legal copy and publish through the maker-checker Legal workflow.
4. **CHIA Migration Naming (`_PROPOSED.sql`):**
   - `canonical_repositories/backend/migrations/20261026_chia_deterministic_reservation_PROPOSED.sql` is committed in Production (`20303f7`) and `local-testing` (`15227de`) with `_PROPOSED` suffix; DBA review required to finalize migration manifest alignment.
5. **Periodic Media Erasure Worker:**
   - `canonical_repositories/backend/memory.md` notes `process_pending_media_erasures()` still needs periodic cron/worker scheduling in staging/production ECS.

---

## 3. Baseline Test, Tooling & Synchronization Items

| Item | Component | Current State | Required Action |
|---|---|---|---|
| **Local Test Database Choice** | Backend | `healthtribe_test` has only `21` `public` tables (`0` writes). `healthtribe_rc4_4_fresh_mig_test` (`392` tables) passed `36` RC4.4/UCGE/RC3/Legal/OTP DB tests, but lacks `admin_access.employees`, `public.series_programs`, and still has legacy unique index `uq_ci_connections_one_active_per_seller` (causing `26` H2A multi-provider failures + `2` `admin_access` failures). | Request approval to bootstrap a clean disposable DB using `migrations/uat/ci/htpostgres17_baseline_schema.sql` + `migrations/CANONICAL_POST_MANIFEST_ORDER.json` for full CI-equivalent DB regression runs. |
| **Flutter Baseline Failures (`-x dev_flavor`)** | Flutter App | `2` pre-existing test/code failures (`run_v2_closure_and_screenshots_test.dart`, `klik_challenge_persistence_test.dart:477`) + `1` env failure without `--dart-define=FLAVOR=dev` (`official_challenge_overview_test.dart`) + `2` live QA backend skips (`:8765`, `HT_TEST_BACKEND_URL`). | Fix `saveCompleteMeal` `FormatException` test and `Fitness overview` source badge test in dedicated sprint; pass `--no-pub --dart-define=FLAVOR=dev` in local test runs. |
| **Apple SDK Warning `ITMS-90725` (April 2027)** | Flutter App (iOS) | Current App Store Connect uploads build with Xcode `26.6` (`17F113`) / iOS `26.5` SDK. Apple emits non-blocking warning `ITMS-90725`: starting April 2027, iOS and iPadOS uploads must use iOS `27` SDK or later (Xcode `27`+). | Schedule macOS / Xcode `27`+ upgrade before April 2027 (no immediate upgrade required for current `1.0.28` releases). |
| **Android & Physical iPhone Verification** | Flutter App | Android SDK is absent on current macOS host (`sign-uat-26.yml` / `sign-production-33.yml` build AABs via GitHub Actions); physical iPhone UAT (`IPHONE_UAT_RUNBOOK.md`) awaits connected device. | Run Android CI/workstation build and schedule device UAT in next release window. |
