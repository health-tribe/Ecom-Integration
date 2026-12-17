# Personalized Meal Pattern Engine Specification

**Source Implementation:** `Health-Tribe-App-integration/lib/core/services/klik/meal_pattern_engine.dart` (`MealPatternEngine`, `MealPatternConfig`, `MealPatternSuggestion`, `MealPatternType`)

## 1. Detected Pattern Families (100% Deterministic, 0 Gemini Calls)
1. **Daily Time-Window (`DAILY_TIME_WINDOW`):** e.g., Coffee regularly consumed around `11:00 AM` (`± timeWindowToleranceMinutes`, default `90 min` configurable).
2. **Weekly Day-of-Week (`WEEKLY_DAY_OF_WEEK`):** e.g., Omelette every Sunday morning (same `weekday` & meal category).
3. **Rotating Category Favorites (`ROTATING_CATEGORY`):** Top 2–3 recurring breakfast/lunch/dinner combinations when a user alternates between saved/confirmed favorites.
4. **Evening Snack (`EVENING_SNACK`):** Regularly repeated `snacks` items inside the evening snack window (`16:00–20:30`).

## 2. Scoring, Thresholds & Proposal Config (`MealPatternConfig`)
> **Note:** Default threshold values below are configurable proposals pending founder/admin policy binding in `/api/config/klik`.

| Parameter | Proposed Default | Purpose |
| :--- | :--- | :--- |
| `minEvidenceDaily` | `3` | Minimum confirmed observations before suggesting a daily habit |
| `minEvidenceWeekly` | `2` | Minimum same-weekday observations before suggesting a weekly habit |
| `minConfidence` | `0.55` | Minimum weighted confidence threshold (`[0..1]`) |
| `timeWindowToleranceMinutes` | `90` | Window around typical minutes-from-midnight |
| `staleExpirationDays` | `30` | Observations older than 30 days decay to 0 weight (prevents stale suggestions) |
| `frequencyWeight` | `0.60` | Relative weight of occurrence count (`count / 5.0` clamped) |
| `recencyWeight` | `0.40` | Linear recency decay over `staleExpirationDays` |
| `snoozeDuration` | `18 hours` | `"Not today"` temporary suppression duration |

## 3. Confidence Formula
$$\text{confidence} = 0.60 \times \min\left(1.0,\ \frac{\text{evidenceCount}}{5}\right) + 0.40 \times \max\left(0.0,\ 1.0 - \frac{\text{daysSinceLastSeen}}{\text{staleExpirationDays}}\right)$$

## 4. Safety, Consent & Non-Auto-Logging Guarantees
- **Never Auto-Logs:** Pattern detection produces a `MealPatternSuggestion` banner only (`"You usually have <food> around this time"`). Diary insertion happens ONLY when the user explicitly confirms in `SavedMealDialogs.showTrackSavedMealSheet`.
- **Separate Source Truth:** Suggestions remain strictly separate from `NutritionLocalStore` diary records.
- **Dismissal & Opt-Out (`SharedPreferences` account-scoped):**
  - `"Not today"` -> `suppressForToday` (hidden for `snoozeDuration`).
  - `"Don't suggest again"` -> `suppressPermanently` (adds pattern key to `suppressedPatterns`).
  - Feature master toggle -> `setPersonalizationEnabled(accountId, false)` disables all pattern computation immediately.
- **Account Isolation:** Keys scoped by `<accountId>`; validated cross-account test confirms Account A patterns never surface for Account B.
