import '../contracts/adapter_contracts.dart';
import '../language/text_normalizer.dart';
import '../models/analysis_status.dart';
import '../models/confidence.dart';
import '../models/ocr_models.dart';
import '../privacy/sensitive_data_guard.dart';

/// Phase ML-C OCR coordinator with mixed-script deduplication and document
/// type classification.
class OcrCoordinator {
  OcrCoordinator({required OcrAdapter ocrAdapter}) : _ocrAdapter = ocrAdapter;

  final OcrAdapter _ocrAdapter;

  Future<OcrRecognitionResult> recognizeImage({
    required String imagePath,
    required bool includeDevanagari,
    int rotationDegrees = 0,
    CareCancellationToken? cancellationToken,
  }) async {
    if (cancellationToken?.isCancelled == true) {
      return const OcrRecognitionResult(
        status: AnalysisStatus.cancelled,
        fullText: '',
        blocks: [],
        lines: [],
        scriptsUsed: [],
        documentTypeHint: DocumentTypeHint.unknown,
        source: CandidateSource.mlKitTextRecognition,
        confidence: ConfidenceBreakdown(provenanceNote: 'Cancelled'),
      );
    }

    final requestedScripts = <OcrScript>[
      OcrScript.latin,
      if (includeDevanagari) OcrScript.devanagari,
    ];

    final availableScripts = <OcrScript>[];
    final unavailableScripts = <OcrScript>[];

    for (final s in requestedScripts) {
      if (await _ocrAdapter.isScriptAvailable(s)) {
        availableScripts.add(s);
      } else {
        unavailableScripts.add(s);
      }
    }

    if (availableScripts.isEmpty) {
      return OcrRecognitionResult(
        status: AnalysisStatus.modelUnavailable,
        fullText: '',
        blocks: const [],
        lines: const [],
        scriptsUsed: const [],
        documentTypeHint: DocumentTypeHint.unknown,
        source: CandidateSource.mlKitTextRecognition,
        confidence: const ConfidenceBreakdown(
          provenanceNote: 'No OCR script recognizer available',
        ),
        sourceOrientationDegrees: rotationDegrees,
        unavailableScripts: unavailableScripts,
        errorMessage: 'OCR text recognition model is unavailable.',
      );
    }

    OcrRecognitionResult raw;
    try {
      raw = await _ocrAdapter.recognizeImage(
        imagePath: imagePath,
        scripts: availableScripts,
        rotationDegrees: rotationDegrees,
        cancellationToken: cancellationToken,
      );
    } catch (e) {
      return OcrRecognitionResult(
        status: AnalysisStatus.error,
        fullText: '',
        blocks: const [],
        lines: const [],
        scriptsUsed: const [],
        documentTypeHint: DocumentTypeHint.unknown,
        source: CandidateSource.mlKitTextRecognition,
        confidence: const ConfidenceBreakdown(),
        sourceOrientationDegrees: rotationDegrees,
        errorMessage: SensitiveDataGuard.redactForLogging(e.toString()),
      );
    }

    if (raw.status == AnalysisStatus.cancelled ||
        raw.status == AnalysisStatus.error ||
        raw.status == AnalysisStatus.modelUnavailable ||
        raw.status == AnalysisStatus.unsupportedInput) {
      return raw;
    }

    final dedup = deduplicateLines(raw.lines);
    final combinedText = dedup.lines.map((l) => l.text).join('\n').trim();
    final effectiveText = combinedText.isNotEmpty
        ? combinedText
        : raw.fullText.trim();
    final docHint = classifyDocumentType(effectiveText);

    final effectiveStatus =
        unavailableScripts.isNotEmpty && raw.status == AnalysisStatus.success
        ? AnalysisStatus.partialResult
        : effectiveText.isEmpty && raw.status == AnalysisStatus.success
        ? AnalysisStatus.lowConfidence
        : raw.status;

    return OcrRecognitionResult(
      status: effectiveStatus,
      fullText: effectiveText,
      blocks: raw.blocks,
      lines: dedup.lines,
      scriptsUsed: availableScripts,
      documentTypeHint: docHint,
      source: raw.source,
      confidence: raw.confidence,
      sourceOrientationDegrees: rotationDegrees,
      imageWidth: raw.imageWidth,
      imageHeight: raw.imageHeight,
      deduplicatedLineCount: dedup.removedCount,
      unavailableScripts: <OcrScript>{
        ...unavailableScripts,
        ...raw.unavailableScripts,
      }.toList(growable: false),
      errorMessage: raw.errorMessage,
    );
  }

