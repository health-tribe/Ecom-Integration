/// Health Tribe On-Device Customer Care Intelligence Module V1.0.
library;

// Configuration & Contracts
export 'src/configuration/intelligence_config.dart';
export 'src/contracts/adapter_contracts.dart';
export 'src/contracts/speech_contract.dart';

// Shared Health Tribe ML Infrastructure
export 'src/shared/authoritative_session_manager.dart';
export 'src/shared/generic_entity_extractor.dart';
export 'src/shared/shared_image_preprocessor.dart';
export 'src/shared/shared_ml_service.dart';

// Models
export 'src/models/analysis_status.dart';
export 'src/models/barcode_models.dart';
export 'src/models/confidence.dart';
export 'src/models/context_models.dart';
export 'src/models/entity_models.dart';
export 'src/models/image_quality_models.dart';
export 'src/models/intelligence_result.dart';
export 'src/models/intent_models.dart';
export 'src/models/language_models.dart';
export 'src/models/ocr_models.dart';
export 'src/models/safety_models.dart';

// Core Intelligence Modules
export 'src/barcode/barcode_analyzer.dart';
export 'src/context/context_validator.dart';
export 'src/entities/entity_extractor.dart';
export 'src/image_quality/image_quality_analyzer.dart';
export 'src/intent/deterministic_intent_engine.dart';
export 'src/intent/intent_taxonomy.dart';
export 'src/language/language_detector.dart';
export 'src/language/text_normalizer.dart';
export 'src/ocr/ocr_coordinator.dart';
export 'src/ocr/pdf_text_inspector.dart';
export 'src/orchestration/care_intelligence_coordinator.dart';
export 'src/privacy/sensitive_data_guard.dart';
export 'src/privacy/temp_artifact_manager.dart';
export 'src/safety/safety_escalation_detector.dart';
export 'src/telemetry/telemetry_sink.dart';

// Adapters (Native ML Kit, Deterministic Fakes, Unavailable Fallbacks)
export 'src/adapters/deterministic/deterministic_adapters.dart';
export 'src/adapters/fallback/unavailable_adapters.dart';
export 'src/adapters/mlkit/mlkit_barcode_scanner_adapter.dart';
export 'src/adapters/mlkit/mlkit_language_id_adapter.dart';
export 'src/adapters/mlkit/mlkit_text_recognition_adapter.dart';

// Presentation Integration
export 'src/presentation/care_intelligence_controller.dart';
export 'src/presentation/care_suggestion_widgets.dart';
