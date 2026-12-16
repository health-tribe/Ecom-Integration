# Running Architecture & Phase 1 Baseline

**Date:** 2026-12-15  
**Phase:** Phase 1 — Step 0 (Baseline Protection)

## 1. Repository & SDK Baseline

| Item | Value |
|---|---|
| Flutter Repository | `C:\Project\HealthTribe\Health-Tribe-App` |
| Flutter Branch | `aws-production-migration` |
| Flutter HEAD Commit | `7a8a543482bebb69d239fd08c7a3446ab9921ac8` |
| Flutter Working Tree (pre-Phase 1) | Clean |
| Application Version | `1.0.16+19` |
| Flutter SDK | `3.47.6` (stable) |
| Dart SDK | `3.13.5` |
| API Gateway Repository (READ-ONLY) | `C:\Project\HealthTribe\htt-flutter` |
| API Gateway Branch | `local-testing` |
| API Gateway HEAD Commit | `6d4a6630ec161ef9bab9c22e124548d4839e5d92` |

## 2. Backup & Recovery Snapshot

- **Snapshot Location:** `C:\Project\HealthTribe\_backups\Health-Tribe-App_phase1_baseline_20261215`
- **Files Copied & SHA-256 Verified:** `1,163`
- **Manifest:** `BASELINE_MANIFEST_SHA256.txt`
- **Excluded Build/Cache Directories:** `.git`, `build`, `.dart_tool`, `android/.gradle`, `android/app/build`, `ios/Pods`, `ios/.symlinks`, `windows/flutter/ephemeral`, `linux/flutter/ephemeral`, `macos/Flutter/ephemeral`
- **Excluded Sensitive Files (`2` paths recorded in `EXCLUDED_SENSITIVE_FILES.txt` without contents):** `android/app/google-services.json`, `ios/Runner/GoogleService-Info.plist` (or equivalent matched patterns).

## 3. Baseline Health (Pre-Edit)

- **`flutter analyze --no-pub`:** 5 pre-existing issues:
  - 4 errors in `test/api_environment_test.dart:187-188` (`const_initialized_with_non_constant_value` / `const_with_non_const` for `ApiUserBlockService()` and `ApiUserMuteService()`).
  - 1 info in `lib/features/challenges/presentation/widgets/run_route_preview.dart:205:3` (`library_private_types_in_public_api`).
- **`flutter test --no-pub` (full suite):** `490` passed, `36` failed (pre-existing `api_environment_test.dart` compile failure and `Env.validateApiBaseUrl` failures when run without `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8000`).
- **`flutter test --no-pub test/run_challenge_test.dart`:** `28/28` passed.

## 4. Existing Architecture Map

| Component | File | Responsibility |
|---|---|---|
| `RunTracker` | `lib/features/challenges/services/run_tracker.dart` | Geolocator stream (2s Android foreground notification + wake lock, iOS fitness updates), accuracy `<= 20 m`, stale/duplicate/speed filtering, walking lap alignment, segmentation, 5s + fix + lifecycle checkpoints. |
| `RunChallengeStore` | `lib/features/challenges/services/run_challenge_store.dart` | Account-scoped `running_v1` Hive journal (`<account>:session:<id>`, `<account>:fix:<id>:<index>`), `run_challenge_v1_<account>` SharedPreferences history/drafts, `recoverHistory()`. |
| `RunningQueue` / `ApiRunningRepository` | `lib/features/challenges/services/running_repository.dart` | `/api/v1/activity/running/{start,complete,history,{id}}`, per-account `_busy` lock, account ownership check (`currentAccount() == store.accountId`). |
| `RunChallengePage` | `lib/features/challenges/presentation/screens/run_challenge_page.dart` | Local Run Your Way 10-day challenge UI, privacy zones, sharing, history, widget offer. |
| `RunTrackingPage` | `lib/features/challenges/presentation/screens/run_tracking_page.dart` | Active GPS tracking UI, map geography toggle, pause/resume/finish. |
| `RunYourWayWidget` | `lib/features/challenges/services/run_your_way_widget.dart` | Android `HomeWidget` snapshot updates. |
| `AuthController` | `lib/features/auth/domain/auth_controller.dart` | Session restore, token refresh, `logout()` / `forceLogout()`, propagating auth state to coordinators. |

## 5. Pre-Phase 1 Synchronization Gaps Identified

1. `RunningQueue.retry()` was only triggered when `RunChallengePage` opened or immediately after finishing a run on `RunChallengePage`.
2. No app-level Riverpod coordinator existed to sync on app startup (after auth restore), app resume, or connectivity restoration.
3. No native connectivity change listener existed.
4. `RunningQueue` did not classify transient vs permanent vs auth vs 409 conflict errors, had no backoff schedule, and did not pre-validate the 2–20,000 point payload bounds.
