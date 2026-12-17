import '../models/analysis_status.dart';
import '../models/confidence.dart';
import '../models/entity_models.dart';
import '../models/ocr_models.dart';
import '../privacy/sensitive_data_guard.dart';

class _TextSegment {
  const _TextSegment(this.text, this.source, {this.boundingBox});

  final String text;
  final CandidateSource source;
  final BoundingBox? boundingBox;
}

/// Phase ML-D domain-specific Health Tribe entity extractor.
///
/// Extracts order, shipment, payment, refund, UPI/UTR/RRN, amount (minor units),
/// Indian dates, batch/lot, manufacturing/expiry/best-before, SKU, ticket,
/// callback, and app error references using context-anchored deterministic parsers.
class DomainEntityExtractor {
  const DomainEntityExtractor();

  // Order & Partner Order
  static final RegExp _htOrderCodeRe = RegExp(
    r'\b(HT-\d{8}-[A-Z0-9]{4,12}|HT-?\d{4,10}|ord[-_][A-Za-z0-9_-]{1,40})\b',
    caseSensitive: false,
  );
  static final RegExp _anchoredUuidOrderRe = RegExp(
    r'(?:order\s*(?:id|no|#|ref)?|ऑर्डर)\s*[:=\-#]?\s*([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\b',
    caseSensitive: false,
  );
  static final RegExp _shopifyOrderGidRe = RegExp(
    r'\b(gid://shopify/Order/\d+)\b',
  );
  static final RegExp _partnerOrderHashRe = RegExp(
    r'(?:partner\s*order|shopify\s*order|order\s*#)\s*[:=\-]?\s*(#?\d{4,8})\b',
    caseSensitive: false,
  );

  // Shipment & AWB
  static final RegExp _shipmentIdRe = RegExp(
    r'\b(ship[-_][A-Za-z0-9_-]{1,40}|gid://shopify/Fulfillment/\d+|previous-shipment)\b',
    caseSensitive: false,
  );
  static final RegExp _anchoredShipmentUuidRe = RegExp(
    r'(?:shipment\s*(?:id|no|#)?)\s*[:=\-#]?\s*([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\b',
    caseSensitive: false,
  );
  static final RegExp _awbAnchoredRe = RegExp(
    r'(?:awb|tracking(?:\s*(?:id|no|number|ref))?|waybill|docket|lr\s*no)\s*[:=\-#]?\s*([A-Z0-9][A-Z0-9\-]{5,24})\b',
    caseSensitive: false,
  );
  static final RegExp _htPreviewAwbRe = RegExp(
    r'\b(HT-PREVIEW-\d{3,12})\b',
    caseSensitive: false,
  );

  // Invoice
  static final RegExp _invoiceRe = RegExp(
    r'(?:tax\s*invoice|invoice\s*(?:no|number|id|#)?|inv\s*(?:no|#)|bill\s*(?:no|#))\s*[:=\-#]?\s*([A-Z0-9][A-Z0-9\/\-_]{3,28})\b',
    caseSensitive: false,
  );

  // Payment & Refund
  static final RegExp _paymentIdRe = RegExp(
    r'(?:\b(pay_[A-Za-z0-9]{4,32}|pay[-_][A-Za-z0-9_-]{1,32}|gid://shopify/OrderTransaction/\d+)\b|(?<!\w)(#PAY-\d{3,10})\b)',
  );
  static final RegExp _refundIdRe = RegExp(
    r'(?:\b(rfnd_[A-Za-z0-9]{4,32}|refund[-_][A-Za-z0-9_-]{1,32}|gid://shopify/(?:Refund|Return)/\d+)\b|(?<!\w)(#\d{3,8}-R\d+)\b)',
  );

  // UTR / RRN / UPI Txn ID — STRICTLY context-anchored (never bare 12-digit numbers)
  static final RegExp _utrRe = RegExp(
    r'(?:\butr\b(?:\s*(?:no|number|ref|id))?)\s*[:=\-#]?\s*([A-Z0-9]{10,24})\b',
    caseSensitive: false,
  );
  static final RegExp _rrnRe = RegExp(
    r'(?:\brrn\b(?:\s*(?:no|number|ref|id))?|retrieval\s*ref(?:erence)?\s*(?:no)?)\s*[:=\-#]?\s*(\d{12})\b',
    caseSensitive: false,
  );
  static final RegExp _upiTxnRe = RegExp(
    r'(?:upi\s*(?:txn|transaction|ref(?:erence)?)\s*(?:id|no|#)?|google\s*transaction\s*id)\s*[:=\-#]?\s*([A-Z0-9\/\-]{8,30})\b',
    caseSensitive: false,
  );

