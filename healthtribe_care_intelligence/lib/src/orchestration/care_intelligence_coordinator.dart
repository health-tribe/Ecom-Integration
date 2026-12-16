import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../configuration/intelligence_config.dart';
import '../contracts/adapter_contracts.dart';
import '../entities/entity_extractor.dart';
import '../image_quality/image_quality_analyzer.dart';
import '../intent/deterministic_intent_engine.dart';
import '../models/analysis_status.dart';
import '../models/barcode_models.dart';
import '../models/confidence.dart';
import '../models/context_models.dart';
import '../models/entity_models.dart';
import '../models/image_quality_models.dart';
import '../models/intelligence_result.dart';
import '../models/intent_models.dart';
import '../models/language_models.dart';
import '../models/ocr_models.dart';
import '../models/safety_models.dart';
import '../ocr/ocr_coordinator.dart';
import '../privacy/sensitive_data_guard.dart';
import '../privacy/temp_artifact_manager.dart';
import '../safety/safety_escalation_detector.dart';
import '../shared/authoritative_session_manager.dart';
import '../shared/shared_ml_service.dart';
import '../telemetry/telemetry_sink.dart';

/// Immutable, authorization-free cache payload for deterministic text analysis.
///
/// NEVER stores `contextValidation`, `scope`, `suggestions`, or raw OCR text.
class _TextRecognitionCachePayload {
  const _TextRecognitionCachePayload({
    required this.languageResult,
    required this.intentResult,
    required this.categoryResult,
    required this.entityResult,
  });

  final LanguageIdentificationResult? languageResult;
  final IntentSuggestionResult? intentResult;
  final CategorySuggestionResult? categoryResult;
  final EntityExtractionResult? entityResult;
}

/// Immutable, authorization-free cache payload for image analysis.
///
/// NEVER stores `contextValidation`, `scope`, `suggestions`, or full OCR text.
class _ImageRecognitionCachePayload {
  const _ImageRecognitionCachePayload({
    required this.ocrSummaryOnly,
    required this.barcodeResult,
    required this.imageQuality,
    required this.entityResult,
    required this.intentResult,
    required this.categoryResult,
    required this.safetyMatchedSignals,
    required this.degradedCapabilities,
  });

  /// Stores only structural OCR metadata (NO fullText unless explicitly allowed).
  final OcrRecognitionResult? ocrSummaryOnly;
  final BarcodeAnalysisResult? barcodeResult;
  final ImageQualityAssessment? imageQuality;
  final EntityExtractionResult? entityResult;
  final IntentSuggestionResult? intentResult;
  final CategorySuggestionResult? categoryResult;
  final List<String> safetyMatchedSignals;
  final List<String> degradedCapabilities;
}

/// Feature-specific Customer Care intelligence orchestrator layered over
/// [SharedMlService].
///
/// Security & correctness invariants:
/// - Analysis methods NEVER call [setAuthenticatedSession]; only host auth
///   lifecycle may bind, rotate, or clear the authoritative session.
/// - Context ownership validation (`validateCandidateContext`) is NEVER cached
///   across requests.
/// - Composite status NEVER returns `SUCCESS` when a requested stage timed out,
///   was cancelled, or had unavailable/failed recognition.
class CareIntelligenceCoordinator {
  CareIntelligenceCoordinator({
    CareIntelligenceConfig config = const CareIntelligenceConfig(),
    SharedMlService? sharedMlService,
    AuthoritativeSessionManager? sessionManager,
    LanguageIdentifierAdapter? languageAdapter,
    OcrAdapter? ocrAdapter,
    BarcodeScannerAdapter? barcodeAdapter,
    EntityExtractorAdapter? entityAdapter,
    PdfTextExtractorAdapter? pdfTextExtractor,
    PdfPageRendererAdapter? pdfPageRenderer,
    CareContextValidationAdapter? contextValidationAdapter,
    CarePermissionAdapter? permissionAdapter,
    CareTelemetrySink? telemetrySink,
    TempArtifactManager? tempArtifactManager,
    DateTime Function()? clock,
  }) : _ownsSharedService = sharedMlService == null,
       _config = config,
       _sharedMl =
           sharedMlService ??
           SharedMlService(
             config: config,
             sessionManager: sessionManager,
             languageAdapter: languageAdapter,
             ocrAdapter: ocrAdapter,
             barcodeAdapter: barcodeAdapter,
             entityAdapter: entityAdapter,
             pdfTextExtractor: pdfTextExtractor,
             pdfPageRenderer: pdfPageRenderer,
             telemetrySink: telemetrySink,
             tempArtifactManager: tempArtifactManager,
             clock: clock,
           ),
       _contextValidationAdapter = contextValidationAdapter,
       _permissionAdapter = permissionAdapter,
       _clock = clock ?? DateTime.now {
    _imageQualityAnalyzer = ImageQualityAnalyzer(config: _config);
    _intentEngine = DeterministicIntentEngine(safetyDetector: _safetyDetector);
  }

  final bool _ownsSharedService;
  final CareIntelligenceConfig _config;
  final SharedMlService _sharedMl;
  final CareContextValidationAdapter? _contextValidationAdapter;
  final CarePermissionAdapter? _permissionAdapter;
  final DateTime Function() _clock;

  final SafetyEscalationDetector _safetyDetector =
      const SafetyEscalationDetector();
  final DomainEntityExtractor _entityExtractor = const DomainEntityExtractor();

  late final ImageQualityAnalyzer _imageQualityAnalyzer;
  late final DeterministicIntentEngine _intentEngine;

  int _jobCounter = 0;
  final Map<String, CareCancellationToken> _activeTokens = {};
  final Map<String, CareSessionScope> _activeScopes = {};

  CareIntelligenceConfig get config => _config;
  SharedMlService get sharedMlService => _sharedMl;
  int get activeJobCount => _activeTokens.length;
  int get inFlightNativeOperationCount =>
      _sharedMl.inFlightNativeOperationCount;
  int get peakObservedNativeOperationCount =>
      _sharedMl.peakObservedNativeOperationCount;
  int get cachedResultCount => _sharedMl.recognitionCacheSize;

  /// Authoritative host authentication hook (account login, epoch refresh, or switch).
  /// Cancels prior session jobs and purges caches/temp artifacts atomically.
  Future<void> setAuthenticatedSession(CareSessionScope scope) async {
    final prev = _sharedMl.sessionManager.activeScope;
    if (prev != null &&
        (prev.accountId != scope.accountId ||
            scope.sessionEpoch > prev.sessionEpoch)) {
      _cancelJobsForScope(
        accountId: prev.accountId,
        sessionEpoch: prev.sessionEpoch,
        reason: 'Session rotated or account switched',
      );
    }
    await _sharedMl.setAuthenticatedSession(scope);
  }

  /// Authoritative host logout / forced session termination hook.
  Future<void> clearSession({String? accountId, int? sessionEpoch}) async {
    _cancelJobsForScope(
      accountId: accountId,
      sessionEpoch: sessionEpoch,
      reason: 'Session cleared',
    );
    await _sharedMl.clearAuthenticatedSession(
      accountId: accountId,
      sessionEpoch: sessionEpoch,
    );
  }

