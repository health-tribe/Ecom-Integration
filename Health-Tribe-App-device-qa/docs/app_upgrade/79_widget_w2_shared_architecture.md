# Phase W2.1 — Shared Flutter Widget Architecture

**Date:** 2026-12-15  
**Files:**
- `lib/core/services/widget_motivational_engine.dart`
- `lib/features/challenges/domain/models/dynamic_widget_snapshot.dart`
- `lib/features/challenges/domain/models/challenge_widget_config.dart`
- `lib/features/challenges/services/run_your_way_widget.dart`
- `lib/features/challenges/services/klik_meal_widget.dart`
- `lib/core/services/step_challenge_widget.dart`

---

## 1. Versioned Snapshot Architecture (`schemaVersion = 2`)
- `DynamicWidgetSnapshot` separates template, official challenge config, user activity progress (canonical metres / meals), instance preferences, motivational message, and mascot state.
- Never stores raw GPS routes, credentials, selfies, or private meal photos.
- Never stores `days.length` in the `'distance'` field.

## 2. Running & Meal Progress Resolution
- **`resolveRunningWidgetSnapshot`:** Supports daily, cumulative, and both targets (`R-S` prioritizes daily; `R-M` shows daily + overall summary). Excludes rejected runs (`rejectedRunIds`), surfaces offline pending / sync failed states, and computes genuine consecutive-day `streakDays` separately from `currentDay`.
- **`resolveMealWidgetSnapshot`:** Supports configurable `1..N` meal targets (`1`, `3`, `5+`), distinguishes zero-log enrolled from unenrolled, and suppresses obsolete meal-slot reminders when daily target is met.
- **Combined Challenges:** `stepWidgetBindingProvider` + `widgetActivityPreferenceProvider` allow explicit `'running'`, `'meal'`, or `'steps'` selection instead of forcing meal-only.

## 3. Motivational Content Engine
- `WidgetMotivationalEngine.resolve` enforces progress-over-schedule priority, pluralization (`1 day` / `2 days`, `1 meal` / `2 meals`), localization-ready placeholders, and removes `'Unlock Rs 500'` and `'You got this !'`.
