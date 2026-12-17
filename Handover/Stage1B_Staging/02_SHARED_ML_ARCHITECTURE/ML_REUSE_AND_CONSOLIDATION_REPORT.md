# ML Reuse & Consolidation Report

## 1. Objective
Consolidate pre-existing Host App ML features (ML Kit Image Labeling, Speech Recognition, Image Compression, Gemini nutrition inference) and `healthtribe_care_intelligence` (OCR, Barcode, Language ID, `SpeechToTextAdapter`, confidence models) into one reusable architecture without breaking existing Customer Care contracts or adding duplicate plugins.

## 2. Classification Truths
- **Google ML Kit capabilities (`google_mlkit_commons: 0.8.1`):** Image Labeling (`^0.12.0`), Language ID (`^0.11.1`), Text Recognition / OCR Latin + Devanagari (`^0.13.1`), Barcode Scanning (`^0.12.1`), plus existing Workout Pose & Food Object Detection (`google_mlkit_object_detection`).
- **Native OS Platform Service (NOT ML Kit):** Speech-to-Text (`speech_to_text: ^7.4.0` wrapping iOS `SFSpeechRecognizer` and Android `SpeechRecognizer`) via `AppSpeechService.instance`.
- **Cloud LLM Inference (NOT on-device ML Kit):** Food image identification, voice meal parsing, correction reruns, interactive nutrition chat (`htt-flutter/routers/nutrition.py`), and Focus Switch reflection (`htt-flutter/routers/pattern_break.py`) all execute via server-side `GEMINI_MODEL = "gemini-flash-latest"`.
- **Local Deterministic Engines (NOT ML Kit / NOT LLM):** Care intent routing/safety escalation (`healthtribe_care_intelligence`), `KlikPromptOptimizer` local scaling & totals, `NutritionTrendEngine` (7/14/30d), `MealPatternEngine`, `MealPlanningEngine`, `KlikChatRouter`, `KlikUserPreferencesService`, and `KlikSessionGuard`.

## 3. Concrete Consolidations & Actual Caller Audit
1. **Shared Speech Adapter (`lib/core/services/ml/host_speech_to_text_adapter.dart`):**
   - Implements `SpeechToTextAdapter` from `healthtribe_care_intelligence` wrapping `AppSpeechService.instance`.
   - Wired into `sharedMlServiceProvider` inside `lib/core/providers/app_providers.dart`.
   - Actual production callers of `AppSpeechService.instance`: `VoiceLoggingSheet` (`voice_logging_sheet.dart`), `CodyScreen` (`cody_screen.dart`), `BurnItScreen` (`burnitscreen.dart`), and `HostSpeechToTextAdapter`.
   - Enforces `CareSessionScope` and `CareCancellationToken`, alongside `AppSpeechService.clearActiveCallbacks()` listen-epoch fencing via `SharedMlHub.cancelActiveSpeech()`.
2. **Shared ML Hub (`lib/core/services/ml/shared_ml_hub.dart`):**
   - **Active production paths:**
     - `SharedMlHub.containsFoodLocally` -> called by `NutritionService.containsFoodLocally` (`nutrition_service.dart:2069`). Lazily holds a single `ImageLabeler` with reconciled `kFoodLabelConfidenceThreshold = 0.40` (previously hardcoded `0.50` in source while docs cited `0.40`), plus fail-open handling on uncertain/empty labels and generic tableware/dishware keywords (`dishware`, `tableware`, `bowl`, `plate`, `cup`, `mug`, `bottle`, etc.) so uncertain ML Kit labels do not reject real meals.
     - `SharedMlHub.prepareFoodImageForInference` -> called by `VoiceLoggingSheet._processPickedImage` (`voice_logging_sheet.dart:872`), routing through `ImageCompressionService` (`800px / q70` single pass). `FullCameraScreen` and `NutritionPage` call `ImageCompressionService` directly.
     - `SharedMlHub.disposeFoodDetectors` -> called by `NutritionService.resetSessionState` (`nutrition_service.dart:200`) to close the lazy `ImageLabeler` & `ObjectDetector` on logout/account switch.
     - `SharedMlHub.cancelActiveSpeech` -> called by `VoiceLoggingSheet` lifecycle/disposal handlers.
   - **Ready-for-UI helpers (unit-tested in Stage 1B, no KliK UI screen wired yet):**
     - `SharedMlHub.identifyFoodTextLanguage` -> delegates to `SharedMlService.identifyLanguage` (`google_mlkit_language_id`).
     - `SharedMlHub.inspectPackagedFoodImage` -> delegates to `SharedMlService.processImage` (`google_mlkit_text_recognition` + `google_mlkit_barcode_scanning`) for future packaged-food label/barcode UI.
3. **Single-Pass Image Compression & 24MP Header Guard:**
   - Wired `SharedImagePreprocessor.inspectHeaderDimensions` (from `healthtribe_care_intelligence`) into `ImageCompressionService._nativeResizeAndSave` (`maxDimension: 8192`, `maxPixels: 24,000,000`) to reject oversized/malformed images before full decode and release memory cleanly.
   - Removed redundant `1280px/75%` compression pass in `VoiceLoggingSheet._processPickedImage`, normalizing to a single `800px/70%` pass matching `NutritionService.scanFood`.
4. **Canonical vs Client Prompt Distinction:**
   - Canonical middleware (`htt-flutter/routers/nutrition.py`) currently runs live prompt `AI_NUTRITION_PROMPT_VERSION = "scan-food-v1"` on `GEMINI_MODEL = "gemini-flash-latest"`.
   - Stage 1B client-side prompt optimizations (`KlikPromptOptimizer`, structured schema contracts, sanitization, local portion scaling) are tested against synthetic fixtures and documented for backend adoption in `htt-flutter`; live server prompts were NOT modified from the Stage 1B Flutter worktree.
5. **Care Intelligence Package Isolation & Test Reconciliation:**
   - `healthtribe_care_intelligence` inside this Stage 1B worktree (branched at baseline `0b824e1`) remains untouched and passes **61/61** tests.
   - Sibling workspace `/Users/nirmalapanchole/health-tribe-integrations` (Agent 1) later added test #13 (`PRODUCT_DISCOVERY EN/HI/Hinglish, non-complaint CTA params, medical & P0 exclusions`) in `test/regression/customer_workflows_regression_test.dart`, bringing Agent 1's copy to **62/62**. Per project boundaries, Stage 1B neither overwrote nor imported Agent 1's uncommitted package edits.
