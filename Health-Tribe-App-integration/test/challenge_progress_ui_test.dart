import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/models/buddy_model.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'helpers/challenge_test_fixtures.dart';
import 'helpers/seeded_challenges_repository.dart';
import 'package:hive/hive.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/ongoing_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/challenge_progress_calendar.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_acceptance_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('hive_progress_test_');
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
    ChallengeMockService.activeScenario = ChallengeProgressScenario.active;
  });

  group('Progress and Streak Calculation Logic', () {
    test('Active scenario computes 7 completed days, current streak of 7, and day 8 in progress', () {
      final days = ChallengeMockService.get30DayProgress(
        scenario: ChallengeProgressScenario.active,
      );
      expect(days.length, 30);

      final summary = ChallengeMockService.computeSummary(days);
      expect(summary.totalDays, 30);
      expect(summary.completedDaysCount, 7);
      expect(summary.currentStreak, 7);
      expect(summary.currentDayNumber, 8);
      expect(summary.todaySteps, 6200);
      expect(summary.isTodayCompleted, isFalse);
      expect(summary.hasStrictFailure, isFalse);
      expect(summary.hasUnverifiedDays, isFalse);
    });

    test('Missed day scenario marks strict failure and resets streak', () {
      final days = ChallengeMockService.get30DayProgress(
        scenario: ChallengeProgressScenario.missedDay,
      );
      final summary = ChallengeMockService.computeSummary(days);

      expect(summary.hasStrictFailure, isTrue);
      expect(summary.firstMissedDay, isNotNull);
      expect(summary.firstMissedDay!.dayNumber, 4);
      expect(summary.firstMissedDay!.steps, 7300);
      // Streak before day 8 was broken on day 4
      expect(summary.currentStreak, 3);
    });

    test('Unverified day scenario does NOT treat missing data as zero or missed', () {
      final days = ChallengeMockService.get30DayProgress(
        scenario: ChallengeProgressScenario.unverifiedDay,
      );
      final unverifiedDay = days.firstWhere((d) => d.status == ChallengeDayStatus.unverified);

      expect(unverifiedDay.dayNumber, 5);
      expect(unverifiedDay.steps, isNull);
      expect(unverifiedDay.formattedSteps, 'No data');
      expect(unverifiedDay.isMissed, isFalse);

      final summary = ChallengeMockService.computeSummary(days);
      // Unverified day does not fail the challenge
      expect(summary.hasStrictFailure, isFalse);
      expect(summary.hasUnverifiedDays, isTrue);
    });

    test('30 Days Completed scenario achieves 100% completion', () {
      final days = ChallengeMockService.get30DayProgress(
        scenario: ChallengeProgressScenario.completed30Days,
      );
      final summary = ChallengeMockService.computeSummary(days);

      expect(summary.completedDaysCount, 30);
      expect(summary.overallProgress, 1.0);
      expect(summary.hasStrictFailure, isFalse);
    });
  });

  group('30-Day Calendar Widget Tests', () {
    testWidgets('Renders all 30 days and accessible status legend', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);

      final days = ChallengeMockService.get30DayProgress(
        scenario: ChallengeProgressScenario.active,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ChallengeProgressCalendar(
                days: days,
                selectedDayNumber: 8,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Check all 30 days exist in the grid
      for (int i = 1; i <= 30; i++) {
        expect(find.byKey(Key('calendar_day_$i')), findsOneWidget);
      }

      // Check Accessible Legend Items exist
      expect(find.text('STATUS LEGEND'), findsOneWidget);
      expect(find.text('Completed'), findsWidgets);
      expect(find.text('In Progress'), findsWidgets);
      expect(find.text('Missed'), findsWidgets);
      expect(find.text('Upcoming'), findsWidgets);
      expect(find.text('Unverified'), findsWidgets);
    });

    testWidgets('Tapping a completed day opens Day Details sheet with target achieved message', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);

      final days = ChallengeMockService.get30DayProgress(
        scenario: ChallengeProgressScenario.active,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ChallengeProgressCalendar(
                days: days,
                selectedDayNumber: 8,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Day 1 (Completed)
      await tester.tap(find.byKey(const Key('calendar_day_1')));
      await tester.pumpAndSettle();

      // Day details sheet opens
      expect(find.text('Day 1 of 30'), findsOneWidget);
      expect(find.text('Target achieved — 10,450 / 10,000 steps'), findsOneWidget);
      expect(find.text('Target: 10,000 steps'), findsOneWidget);
    });

    testWidgets('Tapping an unverified day displays pending note and DOES NOT show 0 steps', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);

      final days = ChallengeMockService.get30DayProgress(
        scenario: ChallengeProgressScenario.unverifiedDay,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ChallengeProgressCalendar(
                days: days,
                selectedDayNumber: 8,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Day 5 (Unverified)
      await tester.tap(find.byKey(const Key('calendar_day_5')));
      await tester.pumpAndSettle();

      expect(find.text('Day 5 of 30'), findsOneWidget);
      expect(find.text('Progress is unavailable. This day has not been verified.'), findsOneWidget);
      expect(find.textContaining('Unavailable data is treated as unverified, NOT as a missed day'), findsOneWidget);
      // Ensure zero steps is NOT displayed
      expect(find.text('0 steps'), findsNothing);
      expect(find.text('0 / 10,000 steps'), findsNothing);
    });
  });

  group('Ongoing Challenge Dashboard Page Tests', () {
    testWidgets('Renders dashboard header, 10k target, streak chip, and 30-day calendar', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            challengesRepositoryProvider.overrideWithValue(
              SeededChallengesRepository(
                initialEnrollments: [
                  ChallengeTestFixtures.enrollment(
                    challengeId: 'challenge_walking_10k',
                    completedDays: 7,
                    currentDay: 8,
                    currentDaySteps: 6200,
                  ),
                ],
              ),
            ),
          ],
          child: const MaterialApp(
            home: OngoingChallengePage(
              challengeId: 'challenge_walking_10k',
              initialChallenge: BuddyChallenge(
                id: 'challenge_walking_10k',
                title: '30-Day 10,000 Steps Challenge',
                progress: 0.25,
                isFinished: false,
                durationLabel: '30 Days',
                timeLabel: '10,000 steps/day',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Check Challenge Title & Day Count
      expect(find.text('Ongoing Challenge'), findsOneWidget);
      expect(find.text('30-Day 10,000 Steps Challenge'), findsOneWidget);
      expect(find.text('Day 8 of 30'), findsOneWidget);
      expect(find.textContaining('7 of 30 days completed'), findsOneWidget);

      // Check Target & Today's Steps
      expect(find.text('Target: 10,000 steps daily'), findsOneWidget);
      expect(find.byKey(const Key('today_step_count_text')), findsOneWidget);
      expect(find.text('6,200'), findsOneWidget);

      // Check Streak
      expect(find.byKey(const Key('current_streak_chip')), findsOneWidget);
      expect(find.text('7 Day Streak'), findsOneWidget);

      // Check Strict Policy explanation
      await tester.scrollUntilVisible(
        find.text('Strict Missed-Day Policy'),
        150.0,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Strict Missed-Day Policy'), findsOneWidget);

      // Scroll to reveal 30-Day Calendar Grid
      await tester.scrollUntilVisible(
        find.byKey(const Key('challenge_calendar_grid')),
        250.0,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('challenge_calendar_grid')), findsOneWidget);
      expect(find.byKey(const Key('calendar_day_8')), findsOneWidget);
    });

    testWidgets('Missed day scenario displays strict failure warning card', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: OngoingChallengePage(
            challengeId: 'test-challenge-123',
            showSimulationControls: true,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Drag scenario horizontal list to make "Missed Day" chip visible
      await tester.drag(find.text('Target Met'), const Offset(-150, 0));
      await tester.pumpAndSettle();

      // Tap scenario chip "Missed Day"
      await tester.tap(find.byKey(const Key('scenario_missedDay')));
      await tester.pumpAndSettle();

      // Verify missed day warning card renders
      await tester.scrollUntilVisible(
        find.byKey(const Key('missed_day_alert_card')),
        150.0,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('missed_day_alert_card')), findsOneWidget);
      expect(find.textContaining('Challenge Notice: Strict Policy Triggered'), findsOneWidget);
      expect(find.textContaining('Day 4 missed the 10,000-step target'), findsOneWidget);
    });

    testWidgets('Simulating steps updates today progress and displays target achieved', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: OngoingChallengePage(
            challengeId: 'test-challenge-123',
            showSimulationControls: true,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Drag list up to center simulate button
      await tester.drag(find.byType(ListView), const Offset(0, -200));
      await tester.pumpAndSettle();

      // Tap Complete Today (10k)
      await tester.tap(find.byKey(const Key('simulate_complete_today_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('10,000'), findsOneWidget);
      expect(find.byKey(const Key('target_achieved_alert_card')), findsOneWidget);
      expect(find.textContaining('Target achieved for today!'), findsOneWidget);
    });

    testWidgets('Phase 2 acceptance routes directly to OngoingChallengePage', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);

      final template = ChallengeMockService.flagship30DayStepChallenge;

      await tester.pumpWidget(
        MaterialApp(
          home: ChallengeAcceptancePage(
            template: template,
            initialIsSolo: true,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Confirm Acceptance
      await tester.tap(find.byKey(const Key('confirm_acceptance_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Tap Go To Ongoing Dashboard
      await tester.tap(find.byKey(const Key('go_to_ongoing_dashboard_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Successfully reaches OngoingChallengePage!
      expect(find.byType(OngoingChallengePage), findsOneWidget);
      expect(find.text('30-Day 10,000 Steps Challenge'), findsOneWidget);
    });
  });
}
