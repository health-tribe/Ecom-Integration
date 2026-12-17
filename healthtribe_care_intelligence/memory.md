# Engineering Memory — `healthtribe_care_intelligence` V1.0 & Stage 1B Shared ML Consolidation

- **Baseline Parent Commit:** `9078266ab73b069905aba0c6d9acecf8f24f0ef2` (`main`).
- **Stage 1B Worktree Baseline:** `0b824e113605c03b35d07f55d443cb39cb192ebf` (`feature/stage1b-klik-ai-optimization`).
- **Critical Dependency Discovery:** Host app locks `google_mlkit_commons: 0.8.1` and `GoogleMLKit ~> 6.0.0` (CocoaPods). Upgrading to `google_mlkit_* 1.0.x` or `google_mlkit_language_id >= 0.12.0` (`GoogleMLKit/LanguageID ~> 7.0.0`) breaks resolution. Compatible pinned versions:
  - `google_mlkit_commons: ^0.8.1`
  - `google_mlkit_language_id: ^0.11.1`
  - `google_mlkit_text_recognition: ^0.13.1` (enum uses spelling `TextRecognitionScript.devanagiri`)
  - `google_mlkit_barcode_scanning: ^0.12.1`
- **Devanagari OCR Host Requirement:** `google_mlkit_text_recognition 0.13.1` marks `text-recognition-devanagari:16.0.1` as `compileOnly` on Android and conditionally includes `<MLKitTextRecognitionDevanagari/MLKitTextRecognitionDevanagari.h>` on iOS. Host `build.gradle.kts` and `Podfile` patches supply those dependencies.
- **Stage 1B Shared ML Consolidation (`SharedMlHub` + `HostSpeechToTextAdapter`):**
  - Consolidated `ImageLabeler` (`NutritionService.containsFoodLocally` + `SharedMlHub`), `ImageCompressionService`, `SharedImagePreprocessor` (24MP / 8192px decode guard), `SharedMlService` (Language ID, OCR, Barcode), and `AppSpeechService` (`speech_to_text: 7.4.0`) under `lib/core/services/ml/shared_ml_hub.dart` and `lib/core/services/ml/host_speech_to_text_adapter.dart`.
  - Feature policies (Care Intelligence safety/escalation vs KliK nutrition prompts/personalization) remain strictly isolated.
  - Zero duplicate ML Kit plugins or duplicate speech engines introduced.
- **Honest Verification Boundaries:**
  - Pure-Dart intelligence logic, deterministic adapters, security isolation, synthetic multilingual dataset evaluation, and widget tests run via `flutter test`.
  - Android SDK is not installed on this workstation; Android APK/Gradle build and physical Android/iOS live ML Kit OCR/Barcode runtime benchmarks remain pending device/CI runner execution.
  - `healthtribe_care_intelligence` package inside this Stage 1B worktree (`0b824e1` baseline) stays untouched and passes **61/61** tests. Sibling workspace `~/health-tribe-integrations` (Agent 1) added test #13 (`PRODUCT_DISCOVERY EN/HI/Hinglish, non-complaint CTA params, medical & P0 exclusions` in `customer_workflows_regression_test.dart`) after branch split, bringing Agent 1's copy to **62/62**.
  - Stage 1B Final Closure reconciled `SharedMlHub.kFoodLabelConfidenceThreshold = 0.40` (with fail-open dishware/empty labels), added `KlikUserPreferencesService` (ephemeral guest prefs, no omnivore default), structured `AllergenGroup` + boundary checks, full 7-day plan edits & grocery recalculation, saved-meal retry idempotency, and `KlikInsightPage` `KlikSessionGuard` verification (`239/239` tests green across Stage 1B + baseline + Care + Engagement).
