import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import 'package:image/image.dart' as img;

Uint8List _makeCleanPng({int w = 640, int h = 400}) {
  final image = img.Image(width: w, height: h);
  img.fill(image, color: img.ColorRgb8(245, 245, 245));
  // Draw sharp dark horizontal bars so Laplacian sharpness is realistic
  for (var y = 60; y < 300; y += 40) {
    img.fillRect(
      image,
      x1: 50,
      y1: y,
      x2: w - 50,
      y2: y + 12,
      color: img.ColorRgb8(20, 20, 20),
    );
  }
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  const scope = CareSessionScope(
    accountId: 'cust-wf-1',
    sessionEpoch: 3,
    preferredLocale: 'en-IN',
  );

  final records = [
    const AuthorizedContextRecord(
      entityType: 'ORDER',
      entityId: 'ord-ht10248',
      accountId: 'cust-wf-1',
      externalRef: 'HT10248',
      awbNumber: 'HT-PREVIEW-10186',
      displayLabel: 'Purefuel Whey · #HT10248',
      statusLabel: 'DELAYED',
    ),
    const AuthorizedContextRecord(
      entityType: 'ORDER',
      entityId: 'ord-ht10186',
      accountId: 'cust-wf-1',
      externalRef: 'HT10186',
      displayLabel: 'Everyday Sipper · #HT10186',
      statusLabel: 'DELIVERED',
    ),
    const AuthorizedContextRecord(
      entityType: 'PAYMENT',
      entityId: 'pay-8812',
      accountId: 'cust-wf-1',
      paymentRef: 'pay_Rzp88129',
      displayLabel: 'UPI Payment · pay_Rzp88129',
      statusLabel: 'CAPTURED',
    ),
  ];

  group('Phase 19D Customer Workflows End-to-End Regression', () {
    test(
      '1. Delayed delivery screenshot extracts AWB + order & suggests DELIVERY_STATUS',
      () async {
        final png = _makeCleanPng();
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          ocrAdapter: FakeOcrAdapter(
            responder: (_, __, ___) => const OcrRecognitionResult(
              status: AnalysisStatus.success,
              fullText:
                  'DELHIVERY COURIER\nOrder ID: HT10248\nAWB: HT-PREVIEW-10186\nDelivery delayed in transit',
              blocks: [],
              lines: [
                OcrTextLine(text: 'Order ID: HT10248', script: OcrScript.latin),
                OcrTextLine(
                  text: 'AWB: HT-PREVIEW-10186',
                  script: OcrScript.latin,
                ),
                OcrTextLine(
                  text: 'Delivery delayed in transit',
                  script: OcrScript.latin,
                ),
              ],
              scriptsUsed: [OcrScript.latin],
              documentTypeHint: DocumentTypeHint.courierLabel,
              source: CandidateSource.mlKitTextRecognition,
              confidence: ConfidenceBreakdown(),
            ),
          ),
          contextValidationAdapter: AuthorizedRecordContextValidator(
            fetchCustomerRecords: (_) async => records,
          ),
        );
        await coord.setAuthenticatedSession(scope);

        final res = await coord.analyzeImage(
          CareImageAnalysisRequest(
            scope: scope,
            bytes: png,
            mimeType: 'image/png',
          ),
        );

        expect(res.ocrResult?.documentTypeHint, DocumentTypeHint.courierLabel);
        expect(
          res.entityResult
              ?.ofType(CareEntityType.awbTrackingRef)
              .single
              .normalizedValue,
          'HT-PREVIEW-10186',
        );
        expect(
          res.contextValidation?.outcome,
          ContextValidationOutcome.matched,
        );
        expect(
          res.categoryResult?.suggestions.first.categoryCode,
          'DELIVERY_STATUS',
        );
        await coord.dispose();
      },
    );

    test(
      '2. Payment deducted but order not confirmed (Hinglish + UTR)',
      () async {
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
        );
        await coord.setAuthenticatedSession(scope);

        final res = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text:
                'Payment cut gaya but order confirm nahi hua UTR 435019283746 ₹1,299.50',
            scope: scope,
          ),
        );

        expect(
          res.languageResult?.primaryCategory,
          CareLanguageCategory.hinglish,
        );
        expect(
          res.intentResult?.topIntent?.intentId,
          'PAYMENT_DEDUCTED_NO_ORDER',
        );
        expect(
          res.categoryResult?.suggestions.first.categoryCode,
          'PAYMENT_FAILURE',
        );
        expect(
          res.entityResult
              ?.ofType(CareEntityType.transactionAmount)
              .single
              .amountMinorUnits,
          129950,
        );
        await coord.dispose();
      },
    );

    test(
      '3. Refund receipt screenshot extracts refund ID and amount',
      () async {
        final png = _makeCleanPng();
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          ocrAdapter: FakeOcrAdapter(
            responder: (_, __, ___) => const OcrRecognitionResult(
              status: AnalysisStatus.success,
              fullText:
                  'Refund ID: rfnd_Ht9012\nAmount: ₹799.00\nRefund pending',
              blocks: [],
              lines: [
                OcrTextLine(
                  text: 'Refund ID: rfnd_Ht9012',
                  script: OcrScript.latin,
                ),
                OcrTextLine(text: 'Amount: ₹799.00', script: OcrScript.latin),
                OcrTextLine(text: 'Refund pending', script: OcrScript.latin),
              ],
              scriptsUsed: [OcrScript.latin],
              documentTypeHint: DocumentTypeHint.paymentScreenshot,
              source: CandidateSource.mlKitTextRecognition,
              confidence: ConfidenceBreakdown(),
            ),
          ),
        );
        await coord.setAuthenticatedSession(scope);

        final res = await coord.analyzeImage(
          CareImageAnalysisRequest(
            scope: scope,
            bytes: png,
            mimeType: 'image/png',
          ),
        );

        expect(
          res.entityResult
              ?.ofType(CareEntityType.refundId)
              .single
              .normalizedValue,
          'rfnd_Ht9012',
        );
        expect(res.intentResult?.topIntent?.intentId, 'REFUND_STATUS');
        await coord.dispose();
      },
    );

    test(
      '4. Damaged product evidence & 5. Expired product complaint (P0)',
      () async {
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
        );
        await coord.setAuthenticatedSession(scope);

        final dmg = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Bottle damaged hai order HT10248 mein',
            scope: scope,
          ),
        );
        expect(dmg.intentResult?.topIntent?.intentId, 'DAMAGED_PRODUCT');
        expect(
          dmg.categoryResult?.suggestions.first.evidenceRecommended,
          isTrue,
        );

        final exp = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Delivered expired product HT10248, EXP: 01/01/2025',
            scope: scope,
          ),
        );
        expect(exp.safetyHint.triggered, isTrue);
        expect(exp.safetyHint.priority, 'P0');
        expect(exp.safetyHint.recommendedCategoryCode, 'FOOD_SAFETY_ALERT');
        await coord.dispose();
      },
    );

    test(
      '6. Unreadable batch label returns advisory retake without blocking',
      () async {
        final blurryImg = img.Image(width: 640, height: 400);
        img.fill(blurryImg, color: img.ColorRgb8(180, 180, 180));
        final blurryPng = Uint8List.fromList(img.encodePng(blurryImg));

        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          ocrAdapter: FakeOcrAdapter(linesByPath: {}),
        );
        await coord.setAuthenticatedSession(scope);

        final res = await coord.analyzeImage(
          CareImageAnalysisRequest(
            scope: scope,
            bytes: blurryPng,
            mimeType: 'image/png',
          ),
        );

        expect(res.imageQuality?.issues, contains(ImageQualityIssue.blurry));
        expect(res.imageQuality?.blocksComplaintSubmission, isFalse);
        await coord.dispose();
      },
    );

    test(
      '7. Reward discrepancy, 8. Hinglish order inquiry, 9. Hindi callback request',
      () async {
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
        );
        await coord.setAuthenticatedSession(scope);

        final rew = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Mera gold aur silver missing hai wallet se',
            scope: scope,
          ),
        );
        expect(rew.intentResult?.topIntent?.intentId, 'MISSING_GOLD_SILVER');
        expect(
          rew.categoryResult?.suggestions.first.categoryCode,
          'REWARDS_POINTS',
        );

        final ord = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Mera order HT10248 kahan hai?',
            scope: scope,
          ),
        );
        expect(
          ord.languageResult?.primaryCategory,
          CareLanguageCategory.hinglish,
        );
        expect(ord.intentResult?.topIntent?.intentId, 'ORDER_STATUS');

        final cb = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'कृपया मुझे कॉलबैक करें, मुझे बात करनी है।',
            scope: scope,
          ),
        );
        expect(
          cb.languageResult?.primaryCategory,
          CareLanguageCategory.hindiDevanagari,
        );
        expect(cb.intentResult?.topIntent?.intentId, 'REQUEST_CALLBACK');
        await coord.dispose();
      },
    );

    test(
      '10. Multiple order candidates, 11. Urgent safety, 12. Manual continue when ML fails',
      () async {
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          contextValidationAdapter: AuthorizedRecordContextValidator(
            fetchCustomerRecords: (_) async => records,
          ),
        );
        await coord.setAuthenticatedSession(scope);

        final multi = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Check HT10248 and HT10186',
            scope: scope,
          ),
        );
        expect(
          multi.contextValidation?.outcome,
          ContextValidationOutcome.multipleMatches,
        );

        final safety = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Food poisoning and vomiting after eating bar!',
            scope: scope,
          ),
        );
        expect(safety.safetyHint.triggered, isTrue);
        expect(safety.safetyHint.evidenceOptional, isTrue);
        expect(safety.safetyHint.medicalDisclaimer, isNotEmpty);

        // Simulate ML unavailable -> manual care continues unaffected
        final manualCoord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.productionDisabled,
          ),
        );
        await manualCoord.setAuthenticatedSession(scope);
        final manualRes = await manualCoord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Where is my order?',
            scope: scope,
          ),
        );
        expect(
          manualRes.suggestions.any(
            (s) => s.actionType == CareSuggestionActionType.continueWithoutMl,
          ),
          isTrue,
        );
        await coord.dispose();
        await manualCoord.dispose();
      },
    );
  });

  group('Phase ML-H Presentation Controller & Suggestion Widgets', () {
    testWidgets(
      'renders safety banner, reference confirmation, category, and continue without ML',
      (tester) async {
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
        );
        await coord.setAuthenticatedSession(scope);
        final controller = CareIntelligenceController(
          coordinator: coord,
          initialScope: scope,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: CareIntelligenceAssistantCard(controller: controller),
              ),
            ),
          ),
        );

        await controller.analyzeText(
          'Bottle damaged hai HT10248 and seal broken!',
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Urgent Product Safety Support Recommended'),
          findsOneWidget,
        );
        expect(
          find.text('Detected reference (unverified suggestion)'),
          findsOneWidget,
        );
        expect(find.text('Continue without smart suggestions'), findsOneWidget);

        await tester.tap(find.text('Continue without smart suggestions'));
        await tester.pumpAndSettle();

        expect(controller.mlAssistDismissed, isTrue);
        expect(
          find.text('Urgent Product Safety Support Recommended'),
          findsNothing,
        );

        controller.dispose();
        await coord.dispose();
      },
    );

    test(
      '13. PRODUCT_DISCOVERY EN/HI/Hinglish, non-complaint CTA params, medical & P0 exclusions',
      () async {
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
        );
        await coord.setAuthenticatedSession(scope);

        final en = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Looking for protein bar by brand sipwise',
            scope: scope,
          ),
        );
        final topEn = en.intentResult!.topRankedCtas().first;
        expect(topEn.intentId, 'PRODUCT_DISCOVERY');
        expect(topEn.allowedHandler, 'marketplace.search');
        expect(topEn.requiresConfirmation, isFalse);
        expect(topEn.actionParameters['brand'], 'sipwise');
        expect(topEn.actionParameters['category'], 'protein');
        expect(topEn.actionParameters['query'], contains('protein'));

        final hi = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'शुगर फ्री प्रोडक्ट दिखाओ क्या उपलब्ध है',
            scope: scope,
          ),
        );
        expect(hi.intentResult?.topIntent?.intentId, 'PRODUCT_DISCOVERY');

        final hinglish = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Magnesium supplement price kya hai aur stock mein hai?',
            scope: scope,
          ),
        );
        expect(hinglish.intentResult?.topIntent?.intentId, 'PRODUCT_DISCOVERY');

        // Post-purchase complaint & authenticity must NOT be misclassified as shopping discovery
        final damaged = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Received damaged protein bar in my order',
            scope: scope,
          ),
        );
        expect(
          damaged.intentResult!.candidates.any((c) => c.intentId == 'PRODUCT_DISCOVERY'),
          isFalse,
        );

        // Medical condition supplement advice must NEVER trigger product discovery
        final medical = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Which supplement should I buy for diabetes cure?',
            scope: scope,
          ),
        );
        expect(
          medical.intentResult!.candidates.any((c) => c.intentId == 'PRODUCT_DISCOVERY'),
          isFalse,
        );

        // P0 safety ALWAYS precedes product discovery even if product keywords appear
        final safety = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Food poisoning and vomiting after eating protein bar',
            scope: scope,
          ),
        );
        expect(safety.safetyHint.triggered, isTrue);
        expect(safety.intentResult!.topIntent!.safetyCritical, isTrue);
        expect(
          safety.intentResult!.candidates.any((c) => c.intentId == 'PRODUCT_DISCOVERY'),
          isFalse,
        );

        // Published complaint category filter must still keep marketplace.search CTA visible
        final visibleCtas = en.intentResult!.topRankedCtas(
          publishedCategoryCodes: const {'ORDER_ISSUE', 'GENERAL_ENQUIRY'},
        );
        expect(visibleCtas.any((c) => c.intentId == 'PRODUCT_DISCOVERY'), isTrue);

        await coord.dispose();
      },
    );
  });
}
