import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/commerce_repository.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/demo_commerce_repository.dart';

/// Live HTTP integration tests targeting a running local QA backend
/// (e.g. `http://127.0.0.1:8765`). Distinguished cleanly from mocked transport
/// widget tests in `test/discover_product_journey_test.dart`.
void main() {
  const baseUrl = String.fromEnvironment(
    'LIVE_QA_BACKEND_URL',
    defaultValue: 'http://127.0.0.1:8765',
  );

  Future<bool> isServerReachable() async {
    try {
      final res = await Dio(
        BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: const Duration(seconds: 2),
          receiveTimeout: const Duration(seconds: 2),
        ),
      ).get<dynamic>('/health');
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  group('Live Local HTTP QA Backend Integration', () {
    test('Real HTTP ApiCommerceRepository fetches catalogue, query/brand/category filters & FORME BCAA detail', () async {
      final reachable = await isServerReachable();
      if (!reachable) {
        markTestSkipped('Live QA backend not reachable at $baseUrl');
        return;
      }

      final dio = Dio(BaseOptions(baseUrl: baseUrl));
      final repo = ApiCommerceRepository(dioCommerceRequest(dio), mediaBaseUrl: baseUrl);

      final all = await repo.catalog();
      expect(all.length, greaterThanOrEqualTo(2));
      expect(
        all.any((p) => p.productCode == 'DEMO_FORME_BCAA' || p.id == 'DEMO_FORME_BCAA'),
        isTrue,
      );
      expect(
        all.any(
          (p) =>
              p.productCode == 'DEMO_FORME_PROTEIN_BAR' ||
              p.id == 'DEMO_FORME_PROTEIN_BAR',
        ),
        isTrue,
      );

      final byQuery = await repo.catalog(query: 'BCAA');
      expect(
        byQuery.any((p) => p.title.toLowerCase().contains('bcaa')),
        isTrue,
      );

      final byBrand = await repo.catalog(brandId: 'DEMO_FORME');
      expect(byBrand.length, 2);
      expect(byBrand.every((p) => p.brandId == 'DEMO_FORME'), isTrue);

      final byCategory = await repo.catalog(categoryId: 'SPORTS_NUTRITION');
      expect(
        byCategory.any((p) => p.categoryCode == 'SPORTS_NUTRITION'),
        isTrue,
      );

      final bcaaDetail = await repo.product('DEMO_FORME_BCAA');
      expect(
        bcaaDetail.listings.any(
          (l) => l.skuId == 'DEMO_FORME_BCAA_CL_300G' || l.skuCode == 'DEMO_FORME_BCAA_CL_300G',
        ),
        isTrue,
      );
    });

    test('Live local QA backend mode throws CommerceError on closed port without substituting fixtures', () async {
      final unreachableDio = Dio(
        BaseOptions(
          baseUrl: 'http://127.0.0.1:59999',
          connectTimeout: const Duration(milliseconds: 500),
          receiveTimeout: const Duration(milliseconds: 500),
        ),
      );
      final liveRepo = DemoCommerceRepository(
        qaCatalogMode: QaCatalogMode.liveLocalBackend,
        qaCatalogFixtures: [DemoCommerceRepository.sipper],
        liveRequest: dioCommerceRequest(unreachableDio),
      );

      await expectLater(
        () => liveRepo.catalog(),
        throwsA(isA<CommerceError>()),
      );
      stderr.writeln('[LIVE HTTP QA] Verified no silent fixture fallback on closed port 59999.');
    });
  });
}
