# SHARED STATE, SHARED SPACE, NOTIFICATIONS & TIME STATE REPORT

## 1. Shared State & Account Isolation
- **`HydrationTrackingService` (`lib/core/services/stage4/hydration_tracking_service.dart`):**
  - Maintains account-scoped cached `GulpHydrationSnapshot` alongside legacy `DailyHydrationState` (`getTodayState`, `logExplicitIntake`, `undoLastIntake`).
  - Persists an offline retry queue (`client_entry_id` keyed) that flushes idempotently via `POST /api/hydration/logs/batch` on reconnection or app resume.
  - Clears cached state, pending queues, and local widget hydration metrics on logout or account switch via `AuthSessionCleanupCoordinator.clearForAccountTeardown` + `HydrationTrackingService.instance.clearForAccountTeardown`.

## 2. Shared Space & Native Home Widgets (Stage 4A Reuse)
- **Transport:** Reuses existing iOS App Group & Android `SharedPreferences` via `WidgetSharedSnapshotV3`, `Stage4RuntimeBindingCoordinator`, and `AdvancedWidgetOrchestrator` (`hydration` family key).
- **Native Renderers:**
  - iOS: `ios/NutritionWidgetExtension/HealthTribeAdvancedWidgets.swift` (`HealthTribeHydrationWidget`, `HydrationProvider`, `HydrationEntry`, `HydrationWidgetView`) displays Gulp water intake/goal/CTA and routes taps through existing deep-link coordinator (`Open Gulp` / `+250 mL`).
  - Android: `android/app/src/main/kotlin/com/healthtribe/app/Stage4AdvancedWidgetProviders.kt` (`HydrationWidgetProvider`) renders `Gulp · <ml> / <goal> mL` and quick-action deep links (`healthtribe://hydration`).
- **Honest Verification:** Uses `HomeWidget.getInstalledWidgets()` to collect actual host widget presence rather than trusting an in-app switch; when native OS evidence is absent (`installed_widgets: []`), server marks `NOT_DETECTED` / `PENDING_VERIFICATION` rather than `EARNED`.

## 3. Notification Architecture & `TimeStateService` Alignment
- **`GulpReminderScheduler` (`lib/features/hydration/services/gulp_reminder_scheduler.dart`):**
  - Disjoint notification ID block **`650000..650999`**, registered in `lib/core/services/engagement/host_external_notification_inventory.dart` (`minId: 650000, maxId: 650999`), preventing collisions with Ping or existing engagement notifications.
  - Deep-link & notification tap routing handled via existing `NavigationIntentResolver` (`'gulp'`), `WidgetNavigationCoordinator`, `NotificationActionCoordinator`, and `DeepLinkService` (`healthtribe://hydration` / `healthtribe://gulp`).
  - Respects OS permission (`NotificationPermissionService`), user timezone (`Asia/Kolkata` or device IANA TZ via `TimeStateService`), quiet hours (`22:00..06:00`), user custom start/end windows (`08:00..21:00`, etc.), Admin `daily_cap` & `min_gap_minutes`, and explicit toggle OFF (`GulpReminderScheduler.instance.cancelAll()`).
  - Unit verified by `GulpReminderScheduler honors consent, window, quiet hours & cap` in `test/gulp_hydration_integration_test.dart`; physical OS delivery + iOS WidgetKit pinning remain `PENDING_NATIVE_VERIFICATION` / `PENDING_FOUNDER_UAT`.
