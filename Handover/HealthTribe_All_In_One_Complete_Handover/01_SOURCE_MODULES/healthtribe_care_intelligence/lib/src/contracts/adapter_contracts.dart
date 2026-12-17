import '../models/analysis_status.dart';
import '../models/barcode_models.dart';
import '../models/confidence.dart';
import '../models/context_models.dart';
import '../models/entity_models.dart';
import '../models/ocr_models.dart';

class NativeLanguagePrediction {
  const NativeLanguagePrediction({
    required this.bcp47Tag,
    required this.confidence,
  });

  final String bcp47Tag;
  final double confidence;
}

class LanguageAdapterOutput {
  const LanguageAdapterOutput({
    required this.status,
    required this.predictions,
    this.errorMessage,
  });

  final AnalysisStatus status;
  final List<NativeLanguagePrediction> predictions;
  final String? errorMessage;
}

abstract class LanguageIdentifierAdapter {
  Future<bool> isAvailable();

  Future<LanguageAdapterOutput> identifyPossibleLanguages(
    String text, {
    CareCancellationToken? cancellationToken,
  });

  Future<void> dispose();
}

abstract class OcrAdapter {
  Future<bool> isScriptAvailable(OcrScript script);

  Future<OcrRecognitionResult> recognizeImage({
    required String imagePath,
    required List<OcrScript> scripts,
    int rotationDegrees = 0,
    CareCancellationToken? cancellationToken,
  });

  Future<void> dispose();
}

class PdfExtractionResult {
  const PdfExtractionResult({
    required this.status,
    required this.isScannedPdf,
    required this.pageCount,
    required this.extractedText,
    this.errorMessage,
  });

  final AnalysisStatus status;
  final bool isScannedPdf;
  final int pageCount;
  final String extractedText;
  final String? errorMessage;
}

abstract class PdfTextExtractorAdapter {
  Future<PdfExtractionResult> extractText(
    List<int> pdfBytes, {
    required int maxPages,
    CareCancellationToken? cancellationToken,
  });
}

/// Optional host-supplied PDF-to-image renderer when scanned PDFs require OCR.
abstract class PdfPageRendererAdapter {
  Future<bool> isSupported();

  Future<List<String>> renderPagesToTempImages(
    String pdfPath, {
    required int maxPages,
    CareCancellationToken? cancellationToken,
  });
}

abstract class BarcodeScannerAdapter {
  Future<bool> isAvailable();

  Future<BarcodeAnalysisResult> scanImagePath(
    String imagePath, {
    CareCancellationToken? cancellationToken,
  });

  Future<void> dispose();
}

/// Optional adapter for ML Kit or domain entity augmentation.
abstract class EntityExtractorAdapter {
  Future<bool> isAvailable();

  Future<List<CandidateEntity>> extractAdditionalCandidates(
    String text, {
    CareCancellationToken? cancellationToken,
  });

  Future<void> dispose();
}

/// Authorized backend/host context validator (Phase ML-G).
abstract class CareContextValidationAdapter {
  Future<ContextValidationResult> validateCandidates({
    required CareSessionScope scope,
    required List<CandidateEntity> candidates,
    String? explicitSelectedEntityId,
    String? explicitSelectedEntityType,
    CareCancellationToken? cancellationToken,
  });
}

enum CarePermissionStatus { granted, denied, permanentlyDenied, notRequired }

abstract class CarePermissionAdapter {
  Future<CarePermissionStatus> checkGalleryPermission();
  Future<CarePermissionStatus> requestGalleryPermission();
  Future<CarePermissionStatus> checkCameraPermission();
  Future<CarePermissionStatus> requestCameraPermission();
}
