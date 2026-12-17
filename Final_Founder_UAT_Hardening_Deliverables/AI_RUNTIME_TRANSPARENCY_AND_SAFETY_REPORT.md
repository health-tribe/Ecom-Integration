# AI RUNTIME TRANSPARENCY & SAFETY REPORT

**Primary Files Modified:**
- `Health-Tribe-App-device-qa/qa_server/unified_qa_extensions.py`
- `canonical_repositories/app/lib/core/services/nutrition_service.dart`
- `canonical_repositories/app/lib/features/nutrition/presentation/screens/voice_logging_sheet.dart`
- `canonical_repositories/app/lib/core/services/klik/meal_planning_engine.dart`
- `canonical_repositories/app/lib/core/services/klik/klik_chat_router.dart`

---

## 1. Elimination of Silent Simulated AI Substitution

Previously in `unified_qa_extensions.py`, `/api/nutrition/parse-voice`, `/api/nutrition/chat`, and `/api/pattern-break/ai/chat` caught live Gemini exceptions with `except Exception: pass` and fell straight through to deterministic QA regex parsing (`qa_deterministic_parser`) or generic QA templates (`qa_contextual_assistant`).

### Hardened Runtime Behavior
1. **Live Gemini Configured (`_gemini_live_client() is not None`, model retained as `gemini-flash-latest`):**
   - If live inference succeeds -> returns `simulated_qa_inference: False`, `source_mode: "live_gemini_flash_latest"`, `model: "gemini-flash-latest"`.
   - If live inference fails (e.g., `503 Service Unavailable`, quota/timeout) -> returns explicit structured error `{"error": "live_gemini_unavailable", "retryable": True, "simulated_qa_inference": False, "source_mode": "live_gemini_error", "message": ...}`. It **never** silently substitutes simulated responses unless an explicit test harness header `X-QA-Allow-Fallback: true` is sent.
2. **Offline / Unconfigured QA Mode (`GEMINI_API_KEY` absent):**
   - Photo scanning returns `"error": "inference_unavailable"`, `"requires_gemini_key": True` (never random meal guesses).
   - Deterministic QA voice/chat simulation sets `"simulated_qa_inference": True`, `"source_mode": "qa_deterministic_parser"` / `"qa_contextual_assistant"`, preserving `previous_items` + `conversation_id` across turns and corrections (`/inference/{id}/rerun` updated to support live Gemini + retryable error surfacing).
3. **Flutter Handling (`NutritionService` & `VoiceLoggingSheet`):**
   - `NutritionInferenceMetadata` parses `sourceMode`, `modelName`, `isSimulatedQaInference`, and `retryable`, updated on `scanFood`, `parseVoiceText`, and `rerunInference`.
   - `VoiceLoggingSheet` intercepts `live_gemini_unavailable` and `inference_unavailable` directly (no fallback into generic chat) and surfaces clear user-facing error + retry messaging (`retryPrompt`).

---

## 2. Regional Meal Verification & Target Safety

- Retested `"Besan ki roti, dahi, 1 katori daal, and gavar sabji"` across English, Hinglish, and Devanagari (`आज मैंने बेसन की रोटी, दही, एक कटोरी दाल और गवार सब्जी खाई`), plus Hindi negation (`Actually दो रोटी नहीं, एक रोटी खाई थी`), with anti-substitution and anti-omission checks passing in automated Flutter (`founder_uat_closure_test.dart`) and Pytest (`test_founder_uat_closure.py`).
- External upstream Gemini key check previously returned `503 Service Unavailable` (`PENDING_LIVE_GEMINI_API_AVAILABILITY`). Physical iPhone live accuracy remains `PENDING_FOUNDER_UAT` until the founder exercises it with a live responsive key.
- Daily meal target scaling enforces safe `1200–4000 kcal/day` bounds and cross-checks authoritative `NutritionService.getGoals()`.
