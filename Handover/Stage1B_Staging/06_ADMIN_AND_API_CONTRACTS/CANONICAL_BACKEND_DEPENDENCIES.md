# Canonical Backend Dependencies (Windows Backend Agent Ownership)

**Reference Repository (READ-ONLY):** `/Users/nirmalapanchole/health-tribe-middleware-reference` (`htt-flutter`, branch `local-testing`)

## 1. Existing Implemented Endpoints Reused As-Is
- `/api/nutrition/scan-food`, `/api/nutrition/inference/{inference_id}/rerun`, `/api/nutrition/inference/{inference_id}/feedback`
- `/api/nutrition/parse-voice`, `/api/nutrition/chat`, `/api/nutrition/chat/image`, `/api/nutrition/chat/history*`
- `/api/nutrition/diary*`, `/api/nutrition/meals*` (grouped meals + UCGE slot processing), `/api/nutrition/goals`, `/api/nutrition/food-search`, `/api/nutrition/summary`
- `/api/pattern-break/ai/chat` (Focus Switch server-side `gemini-flash-latest` reflection endpoint—now wired from Flutter `focusswitchpage.dart`)

## 2. Canonical Backend Gaps Requiring Implementation (`PENDING_CANONICAL_BACKEND`)
While Flutter provides full account-scoped local persistence adapters for QA and offline resilience, canonical multi-device sync requires:
1. **Saved Meals CRUD & Use Counter (`POST/GET/PUT/DELETE /api/nutrition/saved-meals`):** Persists `SavedMeal` entities without duplicating image binaries or the full nutrition database.
2. **Account Personalization & Dietary Preferences (`GET/PUT /api/nutrition/personalization/preferences` & `GET/PUT /api/nutrition/preferences`):** Persists `personalization_enabled`, pattern snoozes/suppressions, `diet_type`, `allergies`, and `excluded_ingredients`.
3. **Seven-Day Meal Planning & Grocery Consolidation (`POST/GET/PUT /api/nutrition/meal-plans`):** Persists confirmed 7-day meal plans in separate tables strictly isolated from `nutrition_diary` and UCGE award engines.
4. **Aggregated Nutrition Trend Endpoint (`GET /api/nutrition/trends`):** Optional server-side rolling summary matching `NutritionTrendEngine` deterministic schema.
5. **KliK Prompt Optimization Rollout & Config Endpoint (`GET /api/config/klik` + Admin Prompt Management):** Promote compact `scan-food-v2` (`447` chars, `70.1%` shorter, client-computed totals, explicit low-confidence clarification) on `GEMINI_MODEL = "gemini-flash-latest"` while exposing dynamic thresholds and usage telemetry.