  /// Analyzes free-form customer text under the currently authenticated session.
  Future<CareIntelligenceResult> analyzeText(
    CareTextAnalysisRequest request,
  ) async {
    final start = _clock();
    final jobId = _nextJobId();
    final token =
        request.cancellationToken ?? CareCancellationToken(jobId: jobId);

    if (_sharedMl.isDisposed || token.isCancelled) {
      return _cancelledResult(jobId, request.scope, start);
    }
    if (!_sharedMl.sessionManager.isScopeAuthorized(request.scope)) {
      return _rejectedScopeResult(jobId, request.scope, start);
    }

    if (!config.flags.masterEnabled) {
      final safetyHint = _safetyDetector.evaluate(customerText: request.text);
      return CareIntelligenceResult(
        status: AnalysisStatus.modelUnavailable,
        jobId: jobId,
        scope: request.scope,
        durationMs: _elapsedMs(start),
        safetyHint: safetyHint,
        degradedCapabilities: const ['master_intelligence_disabled'],
        suggestions: _buildDisabledSuggestions(safetyHint),
      );
    }

    final boundedText = request.text.length > config.limits.maxTextLength
        ? request.text.substring(0, config.limits.maxTextLength)
        : request.text;

    final optionsHash = _textOptionsHash(request.scope);
    final inputHash = sha256.convert(utf8.encode(boundedText)).toString();

    _activeTokens[jobId] = token;
    _activeScopes[jobId] = request.scope;

    try {
      final cached = _sharedMl
          .getRecognitionCache<_TextRecognitionCachePayload>(
            scope: request.scope,
            operation: 'care_text',
            optionsHash: optionsHash,
            inputHash: inputHash,
          );

      final degraded = <String>[];
      LanguageIdentificationResult? langResult;
      IntentSuggestionResult? intentResult;
      CategorySuggestionResult? categoryResult;
      EntityExtractionResult? entityResult;
      var fromCache = false;

      if (cached != null) {
        fromCache = true;
        langResult = cached.languageResult;
        intentResult = cached.intentResult;
        categoryResult = cached.categoryResult;
        entityResult = cached.entityResult;
      } else {
        if (config.flags.effectiveLanguageId) {
          langResult = await _sharedMl.identifyLanguage(
            text: boundedText,
            scope: request.scope,
            preferNativeMlKit: config.flags.preferMlKitLanguageId,
            cancellationToken: token,
          );
          if (langResult.status == AnalysisStatus.timeout ||
              langResult.status == AnalysisStatus.modelUnavailable ||
              langResult.status == AnalysisStatus.error) {
            degraded.add('language_id');
          }
        } else {
          degraded.add('language_id_disabled');
        }

        if (_isStaleOrCancelled(request.scope, token)) {
          return _cancelledResult(jobId, request.scope, start);
        }

        if (config.flags.effectiveIntentSuggestions) {
          intentResult = _intentEngine.suggestIntents(boundedText);
          categoryResult = _intentEngine.suggestCategories(intentResult);
        } else {
          degraded.add('intent_suggestions_disabled');
        }

        if (config.flags.effectiveEntityExtraction) {
          final extra = await _extractOptionalAdapterEntities(
            boundedText,
            token,
          );
          entityResult = _entityExtractor.extract(
            text: boundedText,
            additionalEntities: extra,
          );
        } else {
          degraded.add('entity_extraction_disabled');
        }

        if (_isStaleOrCancelled(request.scope, token)) {
          return _cancelledResult(jobId, request.scope, start);
        }

        // Cache ONLY deterministic recognition/extraction artifacts (never contextValidation).
        if (langResult?.status != AnalysisStatus.timeout &&
            langResult?.status != AnalysisStatus.cancelled &&
            langResult?.status != AnalysisStatus.error) {
          _sharedMl.putRecognitionCache(
            scope: request.scope,
            operation: 'care_text',
            optionsHash: optionsHash,
            inputHash: inputHash,
            value: _TextRecognitionCachePayload(
              languageResult: langResult,
              intentResult: intentResult,
              categoryResult: categoryResult,
              entityResult: entityResult,
            ),
          );
        }
      }

      if (_isStaleOrCancelled(request.scope, token)) {
        return _cancelledResult(jobId, request.scope, start);
      }

      // Context validation is ALWAYS evaluated fresh for the active request's
      // screen context, selected entity, and backend ownership.
      ContextValidationResult? contextValidation;
      if (request.validateContext &&
          config.flags.effectiveContextValidation &&
          _contextValidationAdapter != null) {
        contextValidation = await validateCandidateContext(
          scope: request.scope,
          candidates: entityResult?.entities ?? const [],
          explicitSelectedEntityId: request.explicitSelectedEntityId,
          explicitSelectedEntityType: request.explicitSelectedEntityType,
          cancellationToken: token,
        );
      }

      if (_isStaleOrCancelled(request.scope, token)) {
        return _cancelledResult(jobId, request.scope, start);
      }

      final safetyHint = _safetyDetector.evaluate(customerText: boundedText);

      final status = _deriveCompositeTextStatus(
        langResult: langResult,
        intentResult: intentResult,
        entityResult: entityResult,
        contextValidation: contextValidation,
        safetyHint: safetyHint,
        langRequested: config.flags.effectiveLanguageId,
      );

      final suggestions = config.flags.effectivePresentationSuggestions
          ? _buildSuggestions(
              language: langResult,
              intent: intentResult,
              category: categoryResult,
              entities: entityResult,
              context: contextValidation,
              safety: safetyHint,
            )
          : const <CareUiSuggestion>[];

      final result = CareIntelligenceResult(
        status: status,
        jobId: jobId,
        scope: request.scope,
        durationMs: _elapsedMs(start),
        languageResult: langResult,
        intentResult: intentResult,
        categoryResult: categoryResult,
        entityResult: entityResult,
        contextValidation: contextValidation,
        safetyHint: safetyHint,
        suggestions: suggestions,
        degradedCapabilities: degraded,
        fromDuplicateCache: fromCache,
      );

      _emitTelemetry('analyzeText', result, fromCache: fromCache);
      return result;
    } catch (e) {
      return _errorResult(
        jobId,
        request.scope,
        start,
        AnalysisStatus.error,
        SensitiveDataGuard.redactForLogging(e.toString()),
      );
    } finally {
      _activeTokens.remove(jobId);
      _activeScopes.remove(jobId);
    }
  }

