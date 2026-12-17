# Health Tribe On-Device Customer Care Intelligence V1.0 — Discovery Report

## 1. Baseline Environment & Reference Integrity Snapshot

- **Workspace root:** `/Users/nirmalapanchole/health-tribe-integrations/`
- **Isolated package root:** `/Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence/`
- **Parent Git commit (`HEAD`):** `9078266ab73b069905aba0c6d9acecf8f24f0ef2` (`main`)
- **Flutter SDK:** `3.44.6` (stable, macOS arm64, `no-enable-swift-package-manager`)
- **Dart SDK:** `3.12.2` (stable)
- **Xcode:** `26.6` (Build `17F113`), iOS SDK `iphoneos26.5` / `iphonesimulator26.5`, CocoaPods `1.17.0`
- **Android SDK on workstation:** Not installed locally (`flutter doctor` reports missing Android SDK). Android Gradle/APK builds are verified via dependency/manifest inspection and deferred to an Android CI runner or developer machine.

### Reference Directory Checksums (Pre-Work Baseline)

| Directory | Tracked Non-Cache Files | Tree SHA-256 |
|---|---:|---|
| `Health-Tribe-App-integration/` | 1,443 | `ef8c86c1a9ac072bdf1cc2ba13aad942c6c6a9fc1770687d1f00391daaeaaf2d` |
| `customer_support/` | 174 | `6e3324242675f820f4d6f37910b5cccdcae4095da1219bad1c18549bbf41f3d4` |
| `healthtribe_engagement/` | 97 | `e75dc87ed2d3cf83d06c888bdfcf5afd52b5ca3a125ccd39a8b2ab87ceb3a6e8` |
| `shopify/` | 2,037 | `6b74105479bd05db17dc4c20a9911cb5e6408e95f95e49f37b55942041f4f3dc` |
| `reference/` | 453 | `5a654ef992c8fcf498d4dd3cd35faf288f4b838af9055d901bbeef0c7ffedd7c` |
| `Handover/` | 445 | `fdf939d941d302bd0f8dfcc5fdc843880c712e427b475a4253745a9a57262e8a` |

## 2. Host Flutter Application (`Health-Tribe-App-integration/`) Inspection

