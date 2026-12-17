import 'dart:typed_data';

import '../privacy/sensitive_data_guard.dart';
import 'analysis_status.dart';
import 'barcode_models.dart';
import 'confidence.dart';
import 'context_models.dart';
import 'entity_models.dart';
import 'image_quality_models.dart';
import 'intent_models.dart';
import 'language_models.dart';
import 'ocr_models.dart';
import 'safety_models.dart';

class CareTextAnalysisRequest {
  const CareTextAnalysisRequest({
    required this.text,
    required this.scope,
    this.cancellationToken,
    this.validateContext = true,
    this.explicitSelectedEntityId,
    this.explicitSelectedEntityType,
  });

  final String text;
  final CareSessionScope scope;
  final CareCancellationToken? cancellationToken;
  final bool validateContext;
  final String? explicitSelectedEntityId;
  final String? explicitSelectedEntityType;
}

class CareImageAnalysisRequest {
  const CareImageAnalysisRequest({
    required this.scope,
    this.filePath,
    this.bytes,
    this.mimeType,
    this.filename,
    this.exifOrientationDegrees = 0,
    this.runOcr = true,
    this.runBarcode = true,
    this.runQualityCheck = true,
    this.validateContext = true,
    this.cancellationToken,
    this.explicitSelectedEntityId,
    this.explicitSelectedEntityType,
  });

  final CareSessionScope scope;
  final String? filePath;
  final Uint8List? bytes;
  final String? mimeType;
  final String? filename;
  final int exifOrientationDegrees;
  final bool runOcr;
  final bool runBarcode;
  final bool runQualityCheck;
  final bool validateContext;
  final CareCancellationToken? cancellationToken;
  final String? explicitSelectedEntityId;
  final String? explicitSelectedEntityType;
}

class CareDocumentAnalysisRequest {
  const CareDocumentAnalysisRequest({
    required this.scope,
    this.filePath,
    this.bytes,
    required this.mimeType,
    this.filename,
    this.validateContext = true,
    this.cancellationToken,
    this.explicitSelectedEntityId,
    this.explicitSelectedEntityType,
  });

  final CareSessionScope scope;
  final String? filePath;
  final Uint8List? bytes;
  final String mimeType;
  final String? filename;
  final bool validateContext;
  final CareCancellationToken? cancellationToken;
  final String? explicitSelectedEntityId;
  final String? explicitSelectedEntityType;
}

enum CareSuggestionActionType {
  confirmDetectedReference('CONFIRM_DETECTED_REFERENCE'),
  selectMatchingOrder('SELECT_MATCHING_ORDER'),
  confirmCategorySuggestion('CONFIRM_CATEGORY_SUGGESTION'),
  clarifyLanguageOrIntent('CLARIFY_LANGUAGE_OR_INTENT'),
  confirmBatchAndExpiry('CONFIRM_BATCH_AND_EXPIRY'),
  retakeImageAdvisory('RETAKE_IMAGE_ADVISORY'),
  unsupportedDocumentFallback('UNSUPPORTED_DOCUMENT_FALLBACK'),
  escalateSafetyPriority('ESCALATE_SAFETY_PRIORITY'),
  continueWithoutMl('CONTINUE_WITHOUT_ML');

  const CareSuggestionActionType(this.wireValue);
  final String wireValue;
}

class CareUiSuggestion {
  const CareUiSuggestion({
    required this.actionType,
    required this.title,
    required this.message,
    this.candidateEntities = const [],
    this.candidateOptions = const [],
    this.isBlocking = false,
  });

  final CareSuggestionActionType actionType;
  final String title;
  final String message;
  final List<CandidateEntity> candidateEntities;
  final List<String> candidateOptions;

  /// Suggestions are NEVER blocking and NEVER trigger consequential actions.
  final bool isBlocking;

  Map<String, dynamic> toJson() => {
    'action_type': actionType.wireValue,
    'title': title,
    'message': message,
    'is_blocking': isBlocking,
    'candidate_options': candidateOptions,
    'candidate_entities': candidateEntities
        .map((e) => e.toJson())
        .toList(growable: false),
  };
}

class CareIntelligenceResult {
  const CareIntelligenceResult({
    required this.status,
    required this.jobId,
    required this.scope,
    required this.durationMs,
    this.languageResult,
    this.intentResult,
    this.categoryResult,
    this.ocrResult,
    this.barcodeResult,
    this.imageQuality,
    this.entityResult,
    this.contextValidation,
    this.safetyHint = const SafetyEscalationHint.none(),
    this.suggestions = const [],
    this.degradedCapabilities = const [],
    this.fromDuplicateCache = false,
    this.errorMessage,
  });

