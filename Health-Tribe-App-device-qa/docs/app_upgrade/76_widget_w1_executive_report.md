# Phase W1 — Dynamic Running & KliK Meal Widgets Executive Report

**Date:** 2026-12-15  
**Repository:** `C:\Project\HealthTribe\Health-Tribe-App` (`aws-production-migration` @ `9aeb192139366793f27b0522c55996dbfd46330c`)  
**Status:** Read-only architecture, content, and design audit complete (no source code modified).

---

## 1–4. Existing Widget Implementations
- **Running Widget (`VERIFIED`):** `RunYourWayWidget` (`run_your_way_widget.dart`) + `RunYourWayWidgetProvider.kt` syncs `run_your_way_widget_v1` on **Android only** (`iOS` excluded). `ChallengeStreakWidget.swift` reads `challenge_streak_widget_v1` on iOS `[.systemSmall, .systemMedium]` but hardcodes `"3/15 km"` and `"Unlock Rs 500"`.
- **Meal Widget (`VERIFIED`):** `KlikMealWidget` (`klik_meal_widget.dart`) + `KlikMealWidgetProvider` syncs `klik_meal_widget_v1` on **Android only**. `NutritionWidgetProvider.kt` & `HealthTribeNutritionWidget.swift` handle daily snap/voice (`nutrition_widget_snapshot_v1`), and iOS `HealthTribeNutritionWidget` only supports `[.systemSmall]` (`.systemMedium` is `CONFIRMED_MISSING`).
- **Android XMLs (`VERIFIED`):** `run_your_way_widget_info.xml` and `klik_meal_widget_info.xml` configure `targetCellWidth="4"`, `targetCellHeight="2"`, `minWidth="110dp"`, `minHeight="110dp"`, `resizeMode="horizontal|vertical"`.

## 5–7. Figma Assets, Placeholder Defects & Corrected Content
- **Figma Assets (`VERIFIED`):** Inspected `widget_run_small__12004_3821.png`, `widget_run_medium__12284_22550.png`, `widget_run_medium__12284_22607.png`, `widget_meal_small__12004_4827.png`, `widget_meal_medium__12004_4890.png`, `widget_slot_meal_breakfast_medium__12284_24248.png`, `mascot_meal_widget__12004_5235.svg`, and `widget_hourly_schedule_v1.json`.
- **Figma Content Defects (`VERIFIED`):**
  - `widget_meal_medium__12004_4890.png` displays running metrics (`3.2 km done`, `11.7 km left to 15 km` with arithmetic error `3.2+11.7=14.9`) on a Meal widget.
  - `widget_meal_small__12004_4827.png` mixes `3/7 days` and `6/10 days`, and `You got this !` has spacing punctuation errors.
  - `widget_run_medium__12284_22550.png` / `22607.png` use purple/blue backgrounds and a green monster instead of Health Tribe green + yellow Kettlebell mascot.
- **Corrected Content:** Full state-by-state motivational library (`R-S`, `R-M`, `M-S`, `M-M`) documented in [77_widget_motivational_content_library.csv](77_widget_motivational_content_library.csv).

## 8–13. Four Primary Layout Specifications (`PROPOSED`)
- **R-S (`2×2` / `systemSmall`) & R-M (`4×2` / `systemMedium`):** Health Tribe green (`#05A64B`/`#0EAC57`), Kettlebell mascot, white primary text, yellow progress bar (`#FACC15`), flame only when `streak > 0`, milestone strip + trophy on R-M.
- **M-S (`2×2` / `systemSmall`) & M-M (`4×2` / `systemMedium`):** Turquoise-to-mint gradient (`#34E8C4` → `#B8F7E8`), blue meal mascot with yellow cap, dark navy text (`#111827`), orange progress bar (`#F97316`), meal-count or day-count metrics, `Log Meal` CTA on M-M, no running metrics/icons.

## 14–20. Configuration, Hardcoded Values, Offline & Multi-Instance
- **Existing Hardcoded Values (`VERIFIED`):** `'Unlock Rs 500'` and `0xFF326FCE` in `challenge_widget_config.dart`; `"3/15 km"` and `"Unlock Rs 500"` in `ChallengeStreakWidget.swift`; `days.length` written to `'distance'` in `RunYourWayWidget.snapshot`.
- **Offline & Account Safety (`VERIFIED` / `PROPOSED`):** `NutritionWidgetService` uses `accountId` + `sessionSeq` guards; `RunYourWayWidget` / `KlikMealWidget` clear on `setAccount(null)`. Extend to `widget_instance_<id>_v2` with explicit activity selection on combined challenges.
- **Exact Source References:** `run_your_way_widget.dart`, `klik_meal_widget.dart`, `challenge_widget_service.dart`, `step_challenge_widget.dart`, `nutrition_widget_service.dart`, `challenge_widget_config.dart`, `RunYourWayWidgetProvider.kt`, `ChallengeWidgetProvider.kt`, `NutritionWidgetProvider.kt`, `ChallengeStreakWidget.swift`, `HealthTribeNutritionWidget.swift`.

## 21–22. Recommended W2 Scope & Founder Decisions Required
- **Recommended W2 Order:** W2.1 (Flutter shared config + iOS Dart sync + motivational resolver) → W2.2 (Android R-S/R-M/M-S/M-M layouts) → W2.3 (iOS `systemSmall`/`systemMedium` + turquoise meal widget) → W2.4 (Tests + physical device checks).
- **Founder Design Decisions Required:**
  1. Confirm whether Running Small (`R-S`) should display **daily** progress (`1.5 / 3 km`) or **cumulative** challenge progress (`3.0 / 15 km`) as the default when a challenge has both.
  2. Confirm whether `HealthTribeNutritionWidget` on iOS should switch its `.systemSmall` background from green to the turquoise-to-mint gradient to match Android `M-S` and Figma.
  3. Confirm whether `Commit Now` / offer badges should remain completely absent from home-screen widgets until backend sponsored offers are live.
