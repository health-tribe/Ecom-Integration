import '../../barcode/barcode_analyzer.dart';
import '../../contracts/adapter_contracts.dart';
import '../../models/analysis_status.dart';
import '../../models/barcode_models.dart';
import '../../models/confidence.dart';
import '../../models/ocr_models.dart';

/// Deterministic / configurable fake adapters for pure-Dart unit, contract,
/// regression, and security testing without native platform channels.
class FakeLanguageIdentifierAdapter implements LanguageIdentifierAdapter {
  FakeLanguageIdentifierAdapter({
    this.available = true,
    this.responder,
    this.simulatedDelay = Duration.zero,
  });

  bool available;
  final Duration simulatedDelay;
  final LanguageAdapterOutput Function(String text)? responder;
  int callCount = 0;
  bool disposed = false;

  @override
  Future<bool> isAvailable() async => available && !disposed;

  @override
  Future<LanguageAdapterOutput> identifyPossibleLanguages(
    String text, {
    CareCancellationToken? cancellationToken,
  }) async {
    callCount++;
    if (simulatedDelay > Duration.zero) {
      await Future<void>.delayed(simulatedDelay);
    }
    if (cancellationToken?.isCancelled == true) {
      return const LanguageAdapterOutput(
        status: AnalysisStatus.cancelled,
        predictions: [],
      );
    }
    if (!available) {
      return const LanguageAdapterOutput(
        status: AnalysisStatus.modelUnavailable,
        predictions: [],
      );
    }
    if (responder != null) {
      return responder!(text);
    }
    return const LanguageAdapterOutput(
      status: AnalysisStatus.success,
      predictions: [NativeLanguagePrediction(bcp47Tag: 'en', confidence: 0.85)],
    );
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

class FakeOcrAdapter implements OcrAdapter {
  FakeOcrAdapter({
    this.availableScripts = const {OcrScript.latin, OcrScript.devanagari},
    this.linesByPath = const {},
    this.responder,
    this.simulatedDelay = Duration.zero,
  });

  final Set<OcrScript> availableScripts;
  final Map<String, List<OcrTextLine>> linesByPath;
  final OcrRecognitionResult Function(
    String imagePath,
    List<OcrScript> scripts,
    int rotationDegrees,
  )?
  responder;
  final Duration simulatedDelay;
  int callCount = 0;
  bool disposed = false;

  @override
  Future<bool> isScriptAvailable(OcrScript script) async =>
      !disposed && availableScripts.contains(script);

  @override
  Future<OcrRecognitionResult> recognizeImage({
    required String imagePath,
    required List<OcrScript> scripts,
    int rotationDegrees = 0,
    CareCancellationToken? cancellationToken,
  }) async {
    callCount++;
    if (simulatedDelay > Duration.zero) {
      await Future<void>.delayed(simulatedDelay);
    }
    if (cancellationToken?.isCancelled == true) {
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
    if (responder != null) {
      return responder!(imagePath, scripts, rotationDegrees);
    }
    final lines = linesByPath[imagePath] ?? const [];
    final text = lines.map((l) => l.text).join('\n');
    return OcrRecognitionResult(
      status: lines.isEmpty
          ? AnalysisStatus.lowConfidence
          : AnalysisStatus.success,
      fullText: text,
      blocks: lines.isEmpty
          ? const []
          : [
              OcrTextBlock(
                text: text,
                lines: lines,
                script:
                    scripts.contains(OcrScript.devanagari) &&
                        scripts.contains(OcrScript.latin)
                    ? OcrScript.mixed
                    : scripts.first,
              ),
            ],
      lines: lines,
      scriptsUsed: scripts,
      documentTypeHint: DocumentTypeHint.unknown,
      source: CandidateSource.mlKitTextRecognition,
      confidence: const ConfidenceBreakdown(
        nativeModelConfidence: null,
        provenanceNote: 'Fake OCR fixture',
      ),
      sourceOrientationDegrees: rotationDegrees,
    );
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

class FakeBarcodeScannerAdapter implements BarcodeScannerAdapter {
  FakeBarcodeScannerAdapter({
    this.available = true,
    this.barcodesByPath = const {},
  });

  bool available;
  final Map<String, List<({String raw, CareBarcodeFormat format})>>
  barcodesByPath;
  int callCount = 0;
  bool disposed = false;

  @override
  Future<bool> isAvailable() async => available && !disposed;

  @override
  Future<BarcodeAnalysisResult> scanImagePath(
    String imagePath, {
    CareCancellationToken? cancellationToken,
  }) async {
    callCount++;
    if (cancellationToken?.isCancelled == true) {
      return const BarcodeAnalysisResult(
        status: AnalysisStatus.cancelled,
        barcodes: [],
      );
    }
    if (!available) {
      return const BarcodeAnalysisResult(
        status: AnalysisStatus.modelUnavailable,
        barcodes: [],
      );
    }
    final items = barcodesByPath[imagePath] ?? const [];
    final evaluated = items
        .map(
          (item) => BarcodeSafetyValidator.evaluate(
            rawValue: item.raw,
            format: item.format,
          ),
        )
        .toList(growable: false);
    return BarcodeAnalysisResult(
      status: evaluated.isEmpty
          ? AnalysisStatus.lowConfidence
          : AnalysisStatus.success,
      barcodes: evaluated,
    );
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}
