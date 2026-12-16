# Running Step 2A — Performance and Long-Run Report

**Date:** 2026-12-15

## 1. GPS Sampling & Workload Scaling

- **Sampling Configuration:** Android `intervalDuration = 2s`, `LocationAccuracy.best`, `distanceFilter = 0`.
- **Synthetic Workload Verification (`test/running_performance_and_lifecycle_test.dart`):**
  - Verified `RunSubmission.complete` construction and JSON serialization for `900` (30m), `1,800` (1h), `3,600` (2h), `9,000` (5h), `18,000` (10h), `19,999`, `20,000`, and `20,001` GPS points.
  - Confirmed `20,000` point boundary is accepted (`<= maxRunningPoints`) and `20,001` is flagged `permanentOversizedPayload` by `RunningQueue` without truncating or splitting the local recording.

## 2. Resource & Render Efficiency

- **Single Subscription & Cleanup:** Verified `RunTracker` opens at most 1 `Geolocator.getPositionStream` subscription per active run and cancels both `_subscription` and `_heartbeat` on `pause()`, `finish()`, and `dispose()`.
- **UI & Route Cache:** `RunTrackingPage` isolates 1s timer ticks via `ValueNotifier<Duration>` (`_elapsedNotifier`) and `RunRouteCache` caches projected `Path` segments.
- **Battery Limitation:** Real battery drain measurements on Android and iOS hardware remain `DEVICE_VERIFICATION_PENDING` (Step 2B / 2C).
