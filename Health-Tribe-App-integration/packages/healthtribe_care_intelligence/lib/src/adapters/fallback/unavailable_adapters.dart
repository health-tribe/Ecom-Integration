import '../../contracts/adapter_contracts.dart';
import '../../models/analysis_status.dart';
import '../../models/barcode_models.dart';
import '../../models/confidence.dart';
import '../../models/entity_models.dart';
import '../../models/ocr_models.dart';

class UnavailableLanguageIdentifierAdapter
    implements LanguageIdentifierAdapter {
  const UnavailableLanguageIdentifierAdapter();

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<LanguageAdapterOutput> identifyPossibleLanguages(
    String text, {
    CareCancellationToken? cancellationToken,
  }) async => const LanguageAdapterOutput(
    status: AnalysisStatus.modelUnavailable,
    predictions: [],
    errorMessage: 'Native ML Kit Language ID is disabled or unavailable.',
  );

  @override
  Future<void> dispose() async {}
}

class UnavailableOcrAdapter implements OcrAdapter {
  const UnavailableOcrAdapter();

  @override
  Future<bool> isScriptAvailable(OcrScript script) async => false;

  @override
  Future<OcrRecognitionResult> recognizeImage({
    required String imagePath,
    required List<OcrScript> scripts,
    int rotationDegrees = 0,
    CareCancellationToken? cancellationToken,
  }) async => OcrRecognitionResult(
    status: AnalysisStatus.modelUnavailable,
    fullText: '',
    blocks: const [],
    lines: const [],
    scriptsUsed: const [],
    documentTypeHint: DocumentTypeHint.unknown,
    source: CandidateSource.mlKitTextRecognition,
    confidence: const ConfidenceBreakdown(
      provenanceNote: 'Native ML Kit OCR unavailable',
    ),
    sourceOrientationDegrees: rotationDegrees,
    unavailableScripts: scripts,
    errorMessage: 'Native ML Kit Text Recognition is unavailable.',
  );

  @override
  Future<void> dispose() async {}
}

class UnavailableBarcodeScannerAdapter implements BarcodeScannerAdapter {
  const UnavailableBarcodeScannerAdapter();

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<BarcodeAnalysisResult> scanImagePath(
    String imagePath, {
    CareCancellationToken? cancellationToken,
  }) async => const BarcodeAnalysisResult(
    status: AnalysisStatus.modelUnavailable,
    barcodes: [],
    errorMessage: 'Native ML Kit Barcode Scanning is unavailable.',
  );

  @override
  Future<void> dispose() async {}
}

class UnavailableEntityExtractorAdapter implements EntityExtractorAdapter {
  const UnavailableEntityExtractorAdapter();

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<List<CandidateEntity>> extractAdditionalCandidates(
    String text, {
    CareCancellationToken? cancellationToken,
  }) async => const [];

  @override
  Future<void> dispose() async {}
}
