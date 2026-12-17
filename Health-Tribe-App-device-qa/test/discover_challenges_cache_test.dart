import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shimmer/shimmer.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/discover_challenge_card.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';
import 'package:health_tribe_app/features/discover/presentation/screens/discover_page.dart';
import 'package:health_tribe_app/features/discover/providers/discovery_provider.dart';

class _TestDiscoverNotifier extends DiscoverChallengesNotifier {
  _TestDiscoverNotifier(DiscoverChallengesState initial) : super(null) {
    state = initial;
  }

  @override
  Future<void> loadChallenges({bool forceRefresh = false}) async {}
}

class _IdleDiscoveryNotifier extends DiscoveryNotifier {
  _IdleDiscoveryNotifier() : super() {
    state = const DiscoveryState(hasLoadedFilters: true);
  }

  @override
  Future<void> initIfNeeded() async {}
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('ht_challenges_cache_test_');
    Hive.init(tempDir.path);
    DioClient.instance.init();
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('OfficialChallengesService caching & deduplication', () {
    test('normalizeJsonMap recursively converts dynamic maps and lists', () {
      final raw = <dynamic, dynamic>{
        'title': 'Walk 10k',
        'meta': <dynamic, dynamic>{'days': 7},
        'items': <dynamic>[
          <dynamic, dynamic>{'id': 1},
        ],
      };

      final normalized = OfficialChallengesService.normalizeJsonMap(raw);

      expect(normalized, isA<Map<String, dynamic>>());
      expect(normalized['meta'], isA<Map<String, dynamic>>());
      expect((normalized['meta'] as Map<String, dynamic>)['days'], 7);
      expect((normalized['items'] as List).first, isA<Map<String, dynamic>>());
    });

    test('hydrates overview from Hive and deduplicates in-flight network fetches', () async {
      const challengeId = 'c0a8010e-7f1b-4d32-9c44-554400000123';
      int networkHits = 0;
      final responseGate = Completer<void>();

      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) async {
          if (options.path.contains('/overview')) {
            networkHits++;
            await responseGate.future;
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'title': 'Fresh API Challenge',
                  'description': 'Loaded from backend',
                  'duration_days': 14,
                  'joined_count': 42,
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
        await OfficialChallengesService.instance.clearCache();

        // Launch two concurrent fetches before network responds -> single HTTP hit
        final f1 = OfficialChallengesService.instance.fetchOverview(challengeId);
        final f2 = OfficialChallengesService.instance.fetchOverview(challengeId);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(networkHits, 1);

        responseGate.complete();
        final results = await Future.wait([f1, f2]);
        expect(results[0]?.title, 'Fresh API Challenge');
        expect(results[1]?.title, 'Fresh API Challenge');

        // Verify persisted in Hive even after memory cache is cleared
        final persisted = await OfficialChallengesService.instance.getPersistedOverview(
          challengeId,
        );
        expect(persisted?.title, 'Fresh API Challenge');
        expect(persisted?.durationDays, 14);
      } finally {
        dio.interceptors.remove(interceptor);
      }
    });

    test('serves persisted Hive overview immediately on fetchOverview while revalidating', () async {
      const challengeId = 'c0a8010e-7f1b-4d32-9c44-554400000456';
      await OfficialChallengesService.instance.clearCache();

      await HiveService.instance.putCache(
        'official_challenge_overviews_cache',
        challengeId,
        {
          'title': 'Hive Seeded Overview',
          'description': 'Instant cold read from Hive',
          'duration_days': 21,
          'joined_count': 11,
        },
        ttl: const Duration(hours: 12),
      );

      final networkGate = Completer<void>();
      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) async {
          if (options.path.contains('/overview')) {
            await networkGate.future;
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'title': 'Revalidated Overview',
                  'description': 'Updated in background',
                  'duration_days': 21,
                  'joined_count': 19,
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
        // Resolves before networkGate completes because Hive cache hits immediately
        final immediate = await OfficialChallengesService.instance.fetchOverview(challengeId);
        expect(immediate?.title, 'Hive Seeded Overview');

        // Background revalidation updates cache once network responds
        networkGate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(
          OfficialChallengesService.instance.getCachedOverview(challengeId)?.title,
          'Revalidated Overview',
        );
      } finally {
        dio.interceptors.remove(interceptor);
      }
    });
  });

