import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import 'package:image/image.dart' as img;

double _percentile(List<double> sorted, double p) {
  if (sorted.isEmpty) return 0.0;
  final idx = ((p / 100.0) * (sorted.length - 1)).round().clamp(
    0,
    sorted.length - 1,
  );
  return sorted[idx];
}

void main() {
  test(
    'Measures pure-Dart P50/P95 latencies (zero fabricated timings)',
    () async {
      const scope = CareSessionScope(accountId: 'perf-1', sessionEpoch: 1);

      // 1. Cold coordinator construction
      final coldSw = Stopwatch()..start();
      final coord = CareIntelligenceCoordinator(
        config: const CareIntelligenceConfig(
          flags: CareIntelligenceFeatureFlags.allEnabled,
        ),
        languageAdapter: FakeLanguageIdentifierAdapter(available: false),
        ocrAdapter: FakeOcrAdapter(linesByPath: {}),
        barcodeAdapter: FakeBarcodeScannerAdapter(),
      );
      await coord.setAuthenticatedSession(scope);
      coldSw.stop();

      // Warmup
      await coord.analyzeText(
        const CareTextAnalysisRequest(
          text: 'Where is my order HT10248?',
          scope: scope,
        ),
      );

      final textLatenciesUs = <double>[];
      final langLatenciesUs = <double>[];
      final intentLatenciesUs = <double>[];
      final entityLatenciesUs = <double>[];

      for (var i = 0; i < 100; i++) {
        final msg =
            'Payment cut gaya but order HT-20261216-P$i confirm nahi hua UTR 43501928${i.toString().padLeft(4, '0')} ₹1,299.50';

        final swLang = Stopwatch()..start();
        await coord.identifyLanguage(msg, scope: scope);
        swLang.stop();
        langLatenciesUs.add(swLang.elapsedMicroseconds / 1000.0);

        final swIntent = Stopwatch()..start();
        await coord.suggestIntent(msg, scope: scope);
        swIntent.stop();
        intentLatenciesUs.add(swIntent.elapsedMicroseconds / 1000.0);

        final swEnt = Stopwatch()..start();
        await coord.extractCandidateEntities(text: msg, scope: scope);
        swEnt.stop();
        entityLatenciesUs.add(swEnt.elapsedMicroseconds / 1000.0);

        final swFull = Stopwatch()..start();
        await coord.analyzeText(
          CareTextAnalysisRequest(text: msg, scope: scope),
        );
        swFull.stop();
        textLatenciesUs.add(swFull.elapsedMicroseconds / 1000.0);
      }

      // Image quality benchmark (20 iterations on 800x600 PNG)
      final sampleImg = img.Image(width: 800, height: 600);
      img.fill(sampleImg, color: img.ColorRgb8(230, 230, 230));
      final pngBytes = Uint8List.fromList(img.encodePng(sampleImg));
      final imgQualityMs = <double>[];
      for (var i = 0; i < 20; i++) {
        final swImg = Stopwatch()..start();
        coord.evaluateImageQuality(pngBytes, mimeType: 'image/png');
        swImg.stop();
        imgQualityMs.add(swImg.elapsedMicroseconds / 1000.0);
      }

      for (final list in [
        textLatenciesUs,
        langLatenciesUs,
        intentLatenciesUs,
        entityLatenciesUs,
        imgQualityMs,
      ]) {
        list.sort();
      }

      final report = {
        'cold_init_ms': (coldSw.elapsedMicroseconds / 1000.0).toStringAsFixed(
          3,
        ),
        'language_id_ms': {
          'p50': _percentile(langLatenciesUs, 50).toStringAsFixed(3),
          'p95': _percentile(langLatenciesUs, 95).toStringAsFixed(3),
        },
        'intent_classification_ms': {
          'p50': _percentile(intentLatenciesUs, 50).toStringAsFixed(3),
          'p95': _percentile(intentLatenciesUs, 95).toStringAsFixed(3),
        },
        'entity_extraction_ms': {
          'p50': _percentile(entityLatenciesUs, 50).toStringAsFixed(3),
          'p95': _percentile(entityLatenciesUs, 95).toStringAsFixed(3),
        },
        'full_text_pipeline_ms': {
          'p50': _percentile(textLatenciesUs, 50).toStringAsFixed(3),
          'p95': _percentile(textLatenciesUs, 95).toStringAsFixed(3),
        },
        'image_quality_800x600_ms': {
          'p50': _percentile(imgQualityMs, 50).toStringAsFixed(3),
          'p95': _percentile(imgQualityMs, 95).toStringAsFixed(3),
        },
      };
      // ignore: avoid_print
      print('BENCHMARK_METRICS_JSON=${jsonEncode(report)}');

      expect(_percentile(textLatenciesUs, 95), lessThan(50.0));
      await coord.dispose();
    },
  );
}
