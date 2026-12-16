import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../adapters/fallback/unavailable_adapters.dart';
import '../configuration/intelligence_config.dart';
import '../contracts/adapter_contracts.dart';
import '../contracts/speech_contract.dart';
import '../language/language_detector.dart';
import '../models/analysis_status.dart';
import '../models/barcode_models.dart';
import '../models/confidence.dart';
import '../models/image_quality_models.dart';
import '../models/language_models.dart';
import '../models/ocr_models.dart';
import '../ocr/ocr_coordinator.dart';
import '../ocr/pdf_text_inspector.dart';
import '../privacy/sensitive_data_guard.dart';
import '../privacy/temp_artifact_manager.dart';
import '../telemetry/telemetry_sink.dart';
import 'authoritative_session_manager.dart';
import 'generic_entity_extractor.dart';
import 'shared_image_preprocessor.dart';

class SharedMlCapabilities {
  const SharedMlCapabilities({
    required this.languageIdAvailable,
    required this.latinOcrAvailable,
    required this.devanagariOcrAvailable,
    required this.barcodeAvailable,
    required this.speechToTextAvailable,
  });

  final bool languageIdAvailable;
  final bool latinOcrAvailable;
  final bool devanagariOcrAvailable;
  final bool barcodeAvailable;
  final bool speechToTextAvailable;

  Map<String, bool> toJson() => {
    'language_id': languageIdAvailable,
    'ocr_latin': latinOcrAvailable,
    'ocr_devanagari': devanagariOcrAvailable,
    'barcode': barcodeAvailable,
    'speech_to_text': speechToTextAvailable,
  };
}

class _SlotWaiter {
  _SlotWaiter({required this.completer, required this.deadline});
  final Completer<void> completer;
  final DateTime deadline;
  bool cancelled = false;
}

class _RecognitionCacheEntry {
  _RecognitionCacheEntry({required this.value, required this.expiresAt});
  final Object value;
  final DateTime expiresAt;
}

/// Shared Health Tribe on-device ML runtime intended for single-instance host
/// ownership (consumed by Customer Care, and reusable by Nutrition, Klik,
/// voice tracking, commerce, workouts, and health document features).
///
/// Enforces:
/// - Authoritative host session fencing (`AuthoritativeSessionManager`)
/// - True native resource slot accounting (a timed-out native call holds its
///   slot and temp-file lease until the native Future actually settles)
/// - Bounded wait queue respecting the overall request deadline
/// - Pure recognition caching ONLY (never caches authorization or context)
class SharedMlService {
  SharedMlService({
    CareIntelligenceConfig config = const CareIntelligenceConfig(),
    SharedRuntimeFlags sharedFlags = const SharedRuntimeFlags(),
    AuthoritativeSessionManager? sessionManager,
    LanguageIdentifierAdapter? languageAdapter,
    OcrAdapter? ocrAdapter,
    BarcodeScannerAdapter? barcodeAdapter,
    EntityExtractorAdapter? entityAdapter,
    PdfTextExtractorAdapter? pdfTextExtractor,
    PdfPageRendererAdapter? pdfPageRenderer,
    SpeechToTextAdapter? speechToTextAdapter,
    GenericEntityExtractor? genericEntityExtractor,
    CareTelemetrySink? telemetrySink,
    TempArtifactManager? tempArtifactManager,
    DateTime Function()? clock,
  }) : _config = config,
       _sharedFlags = sharedFlags,
       _sessionManager = sessionManager ?? AuthoritativeSessionManager(),
       _languageAdapter =
           languageAdapter ?? const UnavailableLanguageIdentifierAdapter(),
       _ocrAdapter = ocrAdapter ?? const UnavailableOcrAdapter(),
       _barcodeAdapter =
           barcodeAdapter ?? const UnavailableBarcodeScannerAdapter(),
       _entityAdapter =
           entityAdapter ?? const UnavailableEntityExtractorAdapter(),
       _pdfTextExtractor = pdfTextExtractor ?? const PdfTextInspector(),
       _pdfPageRenderer = pdfPageRenderer,
       _speechToTextAdapter = speechToTextAdapter,
       _genericEntityExtractor =
           genericEntityExtractor ?? const StandardGenericEntityExtractor(),
       _telemetrySink = telemetrySink ?? const NoOpTelemetrySink(),
       _tempArtifactManager =
           tempArtifactManager ??
           TempArtifactManager(ttl: config.limits.tempArtifactTtl),
       _clock = clock ?? DateTime.now {
    _languageDetector = CareLanguageDetector(nativeAdapter: _languageAdapter);
    _ocrCoordinator = OcrCoordinator(ocrAdapter: _ocrAdapter);
  }