  final AnalysisStatus status;
  final String jobId;
  final CareSessionScope scope;
  final int durationMs;
  final LanguageIdentificationResult? languageResult;
  final IntentSuggestionResult? intentResult;
  final CategorySuggestionResult? categoryResult;
  final OcrRecognitionResult? ocrResult;
  final BarcodeAnalysisResult? barcodeResult;
  final ImageQualityAssessment? imageQuality;
  final EntityExtractionResult? entityResult;
  final ContextValidationResult? contextValidation;
  final SafetyEscalationHint safetyHint;
  final List<CareUiSuggestion> suggestions;
  final List<String> degradedCapabilities;
  final bool fromDuplicateCache;
  final String? errorMessage;

  /// Serializes into the strictly minimal `ChatMessageSubmitBody.ml_kit_candidates`
  /// schema supported by `customer_support/domain/phase4c/service.py`
  /// (`_sanitize_ml_kit_candidates`).
  ///
  /// Allows ONLY:
  /// - `detected_language` (optional BCP-47 hint, max 16 chars)
  /// - `candidate_tokens` (explicitly customer-confirmed safe tokens only,
  ///   max 12 tokens, max 80 chars each)
  ///
  /// Strictly NEVER transmits complete barcode results, raw QR payloads,
  /// `upi://` or `http(s)://` URIs, OCR transcripts, internal diagnostic
  /// objects (`job_id`, `ocr_summary`, `barcodes`, `image_quality`, `intents`,
  /// `safety_hint`, `degraded_capabilities`), prohibited secrets, or
  /// unconfirmed entities.
  Map<String, dynamic> toBackendCandidatePayload({
    required bool customerConfirmed,
    List<CandidateEntity> onlyConfirmedEntities = const [],
    AuthorizedContextRecord? selectedContext,
    CategorySuggestion? selectedCategory,
    int? messageRevision,
    String? attachmentInstanceId,
  }) {
    final entitiesToSend = customerConfirmed
        ? onlyConfirmedEntities
        : const <CandidateEntity>[];

    final candidateTokens = <String>[];
    void addSafeToken(String raw) {
      final clean = raw.trim();
      if (clean.isEmpty || candidateTokens.length >= 12) return;
      final lower = clean.toLowerCase();
      if (lower.contains('://') ||
          lower.startsWith('upi:') ||
          SensitiveDataGuard.containsSensitiveSecretValue(clean)) {
        return;
      }
      final bounded = clean.length > 80 ? clean.substring(0, 80) : clean;
      if (!candidateTokens.contains(bounded)) {
        candidateTokens.add(bounded);
      }
    }

    for (final entity in entitiesToSend) {
      if (entity.source == CandidateSource.mlKitBarcodeScanning &&
          (entity.originalText.contains('://') ||
              entity.originalText.toLowerCase().startsWith('upi:'))) {
        continue;
      }
      final safeJson = entity.toJson(redactSensitive: true);
      final safeVal = (safeJson['normalized_value'] ?? '').toString();
      if (safeVal.isNotEmpty) addSafeToken(safeVal);
    }
    if (customerConfirmed && selectedCategory != null) {
      addSafeToken(selectedCategory.categoryCode);
    }
    if (customerConfirmed && selectedContext != null) {
      addSafeToken('${selectedContext.entityType}:${selectedContext.entityId}');
    }

    final detectedLang = languageResult?.primaryCategory.bcp47Hint;

    return {
      if (detectedLang != null && detectedLang.isNotEmpty)
        'detected_language': detectedLang.length > 16
            ? detectedLang.substring(0, 16)
            : detectedLang,
      'candidate_tokens': candidateTokens,
    };
  }

  /// Internal non-network diagnostic representation for local unit verification only.
  /// Never attach this object directly to `ml_kit_candidates` HTTP bodies.
  Map<String, dynamic> toLocalDiagnosticSummaryJson() => {
    'schema_version': '1.0',
    'job_id': jobId,
    'status': status.wireValue,
    'session_epoch': scope.sessionEpoch,
    'safety_hint': safetyHint.toJson(),
    'degraded_capabilities': degradedCapabilities,
  };
}
