# Shared ML Infrastructure & Host Integration Report

## 1. Architecture Overview (Single Shared Runtime)
Production mobile integration mounts **one** app-root shared ML runtime (`sharedMlServiceProvider` in `lib/core/providers/app_providers.dart`) decoupled from feature-specific Customer Care logic (`careIntelligenceCoordinatorProvider` in `lib/features/customer_support/providers/customer_support_providers.dart`):

- **Reusable Shared Runtime (`SharedMlService`, governed by `SharedRuntimeFlags`):**
  - Language identification, OCR (Latin & Devanagari), barcode scanning, image preprocessing & pixel-budget guard, temporary artifact cleanup, cooperative cancellation, native slot bounding, and pure-recognition caching.
  - Governing Customer Care master switch (`CareIntelligenceFeatureFlags.productionDisabled`, `masterEnabled: false`) **never** disables `SharedMlService` (`SharedRuntimeFlags.allEnabled`), preserving future consumption by Nutrition, Klik, Voice, Workouts, and Health Documents.
  - Disposing `careIntelligenceCoordinatorProvider` or leaving `CustomerCarePage` does **not** dispose `sharedMlServiceProvider`.
- **Feature-Specific Consumer (`CareIntelligenceCoordinator` & `CareIntelligenceController`):**
  - Consumes `sharedMlServiceProvider` plus authorized context lookup (`AuthorizedRecordContextValidator` fenced by `customerCareScopeProvider`), support intent/category mapping, domain entity extraction, and clause-aware P0 safety hints.
  - Default `careIntelligenceFeatureFlagsProvider` is `CareIntelligenceFeatureFlags.productionDisabled` (`masterEnabled: false`).

---

## 2. Authoritative Session Ownership & Cache Isolation
- **Single Auth Writer:** Only the host authentication lifecycle (`customerCareScopeProvider` watching `authControllerProvider` + `tokenVaultProvider.sessionEpoch` + `DioClient.instance.sessionEpoch`, plus `AuthController.logout` / `forceLogout` in `lib/features/auth/domain/auth_controller.dart`) binds or clears `sharedMl.setAuthenticatedSession(...)` / `clearAuthenticatedSession()`.
- **No UI Session Control:** `CareIntelligenceController` only observes `onHostSessionChanged(...)` to reset draft/attachment suggestions and cancel in-flight UI jobs; UI code cannot establish or mutate coordinator session scope.
- **No Auth/Record Caching:** `SharedMlService` caches only bounded pure recognition results (`OcrRecognitionResult`, `BarcodeAnalysisResult`, `LanguageIdentificationResult`). Customer record validation (`AuthorizedRecordContextValidator`) revalidates against active `customerCareScopeProvider` and host `repo.contexts()` whenever required.

---

## 3. Chat Retry & Idempotency Persistence (`CareController`)
Verified in `lib/features/customer_support/presentation/care_controller.dart` and `test/customer_support_care_ml_integration_test.dart`:
- When `sendChat()` sends a **new** message (`_pendingChatKey == null`), it snapshots `intelligenceController?.buildMinimalBackendCandidatePayload()` into `_pendingChatCandidates` alongside `_pendingChatText`, `_pendingChatAction`, and `_pendingChatKey` (`client_message_id`), then clears active draft suggestions (`onChatMessageSubmitted()`).
- If `sendChat()` fails (timeout / transport error), `_pendingChatKey` and `_pendingChatCandidates` remain preserved cleanly.
- While a message retry is pending, `sendChat()` blocks sending any different message and `_chatDraftChanged()` avoids overwriting or attaching subsequent message candidates.
- `retryChat()` resends the **exact** original `_pendingChatKey` (`client_message_id`) and `_pendingChatCandidates`.
- Pending payload is cleared only upon server acknowledgement (`sendChat` completion), explicit abandonment (`abandonPendingChat()`), or session invalidation (`_check()` / `dispose()`).

---

## 4. Exact Diff Against Pre-Integration Backup
Compared against `backups/pre_final_ml_integration/Health-Tribe-App-integration_pre_ml_integration.tar.gz`:
- **Host Application Code Modified (`9` Dart files):**
  - `lib/core/providers/app_providers.dart`
  - `lib/features/auth/domain/auth_controller.dart`
  - `lib/features/customer_support/providers/customer_support_providers.dart`
  - `lib/features/customer_support/data/care_repository.dart`
  - `lib/features/customer_support/data/api_care_repository.dart`
  - `lib/features/customer_support/data/demo_care_repository.dart`
  - `lib/features/customer_support/presentation/care_controller.dart`
  - `lib/features/customer_support/presentation/customer_care_page.dart`
  - `lib/features/customer_support/presentation/support_navigation.dart`
- **Build, Plugin & Analyzer Config Modified (`13` files):**
  - `pubspec.yaml`, `pubspec.lock`, `analysis_options.yaml`
  - `android/app/build.gradle.kts`, `android/app/proguard-rules.pro`, `android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java`
  - `ios/Podfile`, `ios/Podfile.lock`, `ios/Runner.xcodeproj/project.pbxproj`, `ios/Runner/GeneratedPluginRegistrant.m`, `ios/Flutter/{Generated.xcconfig,flutter_export_environment.sh,ephemeral/flutter_native_integration.env}`
- **Added Files (`2` files + vendored package mirror):**
  - `ios/Flutter/Flutter.podspec` (Flutter CocoaPods toolchain artifact)
  - `test/customer_support_care_ml_integration_test.dart`
  - `packages/healthtribe_care_intelligence/` (synchronized copy of standalone `healthtribe_care_intelligence/`)
- **Untouched Subsystems:** All Nutrition, Klik, Workout/Pose, Speech (`AppSpeechService`), Challenges, and `healthtribe_engagement` host code remain completely unmodified.