  final CareIntelligenceConfig _config;
  final SharedRuntimeFlags _sharedFlags;
  final AuthoritativeSessionManager _sessionManager;
  final LanguageIdentifierAdapter _languageAdapter;
  final OcrAdapter _ocrAdapter;
  final BarcodeScannerAdapter _barcodeAdapter;
  final EntityExtractorAdapter _entityAdapter;
  final PdfTextExtractorAdapter _pdfTextExtractor;
  final PdfPageRendererAdapter? _pdfPageRenderer;
  final SpeechToTextAdapter? _speechToTextAdapter;
  final GenericEntityExtractor _genericEntityExtractor;
  final CareTelemetrySink _telemetrySink;
  final TempArtifactManager _tempArtifactManager;
  final DateTime Function() _clock;

  late final CareLanguageDetector _languageDetector;
  late final OcrCoordinator _ocrCoordinator;

  bool _disposed = false;
  int _inFlightNativeSlots = 0;
  int _peakObservedNativeSlots = 0;
  final Queue<_SlotWaiter> _slotWaiters = Queue<_SlotWaiter>();
  final LinkedHashMap<String, _RecognitionCacheEntry> _recognitionCache =
      LinkedHashMap<String, _RecognitionCacheEntry>();
  final Set<Future<void>> _pendingTempCleanups = {};

  CareIntelligenceConfig get config => _config;
  SharedRuntimeFlags get sharedFlags => _sharedFlags;
  AuthoritativeSessionManager get sessionManager => _sessionManager;
  GenericEntityExtractor get genericEntityExtractor => _genericEntityExtractor;
  SpeechToTextAdapter? get speechToTextAdapter => _speechToTextAdapter;
  TempArtifactManager get tempArtifactManager => _tempArtifactManager;
  CareTelemetrySink get telemetrySink => _telemetrySink;
  PdfTextExtractorAdapter get pdfTextExtractor => _pdfTextExtractor;
  PdfPageRendererAdapter? get pdfPageRenderer => _pdfPageRenderer;
  EntityExtractorAdapter get entityAdapter => _entityAdapter;

  /// Actual currently running native operations (including timed-out ones not yet settled).
  int get inFlightNativeOperationCount => _inFlightNativeSlots;
  int get peakObservedNativeOperationCount => _peakObservedNativeSlots;
  int get queuedWaiterCount => _slotWaiters.length;
  int get recognitionCacheSize => _recognitionCache.length;
  bool get isDisposed => _disposed;

  /// Privileged lifecycle binding called ONLY by host authentication state.
  Future<void> setAuthenticatedSession(CareSessionScope scope) async {
    final prev = _sessionManager.activeScope;
    final rotated = _sessionManager.setAuthenticatedSession(scope);
    if (rotated && prev != null) {
      await _purgeSessionResources(
        accountId: prev.accountId,
        sessionEpoch: prev.sessionEpoch,
      );
    }
  }

  /// Privileged lifecycle logout / forced invalidation.
  Future<void> clearAuthenticatedSession({
    String? accountId,
    int? sessionEpoch,
  }) async {
    final prev = _sessionManager.activeScope;
    _sessionManager.clearSession(
      expectedAccountId: accountId,
      expectedEpoch: sessionEpoch,
    );
    await _purgeSessionResources(
      accountId: accountId ?? prev?.accountId,
      sessionEpoch: sessionEpoch ?? prev?.sessionEpoch,
    );
  }

