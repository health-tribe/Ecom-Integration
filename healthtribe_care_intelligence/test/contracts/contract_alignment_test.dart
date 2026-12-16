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

        final payload = result.toBackendCandidatePayload(
          customerConfirmed: false,
        );
        expect(payload['schema_version'], '1.0');
        expect(payload['session_epoch'], 2);
        expect(payload['customer_confirmed'], isFalse);

        // Verify deterministic candidates keep native_model_confidence == null
        final topIntentJson =
            ((payload['intents'] as Map<String, dynamic>)['candidates'] as List)
                    .first
                as Map<String, dynamic>;
        expect(
          (topIntentJson['confidence']
              as Map<String, dynamic>)['native_model_confidence'],
          isNull,
        );
        expect(
          (topIntentJson['confidence']
              as Map<String, dynamic>)['deterministic_score'],
          isNotNull,
        );

        // Verify UTR is redacted in serialized payload
        final entities =
            (payload['entities'] as Map<String, dynamic>)['entities'] as List;
        final utrJson = entities.cast<Map<String, dynamic>>().firstWhere(
          (e) => e['entity_type'] == 'UTR_REFERENCE',
        );
        expect(utrJson['normalized_value'], '********3746');
        await coord.dispose();
      },
    );
  });
}