  // Amount & Currency
  static final RegExp _amountRe = RegExp(
    r'(?:(₹|INR|Rs\.?|USD|\$)\s*([0-9]{1,3}(?:,[0-9]{2,3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?))',
    caseSensitive: false,
  );

  // Product / SKU / Brand / Batch
  static final RegExp _skuRe = RegExp(
    r'(?:\bsku\b(?:\s*(?:id|code|#))?)\s*[:=\-#]?\s*([A-Z0-9][A-Z0-9\-_]{2,28})\b',
    caseSensitive: false,
  );
  static final RegExp _productAnchoredRe = RegExp(
    r'(?:product(?:\s*name)?|item(?:\s*name)?)\s*[:=\-]\s*([A-Za-z0-9][A-Za-z0-9\s\-&()]{2,50})',
    caseSensitive: false,
  );
  static final RegExp _brandAnchoredRe = RegExp(
    r'(?:brand|mfg\s*by|marketed\s*by)\s*[:=\-]\s*([A-Za-z][A-Za-z0-9\s\-&]{1,36})',
    caseSensitive: false,
  );
  static final RegExp _batchRe = RegExp(
    r'(?:batch(?:\s*(?:no|number|id))?|lot(?:\s*(?:no|number))?|b\.?\s*no\.?)\s*[:=\-#]?\s*([A-Z0-9][A-Z0-9\-\/]{2,20})\b',
    caseSensitive: false,
  );

  // Dates: Expiry vs MFG vs Best Before vs Transaction Date
  static final RegExp _expiryDateRe = RegExp(
    r'(?:\bexp(?:iry)?(?:\s*date)?|use\s*by|valid\s*upto)\s*[:=\-]?\s*(\d{4}[-/]\d{2}[-/]\d{2}|\d{1,2}[-/]\d{1,2}[-/]\d{2,4}|\d{1,2}\s+[A-Za-z]{3,9}\s+\d{2,4}|(?:0?[1-9]|1[0-2])[-/]\d{2,4}|[A-Za-z]{3,9}\s+\d{4})\b',
    caseSensitive: false,
  );
  static final RegExp _mfgDateRe = RegExp(
    r'(?:\bmfg(?:\s*date)?|mfd|pkd|packed(?:\s*on)?|date\s*of\s*mfg)\s*[:=\-]?\s*(\d{4}[-/]\d{2}[-/]\d{2}|\d{1,2}[-/]\d{1,2}[-/]\d{2,4}|\d{1,2}\s+[A-Za-z]{3,9}\s+\d{2,4}|(?:0?[1-9]|1[0-2])[-/]\d{2,4}|[A-Za-z]{3,9}\s+\d{4})\b',
    caseSensitive: false,
  );
  static final RegExp _bestBeforeRe = RegExp(
    r'(best\s*before\s+\d+\s+(?:days?|months?|yrs?|years?)(?:\s+from\s+(?:pkd|mfg|packaging|date\s+of\s+manufacture))?)',
    caseSensitive: false,
  );
  static final RegExp _txnDateRe = RegExp(
    r'(?:(?:txn|transaction|paid|order|invoice)\s*date|dated|on)\s*[:=\-]?\s*(\d{4}[-/]\d{2}[-/]\d{2}|\d{1,2}[-/]\d{1,2}[-/]\d{2,4}|\d{1,2}\s+[A-Za-z]{3,9}\s+\d{2,4})\b',
    caseSensitive: false,
  );

