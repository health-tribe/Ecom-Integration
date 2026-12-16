import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';
import 'helpers/challenge_test_fixtures.dart';
import 'helpers/seeded_challenges_repository.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_day_check_in_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_video_selection_page.dart';
import 'package:health_tribe_app/features/profile/post_detail_page.dart';
import 'package:health_tribe_app/features/profile/tabs/profile_challenges_tab.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('hive_challenges_match_test_');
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
  });

  Widget buildTestApp(Widget child, {List<StoryPost> customPosts = const []}) {
    return ProviderScope(
      overrides: [
        challengesRepositoryProvider.overrideWithValue(
          SeededChallengesRepository(),
        ),
        discoverChallengesProvider.overrideWith(
          (ref) => SeededDiscoverChallengesNotifier(
            ChallengeTestFixtures.defaultDiscoverChallenges(allJoined: true),
          ),
        ),
      ],
      child: MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(390, 844)),
          child: Scaffold(body: child),
        ),
      ),
    );
  }

  group('Profile Challenges UI - Designer Screenshot Verification', () {
    testWidgets('1. Structure matches screenshot: selector, Stair Master Challenge title, 7 days pill, 423 followers',
        (tester) async {
      await tester.pumpWidget(buildTestApp(const ProfileChallengesTab()));
      await tester.pumpAndSettle();

      // Two-section selector is removed by default
      expect(find.byKey(const Key('profile_tab_selector_challenges')), findsNothing);
      expect(find.byKey(const Key('profile_tab_selector_series')), findsNothing);

      // Challenge card header & details
      expect(find.text('Stair Master Challenge'), findsOneWidget);
      expect(find.byKey(const Key('profile_challenge_duration_pill')), findsWidgets);
      expect(find.text('7 days'), findsWidgets);
      expect(find.text('4 more days to go'), findsOneWidget);
      expect(find.text('423'), findsOneWidget);
      expect(find.text('people are following this challenge'), findsWidgets);
    });

    testWidgets('2. State A: completedAndPosted displays green character, thumbnail, verified badge',
        (tester) async {
      const day1 = DailyChallengeDay(
        dayNumber: 1,
        isCompleted: true,
        isPosted: true,
        publishedPostId: 'test-post-day-1',
        publishedThumbnailSource: 'assets/images/health-tribe-logo.png',
        isInteractionEligible: true,
      );

      await tester.pumpWidget(
        buildTestApp(
          const ProfileChallengesTab(initialDays: [day1]),
        ),
      );
      await tester.pumpAndSettle();

      // State is completedAndPosted
      expect(day1.state, equals(DailyChallengeState.completedAndPosted));

      // Thumbnail is displayed
      expect(find.byKey(const Key('profile_challenge_thumbnail_day_1')), findsOneWidget);

      // Verified checkmark badge is displayed
      expect(find.byKey(const Key('profile_challenge_verified_icon_1')), findsOneWidget);

      // Tap opens PostDetailPage
      await tester.tap(find.byKey(const Key('profile_challenge_day_1')));
      await tester.pumpAndSettle();

      expect(find.byType(PostDetailPage), findsOneWidget);
    });

    testWidgets('3. State B: completedNotPosted displays green character, placeholder, verified badge, NO thumbnail',
        (tester) async {
      const day2 = DailyChallengeDay(
        dayNumber: 2,
        isCompleted: true,
        isPosted: false,
        publishedPostId: null,
        publishedThumbnailSource: null,
        isInteractionEligible: true,
      );

      await tester.pumpWidget(
        buildTestApp(
          const ProfileChallengesTab(initialDays: [day2]),
        ),
      );
      await tester.pumpAndSettle();

      // State is completedNotPosted
      expect(day2.state, equals(DailyChallengeState.completedNotPosted));

      // Verified checkmark badge is displayed
      expect(find.byKey(const Key('profile_challenge_verified_icon_2')), findsOneWidget);

      // NO thumbnail
      expect(find.byKey(const Key('profile_challenge_thumbnail_day_2')), findsNothing);

      // Tap offers add-post action without changing completed state
      await tester.tap(find.byKey(const Key('profile_challenge_day_2')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(ChallengeVideoSelectionPage), findsOneWidget);
      expect(day2.isCompleted, isTrue);
    });

    testWidgets('4. State C: currentDay displays outlined highlight, plus action, Day 3 label',
        (tester) async {
      const day3 = DailyChallengeDay(
        dayNumber: 3,
        isCompleted: false,
        isPosted: false,
        isInteractionEligible: true,
      );

      await tester.pumpWidget(
        buildTestApp(
          const ProfileChallengesTab(initialDays: [day3]),
        ),
      );
      await tester.pumpAndSettle();

      // State is currentDay
      expect(day3.state, equals(DailyChallengeState.currentDay));

      // Bold 'Day 3' text
      expect(find.byKey(const Key('profile_challenge_day_label_3')), findsOneWidget);
      expect(find.text('Day 3'), findsOneWidget);

      // No verified checkmark yet
      expect(find.byKey(const Key('profile_challenge_verified_icon_3')), findsNothing);

      // Tap triggers current-day check-in sheet
      await tester.ensureVisible(find.byKey(const Key('profile_challenge_day_3')));
      await tester.tap(find.byKey(const Key('profile_challenge_day_3')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(ChallengeDayCheckInSheet), findsOneWidget);
    });

    testWidgets('5. State D: upcoming displays faint grey illustration and day label, no active tap',
        (tester) async {
      const day4 = DailyChallengeDay(
        dayNumber: 4,
        isCompleted: false,
        isPosted: false,
        isInteractionEligible: false,
      );

      await tester.pumpWidget(
        buildTestApp(
          const ProfileChallengesTab(initialDays: [day4]),
        ),
      );
      await tester.pumpAndSettle();

      // State is upcoming
      expect(day4.state, equals(DailyChallengeState.upcoming));

      // Faint 'Day 4' label
      expect(find.byKey(const Key('profile_challenge_day_label_4')), findsOneWidget);
      expect(find.text('Day 4'), findsOneWidget);

      // No thumbnail or verified icon
      expect(find.byKey(const Key('profile_challenge_thumbnail_day_4')), findsNothing);
      expect(find.byKey(const Key('profile_challenge_verified_icon_4')), findsNothing);

      // Tap does not navigate anywhere
      await tester.tap(find.byKey(const Key('profile_challenge_day_4')));
      await tester.pumpAndSettle();

      expect(find.byType(PostDetailPage), findsNothing);
      expect(find.byType(ChallengeVideoSelectionPage), findsNothing);
    });

    testWidgets('6. Completion state and post publication are decoupled',
        (tester) async {
      // 1. Completed without post
      const completedNoPost = DailyChallengeDay(
        dayNumber: 1,
        isCompleted: true,
        isPosted: false,
      );
      expect(completedNoPost.state, equals(DailyChallengeState.completedNotPosted));

      // 2. Not completed even if post is published
      const postedNotCompleted = DailyChallengeDay(
        dayNumber: 1,
        isCompleted: false,
        isPosted: true,
        publishedThumbnailSource: 'assets/images/health-tribe-logo.png',
      );
      expect(postedNotCompleted.state, isNot(equals(DailyChallengeState.completedAndPosted)));

      // 3. Completed and posted with empty thumbnail falls back to completedNotPosted (shows placeholder)
      const completedNoThumb = DailyChallengeDay(
        dayNumber: 1,
        isCompleted: true,
        isPosted: true,
        publishedThumbnailSource: '',
      );
      expect(completedNoThumb.state, equals(DailyChallengeState.completedNotPosted));
    });

    testWidgets('7. Two-section selector switches between Challenges and Series when enabled',
        (tester) async {
      await tester.pumpWidget(buildTestApp(const ProfileChallengesTab(showSectionSelector: true)));
      await tester.pumpAndSettle();

      // Initially on Challenges
      expect(find.text('Stair Master Challenge'), findsOneWidget);

      // Switch to Series
      await tester.tap(find.byKey(const Key('profile_tab_selector_series')));
      await tester.pumpAndSettle();

      expect(find.text('Stair Master Challenge'), findsNothing);

      // Switch back to Challenges
      await tester.tap(find.byKey(const Key('profile_tab_selector_challenges')));
      await tester.pumpAndSettle();

      expect(find.text('Stair Master Challenge'), findsOneWidget);
    });
  });
}
