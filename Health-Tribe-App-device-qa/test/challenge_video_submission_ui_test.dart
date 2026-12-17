import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/ongoing_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_video_mock_service.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_video_selection_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_video_editor_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_video_review_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_video_success_page.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/create_story_page.dart';
import 'package:health_tribe_app/features/stories/providers/story_provider.dart';
import 'helpers/seeded_challenges_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('hive_video_test_');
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

  group('ChallengeVideoMockService & Draft Validation Tests', () {
    test('Mock service provides 4 deterministic sample videos with valid attributes', () {
      final videos = ChallengeVideoMockService.getMockVideos();
      expect(videos.length, 4);

      for (final v in videos) {
        expect(v.title.isNotEmpty, isTrue);
        expect(v.duration.inSeconds, greaterThan(0));
        expect(v.coverFrameLabels.isNotEmpty, isTrue);
        expect(v.fileSize.contains('MB'), isTrue);
      }
    });

    test('ChallengeVideoDraft validation: empty caption or missing video is invalid', () {
      final video = ChallengeVideoMockService.getMockVideos().first;

      // Missing video
      final draftNoVideo = ChallengeVideoDraft(video: null, caption: 'Hello');
      expect(draftNoVideo.isValid, isFalse);
      expect(draftNoVideo.validationError, contains('choose a video'));

      // Empty caption
      final draftEmptyCaption = ChallengeVideoDraft(video: video, caption: '   ');
      expect(draftEmptyCaption.isValid, isFalse);
      expect(draftEmptyCaption.validationError, contains('Caption cannot be empty'));

      // Caption over 500 characters
      final draftOverLimit = ChallengeVideoDraft(
        video: video,
        caption: 'A' * 501,
      );
      expect(draftOverLimit.isValid, isFalse);
      expect(draftOverLimit.validationError, contains('exceeds maximum length'));

      // Valid draft
      final validDraft = ChallengeVideoDraft(
        video: video,
        caption: 'Great 10k walk today!',
        challengeDay: 8,
      );
      expect(validDraft.isValid, isTrue);
      expect(validDraft.validationError, isNull);
    });

    test('ChallengeVideoDraft validation: invalid day outside 1-30 is rejected when tagged', () {
      final video = ChallengeVideoMockService.getMockVideos().first;
      final draftInvalidDay = ChallengeVideoDraft(
        video: video,
        caption: 'Good walk',
        isChallengeTagged: true,
        challengeDay: 45,
      );
      expect(draftInvalidDay.isValid, isFalse);
      expect(draftInvalidDay.validationError, contains('between 1 and 30'));

      // Untagged challenge allows posting without challenge day
      draftInvalidDay.isChallengeTagged = false;
      expect(draftInvalidDay.isValid, isTrue);
    });

    test('submitMockStory records post locally and DOES NOT complete challenge steps', () {
      final initialDays = ChallengeMockService.get30DayProgress();
      final initialSummary = ChallengeMockService.computeSummary(initialDays);
      expect(initialSummary.completedDaysCount, 7);

      final video = ChallengeVideoMockService.getMockVideos().first;
      final draft = ChallengeVideoDraft(
        video: video,
        caption: 'Checking in for Day 8',
        challengeId: '30-day-10k-steps',
        challengeTitle: '30-Day 10,000 Steps Challenge',
        challengeDay: 8,
        isChallengeTagged: true,
      );

      final story = ChallengeVideoMockService.submitMockStory(draft);
      expect(story.id.isNotEmpty, isTrue);
      expect(ChallengeVideoMockService.getSubmittedStories().length, 1);
      expect(ChallengeVideoMockService.getSubmittedStories().first.caption,
          'Checking in for Day 8');

      // Crucial: step progress remains 7 completed days, day 8 is NOT marked completed by video post
      final afterDays = ChallengeMockService.get30DayProgress();
      final afterSummary = ChallengeMockService.computeSummary(afterDays);
      expect(afterSummary.completedDaysCount, 7);
      expect(afterSummary.isTodayCompleted, isFalse);
    });
  });

  group('Video Selection Screen Tests', () {
    testWidgets('Initial empty state: renders "No Video Selected" and disables Continue',
        (tester) async {
      tester.view.physicalSize = const Size(400, 850);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: ChallengeVideoSelectionPage(
            challengeId: '30-day-10k-steps',
            challengeTitle: '30-Day 10,000 Steps Challenge',
            currentDayNumber: 8,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Share Your Transformation'), findsOneWidget);
      expect(find.byKey(const Key('video_selection_empty_state')), findsOneWidget);
      expect(find.text('No Video Selected'), findsOneWidget);

      final continueBtn = tester.widget<ElevatedButton>(
        find.byKey(const Key('continue_to_editor_button')),
      );
      expect(continueBtn.onPressed, isNull); // Disabled
    });

    testWidgets('Selecting a mock video enables Continue and displays preview hero card',
        (tester) async {
      tester.view.physicalSize = const Size(400, 850);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: ChallengeVideoSelectionPage(
            challengeId: '30-day-10k-steps',
            challengeTitle: '30-Day 10,000 Steps Challenge',
            currentDayNumber: 8,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap first available mock recording tile
      final firstVideoTile = find.byKey(const Key('mock_video_tile_mock_video_morning_walk'));
      expect(firstVideoTile, findsOneWidget);
      await tester.tap(firstVideoTile);
      await tester.pumpAndSettle();

      // Empty state is replaced by selected preview card
      expect(find.byKey(const Key('video_selection_empty_state')), findsNothing);
      expect(find.byKey(const Key('selected_video_preview_card')), findsOneWidget);
      expect(find.text('Morning 5km Power Walk Recap'), findsWidgets);

      final continueBtn = tester.widget<ElevatedButton>(
        find.byKey(const Key('continue_to_editor_button')),
      );
      expect(continueBtn.onPressed, isNotNull); // Enabled
    });

    testWidgets('Small-screen layout (360x640) avoids layout overflow', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: ChallengeVideoSelectionPage(
            challengeId: '30-day-10k-steps',
            currentDayNumber: 8,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });

  group('Video Editor Screen Tests', () {
    testWidgets('Preview controls, play/pause toggle, and crop selector update local UI state',
        (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final video = ChallengeVideoMockService.getMockVideos().first;
      final draft = ChallengeVideoDraft(
        video: video,
        caption: 'Testing video editor UI',
        challengeDay: 8,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ChallengeVideoEditorPage(draft: draft),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('video_preview_region')), findsOneWidget);
      expect(find.text('Paused'), findsOneWidget);

      // Tap play/pause button
      await tester.tap(find.byKey(const Key('preview_play_pause_button')));
      await tester.pumpAndSettle();
      expect(find.text('Playing Preview'), findsOneWidget);

      // Tap crop ratio chip: 1:1 (Square)
      final squareChip = find.byKey(const Key('ratio_chip_1:1'));
      expect(squareChip, findsOneWidget);
      await tester.tap(squareChip);
      await tester.pumpAndSettle();
      expect(find.text('Ratio: 1:1'), findsOneWidget);
    });

    testWidgets('Caption validation: empty caption disables Review button and shows error',
        (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final video = ChallengeVideoMockService.getMockVideos().first;
      final draft = ChallengeVideoDraft(
        video: video,
        caption: 'Initial caption',
        challengeDay: 8,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ChallengeVideoEditorPage(draft: draft),
        ),
      );
      await tester.pumpAndSettle();

      final reviewBtn = tester.widget<ElevatedButton>(
        find.byKey(const Key('continue_to_review_button')),
      );
      expect(reviewBtn.onPressed, isNotNull); // Initially enabled

      // Scroll down to reveal caption input field
      await tester.drag(find.byType(ListView), const Offset(0, -500));
      await tester.pumpAndSettle();

      // Clear the caption field
      final captionField = find.byKey(const Key('caption_input_field'));
      expect(captionField, findsOneWidget);
      await tester.enterText(captionField, '');
      await tester.pumpAndSettle();

      final reviewBtnDisabled = tester.widget<ElevatedButton>(
        find.byKey(const Key('continue_to_review_button')),
      );
      expect(reviewBtnDisabled.onPressed, isNull); // Now disabled
    });

    testWidgets('Challenge day tagging switch toggles optional challenge tagging',
        (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final video = ChallengeVideoMockService.getMockVideos().first;
      final draft = ChallengeVideoDraft(
        video: video,
        caption: 'Tagging test',
        challengeDay: 8,
        isChallengeTagged: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ChallengeVideoEditorPage(draft: draft),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll down to reveal challenge tagging card
      await tester.drag(find.byType(ListView), const Offset(0, -350));
      await tester.pumpAndSettle();

      expect(find.text('Tag Challenge Day'), findsOneWidget);
      expect(find.byKey(const Key('challenge_day_dropdown')), findsOneWidget);

      // Toggle off the switch
      await tester.tap(find.byKey(const Key('tag_challenge_switch')));
      await tester.pumpAndSettle();

      // Day dropdown is hidden when untagged
      expect(find.byKey(const Key('challenge_day_dropdown')), findsNothing);
      expect(draft.isChallengeTagged, isFalse);
    });
  });

  group('Post Review & Success Screen Tests', () {
    testWidgets('Review screen displays video specs, caption, and tagged challenge day',
        (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final video = ChallengeVideoMockService.getMockVideos().first;
      final draft = ChallengeVideoDraft(
        video: video,
        caption: 'Day 8 power walk recap!',
        challengeTitle: '30-Day 10,000 Steps Challenge',
        challengeDay: 8,
        isChallengeTagged: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ChallengeVideoReviewPage(draft: draft),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Review Story Post'), findsOneWidget);
      expect(find.byKey(const Key('review_caption_text')), findsOneWidget);
      expect(find.text('Day 8 power walk recap!'), findsOneWidget);
      expect(find.byKey(const Key('review_tagged_challenge_title')), findsOneWidget);
      expect(find.text('30-Day 10,000 Steps Challenge • Day 8'), findsOneWidget);
      expect(find.byKey(const Key('post_to_stories_button')), findsOneWidget);
    });

    testWidgets('Tapping Post to Stories submits locally and navigates to Success page',
        (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final video = ChallengeVideoMockService.getMockVideos().first;
      final draft = ChallengeVideoDraft(
        video: video,
        caption: 'Success journey test',
        challengeDay: 8,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ChallengeVideoReviewPage(draft: draft),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('post_to_stories_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();

      expect(find.text('Story Shared to the Tribe! 🎉'), findsOneWidget);
      expect(find.byKey(const Key('success_story_caption')), findsOneWidget);
      expect(find.byKey(const Key('success_return_to_challenge_button')), findsOneWidget);
      expect(find.byKey(const Key('success_view_stories_button')), findsOneWidget);

      // Verify post recorded in local mock service
      expect(ChallengeVideoMockService.getSubmittedStories().length, 1);
    });
  });

  group('Ongoing Challenge Dashboard to Video Flow Integration Test', () {
    testWidgets('Tapping Share Progress on dashboard opens CreateStoryPage with challenge context',
        (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (MethodCall methodCall) async {
          if (methodCall.method == 'checkPermissionStatus') return 0;
          if (methodCall.method == 'requestPermissions') return {1: 0};
          return null;
        },
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('flutter.baseflow.com/permissions/methods'),
          null,
        );
      });

      final repo = SeededChallengesRepository();
      final stories = StoryProvider(
        accountId: 'test_video_account',
        loadBlockedIds: () async => <String>{},
        loadMutedIds: () async => <String>{},
        loadFriends: ({int page = 1, int limit = 30}) async => const [],
        loadDiscover: ({int page = 1, int limit = 30}) async => const [],
        loadChallenges: ({int page = 1, int limit = 30}) async => const [],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            challengesRepositoryProvider.overrideWithValue(repo),
            storyProvider.overrideWith((ref) => stories),
          ],
          child: const MaterialApp(
            home: OngoingChallengePage(challengeId: 'challenge_walking_10k'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Share Your Progress'), findsOneWidget);
      final shareBtn = find.byKey(const Key('share_progress_video_button'));
      expect(shareBtn, findsOneWidget);

      await tester.ensureVisible(shareBtn);
      await tester.pump(const Duration(milliseconds: 100));

      // Tap Post Video button -> pushes CreateStoryPage inside ProviderScope
      await tester.tap(shareBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      final storyPageFinder = find.byType(CreateStoryPage);
      expect(storyPageFinder, findsOneWidget);
      final storyPage = tester.widget<CreateStoryPage>(storyPageFinder);
      expect(storyPage.initialChallengeId, 'challenge_walking_10k');
      expect(storyPage.initialChallengeTitle, isNotEmpty);

      // Unmount widget tree before ProviderScope disposal
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