  Future<SharedMlCapabilities> detectCapabilities() async {
    if (_disposed || !_sharedFlags.sharedServicesEnabled) {
      return const SharedMlCapabilities(
        languageIdAvailable: false,
        latinOcrAvailable: false,
        devanagariOcrAvailable: false,
        barcodeAvailable: false,
        speechToTextAvailable: false,
      );
    }
    return SharedMlCapabilities(
      languageIdAvailable:
          _sharedFlags.effectiveLanguageId &&
          await _languageAdapter.isAvailable(),
      latinOcrAvailable:
          _sharedFlags.effectiveOcr &&
          await _ocrAdapter.isScriptAvailable(OcrScript.latin),
      devanagariOcrAvailable:
          _sharedFlags.effectiveOcr &&
          await _ocrAdapter.isScriptAvailable(OcrScript.devanagari),
      barcodeAvailable:
          _sharedFlags.effectiveBarcodeRecognition &&
          await _barcodeAdapter.isAvailable(),
      speechToTextAvailable:
          _sharedFlags.effectiveSpeechToText &&
          _speechToTextAdapter != null &&
          await _speechToTextAdapter.isAvailable(),
    );
  }

  /// Shared Language Identification fenced by authoritative session scope.
  Future<LanguageIdentificationResult> identifyLanguage({
    required String text,
    required CareSessionScope scope,
    required bool preferNativeMlKit,
    CareCancellationToken? cancellationToken,
  }) async {
    if (_disposed || cancellationToken?.isCancelled == true) {
      return _cancelledLanguage(text, scope);
    }
    if (!_sessionManager.isScopeAuthorized(scope)) {
      return _rejectedScopeLanguage(text, scope);
    }
    if (!_sharedFlags.effectiveLanguageId) {
      return LanguageIdentificationResult(
        status: AnalysisStatus.modelUnavailable,
        originalText: text,
        normalizedText: '',
        primaryCategory: CareLanguageCategory.unknown,
        candidates: const [],
        hasDevanagariScript: false,
        hasLatinScript: false,
        hasUnsupportedScript: false,
        authoritativePreferencePreserved: true,
        authoritativeLocale: scope.preferredLocale,
        errorMessage: 'Language identification is disabled.',
      );
    }

    final optHash =
        'lang:${preferNativeMlKit ? 1 : 0}:${scope.preferredLocale ?? ''}';
    final cacheKey = _buildRecognitionCacheKey(
      scope: scope,
      operation: 'lang',
      optionsHash: optHash,
      inputHash: sha256.convert(text.codeUnits).toString(),
    );
    final cached = _getCached<LanguageIdentificationResult>(cacheKey);
    if (cached != null) {
      return cached;
    }

    final deadline = _clock().add(_config.limits.languageTimeout);
    final slotAcquired = await _acquireNativeSlot(deadline, cancellationToken);
    if (!slotAcquired) {
      if (cancellationToken?.isCancelled == true ||
          !_sessionManager.isScopeAuthorized(scope)) {
        return _cancelledLanguage(text, scope);
      }
      return LanguageIdentificationResult(
        status: AnalysisStatus.timeout,
        originalText: text,
        normalizedText: '',
        primaryCategory: CareLanguageCategory.unknown,
        candidates: const [],
        hasDevanagariScript: false,
        hasLatinScript: false,
        hasUnsupportedScript: false,
        authoritativePreferencePreserved: true,
        authoritativeLocale: scope.preferredLocale,
        errorMessage: 'Language identification queue wait timed out.',
      );
    }

    final nativeFuture = _languageDetector.identify(
      text,
      authoritativeLocale: scope.preferredLocale,
      preferNativeMlKit: preferNativeMlKit,
      cancellationToken: cancellationToken,
    );
    unawaited(
      nativeFuture.then(
        (_) => _releaseNativeSlot(),
        onError: (_) => _releaseNativeSlot(),
      ),
    );

    final remaining = deadline.difference(_clock());
    if (remaining <= Duration.zero) {
      return _timeoutLanguage(text, scope);
    }

    final result = await nativeFuture.timeout(
      remaining,
      onTimeout: () => _timeoutLanguage(text, scope),
    );

    // Late-result fencing: never return/cache if session rotated or cancelled.
    if (_disposed ||
        cancellationToken?.isCancelled == true ||
        !_sessionManager.isScopeAuthorized(scope)) {
      return _cancelledLanguage(text, scope);
    }

    if (result.status == AnalysisStatus.success) {
      _putCached(cacheKey, result);
    }
    return result;
  }

