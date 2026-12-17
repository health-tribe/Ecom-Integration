# Running Step 2A.1 — Independent Gap Resolution

**Date:** 2026-12-15

## 1. Confirmed Discrepancies & Corrections

1. **P0 — `AuthInterceptor` & `TokenVault` legitimate refresh-token rejection (`auth_interceptor.dart`, `token_vault.dart`):**
   - **Previous defect:** When `/api/auth/refresh` rejected the current session's refresh token with `401`/`403`, `TokenVault.refreshTokens()` called `clear()`, incrementing `_sessionEpoch++`. `AuthInterceptor` then saw `vault.sessionEpoch != requestEpoch` and returned before invoking `onAuthFailure('REFRESH_REJECTED')`.
   - **Correction:** Added `_lastRejectedEpoch` and `consumeRejectedEpoch(int epoch)` on `TokenVault`, set right before `clear()` on 401/403 for the active `startEpoch`. `AuthInterceptor.onRequest` and `onError` now invoke `onAuthFailure('REFRESH_REJECTED')` exactly once when `consumeRejectedEpoch(requestEpoch)` is `true` and `vault.read()` is `null`, while still blocking stale cross-account replays and logouts.
   - **Verified by:** `test/running_auth_session_isolation_test.dart` (`AUTH-03/04/05/06/13`).

2. **P0 — 130-Scenario Matrix (`39_running_step_2a_test_matrix.csv`):**
   - **Previous defect:** Generic `Scenario A01` names and `130/130` `AUTOMATED_TEST_VERIFIED` claims without per-scenario assertion mapping.
   - **Correction:** Reconciled all 130 rows with real test file names, real test descriptions, explicit `assertion_reference`s, and honest statuses (`AUTOMATED_TEST_VERIFIED` vs `PARTIALLY_VERIFIED` vs `DEVICE_VERIFICATION_PENDING`).

3. **P0 — Storage Failure & Recovery (`test/running_storage_integrity_test.dart`, `run_challenge_store.dart`):**
   - **Correction:** Added injectable `boxOpener` and `prefsOpener` on `RunChallengeStore` and verified `_FaultyBox` failure injection (`STORE-02..19`: failed coordinate checkpoint, failed final save throwing `StateError`, preserved paused draft, and successful retry once storage recovers).

4. **P1 — Monotonic Active Duration & Pause Exclusion (`run_tracker.dart`, `test/running_distance_and_pace_test.dart`):**
   - **Correction:** Added injectable `monotonicNow` to `RunTracker` (preserving `Stopwatch` in production) and verified the exact reference case: 2 km in 10 min + 5 min pause + 3 km in 15 min -> `5 km`, `25 min` active, `5:00 /km`, `12 km/h`, `2` segments.

5. **P1 — Performance & Long-Run Measurements (`44_running_performance_measurements.csv`):**
   - **Correction:** Measured real `RunChallengeStore.record()` + `restore()` + `RunSubmission.complete` JSON sizes for 900 to 20,000 coordinates, confirming linear scaling (`15 ms` for 900 pts -> `69 ms` for 20,000 pts).