  /// Analyzes a customer-selected image under the authenticated session.
  Future<CareIntelligenceResult> analyzeImage(
    CareImageAnalysisRequest request,
  ) async {
    final start = _clock();
    final jobId = _nextJobId();
    final token =
        request.cancellationToken ?? CareCancellationToken(jobId: jobId);

    if (_sharedMl.isDisposed || token.isCancelled) {
      return _cancelledResult(jobId, request.scope, start);
    }
    if (!_sharedMl.sessionManager.isScopeAuthorized(request.scope)) {
      return _rejectedScopeResult(jobId, request.scope, start);
    }

    if (!config.flags.masterEnabled) {
      return CareIntelligenceResult(
        status: AnalysisStatus.modelUnavailable,
        jobId: jobId,
        scope: request.scope,
        durationMs: _elapsedMs(start),
        degradedCapabilities: const ['master_intelligence_disabled'],
        suggestions: _buildDisabledSuggestions(
          const SafetyEscalationHint.none(),
        ),
      );
    }

    if (_permissionAdapter != null) {
      final perm = await _permissionAdapter.checkGalleryPermission();
      if (perm == CarePermissionStatus.denied ||
          perm == CarePermissionStatus.permanentlyDenied) {
        return _errorResult(
          jobId,
          request.scope,
          start,
          AnalysisStatus.permissionDenied,
          'Gallery access permission is required to inspect the selected image.',
        );
      }
    }

    // Enforce file size limit BEFORE reading bytes into memory.
    Uint8List? imageBytes = request.bytes;
    String? originalExt;
    if (imageBytes == null && request.filePath != null) {
      final file = File(request.filePath!);
      if (!await file.exists()) {
        return _errorResult(
          jobId,
          request.scope,
          start,
          AnalysisStatus.unsupportedInput,
          'Selected image file does not exist.',
        );
      }
      final len = await file.length();
      if (len > config.limits.maxImageBytes) {
        return _errorResult(
          jobId,
          request.scope,
          start,
          AnalysisStatus.unsupportedInput,
          'Image exceeds maximum allowed size (${config.limits.maxImageBytes} bytes).',
        );
      }
      originalExt = p.extension(file.path);
      imageBytes = await file.readAsBytes();
    } else if (imageBytes != null &&
        imageBytes.length > config.limits.maxImageBytes) {
      return _errorResult(
        jobId,
        request.scope,
        start,
        AnalysisStatus.unsupportedInput,
        'Image exceeds maximum allowed size (${config.limits.maxImageBytes} bytes).',
      );
    }

    if (imageBytes == null || imageBytes.isEmpty) {
      return _errorResult(
        jobId,
        request.scope,
        start,
        AnalysisStatus.unsupportedInput,
        'No image bytes or file path provided.',
      );
    }

    final inputHash = sha256.convert(imageBytes).toString();
    final optionsHash = _imageOptionsHash(request);

    _activeTokens[jobId] = token;
    _activeScopes[jobId] = request.scope;

    try {
      final overallDeadline = start.add(config.limits.overallTimeout);
      final cached = _sharedMl
          .getRecognitionCache<_ImageRecognitionCachePayload>(
            scope: request.scope,
            operation: 'care_image',
            optionsHash: optionsHash,
            inputHash: inputHash,
          );

      OcrRecognitionResult? ocrResult;
      BarcodeAnalysisResult? barcodeResult;
      ImageQualityAssessment? quality;
      EntityExtractionResult? entityResult;
      IntentSuggestionResult? intentResult;
      CategorySuggestionResult? categoryResult;
      SafetyEscalationHint safetyHint = const SafetyEscalationHint.none();
      List<String> degraded = [];
      var fromCache = false;

      if (cached != null) {
        fromCache = true;
        ocrResult = cached.ocrSummaryOnly;
        barcodeResult = cached.barcodeResult;
        quality = cached.imageQuality;
        entityResult = cached.entityResult;
        intentResult = cached.intentResult;
        categoryResult = cached.categoryResult;
        degraded = List<String>.from(cached.degradedCapabilities);
        if (cached.safetyMatchedSignals.isNotEmpty) {
          safetyHint = SafetyEscalationHint(
            triggered: true,
            priority: 'P0',
            severity: 'CRITICAL',
            recommendedCategoryCode: 'FOOD_SAFETY_ALERT',
            recommendedHandler: 'safety.immediate_escalate',
            matchedSignals: cached.safetyMatchedSignals,
            evidenceOptional: true,
            requiresManualFallbackAlwaysAvailable: true,
          );
        }
      } else {
        final processed = await _sharedMl.processImage(
          scope: request.scope,
          bytes: imageBytes,
          originalFilePath: request.filePath,
          originalExtension: originalExt ?? p.extension(request.filename ?? ''),
          mimeType: request.mimeType,
          exifOrientationDegrees: request.exifOrientationDegrees,
          runQualityCheck:
              request.runQualityCheck && config.flags.effectiveImageQuality,
          runOcr: request.runOcr && config.flags.effectiveOcr,
          runBarcode:
              request.runBarcode && config.flags.effectiveBarcodeRecognition,
          includeDevanagari: config.flags.enableDevanagariOcr,
          overallDeadline: overallDeadline,
          cancellationToken: token,
        );

        if (_isStaleOrCancelled(request.scope, token)) {
          return _cancelledResult(jobId, request.scope, start);
        }

        quality = request.runQualityCheck && config.flags.effectiveImageQuality
            ? processed.preprocessed.quality
            : null;
        if (quality != null &&
            (quality.issues.contains(ImageQualityIssue.corruptedFile) ||
                quality.issues.contains(ImageQualityIssue.unsupportedFormat))) {
          return CareIntelligenceResult(
            status: AnalysisStatus.unsupportedInput,
            jobId: jobId,
            scope: request.scope,
            durationMs: _elapsedMs(start),
            imageQuality: quality,
            suggestions: _buildSuggestions(imageQuality: quality),
            errorMessage: quality.advisorySuggestions.isNotEmpty
                ? quality.advisorySuggestions.first
                : 'Unsupported or corrupted image.',
          );
        }

        ocrResult = processed.ocr;
        barcodeResult = processed.barcode;

        if (ocrResult != null) {
          if (ocrResult.status == AnalysisStatus.modelUnavailable ||
              ocrResult.status == AnalysisStatus.timeout ||
              ocrResult.status == AnalysisStatus.error) {
            degraded.add('ocr');
          }
          for (final s in ocrResult.unavailableScripts) {
            degraded.add('ocr_${s.name}');
          }
          if (quality != null && ocrResult.status.isUsable) {
            quality = quality.withRecognizedTextCheck(ocrResult.fullText);
          }
        }

        if (barcodeResult != null &&
            (barcodeResult.status == AnalysisStatus.modelUnavailable ||
                barcodeResult.status == AnalysisStatus.timeout ||
                barcodeResult.status == AnalysisStatus.error)) {
          degraded.add('barcode');
        }

        if (config.flags.effectiveEntityExtraction &&
            (ocrResult != null || barcodeResult != null)) {
          final barcodeEntities = _barcodesToCandidateEntities(barcodeResult);
          entityResult = _entityExtractor.extract(
            ocrResult: ocrResult,
            additionalEntities: barcodeEntities,
          );
        }

        if (config.flags.effectiveIntentSuggestions &&
            ocrResult != null &&
            ocrResult.fullText.trim().isNotEmpty) {
          intentResult = _intentEngine.suggestIntents(ocrResult.fullText);
          categoryResult = _intentEngine.suggestCategories(intentResult);
        }

        final hasExpiredCandidate = _hasPastExpiryCandidate(entityResult);
        safetyHint = _safetyDetector.evaluate(
          ocrText: ocrResult?.fullText,
          hasExpiredDateCandidate: hasExpiredCandidate,
        );

        // Cache ONLY if requested recognition did NOT fail with timeout/cancel/error,
        // and NEVER retain complete OCR fullText unless explicitly opted in.
        final ocrClean =
            ocrResult == null ||
            (ocrResult.status != AnalysisStatus.timeout &&
                ocrResult.status != AnalysisStatus.cancelled &&
                ocrResult.status != AnalysisStatus.error);
        final barClean =
            barcodeResult == null ||
            (barcodeResult.status != AnalysisStatus.timeout &&
                barcodeResult.status != AnalysisStatus.cancelled &&
                barcodeResult.status != AnalysisStatus.error);

        if (ocrClean && barClean) {
          final cachedOcr = ocrResult == null
              ? null
              : config.limits.retainOcrTextInCache
              ? ocrResult
              : OcrRecognitionResult(
                  status: ocrResult.status,
                  fullText: '',
                  blocks: const [],
                  lines: const [],
                  scriptsUsed: ocrResult.scriptsUsed,
                  documentTypeHint: ocrResult.documentTypeHint,
                  source: ocrResult.source,
                  confidence: ocrResult.confidence,
                  sourceOrientationDegrees: ocrResult.sourceOrientationDegrees,
                  imageWidth: ocrResult.imageWidth,
                  imageHeight: ocrResult.imageHeight,
                  deduplicatedLineCount: ocrResult.deduplicatedLineCount,
                  unavailableScripts: ocrResult.unavailableScripts,
                );
          _sharedMl.putRecognitionCache(
            scope: request.scope,
            operation: 'care_image',
            optionsHash: optionsHash,
            inputHash: inputHash,
            value: _ImageRecognitionCachePayload(
              ocrSummaryOnly: cachedOcr,
              barcodeResult: barcodeResult,
              imageQuality: quality,
              entityResult: entityResult,
              intentResult: intentResult,
              categoryResult: categoryResult,
              safetyMatchedSignals: safetyHint.matchedSignals,
              degradedCapabilities: degraded,
            ),
          );
        }
      }

      if (_isStaleOrCancelled(request.scope, token)) {
        return _cancelledResult(jobId, request.scope, start);
      }

      // Context validation ALWAYS runs fresh against current request screen/selection.
      ContextValidationResult? contextValidation;
      if (request.validateContext &&
          config.flags.effectiveContextValidation &&
          _contextValidationAdapter != null) {
        contextValidation = await validateCandidateContext(
          scope: request.scope,
          candidates: entityResult?.entities ?? const [],
          explicitSelectedEntityId: request.explicitSelectedEntityId,
          explicitSelectedEntityType: request.explicitSelectedEntityType,
          cancellationToken: token,
        );
      }

      if (_isStaleOrCancelled(request.scope, token)) {
        return _cancelledResult(jobId, request.scope, start);
      }

      final status = _deriveCompositeImageStatus(
        ocrRequested: request.runOcr && config.flags.effectiveOcr,
        barcodeRequested:
            request.runBarcode && config.flags.effectiveBarcodeRecognition,
        ocr: ocrResult,
        barcode: barcodeResult,
        quality: quality,
        entities: entityResult,
        context: contextValidation,
      );

      final suggestions = config.flags.effectivePresentationSuggestions
          ? _buildSuggestions(
              intent: intentResult,
              category: categoryResult,
              entities: entityResult,
              imageQuality: quality,
              context: contextValidation,
              safety: safetyHint,
            )
          : const <CareUiSuggestion>[];

      final result = CareIntelligenceResult(
        status: status,
        jobId: jobId,
        scope: request.scope,
        durationMs: _elapsedMs(start),
        intentResult: intentResult,
        categoryResult: categoryResult,
        ocrResult: ocrResult,
        barcodeResult: barcodeResult,
        imageQuality: quality,
        entityResult: entityResult,
        contextValidation: contextValidation,
        safetyHint: safetyHint,
        suggestions: suggestions,
        degradedCapabilities: degraded,
        fromDuplicateCache: fromCache,
      );

      _emitTelemetry('analyzeImage', result, fromCache: fromCache);
      return result;
    } catch (e) {
      return _errorResult(
        jobId,
        request.scope,
        start,
        AnalysisStatus.error,
        SensitiveDataGuard.redactForLogging(e.toString()),
      );
    } finally {
      _activeTokens.remove(jobId);
      _activeScopes.remove(jobId);
    }
  }

