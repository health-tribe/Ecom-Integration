# Native Notification Test Results (`NATIVE_NOTIFICATION_TEST_RESULTS.md`)

## Connected Device Availability Check (`flutter devices`)
- `macOS (desktop)` (`macos` / `darwin-arm64`) — desktop only
- `Chrome (web)` (`chrome` / `web-javascript`) — web only
- Wireless iPhone entry (`Swaroopa's iPhone (wireless)`) unavailable / requires Developer Mode unlock; **zero Android emulators/devices and zero unlocked iOS simulators/hardware connected**.
- Consistent with prompt policy, **simulated/mock scheduling is NOT claimed as native Android/iOS OS delivery**.

## Test Coverage Breakdown (Headless Verified vs Device Pending)

| Category | Verification Mode | Status | Result / Notes |
|---|---|---|---|
| Disjoint Notification ID Ranges (`[900000..999000]` vs Meal `[0..20000], 999999` & Challenge `[800000..899999]`) | Automated unit/integration (`notification_and_navigation_test.dart`) | **PASSED (Headless)** | Confirmed `MealReminderService` & `ChallengeReminderService` pending entries are preserved and never cancelled/modified. |
| External Timestamp Participation in Global Quotas & 4h Gap | Automated (`notification_and_navigation_test.dart` + `notification_hardening_test.dart`) | **PASSED (Headless)** | Decodes external meal/challenge reminder times read-only. |
| Two-Phase Crash Recovery, Persist/Cancel Races & Orphan Reconciliation | Automated (`notification_hardening_test.dart`) | **PASSED** | Recovered partial allocate/cancel states after simulated failures. |
| Permission Denial/Revocation, Quiet Hours (21–8), DST / Timezone Transitions | Automated (`flutter_bridge/test/timezone_test.dart` + `notification_hardening_test.dart`) | **PASSED (Headless)** | Verified Android/iOS platform guard and DST hour preservation. |
| Cold-Start Notification Tap Queue & Account-Mismatch Protection | Automated (`notification_and_navigation_test.dart` + `NotificationActionCoordinator`) | **PASSED (Headless)** | Queues engagement taps via `NotificationActionCoordinator`; enforces active account match. |
| Mandatory Revalidation Before Navigation (Commerce & Reward Notifications) | Automated (`notification_and_navigation_test.dart`) | **PASSED (Headless)** | Fails closed on null, stale (>24h), mismatched-account, or unsafe payment snapshots; permits neutral cart recovery when support unavailable. |
| Android OS `zonedSchedule` Render, Doze Mode & Killed-App Launch Tap | Native Android device | **PENDING DEVICE** | No Android emulator/device available on this host. |
| iOS OS `UNUserNotificationCenter` Lock-Screen, Timezone Change & Cold-Start Tap | Native iOS device | **PENDING DEVICE** | No unlocked iOS simulator/device connected on this host. |
