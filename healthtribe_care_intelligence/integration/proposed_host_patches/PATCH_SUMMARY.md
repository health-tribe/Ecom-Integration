# Proposed Host Integration Patches — V1.1 (DO NOT APPLY TO SHARED HOST)

All three unified diff patches target `Health-Tribe-App-integration/` cleanly and are verified by applying and running `flutter pub get`, `flutter analyze`, and `flutter test` against an **isolated disposable copy** of `Health-Tribe-App-integration`.

## Patch Inventory

| Patch | Files | Verification Status |
|---|---|---|
| `01_pubspec_and_native_plugins.patch` | `pubspec.yaml`, `android/app/build.gradle.kts`, `android/app/proguard-rules.pro`, `ios/Podfile` | Verified clean `flutter pub get` against locked host deps (`google_mlkit_commons: 0.8.1`, `GoogleMLKit ~> 6.0.0`). |
| `02_riverpod_providers_and_auth_lifecycle.patch` | `lib/core/providers/app_providers.dart`, `lib/features/customer_support/providers/customer_support_providers.dart`, `lib/features/auth/domain/auth_controller.dart` | Verified compiles in isolated disposable host copy; binds `SharedMlService` & `careIntelligenceCoordinatorProvider` to `customerCareScopeProvider` and `AuthController.logout/forceLogout`. |
| `03_care_controller_and_evidence_chat_hooks.patch` | `care_repository.dart`, `api_care_repository.dart`, `demo_care_repository.dart`, `care_controller.dart`, `customer_care_page.dart`, `support_navigation.dart` | Verified compiles & passes Customer Support widget/unit tests in isolated disposable host copy. |

## Key V1.1 Hardening Highlights in Host Wiring
- Single host `sharedMlServiceProvider` owns lazy native ML Kit lifecycles; Customer Care consumes it rather than spawning a separate ML runtime.
- `CareController.pickEvidence` opens `CareScreen.evidencePreview` **immediately** without awaiting optional ML analysis (`unawaited` background execution fenced by attachment ID & screen tag).
- `CareIntelligenceAssistantCard` returns `SizedBox.shrink()` with zero layout spacing or loading spinners when `masterEnabled == false` (`CareIntelligenceFeatureFlags.productionDisabled`).
- `sendChat` submits `ml_kit_candidates` only via `buildMinimalBackendCandidatePayload()` (never raw OCR output, never auto-submitting).