  // App Error, Support Ticket, Callback
  static final RegExp _errorCodeRe = RegExp(
    r'\b(HT_ERR_[A-Z0-9_]{2,32}|ERR_[A-Z0-9_]{2,32}|HTTP\s*[45]\d{2})\b',
  );
  static final RegExp _anchoredErrorCodeRe = RegExp(
    r'(?:error\s*code)\s*[:=\-#]?\s*([A-Z0-9][A-Z0-9_\-]{2,32})\b',
    caseSensitive: false,
  );
  static final RegExp _ticketRefRe = RegExp(
    r'(?:\b(tkt[-_][A-Za-z0-9_-]{2,30})\b|(?:ticket(?:\s*(?:id|no|ref|#))?)\s*[:=\-#]?\s*(HT-[A-F0-9]{6,10})\b)',
    caseSensitive: false,
  );
  static final RegExp _callbackRefRe = RegExp(
    r'\b(CB-\d{8}-[A-F0-9]{6}|cb_[a-f0-9]{10,20})\b',
  );

  static const Map<String, int> _monthMap = {
    'jan': 1,
    'january': 1,
    'feb': 2,
    'february': 2,
    'mar': 3,
    'march': 3,
    'apr': 4,
    'april': 4,
    'may': 5,
    'jun': 6,
    'june': 6,
    'jul': 7,
    'july': 7,
    'aug': 8,
    'august': 8,
    'sep': 9,
    'sept': 9,
    'september': 9,
    'oct': 10,
    'october': 10,
    'nov': 11,
    'november': 11,
    'dec': 12,
    'december': 12,
  };

  EntityExtractionResult extract({
    String? text,
    OcrRecognitionResult? ocrResult,
    List<CandidateEntity> additionalEntities = const [],
  }) {
    final segments = <_TextSegment>[];
    if (text != null && text.trim().isNotEmpty) {
      for (final line in text.split('\n')) {
        if (line.trim().isNotEmpty) {
          segments.add(_TextSegment(line, CandidateSource.deterministicParser));
        }
      }
    }
    if (ocrResult != null) {
      if (ocrResult.lines.isNotEmpty) {
        for (final line in ocrResult.lines) {
          if (line.text.trim().isNotEmpty) {
            segments.add(
              _TextSegment(
                line.text,
                ocrResult.source,
                boundingBox: line.boundingBox,
              ),
            );
          }
        }
      } else if (ocrResult.fullText.trim().isNotEmpty) {
        segments.add(_TextSegment(ocrResult.fullText, ocrResult.source));
      }
    }

    final rawCandidates = <CandidateEntity>[...additionalEntities];
    var suppressedCount = 0;

    for (final seg in segments) {
      if (SensitiveDataGuard.containsSensitiveSecretValue(seg.text)) {
        // Still inspect non-secret tokens on the line, but suppress any forbidden token.
        suppressedCount++;
      }
      _extractFromSegment(seg, rawCandidates);
    }

    final safe = SensitiveDataGuard.filterSafeEntities(
      rawCandidates,
      onSuppressed: () => suppressedCount++,
    );

    final deduped = _deduplicate(safe);

    final distinctOrders = deduped
        .where((e) => e.entityType == CareEntityType.healthTribeOrderId)
        .map((e) => e.normalizedValue)
        .toSet();
    final distinctExpiries = deduped
        .where((e) => e.entityType == CareEntityType.expiryDate)
        .map((e) => e.normalizedValue)
        .toSet();
    final hasAmbiguousDates = deduped.any(
      (e) =>
          (e.entityType == CareEntityType.transactionDate ||
              e.entityType == CareEntityType.expiryDate ||
              e.entityType == CareEntityType.manufacturingDate) &&
          e.isAmbiguous,
    );

    final hasMultipleOrders = distinctOrders.length > 1;
    final hasMultipleExpiries = distinctExpiries.length > 1;

    final annotated = deduped
        .map((entity) {
          if (entity.entityType == CareEntityType.healthTribeOrderId &&
              hasMultipleOrders) {
            return entity.copyWith(
              isAmbiguous: true,
              ambiguityReason: 'Multiple order IDs detected',
            );
          }
          if (entity.entityType == CareEntityType.expiryDate &&
              hasMultipleExpiries) {
            return entity.copyWith(
              isAmbiguous: true,
              ambiguityReason: 'Multiple expiry dates detected',
            );
          }
          return entity;
        })
        .toList(growable: false);

    final status =
        (hasAmbiguousDates || hasMultipleOrders || hasMultipleExpiries)
        ? AnalysisStatus.ambiguous
        : annotated.isEmpty
        ? AnalysisStatus.partialResult
        : AnalysisStatus.success;

    return EntityExtractionResult(
      status: status,
      entities: annotated,
      suppressedSensitiveCount: suppressedCount,
      hasAmbiguousDates: hasAmbiguousDates,
      hasMultipleExpiryCandidates: hasMultipleExpiries,
      hasMultipleOrderCandidates: hasMultipleOrders,
    );
  }

