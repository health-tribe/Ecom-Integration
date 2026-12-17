import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import 'package:image/image.dart' as img;

class _ControllableSlowOcrAdapter implements OcrAdapter {
  _ControllableSlowOcrAdapter({this.hangForever = false});

  final bool hangForever;
  int calls = 0;
  int concurrentNow = 0;
  int peakConcurrent = 0;
  final List<Completer<OcrRecognitionResult>> completers = [];

  @override
  Future<bool> isScriptAvailable(OcrScript script) async => true;

  @override
  Future<OcrRecognitionResult> recognizeImage({
    required String imagePath,
    required List<OcrScript> scripts,
    int rotationDegrees = 0,
    CareCancellationToken? cancellationToken,
  }) async {
    calls++;
    concurrentNow++;
    if (concurrentNow > peakConcurrent) peakConcurrent = concurrentNow;
    try {
      if (hangForever) {
        return await Completer<OcrRecognitionResult>().future;
      }
      final c = Completer<OcrRecognitionResult>();
      completers.add(c);
      return await c.future;
    } finally {
      concurrentNow--;
    }
  }

  @override
  Future<void> dispose() async {}
}

class _CountingLangAdapter implements LanguageIdentifierAdapter {
  int calls = 0;
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<LanguageAdapterOutput> identifyPossibleLanguages(
    String text, {
    CareCancellationToken? cancellationToken,
  }) async {
    calls++;
    return const LanguageAdapterOutput(
      status: AnalysisStatus.success,
      predictions: [NativeLanguagePrediction(bcp47Tag: 'en', confidence: 0.99)],
    );
  }

  @override
  Future<void> dispose() async {}
}