  /// Analyzes a PDF or image document under the authenticated session.
  Future<CareIntelligenceResult> analyzeDocument(
    CareDocumentAnalysisRequest request,
  ) async {
    final start = _clock();
    final jobId = _nextJobId();
    final token =
        request.cancellationToken ?? CareCancellationToken(jobId: jobId);

    if (_sharedMl.isDisposed || token.isCancelled) {
      return _cancelledResult(jobId, request.scope, start);
    }
    if (!_sharedMl.sessionManager.isScopeAuthorized(request.scope)) {
      return _rejectedScopeResult(jobId, request.scope, start);
    }

    if (!config.flags.masterEnabled) {
      return CareIntelligenceResult(
        status: AnalysisStatus.modelUnavailable,
        jobId: jobId,
        scope: request.scope,
        durationMs: _elapsedMs(start),
        degradedCapabilities: const ['master_intelligence_disabled'],
        suggestions: _buildDisabledSuggestions(
          const SafetyEscalationHint.none(),
        ),
      );
    }

    final mime = request.mimeType.toLowerCase();
    if (mime.startsWith('image/')) {
      return analyzeImage(
        CareImageAnalysisRequest(
          scope: request.scope,
          filePath: request.filePath,
          bytes: request.bytes,
          mimeType: request.mimeType,
          filename: request.filename,
          validateContext: request.validateContext,
          cancellationToken: token,
          explicitSelectedEntityId: request.explicitSelectedEntityId,
          explicitSelectedEntityType: request.explicitSelectedEntityType,
        ),
      );
    }

    if (mime != 'application/pdf') {
      return CareIntelligenceResult(
        status: AnalysisStatus.unsupportedInput,
        jobId: jobId,
        scope: request.scope,
        durationMs: _elapsedMs(start),
        suggestions: const [
          CareUiSuggestion(
            actionType: CareSuggestionActionType.unsupportedDocumentFallback,
            title: 'Document not supported for on-device extraction',
            message:
                'You can still attach this file or enter your order/invoice details manually.',
          ),
          CareUiSuggestion(
            actionType: CareSuggestionActionType.continueWithoutMl,
            title: 'Continue manually',
            message: 'Proceed without automated document extraction.',
          ),
        ],
        errorMessage: 'Unsupported document MIME type: ${request.mimeType}',
      );
    }

    Uint8List? pdfBytes = request.bytes;
    if (pdfBytes == null && request.filePath != null) {
      final f = File(request.filePath!);
      if (!await f.exists()) {
        return _errorResult(
          jobId,
          request.scope,
          start,
          AnalysisStatus.unsupportedInput,
          'PDF file does not exist.',
        );
      }
      final len = await f.length();
      if (len > config.limits.maxPdfBytes) {
        return _errorResult(
          jobId,
          request.scope,
          start,
          AnalysisStatus.unsupportedInput,
          'PDF exceeds ${config.limits.maxPdfBytes ~/ (1024 * 1024)} MiB analysis limit.',
        );
      }
      pdfBytes = await f.readAsBytes();
    } else if (pdfBytes != null &&
        pdfBytes.length > config.limits.maxPdfBytes) {
      return _errorResult(
        jobId,
        request.scope,
        start,
        AnalysisStatus.unsupportedInput,
        'PDF exceeds ${config.limits.maxPdfBytes ~/ (1024 * 1024)} MiB analysis limit.',
      );
    }

    if (pdfBytes == null || pdfBytes.isEmpty) {
      return _errorResult(
        jobId,
        request.scope,
        start,
        AnalysisStatus.unsupportedInput,
        'Empty PDF document.',
      );
    }

    _activeTokens[jobId] = token;
    _activeScopes[jobId] = request.scope;

    try {
      final pdfRes = await _sharedMl.pdfTextExtractor.extractText(
        pdfBytes,
        maxPages: config.limits.maxPdfPages,
        cancellationToken: token,
      );

      if (_isStaleOrCancelled(request.scope, token)) {
        return _cancelledResult(jobId, request.scope, start);
      }

      if (pdfRes.status == AnalysisStatus.unsupportedInput) {
        return CareIntelligenceResult(
          status: AnalysisStatus.unsupportedInput,
          jobId: jobId,
          scope: request.scope,
          durationMs: _elapsedMs(start),
          errorMessage: pdfRes.errorMessage,
          suggestions: [
            CareUiSuggestion(
              actionType: CareSuggestionActionType.unsupportedDocumentFallback,
              title: 'Unable to read PDF automatically',
              message:
                  pdfRes.errorMessage ??
                  'You can still upload the PDF or type the reference manually.',
            ),
          ],
        );
      }

      var combinedText = pdfRes.extractedText;
      final degraded = <String>[];

      if (pdfRes.isScannedPdf &&
          combinedText.isEmpty &&
          request.filePath != null &&
          _sharedMl.pdfPageRenderer != null &&
          await _sharedMl.pdfPageRenderer!.isSupported()) {
        final pageImages = await _sharedMl.pdfPageRenderer!
            .renderPagesToTempImages(
              request.filePath!,
              maxPages: config.limits.maxPdfPages,
              cancellationToken: token,
            );
        final pageTexts = <String>[];
        final deadline = start.add(config.limits.overallTimeout);
        try {
          for (final imgPath in pageImages) {
            if (_isStaleOrCancelled(request.scope, token)) {
              return _cancelledResult(jobId, request.scope, start);
            }
            final pageBytes = await File(imgPath).readAsBytes();
            final pageOut = await _sharedMl.processImage(
              scope: request.scope,
              bytes: pageBytes,
              originalFilePath: imgPath,
              originalExtension: '.png',
              mimeType: 'image/png',
              exifOrientationDegrees: 0,
              runQualityCheck: false,
              runOcr: true,
              runBarcode: false,
              includeDevanagari: config.flags.enableDevanagariOcr,
              overallDeadline: deadline,
              cancellationToken: token,
            );
            if (pageOut.ocr != null && pageOut.ocr!.fullText.isNotEmpty) {
              pageTexts.add(pageOut.ocr!.fullText);
            }
          }
        } finally {
          for (final imgPath in pageImages) {
            await _sharedMl.tempArtifactManager.deleteArtifact(imgPath);
          }
        }
        combinedText = pageTexts.join('\n').trim();
      } else if (pdfRes.isScannedPdf && combinedText.isEmpty) {
        degraded.add('scanned_pdf_ocr_renderer_unavailable');
        return CareIntelligenceResult(
          status: AnalysisStatus.partialResult,
          jobId: jobId,
          scope: request.scope,
          durationMs: _elapsedMs(start),
          degradedCapabilities: degraded,
          suggestions: const [
            CareUiSuggestion(
              actionType: CareSuggestionActionType.unsupportedDocumentFallback,
              title: 'Scanned PDF detected',
              message:
                  'This PDF appears to be scanned without embedded text. Please attach it directly or take a screenshot/photo of the invoice.',
            ),
            CareUiSuggestion(
              actionType: CareSuggestionActionType.continueWithoutMl,
              title: 'Continue manually',
              message: 'Submit without automated PDF extraction.',
            ),
          ],
        );
      }

      final entityResult = config.flags.effectiveEntityExtraction
          ? _entityExtractor.extract(text: combinedText)
          : null;
      final contextValidation =
          request.validateContext &&
              config.flags.effectiveContextValidation &&
              _contextValidationAdapter != null
          ? await validateCandidateContext(
              scope: request.scope,
              candidates: entityResult?.entities ?? const [],
              explicitSelectedEntityId: request.explicitSelectedEntityId,
              explicitSelectedEntityType: request.explicitSelectedEntityType,
              cancellationToken: token,
            )
          : null;

      if (_isStaleOrCancelled(request.scope, token)) {
        return _cancelledResult(jobId, request.scope, start);
      }

      final safetyHint = _safetyDetector.evaluate(
        ocrText: combinedText,
        hasExpiredDateCandidate: _hasPastExpiryCandidate(entityResult),
      );

      final ocrSynthesis = OcrRecognitionResult(
        status: AnalysisStatus.success,
        fullText: combinedText,
        blocks: const [],
        lines: const [],
        scriptsUsed: const [OcrScript.latin],
        documentTypeHint: OcrCoordinator.classifyDocumentType(combinedText),
        source: CandidateSource.pdfTextParser,
        confidence: const ConfidenceBreakdown(
          deterministicScore: 0.90,
          provenanceNote: 'Bounded PDF text stream parser',
        ),
      );

      return CareIntelligenceResult(
        status: combinedText.isEmpty
            ? AnalysisStatus.partialResult
            : AnalysisStatus.success,
        jobId: jobId,
        scope: request.scope,
        durationMs: _elapsedMs(start),
        ocrResult: ocrSynthesis,
        entityResult: entityResult,
        contextValidation: contextValidation,
        safetyHint: safetyHint,
        suggestions: _buildSuggestions(
          entities: entityResult,
          context: contextValidation,
          safety: safetyHint,
        ),
        degradedCapabilities: degraded,
      );
    } finally {
      _activeTokens.remove(jobId);
      _activeScopes.remove(jobId);
    }
  }

