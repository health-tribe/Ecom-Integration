# Host Integration Guide (Proposed — Not Applied)

## 1. Exact Host Insertion Points (`Health-Tribe-App-integration/`)

1. **Dependencies & Native Plugins (`01_pubspec_and_native_plugins.patch`):**
   - `pubspec.yaml`: Add `healthtribe_care_intelligence` path dependency.
   - `android/app/build.gradle.kts:131-135`: Add `implementation("com.google.mlkit:text-recognition-devanagari:16.0.1")`.
   - `android/app/proguard-rules.pro`: Add ML Kit R8/ProGuard keep rules (`com.google.mlkit.**`, `com.google.android.gms.internal.mlkit_**`).
   - `ios/Podfile:33`: Add `pod 'GoogleMLKit/TextRecognitionDevanagari', '~> 6.0.0'`. Note: `AppDelegate.swift` already contains `applySynchronizeFix()` for ML Kit/GoogleUtilities.
2. **Riverpod Providers & Auth Lifecycle (`02_riverpod_providers_and_auth_lifecycle.patch`):**
   - `lib/features/customer_support/providers/customer_support_providers.dart`: Add `careIntelligenceFeatureFlagsProvider` (`productionDisabled` default) and `careIntelligenceCoordinatorProvider` bound to `customerCareScopeProvider` and `customerCareRepositoryProvider` (`ref.onDispose(coordinator.dispose)`).
   - `lib/features/auth/domain/auth_controller.dart:242,275`: Invalidate `careIntelligenceCoordinatorProvider` in both `logout()` and `forceLogout()`.
3. **Chat, Evidence & UI Suggestions (`03_care_controller_and_evidence_chat_hooks.patch`):**
   - `lib/features/customer_support/data/api_care_repository.dart:292`: Add optional `Map<String, dynamic>? mlKitCandidates` passed to `POST /api/v1/support/customer/chat/sessions/{id}/messages` (`ChatMessageSubmitBody.ml_kit_candidates` already exists in OpenAPI).
   - `lib/features/customer_support/presentation/care_controller.dart:43,694`: Attach optional `CareIntelligenceController?` and inspect `CareEvidenceFile` prior to `CareScreen.evidencePreview`.
   - `lib/features/customer_support/presentation/customer_care_page.dart`: Render `CareIntelligenceAssistantCard` inline when enabled; zero layout impact when `masterEnabled = false`.

## 2. Backend Contract Notes & Proposed Extensions
- `ChatMessageSubmitBody.ml_kit_candidates` already exists in `OPENAPI_SUPPORT_IMPLEMENTED.json` and `customer_support/api/phase4c_schemas.py`.
- Optional future metadata fields (`utr_or_rrn_ref` masked, `invoice_number`, `extracted_expiry_date`, `extracted_mfg_date`, `best_before_text`, `app_error_code`, `barcode_raw`) fit inside `CustomerTicketCreateBody.metadata.care_intelligence_hints` without breaking existing schemas.
- `/api/v1/support/customer/contexts` currently filters by `domain`, `entity_type`, `entity_id`, `limit`; until backend adds `awb`/`barcode`/`utr` search, `AuthorizedRecordContextValidator` matches strictly against the authenticated customer's fetched records.
