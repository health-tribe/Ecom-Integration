import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:health_tribe_app/features/rewards/models/tribe_rewards_model.dart';
import 'package:health_tribe_app/features/series/widgets/series_program_card.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_history_summary_page.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';
import 'helpers/challenge_test_fixtures.dart';
import 'helpers/seeded_challenges_repository.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_video_mock_service.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/ongoing_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_video_selection_page.dart';
import 'package:health_tribe_app/features/profile/post_detail_page.dart';
import 'package:health_tribe_app/features/profile/tabs/profile_challenges_tab.dart';
import 'package:health_tribe_app/features/profile/tabs/profile_victory_tab.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('hive_profile_rewards_test_');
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

  Widget buildTestApp(Widget child, {Size surfaceSize = const Size(400, 800)}) {
    return ProviderScope(
      overrides: [
        challengesRepositoryProvider.overrideWithValue(
          SeededChallengesRepository(),
        ),
        discoverChallengesProvider.overrideWith(
          (ref) => SeededDiscoverChallengesNotifier(const []),
        ),
      ],
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: surfaceSize),
          child: Scaffold(body: child),
        ),
      ),
    );
  }

  const legacySevenDays = [
    DailyChallengeDay(
      dayNumber: 1,
      isCompleted: true,
      isPosted: true,
      publishedPostId: 'post-day-1',
      publishedThumbnailSource: 'assets/images/health-tribe-logo.png',
      isInteractionEligible: true,
    ),
    DailyChallengeDay(
      dayNumber: 2,
      isCompleted: true,
      isPosted: false,
      isInteractionEligible: true,
    ),
    DailyChallengeDay(
      dayNumber: 3,
      isCompleted: false,
      isPosted: false,
      isInteractionEligible: true,
    ),
    DailyChallengeDay(dayNumber: 4, isCompleted: false, isPosted: false),
    DailyChallengeDay(dayNumber: 5, isCompleted: false, isPosted: false),
    DailyChallengeDay(dayNumber: 6, isCompleted: false, isPosted: false),
    DailyChallengeDay(dayNumber: 7, isCompleted: false, isPosted: false),
  ];

  group('Profile Challenges Tab Tests', () {
    testWidgets('1. Profile Challenges tab renders selector, Running card, and 7 days duration pill',
        (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const ProfileChallengesTab(
            showSectionSelector: true,
            challengeTitle: 'Running',
            initialDays: legacySevenDays,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('profile_tab_selector_challenges')), findsOneWidget);
      expect(find.byKey(const Key('profile_tab_selector_series')), findsOneWidget);
      expect(find.text('Running'), findsOneWidget);
      expect(find.text('7 days'), findsOneWidget);

      // Verify all 7 days rendered
      for (int i = 1; i <= 7; i++) {
        expect(find.byKey(Key('profile_challenge_day_$i')), findsOneWidget);
      }
    });

    testWidgets('2. Empty challenge history renders empty state correctly',
        (tester) async {
      await tester.pumpWidget(
        buildTestApp(const ProfileChallengesTab(isEmpty: true)),
      );
      await tester.pumpAndSettle();

      expect(find.text('No Challenges Yet'), findsOneWidget);
      expect(find.byKey(const Key('profile_explore_challenges_btn')), findsOneWidget);
      expect(find.text('Explore Challenges'), findsOneWidget);
    });

    testWidgets('3. Renders four independent states accurately', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const ProfileChallengesTab(
            challengeTitle: 'Running',
            initialDays: legacySevenDays,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // State A: Day 1 completedAndPosted has thumbnail and verified checkmark
      expect(find.byKey(const Key('profile_challenge_thumbnail_day_1')), findsOneWidget);
      expect(find.byKey(const Key('profile_challenge_verified_icon_1')), findsOneWidget);

      // State B: Day 2 completedNotPosted has verified checkmark, NO thumbnail
      expect(find.byKey(const Key('profile_challenge_verified_icon_2')), findsOneWidget);
      expect(find.byKey(const Key('profile_challenge_thumbnail_day_2')), findsNothing);

      // State C: Day 3 currentDay has 'Day 3' bold label and illustration
      expect(find.byKey(const Key('profile_challenge_day_label_3')), findsOneWidget);
      expect(find.text('Day 3'), findsOneWidget);

      // State D: Upcoming days have faint day labels and no verified icon
      expect(find.byKey(const Key('profile_challenge_day_label_4')), findsOneWidget);
      expect(find.text('Day 4'), findsOneWidget);
      expect(find.byKey(const Key('profile_challenge_verified_icon_4')), findsNothing);
    });

    testWidgets('4. Tapping Day 1 opens post details', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const ProfileChallengesTab(
            challengeTitle: 'Running',
            initialDays: legacySevenDays,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Day 1 (completedAndPosted)
      await tester.ensureVisible(find.byKey(const Key('profile_challenge_day_1')));
      await tester.tap(find.byKey(const Key('profile_challenge_day_1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Opens PostDetailPage
      expect(find.byType(PostDetailPage), findsOneWidget);
    });

    testWidgets('4b. Tapping Day 2 offers add-post action', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const ProfileChallengesTab(
            challengeTitle: 'Running',
            initialDays: legacySevenDays,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Day 2 (completedNotPosted)
      await tester.ensureVisible(find.byKey(const Key('profile_challenge_day_2')));
      await tester.tap(find.byKey(const Key('profile_challenge_day_2')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Navigates to ChallengeVideoSelectionPage to add post
      expect(find.byType(ChallengeVideoSelectionPage), findsOneWidget);
    });

    testWidgets('5. Selector switches between Challenges and Series sections',
        (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const ProfileChallengesTab(
            showSectionSelector: true,
            challengeTitle: 'Running',
            initialDays: legacySevenDays,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Series selector
      await tester.tap(find.byKey(const Key('profile_tab_selector_series')));
      await tester.pumpAndSettle();

      // Challenges Running card hidden
      expect(find.text('Running'), findsNothing);

      // Switch back to Challenges
      await tester.tap(find.byKey(const Key('profile_tab_selector_challenges')));
      await tester.pumpAndSettle();

      expect(find.text('Running'), findsOneWidget);
    });

    testWidgets('6. Historical failed challenge displays policy and missed day notice',
        (tester) async {
      final records = ChallengeMockService.getMockChallengeHistory();
      final failedRecord = records.firstWhere((r) => r.isFailed);

      await tester.pumpWidget(
        buildTestApp(
          ChallengeHistorySummaryPage(challenge: failedRecord),
          surfaceSize: const Size(400, 1200),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('MISSED'), findsOneWidget);
      expect(find.text('Daily Policy Missed on Day 4'), findsOneWidget);
      expect(find.textContaining('7,300 steps were logged'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byKey(const Key('history_explore_challenges_button')),
        400.0,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Explore Other Challenges'), findsOneWidget);
    });
  });

  group('Series UI Tests', () {
    testWidgets('7. Series displays not-started, in-progress, and completed states',
        (tester) async {
      final programs = ChallengeMockService.defaultMockSeriesPrograms;
      expect(programs.length, 3);

      final inProgressProg = programs[0];
      final notStartedProg = programs[1];
      final completedProg = programs[2];

      // Test In Progress Card
      await tester.pumpWidget(
        buildTestApp(SeriesProgramCard(program: inProgressProg)),
      );
      await tester.pumpAndSettle();
      expect(find.text('IN PROGRESS'), findsOneWidget);
      expect(find.text('Resume'), findsOneWidget);
      expect(find.textContaining('Current: Week 2 • Day 3'), findsOneWidget);
      expect(find.textContaining('stages'), findsWidgets);

      // Test Not Started Card
      await tester.pumpWidget(
        buildTestApp(SeriesProgramCard(program: notStartedProg)),
      );
      await tester.pumpAndSettle();
      expect(find.text('NOT STARTED'), findsOneWidget);
      expect(find.text('Start Now'), findsOneWidget);

      // Test Completed Card
      await tester.pumpWidget(
        buildTestApp(SeriesProgramCard(program: completedProg)),
      );
      await tester.pumpAndSettle();
      expect(find.text('COMPLETED'), findsOneWidget);
      expect(find.text('Review Stages'), findsOneWidget);
    });
  });

  group('Achievements & Victory Tab Tests', () {
    testWidgets('8. Achievements empty state renders correctly with explore button',
        (tester) async {
      await tester.pumpWidget(buildTestApp(const ProfileVictoryTab()));
      await tester.pumpAndSettle();

      expect(find.text('Achievements'), findsOneWidget);
      expect(
        find.text('All achievement will appear here ,people can see\nor you can hide in settings'),
        findsOneWidget,
      );
      expect(find.text('Explore'), findsOneWidget);
    });

    testWidgets('9. Non-owner renders mysterious empty state',
        (tester) async {
      await tester.pumpWidget(buildTestApp(const ProfileVictoryTab(isOwner: false)));
      await tester.pumpAndSettle();

      expect(find.text('Achievements'), findsNothing);
    });
  });

  group('Data Integrity & Navigation Decoupling Tests', () {
    testWidgets('12. Video submission does NOT alter challenge completion or rewards',
        (tester) async {
      final initialRewards = ChallengeMockService.getMockRewardsSummary();
      final initialHistory = ChallengeMockService.getMockChallengeHistory();

      // Submit mock story
      final draft = ChallengeVideoDraft(
        video: ChallengeVideoMockService.mockVideos.first,
        caption: 'Great 10k walk today!',
        isChallengeTagged: true,
        challengeId: 'flagship-30-day-10k-steps',
        challengeDay: 8,
      );
      ChallengeVideoMockService.submitMockStory(draft);

      final postRewards = ChallengeMockService.getMockRewardsSummary();
      final postHistory = ChallengeMockService.getMockChallengeHistory();

      // Balances and completed days must remain unchanged
      expect(postRewards.availableBalance, equals(initialRewards.availableBalance));
      expect(postHistory.first.completedDays, equals(initialHistory.first.completedDays));
      expect(postHistory.first.isCompleted, isFalse);
    });

    testWidgets('13. Unverified progress does not fail challenge', (tester) async {
      final unverifiedDays = ChallengeMockService.get30DayProgress(
        scenario: ChallengeProgressScenario.unverifiedDay,
      );
      final summary = ChallengeMockService.computeSummary(unverifiedDays);

      expect(summary.hasUnverifiedDays, isTrue);
      expect(summary.hasStrictFailure, isFalse);
    });

    testWidgets('14. Small-screen layout (360x640) avoids layout overflow',
        (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const ProfileChallengesTab(),
          surfaceSize: const Size(360, 640),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });
}
