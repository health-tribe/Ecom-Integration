import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import 'package:image/image.dart' as img;

void main() {
  const scope = CareSessionScope(
    accountId: 'cust-1001',
    sessionEpoch: 7,
    preferredLocale: 'en-IN',
  );

  group('Phase ML-A: Normalization & Language Identification', () {
    test(
      'preserves originalText and handles Hinglish spelling variants',
      () async {
        final detector = CareLanguageDetector(
          nativeAdapter: FakeLanguageIdentifierAdapter(available: false),
        );

        final res = await detector.identify(
          'Mera ordr #HT10248 kha h? Rifund kb ayega',
          authoritativeLocale: 'en-IN',
          preferNativeMlKit: false,
        );

        expect(res.originalText, 'Mera ordr #HT10248 kha h? Rifund kb ayega');
        expect(res.authoritativePreferencePreserved, isTrue);
        expect(res.authoritativeLocale, 'en-IN');
        expect(res.primaryCategory, CareLanguageCategory.hinglish);
        expect(res.normalizedText, contains('order'));
        expect(res.normalizedText, contains('kahan'));
        expect(res.normalizedText, contains('refund'));
        expect(res.normalizedText, contains('kab'));
        expect(res.normalizedText, contains('aayega'));
      },
    );

    test(
      'distinguishes English, Hindi Devanagari, Mixed EN+HI, Romanized Hindi, Unsupported',
      () async {
        final detector = CareLanguageDetector(
          nativeAdapter: FakeLanguageIdentifierAdapter(
            responder: (text) => const LanguageAdapterOutput(
              status: AnalysisStatus.success,
              predictions: [
                NativeLanguagePrediction(bcp47Tag: 'en', confidence: 0.91),
              ],
            ),
          ),
        );

        final en = await detector.identify('Where is my order?');
        expect(en.primaryCategory, CareLanguageCategory.english);
        expect(
          en.candidates.any(
            (c) =>
                c.source == CandidateSource.mlKitLanguageId &&
                c.confidence.nativeModelConfidence == 0.91,
          ),
          isTrue,
        );

        final hi = await detector.identify('मेरा ऑर्डर कहाँ है?');
        expect(hi.primaryCategory, CareLanguageCategory.hindiDevanagari);
        expect(hi.hasDevanagariScript, isTrue);

        final mixed = await detector.identify('मेरा order कहाँ है?');
        expect(mixed.primaryCategory, CareLanguageCategory.mixedEnglishHindi);

        final rom = await detector.identify('Mera saman abhi tak kaha par hai');
        expect(rom.primaryCategory, CareLanguageCategory.romanizedHindi);

        final unsup = await detector.identify('مرحبا أين طلبي');
        expect(unsup.primaryCategory, CareLanguageCategory.unsupported);
        expect(unsup.status, AnalysisStatus.unsupportedInput);
      },
    );
  });

  group('Phase ML-B: Intent Selection, Negation & Multi-Intent', () {
    final engine = DeterministicIntentEngine();

    test(
      'handles negation so "cancel mat karo" does not suggest ORDER_CANCEL',
      () {
        final res = engine.suggestIntents(
          'Mera order HT10248 cancel mat karo, bas status batao',
        );
        expect(res.negationDetected, isTrue);
        expect(
          res.candidates.any((c) => c.intentId == 'ORDER_CANCEL'),
          isFalse,
        );
        expect(res.candidates.any((c) => c.intentId == 'ORDER_STATUS'), isTrue);
        expect(res.isAmbiguous, isTrue);
      },
    );

    test(
      'detects multiple simultaneous intents instead of forcing single class',
      () {
        final res = engine.suggestIntents(
          'Bottle damaged hai in HT10248 and refund kab tak aayega?',
        );
        expect(res.hasMultipleIntents, isTrue);
        final ids = res.candidates.map((c) => c.intentId).toSet();
        expect(ids, containsAll(['DAMAGED_PRODUCT', 'REFUND_STATUS']));
      },
    );

    test(
      'safety keywords force P0 FOOD_SAFETY_ALERT regardless of wording',
      () {
        final res = engine.suggestIntents(
          'Found fungus inside jar and had vomiting after eating',
        );
        expect(res.topIntent?.safetyCritical, isTrue);
        expect(res.topIntent?.suggestedCategoryCode, 'FOOD_SAFETY_ALERT');
        expect(res.topIntent?.allowedHandler, 'safety.immediate_escalate');
      },
    );
  });

  group('Phase ML-D: Domain Entity Extraction', () {
    const extractor = DomainEntityExtractor();

    test(
      'extracts order, payment, UTR/RRN, integer paise, Indian dates, and batch/expiry',
      () {
        final res = extractor.extract(
          text:
              'Order ID: HT-20261216-ABC123\n'
              'Payment ID: pay_Rzp99881\n'
              'UTR No: 435019283746\n'
              'RRN: 612345678901\n'
              'Amount: ₹1,299.50\n'
              'Paid Date: 18/12/2026\n'
              'Batch No: B2612A\n'
              'MFG: 01/2026\n'
              'EXP: 25/12/2027\n'
              'Best before 18 months from PKD\n'
              'AWB: HT-PREVIEW-10186\n'
              'Ticket: HT-A1B2C3D4\n'
              'Callback: CB-20261216-ABCDEF',
        );

        expect(
          res.ofType(CareEntityType.healthTribeOrderId).single.normalizedValue,
          'HT-20261216-ABC123',
        );
        expect(
          res.ofType(CareEntityType.paymentId).single.normalizedValue,
          'pay_Rzp99881',
        );
        expect(
          res.ofType(CareEntityType.utrReference).single.redactedDisplay,
          '********3746',
        );
        expect(
          res.ofType(CareEntityType.rrnReference).single.normalizedValue,
          '612345678901',
        );
        final amt = res.ofType(CareEntityType.transactionAmount).single;
        expect(amt.amountMinorUnits, 129950);
        expect(amt.currencyCode, 'INR');
        expect(
          res.ofType(CareEntityType.transactionDate).single.normalizedValue,
          '2026-12-18',
        );
        expect(
          res.ofType(CareEntityType.batchLotNumber).single.normalizedValue,
          'B2612A',
        );
        expect(
          res.ofType(CareEntityType.manufacturingDate).single.normalizedValue,
          '2026-01',
        );
        expect(
          res.ofType(CareEntityType.expiryDate).single.normalizedValue,
          '2027-12-25',
        );
        expect(
          res.ofType(CareEntityType.bestBeforeInfo).single.validationStatus,
          ValidationStatus.uncertain,
        );
        expect(
          res.ofType(CareEntityType.awbTrackingRef).single.normalizedValue,
          'HT-PREVIEW-10186',
        );
        expect(
          res.ofType(CareEntityType.supportTicketRef).single.normalizedValue,
          'HT-A1B2C3D4',
        );
        expect(
          res.ofType(CareEntityType.callbackRef).single.normalizedValue,
          'CB-20261216-ABCDEF',
        );
      },
    );

    test(
      'does NOT misclassify bare 12-digit numbers as UTR and flags ambiguous dates',
      () {
        final res = extractor.extract(
          text: 'Phone 987654321012 and EXP: 04/05/2027',
        );
        expect(res.ofType(CareEntityType.utrReference), isEmpty);
        final exp = res.ofType(CareEntityType.expiryDate).single;
        expect(exp.isAmbiguous, isTrue);
        expect(exp.validationStatus, ValidationStatus.uncertain);
        expect(res.hasAmbiguousDates, isTrue);
      },
    );
  });

  group('Phase ML-C & ML-E & ML-F: OCR Dedup, PDF, Barcode & Image Quality', () {
    test('deduplicates overlapping Latin and Devanagari OCR lines', () {
      final dedup = OcrCoordinator.deduplicateLines([
        const OcrTextLine(
          text: 'Order ID: HT10248',
          script: OcrScript.latin,
          boundingBox: BoundingBox(left: 10, top: 10, right: 200, bottom: 40),
        ),
        const OcrTextLine(
          text: 'Order ID: HT10248',
          script: OcrScript.devanagari,
          boundingBox: BoundingBox(left: 11, top: 10, right: 202, bottom: 40),
        ),
      ]);
      expect(dedup.lines.length, 1);
      expect(dedup.removedCount, 1);
    });

    test(
      'PdfTextInspector distinguishes text PDFs from scanned PDFs and enforces bounds',
      () async {
        const inspector = PdfTextInspector(maxBytes: 1024 * 1024);
        final textPdf = utf8.encode(
          '%PDF-1.4\n1 0 obj << /Type /Page >> endobj\n'
          'BT (Invoice No: INV-2026-0091 Order HT10248) Tj ET\n%%EOF',
        );
        final resText = await inspector.extractText(textPdf, maxPages: 5);
        expect(resText.status, AnalysisStatus.success);
        expect(resText.isScannedPdf, isFalse);
        expect(resText.extractedText, contains('INV-2026-0091'));

        final scannedPdf = utf8.encode(
          '%PDF-1.4\n1 0 obj << /Type /Page /Subtype /Image >> endobj\n%%EOF',
        );
        final resScan = await inspector.extractText(scannedPdf, maxPages: 5);
        expect(resScan.status, AnalysisStatus.partialResult);
        expect(resScan.isScannedPdf, isTrue);
      },
    );

    test('BarcodeSafetyValidator checks GS1 digits and blocks UPI & URLs', () {
      final validEan13 = BarcodeSafetyValidator.evaluate(
        rawValue: '8901058000122',
        format: CareBarcodeFormat.ean13,
      );
      expect(validEan13.checkDigitValid, isTrue);
      expect(validEan13.provesAuthenticityOrExpiry, isFalse);

      final badEan13 = BarcodeSafetyValidator.evaluate(
        rawValue: '8901058000120',
        format: CareBarcodeFormat.ean13,
      );
      expect(badEan13.checkDigitValid, isFalse);
      expect(badEan13.validationStatus, ValidationStatus.invalidCheckDigit);

      final upi = BarcodeSafetyValidator.evaluate(
        rawValue: 'upi://pay?pa=fraud@upi&am=5000',
        format: CareBarcodeFormat.qrCode,
      );
      expect(
        upi.safetyClassification,
        BarcodeSafetyClassification.upiPaymentUriBlocked,
      );
    });

    test(
      'ImageQualityAnalyzer flags corrupted, dark, and low-res images without blocking submission',
      () {
        const analyzer = ImageQualityAnalyzer();
        final corrupt = analyzer.analyzeBytes(Uint8List.fromList([1, 2, 3, 4]));
        expect(corrupt.issues, contains(ImageQualityIssue.corruptedFile));
        expect(corrupt.blocksComplaintSubmission, isFalse);

        final darkImg = img.Image(width: 240, height: 180);
        img.fill(darkImg, color: img.ColorRgb8(10, 10, 10));
        final darkPng = Uint8List.fromList(img.encodePng(darkImg));
        final darkAssess = analyzer.analyzeBytes(
          darkPng,
          mimeType: 'image/png',
        );
        expect(darkAssess.issues, contains(ImageQualityIssue.lowResolution));
        expect(darkAssess.issues, contains(ImageQualityIssue.poorIllumination));
        expect(darkAssess.blocksComplaintSubmission, isFalse);
      },
    );
  });

  group('Feature flags, lazy init & coordinator orchestration', () {
    test(
      'masterEnabled defaults to false for host production safety',
      () async {
        final coord = CareIntelligenceCoordinator();
        await coord.setAuthenticatedSession(scope);
        expect(coord.config.flags.masterEnabled, isFalse);

        final res = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Where is my order HT10248?',
            scope: scope,
          ),
        );
        expect(res.status, AnalysisStatus.modelUnavailable);
        expect(
          res.degradedCapabilities,
          contains('master_intelligence_disabled'),
        );
        await coord.dispose();
      },
    );

    test(
      'lazy init: native adapters are not invoked until analyze is called',
      () async {
        final lang = FakeLanguageIdentifierAdapter();
        final ocr = FakeOcrAdapter();
        final barcode = FakeBarcodeScannerAdapter();

        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          languageAdapter: lang,
          ocrAdapter: ocr,
          barcodeAdapter: barcode,
        );
        await coord.setAuthenticatedSession(scope);

        expect(lang.callCount, 0);
        expect(ocr.callCount, 0);
        expect(barcode.callCount, 0);

        await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Where is my order HT10248?',
            scope: scope,
          ),
        );
        expect(lang.callCount, 1);
        expect(ocr.callCount, 0);
        expect(barcode.callCount, 0);

        await coord.dispose();
        expect(lang.disposed, isTrue);
        expect(ocr.disposed, isTrue);
        expect(barcode.disposed, isTrue);
      },
    );
  });
}
