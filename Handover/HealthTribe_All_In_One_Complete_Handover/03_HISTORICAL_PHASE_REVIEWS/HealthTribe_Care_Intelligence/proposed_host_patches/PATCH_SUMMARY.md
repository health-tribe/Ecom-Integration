# Proposed Host Integration Patches — V1.2 (DO NOT APPLY TO SHARED HOST)

All three unified diff patches target `Health-Tribe-App-integration/` cleanly and are verified by applying and running `flutter pub get`, `flutter analyze`, and both `test/customer_support_care_test.dart` + `customer_support_care_intelligence_integration_test.dart` against an **isolated disposable copy** of `Health-Tribe-App-integration/`.

## Patch Inventory

| Patch | Files | V1.2 Verification Status |
|---|---|---|
| `01_pubspec_and_native_plugins.patch` | `pubspec.yaml`, `android/app/build.gradle.kts`, `android/app/proguard-rules.pro`, `ios/Podfile` | Verified clean `flutter pub get` against locked host deps (`google_mlkit_commons: 0.8.1`, `GoogleMLKit ~> 6.0.0`). |
| `02_riverpod_providers_and_auth_lifecycle.patch` | `lib/core/providers/app_providers.dart`, `lib/features/customer_support/providers/customer_support_providers.dart`, `lib/features/auth/domain/auth_controller.dart` | Verified compiles in isolated disposable host copy; decouples app-root `sharedMlServiceProvider` (`SharedRuntimeFlags.allEnabled`) from Customer Care's `careIntelligenceFeatureFlagsProvider` (`productionDisabled`), and invalidates sessions on `logout()` / `forceLogout()`. |
| `03_care_controller_and_evidence_chat_hooks.patch` | `care_repository.dart`, `api_care_repository.dart`, `demo_care_repository.dart`, `care_controller.dart`, `customer_care_page.dart`, `support_navigation.dart` | Verified compiles & passes both existing `customer_support_care_test.dart` (9/9) and enabled-ML host workflow tests (`customer_support_care_intelligence_integration_test.dart`). |

## Proposed Backend Patch (Read-Only Backend Unmodified)
- `../proposed_backend_patches/01_backend_safety_taxonomy.patch` + `test_backend_safety_regression.py` target `customer_support/domain/phase4c_models.py` to align server-side `_SAFETY_TERMS` and scoped negation with V1.2 client safety detection (singular/plural rashes, hives, diarrhea, post-consumption pediatric reactions, chemical/tamper phrases). Not applied to shared `customer_support/`.

## Key V1.2 Hardening Highlights
- **Bounded Debounced Chat Analysis:** `CustomerCarePage` wires `_chatInput` -> `onChatDraftChanged` (250ms debounce) tied to exact `messageRevision`; cancels prior timers/jobs on edit and never delays `sendChat()`.
- **Strict Explicit Candidate Confirmation:** `buildMinimalBackendCandidatePayload()` passes an explicit `onlyConfirmedEntities` list (default `const []`), guaranteeing zero confirmed entities -> zero transmitted entities, even if category or context is selected. `sendChat()` immediately resets draft state (`onChatMessageSubmitted()`).
- **Content-Hashed Attachment IDs & Full State Resets:** `pickEvidence` generates SHA-256 content + monotonic instance IDs (`createAttachmentInstanceId`); `_go`, `back()`, `home()`, `chooseCategory()`, context removal, and chat switching reset stale state cleanly.
- **No UI Session Control:** `CareIntelligenceController` contains zero session-binding methods; only host auth providers control `SharedMlService` session binding.
