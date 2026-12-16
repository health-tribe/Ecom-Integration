import 'dart:typed_data';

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

  /// Serializes into a privacy-safe, minimal payload aligned with
  /// `ChatMessageSubmitBody.ml_kit_candidates` and `_sanitize_ml_kit_candidates`
  /// on the Customer Support backend.
  ///
  /// Strictly emits ONLY explicitly confirmed entities (`onlyConfirmedEntities`).
  /// Passing `onlyConfirmedEntities = const []` (default) guarantees zero
  /// unconfirmed entities are transmitted — even when [selectedCategory] or
  /// [selectedContext] is present. Never emits raw OCR transcripts or secrets.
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
      final bounded = clean.length > 80 ? clean.substring(0, 80) : clean;
      if (!candidateTokens.contains(bounded)) {
        candidateTokens.add(bounded);
      }
    }

    for (final entity in entitiesToSend) {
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
      'schema_version': '1.0',
      'job_id': jobId,
      'status': status.wireValue,
      'session_epoch': scope.sessionEpoch,
      'customer_confirmed': customerConfirmed,
      if (messageRevision != null) 'message_revision': messageRevision,
      if (attachmentInstanceId != null)
        'attachment_instance_id': attachmentInstanceId,
      if (detectedLang != null && detectedLang.isNotEmpty)
        'detected_language': detectedLang.length > 16
            ? detectedLang.substring(0, 16)
            : detectedLang,
      'candidate_tokens': candidateTokens,
      if (languageResult != null) 'language': languageResult!.toJson(),
      if (intentResult != null) 'intents': intentResult!.toJson(),
      if (selectedCategory != null)
        'selected_category': selectedCategory.toJson(),
      'entities': {
        'status': entityResult?.status.wireValue ?? status.wireValue,
        'entity_count': entitiesToSend.length,
        'suppressed_sensitive_count':
            entityResult?.suppressedSensitiveCount ?? 0,
        'entities': entitiesToSend
            .map((e) => e.toJson(redactSensitive: true))
            .toList(growable: false),
      },
      if (ocrResult != null) 'ocr_summary': ocrResult!.toSafeSummaryJson(),
      if (barcodeResult != null) 'barcodes': barcodeResult!.toJson(),
      if (imageQuality != null) 'image_quality': imageQuality!.toJson(),
      if (selectedContext != null) 'selected_context': selectedContext.toJson(),
      'safety_hint': safetyHint.toJson(),
      'degraded_capabilities': degradedCapabilities,
    };
  }
}