  group('DiscoverChallengesNotifier SWR & skeleton UI', () {
    test('hydrates cached challenges immediately while slow API is still pending', () async {
      await HiveService.instance.putCache(
        'discover_official_challenges_v1',
        'available_challenges',
        [
          {
            'id': 'c0a8010e-7f1b-4d32-9c44-554400000999',
            'title': 'Cached Morning Stretch',
            'description': 'Instant from Hive',
            'participant_count': 18,
          },
        ],
        ttl: const Duration(hours: 24),
      );

      final networkGate = Completer<void>();
      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) async {
          if (options.path.contains('/api/challenges-v2/official/available')) {
            await networkGate.future;
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'challenges': [
                    {
                      'id': 'c0a8010e-7f1b-4d32-9c44-554400000999',
                      'title': 'Updated Backend Stretch',
                      'description': 'Fresh from Admin API',
                      'participant_count': 25,
                    },
                  ],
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
                  'title': 'Updated Backend Stretch',
                  'description': 'Fresh from Admin API',
                  'duration_days': 7,
                  'joined_count': 25,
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
        final notifier = DiscoverChallengesNotifier();
        // Give Hive microtask a brief moment while networkGate is still blocked
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(notifier.state.allChallenges, hasLength(1));
        expect(notifier.state.allChallenges.first.title, 'Cached Morning Stretch');
        expect(notifier.state.isLoading, isFalse);

        // Now allow slow API to respond and update silently
        networkGate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(notifier.state.allChallenges.first.title, 'Updated Backend Stretch');
        expect(notifier.state.isLoading, isFalse);
        notifier.dispose();
      } finally {
        dio.interceptors.remove(interceptor);
      }
    });

    testWidgets('DiscoverPage renders Shimmer skeleton cards during cold load', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            discoveryProvider.overrideWith((_) => _IdleDiscoveryNotifier()),
            discoverChallengesProvider.overrideWith(
              (ref) => _TestDiscoverNotifier(
                const DiscoverChallengesState(isLoading: true),
              ),
            ),
          ],
          child: const MaterialApp(
            home: DiscoverPage(),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(Shimmer), findsNWidgets(3));
    });

    testWidgets(
      'Discover card renders API goal and styling and preserves them in cache',
      (tester) async {
        final data = <String, dynamic>{
          'id': 'run-your-way',
          'title': 'Run your way',
          'description': '10 running days · 15 km total',
          'duration_days': 10,
          'participant_count': 1000,
          'points': 1200,
          'card_bg_color': '#FFF8EC',
          'card_image_bg_color': '#FCEEBA',
          'goal_prefix': 'run',
          'goal_value': 15,
          'goal_unit': 'km',
          'goal_suffix': 'total goal',
          'goal_text_color': '#927D1A',
        };
        final original = DiscoverChallenge.fromJson(data);
        final challenge = DiscoverChallenge.fromJson(
          original.toJson(),
        ).copyWith(progress: 0.5);
        expect(challenge.goalValue, '15');
        expect(challenge.goalTextColor, '#927D1A');

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 360,
                  child: DiscoverChallengeCard(
                    challenge: challenge,
                    isDark: false,
                    margin: EdgeInsets.zero,
                  ),
                ),
              ),
            ),
          ),
        );

        final panel = find.byWidgetPredicate(
          (widget) =>
              widget is ColoredBox && widget.color == const Color(0xFFFCEEBA),
        );
        expect(tester.getSize(panel), const Size(126, 136));
        final metric = tester.widget<Text>(
          find.text('run   15 km    total goal'),
        );
        final spans = (metric.textSpan! as TextSpan).children!;
        expect(metric.textSpan!.toPlainText(), 'run   15 km    total goal');
        expect((spans[1] as TextSpan).style!.color, const Color(0xFF927D1A));
        expect(find.text('1K Joined'), findsOneWidget);
        expect(find.textContaining('C 1.2k'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('DiscoverChallengeCard renders Figma KliK Your Meal card specs cleanly', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DiscoverChallengeCard(
              isDark: false,
              challenge: DiscoverChallenge(
                id: 'challenge_snap_meal',
                title: 'KliK Your Meal',
                description: 'Earn rewards while you track',
                category: 'Nutrition',
                tags: ['KLIK'],
                participantCount: 1000,
                points: 1200,
                duration: '30 days',
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('30 days'), findsOneWidget);
      expect(find.text('KliK Your Meal'), findsOneWidget);
      expect(find.text('Earn rewards while you track'), findsOneWidget);
      expect(find.text('1K Joined'), findsOneWidget);
      expect(find.textContaining('C 1.2k'), findsOneWidget);
    });
  });
}