Uint8List _pngBytes(int seed) {
  final image = img.Image(width: 240, height: 120);
  img.fill(image, color: img.ColorRgb8(240 - seed, 240, 240));
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  group('V1.2 Section 2: Safety Escalation Robustness', () {
    const detector = SafetyEscalationDetector();

    test(
      'detects singular/plural symptoms, pediatric phrasing, delayed onset, chemical/tamper, Hinglish & Hindi without medical diagnosis',
      () {
        final positives = [
          'My baby got rashes and vomiting after drinking this shake',
          'Baby got rashes after drinking shake',
          'Toddler developed red hives and loose motions next day after taking drink',
          'Swollen lips and itching hours after having protein shake',
          'weird chemical smell aa rahi h aur seal tape cut karke dubara chipkaya lag raha',
          'Product is not expired par bachhe ko pine ke baad ulti aur daane ho gaye',
          'मेरा बच्चा दूध शेक पीने के बाद बीमार हो गया और दस्त हो रहे हैं',
          'Feeling dizzy with chest tightness and difficulty breathing after capsules',
        ];
        for (final msg in positives) {
          final hint = detector.evaluate(customerText: msg);
          expect(hint.triggered, isTrue, reason: 'Expected P0 safety on: $msg');
          expect(hint.priority, 'P0');
          expect(hint.recommendedCategoryCode, 'FOOD_SAFETY_ALERT');
          expect(hint.recommendedHandler, 'safety.immediate_escalate');
          // Ensures disclaimer does not recommend treatments/drugs or give diagnosis
          final lower = hint.medicalDisclaimer.toLowerCase();
          expect(lower.contains('prescribe'), isFalse);
          expect(lower.contains('diagnosis'), isFalse);
          expect(lower.contains('take tablet'), isFalse);
        }
      },
    );

    test(
      'scoped negation suppresses only negated category without blanketing real safety symptoms',
      () {
        // Only "not expired" + box crushed -> NOT a P0 safety case
        final safeNeg = detector.evaluate(
          customerText: 'product is not expired, only the outer box is crushed',
        );
        expect(safeNeg.triggered, isFalse);

        // "not expired" MUST NOT suppress rashes or broken seal!
        final coOccur = detector.evaluate(
          customerText:
              'product is not expired, but my child got rashes and seal is broken',
        );
        expect(coOccur.triggered, isTrue);
        expect(coOccur.recommendedCategoryCode, 'FOOD_SAFETY_ALERT');

        // Clause-aware adverse negation: negated earlier clause MUST NOT suppress
        // a genuine subsequent adverse event!
        final multiClause = detector.evaluate(
          customerText:
              'Earlier I had no allergic reaction, but now my baby got hives and vomiting after drinking this shake',
        );
        expect(multiClause.triggered, isTrue);
        expect(multiClause.priority, 'P0');

        final hindiContrast = detector.evaluate(
          customerText:
              'Pehle koi side effect nahi tha, lekin ab pet dard aur ulti ho rahi hai',
        );
        expect(hindiContrast.triggered, isTrue);
      },
    );

    test(
      'safety still surfaces manually even when Care ML masterEnabled is false',
      () async {
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.productionDisabled,
          ),
        );
        const scope = CareSessionScope(accountId: 'acc-1', sessionEpoch: 1);
        await coord.setAuthenticatedSession(scope);

        final res = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Baby developed hives and rashes after drinking whey shake',
            scope: scope,
          ),
        );
        expect(res.safetyHint.triggered, isTrue);
        expect(res.safetyHint.requiresManualFallbackAlwaysAvailable, isTrue);
        expect(
          res.suggestions.any(
            (s) =>
                s.actionType == CareSuggestionActionType.escalateSafetyPriority,
          ),
          isTrue,
        );
        await coord.dispose();
      },
    );
  });

  group('V1.2 Sections 5 & 6: Explicit Confirmation & Complete State Reset', () {
    test(
      'zero confirmed entities => zero entity candidates in outbound payload even when category/context selected',
      () async {
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          languageAdapter: FakeLanguageIdentifierAdapter(available: false),
        );
        const scope = CareSessionScope(accountId: 'u1', sessionEpoch: 1);
        await coord.setAuthenticatedSession(scope);

        final ctrl = CareIntelligenceController(
          coordinator: coord,
          initialScope: scope,
        );
        await ctrl.analyzeText(
          'Payment cut gaya order HT-20261216-ORD901 UTR 435019283746 ₹1,499',
          screenTag: 'chat',
        );

        // User confirms ONLY category and context, NOT any entity!
        final cat = ctrl.latestResult!.categoryResult!.suggestions.first;
        ctrl.selectCategory(cat);
        ctrl.selectContextRecord(
          const AuthorizedContextRecord(
            entityType: 'ORDER',
            entityId: 'HT-20261216-ORD901',
            accountId: 'u1',
            displayLabel: 'Order HT-20261216-ORD901',
          ),
        );

        final payload = ctrl.buildMinimalBackendCandidatePayload()!;
        expect(
          payload.keys.toSet().difference({
            'detected_language',
            'candidate_tokens',
          }),
          isEmpty,
        );
        expect(payload['detected_language'], isNotEmpty);
        final tokens = (payload['candidate_tokens'] as List).cast<String>();
        expect(tokens.any((t) => t.contains('435019283746')), isFalse);
        expect(tokens.any((t) => t.contains('ORD901')), isTrue);
        expect(tokens.any((t) => t.contains('1499')), isFalse);

        // Privacy test: raw UPI QR URIs, HTTP QR URLs, card PANs, or unconfirmed PII
        // cannot leak into outbound minimal ml_kit_candidates payload even if passed
        const leakedQrEntity = CandidateEntity(
          entityType: CareEntityType.awbTrackingRef,
          originalText: 'upi://pay?pa=fraud@upi&am=5000',
          normalizedValue: 'upi://pay?pa=fraud@upi&am=5000',
          source: CandidateSource.mlKitBarcodeScanning,
          extractionMethod: ExtractionMethod.nativeMlKit,
          validationStatus: ValidationStatus.unverified,
          confidence: ConfidenceBreakdown(),
        );
        final leakedResult = CareIntelligenceResult(
          status: AnalysisStatus.success,
          jobId: 'priv-1',
          scope: scope,
          durationMs: 1,
          languageResult: ctrl.latestResult?.languageResult,
          entityResult: const EntityExtractionResult(
            status: AnalysisStatus.success,
            entities: [leakedQrEntity],
            suppressedSensitiveCount: 2,
          ),
        );
        final privPayload = leakedResult.toBackendCandidatePayload(
          customerConfirmed: true,
          onlyConfirmedEntities: const [leakedQrEntity],
        );
        expect(privPayload['candidate_tokens'], isEmpty);
        expect(privPayload.containsKey('barcodes'), isFalse);
        expect(privPayload.containsKey('ocr_summary'), isFalse);
        expect(privPayload.containsKey('job_id'), isFalse);

        ctrl.dispose();
        await coord.dispose();
      },
    );

    test(
      'message A confirmation never leaks into message B even when same order ID appears',
      () async {
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          languageAdapter: FakeLanguageIdentifierAdapter(available: false),
        );
        const scope = CareSessionScope(accountId: 'u1', sessionEpoch: 1);
        await coord.setAuthenticatedSession(scope);
        final ctrl = CareIntelligenceController(
          coordinator: coord,
          initialScope: scope,
        );

        // Message A analyzed and entity confirmed
        await ctrl.analyzeText(
          'Track order HT-20261216-ORD901',
          screenTag: 'chat',
        );
        final ordEntityA = ctrl.latestResult!.entityResult!.entities.first;
        ctrl.confirmEntity(ordEntityA);
        expect(
          (ctrl.buildMinimalBackendCandidatePayload()!['candidate_tokens']
              as List),
          contains('HT-20261216-ORD901'),
        );

        // Message B entered containing the same ID
        ctrl.onChatDraftChanged(
          'Return order HT-20261216-ORD901 instead',
          screenTag: 'chat',
          debounce: const Duration(milliseconds: 10),
        );
        // Immediately upon edit, old confirmation and payload are reset
        expect(ctrl.isEntityConfirmed(ordEntityA), isFalse);
        expect(ctrl.buildMinimalBackendCandidatePayload(), isNull);

        await Future<void>.delayed(const Duration(milliseconds: 40));
        // New result arrives UNCONFIRMED
        expect(ctrl.latestResult, isNotNull);
        expect(ctrl.isEntityConfirmed(ordEntityA), isFalse);
        expect(ctrl.buildMinimalBackendCandidatePayload(), isNull);

        ctrl.dispose();
        await coord.dispose();
      },
    );

    test(
      'debounced typing cancels stale work on edit and submission resets state without delay',
      () async {
        final lang = _CountingLangAdapter();
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          languageAdapter: lang,
        );
        const scope = CareSessionScope(accountId: 'u1', sessionEpoch: 1);
        await coord.setAuthenticatedSession(scope);
        final ctrl = CareIntelligenceController(
          coordinator: coord,
          initialScope: scope,
        );

        // Rapid keystrokes: only the final settled revision should invoke analysis
        ctrl.onChatDraftChanged(
          'Where is',
          debounce: const Duration(milliseconds: 30),
        );
        ctrl.onChatDraftChanged(
          'Where is my',
          debounce: const Duration(milliseconds: 30),
        );
        ctrl.onChatDraftChanged(
          'Where is my order HT-20261216-ORD901',
          debounce: const Duration(milliseconds: 30),
        );
        await Future<void>.delayed(const Duration(milliseconds: 70));
        expect(lang.calls, 1);

        // Submitting resets pending/confirmed state cleanly for next message
        ctrl.confirmEntity(ctrl.latestResult!.entityResult!.entities.first);
        ctrl.onChatMessageSubmitted();
        expect(ctrl.latestResult, isNull);
        expect(ctrl.buildMinimalBackendCandidatePayload(), isNull);

        ctrl.dispose();
        await coord.dispose();
      },
    );

    test(
      'context removal, category change without nav, back nav, session switch, and attachment replacement reset state & use SHA-256 unique attachment IDs',
      () async {
        final slowOcr = _ControllableSlowOcrAdapter();
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          ocrAdapter: slowOcr,
          languageAdapter: FakeLanguageIdentifierAdapter(available: false),
        );
        const scope = CareSessionScope(accountId: 'u1', sessionEpoch: 1);
        await coord.setAuthenticatedSession(scope);
        final ctrl = CareIntelligenceController(
          coordinator: coord,
          initialScope: scope,
          initialScreenTag: 'details',
          initialChatSessionId: 'chat_1',
        );

        final img1 = _pngBytes(1);
        final img2 = _pngBytes(2);
        final id1 = ctrl.createAttachmentInstanceId(
          filename: 'same.png',
          bytes: img1,
        );
        final id2 = ctrl.createAttachmentInstanceId(
          filename: 'same.png',
          bytes: img1,
        );
        final id3 = ctrl.createAttachmentInstanceId(
          filename: 'same.png',
          bytes: img2,
        );
        expect(
          id1,
          isNot(equals(id2)),
        ); // even identical filename & bytes gets unique instance seq!
        expect(
          id1.split('_').last,
          equals(id2.split('_').last),
        ); // same content digest
        expect(id1.split('_').last, isNot(equals(id3.split('_').last)));

        // Replace attachment while first OCR is still running
        final fut1 = ctrl.analyzeDocument(
          bytes: img1,
          mimeType: 'image/png',
          filename: 'same.png',
          attachmentId: id1,
          screenTag: 'evidencePreview',
        );
        while (slowOcr.completers.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        ctrl.updateContextFence(attachmentId: id3);
        slowOcr.completers.first.complete(
          const OcrRecognitionResult(
            status: AnalysisStatus.success,
            fullText: 'Order HT-20261216-ORD901',
            blocks: [],
            lines: [
              OcrTextLine(
                text: 'Order HT-20261216-ORD901',
                script: OcrScript.latin,
              ),
            ],
            scriptsUsed: [OcrScript.latin],
            documentTypeHint: DocumentTypeHint.orderConfirmation,
            source: CandidateSource.mlKitTextRecognition,
            confidence: ConfidenceBreakdown(),
          ),
        );
        expect(
          await fut1,
          isNull,
        ); // Fenced out because attachment was replaced!

        // Category change without screen change & context removal & back nav & chat session switch reset
        await ctrl.analyzeText(
          'Refund missing for HT-20261216-ORD901',
          screenTag: 'details',
        );
        ctrl.confirmEntity(ctrl.latestResult!.entityResult!.entities.first);
        ctrl.updateContextFence(hostCategoryCode: 'PAYMENT_FAILURE');
        expect(ctrl.latestResult, isNull);

        ctrl.updateContextFence(
          updatedScope: const CareSessionScope(
            accountId: 'u1',
            sessionEpoch: 1,
            screenEntityId: 'X',
            screenEntityType: 'ORDER',
          ),
        );
        await ctrl.analyzeText(
          'Refund missing for HT-20261216-ORD901',
          screenTag: 'details',
        );
        ctrl.updateContextFence(clearScreenContext: true);
        expect(ctrl.latestResult, isNull);

        await ctrl.analyzeText('Refund missing', screenTag: 'details');
        ctrl.updateContextFence(screenTag: 'hub'); // back nav
        expect(ctrl.latestResult, isNull);

        await ctrl.analyzeText('Refund missing', screenTag: 'chat');
        ctrl.updateContextFence(chatSessionId: 'chat_2'); // chat switch
        expect(ctrl.latestResult, isNull);

        ctrl.dispose();
        await coord.dispose();
      },
    );
  });

  group('V1.2 Sections 7 & 8: SharedRuntime Decoupling, Stale UI Fence & Queue Cap', () {
    test(
      'Care masterEnabled=false does NOT disable shared runtime for Nutrition/Voice consumers, and Care dispose does NOT dispose shared runtime',
      () async {
        final lang = _CountingLangAdapter();
        final sharedMl = SharedMlService(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.productionDisabled,
          ),
          sharedFlags: SharedRuntimeFlags.allEnabled,
          languageAdapter: lang,
        );
        const scopeA = CareSessionScope(accountId: 'u1', sessionEpoch: 1);
        await sharedMl.setAuthenticatedSession(scopeA);

        // Customer Care coordinator disabled (productionDisabled)
        final careCoord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.productionDisabled,
          ),
          sharedMlService: sharedMl,
        );
        final careRes = await careCoord.analyzeText(
          const CareTextAnalysisRequest(text: 'Track order', scope: scopeA),
        );
        expect(careRes.status, AnalysisStatus.modelUnavailable);

        // Independent consumer (e.g. Nutrition / Voice / Docs) on SharedMlService STILL works!
        final caps = await sharedMl.detectCapabilities();
        expect(caps.languageIdAvailable, isTrue);
        final sharedLang = await sharedMl.identifyLanguage(
          text: 'track my order please',
          scope: scopeA,
          preferNativeMlKit: true,
        );
        expect(sharedLang.status, AnalysisStatus.success);
        expect(lang.calls, 1);

        // Disposing Customer Care coordinator must NOT dispose injected SharedMlService
        await careCoord.dispose();
        expect(sharedMl.isDisposed, isFalse);

        // Host logout clears shared cache across consumers
        await sharedMl.clearAuthenticatedSession(accountId: 'u1');
        expect(sharedMl.recognitionCacheSize, 0);

        await sharedMl.dispose();
      },
    );

    test(
      'UI controller cannot bind session or clear a newer coordinator session via onHostSessionChanged(null)',
      () async {
        final sharedMl = SharedMlService();
        const s1 = CareSessionScope(accountId: 'user-A', sessionEpoch: 1);
        const s2 = CareSessionScope(accountId: 'user-B', sessionEpoch: 2);
        await sharedMl.setAuthenticatedSession(s1);

        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          sharedMlService: sharedMl,
        );
        final staleUiCtrl = CareIntelligenceController(
          coordinator: coord,
          initialScope: s1,
        );

        // Host switches to User B
        await sharedMl.setAuthenticatedSession(s2);
        // Stale UI controller from User A notifies logout(null) locally -> must NOT wipe User B's session!
        await staleUiCtrl.onHostSessionChanged(null);
        expect(sharedMl.sessionManager.activeScope, s2);

        staleUiCtrl.dispose();
        await coord.dispose();
        await sharedMl.dispose();
      },
    );

    test(
      'permanently stalled native calls cannot create unbounded queue growth',
      () async {
        final hangingOcr = _ControllableSlowOcrAdapter(hangForever: true);
        final sharedMl = SharedMlService(
          ocrAdapter: hangingOcr,
          config: const CareIntelligenceConfig(
            limits: CareIntelligenceLimits(
              maxConcurrentJobs: 1,
              maxQueuedJobs: 2,
              ocrTimeout: Duration(milliseconds: 25),
              overallTimeout: Duration(milliseconds: 30),
            ),
          ),
        );
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
            limits: CareIntelligenceLimits(
              maxConcurrentJobs: 1,
              maxQueuedJobs: 2,
              ocrTimeout: Duration(milliseconds: 25),
              overallTimeout: Duration(milliseconds: 30),
            ),
          ),
          sharedMlService: sharedMl,
        );
        const scope = CareSessionScope(accountId: 'u-stall', sessionEpoch: 1);
        await sharedMl.setAuthenticatedSession(scope);

        final bytes = _pngBytes(5);
        // Launch 1 active (stalled) + 2 queued + 4 excess concurrently -> excess rejected cleanly
        final futures = List.generate(
          7,
          (i) => coord.analyzeImage(
            CareImageAnalysisRequest(
              scope: scope,
              bytes: bytes,
              mimeType: 'image/png',
              validateContext: false,
            ),
          ),
        );

        final results = await Future.wait(futures);
        expect(sharedMl.inFlightNativeOperationCount, 1);
        expect(sharedMl.queuedWaiterCount, lessThanOrEqualTo(2));
        for (final r in results) {
          expect(r.status, isNot(AnalysisStatus.success));
        }
        await coord.dispose();
        await sharedMl.dispose();
      },
    );
  });
}
