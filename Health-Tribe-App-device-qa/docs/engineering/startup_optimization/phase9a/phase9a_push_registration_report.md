# Health Tribe — Phase 9A Push Registration Deduplication Report

## 1. Root Cause Trace

In Phase 9, `POST /api/push/register` fired **3 times** during cold startup (`id=6, 7, 8` in `phase9_api_request_trace.csv`) because:
1. `PushNotificationService.initialize()` called `_syncTokenIfPossibleAfterInitialization(force: true)`.
2. `AuthController._markAuthenticated()` called `PushNotificationService.syncTokenIfPossible(force: true)`.
3. `AuthProvider.init()` called `PushNotificationService.syncTokenIfPossible()` while the first two calls were still in flight (no single-flight lock), and OneSignal observers (`_handleUserChange`, `_handlePushSubscriptionChange`, `_handlePermissionChange`) also passed `force: true`.

## 2. Implemented Coordinator

Updated [push_notification_service.dart](../../../../lib/core/services/push_notification_service.dart) and [auth_controller.dart](../../../../lib/features/auth/domain/auth_controller.dart):
- **Single-Flight Protection (`_inFlightSync`):** Concurrent `syncTokenIfPossible()` callers coalesce onto the active future.
- **Account & Subscription Identity:** Tracks `(_lastSyncedUserId, _lastSyncedOneSignalId)` and suppresses redundant registrations when unchanged.
- **Session Epoch Protection (`_sessionEpoch`):** `resetRegistrationCache()` increments `_sessionEpoch` on logout/account switch so in-flight pre-logout requests cannot commit stale state.
- **Controlled Retry:** Failures do not update `_lastSyncedUserId`/`_lastSyncedOneSignalId`, allowing legitimate retries.

## 3. Verification

- **Unit Tests:** [phase9a_push_registration_test.dart](../../../../test/phase9a_push_registration_test.dart) — **3/3 passed** (concurrent coalescing, subscription/account change re-registration, failure retry + logout epoch isolation).
- **Physical Device (`n=10` Cold Starts):** `POST /api/push/register` dropped from **3** per startup to **0–1** (`0.0` median, `1.0` max, **0** duplicates).
