import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('ht_phase1a_startup_test_');
    Hive.init(tempDir.path);
    DioClient.instance.init();
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  setUp(() async {
    await OfficialChallengesService.instance.clearCache();
    await HiveService.instance.clear('discover_official_challenges_v1');
  });

  test('1. Concurrent loadChallenges() calls produce one catalog network request', () async {
    int catalogHits = 0;
    final gate = Completer<void>();
    final dio = DioClient.instance.dio;
    final interceptor = InterceptorsWrapper(
      onRequest: (options, handler) async {
        if (options.path.contains('/api/challenges-v2/official/available')) {
          catalogHits++;
          await gate.future;
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'challenges': [
                  {
                    'id': 'c0a8010e-7f1b-4d32-9c44-554400000101',
                    'title': 'Single Flight Challenge',
                    'description': 'Deduped',
                  },
                ],
              },
            ),
          );
          return;
        }
        handler.next(options);
      },
    );
    dio.interceptors.insert(0, interceptor);

    final notifier = DiscoverChallengesNotifier();
    try {
      // Constructor already started one loadChallenges(); fire two more concurrently.
      final f1 = notifier.loadChallenges();
      final f2 = notifier.loadChallenges();

      gate.complete();
      await Future.wait([f1, f2]);

      expect(catalogHits, 1);
      expect(notifier.state.allChallenges, hasLength(1));
      expect(notifier.state.allChallenges.first.title, 'Single Flight Challenge');
    } finally {
      notifier.dispose();
      dio.interceptors.remove(interceptor);
    }
  });

  test('2. Constructor and auth-style initialization via ProviderContainer produce one catalog request', () async {
    int catalogHits = 0;
    final gate = Completer<void>();
    final dio = DioClient.instance.dio;
    final interceptor = InterceptorsWrapper(
      onRequest: (options, handler) async {
        if (options.path.contains('/api/challenges-v2/official/available')) {
          catalogHits++;
          await gate.future;
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'challenges': [
                  {
                    'id': 'c0a8010e-7f1b-4d32-9c44-554400000102',
                    'title': 'Auth + Constructor Shared',
                    'description': 'No duplicate',
                  },
                ],
              },
            ),
          );
          return;
        }
        handler.next(options);
      },
    );
    dio.interceptors.insert(0, interceptor);

    final container = ProviderContainer();
    try {
      // Simulates AuthController._markAuthenticated() calling loadChallenges()
      // right as DiscoverChallengesNotifier is constructed.
      final authCall = container.read(discoverChallengesProvider.notifier).loadChallenges();
      final uiCall = container.read(discoverChallengesProvider.notifier).loadChallenges();

      gate.complete();
      await Future.wait([authCall, uiCall]);

      expect(catalogHits, 1);
      expect(container.read(discoverChallengesProvider).allChallenges, hasLength(1));
    } finally {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      container.dispose();
      dio.interceptors.remove(interceptor);
    }
  });

  test('3 & 4. Cached catalog hydration and network refresh trigger zero overview API requests', () async {
    await HiveService.instance.putCache(
      'discover_official_challenges_v1',
      'available_challenges',
      [
        {
          'id': 'c0a8010e-7f1b-4d32-9c44-554400000103',
          'title': 'Cached Challenge',
          'description': 'From Hive',
        },
      ],
      ttl: const Duration(hours: 24),
    );

    int catalogHits = 0;
    int overviewHits = 0;
    final dio = DioClient.instance.dio;
    final interceptor = InterceptorsWrapper(
      onRequest: (options, handler) async {
        if (options.path.contains('/api/challenges-v2/official/available')) {
          catalogHits++;
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'challenges': [
                  {
                    'id': 'c0a8010e-7f1b-4d32-9c44-554400000103',
                    'title': 'Refreshed Challenge',
                    'description': 'From API',
                  },
                ],
              },
            ),
          );
          return;
        }
        if (options.path.contains('/overview')) {
          overviewHits++;
          handler.reject(
            DioException(requestOptions: options, message: 'Unexpected overview call'),
          );
          return;
        }
        handler.next(options);
      },
    );
    dio.interceptors.insert(0, interceptor);

    final notifier = DiscoverChallengesNotifier();
    try {
      await notifier.loadChallenges();
      await notifier.loadChallenges(forceRefresh: true);

      expect(catalogHits, 2);
      expect(overviewHits, 0);
      expect(notifier.state.allChallenges.first.title, 'Refreshed Challenge');
    } finally {
      notifier.dispose();
      dio.interceptors.remove(interceptor);
    }
  });

  test('5 & 6. Selecting a challenge retrieves its overview and deduplicates concurrent overview requests', () async {
    const challengeId = 'c0a8010e-7f1b-4d32-9c44-554400000104';
    int overviewHits = 0;
    final gate = Completer<void>();
    final dio = DioClient.instance.dio;
    final interceptor = InterceptorsWrapper(
      onRequest: (options, handler) async {
        if (options.path.contains('/api/challenges-v2/official/$challengeId/overview')) {
          overviewHits++;
          await gate.future;
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'title': 'On-Demand Overview',
                'description': 'Loaded when opened',
                'duration_days': 10,
                'joined_count': 7,
              },
            ),
          );
          return;
        }
        handler.next(options);
      },
    );
    dio.interceptors.insert(0, interceptor);

    try {
      final f1 = OfficialChallengesService.instance.fetchOverview(challengeId);
      final f2 = OfficialChallengesService.instance.fetchOverview(challengeId);
      gate.complete();

      final results = await Future.wait([f1, f2]);
      expect(overviewHits, 1);
      expect(results[0]?.title, 'On-Demand Overview');
      expect(results[1]?.title, 'On-Demand Overview');
    } finally {
      dio.interceptors.remove(interceptor);
    }
  });

  test('7. Failed network operation resets in-flight state and can be retried successfully', () async {
    int attempt = 0;
    final dio = DioClient.instance.dio;
    final interceptor = InterceptorsWrapper(
      onRequest: (options, handler) async {
        if (options.path.contains('/api/challenges-v2/official/available')) {
          attempt++;
          if (attempt == 1) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError,
                message: 'Offline',
              ),
            );
            return;
          }
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'challenges': [
                  {
                    'id': 'c0a8010e-7f1b-4d32-9c44-554400000105',
                    'title': 'Recovered Challenge',
                    'description': 'Retry succeeded',
                  },
                ],
              },
            ),
          );
          return;
        }
        handler.next(options);
      },
    );
    dio.interceptors.insert(0, interceptor);

    final notifier = DiscoverChallengesNotifier();
    try {
      await notifier.loadChallenges();
      expect(attempt, 1);
      expect(notifier.state.allChallenges, isEmpty);
      expect(notifier.state.isLoading, isFalse);

      await notifier.loadChallenges();
      expect(attempt, 2);
      expect(notifier.state.allChallenges, hasLength(1));
      expect(notifier.state.allChallenges.first.title, 'Recovered Challenge');
    } finally {
      notifier.dispose();
      dio.interceptors.remove(interceptor);
    }
  });

  test('8. Stale request cannot overwrite state after logout / account switch (clearCache)', () async {
    int attempt = 0;
    final userAGate = Completer<void>();
    final dio = DioClient.instance.dio;
    final interceptor = InterceptorsWrapper(
      onRequest: (options, handler) async {
        if (options.path.contains('/api/challenges-v2/official/available')) {
          attempt++;
          if (attempt == 1) {
            await userAGate.future;
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'challenges': [
                    {
                      'id': 'c0a8010e-7f1b-4d32-9c44-554400000106',
                      'title': 'User A Stale Challenge',
                      'description': 'Should be discarded',
                    },
                  ],
                },
              ),
            );
            return;
          }
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'challenges': [
                  {
                    'id': 'c0a8010e-7f1b-4d32-9c44-554400000107',
                    'title': 'User B Fresh Challenge',
                    'description': 'Active account',
                  },
                ],
              },
            ),
          );
          return;
        }
        handler.next(options);
      },
    );
    dio.interceptors.insert(0, interceptor);

    final notifier = DiscoverChallengesNotifier();
    try {
      // Allow User A's request to enter flight, then simulate logout + User B login.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await notifier.clearCache();

      final userBLoad = notifier.loadChallenges();
      await userBLoad;
      expect(notifier.state.allChallenges.single.title, 'User B Fresh Challenge');

      // Now User A's slow response resolves — must NOT overwrite User B's state.
      userAGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(notifier.state.allChallenges.single.title, 'User B Fresh Challenge');
    } finally {
      notifier.dispose();
      dio.interceptors.remove(interceptor);
    }
  });

  test('9. Explicit refresh retrieves fresh catalog data', () async {
    int attempt = 0;
    final dio = DioClient.instance.dio;
    final interceptor = InterceptorsWrapper(
      onRequest: (options, handler) async {
        if (options.path.contains('/api/challenges-v2/official/available')) {
          attempt++;
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'challenges': [
                  {
                    'id': 'c0a8010e-7f1b-4d32-9c44-554400000108',
                    'title': attempt == 1 ? 'Initial Catalog' : 'Explicitly Refreshed Catalog',
                    'description': 'Version $attempt',
                  },
                ],
              },
            ),
          );
          return;
        }
        handler.next(options);
      },
    );
    dio.interceptors.insert(0, interceptor);

    final notifier = DiscoverChallengesNotifier();
    try {
      await notifier.loadChallenges();
      expect(notifier.state.allChallenges.single.title, 'Initial Catalog');

      await notifier.loadChallenges(forceRefresh: true);
      expect(attempt, 2);
      expect(notifier.state.allChallenges.single.title, 'Explicitly Refreshed Catalog');
    } finally {
      notifier.dispose();
      dio.interceptors.remove(interceptor);
    }
  });
}