  /// Runs single-decode image preprocessing + optional OCR & Barcode recognition.
  ///
  /// Temp files used by native recognizers are leased and released ONLY when
  /// the underlying native Future settles, preventing unlink-while-reading on timeout.
  Future<
    ({
      PreprocessedImageOutput preprocessed,
      OcrRecognitionResult? ocr,
      BarcodeAnalysisResult? barcode,
    })
  >
  processImage({
    required CareSessionScope scope,
    required Uint8List bytes,
    required String? originalFilePath,
    required String? originalExtension,
    required String? mimeType,
    required int exifOrientationDegrees,
    required bool runQualityCheck,
    required bool runOcr,
    required bool runBarcode,
    required bool includeDevanagari,
    required DateTime overallDeadline,
    CareCancellationToken? cancellationToken,
  }) async {
    final pre = await SharedImagePreprocessor.inspectAndPrepare(
      bytes: bytes,
      config: _config,
      mimeType: mimeType,
      exifOrientationDegrees: exifOrientationDegrees,
      evaluateQuality: runQualityCheck,
      prepareBoundedResize: runOcr || runBarcode,
    );

    if (pre.quality.issues.contains(ImageQualityIssue.corruptedFile) ||
        pre.quality.issues.contains(ImageQualityIssue.unsupportedFormat)) {
      return (preprocessed: pre, ocr: null, barcode: null);
    }

    if (_disposed ||
        cancellationToken?.isCancelled == true ||
        !_sessionManager.isScopeAuthorized(scope)) {
      return (preprocessed: pre, ocr: null, barcode: null);
    }

    if (!runOcr && !runBarcode) {
      return (preprocessed: pre, ocr: null, barcode: null);
    }

    String? tempPath;
    String effectivePath;
    if (pre.requiresTempFile && pre.resizedJpegBytes != null) {
      final f = await _tempArtifactManager.writeTempBytes(
        bytes: pre.resizedJpegBytes!,
        extension: 'jpg',
        accountId: scope.accountId,
        sessionEpoch: scope.sessionEpoch,
      );
      tempPath = f.path;
      effectivePath = f.path;
    } else if (originalFilePath != null && originalFilePath.isNotEmpty) {
      effectivePath = originalFilePath;
    } else {
      final ext = _inferSafeExtension(mimeType, originalExtension);
      final f = await _tempArtifactManager.writeTempBytes(
        bytes: bytes,
        extension: ext,
        accountId: scope.accountId,
        sessionEpoch: scope.sessionEpoch,
      );
      tempPath = f.path;
      effectivePath = f.path;
    }

    // Track outstanding native futures that read `tempPath` so cleanup waits
    // until all native readers have settled (even if our caller timed out early).
    final activeNativeFutures = <Future<Object?>>[];
    var settledNativeCount = 0;

    void trackNativeFuture(Future<Object?> future) {
      activeNativeFutures.add(future);
      unawaited(
        future.then(
          (_) => settledNativeCount++,
          onError: (_) => settledNativeCount++,
        ),
      );
    }

    try {
      OcrRecognitionResult? ocrRes;
      if (runOcr && _sharedFlags.effectiveOcr) {
        ocrRes = await _runOcrWithSlot(
          scope: scope,
          imagePath: effectivePath,
          includeDevanagari: includeDevanagari,
          rotationDegrees: exifOrientationDegrees,
          overallDeadline: overallDeadline,
          cancellationToken: cancellationToken,
          trackNativeFuture: trackNativeFuture,
        );
      }

      if (_disposed ||
          cancellationToken?.isCancelled == true ||
          !_sessionManager.isScopeAuthorized(scope)) {
        return (preprocessed: pre, ocr: ocrRes, barcode: null);
      }

      BarcodeAnalysisResult? barRes;
      if (runBarcode && _sharedFlags.effectiveBarcodeRecognition) {
        barRes = await _runBarcodeWithSlot(
          scope: scope,
          imagePath: effectivePath,
          overallDeadline: overallDeadline,
          cancellationToken: cancellationToken,
          trackNativeFuture: trackNativeFuture,
        );
      }

      return (preprocessed: pre, ocr: ocrRes, barcode: barRes);
    } finally {
      if (tempPath != null) {
        final pathToClean = tempPath;
        if (activeNativeFutures.isEmpty ||
            settledNativeCount == activeNativeFutures.length) {
          await _tempArtifactManager.deleteArtifact(pathToClean);
        } else {
          // Defer deletion until all timed-out/in-flight native recognizers finish reading.
          final cleanup = Future.wait(
            activeNativeFutures.map((f) => f.catchError((Object _) => null)),
          ).then((_) => _tempArtifactManager.deleteArtifact(pathToClean));
          _pendingTempCleanups.add(cleanup);
          unawaited(
            cleanup.whenComplete(() => _pendingTempCleanups.remove(cleanup)),
          );
        }
      }
    }
  }

