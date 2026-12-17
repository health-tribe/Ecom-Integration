import '../models/analysis_status.dart';
import '../models/barcode_models.dart';
import '../models/confidence.dart';

/// Phase ML-E barcode validation & safety classification.
///
/// Treats all decoded barcodes as untrusted candidates, validates GS1 check
/// digits where applicable, blocks UPI payment URIs and arbitrary external URLs,
/// and never uses a barcode alone as proof of batch, expiry, or authenticity.
class BarcodeSafetyValidator {
  const BarcodeSafetyValidator._();

  static CandidateBarcode evaluate({
    required String rawValue,
    required CareBarcodeFormat format,
    BoundingBox? boundingBox,
    double? nativeConfidence,
  }) {
    final trimmed = rawValue.trim();
    final lower = trimmed.toLowerCase();

    if (lower.startsWith('upi://') || lower.contains('upi://pay')) {
      return CandidateBarcode(
        rawValue: trimmed,
        normalizedValue: trimmed,
        format: format,
        safetyClassification: BarcodeSafetyClassification.upiPaymentUriBlocked,
        validationStatus: ValidationStatus.unverified,
        confidence: ConfidenceBreakdown(
          nativeModelConfidence: nativeConfidence,
          deterministicScore: 1.0,
          provenanceNote: 'Blocked UPI QR payment instruction',
        ),
        boundingBox: boundingBox,
        blockedActionReason:
            'UPI payment instructions embedded in QR codes are blocked.',
      );
    }

    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      return CandidateBarcode(
        rawValue: trimmed,
        normalizedValue: trimmed,
        format: format,
        safetyClassification: BarcodeSafetyClassification.externalUrlUntrusted,
        validationStatus: ValidationStatus.unverified,
        confidence: ConfidenceBreakdown(
          nativeModelConfidence: nativeConfidence,
          deterministicScore: 1.0,
          provenanceNote: 'Untrusted external URL in QR/barcode',
        ),
        boundingBox: boundingBox,
        blockedActionReason:
            'External URLs embedded in QR codes are never opened automatically.',
      );
    }

    if (format.supportsGs1CheckDigit) {
      final digits = trimmed.replaceAll(RegExp(r'\s+'), '');
      final expectedLen = switch (format) {
        CareBarcodeFormat.ean13 => 13,
        CareBarcodeFormat.ean8 => 8,
        CareBarcodeFormat.upcA => 12,
        CareBarcodeFormat.upcE => 8,
        _ => 0,
      };
      final isNumericAndLen =
          RegExp(r'^\d+$').hasMatch(digits) && digits.length == expectedLen;
      final checkValid = isNumericAndLen ? verifyGs1CheckDigit(digits) : false;

      return CandidateBarcode(
        rawValue: trimmed,
        normalizedValue: digits,
        format: format,
        safetyClassification:
            BarcodeSafetyClassification.productIdentifierCandidate,
        validationStatus: checkValid
            ? ValidationStatus.validFormat
            : ValidationStatus.invalidCheckDigit,
        checkDigitValid: checkValid,
        confidence: ConfidenceBreakdown(
          nativeModelConfidence: nativeConfidence,
          deterministicScore: checkValid ? 0.92 : 0.35,
          provenanceNote: checkValid
              ? 'GS1 Mod-10 check digit valid'
              : 'GS1 check digit mismatch',
        ),
        boundingBox: boundingBox,
      );
    }

    // Code 128 / Code 39 / ITF / PDF417 often encode courier AWBs or SKUs.
    final isTrackingLike =
        format == CareBarcodeFormat.code128 ||
        format == CareBarcodeFormat.code39 ||
        format == CareBarcodeFormat.itf;

    return CandidateBarcode(
      rawValue: trimmed,
      normalizedValue: trimmed.toUpperCase(),
      format: format,
      safetyClassification: isTrackingLike
          ? BarcodeSafetyClassification.trackingIdentifierCandidate
          : BarcodeSafetyClassification.rawUntrustedText,
      validationStatus: ValidationStatus.unverified,
      confidence: ConfidenceBreakdown(
        nativeModelConfidence: nativeConfidence,
        deterministicScore: 0.75,
        provenanceNote: 'Untrusted barcode candidate pending backend lookup',
      ),
      boundingBox: boundingBox,
    );
  }

  /// Validates standard GS1 Mod-10 check digit (EAN-13, EAN-8, UPC-A, UPC-E).
  static bool verifyGs1CheckDigit(String digits) {
    if (!RegExp(r'^\d{8,14}$').hasMatch(digits)) return false;
    final len = digits.length;
    final checkDigit = digits.codeUnitAt(len - 1) - 48;
    var sum = 0;
    // Iterate from rightmost data digit leftward; odd positions x3, even x1.
    var weightThree = true;
    for (var i = len - 2; i >= 0; i--) {
      final d = digits.codeUnitAt(i) - 48;
      sum += d * (weightThree ? 3 : 1);
      weightThree = !weightThree;
    }
    final computed = (10 - (sum % 10)) % 10;
    return computed == checkDigit;
  }
}
