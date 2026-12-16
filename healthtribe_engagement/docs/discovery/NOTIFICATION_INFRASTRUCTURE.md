# Existing Notifications & Messaging Infrastructure

- **Push (`PushNotificationService`, `lib/core/services/push_notification_service.dart`):** `onesignal_flutter`, `OneSignal.login(userId)` / `logout()`, `POST /api/push/register`.
- **In-App Center (`NotificationService`, `lib/core/services/notification_service.dart`):** `GET /api/users-v2/notifications`, `PUT .../read`, `PUT .../read-all`.
- **Local Notifications (`flutter_local_notifications: ^22.3.3` + `timezone: ^0.11.2`):**
  - `MealReminderService` (`lib/core/services/meal_reminder_service.dart`): Channel `health_tribe_meal_reminders`, 7-day rolling `zonedSchedule` (`inexactAllowWhileIdle`), IDs `(month*100+day)*10+mealIndex` (max `12314`).
  - `ChallengeReminderService` (`lib/core/services/challenge_reminder_service.dart`): Channel `health_tribe_challenge_reminders`, IDs `[800000..899999]`, tracked in `SharedPreferences` (`ht_challenge_reminder_ids_v1`).
- **Unified Tap/Action Coordinator (`NotificationActionCoordinator`, `lib/core/services/notification_action_coordinator.dart`):** Queues cold-start/unauthenticated taps in `ht_notification_pending_action_v2` (15m TTL, account-scoped).
- **Quiet Hours:** **Not implemented** in `ReminderPreferences`.
- **Logout Behaviour:** `AuthController.logout` calls `MealReminderService.instance.cancelAllLocalReminders()` and `PushNotificationService.resetRegistrationCache()`. `ChallengeReminderService` IDs are disjoint `[800000..899999]` and can be cancelled by ID.
- **Platform Configs:** `AndroidManifest.xml` declares `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED`, and `flutter_local_notifications` receivers. `Info.plist` declares `remote-notification` background mode and `group.com.healthtribe.app`.