  Future<OcrRecognitionResult> _runOcrWithSlot({
    required CareSessionScope scope,
    required String imagePath,
    required bool includeDevanagari,
    required int rotationDegrees,
    required DateTime overallDeadline,
    required void Function(Future<Object?>) trackNativeFuture,
    CareCancellationToken? cancellationToken,
  }) async {
    final stageDeadline = _minDeadline(
      overallDeadline,
      _clock().add(_config.limits.ocrTimeout),
    );
    final acquired = await _acquireNativeSlot(stageDeadline, cancellationToken);
    if (!acquired) {
      if (cancellationToken?.isCancelled == true ||
          !_sessionManager.isScopeAuthorized(scope)) {
        return const OcrRecognitionResult(
          status: AnalysisStatus.cancelled,
          fullText: '',
          blocks: [],
          lines: [],
          scriptsUsed: [],
          documentTypeHint: DocumentTypeHint.unknown,
          source: CandidateSource.mlKitTextRecognition,
          confidence: ConfidenceBreakdown(),
        );
      }
      return OcrRecognitionResult(
        status: AnalysisStatus.timeout,
        fullText: '',
        blocks: const [],
        lines: const [],
        scriptsUsed: const [],
        documentTypeHint: DocumentTypeHint.unknown,
        source: CandidateSource.mlKitTextRecognition,
        confidence: const ConfidenceBreakdown(),
        sourceOrientationDegrees: rotationDegrees,
        errorMessage: 'OCR queue wait exceeded deadline.',
      );
    }

    final nativeFuture = _ocrCoordinator.recognizeImage(
      imagePath: imagePath,
      includeDevanagari: includeDevanagari,
      rotationDegrees: rotationDegrees,
      cancellationToken: cancellationToken,
    );
    trackNativeFuture(nativeFuture);
    unawaited(
      nativeFuture.then(
        (_) => _releaseNativeSlot(),
        onError: (_) => _releaseNativeSlot(),
      ),
    );

    final remaining = stageDeadline.difference(_clock());
    if (remaining <= Duration.zero) {
      return OcrRecognitionResult(
        status: AnalysisStatus.timeout,
        fullText: '',
        blocks: const [],
        lines: const [],
        scriptsUsed: const [],
        documentTypeHint: DocumentTypeHint.unknown,
        source: CandidateSource.mlKitTextRecognition,
        confidence: const ConfidenceBreakdown(),
        sourceOrientationDegrees: rotationDegrees,
        errorMessage: 'OCR timed out.',
      );
    }

    final result = await nativeFuture.timeout(
      remaining,
      onTimeout: () => OcrRecognitionResult(
        status: AnalysisStatus.timeout,
        fullText: '',
        blocks: const [],
        lines: const [],
        scriptsUsed: const [],
        documentTypeHint: DocumentTypeHint.unknown,
        source: CandidateSource.mlKitTextRecognition,
        confidence: const ConfidenceBreakdown(),
        sourceOrientationDegrees: rotationDegrees,
        errorMessage: 'OCR recognition timed out.',
      ),
    );

    if (_disposed ||
        cancellationToken?.isCancelled == true ||
        !_sessionManager.isScopeAuthorized(scope)) {
      return const OcrRecognitionResult(
        status: AnalysisStatus.cancelled,
        fullText: '',
        blocks: [],
        lines: [],
        scriptsUsed: [],
        documentTypeHint: DocumentTypeHint.unknown,
        source: CandidateSource.mlKitTextRecognition,
        confidence: ConfidenceBreakdown(),
      );
    }
    return result;
  }

