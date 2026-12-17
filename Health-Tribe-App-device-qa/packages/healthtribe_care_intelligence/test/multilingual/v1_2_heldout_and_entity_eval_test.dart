import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';

void main() {
  test(
    'V1.2 Untouched Held-Out Challenge Evaluation & Expanded Entity Precision/Recall Suite',
    () async {
      final coord = CareIntelligenceCoordinator(
        config: const CareIntelligenceConfig(
          flags: CareIntelligenceFeatureFlags.allEnabled,
        ),
        languageAdapter: FakeLanguageIdentifierAdapter(available: false),
      );
      const scope = CareSessionScope(accountId: 'eval-v12', sessionEpoch: 1);
      await coord.setAuthenticatedSession(scope);

      // 1. Untouched V1.2 held-out challenge evaluation across 7 buckets
      final challengeRows =
          (jsonDecode(
                    File(
                      'fixtures/text/v1_2_heldout_challenge_set.json',
                    ).readAsStringSync(),
                  )
                  as List<dynamic>)
              .cast<Map<String, dynamic>>();

      final bucketStats = <String, Map<String, int>>{};
      var totalLangOk = 0;
      var totalTop1 = 0;
      var totalTop3 = 0;
      var safetyTotal = 0;
      var safetyFn = 0;
      var negTotal = 0;
      var negViolation = 0;
      var multiTotal = 0;
      var multiDetected = 0;

      for (final row in challengeRows) {
        final cat = row['category'] as String;
        final stats = bucketStats.putIfAbsent(
          cat,
          () => {'total': 0, 'lang_ok': 0, 'top1': 0, 'top3': 0},
        );
        stats['total'] = stats['total']! + 1;

        final res = await coord.analyzeText(
          CareTextAnalysisRequest(
            text: row['input_text'] as String,
            scope: scope,
            validateContext: false,
          ),
        );

        final langOk =
            res.languageResult?.primaryCategory.name ==
            row['expected_language_category'];
        if (langOk) {
          stats['lang_ok'] = stats['lang_ok']! + 1;
          totalLangOk++;
        }

        final cands = res.intentResult?.candidates ?? const [];
        final top1 = cands.isNotEmpty
            ? cands.first.intentId
            : 'GENERAL_SUPPORT';
        final top3 = cands.take(3).map((c) => c.intentId).toList();
        if (top3.isEmpty) top3.add('GENERAL_SUPPORT');

        if (top1 == row['expected_candidate_intent']) {
          stats['top1'] = stats['top1']! + 1;
          totalTop1++;
        }
        if (top3.contains(row['expected_candidate_intent'])) {
          stats['top3'] = stats['top3']! + 1;
          totalTop3++;
        }

        if (row['safety'] == true) {
          safetyTotal++;
          if (!res.safetyHint.triggered) safetyFn++;
        }

        final forbidden = row['forbidden_intent'] as String?;
        if (forbidden != null) {
          negTotal++;
          final activeForbidden = cands.any(
            (c) => c.intentId == forbidden && !c.negated,
          );
          if (activeForbidden) negViolation++;
        }

        final secondary = row['secondary_intent'] as String?;
        if (secondary != null) {
          multiTotal++;
          if (res.intentResult?.hasMultipleIntents == true &&
              cands.any((c) => c.intentId == secondary)) {
            multiDetected++;
          }
        }
      }

      // Hard safety gate: zero missed explicit safety cases!
      expect(safetyFn, 0, reason: 'Zero missed safety cases allowed in V1.2');
      // Negation safeguard gate: forbidden negated action must stay suppressed
      expect(negViolation, 0, reason: 'Negated intents must remain suppressed');

      // 2. Expanded V1.2 Entity Evaluation (positive + negative traps + ambiguous + secrets)
      final entityRows =
          (jsonDecode(
                    File(
                      'fixtures/expected_results/v1_2_entity_eval_fixtures.json',
                    ).readAsStringSync(),
                  )
                  as List<dynamic>)
              .cast<Map<String, dynamic>>();

      final trackedTypes = <String>{
        'HEALTH_TRIBE_ORDER_ID',
        'PAYMENT_ID',
        'UTR_REFERENCE',
        'RRN_REFERENCE',
        'UPI_TRANSACTION_ID',
        'REFUND_ID',
        'SHIPMENT_ID',
        'AWB_TRACKING_REF',
        'INVOICE_NUMBER',
        'SKU',
        'BATCH_LOT_NUMBER',
        'MANUFACTURING_DATE',
        'EXPIRY_DATE',
        'TRANSACTION_AMOUNT',
        'APP_ERROR_CODE',
        'SUPPORT_TICKET_REF',
        'CALLBACK_REF',
      };

      final perType = <String, Map<String, int>>{
        for (final t in trackedTypes)
          t: {'tp': 0, 'fp': 0, 'fn': 0, 'exact_norm': 0},
      };
      var totalTp = 0;
      var totalFp = 0;
      var totalFn = 0;
      var totalExactNorm = 0;

      for (final row in entityRows) {
        final expected = (row['expected'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        final extracted = await coord.extractCandidateEntities(
          text: row['text'] as String,
          scope: scope,
        );

        final preds = extracted.entities
            .where((e) => trackedTypes.contains(e.entityType.wireValue))
            .toList();

        if (row['must_not_extract_any'] == true) {
          expect(
            preds,
            isEmpty,
            reason:
                'Non-identifier trap triggered on ${row['id']}: ${preds.map((p) => p.normalizedValue).toList()}',
          );
        }
        final forbiddenSubs =
            (row['forbidden_substrings'] as List<dynamic>?)?.cast<String>() ??
            const [];
        for (final sub in forbiddenSubs) {
          for (final p in preds) {
            expect(p.normalizedValue.contains(sub), isFalse);
            expect(p.originalText.contains(sub), isFalse);
          }
        }
        if (row['expect_ambiguous_date'] == true) {
          expect(extracted.hasAmbiguousDates, isTrue);
        }
        if (row['expect_multiple_orders'] == true) {
          expect(extracted.hasMultipleOrderCandidates, isTrue);
        }

        final matched = <int>{};
        for (final pred in preds) {
          final type = pred.entityType.wireValue;
          final idx = expected.indexWhere(
            (e) => e['type'] == type && !matched.contains(expected.indexOf(e)),
          );
          if (idx >= 0) {
            matched.add(idx);
            perType[type]!['tp'] = perType[type]!['tp']! + 1;
            totalTp++;
            if (pred.normalizedValue == expected[idx]['value']) {
              perType[type]!['exact_norm'] = perType[type]!['exact_norm']! + 1;
              totalExactNorm++;
            }
          } else {
            perType[type]!['fp'] = perType[type]!['fp']! + 1;
            totalFp++;
          }
        }
        for (var i = 0; i < expected.length; i++) {
          if (!matched.contains(i)) {
            final type = expected[i]['type'] as String;
            perType[type]!['fn'] = perType[type]!['fn']! + 1;
            totalFn++;
          }
        }
      }

      final precision = (totalTp + totalFp) == 0
          ? 1.0
          : totalTp / (totalTp + totalFp);
      final recall = (totalTp + totalFn) == 0
          ? 1.0
          : totalTp / (totalTp + totalFn);
      final exactAcc = totalTp == 0 ? 1.0 : totalExactNorm / totalTp;
      expect(precision, greaterThanOrEqualTo(0.95));
      expect(recall, greaterThanOrEqualTo(0.95));

      final v12Summary = {
        'v12_heldout_challenge': {
          'total': challengeRows.length,
          'lang_acc': double.parse(
            (totalLangOk / challengeRows.length).toStringAsFixed(4),
          ),
          'top1_acc': double.parse(
            (totalTop1 / challengeRows.length).toStringAsFixed(4),
          ),
          'top3_acc': double.parse(
            (totalTop3 / challengeRows.length).toStringAsFixed(4),
          ),
          'safety_total': safetyTotal,
          'safety_fn': safetyFn,
          'negation_total': negTotal,
          'negation_violations': negViolation,
          'multi_intent_total': multiTotal,
          'multi_intent_both_detected': multiDetected,
          'buckets': bucketStats,
        },
        'v12_expanded_entities': {
          'fixture_count': entityRows.length,
          'tp': totalTp,
          'fp': totalFp,
          'fn': totalFn,
          'precision': double.parse(precision.toStringAsFixed(4)),
          'recall': double.parse(recall.toStringAsFixed(4)),
          'exact_norm_acc': double.parse(exactAcc.toStringAsFixed(4)),
          'per_type': perType,
        },
      };
      // ignore: avoid_print
      print('V1_2_EVAL_METRICS_JSON=${jsonEncode(v12Summary)}');

      await coord.dispose();
    },
  );
}
