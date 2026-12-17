# WIDGET REPAIR REPORT (STAGE 1 CHECKPOINT D) & STAGE 3 HOURLY PROPOSAL

## 1. Immediate Repairs Implemented & Verified (`3be9e87`)

| Platform / File | Defect Fixed | Exact Fix Applied |
|---|---|---|
| **iOS `NutritionWidgetView.swift`** | WGT-04: Ignored `entry.state` (`NutritionSnapshot`), read `challenge_streak_widget_v1`, rendered only `.systemSmall`. | Switched rendering onto `entry.state` (`.loaded`, `.loading`, `.stale`, `.loggedOut`, `.unavailable`) with kcal progress bar and P/C/F/Fib macro pills in `.systemMedium` while retaining `healthtribe://camera` & `healthtribe://voice`. |
| **iOS `HealthTribeNutritionWidget.swift`** | Only supported `.systemSmall`. | Added `.systemMedium` to `.supportedFamilies([.systemSmall, .systemMedium])`. |
| **iOS `ChallengeStreakWidget.swift`** | WGT-02: Hardcoded `"3/15 km"`, `"Unlock Rs 500"`, `"local_run_your_way"`, `progressPercent: 20`; no midnight timeline entry; unencoded `challengeId` query param. | Removed all hardcoded reward/distance fallbacks (`0%` neutral sign-in state when absent), added midnight boundary timeline entry, and URL-encoded `challengeId` via `.urlQueryAllowed`. |
| **Flutter `step_challenge_widget.dart`** | `tracked(record)` returned empty list when `isRunning == true`, zeroing running challenge progress on widgets. | Added explicit `if (isRunning)` branch reading `GPS_RUN` / `RUNNING_DISTANCE` / `RUN` activities and `overview?.running?.target`. |
| **Flutter `nutrition_widget_service.dart`** | `syncCurrentSummary` fell back to `'current_user'` when `ApiService.userId` was null. | Failed closed (`if (uid == null || uid.isEmpty) return;`) and integrated `onUserLoggedOut()` into `AuthSessionCleanupCoordinator`. |
| **Flutter `challenge_widget_service.dart`** | Hardcoded `'Walk 7 days & win rewards'` default string; unbounded `widget_assets/` PNG cache; logout didn't clear Run/Meal/v2 keys & assets. | Replaced copy with `'Build a 7-day movement streak'`; added 20-file LRU eviction in `widget_assets/`; cleared `run_your_way_widget_v1`, `klik_meal_widget_v1`, `_pngPathCache`, and `widget_assets/` on `resetWidget()`. |
| **Android `NutritionWidgetProvider.kt`** | Read `challenge_streak_widget_v1` instead of `nutrition_widget_snapshot_v1`. | Updated to parse `nutrition_widget_snapshot_v1` (`schemaVersion == 1`, `dataStatus`, `summaryDate == LocalDate.now()`) cleanly across `LOGGED_OUT`, `LOADING`, stale, and `TODAY_LOADED` states. |
| **Android `AndroidManifest.xml`** | `.ChallengeWidgetProvider` & `.NutritionWidgetProvider` had `android:exported="true"`. | Set `android:exported="false"` on both widget receivers matching `.RunYourWayWidgetProvider` & `.KlikMealWidgetProvider`. |
| **Android `ChallengeWidgetProvider.kt`** | Fallback `"Walk 7 days & win rewards"` & raw string URL interpolation. | Replaced fallback with `"Daily movement streak"` and built deep-link URI safely with `Uri.Builder().appendQueryParameter(...)`. |
| **Dead Code Cleanup** | Unregistered `StepChallengeWidgetProvider.kt` (referencing missing layout) & unused `step_widget_store.dart`. | Deleted both dead files. |

**Verification:** `test/widget_repair_stage1_test.dart` (`3/3`) + `challenge_widget_service_test.dart` + `meal_logging_widget_and_reminder_test.dart` + `official_challenge_hub_widget_test.dart` = **`20/20` passed**.

---

## 2. Proposed Platform-Compatible Hourly / Time-Window Widget Architecture (`PENDING_FOUNDER_APPROVAL`)

Because neither iOS `WidgetKit` (~40–70 timeline reloads/day budget) nor Android `AppWidgetManager` (`updatePeriodMillis >= 30m` floor) guarantees exact wall-clock hourly wakeup via polling, the approved Stage 3 architecture uses **zero periodic Dart background polling** and relies on OS-native scheduled timeline entries + event-driven pushes:

1. **Pre-Computed Time-Window Timeline Entries (Zero Wakeup Cost):**
   - **iOS (`NutritionProvider`, `ChallengeStreakProvider`):** When the Flutter app writes a snapshot, WidgetKit builds a multi-entry timeline for the rest of the day (`Breakfast window 08:00`, `Midday 12:00`, `Evening 18:00`, `Midnight rollover 00:00`) using the day's snapshot + local window copy, with `.after(nextMidnight)` policy. Zero Dart/Swift background wakeups are spent for normal time-of-day copy shifts.
   - **Android (`ChallengeProgressWidgetProvider` & `WorkManager` / Alarm Exact-Window Trigger Only When Pinned):** Rely primarily on `updatePeriodMillis = 1800000` + event-triggered `HomeWidget.updateWidget()` after meal/run/step/challenge state mutations inside the foreground app. If hourly motivational copy rotation is desired when pinned, schedule a single low-frequency constraints-friendly `WorkManager` window observer or `AlarmManager` non-waking BroadcastReceiver that checks whether at least 1 widget is actually pinned (`appWidgetIds.isNotEmpty`) and exits early when logged out.
2. **Privacy & Logout Invalidation:** Every timeline generator reads `accountId`, `sessionSeq`, and `summaryDate` first; any mismatch renders neutral signed-out / new-day UI immediately.
