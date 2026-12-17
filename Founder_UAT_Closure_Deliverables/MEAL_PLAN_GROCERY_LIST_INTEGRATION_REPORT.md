# 7-DAY MEAL PLAN, TARGET CALORIES & GROCERY LIST REPORT (PART D + FOUNDER DESIGN)

**Primary Files:**
- `canonical_repositories/app/lib/core/services/klik/meal_planning_engine.dart`
- `canonical_repositories/app/lib/core/services/klik/klik_chat_router.dart`
- `canonical_repositories/app/lib/core/services/klik/klik_plan_export_service.dart`
- `canonical_repositories/app/lib/features/nutrition/presentation/screens/voice_logging_sheet.dart`
- `canonical_repositories/app/test/founder_uat_closure_test.dart`

---

## 1. Delivered Meal Planning Capabilities (`liteBite` Reference Alignment)

1. **User Target Daily Calories Input & Recalculation:**
   - Added `_openTargetCaloriesDialog` inside `VoiceLoggingSheet` accepting user-configured daily calorie targets (`800–5000 kcal`) and `_tryParseTargetCalories` inside `KlikChatRouter` (wiring both inline-diet and `KlikChatIntent.mealPlanning` / `groceryList` requests).
   - `SevenDayMealPlan.targetDailyCalories`, `PlannedDay.totalCalories`, `PlannedMealSlot.portionSize`, and `PlannedMealSlot.displayPortionSize` added in `MealPlanningEngine`.
   - `generateSevenDayPlan(..., int? targetDailyCalories)` and `retargetPlanCalories()` proportionally scale each slot's calories, protein, carbs, fats, fiber, and `portionSize` so daily totals stay aligned with the user target, and `replaceSingleMeal()` automatically re-runs retargeting after single-slot swaps.
2. **Top Target Calories Summary Card & Portion Display (`liteBite` Reference):**
   - Renders Day `1`–`7` interactive pill selector at the top of the plan card.
   - Displays **`Target Calories/Day`** split bar comparing `PLANNED` vs `REMAINING` calories plus daily `Protein`, `Fiber`, and `Meals` summary.
   - Every meal card renders explicit **`Portion:`** (e.g., `1.2x • 1 bowl`) alongside its final scaled **`kcal`**.
3. **Save, My Plans, Edit Versioning, PDF & Native Share:**
   - `savePlanToLibrary()` and `listSavedPlans()` persist edited plans with version incrementing; `_openSavedMealPlansSheet` lets users reopen, review, and swap meals in previously saved plans.
   - `KlikPlanExportService.generatePdfBytes()` produces a real multi-page pure-Dart `%PDF-1.4` document (`import 'dart:typed_data'`) containing Day 1..7 meals, target calories, and portion sizes.
   - `buildMealPlanShareText()` and `buildGroceryListShareText()` generate privacy-safe share text (no medical conditions / PHI exported by default) routed to the native iOS/Android share sheet (supporting WhatsApp when installed).

---

## 2. Grocery List Consolidation & Confirmed vs. Estimated Clarity

- Replaced duplicate static text rendering in `VoiceLoggingSheet` with `_buildInteractiveGroceryCard` backed by `saveGroceryList()` / `loadSavedGroceryList()`.
- Consolidates compatible units across days/categories (grams/kg, ml/l, counts) and updates immediately whenever any meal swap or calorie retarget occurs.
- `ConsolidatedGroceryItem.isQuantityConfirmed` surfaces explicit `Confirmed qty` vs `Est.` badges both on-screen and inside PDF / text exports.
- Planned meals do **not** automatically write to the nutrition diary or award challenge XP/rewards.
