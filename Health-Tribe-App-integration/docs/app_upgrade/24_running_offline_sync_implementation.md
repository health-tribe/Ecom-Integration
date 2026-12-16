# Running Offline Synchronization Implementation (Phase 1)

**Date:** 2026-12-15  
**Scope:** Step 1 — Reliable Offline Synchronization

## 1. Architecture Before & After

### Before
- `RunChallengePage` instantiated an ad-hoc `RunningQueue` only on page load and immediately after `RunTrackingPage` returned.
- No connectivity listener, no app-resume trigger, no auth-restoration trigger, no error classification or backoff, and no UI sync status banner.

### After
- **App-level `RunningSyncCoordinator` (`ChangeNotifierProvider<RunningSyncCoordinator>`)** in `lib/features/challenges/providers/running_sync_coordinator.dart` coordinates all running synchronization independently of `RunChallengePage`.
- **Native `ConnectivityMonitor`** (`lib/core/network/connectivity_monitor.dart`) backed by Android `ConnectivityManager.NetworkCallback` (`MainActivity.kt`) and iOS `NWPathMonitor` (`AppDelegate.swift`) emits connectivity transitions as a sync trigger.
- **`AuthController`** notifies `runningSyncCoordinatorProvider` on session restore, login, timeout, `logout()`, and `forceLogout()`.
- **`MyApp._MyAppState`** (`lib/main.dart`) notifies `runningSyncCoordinatorProvider.onAppResumed()` on `AppLifecycleState.resumed`.
- **`RunningQueue`** (`lib/features/challenges/services/running_repository.dart`) enforces payload bounds (`2..20,000`), classifies transient/auth/conflict/permanent errors, applies exponential backoff with jitter, reconciles HTTP 409 via `/history`, and preserves account isolation.
- **`RunChallengeStore`** (`lib/features/challenges/services/run_challenge_store.dart`) persists backward-compatible sync metadata in `running_v1` Hive headers (`attempt_count`, `last_attempt_at`, `next_retry_at`, `last_error_category`, `last_error_message`, `permanent_failure`, `validation_status`, `challenge_sync_status`, `last_confirmed_at`).

## 2. Triggers & Lifecycle

| Trigger | Source | Behavior |
|---|---|---|
| `authRestored` | `AuthController._markAuthenticated` | Starts sync if authenticated account has pending non-permanent runs; bypasses prior offline backoff. |
| `connectivityRestored` | `ConnectivityMonitor.onConnectivityChanged` (`false -> true`) | Checks pending uploads; bypasses `transientNetwork` backoff and syncs immediately. |
| `appResumed` | `MyApp.didChangeAppLifecycleState(resumed)` | Triggers `syncNow`, respecting any active retry backoff timer. |
| `runCompleted` | `RunTrackingPage._end` & `RunChallengePage._start` | Triggers `syncNow(force: true)` immediately after durable local commit. |
| `challengePageOpened` | `RunChallengePage._load` | Triggers `syncNow(force: true)` and refreshes local history. |
| `manual` | `RunChallengePage` Retry button | Triggers `syncNow(force: true)`. |
| `scheduledRetry` | `RunningSyncCoordinator._retryTimer` | Single non-polling `Timer` scheduled for `earliestNextRetryAt`. |

## 3. Retry Schedule & Error Classification

- **Backoff schedule (`RunningQueue.defaultBackoffDelay`):**
  - Attempt 1: 30s (±10% jitter)
  - Attempt 2: 2m (±10% jitter)
  - Attempt 3: 5m (±10% jitter)
  - Attempt 4: 15m (±10% jitter)
  - Subsequent: bounded exponential up to 60m (±10% jitter)
- **Transient (`transientNetwork`, `rateLimited`, `serverUnavailable`, `invalidResponse`):** Marked `RunState.syncFailed` with `next_retry_at`; retried automatically.
- **Auth Required (`HTTP 401`, `HTTP 403`):** Preserved as `RunState.pendingSync` with `errorCategory: 'authRequired'`; queue pauses until auth is restored without burning permanent failure.
- **Conflict (`HTTP 409`):** Queries `GET /api/v1/activity/running/history` to reconcile matching `client_session_id`. If `COMPLETED` + `ACCEPTED`, marks `RunState.synced`; if `REJECTED`/`ABORTED`, marks `RunState.rejected`; otherwise marks `permanent_failure: true` (`permanentConflict`) so it does not loop or block other runs.
- **Permanent (`HTTP 400`, `HTTP 422`, `< 2` points, `> 20,000` points):** Marked `RunState.syncFailed` with `permanent_failure: true`, local GPS samples preserved intact, and subsequent eligible runs continue syncing.

## 4. Account Isolation & Privacy

- `RunningSyncCoordinator` tracks `_sessionEpoch`, `_isAuthenticated`, and `_accountId`. On logout/account switch, `_sessionEpoch` increments and any in-flight response from the previous epoch is discarded before mutating state or Hive.
- `RunningQueue` re-verifies `_owned` (`currentAccount() == store.accountId`) before queue start, before each run, after `start()`, after `complete()`, and in `catch`.
- Raw GPS coordinates are never logged in error messages (`_sanitizeError` only stores sanitized server/category messages).

## 5. Background Execution Limitations

- Foreground, startup, resume, and connectivity-restoration sync while the app process is alive are fully implemented.
- OS-level background upload after force-stop / process death (Android `WorkManager` / iOS `BGTaskScheduler`) is **not** implemented in Phase 1; pending runs in `running_v1` survive process termination and synchronize automatically on next app launch/resume or auth restoration.
