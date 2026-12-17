import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/challenges_coordinator.dart';
import 'package:health_tribe_app/features/challenges/services/challenges_repository.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';

import 'helpers/challenge_test_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('ht_p0_session_isolation_');
    Hive.init(tempDir.path);
    await HiveService.instance.getBox('official_challenge_overviews_cache');
    await HiveService.instance.getBox('discover_official_challenges_v1');
    await HiveService.instance.getBox('api_http_cache');
    DioClient.instance.init();
  });

  tearDownAll(() async {
    OfficialChallengesService.instance.resetAuthGateForTesting();
    await HiveService.instance.closeAll();
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    OfficialChallengesService.instance.resetAuthGateForTesting();
    DioClient.instance.refreshTokensForTesting = null;
    await OfficialChallengesService.instance.clearCache();
    await HiveService.instance.clear('discover_official_challenges_v1');
    await DioClient.instance.clearAuthSession(clearCache: true);
  });

  group('P0 Account & Session Isolation', () {
    const officialUuid = 'c0a8010e-7f1b-4d32-9c44-554400000111';

    test('unresolved auth gates personalized reads/writes and ignores legacy current_user / unscoped caches', () async {
      // Seed legacy current_user data in SharedPreferences and unscoped Hive keys.
      final legacyRepo = LocalChallengesRepository(initialAccountId: 'current_user');
      final walking = ChallengeTestFixtures.walking10k();
      await legacyRepo.saveEnrollment(
        ChallengeTestFixtures.enrollment(
          challengeId: walking.id,
          challenge: walking,
          completedDays: 3,
        ),
      );
      await HiveService.instance.putCache(
        'official_challenge_overviews_cache',
        officialUuid,
        {
          'title': 'Unscoped Legacy Overview',
          'description': 'Should not leak',
          'duration_days': 7,
          'joined_count': 99,
          'is_joined': true,
        },
        ttl: const Duration(hours: 1),
      );
      await HiveService.instance.putCache(
        'discover_official_challenges_v1',
        'available_challenges',
        [
          {
            'id': officialUuid,
            'title': 'Unscoped Legacy Catalog',
            'description': 'Should not leak',
            'is_joined': true,
          },
        ],
        ttl: const Duration(hours: 1),
      );

      int networkCalls = 0;
      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) {
          networkCalls++;
          handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.connectionError,
            ),
          );
        },
      );
      dio.interceptors.insert(0, interceptor);

      try {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final coordinator = container.read(challengesCoordinatorProvider);
        await coordinator.ensureInitialized();
        expect(coordinator.isAuthenticated, isFalse);
        expect(coordinator.currentAccountId, isNull);
        expect(coordinator.enrollments, isEmpty);

        // Mutations while auth is unresolved must be gated.
        final enrolled = await coordinator.enrollInChallenge(
          challengeId: walking.id,
          fallbackChallenge: walking,
        );
        expect(enrolled, isNull);
        expect(coordinator.enrollments, isEmpty);

        // OfficialChallengesService gated when auth gate is unauthenticated.
        OfficialChallengesService.instance.setAuthState(isAuthenticated: false);
        expect(
          await OfficialChallengesService.instance.fetchOverview(officialUuid),
          isNull,
        );
        final joinRes =
            await OfficialChallengesService.instance.joinOfficialChallenge(officialUuid);
        expect(joinRes.success, isFalse);
        expect(
          await OfficialChallengesService.instance.fetchEnrollments(),
          isEmpty,
        );
        expect(
          await OfficialChallengesService.instance.fetchProgress(officialUuid),
          isNull,
        );

        // DiscoverChallengesNotifier gated when auth gate is unauthenticated.
        final discoverNotifier = container.read(discoverChallengesProvider.notifier);
        discoverNotifier.setAuthState(isAuthenticated: false);
        await discoverNotifier.loadChallenges(forceRefresh: true);
        expect(container.read(discoverChallengesProvider).allChallenges, isEmpty);
        expect(networkCalls, 0);

        // Signing in as user_a must NOT inherit current_user or unscoped Hive caches.
        await coordinator.setAuthState(isAuthenticated: true, accountId: 'user_a');
        expect(coordinator.enrollments, isEmpty);

        OfficialChallengesService.instance.setAuthState(
          isAuthenticated: true,
          accountId: 'user_a',
        );
        expect(
          await OfficialChallengesService.instance.getPersistedOverview(officialUuid),
          isNull,
        );
      } finally {
        dio.interceptors.remove(interceptor);
      }
    });

    test('A-to-B account switch isolates per-account enrollments, Hive overviews, and Discover catalog', () async {
      final walking = ChallengeTestFixtures.walking10k();
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final coordinator = container.read(challengesCoordinatorProvider);

      // Sign in as user_a and save enrollment + scoped caches.
      await coordinator.setAuthState(isAuthenticated: true, accountId: 'user_a');
      final enrolledA = await coordinator.enrollInChallenge(
        challengeId: walking.id,
        fallbackChallenge: walking,
        awardJoinReward: false,
      );
      expect(enrolledA, isNotNull);
      expect(coordinator.isEnrolled(walking.id), isTrue);

      OfficialChallengesService.instance.setAuthState(
        isAuthenticated: true,
        accountId: 'user_a',
      );
      await HiveService.instance.putCache(
        'official_challenge_overviews_cache',
        'user_a_$officialUuid',
        {
          'title': 'User A Overview',
          'description': 'Joined by A',
          'duration_days': 7,
          'joined_count': 10,
          'enrollment_status': 'ACTIVE',
          'is_joined': true,
        },
        ttl: const Duration(hours: 1),
      );
      await HiveService.instance.putCache(
        'discover_official_challenges_v1',
        'user_a_available_challenges',
        [
          {
            'id': officialUuid,
            'title': 'User A Catalog Item',
            'description': 'Only for A',
          },
        ],
        ttl: const Duration(hours: 1),
      );

      // Switch to user_b.
      await coordinator.setAuthState(isAuthenticated: true, accountId: 'user_b');
      OfficialChallengesService.instance.setAuthState(
        isAuthenticated: true,
        accountId: 'user_b',
      );
      final discoverNotifier = container.read(discoverChallengesProvider.notifier);
      discoverNotifier.setAuthState(isAuthenticated: true, accountId: 'user_b');

      expect(coordinator.enrollments, isEmpty);
      expect(
        await OfficialChallengesService.instance.getPersistedOverview(officialUuid),
        isNull,
      );
      expect(container.read(discoverChallengesProvider).allChallenges, isEmpty);

      // Switch back to user_a and verify user_a's saved data is preserved and reloads.
      await coordinator.setAuthState(isAuthenticated: true, accountId: 'user_a');
      OfficialChallengesService.instance.setAuthState(
        isAuthenticated: true,
        accountId: 'user_a',
      );
      expect(coordinator.isEnrolled(walking.id), isTrue);
      final persistedA =
          await OfficialChallengesService.instance.getPersistedOverview(officialUuid);
      expect(persistedA?.title, 'User A Overview');
      expect(persistedA?.isJoined, isTrue);
    });

    test('logout followed by login to same account does not reuse old in-flight request or accept stale response', () async {
      final session1Gate = Completer<void>();
      int overviewHits = 0;

      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) async {
          if (options.path.contains('/overview')) {
            overviewHits++;
            final hitNumber = overviewHits;
            if (hitNumber == 1) {
              await session1Gate.future;
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'title': 'Stale Session 1 Overview',
                    'description': 'Old response',
                    'duration_days': 7,
                    'joined_count': 1,
                    'is_joined': false,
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
                  'title': 'Fresh Session 2 Overview',
                  'description': 'New response',
                  'duration_days': 14,
                  'joined_count': 42,
                  'is_joined': true,
                  'enrollment_status': 'ACTIVE',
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
        DioClient.instance.setAuthSession(accountId: 'user_a');
        OfficialChallengesService.instance.setAuthState(
          isAuthenticated: true,
          accountId: 'user_a',
        );

        // Start in-flight request in session 1.
        final session1Future =
            OfficialChallengesService.instance.fetchOverview(officialUuid);

        // Logout, then log back in as the SAME account user_a.
        await DioClient.instance.clearAuthSession(clearCache: true);
        OfficialChallengesService.instance.setAuthState(isAuthenticated: false);

        DioClient.instance.setAuthSession(accountId: 'user_a');
        OfficialChallengesService.instance.setAuthState(
          isAuthenticated: true,
          accountId: 'user_a',
        );

        // Session 2 starts a fresh request — must NOT reuse session 1's in-flight Future.
        final session2Result =
            await OfficialChallengesService.instance.fetchOverview(officialUuid);
        expect(overviewHits, 2);
        expect(session2Result?.title, 'Fresh Session 2 Overview');

        // Now session 1's delayed response arrives — must be rejected and NOT overwrite session 2.
        session1Gate.complete();
        final session1Result = await session1Future;
        expect(session1Result, isNull);
        expect(
          OfficialChallengesService.instance.getCachedOverview(officialUuid)?.title,
          'Fresh Session 2 Overview',
        );
        final persisted =
            await OfficialChallengesService.instance.getPersistedOverview(officialUuid);
        expect(persisted?.title, 'Fresh Session 2 Overview');
      } finally {
        if (!session1Gate.isCompleted) session1Gate.complete();
        dio.interceptors.remove(interceptor);
      }
    });

    test('old request finishing after A-to-B switch cannot pollute B memory, Hive, or remote sync', () async {
      final discoverGate = Completer<void>();
      final repoPostGate = Completer<void>();
      int discoverCalls = 0;
      int remoteEnrollmentPosts = 0;

      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) async {
          if (options.path.contains('/api/challenges-v2/official/available')) {
            discoverCalls++;
            if (discoverCalls == 1) {
              await discoverGate.future;
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'challenges': [
                      {
                        'id': officialUuid,
                        'title': 'Stale User A Challenge',
                        'description': 'From A',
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
                      'id': officialUuid,
                      'title': 'Fresh User B Challenge',
                      'description': 'From B',
                    },
                  ],
                },
              ),
            );
            return;
          }
          if (options.path == '/api/v1/challenges/enrollments' &&
              options.method.toUpperCase() == 'POST') {
            remoteEnrollmentPosts++;
            await repoPostGate.future;
            handler.resolve(Response(requestOptions: options, statusCode: 200));
            return;
          }
          handler.next(options);
        },
      );
      dio.interceptors.insert(0, interceptor);

      try {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final discoverNotifier = container.read(discoverChallengesProvider.notifier);

        // User A starts loading Discover catalog.
        DioClient.instance.setAuthSession(accountId: 'user_a');
        discoverNotifier.setAuthState(isAuthenticated: true, accountId: 'user_a');
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Also start a repository save under user_a.
        final localRepo = LocalChallengesRepository(initialAccountId: 'user_a');
        final remoteRepo = RemoteChallengesRepository(localFallback: localRepo, dio: dio);
        final walking = ChallengeTestFixtures.walking10k();
        final enrollmentA = ChallengeTestFixtures.enrollment(
          challengeId: walking.id,
          challenge: walking,
        );
        final saveFuture = remoteRepo.saveEnrollment(enrollmentA);

        // Switch to user_b while user_a's requests are still in flight.
        DioClient.instance.setAuthSession(accountId: 'user_b');
        discoverNotifier.setAuthState(isAuthenticated: true, accountId: 'user_b');
        await localRepo.setAccount('user_b');

        // Wait for user_b's fresh fetch to complete.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(
          container.read(discoverChallengesProvider).allChallenges.map((c) => c.title),
          ['Fresh User B Challenge'],
        );

        // Complete user_a's delayed responses.
        discoverGate.complete();
        repoPostGate.complete();
        await saveFuture;
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // User B's Discover state & Hive cache must remain clean.
        expect(
          container.read(discoverChallengesProvider).allChallenges.map((c) => c.title),
          ['Fresh User B Challenge'],
        );
        final userBCache = await HiveService.instance.getValidCache(
          'discover_official_challenges_v1',
          'user_b_available_challenges',
        );
        expect(userBCache, isA<List>());
        expect((userBCache as List).first['title'], 'Fresh User B Challenge');
        expect(remoteEnrollmentPosts, 0);

        // User B's LocalChallengesRepository must not have A's enrollment.
        expect(await localRepo.getEnrollments(), isEmpty);
      } finally {
        if (!discoverGate.isCompleted) discoverGate.complete();
        if (!repoPostGate.isCompleted) repoPostGate.complete();
        dio.interceptors.remove(interceptor);
      }
    });

    test('Dio 401 refresh path never retries old request with new session credentials', () async {
      final refreshGate = Completer<void>();
      final retriedAuthHeaders = <String?>[];
      int requestCount = 0;

      final dio = DioClient.instance.dio;
      final originalAdapter = dio.httpClientAdapter;
      dio.httpClientAdapter = _Mock401HttpClientAdapter(
        onFetch: (options) async {
          requestCount++;
          if (requestCount == 1) {
            return ResponseBody.fromString(
              jsonEncode({'detail': 'Unauthorized'}),
              401,
              headers: {
                Headers.contentTypeHeader: [Headers.jsonContentType],
              },
            );
          }
          retriedAuthHeaders.add(options.headers['Authorization']?.toString());
          return ResponseBody.fromString(
            jsonEncode({'ok': true}),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        },
      );

      DioClient.instance.setAuthSession(accountId: 'user_a');
      DioClient.instance.refreshTokensForTesting = () async {
        await refreshGate.future;
        return AuthTokens(
          accessToken: 'token_for_user_b',
          refreshToken: 'refresh_for_user_b',
          userId: 'user_b',
          expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
        );
      };

      try {
        final future = dio.get(
          '/api/challenges-v2/official/available',
          options: Options(
            headers: {'Authorization': 'Bearer token_for_user_a'},
            extra: {'useCache': false},
          ),
        );
        final expectation = expectLater(future, throwsA(isA<DioException>()));

        await Future<void>.delayed(const Duration(milliseconds: 20));
        // Switch session to user_b while 401 token refresh is in flight.
        DioClient.instance.setAuthSession(accountId: 'user_b');
        refreshGate.complete();

        await expectation;
        expect(requestCount, 1);
        expect(retriedAuthHeaders, isEmpty);
      } finally {
        if (!refreshGate.isCompleted) refreshGate.complete();
        DioClient.instance.refreshTokensForTesting = null;
        dio.httpClientAdapter = originalAdapter;
      }
    });
  });
}

class _Mock401HttpClientAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) onFetch;
  _Mock401HttpClientAdapter({required this.onFetch});

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      onFetch(options);

  @override
  void close({bool force = false}) {}
}
