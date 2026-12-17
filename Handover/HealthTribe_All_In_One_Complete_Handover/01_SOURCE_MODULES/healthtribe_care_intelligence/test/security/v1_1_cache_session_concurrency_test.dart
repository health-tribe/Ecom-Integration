import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import 'package:image/image.dart' as img;

Uint8List _makeCleanPng({int w = 640, int h = 400}) {
  final image = img.Image(width: w, height: h);
  img.fill(image, color: img.ColorRgb8(242, 244, 242));
  for (var y = 60; y < 300; y += 40) {
    img.fillRect(
      image,
      x1: 40,
      y1: y,
      x2: w - 40,
      y2: y + 10,
      color: img.ColorRgb8(20, 20, 20),
    );
  }
  return Uint8List.fromList(img.encodePng(image));
}

/// Controllable OCR adapter for concurrency, timeout, and error-redaction tests.
class _ControllableOcrAdapter implements OcrAdapter {
  _ControllableOcrAdapter({
    this.delay = Duration.zero,
    this.throwError,
    this.textToReturn = 'Order ID: HT10248\nAmount: ₹500.00',
  });

  Duration delay;
  Object? throwError;
  String textToReturn;
  int currentConcurrent = 0;
  int peakConcurrent = 0;
  int callCount = 0;
  bool disposed = false;

  @override
  Future<bool> isScriptAvailable(OcrScript script) async => true;

  @override
  Future<OcrRecognitionResult> recognizeImage({
    required String imagePath,
    required List<OcrScript> scripts,
    int rotationDegrees = 0,
    CareCancellationToken? cancellationToken,
  }) async {
    callCount++;
    currentConcurrent++;
    if (currentConcurrent > peakConcurrent) {
      peakConcurrent = currentConcurrent;
    }
    try {
      if (delay > Duration.zero) {
        await Future<void>.delayed(delay);
      }
      if (throwError != null) {
        throw throwError!;
      }
      if (cancellationToken?.isCancelled == true) {
        return const OcrRecognitionResult(
          status: AnalysisStatus.cancelled,
          fullText: '',
          blocks: [],
          lines: [],
          scriptsUsed: [],
          documentTypeHint: DocumentTypeHint.unknown,
          source: CandidateSource.mlKitTextRecognition,
          confidence: ConfidenceBreakdown(),
        );
      }
      return OcrRecognitionResult(
        status: AnalysisStatus.success,
        fullText: textToReturn,
        blocks: const [],
        lines: textToReturn
            .split('\n')
            .map((l) => OcrTextLine(text: l, script: OcrScript.latin))
            .toList(growable: false),
        scriptsUsed: scripts,
        documentTypeHint: DocumentTypeHint.orderConfirmation,
        source: CandidateSource.mlKitTextRecognition,
        confidence: const ConfidenceBreakdown(),
      );
    } finally {
      currentConcurrent--;
    }
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

void main() {
  final records = [
    const AuthorizedContextRecord(
      entityType: 'ORDER',
      entityId: 'ord-own-1',
      accountId: 'acc-1',
      externalRef: 'HT10248',
      displayLabel: 'Purefuel Whey · #HT10248',
      statusLabel: 'IN_TRANSIT',
    ),
    const AuthorizedContextRecord(
      entityType: 'ORDER',
      entityId: 'ord-own-2',
      accountId: 'acc-1',
      externalRef: 'HT10186',
      displayLabel: 'Everyday Sipper · #HT10186',
      statusLabel: 'DELIVERED',
    ),
  ];

  group('Section 4: Authorization-Safe Analysis Caching', () {
    test(
      'same screenshot with two different selected orders does NOT reuse contextValidation',
      () async {
        final png = _makeCleanPng();
        final ocr = _ControllableOcrAdapter(
          textToReturn: 'Order ID: HT10248\nOrder ID: HT10186',
        );
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          ocrAdapter: ocr,
          contextValidationAdapter: AuthorizedRecordContextValidator(
            fetchCustomerRecords: (_) async => records,
          ),
        );
        const scope = CareSessionScope(accountId: 'acc-1', sessionEpoch: 1);
        await coord.setAuthenticatedSession(scope);

        final r1 = await coord.analyzeImage(
          CareImageAnalysisRequest(
            scope: scope,
            bytes: png,
            mimeType: 'image/png',
            explicitSelectedEntityId: 'ord-own-1',
            explicitSelectedEntityType: 'ORDER',
          ),
        );
        expect(r1.fromDuplicateCache, isFalse);
        expect(
          r1.contextValidation?.authoritativeContext?.entityId,
          'ord-own-1',
        );

        final r2 = await coord.analyzeImage(
          CareImageAnalysisRequest(
            scope: scope,
            bytes: png,
            mimeType: 'image/png',
            explicitSelectedEntityId: 'ord-own-2',
            explicitSelectedEntityType: 'ORDER',
          ),
        );
        // OCR was cached (1 native call), yet contextValidation resolved fresh for ord-own-2!
        expect(ocr.callCount, 1);
        expect(r2.fromDuplicateCache, isTrue);
        expect(
          r2.contextValidation?.authoritativeContext?.entityId,
          'ord-own-2',
        );
        // Complete OCR fullText is NOT retained in cache by default!
        expect(r2.ocrResult?.fullText, isEmpty);
        await coord.dispose();
      },
    );

    test(
      'same text with different verified screen contexts & first without validation then with validation',
      () async {
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          contextValidationAdapter: AuthorizedRecordContextValidator(
            fetchCustomerRecords: (_) async => records,
          ),
        );
        const scope1 = CareSessionScope(
          accountId: 'acc-1',
          sessionEpoch: 1,
          screenEntityType: 'ORDER',
          screenEntityId: 'ord-own-1',
        );
        await coord.setAuthenticatedSession(scope1);

        // 1. First request WITHOUT validation
        final noVal = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Need help with order HT10186',
            scope: scope1,
            validateContext: false,
          ),
        );
        expect(noVal.contextValidation, isNull);

        // 2. Second request WITH validation on screen ord-own-1 -> detects conflict with HT10186!
        final withVal1 = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Need help with order HT10186',
            scope: scope1,
            validateContext: true,
          ),
        );
        expect(
          withVal1.contextValidation?.outcome,
          ContextValidationOutcome.conflictingContext,
        );
        expect(
          withVal1.contextValidation?.authoritativeContext?.entityId,
          'ord-own-1',
        );

