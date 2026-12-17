# AI LIVE ACCURACY & PARITY REPORT

**Configured Model:** `gemini-flash-latest` (retained without upgrade per requirement)  
**Server Secrets Posture:** `GEMINI_API_KEY` loaded exclusively server-side via backend `.env`; zero client-side Gemini keys in Flutter or Web Admin.

---

## 1. Contract & Architecture Reconciliation (**IMPLEMENTED / LOCALLY_VERIFIED**)

1. **Google Gemini SDK Endpoint Fix (`services/nutrition_ai.py`, `routers/health.py`):**
   - `gemini-flash-latest` returned `404 NOT_FOUND` against Google's `v1` endpoint.
   - Configured `types.HttpOptions(api_version="v1beta", timeout=15000)` on Gemini `Client` initialization across nutrition and health AI callers.
2. **Honest Upstream Failure & Anti-Fabrication (`services/nutrition_ai.py`, `routers/nutrition.py`, `main.py`, Flutter `nutrition_service.dart`):**
   - All live AI failure paths propagate HTTP `503` with structured code `AI_SERVICE_UNAVAILABLE` and metadata (`model: "gemini-flash-latest"`, `simulated_inference: false`, `simulated_qa_inference: false`, `source_mode: "live_gemini_error"`, `retryable: true`).
   - Added transient retry handling with `"504"` and `"deadline"` markers (`max_retries=1`), plus `main.py` error envelope preservation so both `error` and `detail` retain `simulated_inference`, `simulated_qa_inference`, `source_mode`, `retryable`, and `model`.
   - Updated Flutter `NutritionService` `isSimulatedQaInference` helper to check both `simulated_qa_inference` and `simulated_inference` keys uniformly so simulated QA mode vs failed live AI can never be conflated.
3. **Prompt Parity, KliK/YAP Quality & Personalization Safety (`routers/nutrition.py`, Flutter `p0_ai_quality_regression_test.dart`, `founder_uat_closure_test.dart`):**
   - Verified Hindi, Hinglish, and Devanagari prompt rules, regional dish identity preservation, quantity/negation/multi-turn correction rules, non-food vs dishware clarification handling, image crop/compression telemetry isolation, and MLKit shared capabilities remain intact (`77/77` Flutter suite checks passed under mocked/unit harness).
   - Server `_validate_meal_plan_constraints` now inspects Flutter's `slot.get("ingredients")` structure alongside dish titles and enforces authoritative target/calorie range bounds. Keyword allergen scanning is documented explicitly as best-effort string matching and NOT a medical safety guarantee.

---

## 2. Live Gemini API Execution Results (**PENDING_LIVE_PROVIDER**)

During live HTTP E2E probes against `http://192.168.1.16:8891` with server-side `GEMINI_API_KEY`:
- **`POST /api/nutrition/scan-food` (128×128 synthetic PNG):** Reached Google `v1beta` (`generateContent`), which rejected synthetic test input / failed live completion; backend returned **HTTP 503** with `AI_SERVICE_UNAVAILABLE`, `simulated_inference: false`, `retryable: true` rather than fabricating a meal result.
- **`POST /api/nutrition/parse-voice` (Hinglish multi-item sentence `"Maine dopahar mein 2 besan ki roti gavar sabji aur ek katori dahi khayi"`):** Reached Google `v1beta` (`generateContent`), exceeded the 15s upstream deadline (`504 DEADLINE_EXCEEDED`), retried once cleanly, and failed honestly with **HTTP 503** (`simulated_inference: false`, `retryable: true`).
- **Live Accuracy Gate Classification:** Because upstream Gemini returned `400/504` on live calls in this environment, live end-to-end Hindi/Hinglish/regional food recognition accuracy on real meal photos & audio transcripts on `Admin’s iPhone` remains **PENDING_LIVE_PROVIDER** & **PENDING_FOUNDER_UAT**.
