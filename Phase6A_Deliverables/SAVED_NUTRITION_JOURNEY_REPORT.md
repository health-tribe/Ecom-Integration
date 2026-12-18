# SAVED NUTRITION JOURNEY REPORT — PHASE 6A

## 1. Entry Points & Design Preservation
- **Bottom of KliK (`KlikInsightPage` — Figma `12746:6989` & `12759:9127`):** `SavedNutritionAccessCard` is placed cleanly after `KlikNutritionInsightsCard` at the bottom of `_innerTabIndex == 1` (`Your Insights`). Existing Nutrition, Fitness, and Health summary cards above remain completely unmodified.
- **Bottom of Nutrition Diary (`NutritionScannerScreen` — Figma `12759:8538`):** The exact same `SavedNutritionAccessCard` widget is placed below all meal-type diary entries inside `_buildFoodLogView`'s `SingleChildScrollView`.
- **No YAP Re-entry Required:** Users reach **My Meals**, **My Meal Plans**, and **My Grocery Lists** in one tap directly from KliK or Nutrition Diary without reopening YAP.
- **Original Log Food Preserved:** Scan / Voice / Chat food logging flows, meal confirmation sheets, and `NutritionService` diary saves remain untouched.

## 2. Shared Repositories & Libraries
All entry points read/write from the same account-isolated (`KlikSessionGuard`) repositories:
1. **My Meals (`SearchMealsPage(initialTab: 'my_meals')` — Figma `12759:8871`):**
   - Uses `SavedMealsService` (`toApiCreateJson()` / `toApiUpdateJson()` aligned to backend `extra="forbid"` schemas).
   - Supports empty state (`"No meal added yet"`), loading, offline `localPendingSync` / `syncFailed` warning banner with manual **Retry sync**, edit portion/name, delete confirmation, and confirmed-only diary reuse (`SavedMealDialogs.showTrackSavedMealSheet`).
   - Duplicate prevention via case-insensitive name deduplication + `_inFlightSaveNames` concurrency lock.
2. **My Meal Plans (`SavedMealPlansScreen` — Figma `12746:10845`):**
   - Lists multiple saved plans (Draft vs Confirmed status pills, `PlanSyncStatusPill`, expected-version stale-guard on edits).
   - Warm `#FFF2DF` pending/failed sync surface with **Retry sync**, plan delete confirmation (`DELETE /api/nutrition/meal-plans/{plan_id}`), and direct **Open** into `SevenDayMealPlanScreen` or **Create with YAP** CTA.
3. **My Grocery Lists (`SavedGroceryListsScreen` — Figma `12759:9061`):**
   - Enumerates multi-version saved grocery snapshots from `MealPlanningEngine.listSavedGroceryLists`, links directly to `GroceryListScreen` (**Open list**) and parent `SevenDayMealPlanScreen` (**View plan**), and supports **Retry sync** & local deletion.

## 3. State Separation Guarantees
- Draft meal plans, Confirmed meal plans, Saved meals, Saved grocery lists, and actual Food Diary entries remain strictly separated in storage and UI.
- Verified via `test/phase6_personalisation_and_recommendations_test.dart`: saving/confirming a 7-day plan or saving a grocery list creates **0** diary entries, **0** XP awards, and **0** wallet/commerce mutations.
- Export helpers (`KlikPlanExportService.buildMealPlanShareText`) exclude account IDs and personal medical conditions.
