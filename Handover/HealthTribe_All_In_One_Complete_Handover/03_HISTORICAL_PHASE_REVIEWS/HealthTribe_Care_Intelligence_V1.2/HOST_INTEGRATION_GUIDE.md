# Host Integration Guide — V1.2 (Proposed Patches — Validated in Isolated Host Copy)

All patches remain unapplied to the shared `Health-Tribe-App-integration/` and `customer_support/` worktrees and were revalidated cleanly against a disposable copy of `Health-Tribe-App-integration/`.

## 1. Host Insertion Points & Verified Patches (`integration/proposed_host_patches/`)

### Patch `01_pubspec_and_native_plugins.patch`
- `pubspec.yaml`: Adds `healthtribe_care_intelligence` path dependency with zero upgrades to host ML Kit plugins.
- `android/app/build.gradle.kts`: Adds `implementation("com.google.mlkit:text-recognition-devanagari:16.0.1")`.
- `android/app/proguard-rules.pro`: Adds ML Kit R8 keep rules (`com.google.mlkit.**`, `com.google.android.gms.internal.mlkit_**`).
- `ios/Podfile`: Adds `pod 'GoogleMLKit/TextRecognitionDevanagari', '~> 6.0.0'`.

### Patch `02_riverpod_providers_and_auth_lifecycle.patch`
- `lib/core/providers/app_providers.dart`:
  - `careIntelligenceFeatureFlagsProvider` defaults to `CareIntelligenceFeatureFlags.productionDisabled` (`masterEnabled: false`).
  - `sharedMlServiceProvider` uses independent `SharedRuntimeFlags.allEnabled` so disabling Customer Care ML never blocks future Nutrition, Klik, Workout, Document, or Voice consumers.
- `lib/features/customer_support/providers/customer_support_providers.dart`:
  - `careIntelligenceCoordinatorProvider` reads `careIntelligenceFeatureFlagsProvider` and consumes `sharedMlServiceProvider`, binding authoritative session state strictly from `customerCareScopeProvider`.
- `lib/features/auth/domain/auth_controller.dart`:
  - Invokes `ref.read(sharedMlServiceProvider).clearAuthenticatedSession(accountId: t?.userId)` and `ref.invalidate(careIntelligenceCoordinatorProvider)` on `logout()` and `forceLogout()`.

### Patch `03_care_controller_and_evidence_chat_hooks.patch`
- `lib/features/customer_support/data/{care_repository.dart,api_care_repository.dart,demo_care_repository.dart}`:
  - Adds optional `Map<String, dynamic>? mlKitCandidates` passed into `POST /api/v1/support/customer/chat/sessions/{id}/messages`.
- `lib/features/customer_support/presentation/care_controller.dart`:
  - Wires `_syncIntelligenceFence()` into `_go`, `back()`, `home()`, and `chooseCategory(c)` (handling back navigation, context removal, chat session switches, and category changes without navigation).
  - Inside `sendChat()`: captures confirmed-only `buildMinimalBackendCandidatePayload()` and calls `intelligenceController?.onChatMessageSubmitted()` immediately without blocking submission.
  - Inside `pickEvidence()`: assigns collision-resistant `intel.createAttachmentInstanceId(filename: file.name, bytes: file.bytes)` (SHA-256 content + sequence) and launches `unawaited(intel.analyzeDocument(...))` so `evidencePreview` opens immediately.
- `lib/features/customer_support/presentation/customer_care_page.dart` & `support_navigation.dart`:
  - Wires `_chatInput.addListener(_chatDraftChanged)` -> `onChatDraftChanged` (250ms bounded debounce, message-revision fenced, zero work when disabled), removed cleanly in `dispose()`.
  - Renders `CareIntelligenceAssistantCard` inline on `chat`, `details`, and `evidencePreview` (`SizedBox.shrink()` when `masterEnabled == false`).

### Proposed Backend Patch (`integration/proposed_backend_patches/`)
- `01_backend_safety_taxonomy.patch`: Expands `_SAFETY_TERMS` and adds `has_deterministic_safety_signal` with category-scoped negation in `customer_support/domain/phase4c_models.py` (`test_backend_safety_regression.py` included).
