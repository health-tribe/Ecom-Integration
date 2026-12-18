# PROJECT MEMORY — HEALTH TRIBE TRIBE PERSONALISATION, YAP MASCOT & FINAL HARDENING

**Updated:** 2026-12-18T16:56+05:30  
**Release Candidate Tag:** `rc/tribe-yap-final-hardening-20261218`  
**Prior Baseline:** `rc/tribe-personalisation-yap-mascot-20261218` (`975cb82` backend, `9a49760` app, `0ac146b` admin)  

## Canonical Repositories (Local Only — Zero Remote Pushes)
- **Backend** (`canonical_repositories/backend`, branch `integrate/canonical-full-stack-closure`): `975cb82` -> `24c92cf` -> `f7270e3` (+ updated `memory.md`).
- **Flutter App** (`canonical_repositories/app`, branch `fix/p0-ai-quality-regression`): `9a49760` -> `06f0fdd`; rebuilt `build/ios/iphoneos/Runner.app` (`217.7MB`, `FLAVOR=dev`, `API_BASE_URL=http://192.168.1.16:8891`) installed in-place on `Admin’s iPhone` (`43922FE0-1D3C-56AE-921E-F9B285256AD8`, `com.healthtribe.app`, preserving device data).
- **Web Admin** (`canonical_repositories/admin`, branch `integrate/stage5-final-admin`): `0ac146b` -> `d5c3927` (+ updated `memory.md`).
- **Agent 2 Boundary Preserved:** Zero edits to native widgets, Live Activities, or notification scheduler files.

## Hardening Fixes Completed & Verified (2026-12-18)
1. **Tribe Personalisation Separation & Switching Lock:**
   - Removed `tribe_members` inserts and `tribes.member_count` increments from `repositories/tribe_personalisation.py::confirm_personal_tribe()` so personal archetype confirmation updates `public.profiles` only; hardened legacy `POST /api/tribes/{tribe_id}/join` (`HTTP 409`) to block personal Tribe switching. Verified PG17 `healthtribe_canonical_final_test` has `175` total profiles, `0` unconfirmed auto-assignments, and `0` synthetic archetype community memberships.
2. **Account Isolation, Privacy & Cohort Boundaries:**
   - Flutter `TribePersonalisationNotifier` now validates `(startUid, _requestEpoch)` across async `confirmPersonalTribe`, refresh, and cache hydration without post-`reset()` `ApiService.userId` fallbacks; removed global `user_tribe` / `user_tribe_id` keys across provider, onboarding screens, and `AuthSwitchGate` in favor of `user_tribe_<accountId>`.
   - Backend member/story discovery reuses canonical `_ensure_public_handle`, enforces `is_private` (owner or accepted buddy only), `is_hidden_from_search`, `user_blocks`, and rejects cross-archetype cohort probing (`HTTP 403`).
3. **Pre-Pagination SQL Challenge Filters & Fail-Closed Config:**
   - Moved Tribe challenge matching into SQL `WHERE` before `LIMIT/OFFSET` inside `repositories/challenges.py::list_available_official_challenges` (and fixed `a.activity_code` / `a.activity_name` column references caught during testing); replaced 100-row Python loops in Stories discovery with bounded SQL `list_same_tribe_stories()`.
   - Converted backend (`_get_tribe_runtime_mascot_config`), Flutter (`TribeMascotRuntimeConfig.fromJson` + `MyTribeScreen` hiding discovery cards when disabled), and Admin (`TribesManager.tsx`) to fail **closed** (`=== true` / `== true` / `is True`).
   - Reconciled `API_CONTRACT_REGISTRY.json` against live `OPENAPI_IMPLEMENTED.json` (`1,070` paths): `POST /api/tribes/personal/confirm` uses `PersonalTribeConfirmReq (archetype_key, tribe_id)` and Admin Stage 3 controls live on `/api/admin/stage3/personalization`.
4. **YAP Turn-Scoped State & Regressions:**
   - Updated `VoiceLoggingSheet._syncYapMascotState()` to evaluate active session state + latest AI turn only (preventing historical errors or completed confirmation cards from pinning YAP).
   - **Verified Checks:** Backend `48/48` (Tribe/Social/Buddy/Stage 3) + `29/29` (Trek/Running/KliK/Media); Flutter `flutter analyze` (`0 issues`) + `80/80` across 12 AI/YAP/Nutrition/Tribe/Social suites; Admin `tsc` (`0 errors`) + `88/88` Vitest + `vite build`.
   - **Pre-Existing Exceptions Reproduced & Classified:** `onboarding_unification_test.dart:256` (2 `'kcal'` widgets in `KlikInsightPage`), `test_moderation_1d_stage3.py::test_story_media_guard_resolves_legacy_evidence_before_s3_signature` (`trek-pins/` guard ordering `1513 < 1093`), `test_w1_currency_valuation.py` (safety guard expects `healthtribe_test`), `running_meal_widget_w2_test.dart` (`1.10%` macOS/Linux Skia golden diff).
   - **Pending:** Live Gemini (`gemini-flash-latest`) hit upstream `504 DEADLINE_EXCEEDED` -> honest `HTTP 503 retryable:true` (`PENDING_LIVE_PROVIDER_VERIFICATION`); physical iPhone founder UAT (`PENDING_FOUNDER_UAT`).
