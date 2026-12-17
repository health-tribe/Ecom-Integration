import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/services/activity_steps_service.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_hub_page.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/official_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';
import 'package:health_tribe_app/features/discover/domain/models/discovery_models.dart';
import 'package:health_tribe_app/features/discover/providers/discovery_provider.dart';

class _TestDiscoverNotifier extends DiscoverChallengesNotifier {
  _TestDiscoverNotifier(Ref ref, DiscoverChallengesState initial) : super(ref) {
    state = initial;
  }

  @override
  Future<void> loadChallenges({bool forceRefresh = false}) async {}
}

class _TestDiscoveryNotifier extends DiscoveryNotifier {
  _TestDiscoveryNotifier(Ref ref, DiscoveryState initial) : super(ref: ref) {
    state = initial;
  }

  @override
  Future<void> initIfNeeded() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  const challengeId = 'c0a8010e-7f1b-4d32-9c44-554400000901';

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('ht_p1_reactive_owner_');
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
    await OfficialChallengesService.instance.clearCache();
    await DioClient.instance.clearAuthSession(clearCache: true);
  });

  group('P1 OfficialChallengesNotifier stale-response & serialization', () {
    test('discards refresh started before mutation and refresh started during mutation before updating state or Hive', () async {
      final preMutationGate = Completer<void>();
      final joinGate = Completer<void>();
      final duringMutationGate = Completer<void>();
      int overviewCall = 0;

      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) async {
          if (options.path.contains('/overview')) {
            overviewCall++;
            if (overviewCall == 1) {
              await preMutationGate.future;
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'title': 'Stale Pre-Mutation Overview',
                    'description': 'Before join',
                    'duration_days': 7,
                    'joined_count': 5,
                    'is_joined': false,
                  },
                ),
              );
              return;
            }
            if (overviewCall == 2) {
              await duringMutationGate.future;
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'title': 'Stale During-Mutation Overview',
                    'description': 'During join',
                    'duration_days': 7,
                    'joined_count': 6,
                    'is_joined': false,
                  },
                ),
              );
              return;
            }
          }
          if (options.path.contains('/join')) {
            await joinGate.future;
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'success': true,
                  'challenge_id': challengeId,
                  'enrollment_id': 'enr-1',
                  'status': 'ACTIVE',
                },
              ),
            );
            return;
          }
          handler.resolve(Response(requestOptions: options, statusCode: 200, data: const {}));
        },
      );
      dio.interceptors.insert(0, interceptor);

      try {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final notifier = container.read(officialChallengesProvider.notifier);
        notifier.setAuthState(isAuthenticated: true, accountId: 'user_p1');

        // Seed initial overview in Hive & memory.
        await HiveService.instance.putCache(
          'official_challenge_overviews_cache',
          'user_p1_$challengeId',
          {
            'title': 'Initial Overview',
            'description': 'Initial',
            'duration_days': 7,
            'joined_count': 10,
            'is_joined': false,
          },
          ttl: const Duration(hours: 1),
        );
        notifier.seedFromServiceCache(challengeId);

        // 1. Start refresh BEFORE mutation.
        final preRefresh = notifier.loadOverview(challengeId, forceRefresh: true);
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // 2. Start join mutation.
        final joinFuture = notifier.joinChallenge(challengeId);
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // 3. Start refresh DURING mutation.
        final duringRefresh = notifier.loadOverview(challengeId, forceRefresh: true);
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Complete join mutation first.
        joinGate.complete();
        final joinRes = await joinFuture;
        expect(joinRes.success, isTrue);
        expect(
          container.read(officialChallengesProvider).overviewFor(challengeId)?.isJoined,
          isTrue,
        );
        expect(
          container.read(officialChallengesProvider).overviewFor(challengeId)?.joinedCount,
          11,
        );

        // Now complete both stale refreshes.
        preMutationGate.complete();
        duringMutationGate.complete();
        expect(await preRefresh, isNull);
        expect(await duringRefresh, isNull);

        // Neither Riverpod state nor Hive cache may be overwritten by stale refreshes.
        final current = container.read(officialChallengesProvider).overviewFor(challengeId);
        expect(current?.isJoined, isTrue);
        expect(current?.joinedCount, 11);
        final persisted =
            await OfficialChallengesService.instance.getPersistedOverview(challengeId);
        expect(persisted?.isJoined, isTrue);
        expect(persisted?.joinedCount, 11);
      } finally {
        if (!preMutationGate.isCompleted) preMutationGate.complete();
        if (!joinGate.isCompleted) joinGate.complete();
        if (!duringMutationGate.isCompleted) duringMutationGate.complete();
        dio.interceptors.remove(interceptor);
      }
    });

    test('two out-of-order refreshes discard the older response before updating state or Hive', () async {
      final slowRefreshGate = Completer<void>();
      int overviewCall = 0;

      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) async {
          if (options.path.contains('/overview')) {
            overviewCall++;
            if (overviewCall == 1) {
              await slowRefreshGate.future;
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'title': 'Older Slow Overview',
                    'description': 'Stale',
                    'duration_days': 7,
                    'joined_count': 12,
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
                  'title': 'Newer Fast Overview',
                  'description': 'Fresh',
                  'duration_days': 14,
                  'joined_count': 99,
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
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final notifier = container.read(officialChallengesProvider.notifier);
        notifier.setAuthState(isAuthenticated: true, accountId: 'user_p1');

        final slowFuture = notifier.loadOverview(challengeId, forceRefresh: true);
        await Future<void>.delayed(const Duration(milliseconds: 10));

        final fastResult = await notifier.loadOverview(challengeId, forceRefresh: true);
        expect(fastResult?.title, 'Newer Fast Overview');

        slowRefreshGate.complete();
        expect(await slowFuture, isNull);

        expect(
          container.read(officialChallengesProvider).overviewFor(challengeId)?.title,
          'Newer Fast Overview',
        );
        final persisted =
            await OfficialChallengesService.instance.getPersistedOverview(challengeId);
        expect(persisted?.title, 'Newer Fast Overview');
      } finally {
        if (!slowRefreshGate.isCompleted) slowRefreshGate.complete();
        dio.interceptors.remove(interceptor);
      }
    });

    test('serializes conflicting join and quit actions for the same challenge', () async {
      final events = <String>[];
      final joinGate = Completer<void>();

      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) async {
          if (options.path.contains('/join')) {
            events.add('join_start');
            await joinGate.future;
            events.add('join_end');
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'success': true,
                  'challenge_id': challengeId,
                  'enrollment_id': 'enr-1',
                  'status': 'ACTIVE',
                },
              ),
            );
            return;
          }
          if (options.path.contains('/quit')) {
            events.add('quit_start');
            events.add('quit_end');
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'success': true,
                  'challenge_id': challengeId,
                  'enrollment_id': 'enr-1',
                  'status': 'ABORTED',
                },
              ),
            );
            return;
          }
          if (options.path.contains('/overview')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'title': 'Serialized Challenge',
                  'description': 'Test',
                  'duration_days': 7,
                  'joined_count': 10,
                  'is_joined': false,
                },
              ),
            );
            return;
          }
          handler.resolve(Response(requestOptions: options, statusCode: 200, data: const {}));
        },
      );
      dio.interceptors.insert(0, interceptor);

      try {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final notifier = container.read(officialChallengesProvider.notifier);
        notifier.setAuthState(isAuthenticated: true, accountId: 'user_p1');
        await notifier.loadOverview(challengeId, forceRefresh: true);

        final joinFuture = notifier.joinChallenge(challengeId);
        final quitFuture = notifier.quitChallenge(challengeId);

        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(events, ['join_start']);

        joinGate.complete();
        await Future.wait([joinFuture, quitFuture]);

        expect(events, ['join_start', 'join_end', 'quit_start', 'quit_end']);
        final overview =
            container.read(officialChallengesProvider).overviewFor(challengeId);
        expect(overview?.isJoined, isFalse);
        expect(overview?.enrollmentStatus, 'ABORTED');
      } finally {
        if (!joinGate.isCompleted) joinGate.complete();
        dio.interceptors.remove(interceptor);
      }
    });
  });

  group('P1 UI & Cross-Surface Sync', () {
    test('join and quit update both DiscoverChallengesNotifier and DiscoveryNotifier', () async {
      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path.contains('/overview')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'title': 'Official Hydration',
                  'description': 'Drink water',
                  'duration_days': 7,
                  'joined_count': 20,
                  'is_joined': false,
                },
              ),
            );
            return;
          }
          if (options.path.contains('/join')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'success': true,
                  'challenge_id': challengeId,
                  'enrollment_id': 'enr-9',
                  'status': 'ACTIVE',
                },
              ),
            );
            return;
          }
          if (options.path.contains('/quit')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'success': true,
                  'challenge_id': challengeId,
                  'enrollment_id': 'enr-9',
                  'status': 'ABORTED',
                },
              ),
            );
            return;
          }
          handler.resolve(Response(requestOptions: options, statusCode: 200, data: const {}));
        },
      );
      dio.interceptors.insert(0, interceptor);

      try {
        const seedChallenge = DiscoverChallenge(
          id: challengeId,
          title: 'Official Hydration',
          description: 'Drink water',
          category: 'Challenge',
          participantCount: 20,
          isJoined: false,
        );
        final container = ProviderContainer(
          overrides: [
            discoverChallengesProvider.overrideWith(
              (ref) => _TestDiscoverNotifier(
                ref,
                const DiscoverChallengesState(allChallenges: [seedChallenge]),
              ),
            ),
            discoveryProvider.overrideWith(
              (ref) => _TestDiscoveryNotifier(
                ref,
                const DiscoveryState(
                  tabContents: {
                    'challenges': DiscoveryTabContentState(
                      contentType: DiscoveryContentType.challenge,
                      challenges: [seedChallenge],
                    ),
                  },
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        // Initialize listeners.
        container.read(discoverChallengesProvider);
        container.read(discoveryProvider);

        final officialNotifier = container.read(officialChallengesProvider.notifier);
        officialNotifier.setAuthState(isAuthenticated: true, accountId: 'user_p1');
        await officialNotifier.loadOverview(challengeId, forceRefresh: true);

        final joinRes = await officialNotifier.joinChallenge(challengeId);
        expect(joinRes.success, isTrue);

        expect(
          container.read(discoverChallengesProvider).allChallenges.first.isJoined,
          isTrue,
        );
        expect(
          container.read(discoverChallengesProvider).allChallenges.first.participantCount,
          21,
        );
        expect(
          container.read(discoveryProvider).tabContents['challenges']?.challenges.first.isJoined,
          isTrue,
        );
        expect(
          container.read(discoveryProvider).tabContents['challenges']?.challenges.first.participantCount,
          21,
        );

        final quitRes = await officialNotifier.quitChallenge(challengeId);
        expect(quitRes.success, isTrue);

        expect(
          container.read(discoverChallengesProvider).allChallenges.first.isJoined,
          isFalse,
        );
        expect(
          container.read(discoveryProvider).tabContents['challenges']?.challenges.first.isJoined,
          isFalse,
        );
        expect(
          container
              .read(discoveryProvider)
              .tabContents['challenges']
              ?.challenges
              .first
              .overview
              ?.enrollmentStatus,
          'ABORTED',
        );
      } finally {
        dio.interceptors.remove(interceptor);
      }
    });

    test('meal/step bounded refresh clears busy state on unchanged progress, handles already-completed, and recovers on reopen', () async {
      const completedChallengeId = 'c0a8010e-7f1b-4d32-9c44-554400000902';
      int progressHits = 0;
      bool backendCaughtUp = false;

      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path.contains('/$completedChallengeId/progress')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'challenge_id': completedChallengeId,
                  'duration_days': 7,
                  'current_day': 7,
                  'completed_days': 7,
                  'progress_percentage': 100.0,
                  'is_completed': true,
                  'days': [
                    {'day': 7, 'is_current': true, 'is_completed': true, 'activities': const []},
                  ],
                },
              ),
            );
            return;
          }
          if (options.path.contains('/$challengeId/progress')) {
            progressHits++;
            final completed = backendCaughtUp ? 1 : 0;
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'challenge_id': challengeId,
                  'duration_days': 7,
                  'current_day': 1,
                  'completed_days': completed,
                  'progress_percentage': backendCaughtUp ? 14.3 : 0.0,
                  'is_completed': false,
                  'days': [
                    {
                      'day': 1,
                      'is_current': true,
                      'is_completed': backendCaughtUp,
                      'activities': const [],
                    },
                  ],
                },
              ),
            );
            return;
          }
          if (options.path.contains('/rewards')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'challenge_id': challengeId,
                  'enrollment_id': 'enr-1',
                  'is_reward_enabled': true,
                  'total_earned_silver': backendCaughtUp ? 50 : 0,
                  'total_earned_xp': 0,
                  'upcoming_rewards': const [],
                  'earned_claims': const [],
                },
              ),
            );
            return;
          }
          handler.resolve(Response(requestOptions: options, statusCode: 200, data: const {}));
        },
      );
      dio.interceptors.insert(0, interceptor);

      try {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final notifier = container.read(officialChallengesProvider.notifier);
        notifier.setAuthState(isAuthenticated: true, accountId: 'user_p1');

        await notifier.loadProgress(challengeId, forceRefresh: true);
        await notifier.loadProgress(completedChallengeId, forceRefresh: true);

        // 1. Successful save with unchanged progress: busy state clears when window ends,
        //    last confirmed progress stays visible, and isSyncUnchanged is set.
        await notifier.refreshAfterActivitySync(
          challengeId: challengeId,
          retryDelay: const Duration(milliseconds: 10),
          maxAttempts: 3,
        );
        expect(progressHits, 4); // 1 initial + 3 bounded retries
        expect(
          container.read(officialChallengesProvider).pendingSyncFor(challengeId),
          ChallengePendingSyncStatus.none,
        );
        expect(
          container.read(officialChallengesProvider).isSyncUnchanged(challengeId),
          isTrue,
        );
        expect(
          container.read(officialChallengesProvider).progressFor(challengeId)?.completedDays,
          0,
        );
        // Already-completed challenge is never flagged as unchanged/stuck.
        expect(
          container.read(officialChallengesProvider).pendingSyncFor(completedChallengeId),
          ChallengePendingSyncStatus.none,
        );
        expect(
          container.read(officialChallengesProvider).isSyncUnchanged(completedChallengeId),
          isFalse,
        );

        // 2. Delayed progress arriving after retry window appears on later reopen/refresh.
        backendCaughtUp = true;
        await notifier.refreshHubData(challengeId);
        expect(
          container.read(officialChallengesProvider).pendingSyncFor(challengeId),
          ChallengePendingSyncStatus.none,
        );
        expect(
          container.read(officialChallengesProvider).isSyncUnchanged(challengeId),
          isFalse,
        );
        expect(
          container.read(officialChallengesProvider).progressFor(challengeId)?.completedDays,
          1,
        );
        expect(
          container.read(officialChallengesProvider).rewardsFor(challengeId)?.summaryLine,
          'Earned: 50 Silver',
        );
      } finally {
        dio.interceptors.remove(interceptor);
      }
    });

    test('session change during activity save prevents A acknowledgement from invoking refresh hook under B', () async {
      final stepSaveGate = Completer<void>();
      int progressHits = 0;

      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) async {
          if (options.path.contains('/api/v1/activity/steps/sync')) {
            await stepSaveGate.future;
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {'success': true, 'date': '2026-12-08', 'steps': 7000},
              ),
            );
            return;
          }
          if (options.path.contains('/progress')) {
            progressHits++;
          }
          handler.resolve(Response(requestOptions: options, statusCode: 200, data: const {}));
        },
      );
      dio.interceptors.insert(0, interceptor);

      try {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final notifier = container.read(officialChallengesProvider.notifier);

        // Start step sync under user_a.
        DioClient.instance.setAuthSession(accountId: 'user_a');
        notifier.setAuthState(isAuthenticated: true, accountId: 'user_a');
        final stepSyncFuture = ActivityStepsService.instance.syncDailySteps(steps: 7000);
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Switch session to user_b before user_a's API response returns.
        DioClient.instance.setAuthSession(accountId: 'user_b');
        notifier.setAuthState(isAuthenticated: true, accountId: 'user_b');
        await notifier.loadProgress(challengeId, forceRefresh: true);
        final hitsBeforeAck = progressHits;

        // Complete user_a's in-flight step sync response.
        stepSaveGate.complete();
        final res = await stepSyncFuture;
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(res.success, isFalse);
        expect(progressHits, hitsBeforeAck);
      } finally {
        if (!stepSaveGate.isCompleted) stepSaveGate.complete();
        dio.interceptors.remove(interceptor);
      }
    });

    test('Hub single step refresh updates other active official step challenges affected by the same sync', () async {
      const otherChallengeId = 'c0a8010e-7f1b-4d32-9c44-554400000903';
      final refreshedIds = <String>[];

      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path.contains('/api/v1/activity/steps/sync')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {'success': true, 'date': '2026-12-08', 'steps': 8000},
              ),
            );
            return;
          }
          if (options.path.contains('/$challengeId/progress')) {
            refreshedIds.add(challengeId);
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'challenge_id': challengeId,
                  'duration_days': 7,
                  'current_day': 1,
                  'completed_days': 1,
                  'progress_percentage': 14.3,
                  'is_completed': false,
                  'days': [
                    {'day': 1, 'is_current': true, 'is_completed': true, 'activities': const []},
                  ],
                },
              ),
            );
            return;
          }
          if (options.path.contains('/$otherChallengeId/progress')) {
            refreshedIds.add(otherChallengeId);
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'challenge_id': otherChallengeId,
                  'duration_days': 14,
                  'current_day': 1,
                  'completed_days': 1,
                  'progress_percentage': 7.1,
                  'is_completed': false,
                  'days': [
                    {'day': 1, 'is_current': true, 'is_completed': true, 'activities': const []},
                  ],
                },
              ),
            );
            return;
          }
          handler.resolve(Response(requestOptions: options, statusCode: 200, data: const {}));
        },
      );
      dio.interceptors.insert(0, interceptor);

      try {
        const c1 = DiscoverChallenge(
          id: challengeId,
          title: 'Steps 1',
          description: 'Walk',
          category: 'Challenge',
          isJoined: true,
        );
        const c2 = DiscoverChallenge(
          id: otherChallengeId,
          title: 'Steps 2',
          description: 'Walk more',
          category: 'Challenge',
          isJoined: true,
        );
        final container = ProviderContainer(
          overrides: [
            discoverChallengesProvider.overrideWith(
              (ref) => _TestDiscoverNotifier(
                ref,
                const DiscoverChallengesState(allChallenges: [c1, c2]),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(officialChallengesProvider.notifier);
        notifier.setAuthState(isAuthenticated: true, accountId: 'user_p1');
        notifier.registerActiveOfficialIds([challengeId, otherChallengeId]);
        container.read(discoverChallengesProvider);

        final syncRes = await ActivityStepsService.instance.syncDailySteps(
          steps: 8000,
          triggerProgressRefresh: false,
        );
        expect(syncRes.success, isTrue);

        await notifier.refreshAfterActivitySync(
          challengeId: challengeId,
          retryDelay: const Duration(milliseconds: 5),
          maxAttempts: 2,
        );

        expect(refreshedIds, containsAll([challengeId, otherChallengeId]));
        expect(
          container.read(officialChallengesProvider).progressFor(challengeId)?.completedDays,
          1,
        );
        expect(
          container.read(officialChallengesProvider).progressFor(otherChallengeId)?.completedDays,
          1,
        );
      } finally {
        dio.interceptors.remove(interceptor);
      }
    });

    test('Hub step sync triggers one refresh cycle and hooks are safe after logout, re-login, and disposal', () async {
      int stepSyncHits = 0;
      int progressHits = 0;

      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path.contains('/api/v1/activity/steps/sync')) {
            stepSyncHits++;
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {'success': true, 'date': '2026-12-08', 'steps': 5000},
              ),
            );
            return;
          }
          if (options.path.contains('/progress')) {
            progressHits++;
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'challenge_id': challengeId,
                  'duration_days': 7,
                  'current_day': 1,
                  'completed_days': 1,
                  'progress_percentage': 14.3,
                  'is_completed': false,
                  'days': [
                    {'day': 1, 'is_current': true, 'is_completed': true, 'activities': const []},
                  ],
                },
              ),
            );
            return;
          }
          handler.resolve(Response(requestOptions: options, statusCode: 200, data: const {}));
        },
      );
      dio.interceptors.insert(0, interceptor);

      try {
        final container = ProviderContainer();
        final notifier = container.read(officialChallengesProvider.notifier);
        notifier.setAuthState(isAuthenticated: true, accountId: 'user_a');

        final nutritionHook = NutritionService.officialProgressRefreshHook;
        final stepsHook = ActivityStepsService.instance.officialProgressRefreshHook;
        expect(nutritionHook, isNotNull);
        expect(stepsHook, isNotNull);

        // Hub path: triggerProgressRefresh: false + explicit refreshAfterActivitySync => 1 cycle.
        final syncRes = await ActivityStepsService.instance.syncDailySteps(
          steps: 5000,
          triggerProgressRefresh: false,
        );
        expect(syncRes.success, isTrue);
        await notifier.refreshAfterActivitySync(
          challengeId: challengeId,
          retryDelay: const Duration(milliseconds: 5),
          maxAttempts: 2,
        );
        expect(stepSyncHits, 1);
        expect(progressHits, 1);

        // Logout gates hooks (0 network calls).
        notifier.setAuthState(isAuthenticated: false);
        await nutritionHook!();
        await stepsHook!();
        expect(progressHits, 1);

        // Re-login as user_b scopes hooks to user_b.
        notifier.setAuthState(isAuthenticated: true, accountId: 'user_b');
        await stepsHook();
        expect(progressHits, 1); // user_b has no active targetIds yet -> 0 calls

        // Disposal clears static hooks and old closure is a safe no-op.
        container.dispose();
        expect(NutritionService.officialProgressRefreshHook, isNull);
        expect(ActivityStepsService.instance.officialProgressRefreshHook, isNull);
        await expectLater(nutritionHook(), completes);
        await expectLater(stepsHook(), completes);
        expect(progressHits, 1);
      } finally {
        dio.interceptors.remove(interceptor);
      }
    });

    test('pendingConfirmation clears on reopen/manual refresh once backend catches up', () async {
      bool backendCaughtUp = false;
      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path.contains('/progress')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'challenge_id': challengeId,
                  'duration_days': 7,
                  'current_day': 1,
                  'completed_days': backendCaughtUp ? 1 : 0,
                  'progress_percentage': backendCaughtUp ? 14.3 : 0.0,
                  'is_completed': false,
                  'days': [
                    {
                      'day': 1,
                      'is_current': true,
                      'is_completed': backendCaughtUp,
                      'activities': const [],
                    },
                  ],
                },
              ),
            );
            return;
          }
          handler.resolve(Response(requestOptions: options, statusCode: 200, data: const {}));
        },
      );
      dio.interceptors.insert(0, interceptor);

      try {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final notifier = container.read(officialChallengesProvider.notifier);
        notifier.setAuthState(isAuthenticated: true, accountId: 'user_p1');

        await notifier.loadProgress(challengeId, forceRefresh: true);
        await notifier.refreshAfterActivitySync(
          challengeId: challengeId,
          retryDelay: const Duration(milliseconds: 5),
          maxAttempts: 2,
        );
        expect(
          container.read(officialChallengesProvider).pendingSyncFor(challengeId),
          ChallengePendingSyncStatus.none,
        );
        expect(
          container.read(officialChallengesProvider).isSyncUnchanged(challengeId),
          isTrue,
        );

        // Simulate backend catching up later, followed by reopen/manual refresh.
        backendCaughtUp = true;
        await notifier.refreshHubData(challengeId);
        expect(
          container.read(officialChallengesProvider).pendingSyncFor(challengeId),
          ChallengePendingSyncStatus.none,
        );
        expect(
          container.read(officialChallengesProvider).isSyncUnchanged(challengeId),
          isFalse,
        );
        expect(
          container.read(officialChallengesProvider).progressFor(challengeId)?.completedDays,
          1,
        );
      } finally {
        dio.interceptors.remove(interceptor);
      }
    });

    testWidgets('manual check-in updates an already-open ChallengeHubPage', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      OfficialChallengesService.instance.enableHivePersistence = false;

      bool checkedIn = false;
      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path.contains('/overview')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'title': 'Mindful Check-In',
                  'description': 'Daily manual check-in',
                  'duration_days': 7,
                  'joined_count': 12,
                  'is_joined': true,
                  'enrollment_status': 'ACTIVE',
                },
              ),
            );
            return;
          }
          if (options.path.contains('/check-in')) {
            checkedIn = true;
            handler.resolve(
              Response(requestOptions: options, statusCode: 200, data: {'success': true}),
            );
            return;
          }
          if (options.path.contains('/progress')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'challenge_id': challengeId,
                  'duration_days': 7,
                  'current_day': 1,
                  'completed_days': checkedIn ? 1 : 0,
                  'progress_percentage': checkedIn ? 14.3 : 0.0,
                  'is_completed': false,
                  'days': [
                    {
                      'day': 1,
                      'is_current': true,
                      'is_completed': checkedIn,
                      'activities': [
                        {
                          'activity_code': 'MINDFUL_BREATH',
                          'display_name': 'Mindful Breathing',
                          'activity_name': 'Mindful Breathing',
                          'source_type': 'MANUAL',
                          'is_completed': checkedIn,
                          'progress_percentage': checkedIn ? 100 : 0,
                        },
                      ],
                    },
                  ],
                },
              ),
            );
            return;
          }
          if (options.path.contains('/rewards')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'challenge_id': challengeId,
                  'enrollment_id': 'enr-1',
                  'is_reward_enabled': true,
                  'total_earned_silver': checkedIn ? 20 : 0,
                  'total_earned_xp': 0,
                  'upcoming_rewards': const [],
                  'earned_claims': checkedIn
                      ? [
                          {
                            'claim_id': 'c1',
                            'title': 'Day 1',
                            'silver': 20,
                            'status': 'EARNED',
                          }
                        ]
                      : [],
                },
              ),
            );
            return;
          }
          handler.resolve(Response(requestOptions: options, statusCode: 200, data: const {}));
        },
      );
      dio.interceptors.insert(0, interceptor);

      try {
        const challenge = DiscoverChallenge(
          id: challengeId,
          title: 'Mindful Check-In',
          description: 'Daily manual check-in',
          category: 'Challenge',
          duration: '7 Days',
          isJoined: true,
        );

        final container = ProviderContainer(
          overrides: [
            discoverChallengesProvider.overrideWith(
              (ref) => _TestDiscoverNotifier(
                ref,
                const DiscoverChallengesState(allChallenges: [challenge]),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: ChallengeHubPage(challenge: challenge),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('Mindful Breathing'), findsOneWidget);
        expect(find.byIcon(Icons.radio_button_unchecked_rounded), findsOneWidget);
        expect(find.text('Earned: 20 Silver'), findsNothing);

        // Trigger manual check-in via OfficialChallengesNotifier (as Day Check-In sheet does).
        unawaited(
          container
              .read(officialChallengesProvider.notifier)
              .submitManualCheckIn(challengeId, activityCode: 'MINDFUL_BREATH'),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Already-open ChallengeHubPage updates reactively with confirmed backend rewards.
        expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
        expect(find.text('Earned: 20 Silver'), findsOneWidget);
      } finally {
        OfficialChallengesService.instance.enableHivePersistence = true;
        dio.interceptors.remove(interceptor);
      }
    });
  });
}