  Future<LanguageIdentificationResult> identifyLanguage(
    String text, {
    required CareSessionScope scope,
    CareCancellationToken? cancellationToken,
  }) {
    return _sharedMl.identifyLanguage(
      text: text,
      scope: scope,
      preferNativeMlKit: config.flags.preferMlKitLanguageId,
      cancellationToken: cancellationToken,
    );
  }

  Future<EntityExtractionResult> extractCandidateEntities({
    String? text,
    OcrRecognitionResult? ocrResult,
    required CareSessionScope scope,
    CareCancellationToken? cancellationToken,
  }) async {
    if (!_sharedMl.sessionManager.isScopeAuthorized(scope)) {
      return const EntityExtractionResult(
        status: AnalysisStatus.cancelled,
        entities: [],
        suppressedSensitiveCount: 0,
        errorMessage: 'Request scope is unbound or stale.',
      );
    }
    if (!config.flags.effectiveEntityExtraction) {
      return const EntityExtractionResult(
        status: AnalysisStatus.modelUnavailable,
        entities: [],
        suppressedSensitiveCount: 0,
        errorMessage: 'Entity extraction is disabled.',
      );
    }
    final extra = text != null
        ? await _extractOptionalAdapterEntities(text, cancellationToken)
        : const <CandidateEntity>[];
    if (!_sharedMl.sessionManager.isScopeAuthorized(scope) ||
        cancellationToken?.isCancelled == true) {
      return const EntityExtractionResult(
        status: AnalysisStatus.cancelled,
        entities: [],
        suppressedSensitiveCount: 0,
      );
    }
    return _entityExtractor.extract(
      text: text,
      ocrResult: ocrResult,
      additionalEntities: extra,
    );
  }

  Future<IntentSuggestionResult> suggestIntent(
    String text, {
    required CareSessionScope scope,
  }) async {
    if (!_sharedMl.sessionManager.isScopeAuthorized(scope)) {
      return IntentSuggestionResult(
        status: AnalysisStatus.cancelled,
        originalText: text,
        normalizedText: '',
        candidates: const [],
        hasMultipleIntents: false,
        isAmbiguous: false,
        negationDetected: false,
        errorMessage: 'Request scope is unbound or stale.',
      );
    }
    if (!config.flags.effectiveIntentSuggestions) {
      return IntentSuggestionResult(
        status: AnalysisStatus.modelUnavailable,
        originalText: text,
        normalizedText: '',
        candidates: const [],
        hasMultipleIntents: false,
        isAmbiguous: false,
        negationDetected: false,
        errorMessage: 'Intent suggestions are disabled.',
      );
    }
    return _intentEngine.suggestIntents(text);
  }

