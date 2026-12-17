# VOICE & CONTEXTUAL CHAT ACCURACY REPORT

## 1. Root Causes Identified
1. **QA Backend `:8765` Stubbing (`unified_qa_extensions.py`):**
   - `_parse_voice_items` checked only 8 English words and fabricated `[Grilled Paneer Quinoa Bowl, Filter Coffee]` for ANY unmatched utterance or chat message.
   - `POST /api/nutrition/chat` had zero awareness of `conversation_id` meal state or follow-up edits.
2. **Flutter Voice & Chat Pipeline (`app_speech_service.dart`, `voice_logging_sheet.dart`, `klik_chat_router.dart`):**
   - `AppSpeechService.listen` defaulted to `'en_US'` even on Indian devices, reducing `SFSpeechRecognizer` accuracy for Hindi/Hinglish dishes.
   - Voice meal edits failed because `VoiceLoggingSheet` gated edits behind `_mealCorrectionImage != null`.
   - `KlikChatRouter.classifyIntent` hijacked queries containing `"suggest"` or `"protein intake"` into canned templates before reaching `/api/nutrition/chat`.
   - Unrecognized speech (`no_food_detected`) leaked into `/api/nutrition/chat` instead of requesting meal clarification.

## 2. Before vs After Benchmark Results (`qa_tools/tests/test_ai_quality_regression.py` + `p0_ai_quality_regression_test.dart`)

| Case | Input | Stage 5 `:8765` Before | Restored After (`fix/p0-ai-quality-regression` + QA `:8765`) |
|---|---|---|---|
| **Multiple Indian items** | `"Two rotis and one bowl of dal"` | Fabricated `Grilled Paneer Quinoa Bowl + Filter Coffee` (`540 kcal`) | `Whole Wheat Roti (2 pieces)` + `Dal (1 bowl)` = `430.0 kcal` (**Mock/QA deterministic**) |
| **Fractions + liquid** | `"Half a banana and black coffee"` | Only matched coffee (`Filter Coffee`); dropped banana | `Banana (0.5 piece)` + `Black Coffee (1 cup)` |
| **Compound fraction** | `"One and a half bowls of poha"` | Fabricated `Grilled Paneer Quinoa Bowl + Filter Coffee` | `Vegetable Poha (1.5 bowls)` = `375.0 kcal` |
| **Hindi / Hinglish** | `"Do roti aur ek katori dal"` | Fabricated `Grilled Paneer Quinoa Bowl + Filter Coffee` | `Whole Wheat Roti (2 pieces)` + `Dal (1 katori)` |
| **Non-food speech / noise** | `"Hello testing my microphone background noise"` | Fabricated `Grilled Paneer Quinoa Bowl + Filter Coffee` | `error="no_food_detected"`, `items=[]`, polite clarification |
| **Multi-turn edit: scaling** | Follow-up: `"I ate half"` | Fabricated random meal (`540 kcal`) | Retained conversation meal and scaled `430 -> 215.0 kcal` |
| **Multi-turn edit: removal** | Follow-up: `"remove dal"` (`KlikPromptOptimizer.tryLocalRefinement`) | Ignored (`_mealCorrectionImage == null`) | Removed Dal cleanly; retained `Whole Wheat Roti` |
| **Conversational Q&A** | `"How much protein is in 2 rotis and dal?"` / `"What if...?"` | Intercepted by `KlikChatRouter` or Paneer fallback | Preserves context, answers protein/macro total accurately (`18.2g P`) |
| **Out-of-scope redirect** | `"What is bitcoin price today?"` | Returned `Grilled Paneer Quinoa Bowl` on server | Clean Health Tribe scope redirect, `items=[]` |
| **On-device speech locale** | Default mic capture (`AppSpeechService`) | Hardcoded `'en_US'` | Resolves `'en_IN'` when available on iOS/Android |

**Mocked vs Live AI Distinction:**
- Without `GEMINI_API_KEY`, QA backend uses `qa_deterministic_parser` and `qa_contextual_assistant` (transparently flagged `simulated_qa_inference: true`).
- With `GEMINI_API_KEY` exported in server env, all 4 AI endpoints automatically route to live `gemini-flash-latest` with canonical `SCAN_FOOD_PROMPT` and `NUTRITION_CHAT_SYSTEM_PROMPT`.
