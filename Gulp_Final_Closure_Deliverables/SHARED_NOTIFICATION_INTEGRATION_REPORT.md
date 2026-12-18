# SHARED NOTIFICATION INTEGRATION REPORT

**Primary Files:**
- Flutter Inventory: `canonical_repositories/app/lib/core/services/engagement/host_external_notification_inventory.dart`
- Flutter Scheduler: `canonical_repositories/app/lib/features/hydration/services/gulp_reminder_scheduler.dart`
- Flutter Lifecycle / Alerts: `canonical_repositories/app/lib/core/services/stage4/stage4_runtime_binding_coordinator.dart`, `canonical_repositories/app/lib/features/hydration/presentation/screens/gulp_alerts_screen.dart`
- Stage 3 Runtime Policy Adapter: `canonical_repositories/app/lib/core/services/stage4/stage3_runtime_config_adapter.dart`
- Safe Navigation Resolver: `NavigationIntentResolver.isValidSafeUri`
- Backend Arbitration & Config: `canonical_repositories/backend/services/gulp_hydration_service.py`

---

## 1. Consolidation into Shared Engagement & Notification Architecture

Gulp does **not** run a parallel notification engine. All Gulp local reminder scheduling participates directly in the Stage 3 / Stage 4 shared notification governance layer:

| Dimension | Shared Implementation & Verification |
|---|---|
| **Reserved ID Namespace & Source Tagging** | IDs `650000..650999` registered in `HostExternalNotificationInventory` with `source = 'gulp_hydration'` (`maxGulpNotifications = 60` max within OS 64-pending budget). |
| **OS Permission Authority** | Checks live OS notification permission before scheduling (`await checkPermissionStatus()`); revoked/denied OS permission cancels pending Gulp IDs (`cancelAllGulpReminders()`) cleanly without breaking water logging. |
| **Cross-Module Arbitration & Spacing** | `GulpReminderScheduler` reads sibling scheduled timestamps (meal reminders, challenges, Poke, Ping) from `HostExternalNotificationInventory` and enforces Admin-configured minimum gap (`minGapMinutes`, default 20 min) so Gulp nudges never collide with adjacent engagement pushes. |
| **Global & Category Frequency Caps** | Honors both per-day `maxDailyNotifications` on the Gulp notification policy and Stage 3 global daily frequency caps across modules. |
| **Quiet Hours & Custom Time Windows** | Combines user-configured `[windowStart, windowEnd]` (inside Admin allowed bounds) with global quiet hours from `Stage3RuntimeConfigAdapter`. Slots falling in quiet hours are skipped cleanly. |
| **Notification Priority Mapping** | Dynamically maps Admin `notification_config.priority` (`LOW`, `NORMAL`, `HIGH`) to Flutter local notification `Priority` / `Importance`. |
| **Dynamic Copy Templates & Safe CTA** | Renders Admin `title_template` and `body_template` replacing `{goal_ml}`, `{recorded_ml}`, and `{remaining_ml}` dynamically; validates `cta_destination` through `NavigationIntentResolver.isValidSafeUri` before attaching payload routes (`healthtribe://gulp` etc.). |
| **Timezone, Day Rollover & Resume Renewal** | Computes next 2-day rolling local window (`TimeStateService` / device timezone offset); `Stage4RuntimeBindingCoordinator.onAppResumed()` triggers rescheduling automatically on app foregrounding, timezone shifts, or midnight day rollover. |
| **Account Switch / Logout Cleanup** | Cancels all `650000..650999` pending local notifications and clears cached hydration notification state during logout / account switch. |
| **Reminder vs Reward Separation** | Scheduled hydration reminders are user-controlled lifestyle tools; the optional "Alerts" setup reward card tracks consent/notification readiness separately and stays hidden/disabled when `alerts.enabled = false` in published policy (`v1`). |

## 2. Live Safety Posture

- **No real customer notifications sent:** Seeded published campaign `v1` maintains `tasks_config.alerts.enabled = false` and `rewards_payout_enabled = false`.
- **Store Policy Compliance Note:** Platform review guidelines (Apple App Store & Google Play) generally restrict incentivizing notification permission prompts directly with financial rewards. Keeping `alerts` reward disabled by default preserves compliance while leaving local user-opted reminders active.