  CategorySuggestionResult suggestCategory(
    IntentSuggestionResult intentResult,
  ) {
    if (!config.flags.effectiveIntentSuggestions) {
      return const CategorySuggestionResult(
        status: AnalysisStatus.modelUnavailable,
        suggestions: [],
      );
    }
    return _intentEngine.suggestCategories(intentResult);
  }

  ImageQualityAssessment evaluateImageQuality(
    Uint8List bytes, {
    String? mimeType,
    int exifOrientationDegrees = 0,
    String? recognizedText,
  }) {
    if (!config.flags.effectiveImageQuality) {
      return const ImageQualityAssessment(
        status: AnalysisStatus.modelUnavailable,
        isAcceptableForOcr: true,
        issues: [],
        advisorySuggestions: [],
      );
    }
    return _imageQualityAnalyzer.analyzeBytes(
      bytes,
      mimeType: mimeType,
      exifOrientationDegrees: exifOrientationDegrees,
      recognizedText: recognizedText,
    );
  }

  Future<ContextValidationResult> validateCandidateContext({
    required CareSessionScope scope,
    required List<CandidateEntity> candidates,
    String? explicitSelectedEntityId,
    String? explicitSelectedEntityType,
    CareCancellationToken? cancellationToken,
  }) async {
    if (!_sharedMl.sessionManager.isScopeAuthorized(scope)) {
      return const ContextValidationResult(
        status: AnalysisStatus.cancelled,
        outcome: ContextValidationOutcome.accountSwitched,
        authoritativeContext: null,
        matches: [],
        rejectedForeignCount: 0,
        requiresCustomerSelection: false,
        advisoryMessage: 'Request scope no longer matches active session.',
      );
    }
    if (!config.flags.effectiveContextValidation) {
      return const ContextValidationResult(
        status: AnalysisStatus.modelUnavailable,
        outcome: ContextValidationOutcome.capabilityMissing,
        authoritativeContext: null,
        matches: [],
        rejectedForeignCount: 0,
        requiresCustomerSelection: false,
        missingCapabilityName: 'context_validation',
      );
    }
    if (_contextValidationAdapter == null) {
      return const ContextValidationResult(
        status: AnalysisStatus.partialResult,
        outcome: ContextValidationOutcome.capabilityMissing,
        authoritativeContext: null,
        matches: [],
        rejectedForeignCount: 0,
        requiresCustomerSelection: false,
        missingCapabilityName: 'context_validation_adapter',
      );
    }
    final result = await _contextValidationAdapter
        .validateCandidates(
          scope: scope,
          candidates: candidates,
          explicitSelectedEntityId: explicitSelectedEntityId,
          explicitSelectedEntityType: explicitSelectedEntityType,
          cancellationToken: cancellationToken,
        )
        .timeout(
          config.limits.contextValidationTimeout,
          onTimeout: () => const ContextValidationResult(
            status: AnalysisStatus.timeout,
            outcome: ContextValidationOutcome.capabilityMissing,
            authoritativeContext: null,
            matches: [],
            rejectedForeignCount: 0,
            requiresCustomerSelection: false,
            advisoryMessage: 'Context validation timed out.',
          ),
        );

    // Fence context response after async return in case logout/switch happened during fetch.
    if (!_sharedMl.sessionManager.isScopeAuthorized(scope) ||
        cancellationToken?.isCancelled == true) {
      return const ContextValidationResult(
        status: AnalysisStatus.cancelled,
        outcome: ContextValidationOutcome.accountSwitched,
        authoritativeContext: null,
        matches: [],
        rejectedForeignCount: 0,
        requiresCustomerSelection: false,
      );
    }
    return result;
  }

  void cancelAnalysis(String jobId, [String reason = 'Cancelled by caller']) {
    _activeTokens[jobId]?.cancel(reason);
  }

  Future<void> dispose() async {
    _cancelJobsForScope(reason: 'Coordinator disposed');
    if (_ownsSharedService) {
      await _sharedMl.dispose();
    }
  }

  // ==================== Internal Helpers ====================

  String _nextJobId() {
    _jobCounter += 1;
    return 'care_job_$_jobCounter';
  }

  int _elapsedMs(DateTime start) =>
      _clock().difference(start).inMilliseconds.clamp(0, 1 << 30);

  bool _isStaleOrCancelled(
    CareSessionScope jobScope,
    CareCancellationToken token,
  ) =>
      _sharedMl.isDisposed ||
      token.isCancelled ||
      !_sharedMl.sessionManager.isScopeAuthorized(jobScope);

  void _cancelJobsForScope({
    String? accountId,
    int? sessionEpoch,
    required String reason,
  }) {
    for (final entry in _activeTokens.entries) {
      final scope = _activeScopes[entry.key];
      if (accountId == null ||
          scope == null ||
          scope.accountId == accountId ||
          scope.sessionEpoch == sessionEpoch) {
        entry.value.cancel(reason);
      }
    }
  }

  String _textOptionsHash(CareSessionScope scope) {
    final f = config.flags;
    return 'l=${f.effectiveLanguageId ? 1 : 0}'
        ':ml=${f.preferMlKitLanguageId ? 1 : 0}'
        ':i=${f.effectiveIntentSuggestions ? 1 : 0}'
        ':e=${f.effectiveEntityExtraction ? 1 : 0}'
        ':loc=${scope.preferredLocale ?? ''}';
  }

  String _imageOptionsHash(CareImageAnalysisRequest req) {
    final f = config.flags;
    return 'q=${req.runQualityCheck && f.effectiveImageQuality ? 1 : 0}'
        ':o=${req.runOcr && f.effectiveOcr ? 1 : 0}'
        ':dev=${f.enableDevanagariOcr ? 1 : 0}'
        ':b=${req.runBarcode && f.effectiveBarcodeRecognition ? 1 : 0}'
        ':e=${f.effectiveEntityExtraction ? 1 : 0}'
        ':rot=${req.exifOrientationDegrees}'
        ':max=${config.limits.maxImageDimensionPx}';
  }

  Future<List<CandidateEntity>> _extractOptionalAdapterEntities(
    String text,
    CareCancellationToken? token,
  ) async {
    if (!await _sharedMl.entityAdapter.isAvailable()) return const [];
    return _sharedMl.entityAdapter.extractAdditionalCandidates(
      text,
      cancellationToken: token,
    );
  }

  List<CandidateEntity> _barcodesToCandidateEntities(
    BarcodeAnalysisResult? barcodeResult,
  ) {
    if (barcodeResult == null) return const [];
    final out = <CandidateEntity>[];
    for (final b in barcodeResult.barcodes) {
      if (b.safetyClassification ==
          BarcodeSafetyClassification.productIdentifierCandidate) {
        out.add(
          CandidateEntity(
            entityType: CareEntityType.sku,
            originalText: b.rawValue,
            normalizedValue: b.normalizedValue,
            source: CandidateSource.mlKitBarcodeScanning,
            extractionMethod: b.checkDigitValid == true
                ? ExtractionMethod.checkDigitValidated
                : ExtractionMethod.nativeMlKit,
            validationStatus: b.validationStatus,
            confidence: b.confidence,
            boundingBox: b.boundingBox,
          ),
        );
      } else if (b.safetyClassification ==
              BarcodeSafetyClassification.trackingIdentifierCandidate &&
          RegExp(r'\d{3,}').hasMatch(b.normalizedValue)) {
        out.add(
          CandidateEntity(
            entityType: CareEntityType.awbTrackingRef,
            originalText: b.rawValue,
            normalizedValue: b.normalizedValue,
            source: CandidateSource.mlKitBarcodeScanning,
            extractionMethod: ExtractionMethod.nativeMlKit,
            validationStatus: b.validationStatus,
            confidence: b.confidence,
            boundingBox: b.boundingBox,
          ),
        );
      }
    }
    return out;
  }

