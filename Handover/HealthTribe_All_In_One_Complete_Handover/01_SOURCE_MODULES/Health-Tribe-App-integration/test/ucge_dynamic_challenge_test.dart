import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_models.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_day_check_in_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_hub_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/discover_challenge_card.dart';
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

  group('UCGE Dynamic Challenge Integration', () {
    test('DiscoverChallenge.fromJson parses 1-day challenge without fabricating 100 points', () {
      final challenge = DiscoverChallenge.fromJson({
        'id': 'c0a8010e-7f1b-4d32-9c44-554400001111',
        'title': 'Mindful Meal Tracking',
        'description': 'Track 2 mindful meals today.',
        'duration_days': 1,
        'joined_count': 1,
        'completion_mode': 'STREAK',
        'is_reward_enabled': true,
      });

      expect(challenge.title, 'Mindful Meal Tracking');
      expect(challenge.description, 'Track 2 mindful meals today.');
      expect(challenge.duration, '1 Day');
      expect(challenge.points, 0);
      expect(challenge.isRewardEnabled, isTrue);
      expect(challenge.completionMode, 'STREAK');
    });

    test('formatUcgeReward defaults to 1000 Silver = 1 Gold, preserves explicit historical ratios, and keeps XP separate', () {
      expect(formatUcgeReward(totalSilver: 1000, xp: 50), '1 Gold • 50 XP');
      expect(formatUcgeReward(totalSilver: 1500, xp: 0), '1 Gold 500 Silver');
      expect(formatUcgeReward(totalSilver: 100, xp: 50), '100 Silver • 50 XP');
      expect(formatUcgeReward(totalSilver: 40, xp: 20), '40 Silver • 20 XP');
      // Historical ledger/rule records carrying explicit silver_per_gold keep their original ratio:
      expect(formatUcgeReward(totalSilver: 100, xp: 50, silverPerGold: 100), '1 Gold • 50 XP');
      expect(formatUcgeReward(totalSilver: 150, xp: 0, silverPerGold: 100), '1 Gold 50 Silver');
    });

    testWidgets('DiscoverChallengeCard displays Mindful Meal Tracking dynamically without Klik overrides', (tester) async {
      final challenge = DiscoverChallenge.fromJson({
        'id': 'c0a8010e-7f1b-4d32-9c44-554400001112',
        'title': 'Mindful Meal Tracking',
        'description': 'Track 2 mindful meals today.',
        'duration_days': 1,
        'joined_count': 1,
        'is_reward_enabled': true,
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DiscoverChallengeCard(
              challenge: challenge,
              isDark: false,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Mindful Meal Tracking'), findsOneWidget);
      expect(find.text('Track 2 mindful meals today.'), findsOneWidget);
      expect(find.text('1 day'), findsOneWidget);
      expect(find.text('1 Joined'), findsOneWidget);
      expect(find.text('Earn Rewards'), findsOneWidget);

      expect(find.text('KliK Your Meal'), findsNothing);
      expect(find.text('Earn rewards while you track'), findsNothing);
      expect(find.textContaining('every month'), findsNothing);
      expect(find.textContaining('C 100'), findsNothing);
    });

    testWidgets('ChallengeHubPage renders dynamic title, required/optional activities, and Gold/XP rewards', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const cid = 'c0a8010e-7f1b-4d32-9c44-554400001113';
      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path.contains('/official/$cid/overview')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'title': 'Mindful Meal Tracking',
                  'description': 'Log 2 meals mindfully today.',
                  'instructions': 'Snap at least 2 meals today using KLIK camera to complete your streak.',
                  'duration_days': 1,
                  'joined_count': 3,
                  'enrollment_id': '22222222-2222-4222-8222-222222222222',
                  'enrollment_status': 'ACTIVE',
                  'is_joined': true,
                },
              ),
            );
            return;
          }
          if (options.path.contains('/official/$cid/progress')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'challenge_id': cid,
                  'enrollment_id': '22222222-2222-4222-8222-222222222222',
                  'title': 'Mindful Meal Tracking',
                  'description': 'Log 2 meals mindfully today.',
                  'completion_mode': 'STREAK',
                  'duration_days': 1,
                  'current_day': 1,
                  'completed_days': 0,
                  'current_streak': 0,
                  'longest_streak': 0,
                  'progress_percentage': 0,
                  'status': 'ONGOING',
                  'enrollment_status': 'ACTIVE',
                  'days': [
                    {
                      'day': 1,
                      'date': '2026-12-04',
                      'status': 'CURRENT',
                      'activities': [
                        {
                          'activity_code': 'DAILY_MEAL_COUNT',
                          'display_name': 'Track 2 Meals',
                          'source_type': 'NUTRITION_DIARY',
                          'is_required': true,
                          'target_value': 2,
                          'target_unit': 'meals',
                          'achieved_value': 0,
                          'remaining_value': 2,
                          'progress_percentage': 0,
                          'is_completed': false,
                          'status': 'PENDING',
                        },
                        {
                          'activity_code': 'DAILY_CALORIES',
                          'display_name': 'Daily Calories',
                          'source_type': 'NUTRITION_DIARY',
                          'is_required': false,
                          'target_value': 2000,
                          'target_unit': 'kcal',
                          'achieved_value': 0,
                          'remaining_value': 2000,
                          'progress_percentage': 0,
                          'is_completed': false,
                          'status': 'PENDING',
                        },
                      ],
                    },
                  ],
                },
              ),
            );
            return;
          }
          if (options.path.contains('/official/$cid/rewards')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'challenge_id': cid,
                  'enrollment_id': '22222222-2222-4222-8222-222222222222',
                  'is_reward_enabled': true,
                  'earned_claims': [],
                  'upcoming_rewards': [
                    {
                      'id': '33333333-3333-4333-8333-333333333333',
                      'reward_code': 'MEAL_BONUS',
                      'reward_name': 'Mindful Bonus',
                      'trigger_type': 'CUSTOM_RULE',
                      'trigger_value': 1,
                      'coins_silver': 100,
                      'gold_amount': 1,
                      'silver_amount': 0,
                      'xp_amount': 50,
                      'is_active': true,
                    },
                  ],
                  'total_earned_silver': 0,
                  'total_earned_xp': 0,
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
        final challenge = DiscoverChallenge.fromJson({
          'id': cid,
          'title': 'Mindful Meal Tracking',
          'description': 'Log 2 meals mindfully today.',
          'duration_days': 1,
          'joined_count': 3,
          'is_joined': true,
          'is_reward_enabled': true,
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              healthProvider.overrideWith((ref) => _StubHealthProvider()),
              challengesRepositoryProvider.overrideWithValue(LocalChallengesRepository()),
              discoverChallengesProvider.overrideWith(
                (ref) => _StubDiscoverNotifier(
                  DiscoverChallengesState(allChallenges: [challenge]),
                ),
              ),
            ],
            child: MaterialApp(
              home: ChallengeHubPage(challenge: challenge),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        expect(find.text('Mindful Meal Tracking'), findsOneWidget);
        expect(find.text('Log 2 meals mindfully today.'), findsOneWidget);
        expect(find.text('Potential reward: 1 Gold • 50 XP'), findsOneWidget);
        expect(find.text('Your Progress'), findsOneWidget);
        expect(find.text('Track 2 Meals'), findsOneWidget);
        expect(find.text('0 / 2 meals'), findsOneWidget);
        expect(find.text('Daily Calories'), findsOneWidget);
        expect(find.text('0 / 2000 kcal'), findsOneWidget);
        expect(find.text('Required'), findsOneWidget);
        expect(find.text('Optional'), findsOneWidget);

        // Ensure old hardcoded strings never appear
        expect(find.text('KLIK your meals'), findsNothing);
        expect(find.text('Let your habits earn you rewards !'), findsNothing);
        expect(find.textContaining('Rs. 500'), findsNothing);
        expect(find.text('Snap your progress'), findsNothing);

        // Top-right minimalist info icon opens admin instructions sheet
        final infoBtn = find.byKey(const Key('challenge_instructions_info_button'));
        expect(infoBtn, findsOneWidget);
        await tester.tap(infoBtn);
        await tester.pumpAndSettle();
        expect(find.text('Instructions'), findsOneWidget);
        expect(
          find.text('Snap at least 2 meals today using KLIK camera to complete your streak.'),
          findsOneWidget,
        );
      } finally {
        dio.interceptors.remove(interceptor);
      }
    });

    testWidgets('ChallengeDayCheckInSheet separates required, optional, and unknown activity types safely', (tester) async {
      final challenge = DiscoverChallenge.fromJson({
        'id': 'c0a8010e-7f1b-4d32-9c44-554400001114',
        'title': 'Mindful Meal Tracking',
        'description': 'Log 2 meals mindfully today.',
        'duration_days': 1,
      });

      final dayProgress = OfficialChallengeDayProgress.fromJson({
        'day': 1,
        'date': '2026-12-04',
        'status': 'CURRENT',
        'activities': [
          {
            'activity_code': 'DAILY_MEAL_COUNT',
            'display_name': 'Track 2 Meals',
            'source_type': 'NUTRITION_DIARY',
            'is_required': true,
            'target_value': 2,
            'target_unit': 'meals',
            'achieved_value': 1,
            'progress_percentage': 50,
            'is_completed': false,
            'status': 'PENDING',
          },
          {
            'activity_code': 'DAILY_CALORIES',
            'display_name': 'Daily Calories',
            'source_type': 'NUTRITION_DIARY',
            'is_required': false,
            'target_value': 2000,
            'target_unit': 'kcal',
            'achieved_value': 0,
            'progress_percentage': 0,
            'is_completed': false,
            'status': 'PENDING',
          },
          {
            'activity_code': 'FUTURE_HABIT',
            'display_name': 'Breathwork',
            'source_type': 'UNKNOWN_FUTURE_SOURCE',
            'is_required': false,
            'target_value': 10,
            'target_unit': 'min',
            'achieved_value': 0,
            'progress_percentage': 0,
            'is_completed': false,
            'status': 'PENDING',
          },
        ],
      });

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ChallengeDayCheckInSheet(
                challenge: challenge,
                dayNumber: 1,
                totalDays: 1,
                officialDayProgress: dayProgress,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Required Activities'), findsOneWidget);
      expect(find.text('Optional Activities'), findsOneWidget);
      expect(find.text('Track 2 Meals'), findsOneWidget);
      expect(find.text('1 / 2 meals • Required for streak'), findsOneWidget);
      expect(find.text('Daily Calories'), findsOneWidget);
      expect(find.text('0 / 2000 kcal • Reward-related • Not required for streak'), findsOneWidget);
      expect(find.text('Breathwork'), findsOneWidget);
      expect(find.text('Refresh'), findsOneWidget);
    });
  });
}