  void _extractFromSegment(_TextSegment seg, List<CandidateEntity> out) {
    final line = seg.text;

    // 1. Health Tribe Order IDs
    for (final m in _htOrderCodeRe.allMatches(line)) {
      final raw = m.group(1)!;
      // Avoid misclassifying 8-char hex ticket IDs (HT-A1B2C3D4) if ticket context is present.
      if (RegExp(r'^HT-[A-F0-9]{8}$', caseSensitive: false).hasMatch(raw) &&
          RegExp(r'\b(ticket|tkt)\b', caseSensitive: false).hasMatch(line)) {
        continue;
      }
      out.add(
        _build(
          type: CareEntityType.healthTribeOrderId,
          raw: raw,
          normalized: raw.toLowerCase().startsWith('ord')
              ? raw
              : raw.toUpperCase(),
          seg: seg,
          method: ExtractionMethod.regexContextAnchored,
          score: 0.94,
        ),
      );
    }
    for (final m in _anchoredUuidOrderRe.allMatches(line)) {
      final raw = m.group(1)!;
      out.add(
        _build(
          type: CareEntityType.healthTribeOrderId,
          raw: raw,
          normalized: raw.toLowerCase(),
          seg: seg,
          method: ExtractionMethod.lineProximityParser,
          score: 0.93,
        ),
      );
    }

    // 2. Partner Order IDs
    for (final m in _shopifyOrderGidRe.allMatches(line)) {
      final raw = m.group(1)!;
      out.add(
        _build(
          type: CareEntityType.partnerOrderId,
          raw: raw,
          normalized: raw,
          seg: seg,
          method: ExtractionMethod.regexContextAnchored,
          score: 0.96,
        ),
      );
    }
    for (final m in _partnerOrderHashRe.allMatches(line)) {
      final raw = m.group(1)!;
      out.add(
        _build(
          type: CareEntityType.partnerOrderId,
          raw: raw,
          normalized: raw.startsWith('#') ? raw : '#$raw',
          seg: seg,
          method: ExtractionMethod.lineProximityParser,
          score: 0.85,
        ),
      );
    }

    // 3. Shipment IDs & AWB
    for (final m in _shipmentIdRe.allMatches(line)) {
      final raw = m.group(1)!;
      out.add(
        _build(
          type: CareEntityType.shipmentId,
          raw: raw,
          normalized: raw,
          seg: seg,
          method: ExtractionMethod.regexContextAnchored,
          score: 0.92,
        ),
      );
    }
    for (final m in _anchoredShipmentUuidRe.allMatches(line)) {
      final raw = m.group(1)!;
      out.add(
        _build(
          type: CareEntityType.shipmentId,
          raw: raw,
          normalized: raw.toLowerCase(),
          seg: seg,
          method: ExtractionMethod.lineProximityParser,
          score: 0.92,
        ),
      );
    }
    for (final m in _htPreviewAwbRe.allMatches(line)) {
      final raw = m.group(1)!;
      out.add(
        _build(
          type: CareEntityType.awbTrackingRef,
          raw: raw,
          normalized: raw.toUpperCase(),
          seg: seg,
          method: ExtractionMethod.regexContextAnchored,
          score: 0.95,
        ),
      );
    }
    for (final m in _awbAnchoredRe.allMatches(line)) {
      final raw = m.group(1)!;
      if (RegExp(r'\d').allMatches(raw).length >= 3) {
        out.add(
          _build(
            type: CareEntityType.awbTrackingRef,
            raw: raw,
            normalized: raw.toUpperCase(),
            seg: seg,
            method: ExtractionMethod.lineProximityParser,
            score: 0.91,
          ),
        );
      }
    }

    // 4. Invoice Number
    for (final m in _invoiceRe.allMatches(line)) {
      final raw = m.group(1)!;
      if (RegExp(r'\d').hasMatch(raw)) {
        out.add(
          _build(
            type: CareEntityType.invoiceNumber,
            raw: raw,
            normalized: raw.toUpperCase(),
            seg: seg,
            method: ExtractionMethod.lineProximityParser,
            score: 0.90,
          ),
        );
      }
    }

    // 5. Payment ID & Refund ID
    for (final m in _paymentIdRe.allMatches(line)) {
      final raw = (m.group(1) ?? m.group(2))!;
      out.add(
        _build(
          type: CareEntityType.paymentId,
          raw: raw,
          normalized: raw,
          seg: seg,
          method: ExtractionMethod.regexContextAnchored,
          score: 0.94,
        ),
      );
    }
    for (final m in _refundIdRe.allMatches(line)) {
      final raw = (m.group(1) ?? m.group(2))!;
      out.add(
        _build(
          type: CareEntityType.refundId,
          raw: raw,
          normalized: raw,
          seg: seg,
          method: ExtractionMethod.regexContextAnchored,
          score: 0.94,
        ),
      );
    }

    // 6. UTR / RRN / UPI Transaction ID (strictly anchored & masked display)
    for (final m in _utrRe.allMatches(line)) {
      final raw = m.group(1)!;
      if (RegExp(r'\d{6,}').hasMatch(raw)) {
        out.add(
          _build(
            type: CareEntityType.utrReference,
            raw: raw,
            normalized: raw.toUpperCase(),
            seg: seg,
            method: ExtractionMethod.lineProximityParser,
            score: 0.93,
            redactedDisplay: SensitiveDataGuard.maskIdentifier(raw),
          ),
        );
      }
    }
    for (final m in _rrnRe.allMatches(line)) {
      final raw = m.group(1)!;
      out.add(
        _build(
          type: CareEntityType.rrnReference,
          raw: raw,
          normalized: raw,
          seg: seg,
          method: ExtractionMethod.lineProximityParser,
          score: 0.93,
          redactedDisplay: SensitiveDataGuard.maskIdentifier(raw),
        ),
      );
    }
    for (final m in _upiTxnRe.allMatches(line)) {
      final raw = m.group(1)!;
      if (RegExp(r'\d{6,}').hasMatch(raw)) {
        out.add(
          _build(
            type: CareEntityType.upiTransactionId,
            raw: raw,
            normalized: raw.toUpperCase(),
            seg: seg,
            method: ExtractionMethod.lineProximityParser,
            score: 0.91,
            redactedDisplay: SensitiveDataGuard.maskIdentifier(raw),
          ),
        );
      }
    }

    // 7. Monetary Amount & Currency (strict integer minor units)
    for (final m in _amountRe.allMatches(line)) {
      final currRaw = m.group(1)!.toUpperCase();
      final numRaw = m.group(2)!;
      final currencyCode = (currRaw == 'USD' || currRaw == '\$')
          ? 'USD'
          : 'INR';
      final minorUnits = _parseMinorUnits(numRaw);
      if (minorUnits != null && minorUnits > 0) {
        out.add(
          CandidateEntity(
            entityType: CareEntityType.transactionAmount,
            originalText: m.group(0)!,
            normalizedValue: '$currencyCode:$minorUnits',
            source: seg.source,
            extractionMethod: ExtractionMethod.regexContextAnchored,
            validationStatus: ValidationStatus.validFormat,
            confidence: const ConfidenceBreakdown(
              deterministicScore: 0.92,
              provenanceNote: 'Currency parsed to integer minor units',
            ),
            boundingBox: seg.boundingBox,
            amountMinorUnits: minorUnits,
            currencyCode: currencyCode,
          ),
        );
        out.add(
          CandidateEntity(
            entityType: CareEntityType.currency,
            originalText: m.group(1)!,
            normalizedValue: currencyCode,
            source: seg.source,
            extractionMethod: ExtractionMethod.regexContextAnchored,
            validationStatus: ValidationStatus.validFormat,
            confidence: const ConfidenceBreakdown(
              deterministicScore: 0.95,
              provenanceNote: 'Currency symbol/code match',
            ),
            boundingBox: seg.boundingBox,
            currencyCode: currencyCode,
          ),
        );
      }
    }

    // 8. SKU, Product Name, Brand, Batch/Lot
    for (final m in _skuRe.allMatches(line)) {
      final raw = m.group(1)!;
      out.add(
        _build(
          type: CareEntityType.sku,
          raw: raw,
          normalized: raw.toUpperCase(),
          seg: seg,
          method: ExtractionMethod.lineProximityParser,
          score: 0.90,
        ),
      );
    }
    for (final m in _productAnchoredRe.allMatches(line)) {
      final raw = m.group(1)!.trim();
      if (raw.length >= 3) {
        out.add(
          _build(
            type: CareEntityType.productName,
            raw: raw,
            normalized: raw,
            seg: seg,
            method: ExtractionMethod.lineProximityParser,
            score: 0.84,
          ),
        );
      }
    }
    for (final m in _brandAnchoredRe.allMatches(line)) {
      final raw = m.group(1)!.trim();
      if (raw.length >= 2) {
        out.add(
          _build(
            type: CareEntityType.brand,
            raw: raw,
            normalized: raw,
            seg: seg,
            method: ExtractionMethod.lineProximityParser,
            score: 0.83,
          ),
        );
      }
    }
    for (final m in _batchRe.allMatches(line)) {
      final raw = m.group(1)!;
      if (RegExp(r'\d').hasMatch(raw)) {
        out.add(
          _build(
            type: CareEntityType.batchLotNumber,
            raw: raw,
            normalized: raw.toUpperCase(),
            seg: seg,
            method: ExtractionMethod.lineProximityParser,
            score: 0.92,
          ),
        );
      }
    }

    // 9. Expiry vs Manufacturing vs Best-Before vs Transaction Date
    for (final m in _expiryDateRe.allMatches(line)) {
      final raw = m.group(1)!;
      out.add(_buildDateEntity(CareEntityType.expiryDate, raw, seg));
    }
    for (final m in _mfgDateRe.allMatches(line)) {
      final raw = m.group(1)!;
      out.add(_buildDateEntity(CareEntityType.manufacturingDate, raw, seg));
    }
    for (final m in _bestBeforeRe.allMatches(line)) {
      final raw = m.group(1)!;
      out.add(
        CandidateEntity(
          entityType: CareEntityType.bestBeforeInfo,
          originalText: raw,
          normalizedValue: raw.toLowerCase().replaceAll(RegExp(r'\s+'), ' '),
          source: seg.source,
          extractionMethod: ExtractionMethod.regexContextAnchored,
          validationStatus: ValidationStatus.uncertain,
          isAmbiguous: false,
          ambiguityReason:
              'Best-before duration alone does not establish an expiry date without a verified manufacturing date.',
          datePrecision: DatePrecision.bestBeforeDuration,
          confidence: const ConfidenceBreakdown(
            deterministicScore: 0.88,
            provenanceNote: 'Best-before duration kept distinct from EXP',
          ),
          boundingBox: seg.boundingBox,
        ),
      );
    }
    for (final m in _txnDateRe.allMatches(line)) {
      final raw = m.group(1)!;
      out.add(_buildDateEntity(CareEntityType.transactionDate, raw, seg));
    }

    // 10. Error codes, Ticket refs, Callback refs
    for (final m in _errorCodeRe.allMatches(line)) {
      final raw = m.group(1)!;
      out.add(
        _build(
          type: CareEntityType.appErrorCode,
          raw: raw,
          normalized: raw.toUpperCase().replaceAll(RegExp(r'\s+'), '_'),
          seg: seg,
          method: ExtractionMethod.regexContextAnchored,
          score: 0.91,
        ),
      );
    }
    for (final m in _anchoredErrorCodeRe.allMatches(line)) {
      final raw = m.group(1)!;
      out.add(
        _build(
          type: CareEntityType.appErrorCode,
          raw: raw,
          normalized: raw.toUpperCase(),
          seg: seg,
          method: ExtractionMethod.lineProximityParser,
          score: 0.88,
        ),
      );
    }
    for (final m in _ticketRefRe.allMatches(line)) {
      final raw = m.group(1) ?? m.group(2);
      if (raw != null) {
        out.add(
          _build(
            type: CareEntityType.supportTicketRef,
            raw: raw,
            normalized: raw.toUpperCase(),
            seg: seg,
            method: ExtractionMethod.regexContextAnchored,
            score: 0.93,
          ),
        );
      }
    }
    for (final m in _callbackRefRe.allMatches(line)) {
      final raw = m.group(1)!;
      out.add(
        _build(
          type: CareEntityType.callbackRef,
          raw: raw,
          normalized: raw,
          seg: seg,
          method: ExtractionMethod.regexContextAnchored,
          score: 0.95,
        ),
      );
    }
  }

