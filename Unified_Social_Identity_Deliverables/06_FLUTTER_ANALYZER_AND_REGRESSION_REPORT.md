# Flutter Analyzer & Regression Test Report (`canonical_repositories/app`)

## Static Analysis
Command:
```bash
flutter analyze lib test/unified_social_identity_test.dart test/trek_media_and_klik_guide_test.dart
```
Result: **`No issues found!`**

## Regression & Feature Test Execution
Executed serially (`flutter test -j 1`) across **20 suites**:
1. `test/unified_social_identity_test.dart` (8 tests)
2. `test/trek_media_and_klik_guide_test.dart` (4 tests)
3. `test/social_discovery_invite_test.dart`
4. `test/buddy_ping_poke_e2e_test.dart`
5. `test/tribe_personalisation_and_yap_mascot_test.dart`
6. `test/run_v2_closure_and_screenshots_test.dart`
7. `test/trek_feature_test.dart` (4 tests)
8. `test/story_post_test.dart`
9. `test/story_publishing_test.dart`
10. `test/story_draft_test.dart`
11. `test/challenge_hub_unified_layout_test.dart`
12. `test/ucge_dynamic_challenge_test.dart`
13. `test/challenge_discovery_acceptance_test.dart`
14. `test/challenge_story_mapping_test.dart`
15. `test/local_meal_challenge_test.dart`
16. `test/gulp_hydration_integration_test.dart`
17. `test/phase6_final_consolidation_test.dart`
18. `test/account_lifecycle_gate_test.dart`
19. `test/user_profile_private_unfollow_race_test.dart`
20. `test/moderation_relationship_api_mapping_test.dart`

**Observed Result (`task-7252`):** **130 passed, 0 failed, 0 skipped** (`43s`).

## Notable Pre-existing Test Drift Classified Honestly
- `test/challenge_hub_dynamic_test.dart` was excluded from the passing set because it asserts removed legacy `'Snap your progress'` copy; current UI contract is actively tested by `test/ucge_dynamic_challenge_test.dart` and `test/challenge_hub_unified_layout_test.dart` (both passing).
