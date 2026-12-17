# Sample Interactive Chat, Saved Meal, Observation & Meal Planning Journeys

## Journey 1: Track Photo Meal -> Save as Meal -> Repeat Without Rescanning
1. User logs `Filter Coffee with Milk + Two Boiled Eggs` (241 kcal) in `NutritionCaptureResultScreen`.
2. Post-log card displays `"Yu-hoo! Logged!"` alongside `"Save as meal"` and `"Not now"`.
3. User taps `"Save as meal"` -> names it `"Morning Coffee & Eggs"` (Breakfast) -> stored per account in `SavedMealsService`.
4. Next day in `SearchMealsPage` `"My Meals"` tab, user taps `"Track again"`, adjusts portion multiplier (`1.0x`), confirms `"Confirm & Log Meal"` -> writes new dated diary record (`source: "saved_meal"`) with 0 Gemini calls.

## Journey 2: Recurring Coffee Pattern Suggestion (Zero Auto-Logging)
1. `MealPatternEngine` observes confirmed `Black Coffee` around 11:00 AM across `>= 3` days.
2. `KlikInsightPage` (`KlikNutritionInsightsCard`) surfaces: `"You usually have Black Coffee around 11:00 AM."`
3. Actions offered: `"Track Black Coffee"`, `"Not today"`, `"Don't suggest again"`. Nothing is auto-logged until explicit confirmation.

## Journey 3: 14-Day Low-Fibre Observation -> Contextual Food Suggestions -> 7-Day Plan -> Grocery List
1. `NutritionTrendEngine.analyzeWindow(windowDays: 14)` detects 7 recorded days averaging `9.0g` fibre vs `28.0g` configured target.
2. `KlikNutritionInsightsCard` surfaces neutral non-diagnostic observation with evidence (`7 recorded days`, `50% completeness`) + CTAs (`"Suggest fibre-rich foods"`, `"Suggest a breakfast option"`, `"Help me plan meals"`).
3. User taps `"Help me plan meals"` -> `VoiceLoggingSheet` generates 7-day plan reusing saved meals & dietary exclusions cleanly -> user taps `"Build grocery list"` -> produces consolidated list grouped under `Vegetables and fruits`, `Grains and pulses`, `Dairy and alternatives`, `Eggs or permitted protein sources`, and `Pantry ingredients`.
4. User taps `"Confirm meal plan"` -> persists separate from food diary without triggering diary writes, points, or purchases.
