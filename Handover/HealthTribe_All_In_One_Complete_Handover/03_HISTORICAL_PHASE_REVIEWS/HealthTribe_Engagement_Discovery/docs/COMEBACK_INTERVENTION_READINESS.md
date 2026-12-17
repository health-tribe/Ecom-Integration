# Comeback Intervention Readiness

**Status: PARTIALLY_READY**

- **Available Inputs:**
  - App open / resume timestamps can be recorded locally in `main.dart` (`_MyAppState.didChangeAppLifecycleState`).
  - Health activity timestamps are available from `StepSnapshot.lastSyncedAt`, `NutritionDiaryEntry.eatingTime` / SQLite `challenge_meal_completions`, `RunChallengeStore` (`started`, `last_confirmed_at`), and `OfficialChallengeProgress.days`.
  - `ReminderPreferences` already defines `inactivityNudgeEnabled` and `inactivityNudgeDays` (default `3`), used by `ChallengeReminderService`.
- **Gaps:**
  - No unified server-side "last meaningful health activity" timestamp endpoint exists; the engagement package must track `lastAppOpenedAt` and `lastHealthActivityAt` locally per account.
  - `ReminderPreferences` has no quiet hours and `_syncWithBackend = false`.
