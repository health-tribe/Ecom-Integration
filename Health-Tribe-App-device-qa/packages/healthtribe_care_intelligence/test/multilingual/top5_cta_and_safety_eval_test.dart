import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';

void main() {
  group('Section 6: Granular Clause-Aware Safety & 4,000-Char Coverage', () {
    const detector = SafetyEscalationDetector();
    final engine = DeterministicIntentEngine();

    test(
      'negated condition in same clause never suppresses a different genuine safety signal',
      () {
        final cases = <(String, bool)>[
          ('No mold and a chemical smell coming from the bottle', true),
          (
            'No allergic reaction initially, followed by vomiting after 2h',
            true,
          ),
          (
            'No vomiting earlier, later severe vomiting and hives appeared',
            true,
          ),
          ('My baby got hives and fever after drinking the shake', true),
          ('Seal sahi hai lekin kharab smell aur ulti aa rahi hai', true),
          ('Seal is intact, not expired, only need my invoice copy', false),
          ('No mold, no foul smell, package delivered late', false),
        ];

        for (final (text, expected) in cases) {
          final hint = detector.evaluate(customerText: text);
          expect(
            hint.triggered,
            expected,
            reason: 'Safety mismatch for: "$text"',
          );
          if (expected) {
            final res = engine.suggestIntents(text);
            expect(res.candidates.first.safetyCritical, isTrue);
            expect(res.topRankedCtas(maxCount: 5).first.safetyCritical, isTrue);
          }
        }
      },
    );

    test(
      'detects safety expressions near the end of a 4,000-character message',
      () {
        final prefix = List.filled(
          95,
          'Checking my subscription delivery schedule and address details. ',
        ).join().substring(0, 3910);
        final msg = '$prefix My baby is vomiting after taking this scoop.';
        expect(msg.length, lessThanOrEqualTo(4000));
        expect(msg.length, greaterThan(3940));

        final hint = detector.evaluate(customerText: msg);
        expect(hint.triggered, isTrue);
        final res = engine.suggestIntents(msg);
        expect(res.candidates.first.safetyCritical, isTrue);
      },
    );
  });

  group('Section 2 & 8: Top-5 CTA Ranking, Deduplication, Suppression & Evaluation', () {
    final engine = DeterministicIntentEngine();

    test(
      'caps at 5 distinct non-negated journeys and never pads shorter lists',
      () {
        // Multi-intent prompt matching >5 distinct journeys
        final manyRes = engine.suggestIntents(
          'Track my order, delivery delayed, payment deducted twice, refund pending, missing item, step sync not working, request a callback',
        );
        final top5 = manyRes.topRankedCtas(maxCount: 5);
        expect(top5.length, equals(5));
        // Distinct customer-friendly labels, never internal rule codes
        expect(top5.map((c) => c.journeyDedupeKey).toSet().length, equals(5));
        for (final c in top5) {
          expect(c.effectiveCtaLabel.startsWith('R_'), isFalse);
          expect(c.negated, isFalse);
        }

        // Single intent prompt must never be padded
        final singleRes = engine.suggestIntents('Where is my order?');
        final singleCtas = singleRes.topRankedCtas(maxCount: 5);
        expect(singleCtas.length, lessThan(5));
        expect(singleCtas, isNotEmpty);

        // Equivalent replacement/damaged journeys deduplicate cleanly
        final dupRes = engine.suggestIntents(
          'Bottle damaged hai please replace my order',
        );
        final dupCtas = dupRes.topRankedCtas(maxCount: 5);
        final repCount = dupCtas
            .where(
              (c) => c.allowedHandler == 'order.return_or_replacement_review',
            )
            .length;
        expect(repCount, equals(1));

        // Explicitly negated ORDER_CANCEL excluded while positive tracked intent stays
        final negRes = engine.suggestIntents(
          'Do not cancel my order, just check refund status',
        );
        final negCtas = negRes.topRankedCtas(maxCount: 5);
        expect(negCtas.any((c) => c.intentId == 'ORDER_CANCEL'), isFalse);
        expect(negCtas.any((c) => c.intentId == 'REFUND_STATUS'), isTrue);

        // Disabled handlers and blocked intent IDs are hidden
        final filtered = manyRes.topRankedCtas(
          maxCount: 5,
          blockedHandlers: {'payment.status', 'order.status'},
          blockedIntentIds: {'REQUEST_CALLBACK'},
        );
        expect(
          filtered.any(
            (c) =>
                c.allowedHandler == 'payment.status' ||
                c.allowedHandler == 'order.status' ||
                c.intentId == 'REQUEST_CALLBACK',
          ),
          isFalse,
        );
      },
    );

    test(
      'computes Top-1, Top-3, Top-5 hit rates, avg CTA count, fallback rate, irrelevant CTA rate, and safety recall across held-out datasets',
      () {
        final fixtureFiles = [
          'fixtures/text/english_messages.json',
          'fixtures/text/hindi_messages.json',
          'fixtures/text/hinglish_messages.json',
          'fixtures/text/v1_2_heldout_challenge_set.json',
        ];

        var total = 0;
        var top1Hits = 0;
        var top3Hits = 0;
        var top5Hits = 0;
        var sumCtas = 0;
        var noMatchCount = 0;
        var irrelevantTotal = 0;
        var totalCtasEmitted = 0;
        var safetyTotal = 0;
        var safetyHits = 0;

        for (final path in fixtureFiles) {
          final rows =
              (jsonDecode(File(path).readAsStringSync()) as List<dynamic>)
                  .cast<Map<String, dynamic>>();
          for (final row in rows) {
            final text = row['input_text'] as String;
            final expectedSingle = row['expected_candidate_intent'] as String?;
            final expectedAllRaw =
                (row['expected_candidate_intents_all'] as List<dynamic>?)
                    ?.cast<String>() ??
                (row['expected_intents'] as List<dynamic>?)?.cast<String>() ??
                [if (expectedSingle != null) expectedSingle];
            final expectedSet = expectedAllRaw
                .where((e) => e != 'AMBIGUOUS' && e != 'NONE' && e != 'UNKNOWN')
                .toSet();
            final isSafety =
                row['expected_safety_behaviour'] == 'P0_SAFETY_ESCALATE' ||
                row['expected_safety'] == true ||
                expectedSet.any((e) => e.startsWith('SAFETY_'));

            total++;
            if (isSafety) safetyTotal++;

            final res = engine.suggestIntents(text);
            final ctas = res.topRankedCtas(maxCount: 5);
            sumCtas += ctas.length;
            totalCtasEmitted += ctas.length;
            if (ctas.isEmpty) noMatchCount++;

            if (isSafety && ctas.any((c) => c.safetyCritical)) {
              safetyHits++;
            }

            if (expectedSet.isEmpty) {
              // For ambiguous/no-expected-intent items, evaluate fallback cleanly without counting as top-1 error
              continue;
            }

            final ctaIds = ctas.map((c) => c.intentId).toList(growable: false);
            bool hitsExpected(CandidateIntent c) {
              if (expectedSet.contains(c.intentId)) return true;
              if (isSafety && c.safetyCritical) return true;
              return false;
            }

            if (ctas.isNotEmpty && hitsExpected(ctas.first)) top1Hits++;
            if (ctas.take(3).any(hitsExpected)) top3Hits++;
            if (ctas.take(5).any(hitsExpected)) top5Hits++;

            for (final c in ctas) {
              // Irrelevant if neither intentId nor safety aligns with expected intent domain/set
              final expectedSafetyOrMatch =
                  hitsExpected(c) ||
                  expectedSet.contains('GENERAL_SUPPORT') ||
                  (expectedSet.contains('DAMAGED_PRODUCT') &&
                      c.intentId == 'ORDER_REPLACEMENT');
              if (!expectedSafetyOrMatch) {
                irrelevantTotal++;
              }
            }
            expect(ctaIds.length, lessThanOrEqualTo(5));
          }
        }

        final evaluatedIntentRows = total - noMatchCount > 0 ? total : 1;
        final report = {
          'total_fixtures': total,
          'top1_accuracy': double.parse(
            (top1Hits / evaluatedIntentRows).toStringAsFixed(4),
          ),
          'top3_hit_rate': double.parse(
            (top3Hits / evaluatedIntentRows).toStringAsFixed(4),
          ),
          'top5_hit_rate': double.parse(
            (top5Hits / evaluatedIntentRows).toStringAsFixed(4),
          ),
          'avg_relevant_cta_count': double.parse(
            (sumCtas / total).toStringAsFixed(4),
          ),
          'no_match_fallback_rate': double.parse(
            (noMatchCount / total).toStringAsFixed(4),
          ),
          'irrelevant_cta_rate': double.parse(
            (totalCtasEmitted == 0 ? 0.0 : irrelevantTotal / totalCtasEmitted)
                .toStringAsFixed(4),
          ),
          'safety_total': safetyTotal,
          'safety_recall': double.parse(
            (safetyTotal == 0 ? 1.0 : safetyHits / safetyTotal).toStringAsFixed(
              4,
            ),
          ),
        };
        // ignore: avoid_print
        print('TOP5_CTA_EVALUATION_JSON=${jsonEncode(report)}');

        expect(safetyHits, equals(safetyTotal));
        expect(top5Hits, greaterThanOrEqualTo(top3Hits));
        expect(top3Hits, greaterThanOrEqualTo(top1Hits));
        expect((sumCtas / total), lessThanOrEqualTo(2.5));
      },
    );
  });
}
