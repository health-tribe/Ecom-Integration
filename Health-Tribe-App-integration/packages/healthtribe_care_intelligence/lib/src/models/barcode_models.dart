import 'analysis_status.dart';
import 'confidence.dart';

enum CareBarcodeFormat {
  ean13('EAN_13'),
  ean8('EAN_8'),
  upcA('UPC_A'),
  upcE('UPC_E'),
  code128('CODE_128'),
  code39('CODE_39'),
  qrCode('QR_CODE'),
  dataMatrix('DATA_MATRIX'),
  itf('ITF'),
  pdf417('PDF417'),
  aztec('AZTEC'),
  other('OTHER');

  const CareBarcodeFormat(this.wireValue);
  final String wireValue;

  bool get supportsGs1CheckDigit =>
      this == ean13 || this == ean8 || this == upcA || this == upcE;
}

enum BarcodeSafetyClassification {
  productIdentifierCandidate('PRODUCT_IDENTIFIER_CANDIDATE'),
  trackingIdentifierCandidate('TRACKING_IDENTIFIER_CANDIDATE'),
  externalUrlUntrusted('EXTERNAL_URL_UNTRUSTED'),
  upiPaymentUriBlocked('UPI_PAYMENT_URI_BLOCKED'),
  rawUntrustedText('RAW_UNTRUSTED_TEXT');

  const BarcodeSafetyClassification(this.wireValue);
  final String wireValue;
}

class CandidateBarcode {
  const CandidateBarcode({
    required this.rawValue,
    required this.normalizedValue,
    required this.format,
    required this.safetyClassification,
    required this.validationStatus,
    required this.confidence,
    this.checkDigitValid,
    this.boundingBox,
    this.blockedActionReason,
  });

  final String rawValue;
  final String normalizedValue;
  final CareBarcodeFormat format;
  final BarcodeSafetyClassification safetyClassification;
  final ValidationStatus validationStatus;
  final ConfidenceBreakdown confidence;
  final bool? checkDigitValid;
  final BoundingBox? boundingBox;
  final String? blockedActionReason;

  /// Barcodes alone NEVER prove batch, expiry, or product authenticity.
  bool get provesAuthenticityOrExpiry => false;

  Map<String, dynamic> toJson({bool redactPaymentUri = true}) => {
    'raw_value':
        redactPaymentUri &&
            safetyClassification ==
                BarcodeSafetyClassification.upiPaymentUriBlocked
        ? '[BLOCKED_UPI_QR]'
        : rawValue,
    'normalized_value':
        redactPaymentUri &&
            safetyClassification ==
                BarcodeSafetyClassification.upiPaymentUriBlocked
        ? '[BLOCKED_UPI_QR]'
        : normalizedValue,
    'format': format.wireValue,
    'safety_classification': safetyClassification.wireValue,
    'validation_status': validationStatus.wireValue,
    'check_digit_valid': checkDigitValid,
    'proves_authenticity_or_expiry': provesAuthenticityOrExpiry,
    if (blockedActionReason != null)
      'blocked_action_reason': blockedActionReason,
    if (boundingBox != null) 'bounding_box': boundingBox!.toJson(),
    'confidence': confidence.toJson(),
  };
}

class BarcodeAnalysisResult {
  const BarcodeAnalysisResult({
    required this.status,
    required this.barcodes,
    this.errorMessage,
  });

  final AnalysisStatus status;
  final List<CandidateBarcode> barcodes;
  final String? errorMessage;

  Map<String, dynamic> toJson() => {
    'status': status.wireValue,
    'barcode_count': barcodes.length,
    'barcodes': barcodes.map((b) => b.toJson()).toList(growable: false),
  };
}
