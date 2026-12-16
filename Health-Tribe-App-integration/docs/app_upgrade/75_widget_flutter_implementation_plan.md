# Phase W1 — Phased Flutter & Native Widget Implementation Plan (W2)

**Date:** 2026-12-15  
**Prerequisite:** Founder review and approval of Phase W1 specifications (`69`–`78`). Do **not** begin W2 automatically.

---

## Phase W2.1 — Flutter Shared Domain, Content Library & Config Cleanup
- **Files:** `challenge_widget_config.dart`, `run_your_way_widget.dart`, `klik_meal_widget.dart`, `step_challenge_widget.dart`, `widget_setup_screen.dart`.
- **Work:**
  1. Remove hardcoded `'Unlock Rs 500'`, `'You got this !'`, and blue `0xFF326FCE` from `ChallengeWidgetConfig`; apply Health Tribe green (`#05A64B` / `#0EAC57`) for Running and turquoise-to-mint (`#34E8C4` → `#B8F7E8`) for Meal.
  2. Implement `WidgetMotivationalContentResolver` (using `77_widget_motivational_content_library.csv`) with progress-over-schedule priority and zero-negative-metric guards.
  3. Fix `RunYourWayWidget` & `KlikMealWidget` to support **both Android and iOS** (`App Group: group.com.healthtribe.app`), emit canonical metres + meal counts + genuine streak, and support `widget_instance_<id>_v2` alongside legacy v1 keys.
  4. Support explicit activity selection on combined `RUNNING_DISTANCE` + `NUTRITION_DIARY` challenges.

## Phase W2.2 — Android Native Layouts & Providers (R-S, R-M, M-S, M-M)
- **Files:** `RunYourWayWidgetProvider.kt`, `res/layout/run_your_way_widget_{compact,wide}.xml`, `res/drawable/klik_meal_widget_background.xml`, `res/xml/{run_your_way,klik_meal}_widget_info.xml`.
- **Work:**
  1. Bundle canonical Kettlebell (Running) and Blue Meal Mascot (Meal) PNGs + flame + trophy + meal/camera icons.
  2. Implement responsive `R-S` (2×2) / `R-M` (4×2) and `M-S` (2×2) / `M-M` (4×2) RemoteViews with `OPTION_APPWIDGET_MIN_WIDTH >= 220dp` threshold and per-`appWidgetId` snapshot lookup + `onDeleted` cleanup.

## Phase W2.3 — iOS WidgetKit Extensions (systemSmall & systemMedium)
- **Files:** `ios/NutritionWidgetExtension/ChallengeStreakWidget.swift`, `HealthTribeNutritionWidget.swift`, `Assets.xcassets`.
- **Work:**
  1. Remove hardcoded `"3/15 km"` and `"Unlock Rs 500"` fallbacks in `ChallengeStreakWidget.swift`.
  2. Add `.systemMedium` to `HealthTribeNutritionWidget.swift`, apply turquoise-to-mint gradient + dark navy typography + orange progress bar + blue meal mascot, and wire `Log Meal` deep link (`healthtribe://camera` / challenge meal flow).

## Phase W2.4 — Testing & Device Verification
- Unit tests for placeholder formatting, pluralization, motivational content resolution, progress-over-schedule suppression, and account-switch clearing.
- Physical Android (`720×1640`) launcher resize tests (2×2 and 4×2) and physical iOS (`systemSmall` and `systemMedium`) verification (`DEVICE_VERIFICATION_PENDING`).
