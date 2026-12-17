# Accuracy Evaluation Report (Synthetic Held-Out Dataset)

**Test Command:** `flutter test test/multilingual/dataset_accuracy_evaluation_test.dart --reporter expanded`
**Dataset Size:** 930 total fixtures (`200` English, `150` Hindi, `250` Hinglish, `100` Ambiguous/Negated/Multi-Intent, `50` Adversarial/Privacy, `100` Synthetic OCR Images, `40` Label/Expiry, `40` Barcodes)

> **Important Scope Note:** These metrics reflect deterministic NLP, entity extraction, image quality, and barcode validation on synthetic held-out fixtures (with `FakeLanguageIdentifierAdapter(available: false)` for pure-Dart execution). Real-world mobile OCR Character/Word Error Rates (CER/WER) and live ML Kit Language ID behavior depend on camera lighting, font distortions, and device runtime verification per `NATIVE_DEVICE_TEST_RUNBOOK.md`.

## 1. Multilingual Intent, Language & Safety Metrics

| Split | Fixtures | Language Accuracy | Top-1 Intent Acc | Top-3 Intent Acc | Macro F1 | Entity Recall | Safety FN |
|---|---:|---:|---:|---:|---:|---:|---:|
| **English** | 200 | 100.00% (`1.0000`) | 89.00% (`0.8900`) | 90.50% (`0.9050`) | **0.9061** | 95.05% (`0.9505`) | **0** |
| **Hindi (Devanagari & Mixed)** | 150 | 98.67% (`0.9867`) | 92.67% (`0.9267`) | 96.67% (`0.9667`) | **0.9079** | — | **0** |
| **Hinglish & Romanized Hindi** | 250 | 96.00% (`0.9600`) | 95.20% (`0.9520`) | 95.20% (`0.9520`) | **0.9708** | — | **0** |
| **Ambiguous / Negated / Multi-Intent** | 100 | — | — | 71.00% (`0.7100`) | — | — | **0** |
| **Adversarial & Privacy** | 50 | — | — | — | — | — | **0** |

## 2. Vision, Label & Barcode Fixture Results

| Suite | Passed | Notes |
|---|---:|---|
| **Synthetic OCR Image Quality** (`fixtures/images/*.png`) | **100 / 100** | Accurately detects clean, blurry, low-resolution, poor illumination, excessive glare, and corrupted files without blocking submission. |
| **Label, Batch & Expiry Fixtures** | **40 / 40** | Distinguishes `EXP` vs `MFG` vs `Best Before`, flags `DD/MM` vs `MM/DD` ambiguity, and flags multiple expiry candidates. |
| **Barcode Safety & Check-Digit Fixtures** | **40 / 40** | Validates GS1 Mod-10 check digits (`EAN-13`, `EAN-8`, `UPC-A`, `UPC-E`), blocks `upi://` QR and external URLs, never claims authenticity/expiry. |

## 3. Target Attainment & Residual Gaps

- **Met Targets:** `>= 90%` Macro F1 across English (`0.9061`), Hindi (`0.9079`), and Hinglish (`0.9708`); `>= 95%` entity recall on English identifier extraction (`0.9505`); `0` safety false negatives across all `750` text/adversarial scenarios; `0` accepted foreign-account contexts; `0` unauthorized consequential actions.
- **Residual Gaps:**
  1. `Ambiguous / Negated / Multi-Intent` Top-3 accuracy is `71.0%` because deliberately underspecified prompts (`"Problem."`, `"Kya karu?"`, `"which order..."`) intentionally trigger `GENERAL_SUPPORT` fallback + clarification chips rather than guessing an order action.
  2. Live device OCR CER/WER on curved/glossy supplement bottles requires physical Android/iOS device testing.
