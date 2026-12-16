import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_task_config.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_day_check_in_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_hub_page.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/challenges_repository.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/story_editor_page.dart';
import 'package:health_tribe_app/features/stories/providers/story_provider.dart';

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

NutritionDiaryEntry _entry(NutritionMealType mealType, String name) {
  return NutritionDiaryEntry(
    id: 'entry_${mealType.apiValue}_$name',
    mealType: mealType,
    date: DateTime(2026, 11, 26),
    item: NutritionFoodItem(
      name: name,
      calories: 350,
      protein: 15,
      carbs: 40,
      fat: 10,
      fiber: 5,
    ),
    source: 'ai_scan',
    eatingTime: DateTime(2026, 11, 26, 9, 30),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('ht_checkin_test_');
    Hive.init(tempDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  const mealChallenge = DiscoverChallenge(
    id: 'challenge_snap_meal',
    title: 'Snap your Meal',
    description: 'Daily snaps. Healthier swaps.',
    category: 'Nutrition',
    tags: ['KLIK', 'Nutrition'],
    participantCount: 20,
    duration: '30 Days',
    isJoined: true,
  );

  const stepsChallenge = DiscoverChallenge(
    id: 'challenge_walking_10k',
    title: '10,000 Steps Daily Challenge',
    description: 'Walk 10k steps daily',
    category: 'Challenge',
    tags: ['Steps', 'Walking'],
    participantCount: 500,
    duration: '14 Days',
    isJoined: true,
  );

  const customChallenge = DiscoverChallenge(
    id: 'challenge_custom_mindfulness',
    title: 'Morning Breathwork',
    description: 'Practice 5 minutes of calm breathing each morning.',
    category: 'Wellness',
    tags: ['Wellness'],
    participantCount: 80,
    duration: '7 Days',
    isJoined: true,
  );

  group('ChallengeTaskConfig dynamic resolution & 3-meal rules', () {
    test('resolves KLIK Your Meal to Breakfast, Lunch, Dinner with custom SVGs and camera-only mode', () {
      final config = ChallengeTaskConfig.fromChallenge(mealChallenge);
      expect(config.kind, ChallengeTaskKind.multiSlotChecklist);
      expect(config.allowVoiceAndSearchFallback, isFalse);
      expect(config.slots.map((s) => s.title).toList(), [
        'Breakfast',
        'Lunch',
        'Dinner',
      ]);
      expect(config.slots.map((s) => s.svgAsset).toList(), [
        'assets/images/breakfast.svg',
        'assets/images/Lunch.svg',
        'assets/images/dinner.svg',
      ]);
      expect(
        config.slots.any((s) => s.mealType == NutritionMealType.snacks),
        isFalse,
      );
    });

    test('resolves biometric and custom proof challenges dynamically', () {
      final stepsCfg = ChallengeTaskConfig.fromChallenge(stepsChallenge);
      expect(stepsCfg.kind, ChallengeTaskKind.biometricSync);
      expect(stepsCfg.biometricMetric, ChallengeBiometricMetric.steps);
      expect(stepsCfg.dailyTargetValue, 10000);
      expect(stepsCfg.dailyTargetUnit, 'steps');

      final customCfg = ChallengeTaskConfig.fromChallenge(customChallenge);
      expect(customCfg.kind, ChallengeTaskKind.proofAction);
      expect(customCfg.headerTitle, 'Morning Breathwork');
    });

    test('day completion requires all 3 meals and ignores Snacks', () {
      final diary = emptyNutritionMealMap();
      diary[NutritionMealType.snacks] = [_entry(NutritionMealType.snacks, 'Almonds')];
      expect(ChallengeTaskConfig.countCompletedMealSlots(diary), 0);
      expect(ChallengeTaskConfig.areAllRequiredMealSlotsLogged(diary), isFalse);

      diary[NutritionMealType.breakfast] = [_entry(NutritionMealType.breakfast, 'Oats')];
      diary[NutritionMealType.lunch] = [_entry(NutritionMealType.lunch, 'Dal Rice')];
      expect(ChallengeTaskConfig.countCompletedMealSlots(diary), 2);
      expect(ChallengeTaskConfig.areAllRequiredMealSlotsLogged(diary), isFalse);

      diary[NutritionMealType.dinner] = [_entry(NutritionMealType.dinner, 'Paneer Bowl')];
      expect(ChallengeTaskConfig.countCompletedMealSlots(diary), 3);
      expect(ChallengeTaskConfig.areAllRequiredMealSlotsLogged(diary), isTrue);
    });
  });

  group('ChallengeDayCheckInSheet UI & behavior', () {
    testWidgets('shows clean Breakfast, Lunch, Dinner tiles without Speak/Search chips and verifies at 3/3', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final diaryState = emptyNutritionMealMap();
      diaryState[NutritionMealType.breakfast] = [
        _entry(NutritionMealType.breakfast, 'Masala Oats'),
      ];

      bool dayVerifiedCalled = false;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            healthProvider.overrideWith((ref) => _StubHealthProvider()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: ChallengeDayCheckInSheet(
                challenge: mealChallenge,
                dayNumber: 1,
                totalDays: 30,
                initialDiary: Map.from(diaryState),
                diaryLoader: (_) async => Map.from(diaryState),
                onLaunchMealCamera: (mealType) async {
                  diaryState[mealType] = [_entry(mealType, 'Logged ${mealType.label}')];
                },
                onDayVerified: (_) => dayVerifiedCalled = true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Shows Breakfast, Lunch, Dinner — no Snacks, no Speak/Search chips
      expect(find.text('Breakfast'), findsOneWidget);
      expect(find.text('Lunch'), findsOneWidget);
      expect(find.text('Dinner'), findsOneWidget);
      expect(find.text('Snacks'), findsNothing);
      expect(find.text('Speak meal'), findsNothing);
      expect(find.text('Search food'), findsNothing);
      expect(find.text('1/3 Meals'), findsOneWidget);
      expect(dayVerifiedCalled, isFalse);

      // Log Lunch via Snap button
      await tester.tap(find.byKey(const Key('log_lunch_camera_button')));
      await tester.pumpAndSettle();
      expect(find.text('2/3 Meals'), findsOneWidget);
      expect(dayVerifiedCalled, isFalse);

      // Log Dinner via Snap button -> completes Day 1!
      await tester.tap(find.byKey(const Key('log_dinner_camera_button')));
      await tester.pumpAndSettle();
      expect(find.text('3/3 Meals'), findsOneWidget);
      expect(dayVerifiedCalled, isTrue);
      expect(find.byKey(const Key('check_in_done_button')), findsOneWidget);
    });

    testWidgets('non-meal challenges render Figma biometric UI without meal cards', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            healthProvider.overrideWith((ref) => _StubHealthProvider()),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: ChallengeDayCheckInSheet(
                challenge: stepsChallenge,
                dayNumber: 2,
                totalDays: 14,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Day 2 • Real-time Sync'), findsOneWidget);
      expect(find.text('LIVE'), findsOneWidget);
      expect(find.text('/10,000 steps walked today'), findsOneWidget);
      expect(find.text('extra calories burned'), findsOneWidget);
      expect(find.byKey(const Key('snap_and_share_button')), findsOneWidget);
      expect(find.text('Breakfast'), findsNothing);
      expect(find.text('Lunch'), findsNothing);
      expect(find.text('Dinner'), findsNothing);
    });

    testWidgets('tapping Snap and Share on Steps sheet captures the card itself and opens StoryEditorPage to post', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final tempCard = File('${tempDir.path}/steps_card.png');
      tempCard.writeAsBytesSync(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
        ),
      );

      GlobalKey? capturedBoundaryKey;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            healthProvider.overrideWith((ref) => _StubHealthProvider()),
            challengesRepositoryProvider.overrideWithValue(LocalChallengesRepository()),
            storyProvider.overrideWith((ref) => StoryProvider()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () {
                    showModalBottomSheet<bool>(
                      context: ctx,
                      isScrollControlled: true,
                      backgroundColor: Colors.transparent,
                      builder: (_) => ChallengeDayCheckInSheet(
                        challenge: stepsChallenge,
                        dayNumber: 2,
                        totalDays: 14,
                        onCaptureShareCard: (boundaryKey) async {
                          capturedBoundaryKey = boundaryKey;
                          return tempCard;
                        },
                      ),
                    );
                  },
                  child: const Text('Open Steps Sheet'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Steps Sheet'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('snap_and_share_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('snap_and_share_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(capturedBoundaryKey?.currentContext, isNotNull);
      expect(find.byType(StoryEditorPage), findsOneWidget);
    });

    testWidgets('tapping + on KLIK Your Meal slides up ChallengeDayCheckInSheet and closing without logging does not verify Day 1', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            healthProvider.overrideWith((ref) => _StubHealthProvider()),
            challengesRepositoryProvider.overrideWithValue(LocalChallengesRepository()),
            discoverChallengesProvider.overrideWith(
              (ref) => _StubDiscoverNotifier(
                const DiscoverChallengesState(allChallenges: [mealChallenge]),
              ),
            ),
          ],
          child: const MaterialApp(
            home: ChallengeHubPage(challenge: mealChallenge),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Tap Day 1 '+' cell
      await tester.tap(find.byKey(const Key('stair_challenge_day_1')));
      await tester.pumpAndSettle();

      // Opens clean bottom sheet with Breakfast, Lunch, Dinner
      expect(find.byType(ChallengeDayCheckInSheet), findsOneWidget);
      expect(find.text('Breakfast'), findsOneWidget);
      expect(find.text('Lunch'), findsOneWidget);
      expect(find.text('Dinner'), findsOneWidget);

      // Close sheet without logging any meals
      await tester.tap(find.byKey(const Key('check_in_back_button')));
      await tester.pumpAndSettle();

      // Returned to ChallengeHubPage and Day 1 is still unverified
      expect(find.byType(ChallengeDayCheckInSheet), findsNothing);
      expect(find.byType(ChallengeHubPage), findsOneWidget);
      expect(find.text('Day 1'), findsOneWidget);
    });
  });
}
