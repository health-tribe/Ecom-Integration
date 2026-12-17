# Saved Meal Functional Specification

**Source Implementation:**
- `Health-Tribe-App-integration/lib/core/models/saved_meal_model.dart` (`SavedMeal`)
- `Health-Tribe-App-integration/lib/core/services/klik/saved_meals_service.dart` (`SavedMealsService`)
- `Health-Tribe-App-integration/lib/features/nutrition/presentation/widgets/saved_meal_dialogs.dart` (`SavedMealDialogs`)
- Integrated UI surfaces:
  - `NutritionCaptureResultScreen` (`nutrition_capture_result_screen.dart`: `"Save as meal"` / `"Not now"` after `"Yu-hoo! Logged!"`)
  - `VoiceLoggingSheet` (`voice_logging_sheet.dart`: `"Save as meal"` / `"Not now"` on logged chat cards)
  - `SearchMealsPage` (`search_meals_page.dart`: `"My Meals"` library tab alongside `"All"` and `"History"`)
  - `KlikInsightPage` (`klik_insight_page.dart`: `"Track <meal>"` confirmation sheet on recurring suggestion)

## Functional Behavior
1. **Post-Confirmation Opt-In:** After a user confirms logging a meal (e.g., `Coffee with milk + Two boiled eggs`), KliK displays `"Save as meal"` and `"Not now"`. Saving opens `SavedMealDialogs.showSaveAsMealDialog` allowing custom meal naming and default meal category (`breakfast`, `lunch`, `dinner`, `snacks`).
2. **Retained Template Fields (`SavedMeal`):**
   - `id`, `accountId` (strict account isolation)
   - `name` (user-friendly custom name)
   - `items` (`NutritionFoodItem` list preserving quantities, units, serving descriptions, calories, protein, carbs, fat, fiber)
   - `defaultMealType`, `valueSource` (`USER_CONFIRMED` / `AI_ESTIMATED` / `VERIFIED_DATABASE`)
   - `imageRef` (existing reference string only—never duplicates image binaries or the full nutrition database)
   - `lastUsedAt`, `createdAt`, `updatedAt`, `useCount`
3. **CRUD & Portion Scaling Before Repeat Logging:**
   - **List / Filter:** `SavedMealsService.listSavedMeals(accountId: ...)` sorted by `lastUsedAt` / `updatedAt`.
   - **Edit:** `SavedMealDialogs.showEditSavedMealDialog` updates meal name, default category, and uniform portion scale without mutating past confirmed diary rows.
   - **Delete:** `SavedMealsService.deleteSavedMeal` removes the reusable template only.
   - **Track Again (`trackSavedMeal`):** Requires explicit `userConfirmed: true`, opens `SavedMealDialogs.showTrackSavedMealSheet` with live portion multiplier (`0.5x`, `1x`, `1.5x`, `2x`) and category selector, then writes a **brand new dated diary entry** (`saveGroupId` unique key, `source: 'saved_meal'`) with **0 Gemini calls** and preserves UCGE eligibility through `NutritionService.saveMealBatch` (never awarding challenge points directly from the CTA itself).
4. **Account Isolation & Idempotency:** Stored in SQFlite `local_cache` keyed strictly under `klik_saved_meals_v1:<accountId>` with unique `client_save_key` / `saveGroupId` per confirmation.
