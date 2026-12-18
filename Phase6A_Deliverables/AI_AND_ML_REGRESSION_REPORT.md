# AI & ML REGRESSION REPORT — PHASE 6A

**Date:** 2026-12-18  
**Branch:** `feature/phase6-app-personalisation-commerce` (`~/health-tribe-phase6-app`)

## 1. Preserved AI, Speech & ML Invariants
- **Gemini Model & Server Proxy:** `gemini-flash-latest` server proxy retained cleanly (`ApiConstants` / `ApiService`); zero client-side embedded Gemini API keys (`test/klik_stage1b_engines_and_security_test.dart` verified).
- **Zero Extra AI Inference on Recommendations:** `RecommendationContextRequest`, `ContextualRecommendationSlot`, and `KlikChatRouter.tryHandleLocalIntent` (`KlikChatIntent.productDiscovery`) operate deterministically from backend policy / local preferences without triggering Gemini Flash inference just to render or refresh recommendation cards.
- **Shared ML & Speech Services:** `SharedMlHub`, `ImageCompressionService`, `AppSpeechService` (`hi_IN` / `en_IN` locale epoch isolation), and non-food image rejection (`3-outcome ML Kit meal image validation`) preserved unmodified.
- **Guest Fencing & Account Isolation:** Verified across `KlikSessionGuard`, `NutritionChatLocalStore`, `SavedMealsService`, `MealPlanningEngine`, and `RecommendationPreferencesService`.

## 2. Founder Hindi/Hinglish Meal Regression Case Verification
- **Exact Founder Prompt:** `"Besan ki roti, dahi, 1 katori daal aur gavar sabji"`
- **Flutter Router & Pre-Parse Verification (`test/phase6_personalisation_and_recommendations_test.dart`):**
  - `KlikChatRouter.classifyIntent("Besan ki roti, dahi, 1 katori daal aur gavar sabji")` -> `KlikChatIntent.mealTracking` (never intercepted by `productDiscovery`, `groceryList`, `mealPlanning`, or `nutritionTrends`).
  - `KlikChatRouter.tryHandleLocalIntent(...)` returns `null`, preserving passthrough to the server Gemini Flash meal parser (`/api/nutrition/parse-voice`).
- **Consolidated AI Regression Suites (`p0_ai_quality_regression_test.dart`, `klik_stage1b_engines_and_security_test.dart`, `klik_stage1b_voice_and_camera_lifecycle_test.dart`):**
  - Passed **100%** after all Phase 6A edits (verified in `Testing/flutter_cross_module_phase6a.log` & `Testing/extra_regression_suites.log`):
    - Hindi Devanagari & Hinglish local corrections preserved without substitution or item stripping.
    - Non-food image gate rejects non-food inputs and prompts recapture on blank bowls.
    - Shared microphone session ownership & locale isolation preserved.
- **Canonical Backend Baseline Reference (`canonical_repositories/backend` untouched per Agent B ownership):**
  - Note: Direct `TestClient` POST probe against local backend returned `HTTP 401` with synthetic unsigned test header (auth barrier respected; backend auth was NOT bypassed). Prior verified live Gemini probe on unchanged `canonical_repositories/backend` (`AI/AI_LIVE_ACCURACY_REPORT.md`) confirmed all 4 founder items `["Besan ki Roti", "Dahi (Curd)", "Dal", "Gavar Sabji (Cluster Beans)"]` via `live_gemini_flash_latest`.
