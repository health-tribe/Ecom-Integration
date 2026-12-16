import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:health_tribe_app/core/database/app_database.dart';
import 'package:health_tribe_app/core/database/nutrition_local_store.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_day_check_in_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_hub_page.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/challenges_coordinator.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/story_editor_page.dart';
import 'helpers/challenge_test_fixtures.dart';
import 'helpers/seeded_challenges_repository.dart';

class _StubHealthProvider extends HealthProvider {
  int? stubSteps;
  Map<String, Map<String, dynamic>> stubVitals;

  _StubHealthProvider({
    this.stubSteps,
    this.stubVitals = const {},
  });

  @override
  int? get todaySteps => stubSteps;

  @override
  Map<String, dynamic>? getLatestVital(String metricType) =>
      stubVitals[metricType];

  @override
  Future<void> loadHealthData({bool forceReload = false}) async {}

  @override
  Future<void> fetchVitalsFast({bool forceReload = false}) async {}

  @override
  Future<bool> syncWithHealthHub({bool promptIfDisconnected = false}) async =>
      true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory dbTempDir;
  Database? testDb;

  Future<Database> openIsolatedTestDatabase(String dbFileName) async {
    final dbPath = path.join(dbTempDir.path, dbFileName);
    final db = await databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 4,
        onConfigure: AppDatabase.configure,
        onCreate: AppDatabase.create,
        onUpgrade: AppDatabase.upgrade,
      ),
    );
    AppDatabase.setDatabaseForTesting(db);
    return db;
  }

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    const codec = StandardMessageCodec();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async {
      final assetKey = utf8.decode(message!.buffer.asUint8List());
      if (assetKey == 'AssetManifest.bin') {
        return codec.encodeMessage({
          for (final style in [
            'Regular',
            'Medium',
            'SemiBold',
            'Bold',
            'ExtraBold',
            'BlackItalic',
            'Italic',
          ])
            'fonts/DMSans-$style.ttf': [
              {'asset': 'fonts/DMSans-$style.ttf'}
            ],
        });
      }
      if (assetKey.endsWith('.ttf')) return ByteData(0);
      final localFile = File(assetKey);
      if (localFile.existsSync()) {
        final bytes = await localFile.readAsBytes();
        return ByteData.sublistView(bytes);
      }
      return null;
    });
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('challenge_hub_test_hive');
    dbTempDir = await Directory.systemTemp.createTemp('challenge_hub_test_sql');
    Hive.init(tempDir.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => tempDir.path,
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    testDb = await openIsolatedTestDatabase(
      'challenge_hub_${DateTime.now().microsecondsSinceEpoch}.db',
    );
  });

  tearDown(() async {
    AppDatabase.setDatabaseForTesting(null);
    await testDb?.close();
    testDb = null;
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', null);
    GoogleFonts.config.allowRuntimeFetching = true;
    AppDatabase.setDatabaseForTesting(null);
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
    if (dbTempDir.existsSync()) {
      await dbTempDir.delete(recursive: true);
    }
  });

  const stepChallenge = DiscoverChallenge(
    id: 'challenge_walking_10k',
    title: '10,000 Steps Daily Challenge',
    description:
        'Walk 10k steps daily for active endurance and cardiovascular health',
    category: 'Challenge',
    tags: ['Challenge', 'Steps', 'Walking'],
    participantCount: 2400,
    points: 150,
    duration: '14 Days',
    isJoined: true,
    progress: 0.0,
  );

  const unjoinedChallenge = DiscoverChallenge(
    id: 'challenge_unjoined_running',
    title: '7 Days Running',
    description: 'Run daily for cardiovascular stamina',
    category: 'Challenge',
    tags: ['Challenge', 'Running'],
    participantCount: 1500,
    points: 150,
    duration: '7 Days',
    isJoined: false,
    progress: 0.0,
  );

  const mealChallenge = DiscoverChallenge(
    id: 'challenge_snap_meal',
    title: 'Snap your Meal',
    description: 'Daily snaps. Healthier swaps.',
    category: 'Nutrition',
    tags: ['Challenge', 'Nutrition', 'KLIK'],
    participantCount: 20,
    assetPath: 'assets/images/klik_discover.svg',
    points: 250,
    duration: '30 Days',
    isJoined: true,
    progress: 0.0,
  );

  const stairChallenge = DiscoverChallenge(
    id: 'challenge_stair_master',
    title: 'Stair Master',
    description: 'Add 500 steps over your normal daily average',
    category: 'Challenge',
    tags: ['Challenge', 'Stairs', 'Cardio', 'For you'],
    participantCount: 423,
    assetPath: 'assets/images/stairs_challenge.svg',
    isSvg: true,
    points: 180,
    duration: '7 Days',
    isJoined: true,
    progress: 0.29,
  );

  Widget createSubject(
    DiscoverChallenge challenge, {
    _StubHealthProvider? stubHealth,
    SeededChallengesRepository? repository,
    ChallengesCoordinator? coordinator,
  }) {
    final repo = repository ?? SeededChallengesRepository();
    return ProviderScope(
      overrides: [
        healthProvider.overrideWith(
          (ref) => stubHealth ?? _StubHealthProvider(),
        ),
        challengesRepositoryProvider.overrideWithValue(repo),
        if (coordinator != null)
          challengesCoordinatorProvider.overrideWith((ref) => coordinator),
        discoverChallengesProvider.overrideWith(
          (ref) => SeededDiscoverChallengesNotifier([
            stepChallenge,
            unjoinedChallenge,
            mealChallenge,
            stairChallenge,
          ]),
        ),
      ],
      child: MaterialApp(
        home: ChallengeHubPage(challenge: challenge),
      ),
    );
  }

  group('ChallengeHubPage Dynamic Journey & Day Tap Verification', () {
    testWidgets(
      '10,000 Steps Daily Challenge renders current unified UI and opens check-in sheet on Day 1 tap',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 950));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          createSubject(
            stepChallenge,
            stubHealth: _StubHealthProvider(stubSteps: 8000),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('10,000 Steps Daily Challenge'), findsOneWidget);
        expect(
          find.text(
            'Walk 10k steps daily for active endurance and cardiovascular health',
          ),
          findsOneWidget,
        );
        expect(find.text('2.4K Joined'), findsOneWidget);
        expect(find.text('Joined'), findsOneWidget);
        expect(find.text('Snap your progress'), findsOneWidget);
        expect(find.text('14 days'), findsOneWidget);
        expect(find.text('Hold'), findsNothing);

        expect(find.text('Day 1'), findsOneWidget);

        await tester.tap(find.text('Day 1'), warnIfMissed: false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.byType(ChallengeDayCheckInSheet), findsOneWidget);
        expect(find.text('30%'), findsOneWidget);
        expect(find.text('You are top 30% of the walkers'), findsOneWidget);
        expect(find.text('Snap and Share'), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const Key('snap_and_share_button')),
        );
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(find.byKey(const Key('snap_and_share_button')));
        await tester.pump();
        for (int i = 0; i < 20; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
          if (find.byType(StoryEditorPage).evaluate().isNotEmpty) break;
        }
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.byType(StoryEditorPage), findsOneWidget);
      },
    );

    testWidgets(
      'Tapping on day when NOT joined blocks access and prompts to Join Challenge First',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 950));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(createSubject(unjoinedChallenge));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        await tester.tap(find.text('Day 1'), warnIfMissed: false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Join Challenge First'), findsOneWidget);
        expect(find.text('Join Challenge Now'), findsOneWidget);
      },
    );

    testWidgets(
      'Snap your Meal challenge initializes NutritionLocalStore with SQLite FFI and renders meal hub UI',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 950));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final now = DateTime.now();
        await tester.runAsync(() async {
          await NutritionLocalStore.addDiaryEntry(
            date: now,
            mealType: NutritionMealType.breakfast,
            foodItem: const NutritionFoodItem(
              name: 'Oats Bowl',
              calories: 320,
              protein: 14,
              carbs: 48,
              fat: 8,
              fiber: 5,
            ),
            source: 'ai_scan',
          );
        });

        await tester.pumpWidget(createSubject(mealChallenge));
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 100));

        // Current unified meal challenge copy
        expect(find.text('KLIK your meals'), findsOneWidget);
        expect(find.text('Let your habits earn you rewards !'), findsOneWidget);
        expect(find.text('20 Joined'), findsOneWidget);
        expect(find.text('Joined'), findsOneWidget);
        expect(find.text('Snap your progress'), findsOneWidget);
        expect(find.text('30 days'), findsOneWidget);
        expect(find.text('Day 1 (1/3)'), findsOneWidget);
      },
    );

    testWidgets(
      'Snap your Meal synchronizes Breakfast, Lunch, and Dinner from NutritionLocalStore to verify Day 1',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 950));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        late SeededChallengesRepository repo;
        late ChallengesCoordinator coordinator;
        await tester.runAsync(() async {
          repo = SeededChallengesRepository(initialAccountId: 'acct_meal_1');
          coordinator = ChallengesCoordinator(repository: repo);
          await coordinator.ensureInitialized();
          await coordinator.setAuthState(
            isAuthenticated: true,
            accountId: 'acct_meal_1',
          );
          await coordinator.enrollInChallenge(challengeId: 'challenge_snap_meal');
          final today = DateTime.now();
          for (final meal in [
            NutritionMealType.breakfast,
            NutritionMealType.lunch,
            NutritionMealType.dinner,
          ]) {
            await NutritionLocalStore.addDiaryEntry(
              date: today,
              mealType: meal,
              foodItem: NutritionFoodItem(
                name: 'Healthy ${meal.name}',
                calories: 450,
                protein: 25,
                carbs: 45,
                fat: 14,
                fiber: 5,
              ),
              source: 'ai_scan',
            );
          }
        });

        await tester.pumpWidget(
          createSubject(mealChallenge, repository: repo, coordinator: coordinator),
        );
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
        await tester.pump(const Duration(milliseconds: 100));

        // After 3 required meals are logged, Day 1 advances and Day 2 becomes current
        expect(find.text('Day 2'), findsOneWidget);
        expect(find.byIcon(Icons.verified), findsOneWidget);
      },
    );

    test('NutritionLocalStore SQLite cleanup and account isolation work deterministically', () async {
      final today = DateTime.now();
      await NutritionLocalStore.saveCompleteMeal(
        date: today,
        mealType: NutritionMealType.breakfast,
        foodItems: const [
          NutritionFoodItem(
            name: 'Idli Sambar',
            calories: 280,
            protein: 10,
            carbs: 45,
            fat: 5,
            fiber: 4,
          ),
        ],
        entryIds: const ['entry_a_1'],
        source: 'ai_scan',
        saveGroupId: 'grp_a_1',
        accountId: 'account_alpha',
        challengeId: 'challenge_snap_meal',
        enrollmentId: 'enroll_a',
      );
      await NutritionLocalStore.saveCompleteMeal(
        date: today,
        mealType: NutritionMealType.lunch,
        foodItems: const [
          NutritionFoodItem(
            name: 'Dal Rice',
            calories: 520,
            protein: 18,
            carbs: 75,
            fat: 12,
            fiber: 7,
          ),
        ],
        entryIds: const ['entry_b_1'],
        source: 'ai_scan',
        saveGroupId: 'grp_b_1',
        accountId: 'account_beta',
        challengeId: 'challenge_snap_meal',
        enrollmentId: 'enroll_b',
      );

      final alphaCompletions =
          await NutritionLocalStore.getChallengeMealCompletions(
        'account_alpha',
        challengeId: 'challenge_snap_meal',
      );
      final betaCompletions =
          await NutritionLocalStore.getChallengeMealCompletions(
        'account_beta',
        challengeId: 'challenge_snap_meal',
      );
      expect(alphaCompletions.length, 1);
      expect(alphaCompletions.first['enrollment_id'], 'enroll_a');
      expect(betaCompletions.length, 1);
      expect(betaCompletions.first['enrollment_id'], 'enroll_b');

      await NutritionLocalStore.clearAll();
      final clearedDiary = await NutritionLocalStore.getDiary(today);
      expect(clearedDiary.values.every((list) => list.isEmpty), isTrue);
    });

    testWidgets(
      '7 Days Running challenge renders unified UI, 5-day progression row, and Hold button when unjoined',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 950));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(createSubject(unjoinedChallenge));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('Verified Progress'), findsNothing);
        expect(find.text("Today's Step Progress"), findsNothing);
        expect(find.text('Overview'), findsNothing);
        expect(find.text('Stories & Proof'), findsNothing);

        expect(find.text('7 Days Running'), findsOneWidget);
        expect(find.text('Run daily for cardiovascular stamina'), findsOneWidget);
        expect(find.text('1.5K Joined'), findsOneWidget);
        expect(find.text('Hold'), findsOneWidget);

        expect(find.text('Snap your progress'), findsOneWidget);
        expect(find.text('7 days'), findsOneWidget);

        expect(find.text('Day 1'), findsOneWidget);
        expect(find.text('Day 5'), findsOneWidget);
        expect(find.text('Day 7'), findsNothing);

        expect(find.byKey(const Key('journey_dropdown_arrow')), findsOneWidget);

        await tester.tap(find.byKey(const Key('journey_dropdown_arrow')));
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.text('Day 7'), findsOneWidget);
      },
    );

    testWidgets(
      'Stair Master challenge renders unified UI and opens check-in sheet on Day 3 tap',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 950));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          createSubject(
            stairChallenge,
            stubHealth: _StubHealthProvider(
              stubSteps: 1600,
              stubVitals: {
                'flights_climbed': {'value': '12'},
                'active_calories': {'value': '423'},
              },
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byKey(const Key('meal_back_button')), findsOneWidget);
        expect(find.text('Stair Master'), findsOneWidget);
        expect(
          find.text('Add 500 steps over your normal daily average'),
          findsOneWidget,
        );
        expect(find.text('423 Joined'), findsOneWidget);
        expect(find.text('Joined'), findsOneWidget);
        expect(find.text('Snap your progress'), findsOneWidget);
        expect(find.text('7 days'), findsOneWidget);

        expect(find.text('Day 3'), findsOneWidget);
        expect(find.text('Day 4'), findsOneWidget);
        expect(find.text('Day 5'), findsOneWidget);

        await tester.tap(find.byKey(const Key('stair_challenge_day_3')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.byType(ChallengeDayCheckInSheet), findsOneWidget);
        expect(find.text('5%'), findsOneWidget);
        expect(find.text('You are top 5% of the climbers'), findsOneWidget);
        expect(find.text('12'), findsOneWidget);
        expect(find.text('/12 floors climbed'), findsOneWidget);
        expect(find.text('423'), findsOneWidget);
        expect(find.text('extra calories burned'), findsOneWidget);
        expect(find.text('Snap and Share'), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const Key('snap_and_share_button')),
        );
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(find.byKey(const Key('snap_and_share_button')));
        await tester.pump();
        for (int i = 0; i < 20; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
          if (find.byType(StoryEditorPage).evaluate().isNotEmpty) break;
        }
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.byType(StoryEditorPage), findsOneWidget);
      },
    );

    testWidgets(
      'Stair Master progress popup renders user identity badge with LIVE real-time sync status',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 950));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(createSubject(stairChallenge));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        await tester.tap(find.byKey(const Key('stair_challenge_day_3')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('LIVE'), findsOneWidget);
        expect(find.text('Day 3 • Real-time Sync'), findsOneWidget);
      },
    );
  });
}
