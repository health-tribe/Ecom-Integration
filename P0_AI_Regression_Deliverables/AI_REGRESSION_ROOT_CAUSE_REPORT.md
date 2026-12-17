# HEALTH TRIBE — P0 AI QUALITY REGRESSION ROOT CAUSE REPORT

**Date:** 2026-12-17  
**Branch (Investigation & Fix):** `fix/p0-ai-quality-regression` in `canonical_repositories/app` (preserving `integrate/stage5-final-app` @ `7c053e9` intact)  
**Target Build:** `com.healthtribe.app` (`FLAVOR=dev`, `API_BASE_URL=http://192.168.1.16:8765`, signed `--profile`)

---

## 1. Executive Summary of Actual Inference Path on Founder's iPhone

During physical iPhone QA against `http://192.168.1.16:8765`, the consolidated app hit `Health-Tribe-App-device-qa/qa_server/run_qa_backend.py` + `unified_qa_extensions.py` with **`GEMINI_API_KEY` absent from the local Mac environment**. All six founder-reported symptoms resulted from **compounding defects across both the local QA server and Stage 1B / Stage 5 Flutter changes**:

| Symptom | Primary Root Cause (QA Server `:8765`) | Secondary Root Cause (Flutter Client `Stage 1B / Stage 5`) |
|---|---|---|
| **1. Non-food images identified as random foods** | `POST /api/nutrition/scan-food` ignored image bytes and unconditionally returned `[Masala Oats Bowl, Boiled Eggs]`. | `SharedMlHub.containsFoodLocally` had zero callers in `FullCameraScreen` or `VoiceLoggingSheet._processPickedImage`. |
| **2. ML Kit non-food rejection ineffective** | Backend never emitted `{"error": "not_food"}`. | Stage 1B (`1d08992`) lowered confidence `0.50 -> 0.40`, failed open on empty labels (`if (labelTexts.isEmpty) return true;`), and returned `true` on bare dishware (`bowl`, `plate`, `cup`, `bottle`). |
| **3. Food identification accuracy deteriorated** | Local QA `:8765` did not invoke `gemini-flash-latest` and masqueraded synthetic fixtures as vision results. | `KlikPromptOptimizer.buildOptimizedPrompt` stripped detailed visible-portion rules, liquid/countable examples, and explicit `"not_food"` guidance. |
| **4. Voice interpretation accuracy deteriorated** | `_parse_voice_items` checked only 8 English substrings and fabricated `[Grilled Paneer Quinoa Bowl, Filter Coffee]` for unmatched speech, fractions, or Hindi/Hinglish. | `AppSpeechService` hardcoded `en_US` instead of `en_IN` for Indian/Hinglish terms; `no_food_detected` noise was silently forwarded to `/chat`. |
| **5. Chat returning irrelevant/random answers** | `POST /api/nutrition/chat` fed every chat message straight into `_parse_voice_items()`, ignoring conversation history and replying `"YAP estimate for Grilled Paneer Quinoa Bowl, Filter Coffee"`. | `VoiceLoggingSheet` gated edits behind `(_isMealCorrectionMode && _mealCorrectionImage != null)`, blocking follow-up edits on voice meals; `KlikChatRouter` intercepted natural food/protein questions before backend chat. |
| **6. Optimized prompts & chat behavior lost** | `unified_qa_extensions.py` lacked `NUTRITION_CHAT_SYSTEM_PROMPT` & conversation history replay. | Stage 1B `buildOptimizedPrompt` over-compressed `SCAN_FOOD_PROMPT` (`1495` chars -> compact template) without preserving accuracy constraints. |

---

## 2. Corrections Applied (`fix/p0-ai-quality-regression`)

1. **Three-Outcome On-Device Food Validation Gate (`lib/core/services/ml/shared_ml_hub.dart`):**
   - Restored confidence threshold `0.50`.
   - Eliminated fail-open behavior for `labelTexts.isEmpty` and bare dishware (`bowl`/`plate`/`cup`).
   - Added `validateFoodImage()` classifying `validFood`, `clearlyNonFood`, and `ambiguousNeedClarification` (including pixel luminance/dynamic-range check for blank/obstructed frames).
   - Wired the gate into `FullCameraScreen._processNutritionCapture` and `VoiceLoggingSheet._processPickedImage`.
2. **Restored Prompt Integrity (`lib/core/services/klik/klik_prompt_optimizer.dart`):**
   - Added `buildCanonicalRestoredPrompt()` preserving verbatim canonical rules from `canonical_repositories/backend/routers/nutrition.py` (`scan-food-v1`, `parse-voice`, `NUTRITION_CHAT_SYSTEM_PROMPT`) alongside enhanced `buildOptimizedPrompt()` and `tryLocalRefinement()` supporting fractional scaling and item removal (`remove <item>`).
3. **Voice & Multi-Turn Chat Fixes (`app_speech_service.dart`, `host_speech_to_text_adapter.dart`, `klik_chat_router.dart`, `voice_logging_sheet.dart`, `nutrition_service.dart`):**
   - Default speech locale resolves `en_IN` when supported on-device (fallback system/`en_US`).
   - Unlogged voice & scanned meal confirmations both support inline scaling, additions, removals, and substitutions while keeping `conversation_id`, `compactHistory`, and `previous_items`.
   - Narrowed `KlikChatRouter.classifyIntent` so natural food/protein questions flow to contextual nutrition chat rather than canned 9-item templates.
   - `NutritionService.scanFood` explicitly handles `not_food`, `ambiguous_image`, and `inference_unavailable` instead of inventing meals.
4. **Honest Local QA Server & Optional `GEMINI_API_KEY` Pass-Through (`Health-Tribe-App-device-qa/qa_server/unified_qa_extensions.py`):**
   - When `GEMINI_API_KEY` is configured on the server, routes proxy real `gemini-flash-latest` inference with canonical prompts & 16-turn conversation history.
   - When `GEMINI_API_KEY` is absent (current Mac QA state), `/api/nutrition/scan-food` returns honest `{"error": "inference_unavailable", "requires_gemini_key": true, "items": []}` (zero synthetic food guesses); `/api/nutrition/parse-voice` runs deterministic Indian/English/Hinglish quantity parsing and returns `no_food_detected` on non-food speech; `/api/nutrition/chat` maintains per-`conversation_id` `last_items` & message history.
