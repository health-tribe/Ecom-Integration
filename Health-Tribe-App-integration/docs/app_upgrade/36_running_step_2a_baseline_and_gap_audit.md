# Running Step 2A — Baseline and Gap Audit

**Date:** 2026-12-15  
**Repository:** `C:\Project\HealthTribe\Health-Tribe-App` (`aws-production-migration` @ `7a8a543482bebb69d239fd08c7a3446ab9921ac8`)  
**Step 2A Backup:** `C:\Project\HealthTribe\_backups\Health-Tribe-App_step2a_baseline_20261215` (`1,180` files SHA-256 verified, `2` sensitive paths excluded; Phase 1, Phase 1A, and Step 2 backups preserved).

## 1. Confirmed Gaps Addressed in Step 2A

1. **P0 — `AuthInterceptor` & `TokenVault` Session Ownership (`auth_interceptor.dart`, `token_vault.dart`):**
   - `AuthInterceptor.onRequest()` did not capture `vault.sessionEpoch` or `tokens.userId` on `RequestOptions.extra`, and `onError()` did not validate original session ownership before refreshing or replaying HTTP 401 requests.
   - `TokenVault.refreshTokens()` called `await clear()` on 401/403 without checking `_sessionEpoch != startEpoch`, and updated `_cache` cooldown using only `userId` without checking `_sessionEpoch == startEpoch`.
2. **CSV Structural & Coverage Gaps:**
   - `32_running_gps_automated_test_matrix.csv` had unquoted commas causing 6 malformed rows.
   - `34_running_physical_device_results.csv` lacked separate iOS rows (12 Android + 12 iOS = 24 rows required).
   - Needed a 130-scenario registry (`39_running_step_2a_test_matrix.csv`) covering Groups A–H individually.
3. **Automated Test Gaps:** Needed dedicated automated tests for `AuthInterceptor` 401/refresh/account-switch races, GPS exact boundary values, half-marathon/marathon synthetic routes, pause-exclusion reference case, 900–20,001 point workloads, and HTTP 400/403/404/408/429/500/502/503/504 matrix.

## 2. Preserved Architecture

- `RunTracker` (2s Android interval, `LocationAccuracy.best`, `<= 20 m` accuracy, `<= 12 m/s` speed, `> 30 s` gap split, 5s + fix + lifecycle checkpoints, `RunDiagnostics`).
- `RunChallengeStore` (`running_v1` Hive journal + `run_challenge_v1_<account>` SharedPreferences).
- `RunningQueue`, `ApiRunningRepository`, `RunningSyncCoordinator`, `ConnectivityMonitor`.
