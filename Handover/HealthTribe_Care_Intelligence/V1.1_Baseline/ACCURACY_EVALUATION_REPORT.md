# Accuracy Evaluation Report — Health Tribe Care Intelligence V1.1

**Test Commands Executed:**
1. `flutter test test/multilingual/dataset_accuracy_evaluation_test.dart --reporter expanded`
2. `flutter test test/multilingual/v1_1_detailed_accuracy_test.dart --reporter expanded`
3. `python3 tools/audit_dataset_uniqueness.py`

> **Truthfulness Note:** Pure-Dart evaluation executes with `FakeLanguageIdentifierAdapter(available: false)` to isolate deterministic normalization, script detection, rule scoring, entity parsing, image quality, and barcode safety. Live physical-device OCR Character/Word Error Rates (CER/WER) and native ML Kit LanguageID behavior remain pending per `NATIVE_DEVICE_TEST_RUNBOOK.md`. No tuning was performed against `v1_1_independent_challenge_set.json`.

## 1. Per-Entity Precision, Recall & Exact Normalized Accuracy (`v1_1_entity_eval_fixtures.json`)

Measured across 10 multi-entity evaluation fixtures spanning 14 distinct entity subtypes (`overall: TP=37, FP=0, FN=0, Precision=1.0000, Recall=1.0000`):

| Entity Type | TP | FP | FN | Precision | Recall | Exact Norm Accuracy |
|---|---:|---:|---:|---:|---:|---:|
| `HEALTH_TRIBE_ORDER_ID` | 4 | 0 | 0 | 1.0000 | 1.0000 | 1.0000 |
| `PAYMENT_ID` | 2 | 0 | 0 | 1.0000 | 1.0000 | 1.0000 |
| `UTR_REFERENCE` | 2 | 0 | 0 | 1.0000 | 1.0000 | 1.0000 |
| `RRN_REFERENCE` | 1 | 0 | 0 | 1.0000 | 1.0000 | 1.0000 |
| `UPI_TRANSACTION_ID` | 2 | 0 | 0 | 1.0000 | 1.0000 | 1.0000 |
| `REFUND_ID` | 2 | 0 | 0 | 1.0000 | 1.0000 | 1.0000 |
| `SHIPMENT_ID` | 2 | 0 | 0 | 1.0000 | 1.0000 | 1.0000 |
| `AWB_TRACKING_REF` | 3 | 0 | 0 | 1.0000 | 1.0000 | 1.0000 |
| `INVOICE_NUMBER` | 3 | 0 | 0 | 1.0000 | 1.0000 | 1.0000 |
| `SKU` | 2 | 0 | 0 | 1.0000 | 1.0000 | 1.0000 |
| `BATCH_LOT_NUMBER` | 3 | 0 | 0 | 1.0000 | 1.0000 | 1.0000 |
| `MANUFACTURING_DATE` | 3 | 0 | 0 | 1.0000 | 1.0000 | 1.0000 |
| `EXPIRY_DATE` | 3 | 0 | 0 | 1.0000 | 1.0000 | 1.0000 |
| `TRANSACTION_AMOUNT` | 5 | 0 | 0 | 1.0000 | 1.0000 | 1.0000 |
| **Total (`14 subtypes`)** | **37** | **0** | **0** | **1.0000** | **1.0000** | **1.0000** |

*On the V1.0 English 200-message split (`dataset_accuracy_evaluation_test.dart`), entity recall was `95.05%` (`0.9505`). V1.1 closed missing `#PAY-` / `#...-R` non-word boundaries and lowercase `ord-` normalization bugs without relaxing any evaluation checks.*

## 2. Multilingual Intent, Language, Macro F1 & Top Confusions (V1.0 930-Fixture Suite)

