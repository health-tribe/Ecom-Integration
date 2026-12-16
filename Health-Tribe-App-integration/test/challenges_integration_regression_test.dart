import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/models/buddy_model.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/features/series/models/series_program.dart';
import 'package:health_tribe_app/features/series/screens/series_detail_screen.dart';
import 'package:health_tribe_app/features/series/widgets/series_program_card.dart';
import 'package:health_tribe_app/features/rewards/models/tribe_rewards_model.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'helpers/challenge_test_fixtures.dart';
import 'helpers/seeded_challenges_repository.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_acceptance_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_history_summary_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_hub_page.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_template_detail_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_video_editor_page.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_video_mock_service.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_video_review_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_video_selection_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_video_success_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenges_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/ongoing_challenge_page.dart';
import 'package:health_tribe_app/features/profile/tabs/profile_challenges_tab.dart';
import 'package:health_tribe_app/features/profile/tabs/profile_victory_tab.dart';

const _transparentPngBytes = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late Directory tempDir;
  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('challenges_phase6_test_');
    Hive.init(tempDir.path);
  });

  tearDownAll(() async {
    await HiveService.instance.closeAll();
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ChallengeMockService.resetSession();
    ChallengeVideoMockService.clearSubmittedStories();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async => null,
    );

    const codec = StandardMessageCodec();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async {
      final path = utf8.decode(message!.buffer.asUint8List());
      if (path == 'AssetManifest.bin') {
        return codec.encodeMessage({
          for (final weight in [
            'Light',
            'Regular',
            'Medium',
            'SemiBold',
            'Bold',
            'ExtraBold',
            'Black',
            'Italic',
            'MediumItalic',
            'SemiBoldItalic',
            'BoldItalic',
            'ExtraBoldItalic',
          ]) ...{
            'fonts/Inter-$weight.ttf': [
              {'asset': 'fonts/Inter-$weight.ttf'}
            ],
            'fonts/DMSans-$weight.ttf': [
              {'asset': 'fonts/DMSans-$weight.ttf'}
            ],
          }
        });
      }
      if (path.endsWith('.ttf')) return ByteData(0);
      if (path.endsWith('.svg')) {
        return ByteData.sublistView(
          Uint8List.fromList(utf8.encode('<svg viewBox="0 0 10 10"></svg>')),
        );
      }
      if (path.endsWith('.png')) {
        return ByteData.sublistView(Uint8List.fromList(_transparentPngBytes));
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      null,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', null);
  });

  Future<void> pumpBoundedFrames(
    WidgetTester tester, {
    int ticks = 8,
    Duration step = const Duration(milliseconds: 50),
  }) async {
    await tester.pump();
    for (var i = 0; i < ticks; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(step);
    }
  }

  Future<void> closeHiveSafely(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    var done = false;
    final closeFuture =
        HiveService.instance.closeAll().whenComplete(() => done = true);
    for (var i = 0; i < 120 && !done; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    if (done) {
      await tester.runAsync(() => closeFuture);
    }
  }

  Widget buildApp(Widget child, {bool preEnrolled = true}) {
    return ProviderScope(
      overrides: [
        challengesRepositoryProvider.overrideWithValue(
          SeededChallengesRepository(
            initialEnrollments: preEnrolled
                ? [
                    ChallengeTestFixtures.enrollment(
                      challengeId: 'challenge_walking_10k',
                      completedDays: 7,
                      currentDay: 8,
                      currentDaySteps: 6200,
                    ),
                  ]
                : const [],
          ),
        ),
        discoverChallengesProvider.overrideWith(
          (ref) => SeededDiscoverChallengesNotifier(
            ChallengeTestFixtures.defaultDiscoverChallenges(allJoined: true),
          ),
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: child,
        ),
        theme: ThemeData(
          useMaterial3: true,
          fontFamily: 'Inter',
        ),
      ),
    );
  }

  group('Flow 1: Discovery → Details → Acceptance → Duplicate Prevention', () {
    testWidgets('1.1 Opening details does not auto-enroll user', (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final template = ChallengeMockService.flagship30DayStepChallenge;

      await tester.pumpWidget(
        buildApp(
          ChallengeTemplateDetailPage(
            templateId: template.id,
            initialTemplate: template,
          ),
          preEnrolled: false,
        ),
      );
      await pumpBoundedFrames(tester);

      expect(ChallengeMockService.hasAcceptedMockChallenge, isFalse);
      expect(ChallengeMockService.acceptedChallenges, isEmpty);
      expect(find.text('Accept Challenge'), findsOneWidget);
    });

    testWidgets('1.2 Solo is default, explicit acceptance enrolls and navigates to tracker', (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final template = ChallengeMockService.flagship30DayStepChallenge;

      await tester.pumpWidget(
        buildApp(
          ChallengeAcceptancePage(
            template: template,
            initialIsSolo: true,
          ),
          preEnrolled: false,
        ),
      );
      try {
        await pumpBoundedFrames(tester);

        expect(find.byKey(const Key('participation_solo_option')), findsOneWidget);
        expect(ChallengeMockService.hasAcceptedMockChallenge, isFalse);

        // Tap confirm acceptance
        await tester.ensureVisible(find.byKey(const Key('confirm_acceptance_button')));
        await tester.tap(find.byKey(const Key('confirm_acceptance_button')));
        await pumpBoundedFrames(tester);

        expect(ChallengeMockService.hasAcceptedMockChallenge, isTrue);
        expect(ChallengeMockService.acceptedChallenges.length, 1);
        expect(find.text('Challenge Accepted!'), findsOneWidget);

        // Navigate to dashboard
        await tester.tap(find.byKey(const Key('go_to_ongoing_dashboard_button')));
        await pumpBoundedFrames(tester);

        expect(find.byType(OngoingChallengePage), findsOneWidget);
      } finally {
        await closeHiveSafely(tester);
      }
    });

    testWidgets('1.3 Reopening or accepting again prevents duplicate enrollment records', (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final template = ChallengeMockService.flagship30DayStepChallenge;

      // First acceptance
      final firstChallenge = ChallengeMockService.acceptChallenge(
        template: template,
        isSolo: true,
      );
      expect(ChallengeMockService.acceptedChallenges.length, 1);

      // Second acceptance call for same template
      final secondChallenge = ChallengeMockService.acceptChallenge(
        template: template,
        isSolo: true,
      );

      // Exactly 1 record in list - no duplicate!
      expect(ChallengeMockService.acceptedChallenges.length, 1);
      expect(firstChallenge.id, secondChallenge.id);

      // Reopening details for already enrolled challenge shows 'View Challenge Progress'
      await tester.pumpWidget(
        buildApp(
          ChallengeTemplateDetailPage(
            templateId: template.id,
            initialTemplate: template,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('View Challenge Progress'), findsOneWidget);

      // Tapping it opens OngoingChallengePage directly
      await tester.tap(find.byKey(const Key('accept_challenge_button')));
      await tester.pumpAndSettle();

      expect(find.byType(OngoingChallengePage), findsOneWidget);
    });
  });

  group('Flow 2: Ongoing Tracker → Daily Progress → Calendar Consistency', () {
    testWidgets('2.1 Active scenario: Days 1-7 complete, Day 8 in progress, 7-day streak', (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        buildApp(
          const OngoingChallengePage(
            challengeId: 'challenge_walking_10k',
          ),
        ),
      );
      await pumpBoundedFrames(tester);

      expect(find.text('Day 8 of 30'), findsOneWidget);
      expect(find.text('7 Day Streak'), findsOneWidget);
      expect(find.text('6,200'), findsOneWidget);
      expect(find.textContaining('10,000 steps'), findsWidgets);
    });

    testWidgets('2.2 Unverified data: Day 5 is unverified, NEVER treated as 0 or missed', (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final unverifiedDays = ChallengeMockService.get30DayProgress(
        scenario: ChallengeProgressScenario.unverifiedDay,
      );
      final summary = ChallengeMockService.computeSummary(unverifiedDays);

      expect(summary.hasUnverifiedDays, isTrue);
      expect(summary.hasStrictFailure, isFalse);

      final day5 = unverifiedDays.firstWhere((d) => d.dayNumber == 5);
      expect(day5.status, ChallengeDayStatus.unverified);
      expect(day5.steps, isNull);
      expect(day5.formattedSteps, 'No data');
      expect(day5.isMissed, isFalse);
    });

    testWidgets('2.3 Missed day scenario: Day 4 missed strictly resets streak and triggers failure warning', (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final missedDays = ChallengeMockService.get30DayProgress(
        scenario: ChallengeProgressScenario.missedDay,
      );
      final summary = ChallengeMockService.computeSummary(missedDays);

      expect(summary.hasStrictFailure, isTrue);
      expect(summary.firstMissedDay?.dayNumber, 4);

      await tester.pumpWidget(
        buildApp(
          const OngoingChallengePage(
            challengeId: 'challenge_walking_10k',
            showSimulationControls: true,
          ),
        ),
      );
      await pumpBoundedFrames(tester);

      // Switch scenario to Missed Day
      await tester.ensureVisible(find.byKey(const Key('scenario_missedDay')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('scenario_missedDay')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Challenge Notice: Strict Policy Triggered'), findsOneWidget);
      expect(find.textContaining('Streak continuity has been reset under strict rules.'), findsOneWidget);
      expect(find.text('3 Day Streak'), findsOneWidget);
    });
  });

  group('Flow 3: Challenge History → Historical Details', () {
    testWidgets('3.1 Active, Completed, and Failed historical records match specifications', (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final records = ChallengeMockService.getMockChallengeHistory();
      expect(records.length, 3);

      final active = records.firstWhere((r) => r.isActive);
      final completed = records.firstWhere((r) => r.isCompleted);
      final failed = records.firstWhere((r) => r.isFailed);

      expect(active.completedDays, 7);
      expect(active.totalDays, 30);
      expect(active.currentStreak, 7);

      expect(completed.completedDays, 30);
      expect(completed.currentStreak, 30);
      expect(completed.pointsEarned, 250);
      expect(completed.badgeEarned, 'Tribe Centurion');

      expect(failed.completedDays, 3);
      expect(failed.missedDayNumber, 4);
      expect(failed.missedDaySteps, 7300);
      expect(failed.currentStreak, 0);
    });

    testWidgets('3.2 Completed summary displays 100% metrics and badges', (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final completedRecord = ChallengeMockService.getMockChallengeHistory()
          .firstWhere((r) => r.isCompleted);

      await tester.pumpWidget(
        buildApp(
          ChallengeHistorySummaryPage(challenge: completedRecord),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('COMPLETED'), findsWidgets);
      expect(find.textContaining('30 of 30 Days Completed'), findsOneWidget);
      expect(find.textContaining('+250 TP'), findsOneWidget);
      expect(find.textContaining('Tribe Centurion'), findsOneWidget);
      expect(find.textContaining('Outstanding commitment!'), findsOneWidget);
    });

    testWidgets('3.3 Failed summary displays strict missed-day failure policy breakdown', (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final failedRecord = ChallengeMockService.getMockChallengeHistory()
          .firstWhere((r) => r.isFailed);

      await tester.pumpWidget(
        buildApp(
          ChallengeHistorySummaryPage(challenge: failedRecord),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('MISSED'), findsWidgets);
      expect(find.text('Daily Policy Missed on Day 4'), findsOneWidget);
      expect(find.textContaining('7,300 steps were logged'), findsOneWidget);
      expect(find.textContaining('+25 TP'), findsOneWidget);
    });
  });

  group('Flow 4: Challenges → Series UI & Navigation', () {
    testWidgets('4.1 Segmented header switches to Series without hardcoded mock series', (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      ChallengeMockService.dismissFirstTimePrompt();

      await tester.pumpWidget(buildApp(const ChallengesPage()));
      try {
        await pumpBoundedFrames(tester, ticks: 12);

        // Switch to Series tab
        await tester.tap(find.text('Series'));
        await pumpBoundedFrames(tester, ticks: 8);

        // Production SeriesService has no hardcoded mock Series programs (Phase 8C removal);
        // offline/unseeded state renders filter chips and empty-state contract cleanly.
        expect(find.text('No series programs found'), findsOneWidget);
        expect(find.text('ALL'), findsWidgets);
      } finally {
        await closeHiveSafely(tester);
      }
    });

    testWidgets('4.2 Tapping Series card navigates to SeriesDetailScreen with mock fallback', (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final program = ChallengeMockService.defaultMockSeriesPrograms.first;

      await tester.pumpWidget(
        buildApp(
          SeriesProgramCard(program: program),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(Key('series_card_${program.id}')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(SeriesDetailScreen), findsOneWidget);
      expect(find.text('30-Day Mobility & Stride Foundation'), findsOneWidget);
    });
  });

  group('Flow 5: Profile → Challenges & Victory / Rewards Consistency', () {
    testWidgets('5.1 Profile challenges tab displays section selector, seeded card, and navigates to hub', (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        buildApp(const ProfileChallengesTab(showSectionSelector: true)),
      );
      try {
        await pumpBoundedFrames(tester);

        expect(find.byKey(const Key('profile_tab_selector_challenges')), findsOneWidget);
        expect(find.byKey(const Key('profile_tab_selector_series')), findsOneWidget);
        expect(find.text('10k Steps'), findsOneWidget);
        expect(find.text('30 days'), findsWidgets);

        // Verify daily challenge items are computed (kept offstage behind card summary)
        expect(
          find.byKey(const Key('profile_challenge_day_1'), skipOffstage: false),
          findsWidgets,
        );
        expect(
          find.byKey(const Key('profile_challenge_day_2'), skipOffstage: false),
          findsWidgets,
        );
        expect(
          find.byKey(const Key('profile_challenge_day_3'), skipOffstage: false),
          findsWidgets,
        );

        // Tap challenge card to navigate to ChallengeHubPage
        await tester.tap(find.text('10k Steps'));
        await pumpBoundedFrames(tester);

        expect(find.byType(ChallengeHubPage), findsOneWidget);
      } finally {
        await closeHiveSafely(tester);
      }
    });

    testWidgets('5.2 Profile victory tab displays achievements placeholder and explore button', (tester) async {
      await tester.pumpWidget(buildApp(const ProfileVictoryTab()));
      await tester.pumpAndSettle();

      expect(find.text('Achievements'), findsOneWidget);
      expect(find.text('Explore'), findsOneWidget);
      expect(
        find.text('All achievement will appear here ,people can see\nor you can hide in settings'),
        findsOneWidget,
      );
    });
  });

  group('Flow 6: Video Submission Flow & Progress Decoupling', () {
    testWidgets('6.1 Video Flow: selection → editor → review → success', (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        buildApp(
          const ChallengeVideoSelectionPage(
            challengeId: 'flagship-30-day-10k-steps',
            challengeTitle: '30-Day 10,000 Steps Challenge',
            currentDayNumber: 8,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Select first mock video
      final firstVideo = ChallengeVideoMockService.getMockVideos().first;
      await tester.tap(find.byKey(Key('mock_video_tile_${firstVideo.id}')));
      await tester.pumpAndSettle();

      // Continue to Editor
      await tester.tap(find.byKey(const Key('continue_to_editor_button')));
      await tester.pumpAndSettle();

      expect(find.byType(ChallengeVideoEditorPage), findsOneWidget);

      // Review button
      await tester.tap(find.byKey(const Key('continue_to_review_button')));
      await tester.pumpAndSettle();

      expect(find.byType(ChallengeVideoReviewPage), findsOneWidget);

      // Post story
      await tester.tap(find.byKey(const Key('post_to_stories_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();

      expect(find.byType(ChallengeVideoSuccessPage), findsOneWidget);
      expect(find.text('Story Shared to the Tribe! 🎉'), findsOneWidget);
      expect(ChallengeVideoMockService.getSubmittedStories().length, 1);
    });

    testWidgets('6.2 Video submission does NOT alter health steps or streaks', (tester) async {
      final summaryBefore = ChallengeMockService.computeSummary(
        ChallengeMockService.get30DayProgress(scenario: ChallengeProgressScenario.active),
      );

      // Submit video
      ChallengeVideoMockService.submitMockStory(
        ChallengeVideoDraft(
          video: ChallengeVideoMockService.getMockVideos().first,
          caption: 'Great walk today!',
          challengeDay: 8,
        ),
      );

      final summaryAfter = ChallengeMockService.computeSummary(
        ChallengeMockService.get30DayProgress(scenario: ChallengeProgressScenario.active),
      );

      // Verification: step progress and streaks are strictly unaffected by video posts
      expect(summaryBefore.todaySteps, summaryAfter.todaySteps);
      expect(summaryBefore.currentStreak, summaryAfter.currentStreak);
      expect(summaryBefore.completedDaysCount, summaryAfter.completedDaysCount);
    });

    testWidgets('6.3 Returning to challenge from success page lands on ongoing challenge', (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final story = SubmittedChallengeStory(
        id: 'story-test-1',
        video: ChallengeVideoMockService.getMockVideos().first,
        caption: 'Returning to dashboard test',
        challengeDay: 8,
        isChallengeTagged: true,
        aspectRatio: '9:16',
        coverFrameIndex: 0,
        coverFrameLabel: '0:00 - Start',
        trimRange: '0:00 - 0:45',
        submittedAt: DateTime.now(),
      );

      await tester.pumpWidget(
        MaterialApp(
          initialRoute: '/ongoing_challenge',
          routes: {
            '/ongoing_challenge': (_) => const OngoingChallengePage(
                  challengeId: 'flagship-30-day-10k-steps',
                ),
            '/success': (_) => ChallengeVideoSuccessPage(story: story),
          },
        ),
      );
      await tester.pumpAndSettle();

      // Push success page
      tester.state<NavigatorState>(find.byType(Navigator)).pushNamed('/success');
      await tester.pumpAndSettle();

      expect(find.byType(ChallengeVideoSuccessPage), findsOneWidget);

      // Tap Return to Challenge
      await tester.tap(find.byKey(const Key('success_return_to_challenge_button')));
      await tester.pumpAndSettle();

      // Successfully returned to OngoingChallengePage!
      expect(find.byType(OngoingChallengePage), findsOneWidget);
    });
  });

  group('7. Responsive Layout Verification on Small Screen (360x640)', () {
    testWidgets('7.1 Discovery, Tracker, Details, Summary, and Victory tabs render without layout overflow on 360x640', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      ChallengeMockService.dismissFirstTimePrompt();

      try {
        // 1. ChallengesPage
        await tester.pumpWidget(buildApp(const ChallengesPage()));
        await pumpBoundedFrames(tester, ticks: 10);
        expect(tester.takeException(), isNull);

        // 2. OngoingChallengePage
        await tester.pumpWidget(
          buildApp(const OngoingChallengePage(challengeId: 'challenge_walking_10k')),
        );
        await pumpBoundedFrames(tester);
        expect(tester.takeException(), isNull);

        // 3. ChallengeTemplateDetailPage
        await tester.pumpWidget(
          buildApp(
            ChallengeTemplateDetailPage(
              templateId: ChallengeMockService.flagship30DayStepChallenge.id,
              initialTemplate: ChallengeMockService.flagship30DayStepChallenge,
            ),
          ),
        );
        await pumpBoundedFrames(tester);
        expect(tester.takeException(), isNull);

        // 4. ChallengeHistorySummaryPage
        final record = ChallengeMockService.getMockChallengeHistory().first;
        await tester.pumpWidget(
          buildApp(ChallengeHistorySummaryPage(challenge: record)),
        );
        await pumpBoundedFrames(tester);
        expect(tester.takeException(), isNull);

        // 5. ProfileVictoryTab
        await tester.pumpWidget(buildApp(const ProfileVictoryTab()));
        await pumpBoundedFrames(tester);
        expect(tester.takeException(), isNull);

        // 6. ProfileChallengesTab
        await tester.pumpWidget(buildApp(const ProfileChallengesTab()));
        await pumpBoundedFrames(tester);
        expect(tester.takeException(), isNull);
      } finally {
        await closeHiveSafely(tester);
      }
    });
  });
}