  static CandidateEntity _build({
    required CareEntityType type,
    required String raw,
    required String normalized,
    required _TextSegment seg,
    required ExtractionMethod method,
    required double score,
    String? redactedDisplay,
  }) {
    return CandidateEntity(
      entityType: type,
      originalText: raw,
      normalizedValue: normalized,
      source: seg.source,
      extractionMethod: method,
      validationStatus: ValidationStatus.validFormat,
      confidence: ConfidenceBreakdown(
        deterministicScore: score,
        provenanceNote: 'Deterministic domain parser (${method.wireValue})',
      ),
      boundingBox: seg.boundingBox,
      redactedDisplay: redactedDisplay,
    );
  }

  static CandidateEntity _buildDateEntity(
    CareEntityType type,
    String raw,
    _TextSegment seg,
  ) {
    final parsed = parseIndianOrIsoDate(raw);
    return CandidateEntity(
      entityType: type,
      originalText: raw,
      normalizedValue: parsed.normalizedIso,
      source: seg.source,
      extractionMethod: ExtractionMethod.lineProximityParser,
      validationStatus:
          parsed.isAmbiguous || parsed.precision == DatePrecision.monthYear
          ? ValidationStatus.uncertain
          : ValidationStatus.validFormat,
      isAmbiguous: parsed.isAmbiguous,
      ambiguityReason: parsed.ambiguityReason,
      datePrecision: parsed.precision,
      confidence: ConfidenceBreakdown(
        deterministicScore: parsed.isAmbiguous ? 0.68 : 0.90,
        provenanceNote: parsed.precision.name,
      ),
      boundingBox: seg.boundingBox,
    );
  }

