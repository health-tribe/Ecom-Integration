import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/features/rewards/models/tribe_rewards_model.dart';
import 'package:health_tribe_app/features/rewards/providers/tribe_rewards_provider.dart';
import 'package:health_tribe_app/features/rewards/screens/tribe_rewards_screen.dart';
import 'package:health_tribe_app/features/rewards/services/tribe_rewards_service.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_hub_page.dart';
import 'helpers/challenge_test_fixtures.dart';
import 'helpers/seeded_challenges_repository.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/discover_challenge_card.dart';

class _TestTribeRewardsNotifier extends TribeRewardsNotifier {
  _TestTribeRewardsNotifier({
    super.initialSummary,
    super.isLoading,
  }) : super(autoLoad: false);

  @override
  Future<void> loadSummary({bool forceRefresh = false}) async {
    // No-op in widget test
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('hive_rewards_mapping_test_');
    Hive.init(tempDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  setUp(() {
    TribeRewardsService.clearCacheForTesting();
  });

  Widget buildSubject({
    required Widget child,
    List<Override> overrides = const [],
  }) {
    return ProviderScope(
      overrides: [
        challengesRepositoryProvider.overrideWithValue(SeededChallengesRepository()),
        discoverChallengesProvider.overrideWith(
          (ref) => SeededDiscoverChallengesNotifier(
            ChallengeTestFixtures.defaultDiscoverChallenges(),
          ),
        ),
        tribeRewardsProvider.overrideWith(
          (ref) => _TestTribeRewardsNotifier(
            initialSummary: const TribePointsSummary(
              availableBalance: 400,
              lifetimePoints: 400,
              currentLevel: TribeLevel.consistent,
              activeStreakDays: 3,
            ),
            isLoading: false,
          ),
        ),
        ...overrides,
      ],
      child: MaterialApp(
        home: Scaffold(
          body: child,
        ),
      ),
    );
  }

  group('TribeRewardsScreen Canonical Challenges Mapping Tests', () {
    testWidgets('1. Rewards section renders the exact canonical challenges as DiscoverChallengeCard', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 950));

      await tester.pumpWidget(
        buildSubject(
          child: const TribeRewardsScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Ensure "Daily Challenges" section header is present
      expect(find.text('Daily Challenges'), findsOneWidget);

      // Verify canonical challenges rendered as DiscoverChallengeCard
      expect(find.byType(DiscoverChallengeCard), findsWidgets);
      expect(find.text('Snap Meal (KLIK)'), findsOneWidget);
      expect(find.text('10k Steps'), findsOneWidget);

      // Verify absence of removed challenges
      expect(find.text('1 min plank hold'), findsNothing);
      expect(find.text('Stairs Starter'), findsNothing);
      expect(find.text('Core Starter'), findsNothing);

      // Verify Daily Deals was removed from store section
      expect(find.text('Daily Deals'), findsNothing);
    });

    testWidgets('2. Challenge completed in Coordinator shows as Done in Rewards', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 950));

      final container = ProviderContainer(
        overrides: [
          challengesRepositoryProvider.overrideWithValue(SeededChallengesRepository()),
          discoverChallengesProvider.overrideWith(
            (ref) => SeededDiscoverChallengesNotifier(
              ChallengeTestFixtures.defaultDiscoverChallenges(),
            ),
          ),
          tribeRewardsProvider.overrideWith(
            (ref) => _TestTribeRewardsNotifier(
              initialSummary: const TribePointsSummary(
                availableBalance: 400,
                lifetimePoints: 400,
                currentLevel: TribeLevel.consistent,
                activeStreakDays: 3,
              ),
              isLoading: false,
            ),
          ),
        ],
      );

      // Enroll in challenge_snap_meal and complete day 1
      final coordinator = container.read(challengesCoordinatorProvider);
      await coordinator.ensureInitialized();
      await coordinator.enrollInChallenge(challengeId: 'challenge_snap_meal');
      await coordinator.submitChallengeEvidence(
        challengeId: 'challenge_snap_meal',
        dayNumber: 1,
        mediaUrl: 'https://images.unsplash.com/photo-1546069901-ba9599a7e63c',
        initialStatus: EvidenceReviewStatus.approved,
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: TribeRewardsScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // For challenge_snap_meal, the button should now display 'Done ✓'
      expect(find.text('Done ✓'), findsOneWidget);
    });

    testWidgets('3. Tapping on a challenge card navigates to ChallengeHubPage', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 950));

      await tester.pumpWidget(
        buildSubject(
          child: const TribeRewardsScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Tap on the '10k Steps' card body
      final stepsCard = find.text('10k Steps');
      expect(stepsCard, findsOneWidget);
      await tester.ensureVisible(stepsCard);
      await tester.tap(stepsCard, warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Should have navigated to ChallengeHubPage
      expect(find.byType(ChallengeHubPage), findsOneWidget);
    });
  });
}
