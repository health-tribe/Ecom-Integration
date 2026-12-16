import 'analysis_status.dart';
import 'confidence.dart';

enum OcrScript {
  latin('LATIN'),
  devanagari('DEVANAGARI'),
  mixed('MIXED');

  const OcrScript(this.wireValue);
  final String wireValue;
}

enum DocumentTypeHint {
  orderConfirmation('ORDER_CONFIRMATION'),
  paymentScreenshot('PAYMENT_SCREENSHOT'),
  upiReceipt('UPI_RECEIPT'),
  invoice('INVOICE'),
  courierLabel('COURIER_LABEL'),
  productPackaging('PRODUCT_PACKAGING'),
  expiryBatchLabel('EXPIRY_BATCH_LABEL'),
  appErrorScreenshot('APP_ERROR_SCREENSHOT'),
  unknown('UNKNOWN');

  const DocumentTypeHint(this.wireValue);
  final String wireValue;
}

class OcrTextLine {
  const OcrTextLine({
    required this.text,
    required this.script,
    this.boundingBox,
    this.nativeConfidence,
    this.recognizedLanguages = const [],
  });

  final String text;
  final OcrScript script;
  final BoundingBox? boundingBox;
  final double? nativeConfidence;
  final List<String> recognizedLanguages;

  Map<String, dynamic> toJson({bool includeText = false}) => {
    if (includeText) 'text': text,
    'script': script.wireValue,
    if (boundingBox != null) 'bounding_box': boundingBox!.toJson(),
    'native_confidence': nativeConfidence,
    'recognized_languages': recognizedLanguages,
  };
}

class OcrTextBlock {
  const OcrTextBlock({
    required this.text,
    required this.lines,
    required this.script,
    this.boundingBox,
    this.nativeConfidence,
  });

  final String text;
  final List<OcrTextLine> lines;
  final OcrScript script;
  final BoundingBox? boundingBox;
  final double? nativeConfidence;
}

class OcrRecognitionResult {
  const OcrRecognitionResult({
    required this.status,
    required this.fullText,
    required this.blocks,
    required this.lines,
    required this.scriptsUsed,
    required this.documentTypeHint,
    required this.source,
    required this.confidence,
    this.sourceOrientationDegrees = 0,
    this.imageWidth,
    this.imageHeight,
    this.deduplicatedLineCount = 0,
    this.unavailableScripts = const [],
    this.errorMessage,
  });

  final AnalysisStatus status;

  /// Complete recognized text kept in-memory only for entity parsing and
  /// NEVER persisted to analytics/logs by default.
  final String fullText;
  final List<OcrTextBlock> blocks;
  final List<OcrTextLine> lines;
  final List<OcrScript> scriptsUsed;
  final DocumentTypeHint documentTypeHint;
  final CandidateSource source;
  final ConfidenceBreakdown confidence;
  final int sourceOrientationDegrees;
  final int? imageWidth;
  final int? imageHeight;
  final int deduplicatedLineCount;
  final List<OcrScript> unavailableScripts;
  final String? errorMessage;

  Map<String, dynamic> toSafeSummaryJson() => {
    'status': status.wireValue,
    'line_count': lines.length,
    'block_count': blocks.length,
    'char_count': fullText.length,
    'scripts_used': scriptsUsed.map((s) => s.wireValue).toList(),
    'document_type_hint': documentTypeHint.wireValue,
    'source': source.wireValue,
    'confidence': confidence.toJson(),
    'source_orientation_degrees': sourceOrientationDegrees,
    'deduplicated_line_count': deduplicatedLineCount,
    'unavailable_scripts': unavailableScripts.map((s) => s.wireValue).toList(),
  };
}