  /// Deduplicates overlapping OCR lines produced when Latin and Devanagari
  /// recognizers run on the same mixed-script image.
  static ({List<OcrTextLine> lines, int removedCount}) deduplicateLines(
    List<OcrTextLine> input,
  ) {
    final kept = <OcrTextLine>[];
    var removed = 0;

    for (final candidate in input) {
      final normCand = TextNormalizer.normalizeBasic(
        candidate.text,
      ).toLowerCase();
      if (normCand.isEmpty) continue;

      var duplicateIndex = -1;
      for (var i = 0; i < kept.length; i++) {
        final existing = kept[i];
        final normExist = TextNormalizer.normalizeBasic(
          existing.text,
        ).toLowerCase();

        final spatiallyOverlaps =
            candidate.boundingBox != null &&
            existing.boundingBox != null &&
            candidate.boundingBox!.iou(existing.boundingBox!) >= 0.55;

        final exactOrSimilar =
            normCand == normExist ||
            (spatiallyOverlaps &&
                (normExist.contains(normCand) || normCand.contains(normExist)));

        if (exactOrSimilar) {
          duplicateIndex = i;
          break;
        }
      }

      if (duplicateIndex >= 0) {
        removed++;
        // Prefer the line matching the dominant script of its characters.
        final existing = kept[duplicateIndex];
        if (_preferCandidateOverExisting(candidate, existing)) {
          kept[duplicateIndex] = candidate;
        }
      } else {
        kept.add(candidate);
      }
    }

    return (lines: kept, removedCount: removed);
  }

  static bool _preferCandidateOverExisting(
    OcrTextLine candidate,
    OcrTextLine existing,
  ) {
    final candHasDev = TextNormalizer.containsDevanagari(candidate.text);
    final existHasDev = TextNormalizer.containsDevanagari(existing.text);
    if (candHasDev &&
        !existHasDev &&
        candidate.script == OcrScript.devanagari) {
      return true;
    }
    return candidate.text.length > existing.text.length &&
        candHasDev == existHasDev;
  }

  static DocumentTypeHint classifyDocumentType(String text) {
    final lower = text.toLowerCase();
    if (lower.isEmpty) return DocumentTypeHint.unknown;

    if (RegExp(
      r'\b(upi|utr|rrn|bhim|gpay|phonepe|paytm|vpa)\b',
    ).hasMatch(lower)) {
      return DocumentTypeHint.upiReceipt;
    }
    if (RegExp(
      r'\b(tax invoice|invoice no|gstin|bill to|hsn)\b',
    ).hasMatch(lower)) {
      return DocumentTypeHint.invoice;
    }
    if (RegExp(
      r'\b(awb|waybill|docket|courier|shipped by|delhivery|bluedart|xpressbees)\b',
    ).hasMatch(lower)) {
      return DocumentTypeHint.courierLabel;
    }
    if (RegExp(
      r'\b(batch no|lot no|mfg|pkd|best before|use by|exp)\b',
    ).hasMatch(lower)) {
      return DocumentTypeHint.expiryBatchLabel;
    }
    if (RegExp(
      r'\b(payment|paid|razorpay|debited|transaction id|refund)\b',
    ).hasMatch(lower)) {
      return DocumentTypeHint.paymentScreenshot;
    }
    if (RegExp(
      r'\b(order confirmed|order placed|order id|order #)\b',
    ).hasMatch(lower)) {
      return DocumentTypeHint.orderConfirmation;
    }
    if (RegExp(
      r'\b(error|exception|something went wrong|status code|ht_err_)\b',
    ).hasMatch(lower)) {
      return DocumentTypeHint.appErrorScreenshot;
    }
    if (RegExp(
      r'\b(net weight|ingredients|fssai|nutrition facts|mrp)\b',
    ).hasMatch(lower)) {
      return DocumentTypeHint.productPackaging;
    }
    return DocumentTypeHint.unknown;
  }
}
