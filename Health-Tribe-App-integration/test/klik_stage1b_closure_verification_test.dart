import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:health_tribe_app/core/database/app_database.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/user_profile_extended_model.dart';
import 'package:health_tribe_app/core/orchestration/home_orchestrator.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/core/services/health_sync_service.dart';
import 'package:health_tribe_app/core/services/klik/klik_ai_contracts.dart';
import 'package:health_tribe_app/core/services/klik/klik_chat_router.dart';
import 'package:health_tribe_app/core/services/klik/klik_session_guard.dart';
import 'package:health_tribe_app/core/services/klik/klik_user_preferences_service.dart';
import 'package:health_tribe_app/core/services/klik/meal_pattern_engine.dart';
import 'package:health_tribe_app/core/services/klik/meal_planning_engine.dart';
import 'package:health_tribe_app/core/services/klik/nutrition_trend_engine.dart';
import 'package:health_tribe_app/core/services/klik/saved_meals_service.dart';
import 'package:health_tribe_app/core/services/klik/widget_notification_contract.dart';
import 'package:health_tribe_app/core/services/ml/shared_ml_hub.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/core/services/onboarding_service.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/klik_insight_page.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/voice_logging_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _pump(WidgetTester tester, {int count = 6}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database db;
  late Directory tempDir;
  String activeAccount = 'acct_closure_1';
  int activeEpoch = 100;

  const dmSansHashes = <String, String>{
    'DMSans_regular':
        '6fd5773a637cb4a7c36839eeca3106dcd1a8d92b138d1652e60fd4b2e31f74ab',
    'DMSans_500':
        '2e9fd260f8833152c4b6066527d1b9591e1afb50a341a2eac825c9b4d29ba414',
    'DMSans_600':
        'ab86961acdc191ac6c41bea55b4a5dbc4b2930918bfdbe8150a813c03aa59529',
    'DMSans_700':
        '37e0c64412c4bc4238d29a8f2efe99d52201747f206a3600f36cd228b1168f55',
    'DMSans_800':
        '8fdc879a693658a3b8d9fa63a066e1c744a3b7ef3aedb32cf8a15ba89281c574',
  };

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    tempDir = Directory.systemTemp.createTempSync('klik_closure_test_');
    Hive.init(tempDir.path);
    final sysFont = File('/System/Library/Fonts/Supplemental/Arial.ttf');
    if (sysFont.existsSync()) {
      final bytes = sysFont.readAsBytesSync();
      for (final e in dmSansHashes.entries) {
        File('${tempDir.path}/${e.key}_${e.value}.ttf').writeAsBytesSync(bytes);
      }
    }

    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (_) async => tempDir.path);

    const healthChannel = MethodChannel('flutter_health');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(healthChannel, (_) async => false);

    const secureChannel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureChannel, (call) async => null);

    const permissionChannel = MethodChannel(
      'flutter.baseflow.com/permissions/methods',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(permissionChannel, (call) async => 1);

    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 4,
        onConfigure: AppDatabase.configure,
        onCreate: AppDatabase.create,
        onUpgrade: AppDatabase.upgrade,
      ),
    );
    AppDatabase.setDatabaseForTesting(db);

    KlikSessionGuard.testSnapshotProvider = () => KlikSessionSnapshot(
      accountId: activeAccount,
      sessionEpoch: activeEpoch,
    );
  });

  setUp(() async {
    activeAccount = 'acct_closure_1';
    activeEpoch = 100;
    SharedPreferences.setMockInitialValues({});
    await db.delete('local_cache');
    await db.delete('sync_queue');
    KlikUserPreferencesService.clearGuestState();
    KlikUserPreferencesService.testOnboardingLoader = null;
    KlikUserPreferencesService.testProfileLoader = null;
    KlikUserPreferencesService.testGoalsLoader = null;
    KlikUserPreferencesService.testDiseaseProfileLoader = null;
    MealPlanningEngine.testPlanSaver = null;
    SavedMealsService.testDiaryBatchSaver = null;
    NutritionService.testAuthPost = null;
  });

  tearDownAll(() async {
    KlikSessionGuard.testSnapshotProvider = null;
    await Hive.close();
    await db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('1. Authoritative Dietary Binding & Allergy Safety', () {
    test(
      'unspecified preference asks user first instead of assuming omnivore; onboarding + diseaseProfile + allergies filter structured allergens',
      () async {
        // 1a. No onboarding / stored diet -> asks for missing dietary preference
        KlikUserPreferencesService.testOnboardingLoader = () async =>
            const OnboardingResult(success: false);
        KlikUserPreferencesService.testGoalsLoader = () async =>
            const NutritionGoals.empty();

        final askFirst = await KlikChatRouter.tryHandleLocalIntent(
          message: 'Help me plan meals for the next seven days',
          accountId: activeAccount,
        );
        expect(askFirst, isNotNull);
        expect(askFirst!.generatedPlan, isNull);
        expect(askFirst.replyText, contains('dietary preference'));
        expect(askFirst.ctas, contains('Dietary pref: Vegetarian'));

        // 1b. Authoritative onboarding + diseaseProfile + structured allergen exclusions
        KlikUserPreferencesService.testOnboardingLoader = () async =>
            const OnboardingResult(
              success: true,
              data: {
                'nutrition': {
                  'food_pref': 'vegetarian',
                  'allergies': ['peanut', 'dairy'],
                },
                'goals': {'fit_goal': 'improve_nutrition'},
                'health': {
                  'issues': ['diabetes'],
                },
              },
            );
        KlikUserPreferencesService.testProfileLoader = () async =>
            const UserProfileExtended(
              id: 'acct_closure_1',
              name: 'Test',
              fullName: 'Test User',
              email: '',
              mobileNo: '',
              avatarUrl: '',
              dateOfBirth: '',
              age: 30,
              gender: UserGender.female,
              weightKg: 60,
              heightCm: 165,
              fitnessGoal: FitnessGoal.improveNutrition,
              createdAt: null,
            );
        KlikUserPreferencesService.testGoalsLoader = () async =>
            const NutritionGoals(dailyCalories: 1850, dailyFiber: 28);
        KlikUserPreferencesService.testDiseaseProfileLoader = () async => {
          'conditions': ['prediabetes'],
          'allergies': ['sesame'],
        };

        final prefs = await KlikUserPreferencesService.loadForAccount(
          accountId: activeAccount,
        );
        expect(prefs.dietType, 'vegetarian');
        expect(prefs.hasConfiguredDiet, isTrue);
        expect(prefs.effectiveAllergenGroups, contains(AllergenGroup.peanut));
        expect(prefs.effectiveAllergenGroups, contains(AllergenGroup.dairy));
        expect(prefs.effectiveAllergenGroups, contains(AllergenGroup.sesame));
        expect(prefs.medicalConditions, containsAll(['diabetes', 'prediabetes']));
        expect(prefs.nutritionGoals?.dailyFiber, 28);

        final planResp = await KlikChatRouter.tryHandleLocalIntent(
          message: 'Help me plan meals for the next seven days',
          accountId: activeAccount,
        );
        expect(planResp?.generatedPlan, isNotNull);
        final plan = planResp!.generatedPlan!;
        // All 7 days checked: zero dairy (paneer/dairy milk), zero peanut, zero eggs/chicken
        for (final day in plan.days) {
          for (final slot in day.meals.values) {
            final ingTags = slot.ingredients
                .expand((i) => i.allergenTags)
                .toSet();
            expect(ingTags.contains(AllergenGroup.dairy), isFalse);
            expect(ingTags.contains(AllergenGroup.peanut), isFalse);
            expect(ingTags.contains(AllergenGroup.egg), isFalse);
            expect(slot.title.toLowerCase(), isNot(contains('paneer')));
            expect(slot.title.toLowerCase(), isNot(contains('peanut')));
          }
        }

        // Suggestions never make medical/allergen-free guarantees
        final sugResp = await KlikChatRouter.tryHandleLocalIntent(
          message: 'Suggest fibre-rich foods',
          accountId: activeAccount,
        );
        expect(sugResp!.replyText, contains('not a medical or allergen-free guarantee'));
        expect(sugResp.replyText.toLowerCase(), isNot(contains('peanuts')));
      },
    );

    test(
      'guest-mode preferences stay ephemeral in memory and never persist to another account',
      () async {
        await KlikUserPreferencesService.saveForAccount(
          accountId: 'local_guest',
          preferences: const UserDietaryPreferences(
            dietType: 'omnivore',
            allergies: ['soy'],
          ),
        );
        final guestLoaded = await KlikUserPreferencesService.loadForAccount(
          accountId: 'local_guest',
        );
        expect(guestLoaded.dietType, 'omnivore');

        KlikUserPreferencesService.clearGuestState();
        final newUserLoaded = await KlikUserPreferencesService.loadForAccount(
          accountId: 'acct_fresh_user',
        );
        expect(newUserLoaded.dietType, 'unspecified');
        expect(newUserLoaded.allergies, isEmpty);
      },
    );
  });

  group('2. Screen-Level Interactive 7-Day Plan, Swap, Grocery Recalc & Persistence Gate', () {
    testWidgets(
      'all 7 days visible & individually swappable, grocery recalculates, failed save blocks confirmation, and confirmed plan restores across restart',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 932));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.runAsync(() async {
          KlikUserPreferencesService.testOnboardingLoader = () async =>
              const OnboardingResult(success: false);
          KlikUserPreferencesService.testProfileLoader = () async => null;
          KlikUserPreferencesService.testGoalsLoader = () async =>
              const NutritionGoals.empty();
          await KlikUserPreferencesService.saveForAccount(
            accountId: activeAccount,
            preferences: const UserDietaryPreferences(
              dietType: 'eggetarian',
              mealsPerDayPreference: 3,
            ),
          );
        });

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: VoiceLoggingSheet(captureMode: CaptureMode.nutrition),
            ),
          ),
        );
        await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 120)),
        );
        await _pump(tester);

        // Request 7-day meal plan
        await tester.enterText(
          find.byType(TextField).last,
          'Help me plan meals for the next seven days',
        );
        await _pump(tester, count: 2);
        await tester.tap(find.byIcon(Icons.arrow_upward).last);
        for (var i = 0; i < 15; i++) {
          await tester.runAsync(
            () => Future.delayed(const Duration(milliseconds: 100)),
          );
          await _pump(tester, count: 2);
          if (find.text('Day 7').evaluate().isNotEmpty) break;
        }

        // All 7 days exist inside the bounded scrollable plan card
        expect(find.text('Day 1'), findsOneWidget);
        await tester.runAsync(
          () => Scrollable.ensureVisible(
            tester.element(find.text('Day 4')),
            alignment: 0.3,
          ),
        );
        await _pump(tester, count: 3);
        expect(find.text('Day 4'), findsOneWidget);
        await tester.runAsync(
          () => Scrollable.ensureVisible(
            tester.element(find.text('Day 7')),
            alignment: 0.3,
          ),
        );
        await _pump(tester, count: 3);
        expect(find.text('Day 7'), findsOneWidget);
        await tester.runAsync(
          () => Scrollable.ensureVisible(
            tester.element(find.text('Draft')),
            alignment: 0.3,
          ),
        );
        await _pump(tester, count: 3);
        expect(find.text('Draft'), findsOneWidget);

        // Build grocery list (ensure visible at upper half of viewport above input bar)
        await tester.runAsync(
          () => Scrollable.ensureVisible(
            tester.element(find.text('Build grocery list')),
            alignment: 0.25,
          ),
        );
        await _pump(tester, count: 4);
        await tester.tap(find.text('Build grocery list'));
        for (var i = 0; i < 15; i++) {
          await tester.runAsync(
            () => Future.delayed(const Duration(milliseconds: 100)),
          );
          await _pump(tester, count: 2);
          if (find.textContaining('approx', findRichText: true)
              .evaluate()
              .isNotEmpty) {
            break;
          }
        }
        expect(
          find.textContaining('approx', findRichText: true),
          findsWidgets,
        );

        // Scroll back to plan card and perform single-slot swap on Day 1 Breakfast
        final swapKey = find.byKey(const Key('swap_day_1_breakfast'));
        await tester.runAsync(
          () => Scrollable.ensureVisible(
            tester.element(swapKey),
            alignment: 0.25,
          ),
        );
        await _pump(tester, count: 4);
        await tester.tap(swapKey);
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(
            () => Future.delayed(const Duration(milliseconds: 80)),
          );
          await _pump(tester, count: 2);
          if (find.textContaining('v2').evaluate().isNotEmpty) break;
        }
        expect(find.textContaining('7-Day Plan (7 days · v2)'), findsOneWidget);

        // Failed persistence MUST NOT display false Confirmed state!
        MealPlanningEngine.testPlanSaver = (_) async => false;
        final confirmBtn = find.widgetWithText(FilledButton, 'Confirm plan');
        await tester.runAsync(
          () => Scrollable.ensureVisible(
            tester.element(confirmBtn),
            alignment: 0.3,
          ),
        );
        await _pump(tester, count: 3);
        await tester.tap(confirmBtn);
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(
            () => Future.delayed(const Duration(milliseconds: 80)),
          );
          await _pump(tester, count: 2);
          if (find.textContaining('Could not confirm plan').evaluate().isNotEmpty) {
            break;
          }
        }
        expect(find.textContaining('Could not confirm plan'), findsOneWidget);
        expect(find.text('Confirmed'), findsNothing);
        expect(find.widgetWithText(FilledButton, 'Confirm plan'), findsOneWidget);

        // Now allow real SQLite persistence & confirm -> persists & survives restart
        MealPlanningEngine.testPlanSaver = null;
        final retryConfirmBtn = find.widgetWithText(FilledButton, 'Confirm plan');
        await tester.tap(retryConfirmBtn);
        for (var i = 0; i < 15; i++) {
          await tester.runAsync(
            () => Future.delayed(const Duration(milliseconds: 100)),
          );
          await _pump(tester, count: 2);
          if (find.text('Confirmed').evaluate().isNotEmpty) break;
        }
        expect(find.text('Confirmed'), findsOneWidget);

        // Verify persisted active plan restores cleanly with exact planId & incremented version
        final restored = await tester.runAsync(
          () => MealPlanningEngine.loadActivePlan(activeAccount),
        );
        expect(restored, isNotNull);
        expect(restored!.isConfirmed, isTrue);
        expect(restored.version, 3);
        expect(restored.days.length, 7);

        // Zero diary records created by planning/confirming/grocery list
        final cached = await tester.runAsync(
          () => db.query(
            'local_cache',
            where: "cache_key LIKE 'nutrition_diary:%'",
          ),
        );
        expect(cached, isEmpty);

        // Cancel ONLY this planId
        final cancelled = await tester.runAsync(
          () => MealPlanningEngine.cancelPlan(
            accountId: activeAccount,
            planId: restored.planId,
          ),
        );
        expect(cancelled, isTrue);
        final afterCancel = await tester.runAsync(
          () => MealPlanningEngine.loadActivePlan(activeAccount),
        );
        expect(afterCancel, isNull);
      },
    );
  });

  group('3. Saved Meal Retry Idempotency, Account Switch Guards & Health Trends', () {
    test(
      'duplicate saved-meal submission ID across retries creates only one diary batch and blocks guest writes',
      () async {
        // Guest account write must fail closed
        await expectLater(
          () => SavedMealsService.saveMeal(
            accountId: 'local_guest',
            name: 'Guest Toast',
            items: const [
              NutritionFoodItem(
                name: 'Toast',
                calories: 80,
                protein: 3,
                carbs: 14,
                fat: 1,
                fiber: 1,
              ),
            ],
            defaultMealType: NutritionMealType.breakfast,
          ),
          throwsStateError,
        );

        int saveCalls = 0;
        SavedMealsService.testDiaryBatchSaver = ({
          required DateTime date,
          required NutritionMealType mealType,
          required List<NutritionFoodItem> foodItems,
          required String source,
          required String saveGroupId,
          required List<String> preGeneratedEntryIds,
          String? imageUrl,
          String? accountId,
        }) async {
          saveCalls++;
          return preGeneratedEntryIds;
        };

        final meal = await SavedMealsService.saveMeal(
          accountId: activeAccount,
          name: 'Black Coffee',
          items: const [
            NutritionFoodItem(
              name: 'Black Coffee',
              calories: 10,
              protein: 0,
              carbs: 2,
              fat: 0,
              fiber: 0,
            ),
          ],
          defaultMealType: NutritionMealType.snacks,
        );

        final submissionId = SavedMealsService.newSubmissionId(meal.id);
        final first = await SavedMealsService.trackSavedMeal(
          meal: meal,
          userConfirmed: true,
          clientSubmissionId: submissionId,
        );
        final retry = await SavedMealsService.trackSavedMeal(
          meal: first.updatedMeal,
          userConfirmed: true,
          clientSubmissionId: submissionId,
        );

        expect(saveCalls, 1);
        expect(retry.entryIds, first.entryIds);
        expect(retry.updatedMeal.usageCount, first.updatedMeal.usageCount);
      },
    );

    test(
      'account switching mid-flight invalidates stale KlikUserPreferencesService load',
      () async {
        final gate = Completer<OnboardingResult>();
        KlikUserPreferencesService.testOnboardingLoader = () => gate.future;

        final future = KlikUserPreferencesService.loadForAccount(
          accountId: activeAccount,
        );
        // Simulate account switch mid-load
        activeAccount = 'acct_other_user';
        activeEpoch++;
        gate.complete(
          const OnboardingResult(
            success: true,
            data: {
              'nutrition': {'food_pref': 'vegan'},
            },
          ),
        );

        final result = await future;
        expect(result.hasConfiguredDiet, isFalse);
      },
    );

    test(
      'NutritionTrendEngine combines HealthDailySummary + incomplete diary honestly without skipping-meal conflation or medical claims',
      () async {
        final healthSummary = HealthDailySummary(
          date: DateTime(2026, 12, 17),
          steps: 9200,
          activeCalories: 380,
          sleepMinutes: 420,
        );
        final diaryByDate = <DateTime, Map<NutritionMealType, List<NutritionDiaryEntry>>>{
          for (int i = 0; i < 4; i++)
            DateTime(2026, 12, 14 + i): {
              NutritionMealType.lunch: [
                NutritionDiaryEntry(
                  id: 'l_$i',
                  mealType: NutritionMealType.lunch,
                  date: DateTime(2026, 12, 14 + i),
                  source: 'manual',
                  item: const NutritionFoodItem(
                    name: 'Dal & Rice',
                    calories: 500,
                    protein: 18,
                    carbs: 80,
                    fat: 8,
                    fiber: 6,
                  ),
                ),
              ],
            },
        };

        final report = await NutritionTrendEngine.analyzeWindow(
          windowDays: 14,
          now: DateTime(2026, 12, 17, 12, 0),
          goals: const NutritionGoals(dailyCalories: 1900, dailyFiber: 28),
          diaryByDate: diaryByDate,
          healthSummary: healthSummary,
        );

        // 4 recorded days out of 14: average must divide by 4 (500 kcal), NOT 14 (143 kcal)!
        expect(report.recordedDays, 4);
        expect(report.avgDailyCalories, 500);
        expect(report.healthSummary, isNotNull);

        final msgs = report.observations.map((o) => o.message).join(' | ');
        expect(msgs, contains('9200 recorded steps'));
        expect(msgs.toLowerCase(), isNot(contains('diagnose')));
        expect(msgs.toLowerCase(), isNot(contains('deficiency')));
        final limits = report.observations.map((o) => o.limitations).join(' | ');
        expect(limits, contains('unrecorded diary entries'));
      },
    );

    testWidgets(
      'KlikInsightPage drops stale async trend/pattern updates when account switches mid-refresh',
      (tester) async {
        final delayedSummary = Completer<ApiResponse>();
        NutritionService.testAuthGet = (endpoint, {params}) async {
          if (endpoint == 'api/nutrition/goals') {
            return delayedSummary.future;
          }
          return ApiResponse(success: true, statusCode: 200, data: {});
        };
        NutritionService.testUserId = () async => activeAccount;
        addTearDown(() {
          NutritionService.testAuthGet = null;
          NutritionService.testUserId = null;
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              healthProvider.overrideWith(
                (ref) => HealthProvider(
                  accountIdLoader: () async => activeAccount,
                  authGetOverride: (path, {params}) async =>
                      ApiResponse(success: true, statusCode: 200, data: {}),
                ),
              ),
              homeOrchestratorProvider.overrideWith(
                (ref) => HomeOrchestrator(),
              ),
            ],
            child: const MaterialApp(home: KlikInsightPage()),
          ),
        );
        await _pump(tester, count: 2);

        // Switch account mid-flight BEFORE delayed goals/insights return!
        activeAccount = 'acct_switched_b';
        activeEpoch++;

        delayedSummary.complete(
          ApiResponse(
            success: true,
            statusCode: 200,
            data: {'daily_calories': 2400, 'daily_fiber': 35},
          ),
        );
        await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 120)),
        );
        await _pump(tester, count: 4);

        // Stale acct_closure_1 insights card must not render under switched session
        expect(find.text('KliK Nutrition Insights'), findsNothing);
      },
    );

    testWidgets(
      'KlikNutritionInsightsCard supports 7d / 14d / 30d window switching cleanly',
      (tester) async {
        int selectedWindow = 14;
        final report = await tester.runAsync(
          () => NutritionTrendEngine.analyzeWindow(
            windowDays: 7,
            now: DateTime(2026, 12, 17),
            diaryByDate: const {},
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: KlikNutritionInsightsCard(
                report: report,
                patternSuggestion: null,
                selectedWindowDays: selectedWindow,
                onWindowDaysChanged: (d) => selectedWindow = d,
                onOpenChatPrompt: (_) {},
                onTrackPattern: (_) {},
                onDismissPatternToday: (_) {},
                onSuppressPatternForever: (_) {},
              ),
            ),
          ),
        );
        await _pump(tester);

        expect(find.text('7d'), findsOneWidget);
        expect(find.text('14d'), findsOneWidget);
        expect(find.text('30d'), findsOneWidget);
        await tester.tap(find.text('30d'));
        await _pump(tester);
        expect(selectedWindow, 30);
      },
    );

    test(
      'SharedMlHub food gate reconciles 0.40 threshold & avoids over-aggressive rejection of uncertain/dishware images',
      () async {
        expect(SharedMlHub.kFoodLabelConfidenceThreshold, 0.40);
        final dummy = File('/tmp/nonexistent_klik_eval.jpg');

        // Empty labels -> uncertain -> fail open (true)
        final emptyOk = await SharedMlHub.containsFoodLocally(
          dummy,
          labelExtractorOverride: (_) async => const [],
        );
        expect(emptyOk, isTrue);

        // Dishware/bowl without explicit food label -> fail open (true)
        final bowlOk = await SharedMlHub.containsFoodLocally(
          dummy,
          labelExtractorOverride: (_) async => const ['bowl', 'tableware'],
        );
        expect(bowlOk, isTrue);

        // Clear non-food labels -> filtered out (false)
        final deskRejected = await SharedMlHub.containsFoodLocally(
          dummy,
          labelExtractorOverride: (_) async => const ['computer keyboard', 'desk'],
        );
        expect(deskRejected, isFalse);

        // Widget notification gate remains master-disabled
        final payload = WidgetNotificationContract.fromPatternSuggestion(
          MealPatternSuggestion(
            suggestionId: 'p1',
            accountId: activeAccount,
            patternType: MealPatternType.dailyTimeWindow,
            foodName: 'Black Coffee',
            mealType: NutritionMealType.snacks,
            items: const [],
            displayPrompt: 'You usually have Black Coffee around 11:00 AM.',
            confidence: 0.9,
            evidenceCount: 5,
            lastSeenAt: DateTime(2026, 12, 16),
            deduplicationKey: 'p1',
          ),
        );
        final gate = await WidgetNotificationContract.evaluateDispatchGate(
          payload: payload,
          userPersonalizationConsent: true,
          hasPendingComplaintSuppression: false,
          alreadyDispatchedKeys: const {},
          masterEnabledOverride: false,
        );
        expect(gate.isEligible, isFalse);
        expect(gate.reason, 'ENGAGEMENT_MASTER_DISABLED');
      },
    );
  });
}
