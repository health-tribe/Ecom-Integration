# Session Teardown Race, Widget Isolation & Time State Hardening Report

## 1. Root Causes Resolved (`integrate/healthtribe-unified-stage1` @ `e76d098`)

| Area | Root Cause Before Closure | Implemented Fix |
|---|---|---|
| **Async Teardown Race (`AuthSessionCleanupCoordinator`)** | `teardownSession()` had no generation/epoch fencing. When Account A logged out and Account B logged in before async teardown steps finished, Account A's teardown still cleared Account B's notifications, reminders, GPS loader, widgets, and push state. Also `KlikMealWidget.setAccount(null)` was missing. | Added monotonic `_sessionEpoch`, `_isAuthenticated`, and `_activeAccountId` with `beginAuthenticatedSession(accountId)` and `beginTeardown()`. Every step inside `teardownSession` checks `if (_sessionEpoch != epoch) return;` before and after awaits, and includes `KlikMealWidget.setAccount(null)`. |
| **Cleanup Step Failure Propagation** | Lines `await HealthSyncService...` through `PushNotificationService.resetRegistrationCache()` were unguarded; an error in `HomeWidget` or `MealReminderService` aborted subsequent critical cleanup steps. | Isolated every step inside `runStep(stepName, action)` with `try/catch` and `lastStepErrors` recording so one channel/storage failure never blocks downstream teardown steps. |
| **Delayed Widget Writes (`NutritionWidgetService`, `ChallengeWidgetService`, `RunYourWayWidget`)** | `NutritionWidgetService.onUserLoggedOut()` bumped `_activeSessionSeq` inside `_enqueue` instead of synchronously; `syncCurrentSummary` auto-called `onUserAuthenticated(uid)` if `ApiService.userId` hadn't cleared yet; `RunYourWayWidget.setAccount(null)` ran `WidgetInstanceRegistry.clearAllSnapshots()` outside `_pending`. | Nullified `_activeAccountId` synchronously in `onUserLoggedOut()`, neutralized stale snapshots prior to new account writes, gated `syncCurrentSummary` against `AuthSessionCleanupCoordinator.currentEpoch`/active account, and moved `clearAllSnapshots()` inside `_pending` under `revision == _revision && _account == null` fencing. |
| **Controller Logout & Relogin Consistency (`AuthController`)** | `logout()` and `forceLogout()` duplicated ~40 lines; `_markAuthenticated()` used unawaited `_vault.read().then(...)` without epoch guards; direct `loginWithPassword`/`completeAppleSignIn` account switch skipped prior account cleanup. | Unified `logout()` and `forceLogout()` onto `_performSessionTeardown(...)`, isolated Riverpod/Vault/SecureStore steps individually, added pre-switch teardown on account change, and epoch-fenced `_markAuthenticated()`. |
| **Calendar Midnight & DST Drift (`TimeStateService.nextLocalMidnight`)** | `DateTime(local.year, local.month, local.day).add(const Duration(days: 1))` added a fixed 24-hour `Duration`, landing at `01:00` on 23-hour spring-forward days and `23:00` same day on 25-hour fall-back days. | Changed to calendar-day construction `DateTime(local.year, local.month, local.day + 1)` cleanly resolving next local `00:00:00`, plus added `@visibleForTesting offsetMinutesOverride` for deterministic timezone/DST boundary verification. |

## 2. Deterministic Verification Added (`test/notification_session_security_stage1_test.dart`)
- `Old session teardown paused mid-flight cannot clear newly authenticated account state`
- `AuthSessionCleanupCoordinator isolates step failures so later security cleanup steps still run`
- `Delayed widget commit from logged-out session cannot overwrite neutral or new-account widget snapshot`
- `TimeStateService.nextLocalMidnight uses calendar-day semantics across month/leap/year & DST transitions` (`America/New_York` 23h spring-forward & 25h fall-back validated via `timezone` package + offset shift detection)
- `NutritionWidgetService.syncCurrentSummary does not resurrect logged-out user even if ApiService.userId has not cleared yet`
- `AuthController.logout and forceLogout execute consistent full session teardown`

Result after final edit (`1a37ee2`): **`11/11` tests in `notification_session_security_stage1_test.dart` passed** (`flutter analyze lib/` = `0 issues`).
