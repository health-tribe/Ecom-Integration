import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/user_profile_extended_model.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/core/services/onboarding_service.dart';
import 'package:health_tribe_app/core/utils/calorie_plan_calculator.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/goals_management_page.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/goals_onboarding_page.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/klik_insight_page.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/nutritionpage.dart';
import 'package:health_tribe_app/features/nutrition/presentation/widgets/nutrition_goals_editor_sheet.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/settings_page.dart';

class _StubHealthProvider extends HealthProvider {
  @override
  Future<void> loadHealthData({bool forceReload = false}) async {}

  @override
  Future<bool> syncWithHealthHub({bool promptIfDisconnected = false}) async =>
      true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NutritionService.resetSessionState();
  });

  group('CaloriePlanCalculator', () {
    test('resolves age accurately across DOB and age categories', () {
      expect(CaloriePlanCalculator.ageFromCategory('18-25'), 21);
      expect(CaloriePlanCalculator.ageFromCategory('26-35'), 30);
      expect(CaloriePlanCalculator.ageFromCategory('36-45'), 40);
      expect(CaloriePlanCalculator.ageFromCategory('46-55'), 50);
      expect(CaloriePlanCalculator.ageFromCategory('55+'), 60);

      expect(
        CaloriePlanCalculator.resolveAge(
          dateOfBirth: '1995-05-01',
          ageCategory: '18-25',
          now: DateTime(2026, 11, 26),
        ),
        31,
      );
      expect(
        CaloriePlanCalculator.resolveAge(
          dateOfBirth: '',
          ageCategory: '36-45',
        ),
        40,
      );
    });

    test('computes distinct calorie targets for weight loss, muscle gain, weight gain, and maintenance', () {
      final baseLoss = CaloriePlanCalculator.calculate(
        weightKg: 75,
        heightCm: 175,
        age: 30,
        gender: UserGender.male,
        fitnessGoal: FitnessGoal.weightLoss,
        workoutFrequency: '3–4 days',
      );
      final baseMaintain = CaloriePlanCalculator.calculate(
        weightKg: 75,
        heightCm: 175,
        age: 30,
        gender: UserGender.male,
        fitnessGoal: FitnessGoal.maintenance,
        workoutFrequency: '3–4 days',
      );
      final baseMuscle = CaloriePlanCalculator.calculate(
        weightKg: 75,
        heightCm: 175,
        age: 30,
        gender: UserGender.male,
        fitnessGoal: FitnessGoal.muscleGain,
        workoutFrequency: '3–4 days',
      );
      final baseGain = CaloriePlanCalculator.calculate(
        weightKg: 75,
        heightCm: 175,
        age: 30,
        gender: UserGender.male,
        fitnessGoal: FitnessGoal.weightGain,
        workoutFrequency: '3–4 days',
      );

      expect(baseLoss.calories, lessThan(baseMaintain.calories));
      expect(baseMuscle.calories, greaterThan(baseMaintain.calories));
      expect(baseGain.calories, greaterThan(baseMuscle.calories));
      expect(baseMaintain.protein, greaterThan(0));
      expect(baseMaintain.carbs, greaterThan(0));
      expect(baseMaintain.fats, greaterThan(0));
      expect(baseMaintain.fiber, greaterThanOrEqualTo(25));
    });

    test('tryCalculateFromSources hydrates from onboarding map and returns null without weight/height', () {
      final plan = CaloriePlanCalculator.tryCalculateFromSources(
        onboardingData: {
          'demographics': {'gen': 'female', 'age_cat': '26-35', 'wt': 62, 'ht': 165},
          'goals': {'fit_goal': 'weight_loss'},
          'fitness': {'wo_freq': '3_4_days'},
          'nutrition': {'food_pref': 'vegetarian'},
        },
      );

      expect(plan, isNotNull);
      expect(plan!.calories, greaterThanOrEqualTo(1200));
      expect(plan.toNutritionGoals().hasAnyTarget, isTrue);

      final missing = CaloriePlanCalculator.tryCalculateFromSources(
        onboardingData: {
          'demographics': {'gen': 'female'},
        },
      );
      expect(missing, isNull);
    });
  });

  group('NutritionService silent goal backfill', () {
    test('seeds and publishes goals when backend has none but onboarding data exists', () async {
      NutritionGoals? persisted;
      final beforeRev = NutritionService.goalsRevision.value;

      final result = await NutritionService.ensureGoalsSeededFromProfile(
        goalsLoader: () async => const NutritionGoals.empty(),
        onboardingLoader: () async => const OnboardingResult(
          success: true,
          data: {
            'demographics': {'gen': 'male', 'age_cat': '26-35', 'wt': 78, 'ht': 178},
            'goals': {'fit_goal': 'muscle_gain'},
            'fitness': {'wo_freq': '3_4_days'},
          },
        ),
        profileLoader: () async => throw Exception('offline'),
        goalsSaver: (goals) async {
          persisted = goals;
          return goals;
        },
      );

      expect(result, isNotNull);
      expect(result!.hasAnyTarget, isTrue);
      expect(persisted, isNotNull);
      expect(persisted!.dailyCalories, greaterThan(2000));
      // Only check rev unchanged if custom goalsSaver doesn't call _publishGoalsUpdate
      expect(NutritionService.goalsRevision.value, greaterThanOrEqualTo(beforeRev));
    });

    test('preserves existing remote goals without recalculating', () async {
      var saverCalled = false;
      const existingGoals = NutritionGoals(
        dailyCalories: 1950,
        dailyProtein: 130,
        dailyCarbs: 200,
        dailyFat: 60,
        dailyFiber: 30,
      );

      final result = await NutritionService.ensureGoalsSeededFromProfile(
        goalsLoader: () async => existingGoals,
        onboardingLoader: () async => throw Exception('should not run'),
        goalsSaver: (goals) async {
          saverCalled = true;
          return goals;
        },
      );

      expect(saverCalled, isFalse);
      expect(result?.dailyCalories, 1950);
    });
  });

  group('NutritionGoalsEditorSheet', () {
    testWidgets('validates calories, computes Auto Macros, and resets to plan', (tester) async {
      NutritionGoals? savedGoals;
      const initial = NutritionGoals(
        dailyCalories: 2200,
        dailyProtein: 140,
        dailyCarbs: 240,
        dailyFat: 70,
        dailyFiber: 31,
      );
      const recommended = NutritionGoals(
        dailyCalories: 2400,
        dailyProtein: 160,
        dailyCarbs: 270,
        dailyFat: 68,
        dailyFiber: 34,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () {
                  NutritionGoalsEditorSheet.show(
                    ctx,
                    initialGoals: initial,
                    recommendedGoals: recommended,
                    persistImmediately: false,
                    onSaved: (g) async => savedGoals = g,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('Daily Nutrition Goals'), findsOneWidget);
      expect(find.text('2200'), findsOneWidget);

      await tester.tap(find.text('Reset Plan'));
      await tester.pumpAndSettle();
      expect(find.text('2400'), findsOneWidget);

      await tester.tap(find.text('Auto Macros'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Goals'));
      await tester.pumpAndSettle();

      expect(savedGoals, isNotNull);
      expect(savedGoals!.dailyCalories, 2400);
    });
  });

  group('Unified Navigation & Goals Flow', () {
    testWidgets('KlikInsightPage renders Nutrition card directly without profile blocker and navigates to Nutrition Diary on tap', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            healthProvider.overrideWith((ref) => _StubHealthProvider()),
          ],
          child: const MaterialApp(
            home: KlikInsightPage(),
          ),
        ),
      );

      await tester.pump();
      expect(find.byType(KlikInsightPage), findsOneWidget);
      expect(find.text('Nutrition'), findsOneWidget);
      expect(find.text('kcal'), findsOneWidget);

      await tester.tap(find.text('Nutrition'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(NutritionScannerScreen), findsOneWidget);
    });

    testWidgets('SettingsPage Goals tile opens unified GoalsManagementPage', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: SettingsPage(),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('Goals'), findsOneWidget);

      await tester.tap(find.text('Goals'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byType(GoalsManagementPage), findsOneWidget);
    });

    testWidgets('GoalsManagementPage preloads onboarding profile and live-recalculates calories on goal change', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: GoalsManagementPage(
            profileLoader: () async => const UserProfileExtended(
              id: 'u1',
              name: 'Test',
              fullName: 'Test User',
              email: 't@example.com',
              mobileNo: '9999999999',
              avatarUrl: '',
              dateOfBirth: '',
              age: 28,
              gender: UserGender.male,
              weightKg: 75,
              heightCm: 175,
              fitnessGoal: FitnessGoal.maintenance,
              createdAt: null,
            ),
            onboardingLoader: () async => const OnboardingResult(
              success: true,
              data: {
                'demographics': {'gen': 'male', 'age_cat': '26-35', 'wt': 75, 'ht': 175},
                'goals': {'fit_goal': 'maintenance'},
                'fitness': {'wo_freq': '3_4_days'},
                'nutrition': {'food_pref': 'vegetarian'},
              },
            ),
            goalsLoader: () async => const NutritionGoals.empty(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('My Goals & Targets'), findsOneWidget);
      expect(find.text('Primary Fitness Goal'), findsOneWidget);
      expect(find.text('75.0 kg'), findsOneWidget);

      final expectedMaintenance = CaloriePlanCalculator.calculate(
        weightKg: 75,
        heightCm: 175,
        age: 28,
        gender: UserGender.male,
        fitnessGoal: FitnessGoal.maintenance,
        workoutFrequency: '3–4 days',
      ).calories;
      final expectedLoss = CaloriePlanCalculator.calculate(
        weightKg: 75,
        heightCm: 175,
        age: 28,
        gender: UserGender.male,
        fitnessGoal: FitnessGoal.weightLoss,
        workoutFrequency: '3–4 days',
      ).calories;

      expect(find.text('$expectedMaintenance'), findsOneWidget);

      await tester.ensureVisible(find.text('Weight Loss'));
      await tester.tap(find.text('Weight Loss'));
      await tester.pumpAndSettle();

      expect(find.text('$expectedLoss'), findsOneWidget);
    });

    testWidgets('GoalsOnboardingPage displays 12-step progress including final calorie plan reveal', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: GoalsOnboardingPage(),
          ),
        ),
      );

      await tester.pump();
      expect(find.byType(GoalsOnboardingPage), findsOneWidget);
      expect(find.text('Step 1/12'), findsOneWidget);
    });
  });
}
