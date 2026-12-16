# Running Background and Lifecycle Verification (Step 2)

**Date:** 2026-12-15  
**Scope:** Android & iOS background location configuration, foreground service, wake lock, lifecycle, and crash recovery.

## 1. Android Configuration (`VERIFIED` statically)

- **`pubspec.lock`:** `geolocator: 14.0.2`, `geolocator_android: 5.0.3`.
- **`android/app/build.gradle.kts`:** `applicationId = "com.healthtribe.app"`, `minSdk = maxOf(flutter.minSdkVersion, 26)`, `compileSdk = flutter.compileSdkVersion`, `targetSdk = flutter.targetSdkVersion`.
- **`android/app/src/main/AndroidManifest.xml`:** Declares `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_LOCATION`, `WAKE_LOCK`, `POST_NOTIFICATIONS`, `ACTIVITY_RECOGNITION`, `INTERNET`, `ACCESS_NETWORK_STATE`. `ACCESS_BACKGROUND_LOCATION` is intentionally **not** requested (user-initiated foreground service is used).
- **Foreground Notification & Wake Lock:** `RunTracker._settings()` configures `ForegroundNotificationConfig(notificationTitle: 'Run in progress', notificationText: 'Health Tribe is recording your active run.', enableWakeLock: true)`.
  - **Limitation:** `geolocator_android 5.0.3` uses a static notification title/text configured at stream start; live-updating distance/pace or Pause/Finish notification action buttons are not supported without a custom native foreground service.

## 2. iOS Configuration (`VERIFIED` statically; Xcode/device build `DEVICE_VERIFICATION_PENDING`)

- **`pubspec.lock`:** `geolocator_apple: 2.3.14`.
- **`ios/Runner/Info.plist`:** Declares `NSLocationWhenInUseUsageDescription`, `NSLocationAlwaysAndWhenInUseUsageDescription`, `NSLocationTemporaryUsageDescriptionDictionary` (`RunTracking`), and `UIBackgroundModes` including `location`.
- **`AppleSettings`:** `LocationAccuracy.best`, `ActivityType.fitness`, `distanceFilter: 0`, `pauseLocationUpdatesAutomatically: false`, `showBackgroundLocationIndicator: true`.
- **Limitation:** iOS force-quit by the user terminates active location delivery; recovery relies on the last persisted `running_v1` checkpoint.

## 3. Lifecycle & Crash Recovery (`AUTOMATED_TEST_VERIFIED`)

- **Checkpoints:** Triggered on every accepted GPS fix, every 5s (`_heartbeat`), on `AppLifecycleState.inactive` (`RunTrackingPage`), on `pause()`, and on `finish()`. Writes are serialized via `RunTracker._writes`.
- **Interrupted Recovery:** `RunChallengeStore.loadDraft()` restores unfinished `running`/`paused` sessions from `running_v1` into `RunTracker(draft: draft)` in `RunState.paused`. It preserves the original `id` UUID and `elapsed` active duration (excluding terminated time) and starts a new route segment on `resume()` so geographic gaps are never bridged.
- **Account Switch / Logout:** `RunTrackingPage.build()` monitors `walletAccountProvider` and pauses + exits if the active account changes.
