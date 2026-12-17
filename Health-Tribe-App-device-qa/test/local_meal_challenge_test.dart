import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_models.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_overview.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/local_meal_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/providers/official_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';

const _testChallengeId = '11111111-1111-4111-8111-111111111111';

class _FakeOfficialChallengesNotifier extends OfficialChallengesNotifier {
  _FakeOfficialChallengesNotifier(OfficialChallengesState initialState)
      : super() {
    state = initialState;
  }

  bool joinCalled = false;

  @override
  Future<List<OfficialChallengeEnrollment>> loadEnrollments({
    bool forceRefresh = false,
  }) async =>
      state.enrollments;

  @override
  Future<OfficialChallengeOverview?> loadOverview(
    String challengeId, {
    bool forceRefresh = false,
  }) async =>
      state.overviews[challengeId];

  @override
  Future<OfficialChallengeProgress?> loadProgress(
    String challengeId, {
    bool forceRefresh = false,
  }) async =>
      state.progresses[challengeId];

  @override
  Future<OfficialChallengeRewards?> loadRewards(
    String challengeId, {
    bool forceRefresh = false,
    bool requireFresh = false,
  }) async =>
      state.rewards[challengeId];

  @override
  Future<OfficialChallengeJoinResult> joinChallenge(String challengeId) async {
    joinCalled = true;
    final overview = state.overviews[challengeId];
    if (overview != null) {
      state = state.copyWith(
        overviews: {
          ...state.overviews,
          challengeId: OfficialChallengeOverview.fromJson({
            'title': overview.title,
            'description': overview.description,
            'duration_days': overview.durationDays,
            'is_joined': true,
            'enrollment_id': 'enroll-1',
          }),
        },
        progresses: {
          ...state.progresses,
          challengeId: OfficialChallengeProgress(
            challengeId: challengeId,
            enrollmentId: 'enroll-1',
            title: overview.title,
            description: overview.description,
            timezone: 'Asia/Kolkata',
            completionMode: 'STREAK',
            durationDays: overview.durationDays,
            currentDay: 1,
            completedDays: 0,
            currentStreak: 0,
            longestStreak: 0,
            progressPercentage: 0,
            status: 'ONGOING',
            enrollmentStatus: 'ACTIVE',
            days: [
              OfficialChallengeDayProgress(
                day: 1,
                date: '2026-12-16',
                status: 'CURRENT',
                completedActivities: 0,
                totalActivities: 2,
                activities: const [],
              ),
            ],
          ),
        },
      );
    }
    return OfficialChallengeJoinResult(
      success: true,
      challengeId: challengeId,
      enrollmentId: 'enroll-1',
      status: 'ACTIVE',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {});

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NutritionService.skipLocalDbInTests = true;
    NutritionService.testUserId = () async => 'meal-tester';
    NutritionService.testAuthGet = (endpoint, {params}) async {
      if (endpoint == 'api/nutrition/meal-activity/your-activity') {
        return ApiResponse(
          success: true,
          statusCode: 200,
          data: {'meals': [], 'page': 1, 'has_more': false},
        );
      }
      return ApiResponse(
        success: true,
        statusCode: 200,
        data: {'posts': [], 'page': 1, 'has_more': false},
      );
    };
  });

  tearDown(() async {
    NutritionService.skipLocalDbInTests = false;
    NutritionService.testAuthGet = null;
    NutritionService.testUserId = null;
  });

  testWidgets(
    'renders dynamic duration without cashback, and hold-to-join calls official join',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(393, 852));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final notifier = _FakeOfficialChallengesNotifier(
        OfficialChallengesState(
          overviews: {
            _testChallengeId: OfficialChallengeOverview.fromJson({
              'title': 'KliK Your Meal',
              'description': 'Log daily meals',
              'duration_days': 14,
              'is_joined': false,
            }),
          },
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            walletAccountProvider.overrideWithValue('meal-tester'),
            officialChallengesProvider.overrideWith((_) => notifier),
          ],
          child: const MaterialApp(
            home: LocalMealChallengePage(
              accountId: 'meal-tester',
              challengeId: _testChallengeId,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('14 days'), findsOneWidget);
      expect(find.textContaining('cashback'), findsNothing);

      await tester.ensureVisible(find.text('View Offer'));
      await tester.tap(find.text('View Offer'));
      await tester.pumpAndSettle();
      expect(find.text('How to Earn Reward'), findsOneWidget);
      expect(find.text('HT rewards'), findsOneWidget);
      await tester.tap(find.text('Hide Offer'));
      await tester.pumpAndSettle();

      final hold = find.byKey(const ValueKey('local_meal_hold'));
      final gesture = await tester.startGesture(tester.getCenter(hold));
      await tester.pump(const Duration(milliseconds: 110));
      await tester.pump(const Duration(milliseconds: 850));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(notifier.joinCalled, isTrue);
      expect(find.text('Start your first meal'), findsOneWidget);
    },
  );

  testWidgets('server meal opens Previous Meals with confirmed rewards and macros', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(393, 852));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final notifier = _FakeOfficialChallengesNotifier(
      OfficialChallengesState(
        overviews: {
          _testChallengeId: OfficialChallengeOverview.fromJson({
            'title': 'KliK Your Meal',
            'description': 'Log daily meals',
            'duration_days': 7,
            'is_joined': true,
            'enrollment_id': 'enroll-1',
          }),
        },
        progresses: {
          _testChallengeId: OfficialChallengeProgress(
            challengeId: _testChallengeId,
            enrollmentId: 'enroll-1',
            title: 'KliK Your Meal',
            description: 'Log daily meals',
            timezone: 'Asia/Kolkata',
            completionMode: 'STREAK',
            durationDays: 7,
            currentDay: 1,
            completedDays: 1,
            currentStreak: 1,
            longestStreak: 1,
            progressPercentage: 14,
            status: 'ONGOING',
            enrollmentStatus: 'ACTIVE',
            days: [
              OfficialChallengeDayProgress(
                day: 1,
                date: '2026-12-16',
                status: 'CURRENT',
                completedActivities: 1,
                totalActivities: 1,
                activities: const [],
                meals: [
                  NutritionMealReceipt(
                    mealId: 'meal-uuid-1',
                    date: '2026-12-16',
                    mealType: NutritionMealType.breakfast,
                    imageUrl: 'local_missing.jpg',
                    items: const [
                      NutritionFoodItem(
                        name: 'Avocado toast',
                        calories: 360,
                        protein: 12,
                        carbs: 28,
                        fat: 21,
                        fiber: 10,
                        quantity: 2,
                        unit: 'slice',
                        servingDescription: '2 slice',
                      ),
                    ],
                    totals: const NutritionMealTotals(
                      calories: 360,
                      protein: 12,
                      carbs: 28,
                      fat: 21,
                      fiber: 10,
                    ),
                    rewardClaims: const [
                      NutritionMealRewardClaim(
                        claimId: 'c1',
                        challengeId: _testChallengeId,
                        rewardCode: 'MEAL_LOG',
                        claimKey: 'event:p1:scan:inf-1',
                        coinsAwarded: 2000,
                        xpAwarded: 25,
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        },
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          walletAccountProvider.overrideWithValue('meal-tester'),
          officialChallengesProvider.overrideWith((_) => notifier),
        ],
        child: const MaterialApp(
          home: LocalMealChallengePage(
            accountId: 'meal-tester',
            challengeId: _testChallengeId,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final day1 = find.byKey(const ValueKey('local_meal_day_1'));
    await tester.ensureVisible(day1);
    await tester.tap(day1);
    await tester.pumpAndSettle();

    expect(find.text('Previous meals'), findsOneWidget);
    expect(find.text('Day 1 · Breakfast'), findsOneWidget);
    expect(find.text('2 HT Gold Coins · 25 XP'), findsAtLeastNWidgets(1));

    final photo = find.byWidgetPredicate(
      (widget) =>
          widget is Semantics && widget.properties.label == 'View Meal photo',
    );
    await tester.ensureVisible(photo);
    await tester.tap(photo);
    await tester.pumpAndSettle();
    expect(find.text('Meal photo'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.text('12 g'), findsOneWidget);
    expect(find.text('28 g'), findsOneWidget);
  });
}