  Future<BarcodeAnalysisResult> _runBarcodeWithSlot({
    required CareSessionScope scope,
    required String imagePath,
    required DateTime overallDeadline,
    required void Function(Future<Object?>) trackNativeFuture,
    CareCancellationToken? cancellationToken,
  }) async {
    final stageDeadline = _minDeadline(
      overallDeadline,
      _clock().add(_config.limits.barcodeTimeout),
    );
    final acquired = await _acquireNativeSlot(stageDeadline, cancellationToken);
    if (!acquired) {
      if (cancellationToken?.isCancelled == true ||
          !_sessionManager.isScopeAuthorized(scope)) {
        return const BarcodeAnalysisResult(
          status: AnalysisStatus.cancelled,
          barcodes: [],
        );
      }
      return const BarcodeAnalysisResult(
        status: AnalysisStatus.timeout,
        barcodes: [],
        errorMessage: 'Barcode queue wait exceeded deadline.',
      );
    }

    final nativeFuture = _barcodeAdapter.scanImagePath(
      imagePath,
      cancellationToken: cancellationToken,
    );
    trackNativeFuture(nativeFuture);
    unawaited(
      nativeFuture.then(
        (_) => _releaseNativeSlot(),
        onError: (_) => _releaseNativeSlot(),
      ),
    );

    final remaining = stageDeadline.difference(_clock());
    if (remaining <= Duration.zero) {
      return const BarcodeAnalysisResult(
        status: AnalysisStatus.timeout,
        barcodes: [],
        errorMessage: 'Barcode scanning timed out.',
      );
    }

    final result = await nativeFuture.timeout(
      remaining,
      onTimeout: () => const BarcodeAnalysisResult(
        status: AnalysisStatus.timeout,
        barcodes: [],
        errorMessage: 'Barcode scanning timed out.',
      ),
    );

    if (_disposed ||
        cancellationToken?.isCancelled == true ||
        !_sessionManager.isScopeAuthorized(scope)) {
      return const BarcodeAnalysisResult(
        status: AnalysisStatus.cancelled,
        barcodes: [],
      );
    }
    return result;
  }

