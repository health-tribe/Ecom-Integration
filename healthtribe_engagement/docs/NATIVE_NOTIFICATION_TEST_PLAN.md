# Native Notification Test Plan — V0.4

## Current Device & Simulator Availability (Verified 2026-12-16)

- `flutter devices`: `macOS (desktop)` and `Chrome (web)` only.
- `flutter emulators`: none configured (`Unable to find any emulator sources`).
- `xcrun simctl list devices available`: no iOS Simulator runtimes/devices installed (`== Devices ==` empty).
- Android SDK: not installed (`Unable to locate an Android SDK`).
- **Result:** Native Android/iOS OS notification delivery was **not** executed on a physical device or simulator in this standalone pass. Only headless Dart/Flutter unit, bridge, and widget tests ran.

## Preconditions for Standalone Native Smoke Testing

1. **Create or attach a test device/simulator:**
   - **iOS:** Install an iOS Simulator runtime in Xcode (`xcrun simctl list runtimes`) or connect a physical iPhone with Developer Mode enabled.
   - **Android:** Install Android SDK + API 33+ emulator image (or connect a physical Android device with USB debugging).
2. **Initialize platform configs in an isolated host copy of `example/` (do not modify the main Health Tribe app):**
   - Run `flutter create --platforms=android,ios .` inside `example/`.
   - **Android (`AndroidManifest.xml`):** declare `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED`, and `flutter_local_notifications` scheduled notification receivers.
   - **iOS (`Info.plist` / AppDelegate):** configure `UNUserNotificationCenter` delegate and request alert permission on user tap.
3. **Host wiring requirements:**
   - Share the **same** `FlutterLocalNotificationsPlugin` singleton across `MealReminderService`, `ChallengeReminderService`, and `HealthTribeNotificationBridge`.
   - Call `tzdata.initializeTimeZones()` before constructing `TimezoneCalendarPolicy`.
   - Supply an `ExternalNotificationInventory` adapter enumerating existing meal (`0..12314`) and challenge (`800000..899999`) pending IDs so `HealthTribeNotificationBridge` (`900000..999999`) respects shared OS pending capacity (`maxPending = 60`).

## Step-by-Step Native Test Cases

| ID | Test Case | Steps | Expected Verification |
|---|---|---|---|
| NT-01 | Opt-in smoke test (+5s) | Enable **Native Notification Smoke-Test Mode** in `example`, grant OS permission, tap **Run Native Smoke Test (+5s)**, background the app | Notification banner appears in ~5s on lock/notification shade using ID in `[900000..999999]`; `pendingNotificationRequests()` clears after fire. |
| NT-02 | Tap dispatch & attribution | Tap the fired notification from cold start and warm background | Host `ActionPort` resolves stored candidate route/entity (`RouteTarget.nutrition`), validates current account, increments `notification.opened` and `notification.destination_opened`. |
| NT-03 | Account switch cancellation | Schedule cart/comeback notifications on `fixture-a`, switch to `fixture-b` | `pendingNotificationRequests()` contains zero IDs belonging to `fixture-a`. |
| NT-04 | Permission revocation | Revoke OS notification permission in device Settings, trigger `tick()` | `permitted()` returns `false`; all engagement pending notifications in `[900000..999999]` are cancelled without touching `[0..12314]` or `[800000..899999]`. |
| NT-05 | Process kill & orphan reconciliation | Schedule notifications, simulate crash between `driver.upsert` and `store.save`, relaunch app, call `reconcile()` | Orphaned ID in `[900000..999999]` is cancelled or reconciled; meal/challenge IDs remain intact. |
| NT-06 | Quiet hours & DST boundary | Set device timezone to `America/New_York` before Spring Forward / Fall Back, schedule at 22:00 local | Notification schedules at 08:00 local after DST transition; UTC instant reflects 23h/25h shift. |
| NT-07 | iOS 64-pending capacity cap | Pre-populate 58 external reminders via `ExternalNotificationInventory`, attempt to schedule 4 engagement notices | Top 2 highest-priority engagement notices schedule; remaining 2 report `capacity_exceeded` without throwing or dropping meal/challenge reminders. |
