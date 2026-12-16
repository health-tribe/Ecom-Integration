# Running Step 2A — Storage, Sync and Recovery Integrity

**Date:** 2026-12-15

## 1. Local Storage & Recovery

- **`running_v1` Hive box:** Stores account-prefixed session headers (`<account>:session:<id>`) and individual GPS fix rows (`<account>:fix:<id>:<index>`).
- **`run_challenge_v1_<account>` SharedPreferences:** Stores promotional history and legacy drafts. `recoverHistory()` reconciles committed Hive sessions idempotently without duplicating runs.
- **Interrupted Runs:** Restore in `RunState.paused` with original `id` UUID, route segments, and active `elapsed` duration; resuming starts a new segment without bridging gaps.
- **Corrupt Records & Write Failures:** `RunTracker.checkpoint()` sets `checkpointFailed = true` and increments `RunDiagnostics.storageFailureCount` on write error; `finish()` throws `StateError('Recording not saved')` if final checkpoint fails. `RunningQueue` isolates corrupt records (`corruptLocalRecord`) per session so valid runs still sync.

## 2. Synchronization & HTTP Status Matrix

| Status / Condition | Handling |
|---|---|
| `200`/`201` (`COMPLETED` + `ACCEPTED`) | Reconciles `serverId`, `confirmed_metres`, `last_confirmed_at`, marks `RunState.synced`. |
| `200`/`201` (`validation_status == PENDING`) | Marks `RunState.pendingSync` (`validationPending`); next sync polls `detail(serverId)` without re-uploading GPS points. |
| `200`/`201` (`REJECTED` / `ABORTED`) | Marks `RunState.rejected` (terminal). |
| `400`, `404` | Marks `RunState.syncFailed` with `permanentFailure: true`, preserves local GPS data. |
| `401`, `403` | Pauses queue with `authRequired`, preserves `RunState.pendingSync`. |
| `409` | Checks `detail(serverId)` then paginated `/history` (`limit=100`); transient/auth errors remain retryable; only complete scan with no match marks `permanentConflict`. |
| `422` (`"too old"`) | Marks `permanentTooOld` (`MAX_BACKDATE_DAYS = 7`), preserves local recording. |
| `408`, `429`, `500`, `502`, `503`, `504`, `SocketException`, `TimeoutException` | Marks `RunState.syncFailed` (`permanentFailure: false`) with controlled exponential backoff + jitter. |
