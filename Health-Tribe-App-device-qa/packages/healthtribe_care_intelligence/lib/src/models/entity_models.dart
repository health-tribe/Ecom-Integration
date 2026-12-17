import 'analysis_status.dart';
import 'confidence.dart';

enum CareEntityType {
  healthTribeOrderId('HEALTH_TRIBE_ORDER_ID'),
  partnerOrderId('PARTNER_ORDER_ID'),
  shipmentId('SHIPMENT_ID'),
  awbTrackingRef('AWB_TRACKING_REF'),
  invoiceNumber('INVOICE_NUMBER'),
  paymentId('PAYMENT_ID'),
  refundId('REFUND_ID'),
  upiTransactionId('UPI_TRANSACTION_ID'),
  utrReference('UTR_REFERENCE'),
  rrnReference('RRN_REFERENCE'),
  transactionDate('TRANSACTION_DATE'),
  transactionAmount('TRANSACTION_AMOUNT'),
  currency('CURRENCY'),
  productName('PRODUCT_NAME'),
  sku('SKU'),
  brand('BRAND'),
  batchLotNumber('BATCH_LOT_NUMBER'),
  manufacturingDate('MANUFACTURING_DATE'),
  expiryDate('EXPIRY_DATE'),
  bestBeforeInfo('BEST_BEFORE_INFO'),
  appErrorCode('APP_ERROR_CODE'),
  supportTicketRef('SUPPORT_TICKET_REF'),
  callbackRef('CALLBACK_REF');

  const CareEntityType(this.wireValue);
  final String wireValue;

  bool get isSensitivePaymentRef =>
      this == CareEntityType.upiTransactionId ||
      this == CareEntityType.utrReference ||
      this == CareEntityType.rrnReference;
}

enum DatePrecision {
  exactDay,
  monthYear,
  bestBeforeDuration,
  ambiguousDayMonth,
}

class CandidateEntity {
  const CandidateEntity({
    required this.entityType,
    required this.originalText,
    required this.normalizedValue,
    required this.source,
    required this.extractionMethod,
    required this.validationStatus,
    required this.confidence,
    this.boundingBox,
    this.isAmbiguous = false,
    this.ambiguityReason,
    this.amountMinorUnits,
    this.currencyCode,
    this.datePrecision,
    this.redactedDisplay,
  });

  final CareEntityType entityType;
  final String originalText;
  final String normalizedValue;
  final CandidateSource source;
  final ExtractionMethod extractionMethod;
  final ValidationStatus validationStatus;
  final ConfidenceBreakdown confidence;
  final BoundingBox? boundingBox;
  final bool isAmbiguous;
  final String? ambiguityReason;

  /// Monetary values are represented strictly as integer minor units (e.g., paise).
  final int? amountMinorUnits;
  final String? currencyCode;
  final DatePrecision? datePrecision;

  /// Masked representation safe for logs/UI summaries when sensitive.
  final String? redactedDisplay;

  CandidateEntity copyWith({
    ValidationStatus? validationStatus,
    bool? isAmbiguous,
    String? ambiguityReason,
  }) => CandidateEntity(
    entityType: entityType,
    originalText: originalText,
    normalizedValue: normalizedValue,
    source: source,
    extractionMethod: extractionMethod,
    validationStatus: validationStatus ?? this.validationStatus,
    confidence: confidence,
    boundingBox: boundingBox,
    isAmbiguous: isAmbiguous ?? this.isAmbiguous,
    ambiguityReason: ambiguityReason ?? this.ambiguityReason,
    amountMinorUnits: amountMinorUnits,
    currencyCode: currencyCode,
    datePrecision: datePrecision,
    redactedDisplay: redactedDisplay,
  );

  Map<String, dynamic> toJson({bool redactSensitive = true}) => {
    'entity_type': entityType.wireValue,
    'original_text': redactSensitive && entityType.isSensitivePaymentRef
        ? (redactedDisplay ?? '***')
        : originalText,
    'normalized_value': redactSensitive && entityType.isSensitivePaymentRef
        ? (redactedDisplay ?? '***')
        : normalizedValue,
    'source': source.wireValue,
    'extraction_method': extractionMethod.wireValue,
    'validation_status': validationStatus.wireValue,
    'is_ambiguous': isAmbiguous,
    if (ambiguityReason != null) 'ambiguity_reason': ambiguityReason,
    if (amountMinorUnits != null) 'amount_minor_units': amountMinorUnits,
    if (currencyCode != null) 'currency_code': currencyCode,
    if (datePrecision != null) 'date_precision': datePrecision!.name,
    if (redactedDisplay != null) 'redacted_display': redactedDisplay,
    if (boundingBox != null) 'bounding_box': boundingBox!.toJson(),
    'confidence': confidence.toJson(),
  };
}

class EntityExtractionResult {
  const EntityExtractionResult({
    required this.status,
    required this.entities,
    required this.suppressedSensitiveCount,
    this.hasAmbiguousDates = false,
    this.hasMultipleExpiryCandidates = false,
    this.hasMultipleOrderCandidates = false,
    this.errorMessage,
  });

  final AnalysisStatus status;
  final List<CandidateEntity> entities;
  final int suppressedSensitiveCount;
  final bool hasAmbiguousDates;
  final bool hasMultipleExpiryCandidates;
  final bool hasMultipleOrderCandidates;
  final String? errorMessage;

  List<CandidateEntity> ofType(CareEntityType type) =>
      entities.where((e) => e.entityType == type).toList(growable: false);

  Map<String, dynamic> toJson({bool redactSensitive = true}) => {
    'status': status.wireValue,
    'entity_count': entities.length,
    'suppressed_sensitive_count': suppressedSensitiveCount,
    'has_ambiguous_dates': hasAmbiguousDates,
    'has_multiple_expiry_candidates': hasMultipleExpiryCandidates,
    'has_multiple_order_candidates': hasMultipleOrderCandidates,
    'entities': entities
        .map((e) => e.toJson(redactSensitive: redactSensitive))
        .toList(growable: false),
  };
}
