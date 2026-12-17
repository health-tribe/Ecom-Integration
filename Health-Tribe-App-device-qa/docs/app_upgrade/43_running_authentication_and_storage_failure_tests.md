# Running Authentication and Storage Failure Tests (Step 2A.1)

**Date:** 2026-12-15

## 1. Authentication Rejection & Account Isolation (`test/running_auth_session_isolation_test.dart`)

- **Proactive & Reactive 401/403 Rejection (`AUTH-03..06, AUTH-13`):** Expired or rejected refresh tokens trigger `TokenVault.consumeRejectedEpoch(requestEpoch)` -> `onAuthFailure('REFRESH_REJECTED')` **exactly once**, clear credentials, and never fire duplicate logouts on concurrent 401s.
- **Transient Refresh Errors (`AUTH-07..08`):** `DioException.connectionTimeout` preserves stored credentials and never triggers `onAuthFailure`.
- **Account Switch & Same-Account Re-Login (`F07..F12`):** Stale 401s or delayed refresh rejections from User A never replay under User B, never clear User B's vault, and never log out User B or a re-authenticated User A session.

## 2. Storage Fault Injection & Recovery (`test/running_storage_integrity_test.dart`)

- **Faulty Box (`_FaultyBox`):** Simulates `FileSystemException('No space left on device')` during `RunTracker.checkpoint()` and `RunTracker.finish()`.
- **Verified Guarantees:**
  - `checkpointFailed` becomes `true` and `RunDiagnostics.storageFailureCount` increments.
  - Failed `finish()` throws `StateError('Recording not saved')`, restores `RunState.paused`, and preserves the last persisted draft (`loadDraft() != null`).
  - Once storage recovers, `finish()` succeeds cleanly with `RunState.pendingSync` and exactly `1` pending session (`STORE-17/19`).
  - **Maximum data loss window:** Coordinates accepted *after* the last successful `Hive.box.flush()` (at most ~5 seconds or 1 fix interval if `flush()` fails) if the OS terminates the process before recovery.
