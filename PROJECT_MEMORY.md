# PROJECT MEMORY — HEALTH TRIBE GULP FINAL SECURITY, CONFIGURATION & NATIVE UAT CLOSURE

**Updated:** 2026-12-18T12:30+05:30  
**Repositories & Release Candidate (`rc/gulp-security-uat-closure-20261218`):**
- Canonical Backend (`canonical_repositories/backend`, branch `integrate/canonical-full-stack-closure`): **`6fa79e0`** (from accepted Gulp baseline `20dc606`, pre-Gulp `0b60d24`).
- Canonical Flutter App (`canonical_repositories/app`, branch `fix/p0-ai-quality-regression`): **`6435a47`** (from accepted Gulp baseline `fb24e34`, pre-Gulp `9e46930`); release-flavor dev build (`--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8891`) installed in-place on `Admin’s iPhone` (`43922FE0-1D3C-56AE-921E-F9B285256AD8`, `com.healthtribe.app`, `databaseSequenceNumber: 9820`, preserving existing device data).
- Canonical Web Admin (`canonical_repositories/admin`, branch `integrate/stage5-final-admin`): **`a0397e4`** (from accepted Gulp baseline `9effac2`, pre-Gulp `4644516`), Vite running at `http://127.0.0.1:4176/` (`VITE_API_BASE_URL=http://127.0.0.1:8891`).
- Live Canonical Backend: `0.0.0.0:8891` (`http://192.168.1.16:8891`) on PG17 `healthtribe_canonical_final_test` with `ENABLE_TEST_LOGIN=true`, `TEST_PHONE_NUMBERS="*"`, `TEST_OTP="123456"`, and `GULP_ENABLE_QA_SIMULATION` intentionally **unset** (live simulation fails closed `403`).
- Agent 1 Isolation Preserved: QA ports `8765`, `4173`, `4175` and `healthtribe_test` untouched; Windows Shopify branches untouched; zero remote pushes or AWS/staging/prod writes.

## Key Security, Config & Notification Closure State (`rc/gulp-security-uat-closure-20261218`)
1. **Migration (`20261218_02_gulp_security_hardening.sql` / `_down.sql`):** Adds `clinician_limit_authoritative`, `clinician_limit_set_by`, `clinician_limit_updated_at`, `widget_verified_device_id`, `widget_evidence_meta` (`gulp_hydration_profiles`) and `is_simulated`, `simulated_at`, `last_revalidated_at` (`gulp_task_qualifications`). Verified `_down.sql` -> `_up.sql` in isolated PG17 DB.
2. **Settlement & Campaign Security (`services/gulp_hydration_service.py`, `schemas/hydration.py`):** `retry_failed_settlement()` enforces `FOR UPDATE` row locks + 11 preconditions; `_fetch_live_campaign()` strictly queries `status = 'PUBLISHED'`; QA `SIMULATED_ONLY` requires explicit `APP_ENV` + `GULP_ENABLE_QA_SIMULATION=true` and writes `sim:gulp:` (`award_count=0`, `PENDING_VERIFICATION`); `web` platform bypass removed; `max_awards_per_user: Literal[1] = 1`; `membership_tiers` queries `public.silver_club_memberships`; `1 Gold = 1,000 Silver = INR 1` preserved; `rewards_payout_enabled = false` & `alerts.enabled = false` in seeded `v1`.
3. **Widget Binding & Clinician Limits:** Generic `"gulp"`/`"hydration"` identifiers removed (`TRUSTED_WIDGET_IDENTIFIERS_BY_PLATFORM` -> `healthtribehydrationwidget` on iOS, `com.healthtribe.app.hydrationwidgetprovider` on Android); requires `device_id`, `installed_widget_details`, and 6h/24h freshness TTL; `widget_reliability_note` discloses OS point-in-time snapshot limitation; `PUT /api/admin/stage3/gulp/users/{target_user_id}/clinician-limit` enforces authoritative fluid caps that client `PUT /api/hydration/goal` cannot raise/disable.
4. **Shared Notification Consolidation (`host_external_notification_inventory.dart`, `gulp_reminder_scheduler.dart`):** Gulp IDs `650000..650999` integrated with OS permission checks/revocation, 60-pending budget, 20-min cross-module spacing, Stage 3 quiet hours, Admin priority/templates, `NavigationIntentResolver` allowlisted CTA, and resume/day/tz rollover.
5. **Post-Closure Verified Suites:**
   - Backend Security & Core PG17 Regression (8 suites): `39/39` passed (`pytest`)
   - Cognito OTP Mobile Behavior (`LOCAL_AUTH_ENABLED=false`): `10/10` + 3 subtests passed (`pytest`)
   - Flutter Analyze (`lib/features/hydration` + Stage 4/Engagement bindings): `0` issues (`No issues found!`)
   - Flutter App Regression (15 suites `-j 1 FLAVOR=dev`): `121/121` passed
   - Flutter Packages: `healthtribe_engagement` (`80/80`), `healthtribe_care_intelligence` (`62/62`)
   - Web Admin: `tsc --noEmit`, Vitest `13 files / 85 tests` passed, Vite production build succeeded
   - Playwright Live Browser E2E (`http://127.0.0.1:4176` + `http://192.168.1.16:8891`): Draft -> Review -> Publish `v2` & Flutter `/api/hydration/state` Silver/Gold sync (`0` pageErrors, `0` HTTP 5xx, `0` Gulp errors)
   - Prior Closure Section F Finding: `routers/tribes.py` (`join_tribe`), `support_integration.py` (`FOOD_SAFETY` P0), Stage 4 widgets & Engagement verified existing; no standalone floating personal Tribe mascot exists on `klik_insight_page.dart` (documented in `REMAINING_GAPS_AND_OWNERSHIP.md`).
