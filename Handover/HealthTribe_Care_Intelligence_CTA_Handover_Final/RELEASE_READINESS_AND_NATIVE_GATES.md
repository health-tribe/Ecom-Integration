# Portable Workstation Guide & Native Mobile Release Gates

## 1. Separation of Portable Changes vs Generated Build Artifacts
The prior diff bundle captured generated macOS/iOS Flutter build files containing local absolute paths. This handover separates them strictly:

- **Included in `packages/HealthTribe_Portable_Host_Integration.zip` & `portable_host_integration.patch`:**
  - `pubspec.yaml`, `pubspec.lock`, `analysis_options.yaml`
  - `android/app/build.gradle.kts`, `android/app/proguard-rules.pro`
  - `ios/Podfile`
  - `lib/core/providers/app_providers.dart`
  - `lib/features/auth/domain/auth_controller.dart`
  - `lib/features/customer_support/providers/customer_support_providers.dart`
  - `lib/features/customer_support/data/{care_repository.dart,api_care_repository.dart,demo_care_repository.dart}`
  - `lib/features/customer_support/presentation/{care_controller.dart,customer_care_page.dart,support_navigation.dart}`
  - `test/customer_support_care_ml_integration_test.dart`
  - Plus standalone `packages/HealthTribe_Care_Intelligence_Source.zip` placed at `packages/healthtribe_care_intelligence/` inside the host workspace.

- **Excluded Generated Artifacts (Regenerate on Destination Workstation):**
  - `.dart_tool/**`, `build/**`
  - `android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java`
  - `ios/Flutter/Generated.xcconfig`
  - `ios/Flutter/flutter_export_environment.sh`
  - `ios/Flutter/ephemeral/flutter_native_integration.env`
  - `ios/Flutter/Flutter.podspec`
  - `ios/Runner/GeneratedPluginRegistrant.m`
  - `ios/Pods/**`, `ios/Podfile.lock`
  - `ios/Runner.xcodeproj/project.pbxproj` local plugin script paths

### Destination Workstation Regeneration Steps
```bash
cd Health-Tribe-App-integration
flutter pub get
(cd packages/healthtribe_care_intelligence/example && flutter pub get)
flutter analyze --no-fatal-infos
# On iOS release/CI workstation:
flutter build ios --config-only --no-codesign
# Or: (cd ios && pod install)
```

---

## 2. Native Dependency Closure & Workstation Blockers
- **Shared Native ML Dependencies Preserved:** `google_mlkit_pose_detection: 0.12.1`, `google_mlkit_object_detection: 0.13.1`, `google_mlkit_image_labeling: 0.12.1`, `google_mlkit_commons: 0.8.1`, `GoogleMLKit ~> 6.0.0` (verified with `pod install` succeeding in `275.8s`, Xcode `26.6`, CocoaPods `1.17.0`).
- **iOS Build / Binary Size Blocker on Workstation:** `xcodebuild` binary linking did not complete because Xcode `26.6` lacks the downloadable `iOS 26.5` Platform SDK (`{ generic:1, platform:iOS }`) and signing profile.
- **Android Build Blocker on Workstation:** Android SDK is not installed (`Unable to locate Android SDK`) and `android/gradlew` wrapper is absent.
- **Mandatory Pre-Activation Release Gates:** Before enabling `CareIntelligenceFeatureFlags.masterEnabled = true`, complete Android split-ABI APK build (`isMinifyEnabled = true` with `proguard-rules.pro`), thinned iOS IPA archive (`--analyze-size`), and real-device execution of `healthtribe_care_intelligence/integration_test/native_mlkit_integration_test.dart` covering Latin/Devanagari OCR, offline models, concurrent Pose/Object/ImageLabeling memory pressure, and P50/P95 latencies.
