# Final Regression Report

**Execution Date:** 2026-12-18  
**Release Candidate:** `rc/run-v2-final-klik-closure-20261218`

## 1. Flutter Static Analysis & Automated Test Suites
- **Static Analyzer:** `flutter analyze lib/features/challenges/ lib/features/health_vitals/ lib/features/trek/` → **`No issues found! (3.7s)`**
- **20-Suite Consolidated Flutter Sweep (`flutter test -j 1`):** **`154 passed, 0 failed` (`All tests passed!`, `1m7s`)**:
  - `test/trek_feature_test.dart`
  - `test/run_challenge_test.dart`
  - `test/run_map_test.dart`
  - `test/running_auth_session_isolation_test.dart`
  - `test/running_distance_and_pace_test.dart`
  - `test/running_gps_accuracy_and_recovery_test.dart`
  - `test/running_group2_group3_ui_test.dart` (Run V2 live/paused & Finish flow assertions + Run UI goldens updated & verified)
  - `test/running_offline_sync_test.dart`
  - `test/running_performance_and_lifecycle_test.dart`
  - `test/running_stage1a_final_hardening_test.dart` (realigned obsolete pre-Trek `'Coming Soon'` dialog, Stage-1A selfie strings, and added `flutter_secure_storage` channel mock for Trek discovery lifecycle)
  - `test/running_step3b3_3b5_test.dart` (realigned `'Capture the moment'` label + Step 3B.3/3B.5 goldens updated & verified)
  - `test/running_storage_integrity_test.dart`
  - `test/run_v2_closure_and_screenshots_test.dart` (`8/8`: Run V2 empty metrics, `D/W/M/6M/Y` Insights + `'—'` elevation + explicit share wizard retry/audience, Trek share failure honesty negative test, Fitness overview no redundant `Source:` pill, and 7 Figma Run V2 screenshots)
  - `test/founder_uat_closure_test.dart`
  - `test/gulp_hydration_integration_test.dart`
  - `test/social_discovery_invite_test.dart`
  - `test/buddy_ping_poke_e2e_test.dart`
  - `test/health_sync_test.dart`
  - `test/stage4a_live_activities_lifecycle_test.dart`
  - `test/stage4a_shared_state_and_widgets_test.dart`
- **Known Unchanged Pre-Existing Golden Variance:** `test/running_meal_widget_w2_test.dart` (`goldens/w2/*`, unrelated meal/widget previews) failed on macOS Skia with ~`1.10%` pixel anti-aliasing delta against Linux-generated baselines (`0.78%–1.83%` prior baseline documented; intentionally not updated with `--update-goldens`).

## 2. Backend PostgreSQL 17 Regression (`healthtribe_canonical_final_test`)
- **14 Consolidated Backend Suites (`pytest -v`):** **`64 passed, 0 failed in 31.93s`**:
  - `tests/test_trek_full_stack.py` (`7/7`, incl. `test_trek_audience_privacy_media_cancel_and_symmetric_exclusion`)
  - `tests/test_buddy_social_discovery_links.py` (`3/3`, incl. `test_hidden_lookup_and_uuid_probe_rejected`)
  - `tests/test_buddy_ping_poke_e2e.py` (`2/2`)
  - `tests/test_public_profile_privacy.py` (`6/6`, updated sample public projection fields without weakening private-field exclusion checks)
  - `tests/test_running_integrity.py` (`4/4`)
  - `tests/test_running_phase5_e2e.py` (`4/4`)
  - `tests/test_running_ucge_rewards.py` (`4/4`)
  - `tests/test_running_ucge_rules.py` (`4/4`)
  - `tests/test_running_ucge_sync.py` (`5/5`)
  - `tests/test_gulp_hydration_closure.py` (`7/7`)
  - `tests/test_canonical_final_closure.py` (`6/6`)
  - `tests/test_ucge_currency_config.py` (`1/1`)
  - `tests/test_ucge_final_closure.py` (`2/2`)
  - `tests/test_stage3_dynamic_configuration.py` (`9/9`)
- **DB-Name Safety Guard Note:** `tests/test_w1_currency_valuation.py` raised a setup `RuntimeError` because `migrations/runners/apply_commerce_phase1a_migration.py` intentionally refuses running outside `healthtribe_test`; left unmodified per safety boundaries.

## 3. Web Admin & Live HTTP Smoke Verification
- **Web Admin:** `npx tsc --noEmit` (`0` errors) and `vitest run` (**`15 files / 87 tests passed`**, `13.40s`).
- **Live FastAPI (`127.0.0.1:8891` + PG17):** `1,304` OpenAPI routes exported; live smoke passed (`21` curated treks with `trek_official_rewards_enabled: false`, bidirectional Run/Trek `409` mutual exclusion, cross-account private Trek `403`, `/api/hydration/state`, `/api/v1/activity/running/history`).
