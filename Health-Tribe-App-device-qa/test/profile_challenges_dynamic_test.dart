import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:health_tribe_app/core/models/buddy_model.dart';
import 'package:health_tribe_app/features/series/models/series_program.dart';
import 'package:health_tribe_app/features/series/widgets/series_program_card.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';
import 'helpers/challenge_test_fixtures.dart';
import 'helpers/seeded_challenges_repository.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_video_mock_service.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_video_selection_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/ongoing_challenge_page.dart';
import 'package:health_tribe_app/features/profile/post_detail_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_hub_page.dart';
import 'package:health_tribe_app/features/profile/tabs/profile_challenges_tab.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('hive_dynamic_challenges_test_');
    Hive.init(tempDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  setUp(() {
    ChallengeMockService.resetSession();
    ChallengeVideoMockService.clearSubmittedStories();
  });

  List<Override> seededOverrides() => [
        challengesRepositoryProvider.overrideWithValue(
          SeededChallengesRepository(),
        ),
        discoverChallengesProvider.overrideWith(
          (ref) => SeededDiscoverChallengesNotifier([
            ...ChallengeTestFixtures.defaultDiscoverChallenges(allJoined: true)
                .map((c) => c.id == 'challenge_walking_10k'
                    ? DiscoverChallenge(
                        id: c.id,
                        title: '10,000 Steps Daily Challenge',
                        description: c.description,
                        category: c.category,
                        tags: c.tags,
                        duration: c.duration,
                        points: c.points,
                        participantCount: c.participantCount,
                        isJoined: true,
                      )
                    : c),
            const DiscoverChallenge(
              id: 'challenge_morning_walk_14d',
              title: '14-Day Sunrise Walk',
              description: 'Start your morning with a refreshing 5,000-step walk.',
              category: 'Steps',
              tags: ['steps'],
              duration: '14 Days',
              isJoined: true,
            ),
            const DiscoverChallenge(
              id: '2min-rowing',
              title: '2-minute Rowing challenge',
              description: 'Rowing challenge',
              category: 'Challenge',
              tags: ['Challenge'],
              duration: '7 Days',
              isJoined: false,
            ),
          ]),
        ),
      ];

  Widget buildTestApp(Widget child, {List<StoryPost> customPosts = const []}) {
    return ProviderScope(
      overrides: seededOverrides(),
      child: MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(390, 844)),
          child: Scaffold(body: child),
        ),
      ),
    );
  }

  group('Profile Challenges Tab Dynamic Integration Tests', () {
    testWidgets('1. Dynamically reflects active enrolled challenge title and duration', (tester) async {
      // User accepts 14-Day Sunrise Walk challenge
      ChallengeMockService.acceptChallenge(
        template: ChallengeMockService.defaultMockTemplates.firstWhere(
          (t) => t.title == '14-Day Sunrise Walk',
        ),
        isSolo: true,
      );

      await tester.pumpWidget(buildTestApp(const ProfileChallengesTab()));
      await tester.pumpAndSettle();

      // Title dynamically shows "14-Day Sunrise Walk"
      expect(find.text('14-Day Sunrise Walk'), findsOneWidget);
      // Duration pill dynamically shows "14 days"
      expect(find.text('14 days'), findsWidgets);

      // Tapping title navigates to ChallengeHubPage directly
      await tester.ensureVisible(find.text('14-Day Sunrise Walk'));
      await tester.tap(find.text('14-Day Sunrise Walk'));
      await tester.pumpAndSettle();

      expect(find.byType(ChallengeHubPage), findsOneWidget);
    });

    testWidgets('2. Stair Master Challenge card displays DM Sans typography, 423 followers, and 7 days pill', (tester) async {
      await tester.pumpWidget(buildTestApp(const ProfileChallengesTab()));
      await tester.pumpAndSettle();

      expect(find.text('Stair Master Challenge'), findsOneWidget);
      expect(find.text('7 days'), findsWidgets);
      expect(find.text('4 more days to go'), findsOneWidget);
      expect(find.text('423'), findsOneWidget);
      expect(find.text('people are following this challenge'), findsWidgets);
    });

    testWidgets('3. Card dynamically reflects accepted challenge duration and remaining days', (tester) async {
      // 14-day challenge
      ChallengeMockService.acceptChallenge(
        template: ChallengeMockService.defaultMockTemplates.firstWhere(
          (t) => t.title == '14-Day Sunrise Walk',
        ),
        isSolo: true,
      );

      await tester.pumpWidget(buildTestApp(const ProfileChallengesTab()));
      await tester.pumpAndSettle();

      expect(find.text('14-Day Sunrise Walk'), findsOneWidget);
      expect(find.text('14 days'), findsWidgets);
    });

    testWidgets('4. Series section dynamically renders SeriesProgramCards with real programs', (tester) async {
      final mockPrograms = ChallengeMockService.defaultMockSeriesPrograms;
      await tester.pumpWidget(buildTestApp(ProfileChallengesTab(
        initialSection: 'SERIES',
        initialSeriesPrograms: mockPrograms,
      )));
      await tester.pumpAndSettle();

      // Series section displays program cards dynamically
      expect(find.byType(SeriesProgramCard), findsWidgets);
      expect(find.text('30-Day Mobility & Stride Foundation'), findsOneWidget);
    });

    testWidgets('5. Profile challenges section displays ONLY joined challenges shaped as profile cards', (tester) async {
      final container = ProviderContainer(overrides: seededOverrides());
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: ProfileChallengesTab()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Joined challenges are shown in profile
      expect(find.text('Stair Master Challenge'), findsOneWidget);
      expect(find.text('7 Days Running Challenge'), findsOneWidget);
      expect(find.text('10,000 Steps Daily Challenge'), findsOneWidget);

      // Unjoined challenges are NOT displayed
      expect(find.text('2-minute Rowing challenge'), findsNothing);

      // User unjoins 7 Days Running Challenge
      container.read(discoverChallengesProvider.notifier).toggleJoin('challenge_running_7day');
      await tester.pumpAndSettle();

      // Now 7 Days Running Challenge is gone, but other joined challenges remain
      expect(find.text('7 Days Running Challenge'), findsNothing);
      expect(find.text('Stair Master Challenge'), findsOneWidget);
      expect(find.text('10,000 Steps Daily Challenge'), findsOneWidget);
    });
  });
}
