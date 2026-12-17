import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_hub_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/congratulation_commitment_screen.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/challenges_repository.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';

class _StubHealthProvider extends HealthProvider {
  @override
  Future<void> loadHealthData({bool forceReload = false}) async {}

  @override
  Future<void> fetchVitalsFast({bool forceReload = false}) async {}

  @override
  Future<bool> syncWithHealthHub({bool promptIfDisconnected = false}) async => true;
}

class _StubDiscoverNotifier extends DiscoverChallengesNotifier {
  _StubDiscoverNotifier(DiscoverChallengesState initial) : super(null) {
    state = initial;
  }

  @override
  Future<void> loadChallenges({bool forceRefresh = false}) async {}
}

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    DioClient.instance.init();
    OfficialChallengesService.instance.enableHivePersistence = false;
  });

  tearDownAll(() {
    OfficialChallengesService.instance.enableHivePersistence = true;
  });

  setUp(() {
    OfficialChallengesService.instance.clearMemoryCache();
  });

  group('ChallengeHubPage official overview & join integration', () {
    testWidgets('shows Joined pill and hides Hold button when /overview reports is_joined true', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const cid = 'c0a8010e-7f1b-4d32-9c44-554400000505';

      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path.contains('/official/$cid/overview')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'title': 'Official Stretch',
                  'description': 'Stretch daily',
                  'duration_days': 7,
                  'joined_count': 42,
                  'enrollment_id': '12345678-1234-4123-8123-123456789012',
                  'enrollment_status': 'ACTIVE',
                  'is_joined': true,
                },
              ),
            );
            return;
          }
          handler.reject(DioException(requestOptions: options));
        },
      );
      dio.interceptors.insert(0, interceptor);

      try {
        const challenge = DiscoverChallenge(
          id: cid,
          title: 'Official Stretch',
          description: 'Stretch daily',
          category: 'Challenge',
          duration: '7 Days',
          isJoined: false,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              healthProvider.overrideWith((ref) => _StubHealthProvider()),
              challengesRepositoryProvider.overrideWithValue(LocalChallengesRepository()),
              discoverChallengesProvider.overrideWith(
                (ref) => _StubDiscoverNotifier(
                  const DiscoverChallengesState(allChallenges: [challenge]),
                ),
              ),
            ],
            child: const MaterialApp(
              home: ChallengeHubPage(challenge: challenge),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('42 Joined'), findsOneWidget);
        expect(find.text('Joined'), findsOneWidget);
        expect(find.text('Hold'), findsNothing);
      } finally {
        dio.interceptors.remove(interceptor);
      }
    });

    testWidgets('Join Challenge Now prompt calls /join endpoint, shows Joined pill, and hides Hold button', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const cid = 'c0a8010e-7f1b-4d32-9c44-554400000606';
      int joinCalls = 0;

      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path.contains('/official/$cid/overview')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'title': 'Official Cardio',
                  'description': 'Move daily',
                  'duration_days': 7,
                  'joined_count': 10,
                  'enrollment_id': null,
                  'enrollment_status': null,
                  'is_joined': false,
                },
              ),
            );
            return;
          }
          if (options.method == 'POST' && options.path.contains('/official/$cid/join')) {
            joinCalls++;
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'success': true,
                  'challenge_id': cid,
                  'enrollment_id': '99999999-9999-4999-8999-999999999999',
                  'status': 'ACTIVE',
                  'already_joined': false,
                },
              ),
            );
            return;
          }
          handler.reject(DioException(requestOptions: options));
        },
      );
      dio.interceptors.insert(0, interceptor);

      try {
        const challenge = DiscoverChallenge(
          id: cid,
          title: 'Official Cardio',
          description: 'Move daily',
          category: 'Challenge',
          duration: '7 Days',
          isJoined: false,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              healthProvider.overrideWith((ref) => _StubHealthProvider()),
              challengesRepositoryProvider.overrideWithValue(LocalChallengesRepository()),
              discoverChallengesProvider.overrideWith(
                (ref) => _StubDiscoverNotifier(
                  const DiscoverChallengesState(allChallenges: [challenge]),
                ),
              ),
            ],
            child: const MaterialApp(
              home: ChallengeHubPage(challenge: challenge),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('10 Joined'), findsOneWidget);
        expect(find.text('Joined'), findsNothing);
        expect(find.text('Hold'), findsOneWidget);

        await tester.tap(find.text('Day 1'), warnIfMissed: false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Join Challenge Now'), findsOneWidget);
        await tester.tap(find.text('Join Challenge Now'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(joinCalls, 1);
        expect(find.text('11 Joined'), findsOneWidget);
        expect(find.text('Joined'), findsOneWidget);
        expect(find.text('Hold'), findsNothing);
      } finally {
        dio.interceptors.remove(interceptor);
      }
    });

    testWidgets('Hold -> Congratulation -> Sealed animation auto-returns and hides Hold button', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const cid = 'c0a8010e-7f1b-4d32-9c44-554400000707';
      int joinCalls = 0;

      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path.contains('/official/$cid/overview')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'title': 'Official Plank',
                  'description': 'Plank daily',
                  'duration_days': 7,
                  'joined_count': 20,
                  'enrollment_id': null,
                  'enrollment_status': null,
                  'is_joined': false,
                },
              ),
            );
            return;
          }
          if (options.method == 'POST' && options.path.contains('/official/$cid/join')) {
            joinCalls++;
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'success': true,
                  'challenge_id': cid,
                  'enrollment_id': '88888888-8888-4888-8888-888888888888',
                  'status': 'ACTIVE',
                  'already_joined': false,
                },
              ),
            );
            return;
          }
          handler.reject(DioException(requestOptions: options));
        },
      );
      dio.interceptors.insert(0, interceptor);

      try {
        const challenge = DiscoverChallenge(
          id: cid,
          title: 'Official Plank',
          description: 'Plank daily',
          category: 'Challenge',
          duration: '7 Days',
          isJoined: false,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              healthProvider.overrideWith((ref) => _StubHealthProvider()),
              challengesRepositoryProvider.overrideWithValue(LocalChallengesRepository()),
              discoverChallengesProvider.overrideWith(
                (ref) => _StubDiscoverNotifier(
                  const DiscoverChallengesState(allChallenges: [challenge]),
                ),
              ),
            ],
            child: const MaterialApp(
              home: ChallengeHubPage(challenge: challenge),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('Hold'), findsOneWidget);

        // Tap Hold -> pushes CongratulationCommitmentScreen (2s auto-close)
        await tester.tap(find.text('Hold'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.byType(CongratulationCommitmentScreen), findsOneWidget);

        // After 2s commitment wave animation, onClose calls /join and replaces with Sealed ! screen
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(joinCalls, 1);
        expect(find.text('Sealed !'), findsOneWidget);

        // After 1.4s on Sealed !, auto-pops back to ChallengeHubPage
        await tester.pump(const Duration(milliseconds: 1500));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();

        expect(find.byType(CongratulationCommitmentScreen), findsNothing);
        expect(find.text('Sealed !'), findsNothing);
        expect(find.text('Official Plank'), findsOneWidget);
        expect(find.text('21 Joined'), findsOneWidget);
        expect(find.text('Joined'), findsOneWidget);
        expect(find.text('Hold'), findsNothing);
      } finally {
        dio.interceptors.remove(interceptor);
      }
    });
  });
}