  bool _hasPastExpiryCandidate(EntityExtractionResult? entities) {
    if (entities == null) return false;
    final now = _clock().toUtc();
    for (final e in entities.ofType(CareEntityType.expiryDate)) {
      if (e.datePrecision == DatePrecision.exactDay) {
        final parsed = DateTime.tryParse(e.normalizedValue);
        if (parsed != null &&
            parsed.isBefore(DateTime.utc(now.year, now.month, now.day))) {
          return true;
        }
      }
    }
    return false;
  }

  /// Truthful composite status for text analysis: never reports SUCCESS when
  /// requested recognition stages failed, timed out, or were unavailable.
  AnalysisStatus _deriveCompositeTextStatus({
    LanguageIdentificationResult? langResult,
    IntentSuggestionResult? intentResult,
    EntityExtractionResult? entityResult,
    ContextValidationResult? contextValidation,
    required SafetyEscalationHint safetyHint,
    required bool langRequested,
  }) {
    if (langResult?.status == AnalysisStatus.cancelled ||
        contextValidation?.status == AnalysisStatus.cancelled) {
      return AnalysisStatus.cancelled;
    }
    if (contextValidation?.outcome ==
        ContextValidationOutcome.foreignAccountRejected) {
      return AnalysisStatus.error;
    }

    final langFailed =
        langRequested &&
        langResult != null &&
        (langResult.status == AnalysisStatus.timeout ||
            langResult.status == AnalysisStatus.modelUnavailable ||
            langResult.status == AnalysisStatus.error);
    final hasOtherUsable =
        (intentResult != null && intentResult.candidates.isNotEmpty) ||
        (entityResult != null && entityResult.entities.isNotEmpty) ||
        safetyHint.triggered;

    if (langFailed) {
      if (!hasOtherUsable) {
        return langResult.status;
      }
      return AnalysisStatus.partialResult;
    }

    if (langResult?.status == AnalysisStatus.unsupportedInput &&
        (intentResult?.candidates.isEmpty ?? true) &&
        (entityResult?.entities.isEmpty ?? true) &&
        !safetyHint.triggered) {
      return AnalysisStatus.unsupportedInput;
    }

    if (contextValidation?.status == AnalysisStatus.timeout) {
      return AnalysisStatus.partialResult;
    }

    if ((intentResult?.isAmbiguous ?? false) ||
        (entityResult?.hasAmbiguousDates ?? false) ||
        (entityResult?.hasMultipleOrderCandidates ?? false) ||
        (contextValidation?.requiresCustomerSelection ?? false)) {
      return AnalysisStatus.ambiguous;
    }

    if (intentResult?.status == AnalysisStatus.lowConfidence &&
        !safetyHint.triggered) {
      return AnalysisStatus.lowConfidence;
    }
    return AnalysisStatus.success;
  }

  /// Truthful composite status for image analysis: one successful stage
  /// (e.g. deterministic safety or quality check) NEVER masks failed/timed-out
  /// requested OCR or barcode recognition as `SUCCESS`.
  AnalysisStatus _deriveCompositeImageStatus({
    required bool ocrRequested,
    required bool barcodeRequested,
    OcrRecognitionResult? ocr,
    BarcodeAnalysisResult? barcode,
    ImageQualityAssessment? quality,
    EntityExtractionResult? entities,
    ContextValidationResult? context,
  }) {
    if (ocr?.status == AnalysisStatus.cancelled ||
        barcode?.status == AnalysisStatus.cancelled ||
        context?.status == AnalysisStatus.cancelled) {
      return AnalysisStatus.cancelled;
    }
    if (context?.outcome == ContextValidationOutcome.foreignAccountRejected) {
      return AnalysisStatus.error;
    }

    final ocrOk =
        !ocrRequested ||
        (ocr != null &&
            (ocr.status == AnalysisStatus.success ||
                ocr.status == AnalysisStatus.lowConfidence));
    final ocrTimeout = ocrRequested && ocr?.status == AnalysisStatus.timeout;
    final ocrUnavailable =
        ocrRequested &&
        (ocr == null || ocr.status == AnalysisStatus.modelUnavailable);
    final ocrError = ocrRequested && ocr?.status == AnalysisStatus.error;
    final ocrPartial =
        ocrRequested &&
        (ocr?.status == AnalysisStatus.partialResult ||
            (ocr?.unavailableScripts.isNotEmpty ?? false));

    final barOk =
        !barcodeRequested ||
        (barcode != null &&
            (barcode.status == AnalysisStatus.success ||
                barcode.status == AnalysisStatus.lowConfidence));
    final barTimeout =
        barcodeRequested && barcode?.status == AnalysisStatus.timeout;
    final barUnavailable =
        barcodeRequested &&
        (barcode == null || barcode.status == AnalysisStatus.modelUnavailable);
    final barError =
        barcodeRequested && barcode?.status == AnalysisStatus.error;

    final anyStageTimedOut = ocrTimeout || barTimeout;
    final anyStageUnavailable = ocrUnavailable || barUnavailable;
    final anyStageErrored = ocrError || barError;

    // If ALL requested recognition stages failed / unavailable / timed out:
    final noRecognitionSucceeded =
        (ocrRequested && !ocrOk) && (!barcodeRequested || !barOk) ||
        (barcodeRequested && !barOk && !ocrRequested);

    if (noRecognitionSucceeded) {
      if (anyStageTimedOut) return AnalysisStatus.timeout;
      if (anyStageUnavailable) return AnalysisStatus.modelUnavailable;
      if (anyStageErrored) return AnalysisStatus.error;
    }

    if (anyStageTimedOut ||
        anyStageUnavailable ||
        anyStageErrored ||
        ocrPartial ||
        context?.status == AnalysisStatus.timeout ||
        (quality != null && !quality.isAcceptableForOcr)) {
      return AnalysisStatus.partialResult;
    }

    if ((entities?.hasAmbiguousDates ?? false) ||
        (entities?.hasMultipleExpiryCandidates ?? false) ||
        (entities?.hasMultipleOrderCandidates ?? false) ||
        (context?.requiresCustomerSelection ?? false)) {
      return AnalysisStatus.ambiguous;
    }

    if ((ocr?.fullText.trim().isEmpty ?? true) &&
        (barcode?.barcodes.isEmpty ?? true)) {
      return AnalysisStatus.lowConfidence;
    }

    return AnalysisStatus.success;
  }

  List<CareUiSuggestion> _buildDisabledSuggestions(
    SafetyEscalationHint safety,
  ) {
    return [
      if (safety.triggered)
        CareUiSuggestion(
          actionType: CareSuggestionActionType.escalateSafetyPriority,
          title: 'Urgent safety support recommended',
          message:
              'Your message may indicate a product safety concern. Use the urgent safety flow immediately.',
          candidateOptions: safety.matchedSignals,
        ),
      const CareUiSuggestion(
        actionType: CareSuggestionActionType.continueWithoutMl,
        title: 'Continue with standard Customer Care',
        message: 'Choose an issue category or describe your issue directly.',
      ),
    ];
  }

