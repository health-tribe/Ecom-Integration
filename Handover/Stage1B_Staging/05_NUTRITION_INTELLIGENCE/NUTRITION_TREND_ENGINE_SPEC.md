# Nutrition Trend Engine Specification

**Source Implementation:** `Health-Tribe-App-integration/lib/core/services/klik/nutrition_trend_engine.dart` (`NutritionTrendEngine`, `NutritionTrendReport`, `NutritionObservation`, `UserDietaryPreferences`)

## 1. Supported Deterministic Observation Windows
- **7-day**, **14-day** (default), and **30-day** rolling diary windows computed in Dart directly from `NutritionLocalStore` / diary maps without any Gemini inference calls.

## 2. Deterministic Signals & Evidence Requirements
Every `NutritionObservation` carries mandatory provenance fields: `windowDays`, `recordedDays`, `dataCompleteness`, `confidence` (`high` / `medium` / `low`), `limitations`, `evidenceSummary`, optional `applicableTarget`, and contextual CTAs:
1. **`INSUFFICIENT_DATA` (`< 3` recorded days in window):** Explicitly communicates incomplete diary logging rather than hallucinating nutritional deficiencies.
2. **`FIBRE_TREND`:** Computes recorded fibre mean vs configured target (`goals?.dailyFiber`, fallback neutral reference if unset—never invents a clinical deficit diagnosis). Flags low fibre days across recorded days.
3. **`PROTEIN_VARIANCE`:** Measures protein coefficient of variation / spread across recorded days (e.g., high day-to-day protein swing).
4. **`MISSING_MEALS`:** Identifies consistently unrecorded meal categories (`breakfast`, `lunch`, `dinner`) separately from actual zero intake.
5. **`VEGETABLE_VARIETY`:** Counts distinct plant/produce tokens across recorded meals (`spinach/palak`, `broccoli`, `carrot`, `tomato`, `bhindi`, `gobi`, `lauki`, etc.).
6. **`MEAL_TIMING_IRREGULARITY`:** Computes standard deviation / spread of `eatingTime` for comparable daily meal slots.

## 3. Clinical & Safety Guardrails
- Never diagnoses medical deficiencies (`"insufficient"` / `"below configured target"` phrasing only).
- Distinguishes `recordedDays` vs missing days, and `USER_CONFIRMED` vs `AI_ESTIMATED`.
- Respects `UserDietaryPreferences` (`dietType`: `omnivore | vegetarian | eggetarian | vegan`, `allergies`, `excludedIngredients`, `medicalConditions`) when generating contextual CTA suggestions (e.g., allergies `peanut`, `dairy` strictly exclude matching options).
- Never recommends extreme calorie deficits or restrictive crash diets.
