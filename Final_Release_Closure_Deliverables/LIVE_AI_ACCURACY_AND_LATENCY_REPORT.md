# LIVE AI ACCURACY, DIAGNOSTICS & LATENCY REPORT

**Retained Model:** `gemini-flash-latest` (no model upgrade, no duplicate ML plugins)  
**Secrets Posture:** Server-side `GEMINI_API_KEY` from `canonical_repositories/backend/.env` only (`KEY_SET: True`, `LEN: 39`, `SHA256[:8]: 442a9ab2`). Zero client-side Gemini keys exist in Flutter or Web Admin.

---

## 1. Root Causes Investigated & Code Fixes Applied (`da55f60`)

1. **Upstream `404 NOT_FOUND` -> Fixed via `v1beta` (`services/nutrition_ai.py`, `routers/health.py`):**
   - Google's `v1` endpoint rejected `gemini-flash-latest` (`404 NOT_FOUND`). Switched `HttpOptions` to `api_version="v1beta"`.
2. **Upstream `504 DEADLINE_EXCEEDED` at 15s -> Raised timeout to `30000ms` & enforced structured JSON (`services/nutrition_ai.py`, `routers/nutrition.py`):**
   - Modern `gemini-flash-latest` (alias routing to Gemini Flash thinking/multimodal backend) exceeded `15000ms` on complex multimodal/Hinglish prompts. Increased `HttpOptions(..., timeout=30000)` and enabled `GenerateContentConfig(temperature=0.2, response_mime_type="application/json")` on structured JSON routes (`scan-food`, `parse-voice`, `rerun`) when running real `genai.Client`.
3. **Upstream `400 INVALID_ARGUMENT` masked as HTTP 500 -> Fixed (`services/nutrition_ai.py`, `main.py`, `routers/nutrition.py`):**
   - Previously, `1x1` synthetic test images or non-transient upstream `400` responses fell through `invoke_gemini_nutrition` and returned opaque `HTTP 500 Food scan failed`.
   - Now catches `google.genai.errors.APIError` (`code == 400`) and raises structured `HTTP 422 AI_UPSTREAM_INVALID_REQUEST` (`retryable: false`, `simulated_inference: false`, `simulated_qa_inference: false`), preserved by `main.py`'s `http_exception_handler`.
   - Added `_detect_and_validate_image_content_type` to resolve JPEG/PNG/WebP/GIF magic bytes cleanly when iOS/Dio uploads with `application/octet-stream` or blank part MIME type.
   - Aligned `nutrition_chat_image` ownership check (`get_linked_user_ids`) and ensured `not_food` / `no_food_detected` responses include `simulated_qa_inference: false`.
4. **Voice Responsiveness & Overlapping Speech Sessions (`app_speech_service.dart`):**
   - Verified `AppSpeechService.listen()` serializes `_listenOperationInFlight`, increments `_activeListenEpoch`, tears down active `SFSpeechRecognitionTask` with `90ms` settle window (`140ms` retry settle), revalidates ownership across async locale lookup, and prevents overlapping native recognizer errors. Verified by `klik_stage1b_voice_and_camera_lifecycle_test.dart` (`130/130` Flutter pass).

---

## 2. Direct Live Gemini Probe & Quota Block (`BLOCKED_WITH_REASON`)

Direct Python SDK probe against `gemini-flash-latest` (`v1beta`, `timeout=30000`) with authorized workspace `.env` `GEMINI_API_KEY`:
- **Latency to Google API:** `0.18s` (and `HTTP 429 Too Many Requests` seen in `uvicorn` logs on `/api/nutrition/scan-food` and `/api/nutrition/parse-voice`).
- **Observed Upstream Response:**
  ```
  429 RESOURCE_EXHAUSTED: Quota exceeded for metric:
  generativelanguage.googleapis.com/generate_content_free_tier_requests,
  limit: 20, model: gemini-3.8-flash,
  description: Generate content requests per day limit exceeded on Free Tier.
  Please retry in 15h40m44.321915963s.
  ```
- **Classification:**
  - **Outage & Honest Failover (`HTTP 503 AI_SERVICE_UNAVAILABLE`, `simulated_inference: false`, `retryable: true`):** **`FAILURE_HANDLING_VERIFIED`**
  - **Live Functional Gemini Recognition on Food Photo / Founder Example (`"Besan ki roti, dahi, 1 katori daal aur gavar sabji"`):** **`BLOCKED_WITH_REASON`** until Free Tier quota resets or a billing-enabled project key is configured on the server. No simulated results were substituted.

---

## 3. Scripted / Mock-Client Functional Parity Verification (`IMPLEMENTED_AND_VERIFIED` — Non-Live)

*Separately recorded from live upstream inference so mocked functional parity is never conflated with live quota execution:*
- **Test `test_01`, `test_02`, `test_06` (`test_canonical_final_closure.py`, `73/73`):**
  - Verifies `application/octet-stream` JPEG magic-byte acceptance on `/api/nutrition/scan-food`, regional dish preservation (`Besan ki Roti`, `Dahi (Curd)`, `Toor Dal`, `Gavar Sabji (Cluster Beans)`), Devanagari/Hinglish multi-item extraction, correction rerun, multi-turn `/chat`, `not_food` rejection, `400 -> 422 AI_UPSTREAM_INVALID_REQUEST` mapping, transient `503`/`504` retry recovery, diary reconciliation, and Save as Meal isolation (`POST /api/nutrition/saved-meals`).
- **Flutter `p0_ai_quality_regression_test.dart` & `founder_uat_closure_test.dart` (`130/130`):**
  - Verifies non-substitution rules, non-food vs dishware clarification, crop telemetry reset without stale leaks, Skia compression fallback (`flutter_native_image_v2`), and `NutritionTotalCalculator` deterministic sums.
