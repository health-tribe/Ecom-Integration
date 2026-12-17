import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';

void main() {
  group('Contract alignment with Customer Support OpenAPI & Backend Enums', () {
    test(
      'all taxonomy rules map exclusively to backend DomainCategory & allowlisted handlers',
      () {
        final schemaRaw = File(
          'contracts/care_intelligence_schemas.json',
        ).readAsStringSync();
        final schema = jsonDecode(schemaRaw) as Map<String, dynamic>;
        final backend = schema['backend_alignment'] as Map<String, dynamic>;
        final allowedHandlers =
            (backend['allowlisted_handlers'] as List<dynamic>)
                .cast<String>()
                .toSet();
        final allowedDomains = (backend['domain_categories'] as List<dynamic>)
            .cast<String>()
            .toSet();

        for (final rule in IntentTaxonomy.rules) {
          expect(
            allowedHandlers,
            contains(rule.allowedHandler),
            reason:
                '${rule.ruleCode} uses non-allowlisted handler ${rule.allowedHandler}',
          );
          expect(
            allowedDomains,
            contains(rule.domainCategory.wireValue),
            reason:
                '${rule.ruleCode} uses unknown domain ${rule.domainCategory.wireValue}',
          );
          if (rule.safetyCritical) {
            expect(rule.defaultPriority, 'P0');
            expect(rule.allowedHandler, 'safety.immediate_escalate');
          }
        }
      },
    );

    test(
      'toBackendCandidatePayload obeys schema contract and never fabricates native confidence',
      () async {
        final coord = CareIntelligenceCoordinator(
          config: const CareIntelligenceConfig(
            flags: CareIntelligenceFeatureFlags.allEnabled,
          ),
          languageAdapter: FakeLanguageIdentifierAdapter(available: false),
        );
        await coord.setAuthenticatedSession(
          const CareSessionScope(accountId: 'cust-1', sessionEpoch: 2),
        );

        final result = await coord.analyzeText(
          const CareTextAnalysisRequest(
            text:
                'Payment cut gaya but order confirm nahi hua UTR 435019283746',
            scope: CareSessionScope(accountId: 'cust-1', sessionEpoch: 2),
          ),
        );

        // Unconfirmed call must emit ONLY detected_language + empty candidate_tokens
        final unconfirmedPayload = result.toBackendCandidatePayload(
          customerConfirmed: false,
        );
        expect(unconfirmedPayload.keys.toSet(), {
          'detected_language',
          'candidate_tokens',
        });
        expect(unconfirmedPayload['candidate_tokens'], isEmpty);

        // Selecting context/category without confirming entities never leaks unconfirmed entities
        final catOnlyPayload = result.toBackendCandidatePayload(
          customerConfirmed: true,
          selectedCategory: result.categoryResult!.suggestions.first,
        );
        expect(catOnlyPayload.keys.toSet(), {
          'detected_language',
          'candidate_tokens',
        });
        final catTokens = (catOnlyPayload['candidate_tokens'] as List)
            .cast<String>();
        expect(
          catTokens.any((t) => t.contains('3746')),
          isFalse,
          reason: 'Unconfirmed UTR must not leak when only category selected',
        );

        // Explicit confirmation emits strictly redacted tokens + detected_language ONLY
        final payload = result.toBackendCandidatePayload(
          customerConfirmed: true,
          onlyConfirmedEntities: result.entityResult!.entities,
        );
        expect(payload.keys.toSet(), {'detected_language', 'candidate_tokens'});
        expect(payload['detected_language'], isNotEmpty);
        final tokens = (payload['candidate_tokens'] as List).cast<String>();
        expect(tokens, contains('********3746'));
        expect(tokens.any((t) => t.contains('435019283746')), isFalse);

        // Diagnostic confidence/confidentiality check in local summary only
        final diag = result.toLocalDiagnosticSummaryJson();
        expect(diag['schema_version'], '1.0');
        expect(diag['session_epoch'], 2);
        final topIntent = result.intentResult!.candidates.first;
        expect(topIntent.confidence.nativeModelConfidence, isNull);
        expect(topIntent.confidence.deterministicScore, isNotNull);
        await coord.dispose();
      },
    );
  });
}