  /// Parses Indian `DD/MM/YYYY`, `DD-MM-YY`, `DD MMM YYYY`, `MM/YYYY`, or ISO `YYYY-MM-DD`.
  static ({
    String normalizedIso,
    DatePrecision precision,
    bool isAmbiguous,
    String? ambiguityReason,
  })
  parseIndianOrIsoDate(String raw) {
    final clean = raw.trim();

    // ISO YYYY-MM-DD or YYYY/MM/DD
    final isoMatch = RegExp(
      r'^(\d{4})[-/](\d{2})[-/](\d{2})$',
    ).firstMatch(clean);
    if (isoMatch != null) {
      final y = int.parse(isoMatch.group(1)!);
      final m = int.parse(isoMatch.group(2)!);
      final d = int.parse(isoMatch.group(3)!);
      if (_isValidCalendarDate(y, m, d)) {
        return (
          normalizedIso: _formatIso(y, m, d),
          precision: DatePrecision.exactDay,
          isAmbiguous: false,
          ambiguityReason: null,
        );
      }
    }

    // DD MMM YYYY (e.g., 16 Dec 2026)
    final dmyText = RegExp(
      r'^(\d{1,2})\s+([A-Za-z]{3,9})\s+(\d{2,4})$',
    ).firstMatch(clean);
    if (dmyText != null) {
      final d = int.parse(dmyText.group(1)!);
      final m = _monthMap[dmyText.group(2)!.toLowerCase()];
      final y = _expandYear(int.parse(dmyText.group(3)!));
      if (m != null && _isValidCalendarDate(y, m, d)) {
        return (
          normalizedIso: _formatIso(y, m, d),
          precision: DatePrecision.exactDay,
          isAmbiguous: false,
          ambiguityReason: null,
        );
      }
    }

    // MMM YYYY (e.g., Dec 2026)
    final myText = RegExp(r'^([A-Za-z]{3,9})\s+(\d{4})$').firstMatch(clean);
    if (myText != null) {
      final m = _monthMap[myText.group(1)!.toLowerCase()];
      final y = int.parse(myText.group(2)!);
      if (m != null) {
        return (
          normalizedIso: '$y-${m.toString().padLeft(2, '0')}',
          precision: DatePrecision.monthYear,
          isAmbiguous: false,
          ambiguityReason: 'Month/year only without exact day',
        );
      }
    }

    // MM/YYYY or MM/YY
    final myNum = RegExp(
      r'^(0?[1-9]|1[0-2])[-/](\d{2}|\d{4})$',
    ).firstMatch(clean);
    if (myNum != null) {
      final m = int.parse(myNum.group(1)!);
      final y = _expandYear(int.parse(myNum.group(2)!));
      return (
        normalizedIso: '$y-${m.toString().padLeft(2, '0')}',
        precision: DatePrecision.monthYear,
        isAmbiguous: false,
        ambiguityReason: 'Month/year only without exact day',
      );
    }

    // DD/MM/YYYY or DD-MM-YY (Indian default, flag ambiguous when both <= 12 & different)
    final dmyNum = RegExp(
      r'^(\d{1,2})[-/](\d{1,2})[-/](\d{2,4})$',
    ).firstMatch(clean);
    if (dmyNum != null) {
      final first = int.parse(dmyNum.group(1)!);
      final second = int.parse(dmyNum.group(2)!);
      final y = _expandYear(int.parse(dmyNum.group(3)!));

      // If second > 12 and first <= 12, likely MM/DD/YYYY US format -> flag ambiguous.
      if (second > 12 &&
          first <= 12 &&
          _isValidCalendarDate(y, first, second)) {
        return (
          normalizedIso: _formatIso(y, first, second),
          precision: DatePrecision.ambiguousDayMonth,
          isAmbiguous: true,
          ambiguityReason: 'MM/DD/YYYY vs DD/MM/YYYY ambiguity',
        );
      }

      if (_isValidCalendarDate(y, second, first)) {
        final bothCouldBeMonth = first <= 12 && second <= 12 && first != second;
        return (
          normalizedIso: _formatIso(y, second, first),
          precision: bothCouldBeMonth
              ? DatePrecision.ambiguousDayMonth
              : DatePrecision.exactDay,
          isAmbiguous: bothCouldBeMonth,
          ambiguityReason: bothCouldBeMonth
              ? 'Day/month order ($clean) could be DD/MM or MM/DD; please confirm'
              : null,
        );
      }
    }

    return (
      normalizedIso: clean,
      precision: DatePrecision.ambiguousDayMonth,
      isAmbiguous: true,
      ambiguityReason: 'Unparsed date format requires confirmation',
    );
  }

