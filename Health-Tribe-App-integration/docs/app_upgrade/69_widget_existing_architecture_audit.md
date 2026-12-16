# Phase W1 — Existing Widget Architecture Audit

**Date:** 2026-12-15  
**Repository:** `C:\Project\HealthTribe\Health-Tribe-App` (`aws-production-migration` @ `9aeb192139366793f27b0522c55996dbfd46330c`)  
**Scope:** Read-only audit of Flutter, Android, and iOS home-screen widgets (no source code modified).

---

## 1. Flutter Widget Services, Models & Bindings

| File | Key Classes / Functions | Current Role | Verified Gaps |
|---|---|---|---|
| `lib/features/challenges/services/run_your_way_widget.dart` | `RunYourWayWidget.setAccount`, `refresh`, `snapshot`, `_write` | Syncs `local_run_your_way` to `run_your_way_widget_v1` via `HomeWidget` | `_supported` is Android-only (`iOS` excluded); puts `days.length` into `'distance'` instead of metres; single shared key (no multi-instance). |
| `lib/features/challenges/services/klik_meal_widget.dart` | `KlikMealWidget.setAccount`, `update`, `snapshot`, `_write` | Syncs `local_klik_your_meal` to `klik_meal_widget_v1` | Android-only (`iOS` excluded); single shared key; puts day count into `'distance'`. |
| `lib/core/services/challenge_widget_service.dart` | `ChallengeWidgetService`, `StepWidgetRemoteConfig`, `StepWidgetPayload` | Syncs `challenge_streak_widget_v1` & `step_*` keys to Android & iOS (`group.com.healthtribe.app`) | Single shared key `challenge_streak_widget_v1`; `StepWidgetRemoteConfig` defaults to `#3B82F6` blue in `fromJson` vs `#05A64B` green in constructor. |
| `lib/core/services/step_challenge_widget.dart` | `stepWidgetBindingProvider` | Riverpod binding watching `discoverChallengesProvider` & `officialChallengesProvider` | Lines 84–90 classify any challenge with `NUTRITION_DIARY`/`NUTRITION_SCAN` as meal-only, blocking running selection on combined challenges. |
| `lib/core/services/nutrition_widget_service.dart` | `NutritionWidgetService.initializeWithAuthState`, `onUserAuthenticated` | Serialized account/epoch-safe snapshot writer (`nutrition_widget_snapshot_v1`) | Targets `NutritionWidgetProvider` / `HealthTribeNutritionWidget` (today's macros/snap, not meal challenge progress). |
| `lib/features/challenges/domain/models/challenge_widget_config.dart` | `ChallengeWidgetConfig.fromChallenge` | Resolves preview/sync config from `DiscoverChallenge` | Hardcodes `'Unlock Rs 500'` fallback (line 117), `'You got this !'` (line 49), and blue `0xFF326FCE` for `local_run_your_way` (line 134). |
| `lib/core/services/widget_navigation_coordinator.dart` & `lib/features/challenges/presentation/screens/widget_setup_screen.dart` | Deep link routing & setup UI | Handles `healthtribe://` widget taps & Android/iOS pin prompts | Needs per-instance `challengeId` + `activityCode` routing for R-S, R-M, M-S, M-M. |

---

## 2. Android Native Implementation (`android/app/src/main/`)

- **`RunYourWayWidgetProvider.kt`:** Houses both `RunYourWayWidgetProvider` (`mealChallenge = false`, key `run_your_way_widget_v1`) and `KlikMealWidgetProvider` (`mealChallenge = true`, key `klik_meal_widget_v1`). Switches between `run_your_way_widget_wide` and `run_your_way_widget_compact` when `OPTION_APPWIDGET_MIN_WIDTH >= 235`. Renders a 7-day sliding marker strip (`★`/`◉`/`○`) in wide mode.
- **`ChallengeWidgetProvider.kt`:** Reads `challenge_streak_widget_v1` / `step_*` keys, binds `challenge_widget_layout.xml`, supports cached mascot PNG decoding + `R.drawable.kettlebell` fallback.
- **`NutritionWidgetProvider.kt`:** Reads `challenge_streak_widget_v1` for headline/subtext and binds `healthtribe://camera` + `healthtribe://voice` intents on `nutrition_widget_layout.xml`.
- **XML & Manifest (`AndroidManifest.xml:151-194`):**
  - `run_your_way_widget_info.xml` & `klik_meal_widget_info.xml`: `targetCellWidth="4"`, `targetCellHeight="2"`, `minWidth="110dp"`, `minHeight="110dp"`, `minResizeWidth="110dp"`, `minResizeHeight="110dp"`, `resizeMode="horizontal|vertical"`, `updatePeriodMillis="1800000"`.

---

## 3. iOS Native Implementation (`ios/NutritionWidgetExtension/`)

- **`ChallengeStreakWidget.swift`:** Supports `[.systemSmall, .systemMedium]`, reads `challenge_streak_widget_v1` from `group.com.healthtribe.app`, uses `WidgetLogo` + `Color(5/255, 166/255, 75/255)`. **Gap:** Hardcodes `"3/15 km"` and `"Unlock Rs 500"` in `placeholder()` and fallback `loadEntry()`; does not read `run_your_way_widget_v1` or `klik_meal_widget_v1`.
- **`HealthTribeNutritionWidget.swift`:** Registered in `NutritionWidgetExtensionBundle` with `.supportedFamilies([.systemSmall])` (**`.systemMedium` is missing!**) and green background instead of turquoise-to-mint gradient.
- **`NutritionProvider.swift` / `NutritionSnapshot.swift` / `NutritionWidgetView.swift`:** Power the daily nutrition summary widget via `nutrition_widget_snapshot_v1`.
