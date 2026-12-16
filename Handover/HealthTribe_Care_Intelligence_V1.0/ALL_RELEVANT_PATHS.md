# All Relevant Paths

## Isolated Intelligence Package
- Package root: `healthtribe_care_intelligence/`
- Public barrel: `healthtribe_care_intelligence/lib/healthtribe_care_intelligence.dart`
- Coordinator: `healthtribe_care_intelligence/lib/src/orchestration/care_intelligence_coordinator.dart`
- Language (ML-A): `healthtribe_care_intelligence/lib/src/language/text_normalizer.dart`, `language_detector.dart`
- Intent (ML-B): `healthtribe_care_intelligence/lib/src/intent/intent_taxonomy.dart`, `deterministic_intent_engine.dart`
- OCR & PDF (ML-C): `healthtribe_care_intelligence/lib/src/ocr/ocr_coordinator.dart`, `pdf_text_inspector.dart`
- Entities (ML-D): `healthtribe_care_intelligence/lib/src/entities/entity_extractor.dart`
- Barcode (ML-E): `healthtribe_care_intelligence/lib/src/barcode/barcode_analyzer.dart`
- Image Quality (ML-F): `healthtribe_care_intelligence/lib/src/image_quality/image_quality_analyzer.dart`
- Context (ML-G): `healthtribe_care_intelligence/lib/src/context/context_validator.dart`
- Presentation (ML-H): `healthtribe_care_intelligence/lib/src/presentation/care_intelligence_controller.dart`, `care_suggestion_widgets.dart`
- Safety & Privacy: `healthtribe_care_intelligence/lib/src/safety/safety_escalation_detector.dart`, `lib/src/privacy/sensitive_data_guard.dart`, `temp_artifact_manager.dart`
- ML Kit Adapters: `healthtribe_care_intelligence/lib/src/adapters/mlkit/`
- Contract Schemas: `healthtribe_care_intelligence/contracts/care_intelligence_schemas.json`
- Proposed Host Patches: `healthtribe_care_intelligence/integration/proposed_host_patches/`
- Synthetic QA Dataset: `healthtribe_care_intelligence/fixtures/`
- Tests: `healthtribe_care_intelligence/test/` & `integration_test/`
- Example App: `healthtribe_care_intelligence/example/`

## Read-Only Host & Backend Reference Paths (Unmodified)
- Host app manifest & deps: `Health-Tribe-App-integration/pubspec.yaml`, `pubspec.lock`, `android/app/build.gradle.kts`, `android/app/proguard-rules.pro`, `ios/Podfile`, `ios/Podfile.lock`
- Host Customer Care: `Health-Tribe-App-integration/lib/features/customer_support/`
- Host Auth & Epoch: `Health-Tribe-App-integration/lib/features/auth/domain/auth_controller.dart`, `lib/core/storage/token_vault.dart`, `lib/core/network/dio_client.dart`
- Backend Support Contracts: `customer_support/domain/enums.py`, `customer_support/domain/phase4c_models.py`, `customer_support/domain/categories/service.py`, `Handover/HealthTribe_Commerce_Support_Engagement_Final/resources/OPENAPI_SUPPORT_IMPLEMENTED.json`
