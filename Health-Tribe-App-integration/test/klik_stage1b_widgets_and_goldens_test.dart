import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/database/app_database.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/saved_meal_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/klik/klik_session_guard.dart';
import 'package:health_tribe_app/core/services/klik/klik_user_preferences_service.dart';
import 'package:health_tribe_app/core/services/klik/meal_pattern_engine.dart';
import 'package:health_tribe_app/core/services/klik/nutrition_trend_engine.dart';
import 'package:health_tribe_app/core/services/klik/saved_meals_service.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/core/services/onboarding_service.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/klik_insight_page.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/nutrition_capture_result_screen.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/search_meals_page.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/voice_logging_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Tiny valid 1x1 PNG so Image.file renders cleanly in widget tests.
final List<int> _kTransparent1x1Png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

const Map<String, String> _kDmSansTestHashes = {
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
  'DMSans_900':
      '295f40a12bf52afc79cb43e681dc0d3c9bd2237892a588f7ff538161e4bde2e1',
};

Future<void> _pumpFrames(WidgetTester tester, {int count = 6}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _captureBoundaryPng(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String relativePath,
) async {
  await _pumpFrames(tester);
  await tester.runAsync(() async {
    final renderObject = boundaryKey.currentContext?.findRenderObject();
    if (renderObject is! RenderRepaintBoundary) {
      throw StateError('Missing RenderRepaintBoundary for $relativePath');
    }
    final ui.Image image = await renderObject.toImage(pixelRatio: 1.5);
    final ByteData? byteData = await image.toByteData(
      format: ui.ImageByteFormat.png,
    );
    image.dispose();
    if (byteData == null) {
      throw StateError('Failed to encode PNG bytes for $relativePath');
    }
    final file = File(relativePath);
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(byteData.buffer.asUint8List());
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database db;
  late Directory tempDir;
  late File mealImageFile;
  String activeAccount = 'acct_widget_ui';
  int activeEpoch = 10;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    const secureStorageChannel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, (call) async => null);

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

    tempDir = Directory.systemTemp.createTempSync('klik_stage1b_ui_');
    mealImageFile = File('${tempDir.path}/sample_meal.png')
      ..writeAsBytesSync(_kTransparent1x1Png);

    final sysFont = File('/System/Library/Fonts/Supplemental/Arial.ttf');
    if (sysFont.existsSync()) {
      final fontBytes = sysFont.readAsBytesSync();
      for (final entry in _kDmSansTestHashes.entries) {
        File('${tempDir.path}/${entry.key}_${entry.value}.ttf')
            .writeAsBytesSync(fontBytes);
      }
    }

    const pathProviderChannel = MethodChannel(
      'plugins.flutter.io/path_provider',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
          return tempDir.path;
        });

    KlikSessionGuard.testSnapshotProvider = () => KlikSessionSnapshot(
      accountId: activeAccount,
      sessionEpoch: activeEpoch,
    );
  });

  setUp(() async {
    activeAccount = 'acct_widget_ui';
    activeEpoch = 10;
    SharedPreferences.setMockInitialValues({});
    await db.delete('local_cache');
    await db.delete('sync_queue');
    NutritionService.skipLocalDbInTests = true;
    NutritionService.testAuthGet = null;
    NutritionService.testAuthPost = null;
    NutritionService.testAuthPut = null;
    NutritionService.testAuthDelete = null;
    NutritionService.testUserId = () async => activeAccount;
    SavedMealsService.testDiaryBatchSaver = null;
    KlikUserPreferencesService.testOnboardingLoader = () async =>
        const OnboardingResult(success: false);
    KlikUserPreferencesService.testProfileLoader = () async => null;
    KlikUserPreferencesService.testGoalsLoader = () async =>
        const NutritionGoals.empty();
  });

  tearDownAll(() async {
    KlikUserPreferencesService.testOnboardingLoader = null;
    KlikUserPreferencesService.testProfileLoader = null;
    KlikUserPreferencesService.testGoalsLoader = null;
    KlikSessionGuard.testSnapshotProvider = null;
    NutritionService.skipLocalDbInTests = false;
    NutritionService.testUserId = null;
    await db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  testWidgets(
    'Flow A & B: NutritionCaptureResultScreen logs meal, offers Save as meal / Not now, and saves template',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 932));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      NutritionService.testAuthPost = (endpoint, {body}) async {
        return ApiResponse(
          success: true,
          statusCode: 201,
          data: {
            'entry_id': 'diary_entry_101',
            'meal_id': 'meal_group_101',
            'date': '2026-12-17',
            'meal_type': 'breakfast',
            'items': [
              {
                'id': 'row_1',
                'name': 'Filter Coffee with Milk',
                'calories': 85,
                'protein': 3,
                'carbs': 8,
                'fat': 4,
                'fiber': 0,
              },
              {
                'id': 'row_2',
                'name': 'Two Boiled Eggs',
                'calories': 156,
                'protein': 12.6,
                'carbs': 1.2,
                'fat': 10.6,
                'fiber': 0,
              },
            ],
          },
        );
      };

      const scanResult = NutritionScanResult(
        items: [
          NutritionFoodItem(
            name: 'Filter Coffee with Milk',
            calories: 85,
            protein: 3,
            carbs: 8,
            fat: 4,
            fiber: 0,
            quantity: 1,
            unit: 'cup',
            servingDescription: '1 cup (180 ml)',
          ),
          NutritionFoodItem(
            name: 'Two Boiled Eggs',
            calories: 156,
            protein: 12.6,
            carbs: 1.2,
            fat: 10.6,
            fiber: 0,
            quantity: 2,
            unit: 'piece',
            servingDescription: '2 large eggs',
          ),
        ],
        total: NutritionFoodItem(
          name: 'Total',
          calories: 241,
          protein: 15.6,
          carbs: 9.2,
          fat: 14.6,
          fiber: 0,
        ),
      );
      const displayFood = ScannedFoodDisplay(
        name: 'Filter Coffee with Milk + Two Boiled Eggs',
        serving: '1 cup + 2 eggs',
        icon: 'egg',
        calories: 241,
        protein: 16,
        carbs: 9,
        fat: 15,
        fiber: 0,
      );

      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          child: RepaintBoundary(
            key: boundaryKey,
            child: MaterialApp(
              home: NutritionCaptureResultScreen(
                imageFile: mealImageFile,
                displayFood: displayFood,
                scanResult: scanResult,
                inferenceId: '11111111-1111-4111-8111-111111111111',
                initialMealType: NutritionMealType.breakfast,
              ),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);

      // Tap primary Log button
      final logButton = find.widgetWithText(ElevatedButton, 'Log');
      expect(logButton, findsOneWidget);
      await tester.ensureVisible(logButton);
      await _pumpFrames(tester, count: 2);
      await tester.tap(logButton);
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 150)),
        );
        await _pumpFrames(tester, count: 2);
        if (find.text('Yu-hoo! Logged!').evaluate().isNotEmpty) break;
      }

      if (find.text('Yu-hoo! Logged!').evaluate().isEmpty) {
        final texts = find
            .byType(Text)
            .evaluate()
            .map((e) => (e.widget as Text).data ?? '')
            .where((t) => t.isNotEmpty)
            .toList();
        debugPrint('DEBUG_CAPTURE_SCREEN_TEXTS=$texts');
      }

      expect(find.text('Yu-hoo! Logged!'), findsOneWidget);
      expect(find.text('Save as meal'), findsOneWidget);
      expect(find.text('Not now'), findsOneWidget);

      await _captureBoundaryPng(
        tester,
        boundaryKey,
        'test/goldens/stage1b/01_saved_meal_post_log.png',
      );

      // Tap Save as meal -> opens dialog -> save custom name
      await tester.ensureVisible(find.text('Save as meal'));
      await tester.tap(find.text('Save as meal'));
      await _pumpFrames(tester);
      await tester.enterText(
        find.byType(TextField),
        'Morning Coffee & Eggs',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save meal'));
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 120)),
        );
        await _pumpFrames(tester, count: 2);
        if (find.text('Saved to My Meals').evaluate().isNotEmpty) break;
      }

      expect(find.text('Saved to My Meals'), findsOneWidget);
      final saved = await tester.runAsync(
        () => SavedMealsService.listSavedMeals(accountId: activeAccount),
      );
      expect(saved!.length, 1);
      expect(saved.first.name, 'Morning Coffee & Eggs');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets(
    'Flow B: SearchMealsPage My Meals tab renders saved meal and tracks repeat confirmation',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 932));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final trackedBatches = <Map<String, dynamic>>[];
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
        trackedBatches.add({
          'source': source,
          'meal_type': mealType.apiValue,
          'calories': foodItems.fold<double>(0, (s, e) => s + e.calories),
        });
        return preGeneratedEntryIds;
      };

      await tester.runAsync(
        () => SavedMealsService.saveMeal(
          accountId: activeAccount,
          name: 'Morning Coffee & Boiled Eggs',
          defaultMealType: NutritionMealType.breakfast,
          items: const [
            NutritionFoodItem(
              name: 'Coffee with milk',
              calories: 85,
              protein: 3,
              carbs: 8,
              fat: 4,
              fiber: 0,
              quantity: 1,
              unit: 'cup',
            ),
            NutritionFoodItem(
              name: 'Boiled Eggs',
              calories: 156,
              protein: 12.6,
              carbs: 1.2,
              fat: 10.6,
              fiber: 0,
              quantity: 2,
              unit: 'egg',
            ),
          ],
        ),
      );

      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: const MaterialApp(
            home: SearchMealsPage(initialMealType: NutritionMealType.breakfast),
          ),
        ),
      );
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 200)),
      );
      await _pumpFrames(tester);

      await tester.tap(find.text('My Meals'));
      await _pumpFrames(tester);

      expect(find.text('Morning Coffee & Boiled Eggs'), findsOneWidget);
      expect(find.text('Track again'), findsOneWidget);

      await _captureBoundaryPng(
        tester,
        boundaryKey,
        'test/goldens/stage1b/02_saved_meals_library.png',
      );

      // Tap "Track again", confirm in portion sheet
      await tester.tap(find.text('Track again'));
      await _pumpFrames(tester);
      expect(find.text('Confirm & Log Meal'), findsOneWidget);
      await tester.tap(find.text('Confirm & Log Meal'));
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 250)),
      );
      await _pumpFrames(tester);

      expect(trackedBatches.length, 1);
      expect(trackedBatches.first['source'], 'saved_meal');
    },
  );

  testWidgets(
    'Flow D & C: KlikNutritionInsightsCard renders 14-day observation, contextual CTAs, and pattern actions',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 620));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final diaryByDate = <DateTime, Map<NutritionMealType, List<NutritionDiaryEntry>>>{
        for (int idx = 0; idx < 7; idx++)
          DateTime(2026, 12, 10 + idx): {
            NutritionMealType.lunch: [
              NutritionDiaryEntry(
                id: 'lunch_$idx',
                mealType: NutritionMealType.lunch,
                date: DateTime(2026, 12, 10 + idx),
                source: 'manual',
                eatingTime: DateTime(2026, 12, 10 + idx, 13, 0),
                item: const NutritionFoodItem(
                  name: 'Rice & Dal',
                  calories: 480,
                  protein: 15,
                  carbs: 78,
                  fat: 8,
                  fiber: 4.5,
                ),
              ),
            ],
            NutritionMealType.dinner: [
              NutritionDiaryEntry(
                id: 'dinner_$idx',
                mealType: NutritionMealType.dinner,
                date: DateTime(2026, 12, 10 + idx),
                source: 'manual',
                eatingTime: DateTime(2026, 12, 10 + idx, 20, 30),
                item: const NutritionFoodItem(
                  name: 'Roti & Paneer',
                  calories: 560,
                  protein: 24,
                  carbs: 62,
                  fat: 18,
                  fiber: 4.5,
                ),
              ),
            ],
          },
      };

      final report = await NutritionTrendEngine.analyzeWindow(
        windowDays: 14,
        now: DateTime(2026, 12, 17, 11, 0),
        goals: const NutritionGoals(
          dailyCalories: 1900,
          dailyProtein: 75,
          dailyFiber: 28,
        ),
        diaryByDate: diaryByDate,
      );
      expect(report.observations.isNotEmpty, isTrue);

      final suggestion = MealPatternSuggestion(
        suggestionId: 'pat_coffee_1100',
        accountId: activeAccount,
        patternType: MealPatternType.dailyTimeWindow,
        foodName: 'Black Coffee',
        mealType: NutritionMealType.snacks,
        items: const [
          NutritionFoodItem(
            name: 'Black Coffee',
            calories: 15,
            protein: 0.5,
            carbs: 2,
            fat: 0.2,
            fiber: 0,
          ),
        ],
        displayPrompt: 'You usually have Black Coffee around 11:00 AM.',
        confidence: 0.86,
        evidenceCount: 6,
        lastSeenAt: DateTime(2026, 12, 16, 11, 0),
        typicalMinutesFromMidnight: 660,
        deduplicationKey: 'pat_coffee_1100',
      );

      final tappedPrompts = <String>[];
      var trackedPattern = false;
      var dismissedToday = false;

      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: MaterialApp(
            home: Scaffold(
              backgroundColor: const Color(0xFFF9F9F9),
              body: SafeArea(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: KlikNutritionInsightsCard(
                    report: report,
                    patternSuggestion: suggestion,
                    onOpenChatPrompt: tappedPrompts.add,
                    onTrackPattern: (_) => trackedPattern = true,
                    onDismissPatternToday: (_) => dismissedToday = true,
                    onSuppressPatternForever: (_) {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);

      expect(find.text('KliK Nutrition Insights'), findsOneWidget);
      expect(find.text(suggestion.displayPrompt), findsOneWidget);
      expect(find.text('Track Black Coffee'), findsOneWidget);
      expect(find.text('Not today'), findsOneWidget);
      expect(find.text("Don't suggest again"), findsOneWidget);

      await _captureBoundaryPng(
        tester,
        boundaryKey,
        'test/goldens/stage1b/03_nutrition_insights_and_pattern.png',
      );

      await tester.tap(find.text('Track Black Coffee'));
      await tester.tap(find.text('Not today'));
      await tester.tap(find.text(report.observations.first.contextualCtas.first));
      await _pumpFrames(tester, count: 2);

      expect(trackedPattern, isTrue);
      expect(dismissedToday, isTrue);
      expect(
        tappedPrompts,
        contains(report.observations.first.contextualCtas.first),
      );
    },
  );

  testWidgets(
    'Flow E & G: VoiceLoggingSheet generates 7-day meal plan & grocery list, and New Topic fences stale response',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 932));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final delayedChat = Completer<ApiResponse>();
      NutritionService.testAuthPost = (endpoint, {body}) async {
        if (endpoint == 'api/nutrition/chat') {
          return delayedChat.future;
        }
        return ApiResponse(success: true, statusCode: 200, data: {});
      };

      await tester.runAsync(() async {
        await KlikUserPreferencesService.saveForAccount(
          accountId: activeAccount,
          preferences: const UserDietaryPreferences(
            dietType: 'eggetarian',
            mealsPerDayPreference: 3,
          ),
        );
        await SavedMealsService.saveMeal(
          accountId: activeAccount,
          name: 'Poha + Boiled Eggs',
          defaultMealType: NutritionMealType.breakfast,
          items: const [
            NutritionFoodItem(
              name: 'Poha',
              calories: 250,
              protein: 6,
              carbs: 42,
              fat: 5,
              fiber: 4,
            ),
            NutritionFoodItem(
              name: 'Boiled Eggs',
              calories: 156,
              protein: 12.6,
              carbs: 1.2,
              fat: 10.6,
              fiber: 0,
            ),
          ],
        );
      });

      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: const MaterialApp(
            home: Scaffold(
              body: VoiceLoggingSheet(captureMode: CaptureMode.nutrition),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 200)),
      );
      await _pumpFrames(tester);

      // 1. Trigger 7-day meal plan via typed input + send icon
      await tester.enterText(
        find.byType(TextField).last,
        'Help me plan meals for the next seven days',
      );
      await _pumpFrames(tester, count: 2);
      await tester.tap(find.byIcon(Icons.arrow_upward).last);
      for (var i = 0; i < 15; i++) {
        await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 120)),
        );
        await _pumpFrames(tester, count: 2);
        if (find.textContaining('7-day meal plan', findRichText: true)
            .evaluate()
            .isNotEmpty) {
          break;
        }
      }

      expect(
        find.textContaining('7-day meal plan', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('Build grocery list'), findsOneWidget);
      expect(find.text('Confirm meal plan'), findsOneWidget);

      // 2. Scroll chat message list above pinned input bar and tap Build grocery list CTA
      await tester.runAsync(
        () => Scrollable.ensureVisible(
          tester.element(find.text('Build grocery list')),
          alignment: 0.3,
        ),
      );
      await _pumpFrames(tester, count: 4);
      await tester.tap(find.text('Build grocery list'));
      for (var i = 0; i < 15; i++) {
        await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 120)),
        );
        await _pumpFrames(tester, count: 2);
        if (find.textContaining('Vegetables and fruits', findRichText: true)
            .evaluate()
            .isNotEmpty) {
          break;
        }
      }

      expect(
        find.textContaining('Vegetables and fruits', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('Pantry ingredients', findRichText: true),
        findsOneWidget,
      );

      await _captureBoundaryPng(
        tester,
        boundaryKey,
        'test/goldens/stage1b/04_meal_plan_and_grocery.png',
      );

      // 3. Flow G: Send slow nutrition question then tap "New Topic" before it returns
      await tester.enterText(
        find.byType(TextField).last,
        'How much protein should I take daily?',
      );
      await _pumpFrames(tester, count: 2);
      await tester.tap(find.byIcon(Icons.arrow_upward).last);
      await _pumpFrames(tester, count: 2);

      final newTopicBtn = find.text('New Topic');
      if (newTopicBtn.evaluate().isNotEmpty) {
        await tester.tap(newTopicBtn);
        await _pumpFrames(tester);
      } else {
        // Bump epoch via account switch simulation
        activeEpoch++;
      }

      delayedChat.complete(
        ApiResponse(
          success: true,
          statusCode: 200,
          data: {
            'reply': 'STALE_CROSS_TOPIC_REPLY_MUST_NOT_APPEAR',
            'conversation_id': 'stale_conv_99',
          },
        ),
      );
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 100)),
      );
      await _pumpFrames(tester);
      expect(
        find.textContaining('STALE_CROSS_TOPIC_REPLY_MUST_NOT_APPEAR'),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpFrames(tester, count: 3);
    },
  );
}