  List<CareUiSuggestion> _buildSuggestions({
    LanguageIdentificationResult? language,
    IntentSuggestionResult? intent,
    CategorySuggestionResult? category,
    EntityExtractionResult? entities,
    ImageQualityAssessment? imageQuality,
    ContextValidationResult? context,
    SafetyEscalationHint safety = const SafetyEscalationHint.none(),
  }) {
    final list = <CareUiSuggestion>[];

    if (safety.triggered) {
      list.add(
        CareUiSuggestion(
          actionType: CareSuggestionActionType.escalateSafetyPriority,
          title: 'Priority Safety Support (P0)',
          message:
              'Detected a potential food safety or health concern. ${safety.medicalDisclaimer}',
          candidateOptions: safety.matchedSignals,
        ),
      );
    }

    if (imageQuality != null && imageQuality.advisorySuggestions.isNotEmpty) {
      list.add(
        CareUiSuggestion(
          actionType: CareSuggestionActionType.retakeImageAdvisory,
          title: 'Photo clarity tip (optional)',
          message: imageQuality.advisorySuggestions.first,
          candidateOptions: imageQuality.advisorySuggestions,
        ),
      );
    }

    if (context != null &&
        context.outcome == ContextValidationOutcome.conflictingContext &&
        context.matches.isNotEmpty) {
      list.add(
        CareUiSuggestion(
          actionType: CareSuggestionActionType.selectMatchingOrder,
          title: 'Confirm which order needs help',
          message:
              context.conflictDetails ??
              'Your current screen order differs from the reference in your image.',
          candidateOptions: [
            if (context.authoritativeContext != null)
              context.authoritativeContext!.displayLabel,
            ...context.matches.map((m) => m.record.displayLabel),
          ],
        ),
      );
    } else if (context != null &&
        context.outcome == ContextValidationOutcome.multipleMatches) {
      list.add(
        CareUiSuggestion(
          actionType: CareSuggestionActionType.selectMatchingOrder,
          title: 'Multiple matching records found',
          message:
              'Please select the order or payment record you need help with.',
          candidateOptions: context.matches
              .map((m) => m.record.displayLabel)
              .toList(growable: false),
        ),
      );
    } else if (entities != null && entities.entities.isNotEmpty) {
      final orderOrPay = entities.entities
          .where(
            (e) =>
                e.entityType == CareEntityType.healthTribeOrderId ||
                e.entityType == CareEntityType.paymentId ||
                e.entityType == CareEntityType.utrReference ||
                e.entityType == CareEntityType.awbTrackingRef ||
                e.entityType == CareEntityType.invoiceNumber,
          )
          .toList(growable: false);

      if (orderOrPay.isNotEmpty) {
        final hasPayment = orderOrPay.any(
          (e) =>
              e.entityType == CareEntityType.paymentId ||
              e.entityType == CareEntityType.utrReference,
        );
        list.add(
          CareUiSuggestion(
            actionType: CareSuggestionActionType.confirmDetectedReference,
            title: hasPayment
                ? 'Confirm extracted payment reference'
                : 'Confirm detected reference',
            message: hasPayment
                ? 'Your image appears to contain a payment reference. Please confirm the extracted value.'
                : 'We found a reference in your input. Is this what you need help with?',
            candidateEntities: orderOrPay,
          ),
        );
      }

      final batchExpiry = entities.entities
          .where(
            (e) =>
                e.entityType == CareEntityType.batchLotNumber ||
                e.entityType == CareEntityType.expiryDate ||
                e.entityType == CareEntityType.manufacturingDate ||
                e.entityType == CareEntityType.bestBeforeInfo,
          )
          .toList(growable: false);
      if (batchExpiry.isNotEmpty) {
        list.add(
          CareUiSuggestion(
            actionType: CareSuggestionActionType.confirmBatchAndExpiry,
            title: entities.hasMultipleExpiryCandidates
                ? 'Select the correct expiry date'
                : 'Confirm product batch & dates',
            message: entities.hasMultipleExpiryCandidates
                ? 'We found multiple possible expiry dates. Select the correct one or enter it manually.'
                : 'Please verify the extracted batch and expiry details before submitting.',
            candidateEntities: batchExpiry,
          ),
        );
      }
    }

    if (category != null &&
        category.suggestions.isNotEmpty &&
        !safety.triggered) {
      list.add(
        CareUiSuggestion(
          actionType: CareSuggestionActionType.confirmCategorySuggestion,
          title: 'Suggested issue category',
          message:
              'Based on your message, this looks like "${category.suggestions.first.displayName}".',
          candidateOptions: category.suggestions
              .take(3)
              .map((s) => '${s.categoryCode}: ${s.displayName}')
              .toList(growable: false),
        ),
      );
    }

    if ((language?.clarificationPrompt != null) ||
        (intent?.isAmbiguous ?? false)) {
      list.add(
        CareUiSuggestion(
          actionType: CareSuggestionActionType.clarifyLanguageOrIntent,
          title: 'Clarify your request',
          message:
              language?.clarificationPrompt ??
              'Your message could match more than one option. Please choose what you would like to do.',
          candidateOptions: intent?.clarificationOptions ?? const [],
        ),
      );
    }

    list.add(
      const CareUiSuggestion(
        actionType: CareSuggestionActionType.continueWithoutMl,
        title: 'Continue without smart suggestions',
        message: 'Proceed directly with manual entry.',
      ),
    );

    return list;
  }

  CareIntelligenceResult _cancelledResult(
    String jobId,
    CareSessionScope scope,
    DateTime start,
  ) => CareIntelligenceResult(
    status: AnalysisStatus.cancelled,
    jobId: jobId,
    scope: scope,
    durationMs: _elapsedMs(start),
    errorMessage: 'Analysis cancelled or invalidated by session change.',
  );

  CareIntelligenceResult _rejectedScopeResult(
    String jobId,
    CareSessionScope scope,
    DateTime start,
  ) => CareIntelligenceResult(
    status: AnalysisStatus.cancelled,
    jobId: jobId,
    scope: scope,
    durationMs: _elapsedMs(start),
    errorMessage:
        'Session scope is unbound or does not match active host session.',
  );

  CareIntelligenceResult _errorResult(
    String jobId,
    CareSessionScope scope,
    DateTime start,
    AnalysisStatus status,
    String message,
  ) => CareIntelligenceResult(
    status: status,
    jobId: jobId,
    scope: scope,
    durationMs: _elapsedMs(start),
    errorMessage: SensitiveDataGuard.redactForLogging(message),
    suggestions: const [
      CareUiSuggestion(
        actionType: CareSuggestionActionType.continueWithoutMl,
        title: 'Continue manually',
        message: 'Smart analysis is unavailable right now.',
      ),
    ],
  );

  void _emitTelemetry(
    String operation,
    CareIntelligenceResult result, {
    required bool fromCache,
  }) {
    _sharedMl.emitTelemetry(
      operation: operation,
      status: result.status,
      durationMs: result.durationMs,
      scope: result.scope,
      fromCache: fromCache,
      degradedCapabilities: result.degradedCapabilities,
      metadata: {
        'intent_count': result.intentResult?.candidates.length ?? 0,
        'entity_count': result.entityResult?.entities.length ?? 0,
        'barcode_count': result.barcodeResult?.barcodes.length ?? 0,
        'safety_triggered': result.safetyHint.triggered,
      },
    );
  }
}
