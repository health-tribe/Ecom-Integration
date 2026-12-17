# Engineering Memory — `healthtribe_care_intelligence` V1.0

- **Baseline Parent Commit:** `9078266ab73b069905aba0c6d9acecf8f24f0ef2` (`main`).
- **Critical Dependency Discovery:** Host app locks `google_mlkit_commons: 0.8.1` and `GoogleMLKit ~> 6.0.0` (CocoaPods). Upgrading to `google_mlkit_* 1.0.x` or `google_mlkit_language_id >= 0.12.0` (`GoogleMLKit/LanguageID ~> 7.0.0`) breaks resolution. Compatible pinned versions:
  - `google_mlkit_commons: ^0.8.1`
  - `google_mlkit_language_id: ^0.11.1`
  - `google_mlkit_text_recognition: ^0.13.1` (enum uses spelling `TextRecognitionScript.devanagiri`)
  - `google_mlkit_barcode_scanning: ^0.12.1`
- **Devanagari OCR Host Requirement:** `google_mlkit_text_recognition 0.13.1` marks `text-recognition-devanagari:16.0.1` as `compileOnly` on Android and conditionally includes `<MLKitTextRecognitionDevanagari/MLKitTextRecognitionDevanagari.h>` on iOS. Host `build.gradle.kts` and `Podfile` patches supply those dependencies.
- **Honest Verification Boundaries:**
  - Pure-Dart intelligence logic, deterministic adapters, security isolation, synthetic multilingual dataset evaluation (780+ fixtures), and widget tests run via `flutter test`.
  - iOS CocoaPods + Xcode `--no-codesign` compilation verified on local macOS (`Xcode 26.6`, `CocoaPods 1.17.0`).
  - Android SDK is not installed on this workstation; Android APK/Gradle build and physical Android/iOS live ML Kit OCR/Barcode runtime benchmarks remain pending device/CI runner execution.
  - 2026-12-17 Host Continuation: Wired into all 17 connected Flutter Customer Care entry surfaces inside `Health-Tribe-App-integration/`; `62/62` package tests green.
