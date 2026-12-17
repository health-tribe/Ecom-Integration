# 7-Day Meal Planning & Categorized Grocery List Specification

**Source Implementation:** `Health-Tribe-App-integration/lib/core/services/klik/meal_planning_engine.dart` (`MealPlanningEngine`, `SevenDayMealPlan`, `PlannedDay`, `PlannedMealSlot`, `ConsolidatedGroceryItem`, `GroceryCategory`)

## 1. Plan Generation & Personalization
- **Entry Trigger:** `VoiceLoggingSheet` or `KlikNutritionInsightsCard` CTA (`"Help me plan meals"` / `"Help me plan meals for the next seven days"`).
- **Inputs Reused Without Fabrication:**
  - `UserDietaryPreferences` (`dietType`, `allergies`, `excludedIngredients`, `mealsPerDayPreference`, `practicalCookingLevel`)
  - Account-scoped `SavedMealsService` regular meals (`reuse` preferred items naturally across slots)
  - Optional Nutrition Goals (no extreme calorie deficit allowed; balanced practical meals)
- **Granular Review & Single-Slot Replacement:**
  - `replaceSingleMealSlot(plan: ..., dayNumber: 1..7, mealType: ..., replacementIndex: ...)` regenerates/rotates **only that single meal slot** without discarding or regenerating the rest of the 7-day plan (`verified in test`).
- **Confirmation & Separate Storage:**
  - Plans persist strictly in account-scoped `SharedPreferences` (`klik_meal_plan_v1_<accountId>`) after explicit `"Confirm meal plan"`.
  - **Strict Separation:** Confirming or editing a meal plan **never** creates food diary entries (`NutritionLocalStore` remains untouched), **never** awards UCGE challenge XP/coins, **never** alters daily nutrition goals, and **never** places commerce orders.

## 2. Categorized Grocery List Consolidation
- `MealPlanningEngine.buildGroceryList(plan, preferences: ...)` consolidates recurring ingredients across all 7 days, filters excluded/allergy ingredients, and groups into the 5 practical sections:
  1. `Vegetables and fruits`
  2. `Grains and pulses`
  3. `Dairy and alternatives`
  4. `Eggs or permitted protein sources`
  5. `Pantry ingredients`
- Outputs meal occurrence counts (`(N meals)`) when exact household package/gram sizes are unestablished, refusing to fabricate household weights.
