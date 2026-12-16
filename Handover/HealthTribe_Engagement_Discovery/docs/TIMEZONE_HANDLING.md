# Timezone & Date Handling

- **Packages:** `timezone: ^0.11.2`, `intl`.
- **Conventions across domains:**
  - **Auth & Running Sync:** Stored as **UTC ISO-8601** (`TokenVault.drift` adjusts for server `Date` header clock drift). `RunDailyProgress` converts `started.toLocal()` for daily aggregation.
  - **Steps & Official Challenges:** Default timezone `'Asia/Kolkata'` (`ActivityStepsService.defaultTimezone`), sends tz-aware ISO-8601 (`+05:30` / local offset) and `YYYY-MM-DD` local date. `stepPhotosProvider` uses `tz.getLocation(progress.timezone)` to map timestamps to challenge day numbers.
  - **Nutrition & Local Reminders:** Local device time (`DateTime.now()`, `tz.local`). `MealReminderService` & `ChallengeReminderService` schedule via `TZDateTime` in `tz.local`.
- **Travel Support:** `tz.local` adapts to device timezone changes on app resume (`replenishRollingWindow`), while server-side challenge `timezone` remains challenge-defined (typically `Asia/Kolkata`).
