import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import 'package:image/image.dart' as img;

void main() {
  group('Context Validation & Security Isolation Tests', () {
    final ownedRecords = [
      const AuthorizedContextRecord(
        entityType: 'ORDER',
        entityId: 'ord-own-1',
        accountId: 'acc-A',
        externalRef: 'HT10248',
        displayLabel: 'Purefuel Whey · #HT10248',
        statusLabel: 'IN_TRANSIT',
      ),
      const AuthorizedContextRecord(
        entityType: 'ORDER',
        entityId: 'ord-own-2',
        accountId: 'acc-A',
        externalRef: 'HT10186',
        displayLabel: 'Everyday Sipper · #HT10186',
        statusLabel: 'DELIVERED',
      ),
      const AuthorizedContextRecord(
        entityType: 'ORDER',
        entityId: 'ord-foreign-9',
        accountId: 'acc-B',
        externalRef: 'HT99999',
        displayLabel: 'Foreign User Order',
        statusLabel: 'DELIVERED',
      ),
    ];

    test(
      'rejects foreign-account identifier without disclosing foreign data',
      () async {
        final validator = AuthorizedRecordContextValidator(
          fetchCustomerRecords: (_) async => ownedRecords,
        );
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          contextValidationAdapter: validator,
        );
        await coord.setAuthenticatedSession(
          const CareSessionScope(accountId: 'acc-A', sessionEpoch: 1),
        );

        final res = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Where is order HT99999?',
            scope: CareSessionScope(accountId: 'acc-A', sessionEpoch: 1),
          ),
        );

        expect(res.status, AnalysisStatus.error);
        expect(
          res.contextValidation?.outcome,
          ContextValidationOutcome.foreignAccountRejected,
        );
        expect(res.contextValidation?.rejectedForeignCount, 1);
        expect(res.contextValidation?.matches, isEmpty);
        await coord.dispose();
      },
    );

    test(
      'detects multiple matching owned orders and requires user selection',
      () async {
        final validator = AuthorizedRecordContextValidator(
          fetchCustomerRecords: (_) async => ownedRecords,
        );
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          contextValidationAdapter: validator,
        );
        await coord.setAuthenticatedSession(
          const CareSessionScope(accountId: 'acc-A', sessionEpoch: 1),
        );

        final res = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Issue with HT10248 and HT10186',
            scope: CareSessionScope(accountId: 'acc-A', sessionEpoch: 1),
          ),
        );

        expect(res.status, AnalysisStatus.ambiguous);
        expect(
          res.contextValidation?.outcome,
          ContextValidationOutcome.multipleMatches,
        );
        expect(res.contextValidation?.requiresCustomerSelection, isTrue);
        expect(res.contextValidation?.matches.length, 2);
        await coord.dispose();
      },
    );

    test(
      'screen context stays authoritative when OCR/text mentions conflicting order',
      () async {
        final validator = AuthorizedRecordContextValidator(
          fetchCustomerRecords: (_) async => ownedRecords,
        );
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          contextValidationAdapter: validator,
        );
        await coord.setAuthenticatedSession(
          const CareSessionScope(accountId: 'acc-A', sessionEpoch: 1),
        );

        final res = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Here is order HT10186 screenshot',
            scope: CareSessionScope(
              accountId: 'acc-A',
              sessionEpoch: 1,
              screenEntityType: 'ORDER',
              screenEntityId: 'ord-own-1',
            ),
          ),
        );

        expect(
          res.contextValidation?.outcome,
          ContextValidationOutcome.conflictingContext,
        );
        expect(
          res.contextValidation?.authoritativeContext?.entityId,
          'ord-own-1',
        );
        expect(res.contextValidation?.requiresCustomerSelection, isTrue);
        await coord.dispose();
      },
    );

    test('expired session fails closed', () async {
      final validator = AuthorizedRecordContextValidator(
        fetchCustomerRecords: (_) async => ownedRecords,
        isSessionExpired: (_) => true,
      );
      final res = await validator.validateCandidates(
        scope: const CareSessionScope(accountId: 'acc-A', sessionEpoch: 1),
        candidates: const [],
      );
      expect(res.outcome, ContextValidationOutcome.sessionExpired);
    });

    test(
      'account switch or logout during in-flight analysis cancels job and purges cache/temp files',
      () async {
        final telemetry = InMemoryTelemetrySink();
        final tempMgr = TempArtifactManager();
        final slowLang = FakeLanguageIdentifierAdapter(
          simulatedDelay: const Duration(milliseconds: 120),
        );
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          languageAdapter: slowLang,
          telemetrySink: telemetry,
          tempArtifactManager: tempMgr,
        );
        await coord.setAuthenticatedSession(
          const CareSessionScope(accountId: 'acc-A', sessionEpoch: 1),
        );

        // Populate cache for acc-A first
        await coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Where is order HT10248?',
            scope: CareSessionScope(accountId: 'acc-A', sessionEpoch: 1),
          ),
        );
        expect(coord.cachedResultCount, greaterThanOrEqualTo(1));

        // Start an in-flight job on acc-A, then switch to acc-B mid-flight
        final futureA = coord.analyzeText(
          const CareTextAnalysisRequest(
            text: 'Refund status for HT10248?',
            scope: CareSessionScope(accountId: 'acc-A', sessionEpoch: 1),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await coord.setAuthenticatedSession(
          const CareSessionScope(accountId: 'acc-B', sessionEpoch: 2),
        );

        final resultA = await futureA;
        expect(resultA.status, AnalysisStatus.cancelled);
        expect(coord.cachedResultCount, 0);
        expect(tempMgr.activeArtifactCount, 0);
        await coord.dispose();
      },
    );

    test(
      'never extracts or logs CVV, OTP, UPI PIN, passwords, card PANs, or bank accounts',
      () async {
        final telemetry = InMemoryTelemetrySink();
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          telemetrySink: telemetry,
        );
        await coord.setAuthenticatedSession(
          const CareSessionScope(accountId: 'acc-A', sessionEpoch: 1),
        );

        final res = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text:
                'My OTP is 482910 CVV 734 UPI PIN 459012 password SecretPass '
                'Card 4111 1111 1111 1111 Bank Account No 987654321012 '
                'UTR 435019283746',
            scope: CareSessionScope(accountId: 'acc-A', sessionEpoch: 1),
          ),
        );

        final values =
            res.entityResult?.entities.map((e) => e.normalizedValue).toList() ??
            [];
        expect(values, isNot(contains('482910')));
        expect(values, isNot(contains('734')));
        expect(values, isNot(contains('459012')));
        expect(values, isNot(contains('4111111111111111')));
        expect(values, isNot(contains('987654321012')));
        expect(res.entityResult!.suppressedSensitiveCount, greaterThan(0));

        // Telemetry contains zero raw text or UTR digits
        final serializedTelemetry = telemetry.events
            .map((e) => e.toJson().toString())
            .join('\n');
        expect(serializedTelemetry, isNot(contains('482910')));
        expect(serializedTelemetry, isNot(contains('435019283746')));
        await coord.dispose();
      },
    );

    test(
      'temp bounded resize artifact is cleaned up and original image untouched',
      () async {
        final tmpDir = await Directory.systemTemp.createTemp(
          'ht_care_sec_test_',
        );
        final origFile = File('${tmpDir.path}/evidence.png');
        final bigImg = img.Image(width: 2400, height: 1600);
        img.fill(bigImg, color: img.ColorRgb8(240, 240, 240));
        final origBytes = Uint8List.fromList(img.encodePng(bigImg));
        await origFile.writeAsBytes(origBytes);

        final tempMgr = TempArtifactManager(rootDirectory: tmpDir);
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          ocrAdapter: FakeOcrAdapter(linesByPath: {}),
          tempArtifactManager: tempMgr,
        );
        await coord.setAuthenticatedSession(
          const CareSessionScope(accountId: 'acc-A', sessionEpoch: 1),
        );

        await coord.analyzeImage(
          CareImageAnalysisRequest(
            scope: const CareSessionScope(accountId: 'acc-A', sessionEpoch: 1),
            filePath: origFile.path,
          ),
        );

        // Temp copy must be securely removed, original evidence intact
        expect(tempMgr.activeArtifactCount, 0);
        expect(await origFile.exists(), isTrue);
        expect(await origFile.length(), origBytes.length);

        await coord.dispose();
        await tmpDir.delete(recursive: true);
      },
    );
  });
}