  static int _expandYear(int y) => y < 100 ? 2000 + y : y;

  static bool _isValidCalendarDate(int year, int month, int day) {
    if (year < 1990 || year > 2100 || month < 1 || month > 12 || day < 1) {
      return false;
    }
    const daysInMonth = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
    return day <= daysInMonth[month - 1];
  }

  static String _formatIso(int y, int m, int d) =>
      '$y-${m.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';

  static int? _parseMinorUnits(String raw) {
    final cleaned = raw.replaceAll(',', '').trim();
    final parts = cleaned.split('.');
    if (parts.length > 2) return null;
    final major = int.tryParse(parts[0]);
    if (major == null) return null;
    var minor = 0;
    if (parts.length == 2) {
      final frac = parts[1].padRight(2, '0').substring(0, 2);
      minor = int.tryParse(frac) ?? 0;
    }
    return major * 100 + minor;
  }

  static List<CandidateEntity> _deduplicate(List<CandidateEntity> items) {
    final map = <String, CandidateEntity>{};
    for (final item in items) {
      final key = '${item.entityType.wireValue}::${item.normalizedValue}';
      final existing = map[key];
      if (existing == null) {
        map[key] = item;
      } else {
        // Prefer entries that have a bounding box or higher score.
        final preferNew =
            (item.boundingBox != null && existing.boundingBox == null) ||
            item.confidence.rankingScore > existing.confidence.rankingScore;
        if (preferNew) {
          map[key] = item;
        }
      }
    }
    return map.values.toList(growable: false);
  }
}