### 2.1 SDK & Build Configuration
- **App package:** `health_tribe_app` (`version: 1.0.16+19`, `environment.sdk: ^3.9.2` in `pubspec.yaml`).
- **Android (`android/settings.gradle.kts`, `android/app/build.gradle.kts`, `android/gradle.properties`):**
  - Gradle: `8.14.5` (`gradle-wrapper.properties`)
  - AGP (`com.android.application`): `8.11.1`
  - Kotlin (`org.jetbrains.kotlin.android`): `2.2.20`
  - `minSdk`: `maxOf(flutter.minSdkVersion, 26)` (Android 8.0+, exceeds ML Kit's minSdk 21)
  - `compileSdk` / `targetSdk`: `flutter.compileSdkVersion` / `flutter.targetSdkVersion`
  - Java/Kotlin JVM target: `JavaVersion.VERSION_17`, `isCoreLibraryDesugaringEnabled = true` (`desugar_jdk_libs:2.1.4`)
  - `multiDexEnabled = true`
  - Release build: `isMinifyEnabled = true`, `isShrinkResources = true`, `proguard-rules.pro` (currently has **no** ML Kit keep rules).
  - `AndroidManifest.xml`: `CAMERA` permission declared with optional hardware `camera` / `camera.any` (`required="false"`). Storage permissions `READ_EXTERNAL_STORAGE` / `WRITE_EXTERNAL_STORAGE` are explicitly removed via `tools:node="remove"`.
- **iOS (`ios/Podfile`, `ios/Podfile.lock`, `ios/Runner/Info.plist`, `ios/Runner/AppDelegate.swift`):**
  - Dependency manager: **CocoaPods** (`1.17.0`); Swift Package Manager is disabled (`no-enable-swift-package-manager`).
  - Deployment target: `platform :ios, '15.0'` (exceeds ML Kit's minimum iOS 12.0).
  - `use_frameworks! :linkage => :static`, `use_modular_headers!`.
  - `GoogleMLKit` pods locked at `~> 6.0.0` (`MLKitCommon 11.0.0`, `MLKitVision 7.0.0`).
  - `AppDelegate.swift` includes `applySynchronizeFix()` patching `GULUserDefaults.synchronize` for ML Kit / GoogleUtilities iOS compatibility.
  - `Info.plist` includes `NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription`, `NSPhotoLibraryAddUsageDescription`, and `NSAllowsArbitraryLoads = false`.

### 2.2 Existing ML Kit, Media, Permissions & Lifecycle Architecture
- **Existing ML Kit packages (`pubspec.lock`):**
  - `google_mlkit_commons: 0.8.1`
  - `google_mlkit_pose_detection: 0.12.1`
  - `google_mlkit_object_detection: 0.13.1`
  - `google_mlkit_image_labeling: 0.12.1`
- **Camera & Media:**
  - `camera: 0.12.0+1` via `CameraService` (`lib/core/services/camera_service.dart`), `ExerciseMlPanel` (`lib/features/transformation/ml_training/exercise_ml_panel.dart`), and `FullCameraScreen` (`lib/features/nutrition/presentation/screens/full_camera_screen.dart`).
  - `image_picker: 1.2.2`, `file_picker: 8.3.7` (`['pdf', 'jpg', 'jpeg', 'png', 'webp']` in `HostCareEvidencePicker`).
  - Image manipulation & orientation: `flutter_native_image_v2: 1.1.5+1`, `flutter_image_compress: 2.4.0`, `image: 4.8.0` (`img.bakeOrientation`).
  - Document upload: `HealthDocumentService` (`api/health/documents/upload`, `api/health/parse-lab-report`) and `HostCareSignedUploader` (presigned upload stripping `Authorization`/`Cookie` and forbidding redirects).
- **Permissions:** `permission_handler: 12.0.1` wrapped by `AppPermissionService` (`lib/core/services/app_permission_service.dart`). On Android, `requestGalleryImages()` returns `true` immediately relying on Android's system Photo Picker.
- **State, Auth & Session Epoch:**
  - Riverpod `2.6.1` (`flutter_riverpod`) with root `ProviderScope` in `lib/main.dart`.
  - `AuthController` (`lib/features/auth/domain/auth_controller.dart`) + `TokenVault` (`lib/core/storage/token_vault.dart`) + `DioClient` (`lib/core/network/dio_client.dart`) maintain monotonic `_sessionEpoch` counters that increment on account switch, `logout()`, and `forceLogout()`.
  - Customer Care already combines these into `customerCareScopeProvider` (`lib/features/customer_support/providers/customer_support_providers.dart`), producing `CareScope(accountId, epoch)` and wrapping transport/uploads in `ScopedCareTransport` / `ScopedCareUploader`.

## 3. Compatibility Verdict

No material compatibility blocker prevents building `healthtribe_care_intelligence` as an independent package, **provided** ML Kit plugin versions are pinned to the host's `google_mlkit_commons: ^0.8.1` + `GoogleMLKit ~> 6.0.0` generation rather than `1.0.x` (`google_mlkit_commons: ^1.0.x`), which would cause a pub/CocoaPods resolution conflict against `google_mlkit_pose_detection: 0.12.1`, `google_mlkit_object_detection: 0.13.1`, and `google_mlkit_image_labeling: 0.12.1`.

Because the host uses **pure Dart/Flutter** interfaces in `healthtribe_engagement` (`lib/core/services/engagement/`) and optional native bridge packages (`healthtribe_engagement_flutter`), `healthtribe_care_intelligence` follows a clean separation:
1. **Platform-independent core intelligence** (language rules, multilingual normalization, deterministic intent & category ranking, domain entity extraction, image quality metrics, privacy/safety/context validation, presentation widgets).
2. **Isolated ML Kit adapter layer** (`lib/src/adapters/mlkit/`) implementing the core interfaces against compatible ML Kit plugins (`google_mlkit_language_id: ^0.11.1`, `google_mlkit_text_recognition: ^0.13.1`, `google_mlkit_barcode_scanning: ^0.12.1`).
