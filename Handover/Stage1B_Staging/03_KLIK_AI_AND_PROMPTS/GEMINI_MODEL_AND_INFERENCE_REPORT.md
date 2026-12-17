# Gemini Model & Inference Report

## 1. Selected Model Retention (Founder Policy)
- **Canonical Backend Model Identifier (`htt-flutter/routers/health.py:61`):** `GEMINI_MODEL = "gemini-flash-latest"`
- **Flutter Constant (`lib/core/services/klik/klik_ai_contracts.dart:4`):** `kCanonicalGeminiModel = 'gemini-flash-latest'`
- **Founder Compliance:** The model identifier was **NOT** changed or upgraded. Focus Switch previously hardcoded a separate direct Gemini REST URL (`gemini-2.5-flash-preview-09-2025` with an embedded API key); Stage 1B remediated this by removing the embedded key and direct Google endpoint and routing Focus Switch through `POST /api/pattern-break/ai/chat`, which executes server-side on `gemini-flash-latest`.

## 2. Server-Side Credential Architecture
- **Staging Secret ARN:** `arn:aws:secretsmanager:ap-south-1:497119757289:secret:healthtribe/staging/api-BaJV2e:GEMINI_API_KEY::`
- **Production Secret ARN:** `arn:aws:secretsmanager:ap-south-1:497119757289:secret:healthtribe/production/api-sjWCFG:GEMINI_API_KEY::`
- Verified from `ecs-task-definition-staging.json` and `routers/health.py:59` (`GEMINI_API_KEY = os.environ.get("GEMINI_API_KEY", "")`).
- Flutter holds zero Gemini keys in Dart code, assets, or mobile build configs.

## 3. Canonical Inference Endpoints (`htt-flutter`)
1. `POST /api/nutrition/scan-food` — Multipart JPEG image (`MAX_IMAGE_SIZE`, client single-pass `800px` / `q70`), `AI_NUTRITION_PROMPT_VERSION = "scan-food-v1"`, `gemini-flash-latest`.
2. `POST /api/nutrition/inference/{inference_id}/feedback` — Records user feedback on prior inference.
3. `POST /api/nutrition/inference/{inference_id}/rerun` — Re-evaluates existing stored inference photo with user correction without re-uploading binary pixels (`routers/nutrition.py:1173`).
4. `POST /api/nutrition/parse-voice` — Parses text/STT transcript into structured food items (`routers/nutrition.py:1368`).
5. `POST /api/nutrition/chat` — Stateful nutrition AI conversation (`routers/nutrition.py:1493`).
6. `POST /api/nutrition/chat/image` — Multimodal chat message with uploaded image (`routers/nutrition.py:1618`).
7. `POST /api/pattern-break/ai/chat` — Server-side Focus Switch reflection AI (`routers/pattern_break.py:414`).

## 4. Client Inference Optimizations Added in Stage 1B
- **Local Deterministic Bypass (`KlikPromptOptimizer` + `KlikChatRouter`):**
  - Quantity/multiplier corrections (`"2x"`, `"half"`, `"1.5x"`) recalculate item macros and totals deterministically via `KlikPromptOptimizer.tryLocalRefinement` & `NutritionTotalCalculator`—eliminating redundant rerun API calls.
  - Saved-meal re-tracking (`"Track again"`), recurring pattern suggestions (`MealPatternEngine`), 7/14/30-day observations (`NutritionTrendEngine`), 7-day plan generation & single-slot swaps (`MealPlanningEngine`), and categorized grocery consolidation execute locally on confirmed diary data with **0 Gemini calls**.
- **Prompt Injection Defense & Scope Guard:**
  - `KlikPromptOptimizer.sanitizeUserInput` strips control characters, neutralizes instruction-override substrings (`ignore previous instructions`, `system:`, `jailbreak`, etc.), and bounds inputs before calling `/api/nutrition/parse-voice`, `/api/nutrition/chat`, `/api/nutrition/chat/image`, and `/api/nutrition/inference/{id}/rerun`.
  - `KlikPromptOptimizer.isWithinKlikScope` keeps `VoiceLoggingSheet` nutrition chat strictly bounded to KliK domains.
- **Session & Timeout Hardening:** `KlikSessionGuard` and per-request `_requestEpoch` abort UI mutations if user logs out, switches accounts, or starts a `"New Topic"` before Gemini returns.
