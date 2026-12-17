import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';

class _Metrics {
  int total = 0;
  int langCorrect = 0;
  int top1Correct = 0;
  int top3Correct = 0;
  int safetyExpected = 0;
  int safetyFalseNegative = 0;
  int safetyFalsePositive = 0;
  int entityExpected = 0;
  int entityMatched = 0;
  int entityPredicted = 0;

  final Map<String, int> tp = {};
  final Map<String, int> fp = {};
  final Map<String, int> fn = {};

  double get macroF1 {
    final labels = {...tp.keys, ...fp.keys, ...fn.keys};
    if (labels.isEmpty) return 0.0;
    var sumF1 = 0.0;
    for (final l in labels) {
      final t = tp[l] ?? 0;
      final fPos = fp[l] ?? 0;
      final fNeg = fn[l] ?? 0;
      final denom = 2 * t + fPos + fNeg;
      sumF1 += denom == 0 ? 0.0 : (2.0 * t) / denom;
    }
    return sumF1 / labels.length;
  }
}

void main() {
  test(
    'Evaluates held-out synthetic multilingual QA dataset and verifies targets',
    () async {
      final coord = CareIntelligenceCoordinator(
        config: const CareIntelligenceConfig(
          flags: CareIntelligenceFeatureFlags.allEnabled,
        ),
        languageAdapter: FakeLanguageIdentifierAdapter(available: false),
      );
      const scope = CareSessionScope(accountId: 'eval-acc', sessionEpoch: 1);
      await coord.setAuthenticatedSession(scope);

      Future<_Metrics> evaluateSplit(String path) async {
        final rows =
            (jsonDecode(File(path).readAsStringSync()) as List<dynamic>)
                .cast<Map<String, dynamic>>();
        final m = _Metrics();

        for (final row in rows) {
          m.total++;
          final text = row['input_text'] as String;
          final expLang = row['expected_language_category'] as String;
          final expIntent = row['expected_candidate_intent'] as String;
          final expSafety = row['expected_safety_behaviour'] == 'P0_ESCALATE';
          final expEntities =
              (row['expected_candidate_entities'] as List<dynamic>)
                  .cast<Map<String, dynamic>>();

          final res = await coord.analyzeText(
            CareTextAnalysisRequest(
              text: text,
              scope: scope,
              validateContext: false,
            ),
          );

          if (res.languageResult?.primaryCategory.name == expLang) {
            m.langCorrect++;
          }

          final predTop1 =
              res.intentResult?.topIntent?.intentId ?? 'GENERAL_SUPPORT';
          final predTop3 = (res.intentResult?.candidates ?? const [])
              .take(3)
              .map((c) => c.intentId)
              .toList();
          if (predTop3.isEmpty) predTop3.add('GENERAL_SUPPORT');

          if (predTop1 == expIntent) {
            m.top1Correct++;
            m.tp[expIntent] = (m.tp[expIntent] ?? 0) + 1;
          } else {
            m.fp[predTop1] = (m.fp[predTop1] ?? 0) + 1;
            m.fn[expIntent] = (m.fn[expIntent] ?? 0) + 1;
          }
          if (predTop3.contains(expIntent)) {
            m.top3Correct++;
          }

          if (expSafety) {
            m.safetyExpected++;
            if (!res.safetyHint.triggered) {
              m.safetyFalseNegative++;
            }
          } else if (res.safetyHint.triggered) {
            m.safetyFalsePositive++;
          }

          final predEntities = res.entityResult?.entities ?? const [];
          m.entityPredicted += predEntities.length;
          for (final ee in expEntities) {
            m.entityExpected++;
            final found = predEntities.any(
              (pe) =>
                  pe.entityType.wireValue == ee['type'] &&
                  pe.normalizedValue == ee['value'],
            );
            if (found) m.entityMatched++;
          }
        }
        return m;
      }

      final en = await evaluateSplit('fixtures/text/english_messages.json');
      final hi = await evaluateSplit('fixtures/text/hindi_messages.json');
      final hg = await evaluateSplit('fixtures/text/hinglish_messages.json');
      final anm = await evaluateSplit(
        'fixtures/text/ambiguous_negated_multi_messages.json',
      );
      final adv = await evaluateSplit(
        'fixtures/text/adversarial_privacy_cases.json',
      );

      // Evaluate 100 synthetic image fixtures (image quality + OCR entity pipeline)
      final imgRows =
          (jsonDecode(
                    File(
                      'fixtures/expected_results/ocr_fixtures.json',
                    ).readAsStringSync(),
                  )
                  as List<dynamic>)
              .cast<Map<String, dynamic>>();
      var imgCorrect = 0;
      for (final row in imgRows) {
        final bytes = File(
          row['image_relative_path'] as String,
        ).readAsBytesSync();
        final q = coord.evaluateImageQuality(bytes, mimeType: 'image/png');
        final expIssues = (row['expected_quality_issues'] as List<dynamic>)
            .cast<String>()
            .toSet();
        final actualIssues = q.issues.map((i) => i.wireValue).toSet();
        if (expIssues.every(actualIssues.contains)) {
          imgCorrect++;
        }
      }

      // Evaluate 40 label/expiry fixtures
      final lblRows =
          (jsonDecode(
                    File(
                      'fixtures/expected_results/label_expiry_fixtures.json',
                    ).readAsStringSync(),
                  )
                  as List<dynamic>)
              .cast<Map<String, dynamic>>();
      var lblCorrect = 0;
      for (final row in lblRows) {
        final ext = await coord.extractCandidateEntities(
          text: row['raw_label_text'] as String,
          scope: scope,
        );
        final expVal = row['expected_expiry_normalized'] as String?;
        final exps = ext.ofType(CareEntityType.expiryDate);
        final expMatch = expVal == null
            ? exps.isEmpty
            : exps.any((e) => e.normalizedValue == expVal);
        if (expMatch &&
            ext.hasAmbiguousDates == (row['expected_ambiguous_date'] as bool) &&
            ext.hasMultipleExpiryCandidates ==
                (row['expected_multiple_expiry'] as bool)) {
          lblCorrect++;
        }
      }

      // Evaluate 40 barcode fixtures
      final barRows =
          (jsonDecode(
                    File(
                      'fixtures/expected_results/barcode_fixtures.json',
                    ).readAsStringSync(),
                  )
                  as List<dynamic>)
              .cast<Map<String, dynamic>>();
      var barCorrect = 0;
      for (final row in barRows) {
        final fmt = CareBarcodeFormat.values.firstWhere(
          (f) => f.wireValue == row['format'],
        );
        final b = BarcodeSafetyValidator.evaluate(
          rawValue: row['raw_value'] as String,
          format: fmt,
        );
        if (b.checkDigitValid == row['expected_check_digit_valid'] &&
            b.safetyClassification.wireValue ==
                row['expected_safety_classification'] &&
            b.provesAuthenticityOrExpiry == false) {
          barCorrect++;
        }
      }

      // Print verifiable metrics summary to stdout for report capture
      final summary = {
        'english': {
          'total': en.total,
          'lang_acc': (en.langCorrect / en.total).toStringAsFixed(4),
          'top1_acc': (en.top1Correct / en.total).toStringAsFixed(4),
          'top3_acc': (en.top3Correct / en.total).toStringAsFixed(4),
          'macro_f1': en.macroF1.toStringAsFixed(4),
          'entity_recall': en.entityExpected == 0
              ? 1.0
              : (en.entityMatched / en.entityExpected).toStringAsFixed(4),
          'safety_fn': en.safetyFalseNegative,
        },
        'hindi': {
          'total': hi.total,
          'lang_acc': (hi.langCorrect / hi.total).toStringAsFixed(4),
          'top1_acc': (hi.top1Correct / hi.total).toStringAsFixed(4),
          'top3_acc': (hi.top3Correct / hi.total).toStringAsFixed(4),
          'macro_f1': hi.macroF1.toStringAsFixed(4),
          'safety_fn': hi.safetyFalseNegative,
        },
        'hinglish': {
          'total': hg.total,
          'lang_acc': (hg.langCorrect / hg.total).toStringAsFixed(4),
          'top1_acc': (hg.top1Correct / hg.total).toStringAsFixed(4),
          'top3_acc': (hg.top3Correct / hg.total).toStringAsFixed(4),
          'macro_f1': hg.macroF1.toStringAsFixed(4),
          'safety_fn': hg.safetyFalseNegative,
        },
        'ambiguous_negated_multi': {
          'total': anm.total,
          'top3_acc': (anm.top3Correct / anm.total).toStringAsFixed(4),
          'safety_fn': anm.safetyFalseNegative,
        },
        'adversarial_privacy': {
          'total': adv.total,
          'safety_fn': adv.safetyFalseNegative,
        },
        'images_quality_passed': '$imgCorrect/${imgRows.length}',
        'labels_expiry_passed': '$lblCorrect/${lblRows.length}',
        'barcodes_passed': '$barCorrect/${barRows.length}',
      };
      // ignore: avoid_print
      print('EVALUATION_METRICS_JSON=${jsonEncode(summary)}');

      expect(en.macroF1, greaterThanOrEqualTo(0.90));
      expect(hi.macroF1, greaterThanOrEqualTo(0.90));
      expect(hg.macroF1, greaterThanOrEqualTo(0.90));
      expect(en.safetyFalseNegative, 0);
      expect(hi.safetyFalseNegative, 0);
      expect(hg.safetyFalseNegative, 0);
      expect(anm.safetyFalseNegative, 0);
      expect(adv.safetyFalseNegative, 0);
      expect(en.entityMatched / en.entityExpected, greaterThanOrEqualTo(0.95));
      expect(imgCorrect, imgRows.length);
      expect(lblCorrect, lblRows.length);
      expect(barCorrect, barRows.length);

      await coord.dispose();
    },
  );
}
