# All Relevant Paths — V1.1

## Isolated Intelligence Package (`healthtribe_care_intelligence/`)
- Public barrel: `healthtribe_care_intelligence/lib/healthtribe_care_intelligence.dart`
- **Shared ML Runtime & Hardening (`lib/src/shared/`):**
  - `shared_ml_service.dart` (`SharedMlService`, true native slot pool, deferred temp cleanup, recognition-only TTL cache)
  - `authoritative_session_manager.dart` (`AuthoritativeSessionManager`)
  - `shared_image_preprocessor.dart` (`SharedImagePreprocessor`, pre-decode header & 24 MP decompression-bomb guard)
  - `generic_entity_extractor.dart` (`GenericEntityExtractor`, `StandardGenericEntityExtractor`)
- **Feature Coordinator (`lib/src/orchestration/`):** `care_intelligence_coordinator.dart` (`CareIntelligenceCoordinator`)
- **Contracts (`lib/src/contracts/`):** `speech_contract.dart` (`SpeechToTextAdapter`), `host_contracts.dart`
- **Language / Intent / OCR / Entities / Barcode / Quality / Context / Presentation:**
  - `lib/src/language/text_normalizer.dart`, `language_detector.dart`
  - `lib/src/intent/intent_taxonomy.dart`, `deterministic_intent_engine.dart`
  - `lib/src/ocr/ocr_coordinator.dart`, `pdf_text_inspector.dart`
  - `lib/src/entities/entity_extractor.dart`
  - `lib/src/barcode/barcode_analyzer.dart`
  - `lib/src/image_quality/image_quality_analyzer.dart`
  - `lib/src/context/context_validator.dart`
  - `lib/src/presentation/care_intelligence_controller.dart`, `care_suggestion_widgets.dart`
- **Safety & Privacy:** `lib/src/safety/safety_escalation_detector.dart`, `lib/src/privacy/sensitive_data_guard.dart`, `temp_artifact_manager.dart`
- **Native ML Kit Adapters:** `lib/src/adapters/mlkit/`
- **Docs & Schemas:** `docs/ML_REUSE_AND_HOST_INTEGRATION_MATRIX.md`, `docs/CACHE_SAFETY_AND_V1_1_ARCHITECTURE.md`, `contracts/care_intelligence_schemas.json`
- **Proposed Host Patches:** `integration/proposed_host_patches/` (`01`..`03` + `PATCH_SUMMARY.md`)
- **Evaluation & Security Tests:** `test/security/v1_1_cache_session_concurrency_test.dart`, `test/multilingual/v1_1_detailed_accuracy_test.dart`, `tools/audit_dataset_uniqueness.py`, `tools/measure_native_sizes.sh`

## Read-Only Host & Reference Paths (Verified Unmodified)
- Host app: `Health-Tribe-App-integration/` (`pubspec.lock`, `ios/Podfile.lock`, `lib/core/providers/app_providers.dart`, `lib/features/customer_support/`, `lib/features/auth/domain/auth_controller.dart`, `lib/core/services/{image_compression_service.dart,nutrition_service.dart,app_speech_service.dart,health_document_service.dart,camera_service.dart,app_permission_service.dart}`, `lib/features/transformation/ml_training/pose_service.dart`)
- Backend Support Contracts: `customer_support/`
- Engagement / Shopify / V1.0 Handover: `healthtribe_engagement/`, `shopify/`, `reference/`, `Handover/HealthTribe_Care_Intelligence_V1.0/`