  /// Acquires a true native resource slot with bounded queue size & deadline.
  /// Timed-out native calls KEEP their slot occupied until they settle!
  Future<bool> _acquireNativeSlot(
    DateTime deadline,
    CareCancellationToken? token,
  ) async {
    if (_disposed || token?.isCancelled == true) return false;
    final maxSlots = _config.limits.maxConcurrentJobs;

    if (_inFlightNativeSlots < maxSlots) {
      _inFlightNativeSlots++;
      if (_inFlightNativeSlots > _peakObservedNativeSlots) {
        _peakObservedNativeSlots = _inFlightNativeSlots;
      }
      return true;
    }

    if (_slotWaiters.length >= _config.limits.maxQueuedJobs) {
      return false;
    }

    final remaining = deadline.difference(_clock());
    if (remaining <= Duration.zero) return false;

    final waiter = _SlotWaiter(
      completer: Completer<void>(),
      deadline: deadline,
    );
    _slotWaiters.addLast(waiter);

    Timer? timer;
    timer = Timer(remaining, () {
      if (!waiter.completer.isCompleted) {
        waiter.cancelled = true;
        _slotWaiters.remove(waiter);
        waiter.completer.complete();
      }
    });

    await waiter.completer.future;
    timer.cancel();

    if (_disposed ||
        waiter.cancelled ||
        token?.isCancelled == true ||
        _clock().isAfter(deadline)) {
      return false;
    }
    return true;
  }

  void _releaseNativeSlot() {
    while (_slotWaiters.isNotEmpty) {
      final next = _slotWaiters.removeFirst();
      if (next.cancelled ||
          _disposed ||
          _clock().isAfter(next.deadline) ||
          next.completer.isCompleted) {
        if (!next.completer.isCompleted) {
          next.cancelled = true;
          next.completer.complete();
        }
        continue;
      }
      // Transfer ownership of the active slot directly to the woken waiter.
      next.completer.complete();
      return;
    }
    if (_inFlightNativeSlots > 0) {
      _inFlightNativeSlots--;
    }
  }

  String _buildRecognitionCacheKey({
    required CareSessionScope scope,
    required String operation,
    required String optionsHash,
    required String inputHash,
  }) =>
      '${scope.accountId}::${scope.sessionEpoch}::$operation::$optionsHash::$inputHash';

  T? getRecognitionCache<T extends Object>({
    required CareSessionScope scope,
    required String operation,
    required String optionsHash,
    required String inputHash,
  }) {
    if (!_sessionManager.isScopeAuthorized(scope)) return null;
    final key = _buildRecognitionCacheKey(
      scope: scope,
      operation: operation,
      optionsHash: optionsHash,
      inputHash: inputHash,
    );
    return _getCached<T>(key);
  }

  void putRecognitionCache({
    required CareSessionScope scope,
    required String operation,
    required String optionsHash,
    required String inputHash,
    required Object value,
  }) {
    if (_disposed || !_sessionManager.isScopeAuthorized(scope)) return;
    final key = _buildRecognitionCacheKey(
      scope: scope,
      operation: operation,
      optionsHash: optionsHash,
      inputHash: inputHash,
    );
    _putCached(key, value);
  }

  T? _getCached<T extends Object>(String key) {
    final entry = _recognitionCache.remove(key);
    if (entry == null) return null;
    if (_clock().isAfter(entry.expiresAt)) {
      return null;
    }
    _recognitionCache[key] = entry;
    final val = entry.value;
    return val is T ? val : null;
  }

  void _putCached(String key, Object value) {
    _recognitionCache[key] = _RecognitionCacheEntry(
      value: value,
      expiresAt: _clock().add(_config.limits.recognitionCacheTtl),
    );
    while (_recognitionCache.length > _config.limits.duplicateCacheCapacity) {
      _recognitionCache.remove(_recognitionCache.keys.first);
    }
  }