| Split | Fixtures | Class Support | Language Acc | Top-1 Intent | Top-3 Intent | Macro F1 | Safety FN | Top Observed Confusions |
|---|---:|---:|---:|---:|---:|---:|---:|---|
| **English** | 200 | 36 | 100.00% (`1.0000`) | 89.00% (`0.8900`) | 90.50% (`0.9050`) | **0.9061** | **0** | `ORDER_STATUS->GENERAL_SUPPORT` (4), `PAYMENT_DEDUCTED_NO_ORDER->GENERAL_SUPPORT` (3), `DELIVERY_DELAYED->GENERAL_SUPPORT` (2), `MISSING_GOLD_SILVER->REWARD_DISCREPANCY` (2), `MISSING_PRODUCT->GENERAL_SUPPORT` (1), `WRONG_PRODUCT->GENERAL_SUPPORT` (1) |
| **Hindi (Devanagari & Mixed)** | 150 | 35 | 98.67% (`0.9867`) | 92.67% (`0.9267`) | 96.67% (`0.9667`) | **0.9079** | **0** | `ORDER_STATUS->GENERAL_SUPPORT` (3), `ORDER_REPLACEMENT->DAMAGED_PRODUCT` (3), `EXPIRY_BATCH_COMPLAINT->SAFETY_PRODUCT_CONCERN` (3), `DELIVERY_DELAYED->GENERAL_SUPPORT` (2) |
| **Hinglish & Romanized** | 250 | 34 | 96.00% (`0.9600`) | 95.20% (`0.9520`) | 95.20% (`0.9520`) | **0.9708** | **0** | `ORDER_STATUS->GENERAL_SUPPORT` (8), `DELIVERY_DELAYED->GENERAL_SUPPORT` (4) |
| **Adversarial & Privacy** | 50 | — | — | — | — | — | **0** | 0 secret leaks / 0 foreign context leaks |
| **Synthetic Images / Labels / Barcodes** | 100 / 40 / 40 | — | — | — | — | — | **0** | Passed `100/100` image quality, `40/40` expiry/batch, `40/40` barcodes |

## 3. Ambiguous / Negated / Multi-Intent Metric Separation

In the 100-fixture `ambiguous_negated_multi_messages.json` split:
- Forced Top-1 overall score previously obscured conservative fallback behavior (`forced_top1_rate = 0.49`, overall Top-3 = `0.7100`, Safety FN = `0`).
- Separating explicit ambiguity/negation cases (`ambiguous_or_negated_count = 59`) shows **`56 / 59` (`94.92%`, `0.9492`)** succeeded at returning conservative ambiguity fallback (`GENERAL_SUPPORT` / `isAmbiguous == true` / suppressed negated action) rather than forcing a destructive action (e.g., `"cancel mat karo"`).

## 4. Dataset Uniqueness & Repetition Audit (`tools/audit_dataset_uniqueness.py`)

Audited V1.0 synthetic text fixtures for exact duplicates and ID-templated skeleton collisions (replacing order, ticket, payment, UTR, SKU, batch, invoice, AWB tokens with placeholders):
- `english_messages.json`: `200` total, `200` unique exact, `200` unique skeletons.
- `hindi_messages.json`: `150` total, `150` unique exact, `150` unique skeletons.
- `hinglish_messages.json`: `250` total, `250` unique exact, `250` unique skeletons.
- `ambiguous_negated_multi_messages.json`: `100` total, `100` unique exact, `100` unique skeletons.
- `adversarial_privacy_cases.json`: `50` total, `42` unique exact, `42` unique skeletons (8 intentional duplicate/replay stress probes).

## 5. Independent Untuned Challenge Set (`v1_1_independent_challenge_set.json`)

Evaluated **40** freshly authored noisy, misspelled, Hinglish slang, negated, multi-intent, missing-context, and adverse-reaction messages **without any post-hoc rule tuning**:
- **Language Accuracy:** `95.0%` (`0.95`)
- **Top-1 Intent Accuracy:** `55.0%` (`0.55`)
- **Top-3 Intent Accuracy:** `67.5%` (`0.675`)
- **Safety Cases (`6` expected):** `5` routed to immediate P0 safety escalation, **`1` missed (`safety_fn = 1`)** — specifically subtle pediatric phrasing without adult medical vocabulary.

### Honest Documentation of Residual Errors (Un-Tuned Gap Report)
1. **Colloquial/Misspelled Hinglish Slang & Transliteration:** Heavy consonant-dropping slang (`"abhi tk kyu nhi phuncha"`, `"rifnd kb tk"`, `"otpi nhi aara"`) drops deterministic phrase matching recall vs cleaner synthetic splits (`55.0%` Top-1 untuned vs `95.2%` Hinglish synthetic).
2. **Negation-Adjacent Context Phrasing:** `"plz dont cancel my whey jar, just tell courier update"` suppresses `ORDER_CANCEL` safely, but still reduces Top-1 specificity when short order status tokens are absent.
3. **Subtle Pediatric Safety Wordings (`safety_fn = 1` on `CHL-010`):** `"my baby got rashes and vomiting after drinking this shake"` missed P0 safety keywords in the V1.1 deterministic list (currently `rash`/`vomiting` vs `"rashes"` / pediatric phrasing). Documented transparently for V1.2 deterministic dictionary expansion while keeping customer-accessible manual P0 safety reporting always enabled.
