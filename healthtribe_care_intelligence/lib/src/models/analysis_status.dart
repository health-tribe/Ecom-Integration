/// Status codes returned by every Care Intelligence operation.
enum AnalysisStatus {
  success('SUCCESS'),
  partialResult('PARTIAL_RESULT'),
  lowConfidence('LOW_CONFIDENCE'),
  ambiguous('AMBIGUOUS'),
  unsupportedInput('UNSUPPORTED_INPUT'),
  modelUnavailable('MODEL_UNAVAILABLE'),
  permissionDenied('PERMISSION_DENIED'),
  cancelled('CANCELLED'),
  timeout('TIMEOUT'),
  error('ERROR');

  const AnalysisStatus(this.wireValue);
  final String wireValue;

  bool get isUsable =>
      this == AnalysisStatus.success ||
      this == AnalysisStatus.partialResult ||
      this == AnalysisStatus.lowConfidence ||
      this == AnalysisStatus.ambiguous;
}

/// Origin of a candidate prediction or extracted field.
enum CandidateSource {
  mlKitLanguageId('ML_KIT_LANGUAGE_ID'),
  mlKitTextRecognition('ML_KIT_TEXT_RECOGNITION'),
  mlKitBarcodeScanning('ML_KIT_BARCODE_SCANNING'),
  deterministicRule('DETERMINISTIC_RULE'),
  deterministicParser('DETERMINISTIC_PARSER'),
  pdfTextParser('PDF_TEXT_PARSER'),
  screenContext('SCREEN_CONTEXT'),
  sessionContext('SESSION_CONTEXT'),
  customerSelection('CUSTOMER_SELECTION'),
  authorizedRecord('AUTHORIZED_RECORD');

  const CandidateSource(this.wireValue);
  final String wireValue;
}

/// Method used to derive a candidate entity or classification.
enum ExtractionMethod {
  nativeMlKit('NATIVE_ML_KIT'),
  regexContextAnchored('REGEX_CONTEXT_ANCHORED'),
  lineProximityParser('LINE_PROXIMITY_PARSER'),
  lexicalRuleMatch('LEXICAL_RULE_MATCH'),
  checkDigitValidated('CHECK_DIGIT_VALIDATED'),
  pdfTextStream('PDF_TEXT_STREAM'),
  pixelMetrics('PIXEL_METRICS'),
  contextLookup('CONTEXT_LOOKUP');

  const ExtractionMethod(this.wireValue);
  final String wireValue;
}

/// Validation state of an extracted or matched candidate.
enum ValidationStatus {
  unverified('UNVERIFIED'),
  validFormat('VALID_FORMAT'),
  uncertain('UNCERTAIN'),
  invalidCheckDigit('INVALID_CHECK_DIGIT'),
  verifiedOwned('VERIFIED_OWNED'),
  unknownReference('UNKNOWN_REFERENCE'),
  ambiguousMultiple('AMBIGUOUS_MULTIPLE'),
  conflictingContext('CONFLICTING_CONTEXT'),
  foreignRejected('FOREIGN_REJECTED'),
  staleEpochRejected('STALE_EPOCH_REJECTED'),
  capabilityMissing('CAPABILITY_MISSING');

  const ValidationStatus(this.wireValue);
  final String wireValue;
}

/// Pixel bounding box preserved from OCR or barcode recognition.
class BoundingBox {
  const BoundingBox({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    this.rotationDegrees = 0,
  });

  final double left;
  final double top;
  final double right;
  final double bottom;
  final int rotationDegrees;

  double get width => (right - left).clamp(0, double.infinity);
  double get height => (bottom - top).clamp(0, double.infinity);
  double get area => width * height;

  /// Intersection-over-Union in [0.0, 1.0] for spatial deduplication.
  double iou(BoundingBox other) {
    final interLeft = left > other.left ? left : other.left;
    final interTop = top > other.top ? top : other.top;
    final interRight = right < other.right ? right : other.right;
    final interBottom = bottom < other.bottom ? bottom : other.bottom;
    if (interRight <= interLeft || interBottom <= interTop) return 0.0;
    final interArea = (interRight - interLeft) * (interBottom - interTop);
    final unionArea = area + other.area - interArea;
    if (unionArea <= 0) return 0.0;
    return interArea / unionArea;
  }

  Map<String, dynamic> toJson() => {
    'left': left,
    'top': top,
    'right': right,
    'bottom': bottom,
    'rotation_degrees': rotationDegrees,
  };
}
