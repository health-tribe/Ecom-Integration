# Host Integration Guide — V1.1 (Proposed Patches — Validated in Isolated Host Copy)

All three unified diff patches reside in `healthtribe_care_intelligence/integration/proposed_host_patches/` and were **not** applied to the shared `Health-Tribe-App-integration/` worktree. Instead, they were applied cleanly and verified (`flutter pub get`, `flutter analyze`, and `flutter test test/customer_support_care_test.dart`) in a disposable isolated copy of `Health-Tribe-App-integration/`.

## 1. Exact Insertion Points & Patches

### Patch `01_pubspec_and_native_plugins.patch`
- `pubspec.yaml`: Adds `healthtribe_care_intelligence` path dependency (`packages/healthtribe_care_intelligence`) with zero upgrades to host ML Kit plugins.
- `android/app/build.gradle.kts`: Adds `implementation("com.google.mlkit:text-recognition-devanagari:16.0.1")`.
- `android/app/proguard-rules.pro`: Adds ML Kit R8 keep rules (`com.google.mlkit.**`, `com.google.android.gms.internal.mlkit_**`).
- `ios/Podfile`: Adds `pod 'GoogleMLKit/TextRecognitionDevanagari', '~> 6.0.0'`.

### Patch `02_riverpod_providers_and_auth_lifecycle.patch`
- `lib/core/providers/app_providers.dart`:
  - `careIntelligenceFeatureFlagsProvider` defaulting to `CareIntelligenceFeatureFlags.productionDisabled` (`masterEnabled: false`).
  - `sharedMlServiceProvider` owning the single shared lazy ML Kit runtime (`SharedMlService`), disposed at container teardown.
- `lib/features/customer_support/providers/customer_support_providers.dart`:
  - `careIntelligenceCoordinatorProvider` layered over `sharedMlServiceProvider`, binding authoritative session ownership exclusively from `customerCareScopeProvider` and wiring `AuthorizedRecordContextValidator` against `repo.contexts()` only when live `customerCareScopeProvider` matches the request's `(accountId, epoch)`.
- `lib/features/auth/domain/auth_controller.dart`:
  - Calls `sharedMlServiceProvider.clearAuthenticatedSession(accountId: t?.userId)` and `ref.invalidate(careIntelligenceCoordinatorProvider)` in both `logout()` and `forceLogout()`.

### Patch `03_care_controller_and_evidence_chat_hooks.patch`
- `lib/features/customer_support/data/care_repository.dart`, `api_care_repository.dart`, `demo_care_repository.dart`:
  - Adds optional `Map<String, dynamic>? mlKitCandidates` parameter on `sendChat`, forwarding `ml_kit_candidates` to `POST /customer/chat/sessions/{id}/messages` without changing non-ML requests.
- `lib/features/customer_support/presentation/care_controller.dart`:
  - Accepts optional `CareIntelligenceController? intelligenceController`.
  - Updates screen/entity context fence in `_go(...)`.
  - Reads minimal `buildMinimalBackendCandidatePayload()` in `sendChat(...)` (strictly omitting raw OCR text).
  - Launches non-blocking `unawaited(intel.analyzeDocument(...))` inside `pickEvidence(...)` so `_go(CareScreen.evidencePreview)` renders immediately without waiting for ML.
- `lib/features/customer_support/presentation/customer_care_page.dart` & `support_navigation.dart`:
  - Propagates `careIntelligenceCoordinatorProvider` from `CustomerSupportNavigator.open` to `CustomerCarePage`.
  - Syncs `_scopeChanged()` with `intelligenceController.onHostSessionChanged(...)`.
  - Places `CareIntelligenceAssistantCard` inline on `chat`, `details`, and `evidencePreview` (renders `SizedBox.shrink()` with zero spacing when `masterEnabled == false`; category chips map safely via `c.chooseCategory(match)`).

## 2. Backend Schema Alignment
- `ChatMessageSubmitBody.ml_kit_candidates` matches existing `customer_support/api/phase4c_schemas.py` and `OPENAPI_SUPPORT_IMPLEMENTED.json`.
- Extended ticket metadata (`utr_or_rrn_ref` masked, `invoice_number`, `extracted_expiry_date`, `extracted_mfg_date`, `best_before_text`, `app_error_code`, `barcode_raw`) fits inside existing optional `CustomerTicketCreateBody.metadata.care_intelligence_hints` with zero breaking API changes.
- Wait on Admin dev completion and physical-device CI validation before applying patches to `Health-Tribe-App-integration/` or flipping `masterEnabled = true`.
