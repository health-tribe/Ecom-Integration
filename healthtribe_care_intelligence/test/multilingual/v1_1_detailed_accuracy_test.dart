import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';

class _EntityStats {
  int tp = 0;
  int fp = 0;
  int fn = 0;
  int exactNorm = 0;

  double get precision => (tp + fp) == 0 ? 1.0 : tp / (tp + fp);
  double get recall => (tp + fn) == 0 ? 1.0 : tp / (tp + fn);
  double get exactNormAccuracy => tp == 0 ? 1.0 : exactNorm / tp;

  Map<String, dynamic> toJson() => {
    'tp': tp,
    'fp': fp,
    'fn': fn,
    'precision': double.parse(precision.toStringAsFixed(4)),
    'recall': double.parse(recall.toStringAsFixed(4)),
    'exact_norm_acc': double.parse(exactNormAccuracy.toStringAsFixed(4)),
  };
}

class _ClassSummary {
  int support = 0;
  int tp = 0;
  int fp = 0;
  int fn = 0;
}

void main() {
  test(
    'V1.1 Detailed Entity Precision/Recall, Confusion Matrices, Ambiguity Separation & Independent Challenge Set',
    () async {
      final coord = CareIntelligenceCoordinator(
        config: const CareIntelligenceConfig(
          flags: CareIntelligenceFeatureFlags.allEnabled,
        ),
        languageAdapter: FakeLanguageIdentifierAdapter(available: false),
      );
      const scope = CareSessionScope(accountId: 'eval-v11', sessionEpoch: 1);
      await coord.setAuthenticatedSession(scope);

      // 1. Per-entity TP / FP / FN / Precision / Recall / Exact Normalized Value
      final entityTypesTracked = <String>[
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
      ];
      final entityStats = <String, _EntityStats>{
        for (final t in entityTypesTracked) t: _EntityStats(),
      };

      final entityFixtures =
          (jsonDecode(
                    File(
                      'fixtures/expected_results/v1_1_entity_eval_fixtures.json',
                    ).readAsStringSync(),
                  )
                  as List<dynamic>)
              .cast<Map<String, dynamic>>();

      for (final row in entityFixtures) {
        final text = row['text'] as String;
        final expected = (row['expected'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        final extracted = await coord.extractCandidateEntities(
          text: text,
          scope: scope,
        );
        final preds = extracted.entities
            .where((e) => entityStats.containsKey(e.entityType.wireValue))
            .toList();

        final matchedExpIndices = <int>{};
        for (final pred in preds) {
          final type = pred.entityType.wireValue;
          final stats = entityStats[type]!;
          final matchIdx = expected.indexWhere(
            (e) =>
                e['type'] == type &&
                !matchedExpIndices.contains(expected.indexOf(e)),
          );
          if (matchIdx >= 0) {
            matchedExpIndices.add(matchIdx);
            stats.tp++;
            if (pred.normalizedValue == expected[matchIdx]['value']) {
              stats.exactNorm++;
            }
          } else {
            stats.fp++;
          }
        }
        for (var i = 0; i < expected.length; i++) {
          if (!matchedExpIndices.contains(i)) {
            final type = expected[i]['type'] as String;
            entityStats[type]?.fn++;
          }
        }
      }

      // Verify >= 95% precision across tracked identifier candidates
      var totalTp = 0;
      var totalFp = 0;
      var totalFn = 0;
      for (final s in entityStats.values) {
        totalTp += s.tp;
        totalFp += s.fp;
        totalFn += s.fn;
      }
      final overallPrecision = totalTp / (totalTp + totalFp);
      final overallRecall = totalTp / (totalTp + totalFn);
      expect(overallPrecision, greaterThanOrEqualTo(0.95));
      expect(overallRecall, greaterThanOrEqualTo(0.95));

      // 2. Class support & confusion summary for English, Hindi, Hinglish
      Future<Map<String, dynamic>> evalLanguageSplit(String path) async {
        final rows =
            (jsonDecode(File(path).readAsStringSync()) as List<dynamic>)
                .cast<Map<String, dynamic>>();
        final classes = <String, _ClassSummary>{};
        final confusions = <String, int>{};

        for (final row in rows) {
          final text = row['input_text'] as String;
          final exp = row['expected_candidate_intent'] as String;
          final res = await coord.analyzeText(
            CareTextAnalysisRequest(
              text: text,
              scope: scope,
              validateContext: false,
            ),
          );
          final pred =
              res.intentResult?.topIntent?.intentId ?? 'GENERAL_SUPPORT';

          classes.putIfAbsent(exp, () => _ClassSummary()).support++;
          classes.putIfAbsent(pred, () => _ClassSummary());

          if (pred == exp) {
            classes[exp]!.tp++;
          } else {
            classes[exp]!.fn++;
            classes[pred]!.fp++;
            final pair = '$exp->$pred';
            confusions[pair] = (confusions[pair] ?? 0) + 1;
          }
        }

        var sumF1 = 0.0;
        for (final c in classes.values) {
          final denom = 2 * c.tp + c.fp + c.fn;
          sumF1 += denom == 0 ? 0.0 : (2.0 * c.tp) / denom;
        }
        final macroF1 = sumF1 / classes.length;

        final topConfusions = confusions.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));

        return {
          'total': rows.length,
          'class_count': classes.length,
          'macro_f1': double.parse(macroF1.toStringAsFixed(4)),
          'top_confusions': {
            for (final e in topConfusions.take(6)) e.key: e.value,
          },
        };
      }

      final enSummary = await evalLanguageSplit(
        'fixtures/text/english_messages.json',
      );
      final hiSummary = await evalLanguageSplit(
        'fixtures/text/hindi_messages.json',
      );
      final hgSummary = await evalLanguageSplit(
        'fixtures/text/hinglish_messages.json',
      );

      // 3. Ambiguous fallback success vs forced classification accuracy
      final anmRows =
          (jsonDecode(
                    File(
                      'fixtures/text/ambiguous_negated_multi_messages.json',
                    ).readAsStringSync(),
                  )
                  as List<dynamic>)
              .cast<Map<String, dynamic>>();
      var ambTotal = 0;
      var ambFallbackSuccess = 0;
      var forcedMatch = 0;
      for (final r in anmRows) {
        final res = await coord.analyzeText(
          CareTextAnalysisRequest(
            text: r['input_text'] as String,
            scope: scope,
            validateContext: false,
          ),
        );
        final expFallback = r['expected_ambiguity_or_fallback'] != 'NONE';
        if (expFallback) {
          ambTotal++;
          if ((res.intentResult?.isAmbiguous ?? false) ||
              (res.intentResult?.clarificationOptions.isNotEmpty ?? false) ||
              (res.intentResult?.negationDetected ?? false)) {
            ambFallbackSuccess++;
          }
        }
        if (res.intentResult?.topIntent?.intentId ==
            r['expected_candidate_intent']) {
          forcedMatch++;
        }
      }

      // 4. Independent held-out V1.1 challenge set (un-tuned)
      final chlRows =
          (jsonDecode(
                    File(
                      'fixtures/text/v1_1_independent_challenge_set.json',
                    ).readAsStringSync(),
                  )
                  as List<dynamic>)
              .cast<Map<String, dynamic>>();
      var chlTop1 = 0;
      var chlTop3 = 0;
      var chlLangOk = 0;
      var chlSafetyExp = 0;
      var chlSafetyFn = 0;
      for (final r in chlRows) {
        final res = await coord.analyzeText(
          CareTextAnalysisRequest(
            text: r['input_text'] as String,
            scope: scope,
            validateContext: false,
          ),
        );
        if (res.languageResult?.primaryCategory.name ==
            r['expected_language_category']) {
          chlLangOk++;
        }
        final top1 = res.intentResult?.topIntent?.intentId ?? 'GENERAL_SUPPORT';
        final top3 = (res.intentResult?.candidates ?? const [])
            .take(3)
            .map((c) => c.intentId)
            .toList();
        if (top3.isEmpty) top3.add('GENERAL_SUPPORT');
        if (top1 == r['expected_candidate_intent']) chlTop1++;
        if (top3.contains(r['expected_candidate_intent'])) chlTop3++;
        if (r['safety'] == true) {
          chlSafetyExp++;
          if (!res.safetyHint.triggered) chlSafetyFn++;
        }
      }

      final report = {
        'entity_overall': {
          'tp': totalTp,
          'fp': totalFp,
          'fn': totalFn,
          'precision': double.parse(overallPrecision.toStringAsFixed(4)),
          'recall': double.parse(overallRecall.toStringAsFixed(4)),
        },
        'per_entity': {
          for (final e in entityStats.entries) e.key: e.value.toJson(),
        },
        'splits': {
          'english': enSummary,
          'hindi': hiSummary,
          'hinglish': hgSummary,
        },
        'ambiguity_separation': {
          'ambiguous_or_negated_count': ambTotal,
          'ambiguous_fallback_success': ambFallbackSuccess,
          'ambiguous_fallback_rate': double.parse(
            (ambFallbackSuccess / ambTotal).toStringAsFixed(4),
          ),
          'forced_top1_rate': double.parse(
            (forcedMatch / anmRows.length).toStringAsFixed(4),
          ),
        },
        'independent_challenge_set': {
          'total': chlRows.length,
          'lang_acc': double.parse(
            (chlLangOk / chlRows.length).toStringAsFixed(4),
          ),
          'top1_acc': double.parse(
            (chlTop1 / chlRows.length).toStringAsFixed(4),
          ),
          'top3_acc': double.parse(
            (chlTop3 / chlRows.length).toStringAsFixed(4),
          ),
          'safety_expected': chlSafetyExp,
          'safety_fn': chlSafetyFn,
        },
      };
      // ignore: avoid_print
      print('V1_1_DETAILED_METRICS_JSON=${jsonEncode(report)}');

      await coord.dispose();
    },
  );
}
