# ORIGINAL VS CURRENT AI PROMPT COMPARISON REPORT

**Model:** `gemini-flash-latest` (retained across both original and closure builds)

---

## 1. Observed Prompt Footprint & Quality Matrix

| Prompt Surface | Source Definition | Char Count | Line Count | Approx Tokens (~4 chars/tok) | Accuracy & Guard Coverage |
|---|---|---|---|---|---|
| **Backend Scan Food (`scan-food-v2`)** | `services/nutrition_ai.py:SCAN_FOOD_PROMPT` | `2,291` | `36` | `573` | Full JSON schema + visible-portion anchors + regional anti-substitution (`Besan ki Roti`, `Jowar Bhakri`, `Gavar Sabji`) + English/Hindi/Hinglish/Devanagari + `{"error":"not_food"}` |
| **Backend Voice Parse (`parse-voice-v2`)** | `services/nutrition_ai.py:VOICE_PARSE_SYSTEM_PROMPT` | `2,315` | `38` | `579` | Spoken negation/self-correction ("दो रोटी नहीं, एक रोटी"), fractions (`आधा`, `डेढ़`, `कटोरी`), anti-omission of dahi/raita/chutney, `previous_items` edits, `{"error":"no_food_detected"}` |
| **Backend Nutrition Chat (`nutrition-chat-v2`)** | `services/nutrition_ai.py:NUTRITION_CHAT_SYSTEM_PROMPT` | `1,312` | `18` | `328` | Non-diagnostic clinician boundary, `>= 800 kcal/day` starvation guard, regional Indian dish retention |
| **Flutter Canonical Restored Template (Reference)** | `klik_prompt_optimizer.dart:buildCanonicalRestoredPrompt` | Verbose w/ `"total"` schema | Full baseline | Larger (~+15% vs optimized) | Preserved verbatim in client code as accuracy baseline (`scan-food-v1` parity) |
| **Flutter Optimized Accuracy-First Template** | `klik_prompt_optimizer.dart:buildOptimizedPrompt` | Compact schema (omits redundant `"total"`) | Compact | ~12–20% smaller than canonical restored | Computes totals deterministically client-side (`NutritionTotalCalculator.sumItems`) & server-side (`recompute_nutrition_totals`) without omitting regional food rules |

---

## 2. Image Payload Sizing & Latency Controls

- **Client-side compression (`image_compression_service.dart`, `nutrition_service.dart`):** Compresses images exceeding `350 KB` before upload (via `flutter_native_image_v2` native pipeline with Skia isolate fallback), avoiding multi-megabyte raw camera uploads over mobile networks while retaining food detail for `Besan ki Roti` / `Gavar Sabji`.
- **Server-side validation (`routers/nutrition.py`):** Max `10 MB` cap; magic-byte verification for JPEG, PNG, WebP, GIF (including `application/octet-stream` multipart uploads); `GenerateContentConfig(response_mime_type="application/json", temperature=0.2)` eliminates wasted markdown fence tokens; `30,000 ms` SDK timeout (`HttpOptions(api_version="v1beta", timeout=30000)`) with `max_retries=1` prevents premature 15s timeouts.
- **Note on Quality vs Token Size:** Zero regional food rules, Hindi/Devanagari examples, side-dish anti-omission clauses, or non-food rejection rules were stripped for token reduction.