  Future<void> _purgeSessionResources({
    String? accountId,
    int? sessionEpoch,
  }) async {
    if (accountId == null) {
      _recognitionCache.clear();
      await _tempArtifactManager.purgeAll();
    } else {
      final prefix = '$accountId::';
      _recognitionCache.removeWhere((k, _) => k.startsWith(prefix));
      await _tempArtifactManager.purgeForSession(
        accountId: accountId,
        sessionEpoch: sessionEpoch,
      );
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    _sessionManager.clearSession();
    while (_slotWaiters.isNotEmpty) {
      final w = _slotWaiters.removeFirst();
      w.cancelled = true;
      if (!w.completer.isCompleted) w.completer.complete();
    }
    _recognitionCache.clear();
    if (_pendingTempCleanups.isNotEmpty) {
      await Future.wait(
        List<Future<void>>.from(
          _pendingTempCleanups,
        ).map((f) => f.catchError((Object _) {})),
      ).timeout(const Duration(milliseconds: 200), onTimeout: () => const []);
    }
    await _tempArtifactManager.purgeAll();
    await _languageAdapter.dispose();
    await _ocrAdapter.dispose();
    await _barcodeAdapter.dispose();
    await _entityAdapter.dispose();
    await _speechToTextAdapter?.dispose();
  }

  static DateTime _minDeadline(DateTime a, DateTime b) => a.isBefore(b) ? a : b;

  static String _inferSafeExtension(String? mime, String? originalExt) {
    if (mime != null) {
      final m = mime.toLowerCase();
      if (m == 'image/png') return 'png';
      if (m == 'image/webp') return 'webp';
      if (m == 'image/jpeg' || m == 'image/jpg') return 'jpg';
    }
    if (originalExt != null && originalExt.isNotEmpty) {
      return originalExt.replaceAll('.', '');
    }
    return 'jpg';
  }

  static LanguageIdentificationResult _cancelledLanguage(
    String text,
    CareSessionScope scope,
  ) => LanguageIdentificationResult(
    status: AnalysisStatus.cancelled,
    originalText: text,
    normalizedText: '',
    primaryCategory: CareLanguageCategory.unknown,
    candidates: const [],
    hasDevanagariScript: false,
    hasLatinScript: false,
    hasUnsupportedScript: false,
    authoritativePreferencePreserved: true,
    authoritativeLocale: scope.preferredLocale,
  );

  static LanguageIdentificationResult _rejectedScopeLanguage(
    String text,
    CareSessionScope scope,
  ) => LanguageIdentificationResult(
    status: AnalysisStatus.cancelled,
    originalText: text,
    normalizedText: '',
    primaryCategory: CareLanguageCategory.unknown,
    candidates: const [],
    hasDevanagariScript: false,
    hasLatinScript: false,
    hasUnsupportedScript: false,
    authoritativePreferencePreserved: true,
    authoritativeLocale: scope.preferredLocale,
    errorMessage: 'Request scope is unbound or stale.',
  );

  static LanguageIdentificationResult _timeoutLanguage(
    String text,
    CareSessionScope scope,
  ) => LanguageIdentificationResult(
    status: AnalysisStatus.timeout,
    originalText: text,
    normalizedText: '',
    primaryCategory: CareLanguageCategory.unknown,
    candidates: const [],
    hasDevanagariScript: false,
    hasLatinScript: false,
    hasUnsupportedScript: false,
    authoritativePreferencePreserved: true,
    authoritativeLocale: scope.preferredLocale,
    errorMessage: 'Language identification timed out.',
  );

  void emitTelemetry({
    required String operation,
    required AnalysisStatus status,
    required int durationMs,
    required CareSessionScope scope,
    required bool fromCache,
    List<String> degradedCapabilities = const [],
    Map<String, Object?> metadata = const {},
  }) {
    if (!_sessionManager.isScopeAuthorized(scope)) return;
    _telemetrySink.record(
      CareTelemetryEvent(
        operation: operation,
        status: status,
        durationMs: durationMs,
        sessionEpoch: scope.sessionEpoch,
        fromCache: fromCache,
        degradedCapabilities: degradedCapabilities,
        metadata: {
          for (final e in metadata.entries)
            e.key: e.value is String
                ? SensitiveDataGuard.redactForLogging(e.value! as String)
                : e.value,
        },
      ),
    );
  }
}
