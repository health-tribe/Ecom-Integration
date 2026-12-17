# Health Tribe — Final Regression Test Inventory (Phase 8D)

## 1. Full Repository Execution Summary

- **`flutter analyze`:** `No issues found! (ran in 11.7s)` across `lib/` and `test/`.
- **Full Test Suite Command:**
  `flutter test --reporter expanded --file-reporter json:.../scratch/full_suite_results.json`
- **Total Suites Executed:** **60 / 60** `*_test.dart` files (`0` excluded, `0` skipped files, `0` timeouts).
- **Total Non-Hidden Test Cases:** **478 / 478 PASSED** (`0` failed, `0` skipped, `0` incomplete; wall-clock elapsed **29.07s** / `29,065 ms`).

---

## 2. Per-File Test Breakdown (All 60 Suites)

| # | Test File | Passed | Failed | Skipped | Incomplete | Phase 8D Highlight |
| :---: | :--- | :---: | :---: | :---: | :---: | :--- |
| 1 | `test/account_lifecycle_gate_test.dart` | 6 | 0 | 0 | 0 | Canonical `/api/v1/account/*` fake normalization |
| 2 | `test/api_environment_test.dart` | 17 | 0 | 0 | 0 | P0.1 + Task 10.1 prod host allowlist (`api.healthtribe.co.in`) |
| 3 | `test/board_model_test.dart` | 1 | 0 | 0 | 0 | Core board model serialization |
| 4 | `test/bottomnavigation_test.dart` | 18 | 0 | 0 | 0 | Navigation & Discover shell routing |
| 5 | `test/challenge_day_check_in_test.dart` | 7 | 0 | 0 | 0 | Challenge day check-in sheet flow |
| 6 | `test/challenge_discovery_acceptance_test.dart` | 10 | 0 | 0 | 0 | Solo/buddy challenge acceptance |
| 7 | `test/challenge_hub_dynamic_test.dart` | 8 | 0 | 0 | 0 | Closed RC-04/RC-05/RC-07: SQLite FFI, meal sync, unified UI, cleanup & account isolation |
| 8 | `test/challenge_hub_unified_layout_test.dart` | 3 | 0 | 0 | 0 | Unified `ChallengeHubPage` layout |
| 9 | `test/challenge_progress_ui_test.dart` | 11 | 0 | 0 | 0 | Ongoing challenge tracker & calendar UI |
| 10 | `test/challenge_story_mapping_test.dart` | 3 | 0 | 0 | 0 | Closed RC-07: `ChallengeDetailsDrawer` current contract |
| 11 | `test/challenge_video_submission_ui_test.dart` | 13 | 0 | 0 | 0 | Closed RC-06: `ProviderScope` + navigation to `CreateStoryPage` |
| 12 | `test/challenges_coordinator_test.dart` | 19 | 0 | 0 | 0 | `ChallengesCoordinator` & `SeededChallengesRepository` |
| 13 | `test/challenges_integration_regression_test.dart` | 17 | 0 | 0 | 0 | Closed RC-04/RC-07/RC-09: E2E challenge integration & overflow fix |
| 14 | `test/compliance_test.dart` | 12 | 0 | 0 | 0 | Closed RC-08: UUID fixtures, auth overrides, unblock/pending/stale isolation |
| 15 | `test/contact_support_page_test.dart` | 1 | 0 | 0 | 0 | Contact support page rendering |
| 16 | `test/discover_challenges_cache_test.dart` | 6 | 0 | 0 | 0 | Challenges catalog caching & gating |
| 17 | `test/discover_trending_highlights_test.dart` | 9 | 0 | 0 | 0 | Discover trending highlights |
| 18 | `test/dynamic_discovery_test.dart` | 7 | 0 | 0 | 0 | Dynamic discovery & profile story lookup |
| 19 | `test/health_sync_test.dart` | 3 | 0 | 0 | 0 | Health sync step/vital normalization |
| 20 | `test/issue_reporting_settings_test.dart` | 3 | 0 | 0 | 0 | Issue reporting settings UI |
| 21 | `test/klik_camera_capture_flow_test.dart` | 6 | 0 | 0 | 0 | KLIK camera capture & meal flow |
| 22 | `test/klik_challenge_integration_test.dart` | 7 | 0 | 0 | 0 | KLIK meal challenge integration & isolation |
| 23 | `test/klik_challenge_persistence_test.dart` | 7 | 0 | 0 | 0 | KLIK meal persistence |
| 24 | `test/login_otp_autofill_test.dart` | 4 | 0 | 0 | 0 | OTP login autofill |
| 25 | `test/map_inner_state_screen_test.dart` | 1 | 0 | 0 | 0 | Inner-state mapping screen |
| 26 | `test/meal_logging_share_rewards_test.dart` | 2 | 0 | 0 | 0 | Meal logging & rewards integration |
| 27 | `test/meal_logging_widget_and_reminder_test.dart` | 6 | 0 | 0 | 0 | Closed RC-07: `MealReminderSettings.defaults()` & UI copy |
| 28 | `test/mind_mirror_session_test.dart` | 3 | 0 | 0 | 0 | Mind mirror session state |
| 29 | `test/moderation_mute_management_test.dart` | 2 | 0 | 0 | 0 | Mute list & profile mute action |
| 30 | `test/moderation_relationship_api_mapping_test.dart` | 4 | 0 | 0 | 0 | Relationship DTO & API parsing |
| 31 | `test/official_challenge_hub_flow_test.dart` | 3 | 0 | 0 | 0 | Official challenge hub E2E flow |
| 32 | `test/official_challenge_hub_widget_test.dart` | 3 | 0 | 0 | 0 | Closed RC-07: `Hold` -> commitment -> `/join` -> `Sealed !` -> `ChallengeHubPage` |
| 33 | `test/official_challenge_join_test.dart` | 3 | 0 | 0 | 0 | Official `/join` idempotency |
| 34 | `test/official_challenge_overview_test.dart` | 8 | 0 | 0 | 0 | Official `/overview` contract |
| 35 | `test/onboarding_unification_test.dart` | 10 | 0 | 0 | 0 | Closed RC-07: `KlikInsightPage` `Nutrition` card navigation |
| 36 | `test/phase1a_challenges_startup_test.dart` | 7 | 0 | 0 | 0 | Single-flight catalog & zero startup overview prefetches |
| 37 | `test/phase1b_story_gating_test.dart` | 10 | 0 | 0 | 0 | Conditional `StoryProvider.initIfNeeded()` gating |
| 38 | `test/phase2_cache_security_test.dart` | 16 | 0 | 0 | 0 | Account-scoped cache & `no-store` enforcement |
| 39 | `test/phase3_onboarding_fast_path_test.dart` | 13 | 0 | 0 | 0 | Trusted `OnboardingRoutingSnapshot` (7d TTL) fast path |
| 40 | `test/phase4_readiness_splash_test.dart` | 7 | 0 | 0 | 0 | Readiness splash & bounded restore |
| 41 | `test/phase5_dynamic_discovery_test.dart` | 11 | 0 | 0 | 0 | Dynamic discovery single-flight, `no-store`, inactive-tab eviction |
| 42 | `test/phase6_rendering_architecture_test.dart` | 4 | 0 | 0 | 0 | Sliver lazy list & `StoryCard` isolation |
| 43 | `test/phase7_security_lifecycle_test.dart` | 4 | 0 | 0 | 0 | Immediate `0ms` lock/logout concealment |
| 44 | `test/phase8c_moderation_p1_test.dart` | 3 | 0 | 0 | 0 | `FollowNotifier.refreshAfterModeration` & report `clientRequestId` |
| 45 | `test/phase8d_security_closure_test.dart` | 6 | 0 | 0 | 0 | Task 10.2/10.3/10.5/10.6 residual security verification |
| 46 | `test/privacy_policy_page_test.dart` | 1 | 0 | 0 | 0 | Privacy policy rendering |
| 47 | `test/profile_challenges_dynamic_test.dart` | 5 | 0 | 0 | 0 | Profile challenge card rendering |
| 48 | `test/profile_challenges_screenshot_match_test.dart` | 7 | 0 | 0 | 0 | Profile challenge layout & selector |
| 49 | `test/profile_series_rewards_ui_test.dart` | 13 | 0 | 0 | 0 | Profile series/challenges & rewards tabs |
| 50 | `test/rewards_challenges_mapping_test.dart` | 3 | 0 | 0 | 0 | Rewards challenge card mapping |
| 51 | `test/stage3b_moderation_visibility_test.dart` | 19 | 0 | 0 | 0 | Closed RC-10/RC-11 + Task 7 offline/mock/expiration tests |
| 52 | `test/stage3c_management_test.dart` | 26 | 0 | 0 | 0 | Closed RC-09/RC-11: blocked/muted/followers/lifecycle UI suites |
| 53 | `test/story_draft_test.dart` | 4 | 0 | 0 | 0 | Story draft persistence |
| 54 | `test/story_post_test.dart` | 7 | 0 | 0 | 0 | `StoryPost` expiration & serialization |
| 55 | `test/story_publishing_test.dart` | 28 | 0 | 0 | 0 | Story publishing & challenge linking |
| 56 | `test/terms_conditions_page_test.dart` | 1 | 0 | 0 | 0 | Terms & conditions rendering |
| 57 | `test/tribe_matching_onboarding_test.dart` | 15 | 0 | 0 | 0 | Tribe archetype matching |
| 58 | `test/tribe_model_test.dart` | 5 | 0 | 0 | 0 | Tribe model parsing |
| 59 | `test/tribe_rewards_test.dart` | 19 | 0 | 0 | 0 | Tribe rewards idempotency & UI |
| 60 | `test/widget_test.dart` | 1 | 0 | 0 | 0 | Root app widget smoke test |
| **Total** | **60 files** | **478** | **0** | **0** | **0** | **100% Pass Rate** |

---

## 3. Environment Flavor Matrix Checks (`--dart-define`)

| Check Command | Result |
| :--- | :--- |
| `flutter test test/api_environment_test.dart --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.15:8000 --name "default or compile-time host reaches every legacy alias"` | **1 / 1 PASS** |
| `flutter test test/api_environment_test.dart --dart-define=FLAVOR=staging --dart-define=EXPECT_INVALID_API_ENV=true` (`invalid compile-time environment fails without sending a request`) | **1 / 1 PASS** |
| `flutter test test/api_environment_test.dart` (default prod allowlist + HTTPS enforcement) | **17 / 17 PASS** |
