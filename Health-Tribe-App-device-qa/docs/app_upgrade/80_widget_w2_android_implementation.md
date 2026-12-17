# Phase W2.2 — Android Native Widget Implementation

**Date:** 2026-12-15  
**Files:**
- `android/app/src/main/kotlin/com/healthtribe/app/RunYourWayWidgetProvider.kt`
- `android/app/src/main/res/layout/run_your_way_widget_compact.xml`
- `android/app/src/main/res/layout/run_your_way_widget_wide.xml`
- `android/app/src/main/res/drawable/run_your_way_widget_background.xml`
- `android/app/src/main/res/drawable/klik_meal_widget_background.xml`
- `android/app/src/main/res/drawable/run_your_way_widget_progress.xml`
- `android/app/src/main/res/drawable/klik_meal_widget_progress.xml`
- `android/app/src/main/res/drawable/widget_pill_white.xml`
- `android/app/src/main/res/drawable-nodpi/klik_meal_widget_mascot.png`

---

## 1. Four Native Layouts (`R-S`, `R-M`, `M-S`, `M-M`)
- **Running (`R-S` 2×2 & `R-M` 4×2):** Health Tribe Green (`#05A64B`), yellow running kettlebell mascot (`run_your_way_widget_mascot.png`), white primary text, yellow `#FACC15` progress fill on `#6EE7B7` track, flame icon visible only when `streakDays > 0`, 7-day sliding milestone strip + trophy on `R-M`.
- **Meal (`M-S` 2×2 & `M-M` 4×2):** Turquoise-to-mint gradient (`#34E8C4` → `#B8F7E8`), blue meal mascot with yellow cap (`klik_meal_widget_mascot.png`), dark navy `#111827` text, orange `#F97316` progress fill on `#CBD5E1` track, and `Log Meal` CTA (`healthtribe://camera`) on `M-M`.
- **Responsive Sizing:** `ChallengeProgressWidgetProvider.render` switches between compact (`2×2`) and wide (`4×2`) via `OPTION_APPWIDGET_MIN_WIDTH >= 220dp` and `onAppWidgetOptionsChanged`.