        // 3. Third request with screen ord-own-2 -> matches cleanly!
        const scope2 = CareSessionScope(
          accountId: 'acc-1',
          sessionEpoch: 1,
          screenEntityType: 'ORDER',
          screenEntityId: 'ord-own-2',
        );
        final withVal2 = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Need help with order HT10186',
            scope: scope2,
            validateContext: true,
          ),
        );
        expect(
          withVal2.contextValidation?.outcome,
          ContextValidationOutcome.matched,
        );
        expect(
          withVal2.contextValidation?.authoritativeContext?.entityId,
          'ord-own-2',
        );
        await coord.dispose();
      },
    );

    test(
      'changed backend ownership is never bypassed by cached recognition',
      () async {
        var owned = List<AuthorizedContextRecord>.from(records);
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          contextValidationAdapter: AuthorizedRecordContextValidator(
            fetchCustomerRecords: (_) async => owned,
          ),
        );
        const scope = CareSessionScope(accountId: 'acc-1', sessionEpoch: 1);
        await coord.setAuthenticatedSession(scope);

        final r1 = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Where is HT10248?',
            scope: scope,
          ),
        );
        expect(r1.contextValidation?.outcome, ContextValidationOutcome.matched);

        // Simulate backend revoking/moving HT10248 to another account.
        owned = [
          const AuthorizedContextRecord(
            entityType: 'ORDER',
            entityId: 'ord-own-1',
            accountId: 'acc-OTHER',
            externalRef: 'HT10248',
            displayLabel: 'Moved Order',
          ),
        ];

        final r2 = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Where is HT10248?',
            scope: scope,
          ),
        );
        expect(r2.status, AnalysisStatus.error);
        expect(
          r2.contextValidation?.outcome,
          ContextValidationOutcome.foreignAccountRejected,
        );
        await coord.dispose();
      },
    );

    test(
      'cancelled request hitting existing cache returns CANCELLED; changed locale/options miss cache; TTL expires cache',
      () async {
        var now = DateTime.utc(2026, 12, 16, 12, 0, 0);
        final lang = FakeLanguageIdentifierAdapter();
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
            limits: CareIntelligenceLimits(
              recognitionCacheTtl: Duration(seconds: 30),
            ),
          ),
          languageAdapter: lang,
          clock: () => now,
        );
        const scopeEn = CareSessionScope(
          accountId: 'acc-1',
          sessionEpoch: 1,
          preferredLocale: 'en-IN',
        );
        await coord.setAuthenticatedSession(scopeEn);

        await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Where is my order HT10248?',
            scope: scopeEn,
          ),
        );
        expect(lang.callCount, 1);

        // Cancelled request hitting cache MUST return CANCELLED
        final token = CareCancellationToken(jobId: 'pre_cancelled')..cancel();
        final cancelled = await coord.analyzeText(
          CareTextAnalysisRequest(
            text: 'Where is my order HT10248?',
            scope: scopeEn,
            cancellationToken: token,
          ),
        );
        expect(cancelled.status, AnalysisStatus.cancelled);

        // Changed locale misses cache
        const scopeHi = CareSessionScope(
          accountId: 'acc-1',
          sessionEpoch: 1,
          preferredLocale: 'hi-IN',
        );
        final hiRes = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Where is my order HT10248?',
            scope: scopeHi,
          ),
        );
        expect(hiRes.fromDuplicateCache, isFalse);
        expect(lang.callCount, 2);

        // Advance clock past TTL -> cache entry expires
        now = now.add(const Duration(seconds: 31));
        final expiredRes = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Where is my order HT10248?',
            scope: scopeEn,
          ),
        );
        expect(expiredRes.fromDuplicateCache, isFalse);
        expect(lang.callCount, 3);

        await coord.dispose();
        expect(coord.cachedResultCount, 0);
      },
    );
  });

  group('Section 5: Authoritative Session Ownership & Race Conditions', () {
    test('unbound coordinator rejects analysis requests', () async {
      final coord = CareIntelligenceCoordinator(
        config: const CareIntelligenceConfig(
          flags: CareIntelligenceFeatureFlags.allEnabled,
        ),
      );
      final res = await coord.analyzeText(
        const CareTextAnalysisRequest(
          text: 'Where is order HT10248?',
          scope: CareSessionScope(accountId: 'acc-1', sessionEpoch: 1),
        ),
      );
      expect(res.status, AnalysisStatus.cancelled);
      await coord.dispose();
    });

    test(
      'old account request arriving after new account binding cannot rebind or run',
      () async {
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
        );
        await coord.setAuthenticatedSession(
          const CareSessionScope(accountId: 'acc-B', sessionEpoch: 5),
        );

        final staleRes = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Where is order HT10248?',
            scope: CareSessionScope(accountId: 'acc-A', sessionEpoch: 1),
          ),
        );
        expect(staleRes.status, AnalysisStatus.cancelled);
        expect(
          coord.sharedMlService.sessionManager.activeScope?.accountId,
          'acc-B',
        );
        await coord.dispose();
      },
    );

    test(
      'logout during native OCR and context lookup discards late results',
      () async {
        final png = _makeCleanPng();
        final slowOcr = _ControllableOcrAdapter(
          delay: const Duration(milliseconds: 80),
        );
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          ocrAdapter: slowOcr,
          contextValidationAdapter: AuthorizedRecordContextValidator(
            fetchCustomerRecords: (_) async {
              await Future<void>.delayed(const Duration(milliseconds: 80));
              return records;
            },
          ),
        );
        const scope = CareSessionScope(accountId: 'acc-1', sessionEpoch: 1);
        await coord.setAuthenticatedSession(scope);

        final imgFuture = coord.analyzeImage(
          CareImageAnalysisRequest(
            scope: scope,
            bytes: png,
            mimeType: 'image/png',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await coord.clearSession(accountId: 'acc-1', sessionEpoch: 1);

        final imgRes = await imgFuture;
        expect(imgRes.status, AnalysisStatus.cancelled);

        // Re-login and test logout during context lookup
        await coord.setAuthenticatedSession(
          const CareSessionScope(accountId: 'acc-1', sessionEpoch: 2),
        );
        final txtFuture = coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Where is HT10248?',
            scope: CareSessionScope(accountId: 'acc-1', sessionEpoch: 2),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await coord.setAuthenticatedSession(
          const CareSessionScope(accountId: 'acc-2', sessionEpoch: 3),
        );
        final txtRes = await txtFuture;
        expect(txtRes.status, AnalysisStatus.cancelled);
        await coord.dispose();
      },
    );
  });

  group(
    'Section 6 & 7 & 8: Concurrency, Timeout, Decompression Bomb & Status Accuracy',
    () {
      test(
        'timed-out native OCR holds its native slot and temp file until settled',
        () async {
          final tmpDir = await Directory.systemTemp.createTemp(
            'ht_v11_timeout_',
          );
          final tempMgr = TempArtifactManager(rootDirectory: tmpDir);
          final png = _makeCleanPng();
          final slowOcr = _ControllableOcrAdapter(
            delay: const Duration(milliseconds: 180),
          );

          final coord = CareIntelligenceCoordinator(
            config: const CareIntelligenceConfig(
              flags: CareIntelligenceFeatureFlags.allEnabled,
              limits: CareIntelligenceLimits(
                maxConcurrentJobs: 2,
                ocrTimeout: Duration(milliseconds: 35),
                overallTimeout: Duration(milliseconds: 500),
              ),
            ),
            ocrAdapter: slowOcr,
            tempArtifactManager: tempMgr,
          );
          const scope = CareSessionScope(accountId: 'acc-1', sessionEpoch: 1);
          await coord.setAuthenticatedSession(scope);

          // Fire 4 overlapping OCR jobs exceeding maxConcurrentJobs (2)
          final futures = List.generate(
            4,
            (_) => coord.analyzeImage(
              CareImageAnalysisRequest(
                scope: scope,
                bytes: png,
                mimeType: 'image/png',
                runBarcode: false,
                runQualityCheck: false,
              ),
            ),
          );

          final results = await Future.wait(futures);
          for (final r in results) {
            expect(r.status, AnalysisStatus.timeout);
          }
          // Timed-out jobs MUST NOT populate cache
          expect(coord.cachedResultCount, 0);
          // Peak actual native concurrent calls must NEVER exceed maxConcurrentJobs (2)
          expect(slowOcr.peakConcurrent, lessThanOrEqualTo(2));

          // Wait for all delayed native futures to settle, then verify temp cleanup
          await Future<void>.delayed(const Duration(milliseconds: 220));
          expect(coord.inFlightNativeOperationCount, 0);
          expect(tempMgr.activeArtifactCount, 0);

          await coord.dispose();
          await tmpDir.delete(recursive: true);
        },
      );

      test(
        'decompression bomb PNG rejected from header BEFORE pixel decode',
        () async {
          // Craft a 33-byte valid PNG signature + IHDR claiming 25000x25000 (625 MP)
          final bomb = BytesBuilder();
          bomb.add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
          bomb.add([0x00, 0x00, 0x00, 0x0D]); // length 13
          bomb.add('IHDR'.codeUnits);
          bomb.add([0x00, 0x00, 0x61, 0xA8]); // width = 25000
          bomb.add([0x00, 0x00, 0x61, 0xA8]); // height = 25000
          bomb.add([8, 2, 0, 0, 0]);
          bomb.add([0, 0, 0, 0]); // dummy CRC

          final output = await SharedImagePreprocessor.inspectAndPrepare(
            bytes: bomb.toBytes(),
            config: const CareIntelligenceConfig(),
            mimeType: 'image/png',
          );
          expect(output.quality.status, AnalysisStatus.unsupportedInput);
          expect(output.quality.width, 25000);
          expect(
            output.quality.issues,
            contains(ImageQualityIssue.unsupportedFormat),
          );
        },
      );

      test(
        'never returns SUCCESS when requested OCR stage is unavailable or timed out',
        () async {
          final png = _makeCleanPng();
          final coord = CareIntelligenceCoordinator(
            config: const CareIntelligenceConfig(
              flags: CareIntelligenceFeatureFlags.allEnabled,
            ),
            ocrAdapter: const UnavailableOcrAdapter(),
            barcodeAdapter: FakeBarcodeScannerAdapter(),
          );
          const scope = CareSessionScope(accountId: 'acc-1', sessionEpoch: 1);
          await coord.setAuthenticatedSession(scope);

          final res = await coord.analyzeImage(
            CareImageAnalysisRequest(
              scope: scope,
              bytes: png,
              mimeType: 'image/png',
            ),
          );
          expect(res.status, isNot(AnalysisStatus.success));
          expect(res.status, AnalysisStatus.partialResult);
          await coord.dispose();
        },
      );
    },
  );

  group('Section 9 & 12: Non-blocking UX Fencing & Error Redaction', () {
    test(
      'UI attachment fence discards stale result if attachment replaced mid-flight',
      () async {
        final png = _makeCleanPng();
        final slowOcr = _ControllableOcrAdapter(
          delay: const Duration(milliseconds: 60),
        );
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          ocrAdapter: slowOcr,
        );
        const scope = CareSessionScope(accountId: 'acc-1', sessionEpoch: 1);
        await coord.setAuthenticatedSession(scope);

        final ctrl = CareIntelligenceController(
          coordinator: coord,
          initialScope: scope,
        );

        final f1 = ctrl.analyzeDocument(
          bytes: png,
          mimeType: 'image/png',
          filename: 'att1.png',
          attachmentId: 'att-1',
          screenTag: 'evidencePreview',
        );
        // User replaces attachment before first analysis completes
        ctrl.updateContextFence(
          attachmentId: 'att-2',
          screenTag: 'evidencePreview',
        );
        final res1 = await f1;
        expect(res1, isNull);
        expect(ctrl.latestResult, isNull);

        ctrl.dispose();
        await coord.dispose();
      },
    );

    testWidgets(
      'when masterEnabled is false, assistant card renders zero height and no loading',
      (tester) async {
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.productionDisabled,
          ),
        );
        const scope = CareSessionScope(accountId: 'acc-1', sessionEpoch: 1);
        await coord.setAuthenticatedSession(scope);
        final ctrl = CareIntelligenceController(
          coordinator: coord,
          initialScope: scope,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CareIntelligenceAssistantCard(controller: ctrl),
            ),
          ),
        );

        final res = await ctrl.analyzeText('Where is HT10248?');
        expect(res, isNull);
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byType(SizedBox), findsWidgets);

        ctrl.dispose();
        await coord.dispose();
      },
    );

    test(
      'redacts native SDK errors containing file paths and sensitive UTR/card strings',
      () async {
        final png = _makeCleanPng();
        final errOcr = _ControllableOcrAdapter(
          throwError: Exception(
            'Failed reading /Users/alice/private/upi_screenshot.jpg with UTR 435019283746',
          ),
        );
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          ocrAdapter: errOcr,
        );
        const scope = CareSessionScope(accountId: 'acc-1', sessionEpoch: 1);
        await coord.setAuthenticatedSession(scope);

        final res = await coord.analyzeImage(
          CareImageAnalysisRequest(
            scope: scope,
            bytes: png,
            mimeType: 'image/png',
            runBarcode: false,
          ),
        );

        expect(res.status, AnalysisStatus.error);
        expect(
          res.ocrResult?.errorMessage ?? res.errorMessage ?? '',
          isNot(contains('alice')),
        );
        expect(
          res.ocrResult?.errorMessage ?? '',
          isNot(contains('435019283746')),
        );
        expect(res.ocrResult?.errorMessage ?? '', contains('[PATH_REDACTED]'));
        expect(
          res.ocrResult?.errorMessage ?? '',
          contains('[PAYMENT_REF_REDACTED]'),
        );
        final redacted = SensitiveDataGuard.redactForLogging(
          'Failed reading /Users/alice/private/upi_screenshot.jpg OTP 482910',
        );
        expect(redacted, isNot(contains('/Users/alice')));
        expect(redacted, contains('[PATH_REDACTED]'));
        await coord.dispose();
      },
    );
  });
}
