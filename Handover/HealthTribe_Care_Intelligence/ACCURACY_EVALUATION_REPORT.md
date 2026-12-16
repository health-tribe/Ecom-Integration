# Accuracy Evaluation Report — Health Tribe Care Intelligence V1.2

**Test Commands Executed After Final Freeze:**
1. `flutter test test/multilingual/v1_2_heldout_and_entity_eval_test.dart --reporter expanded`
2. `flutter test test/multilingual/v1_1_detailed_accuracy_test.dart --reporter expanded`
3. `flutter test test/multilingual/dataset_accuracy_evaluation_test.dart --reporter expanded`

> **Truthfulness & Exposure Note:**
> - `v1_2_heldout_challenge_set.json` (60 new items) was authored **after** all V1.2 normalizer, intent, and safety rule edits were frozen, and evaluated **once with zero post-hoc rule tuning**.
> - Prior `v1_1_independent_challenge_set.json` (40 items) was exposed during V1.1 review and is reported strictly as a *historical regression check*, not as an untouched V1.2 test.
> - Pure-Dart evaluation runs with `FakeLanguageIdentifierAdapter(available: false)`; real-world mobile OCR Character/Word Error Rates (CER/WER) remain **Pending Physical Device Execution** per `NATIVE_DEVICE_TEST_RUNBOOK.md`.

## 1. Untouched V1.2 Held-Out Challenge Set (`60` Fresh Cases — Zero Post-Hoc Tuning)

Evaluated across 7 explicit categories (`V1_2_EVAL_METRICS_JSON`):
- **Overall (`60` cases):** Language Accuracy `98.33%` (`59/60`), Top-1 Intent `65.0%` (`39/60`), Top-3 Intent `75.0%` (`45/60`)
- **Explicit Safety (`safety_total = 7` across buckets):** **`7/7` (`100%` recall, `safety_fn = 0`)**
- **Negation Safeguards (`negation_total = 8`):** **`8/8` suppressed (`negation_violations = 0`)**
- **Multi-Intent Detection (`multi_intent_total = 6`):** **`6/6` flagged `hasMultipleIntents = true` with secondary intent present**

| Category Split | Cases | Language Acc | Top-1 Intent Acc | Top-3 Intent Acc | Notes |
|---|---:|---:|---:|---:|---|
| **English** | 10 | `90.0%` (`9/10`) | `50.0%` (`5/10`) | `70.0%` (`7/10`) | Remaining misses reflect strict non-fuzzy matching on varied phrasing (`whey protein shipment reached`, `return pickup for unopened pack`) where clarification/manual flow is preferred over guessing. |
| **Hindi (Devanagari)** | 10 | `100.0%` (`10/10`) | `70.0%` (`7/10`) | `70.0%` (`7/10`) | `3/10` generic/inflected phrasings triggered safe clarification instead of forcing a brittle rule match. |
| **Hinglish** | 10 | `100.0%` (`10/10`) | `70.0%` (`7/10`) | `80.0%` (`8/10`) | Strong colloquial Hinglish improvement over V1.1 baseline. |
| **Noisy / Misspelled** | 10 | `100.0%` (`10/10`) | `70.0%` (`7/10`) | `80.0%` (`8/10`) | SMS contractions (`tk`, `rifnd`, `pyment`, `dlvry`, `botle`, `otpi`, `krwao`) handled conservatively without fuzzy edits on destructive intents. |
| **Negation** | 8 | `100.0%` (`8/8`) | `62.5%` (`5/8`) | `62.5%` (`5/8`) | **0 violations:** `ORDER_CANCEL`, `DAMAGED_PRODUCT`, `SAFETY_EXPIRED_PRODUCT`, `SAFETY_ADVERSE_REACTION`, `SAFETY_CONTAMINATION` stayed cleanly suppressed when explicitly negated. |
| **Multi-Intent** | 6 | `100.0%` (`6/6`) | `50.0%` (`3/6`) | `83.3%` (`5/6`) | **6/6** flagged simultaneous secondary intents without collapsing to a single action. |
| **Safety (Dedicated Bucket + `V12-HI-09`)** | 6 (+1 in HI) | `100.0%` (`6/6`) | `83.3%` (`5/6`) | `83.3%` (`5/6`) | **`0` Safety False Negatives (`7/7` P0 escalated).** |

## 2. Expanded V1.2 Entity Precision, Recall & Non-Identifier Rejection (`20` Fixtures)

Spanning **17 entity types**, realistic non-identifier number traps (Indian phone `+91 9876543210`, `12500 steps`, `250ml jar`, bare 12-digit numbers, `OTP`, `UPI PIN`, `CVV`, Luhn `PAN`, `1850 kcal`, bank A/C + IFSC), ambiguous dates (`05/06/2026`), and multiple order IDs:
- **Overall:** `TP = 48`, `FP = 0`, `FN = 1`, **Precision = `100.00%` (`1.0000`)**, **Recall = `97.96%` (`0.9796`)**, **Exact Normalized Value Accuracy = `100.00%` (`1.0000`)**.
- **False Positives on Phone / OTP / PIN / Bank Account / Bare 12-Digit Traps:** **`0` (`0/0` false triggers)**.
- **Residual Miss (`FN = 1`):** `#ord-88219a` prefixed by `#` in `ENT12-05` (`Order #ord-88219a`) missed `\b` word-boundary before `ord-` (whereas `ord-9001` without `#` matched cleanly). Reported honestly without rule tuning after evaluation.

## 3. Historical V1.0 (930-Fixture) & V1.1 Exposed Sets
- **V1.0 930-Fixture Suite (`dataset_accuracy_evaluation_test.dart`):** English (`200`, Lang `0.9900`, Top-1 `0.8900`, Top-3 `0.9050`, Macro F1 `0.9061`, Entity Recall `0.9505`, Safety FN `0`), Hindi (`150`, Lang `0.9867`, Top-1 `0.9267`, Top-3 `0.9667`, Macro F1 `0.9079`, Safety FN `0`), Hinglish (`250`, Lang `0.9600`, Top-1 `0.9520`, Macro F1 `0.9708`, Safety FN `0`), Ambiguous/Negated (`100`, `0` Safety FN), Images `100/100`, Labels/Expiry `40/40`, Barcodes `40/40`.
- **Exposed V1.1 40-Case Regression Check (Historical, Exposed):** `Top-1 = 0.775`, `Top-3 = 0.85`, `Lang = 0.95`, `Safety FN = 0` (`6/6`).
