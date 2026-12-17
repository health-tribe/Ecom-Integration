# Running GPS Architecture and Accuracy Audit (Step 2)

**Date:** 2026-12-15  
**Scope:** GPS initialization, sampling, coordinate validation, distance, pace, and diagnostics.

## 1. Existing GPS Architecture

| Component | File & Symbol | Responsibility |
|---|---|---|
| `checkRunLocation` | `lib/features/challenges/services/run_tracker.dart:18-36` | Verifies location service enabled, `whileInUse`/`always` permission, and `LocationAccuracyStatus.precise` (`RunLocationStatus`). |
| `RunTracker` | `lib/features/challenges/services/run_tracker.dart:38-455` | Manages `Geolocator.getPositionStream`, `_accept(Position)` filtering, `_stopwatch` active duration, `Route` segmentation, 5s + fix + lifecycle checkpoints, `pause()`, `finish()`, `RunDiagnostics`. |
| `RunCoordinate` | `lib/features/challenges/services/run_challenge_store.dart:8-56` | Stores `(latitude, longitude, recordedAt, accuracy, altitude)`, `distanceTo()` (Haversine, Earth diameter `12,742,000 m`), `offsetFrom()`. |
| `RunTrackingPage` | `lib/features/challenges/presentation/screens/run_tracking_page.dart` | Displays live map (`LiveRunMap`), distance, elapsed time, current pace, average pace, GPS accuracy, privacy zone status, Pause/Resume/Finish controls. |
| `_ReadyPage` | `lib/features/challenges/presentation/screens/run_challenge_page.dart:895-1069` | Pre-run GPS readiness gate, permission request/settings navigation, destination & privacy configuration. |

## 2. Verified GPS Parameters

| Parameter | Value | Classification |
|---|---|---|
| Android `intervalDuration` | `2 seconds` (`LocationAccuracy.best`, `distanceFilter: 0`) | Sensor configuration |
| iOS `AppleSettings` | `LocationAccuracy.best`, `ActivityType.fitness`, `distanceFilter: 0`, `pauseLocationUpdatesAutomatically: false`, `showBackgroundLocationIndicator: true` | Sensor configuration |
| Max horizontal uncertainty | `<= 20.0 m` (`accuracy > 0 && accuracy.isFinite`) | Validation threshold |
| Max coordinate age | `<= 30 seconds` (`now.difference(fix.timestamp)`) | Validation threshold |
| Max future timestamp skew | `<= 5 seconds` (`fix.timestamp.difference(now)`) | Validation threshold |
| Max plausible speed | `<= 12.0 m/s` (~43.2 km/h) | Validation threshold |
| Weak GPS warning | `>= 10 seconds` since last accepted signal (or rejected fix) | UI feedback threshold |
| Route segment split gap | `> 30 seconds` without accepted fix | Route continuity threshold |
| Periodic local checkpoint | `5 seconds` (`_heartbeat`) + every accepted fix + `inactive` lifecycle | Persistence threshold |
| Local promotion goal / min save | `1 m` / `1 m` (`runChallengeGoalMeters`, `runMinimumSaveMeters`) | Local promotional config |

## 3. Defects Confirmed & Corrected in Step 2

1. **`RunTracker.finish()` vs `pause()` race (`run_tracker.dart:323-357`):** When `_lost()` triggered `unawaited(pause())` on a GPS stream error/close, calling `finish()` while `pause()` was awaiting Hive `flush()` threw `StateError('Transition in progress')`. Fixed by tracking `_pausing` and awaiting it inside `_finish()`.
2. **Current pace spike on ultra-slow drift (`run_tracking_page.dart:352-356`):** Speeds `< 0.3 m/s` (< 1.08 km/h) produced inflated pace strings (e.g., `> 55:00 /km`). Guarded display to `— /km` when `speed == null || speed < 0.3`.
3. **Privacy-safe diagnostics (`run_tracker.dart:17-42`):** Added `RunDiagnostics` aggregate counters (`receivedSamples`, `acceptedSamples`, `rejectedAccuracy`, `rejectedStaleOrOrder`, `rejectedSpeed`, `rejectedDrift`, `checkpointCount`, `storageFailureCount`, `longestGapSeconds`, `segmentCount`, `lastAccuracyMetres`) with zero coordinates or PII.

## 4. Sampling Frequency Decision

- **Retained 2-second Android baseline** (`intervalDuration: Duration(seconds: 2)`). At 2s intervals, 1 hour = ~1,800 points and 10 hours = ~18,000 points (within the 20,000-point backend limit), whereas 1s would halve max duration to ~5.5 hours and double Hive/battery load without physical-device evidence of accuracy gain.
