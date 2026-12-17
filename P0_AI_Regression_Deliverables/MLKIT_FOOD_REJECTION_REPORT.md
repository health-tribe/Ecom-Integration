# ML KIT NON-FOOD IMAGE REJECTION REPORT

## 1. Why Non-Food Images Passed in Stage 5
1. **Unwired Callers:** `SharedMlHub.containsFoodLocally` had zero callers in `FullCameraScreen._processNutritionCapture` or `VoiceLoggingSheet._processPickedImage`.
2. **Stage 1B Fail-Open Defect (`1d08992`):** `SharedMlHub.containsFoodLocally` returned `true` whenever `labelTexts.isEmpty` and whenever `bowl`, `plate`, `cup`, `mug`, or `bottle` appeared — passing empty plates, walls, desks, blank frames, shoes, and random scenes straight to `/scan-food` (where `:8765` returned hardcoded `Masala Oats Bowl + Boiled Eggs`).

## 2. Restored 3-Outcome Gate (`SharedMlHub.validateFoodImage`)
- **Outcome 1 — `validFood`:** Explicit food keyword match at `>= 0.50` confidence (`food`, `cuisine`, `dish`, `meal`, `fruit`, `vegetable`, `bread`, `meat`, `dairy`, `beverage`, `pastry`, etc.) OR `ObjectDetector` confirmed food bounding box (`>= 0.50`). Proceeds directly to `/scan-food`.
- **Outcome 2 — `clearlyNonFood`:** Explicit non-food label match (`shoe`, `footwear`, `person`, `selfie`, `laptop`, `keyboard`, `phone`, `chair`, `furniture`, `clothing`, `car`, `wall`, etc.) OR zero labels on non-blank scenes -> **rejected locally before upload** with `"No food detected in this image. Please photograph food, a plated meal, or a beverage."`
- **Outcome 3 — `ambiguousNeedClarification`:**
  - *Blank / dark / uniform obstructed images* (`meanLuma < 12` or `dynamicRange < 14`): **blocked locally**, prompting recapture without upload.
  - *Bare dishware / container only* (`plate`, `bowl`, `cup`, `mug`, `bottle`, `utensil`, `tableware` with zero explicit food labels): neither blindly accepted as food nor blindly discarded as non-food — checks packaged OCR/barcode and requires genuine multimodal confirmation (never invents food when server vision is unavailable).

## 3. Verification Matrix (`p0_ai_quality_regression_test.dart` + `klik_stage1b_closure_verification_test.dart`)

| Category | Inputs Tested | Stage 5 Before | Restored Gate After | Outcome Status |
|---|---|---|---|---|
| Shoes / Footwear | `['shoe', 'footwear', 'sneaker']` | Passed through to fake food | Rejected locally (`clearlyNonFood`) | PASS |
| Selfies / People | `['person', 'selfie', 'smile']` | Passed through to fake food | Rejected locally (`clearlyNonFood`) | PASS |
| Electronics | `['laptop', 'computer', 'keyboard']` | Rejected only if called | Rejected locally (`clearlyNonFood`) | PASS |
| Furniture / Clothing | `['chair', 'couch', 'furniture']`, `['shirt', 'apparel']` | Passed through | Rejected locally (`clearlyNonFood`) | PASS |
| Empty ML Kit Labels | `[]` | Failed OPEN (`true`) | `clearlyNonFood` (`containsFoodLocally == false`) | PASS |
| Blank / Dark / Obstructed | `blank=true` | Failed OPEN | `ambiguousNeedClarification` (`isBlankOrBlurred=true`) | PASS |
| Empty Plate / Bowl / Cup | `['plate', 'tableware']`, `['cup', 'mug', 'utensil']` | Failed OPEN (`true`) | `ambiguousNeedClarification` (no invented food) | PASS |
| Plated Meal / Mixed Indian Thali | `['food', 'dish', 'plate']`, `['cuisine', 'meal', 'platter']` | Accepted | `validFood` | PASS |
| Packaged Beverage / Food Obj | `['beverage', 'drink', 'bottle']`, `objectDetectorFood=true` | Accepted | `validFood` | PASS |

*(Note: Live camera testing on a real empty steel bowl vs real biryani plate against live `gemini-flash-latest` depends on `GEMINI_API_KEY` on the server and physical founder UAT.)*
