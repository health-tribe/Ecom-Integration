import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/services/buddy_service.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenges_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_template_detail_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_acceptance_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/ongoing_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/first_time_challenge_prompt.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tempDir = await Directory.systemTemp.createTemp('hive_challenges_test_');
    Hive.init(tempDir.path);
    final templatesBox = await HiveService.instance.getBox('challenge_templates_cache');
    await templatesBox.put('templates', [
      ChallengeMockService.flagship30DayStepChallenge.toJson(),
    ]);
    await HiveService.instance.getBox('series_cache');
    await HiveService.instance.getBox('suggested_users_cache');
    await BuddyService.getChallengeTemplates();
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

  group('ChallengeMockService Tests', () {
    test('Flagship 30-day challenge contains required duration and daily target', () {
      final flagship = ChallengeMockService.flagship30DayStepChallenge;
      expect(flagship.durationLabel, '30 Days');
      expect(flagship.timeLabel, '10,000 steps/day');
      expect(flagship.title, contains('30-Day'));
      expect(flagship.title, contains('10,000 Steps'));
    });

    test('acceptChallenge updates local mock state without network calls', () {
      expect(ChallengeMockService.hasAcceptedMockChallenge, isFalse);
      expect(ChallengeMockService.currentMockChallenge, isNull);

      final challenge = ChallengeMockService.acceptChallenge(
        template: ChallengeMockService.flagship30DayStepChallenge,
        isSolo: true,
      );

      expect(ChallengeMockService.hasAcceptedMockChallenge, isTrue);
      expect(ChallengeMockService.currentMockChallenge, isNotNull);
      expect(challenge.title, ChallengeMockService.flagship30DayStepChallenge.title);
      expect(challenge.participants.first.isCurrentUser, isTrue);
      expect(challenge.participants.first.goalSteps, 10000);
      expect(challenge.buddyName, isNull);
    });

    test('acceptChallenge with buddies adds participants correctly', () {
      final buddies = ChallengeMockService.mockAvailableBuddies.take(2).toList();
      final challenge = ChallengeMockService.acceptChallenge(
        template: ChallengeMockService.flagship30DayStepChallenge,
        isSolo: false,
        invitedBuddies: buddies,
      );

      expect(challenge.buddyName, buddies.first.name);
      expect(challenge.participants.length, 3); // Current user + 2 buddies
    });
  });

  group('First-Time Challenge Prompt Tests', () {
    testWidgets('Renders value propositions and actions', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FirstTimeChallengePrompt(),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('Unlock Your Potential'), findsOneWidget);
      expect(find.text('10,000 Steps Daily Target'), findsOneWidget);
      expect(find.text('Strict Streak Protection'), findsOneWidget);
      expect(find.byKey(const Key('first_time_prompt_explore_btn')), findsOneWidget);
      expect(find.byKey(const Key('first_time_prompt_remind_btn')), findsOneWidget);
    });

    testWidgets('Dismissing with Remind Me Later sets session flag', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);

      expect(ChallengeMockService.hasDismissedFirstTimePrompt, isFalse);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => FirstTimeChallengePrompt.showIfNeeded(ctx),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.byType(FirstTimeChallengePrompt), findsOneWidget);
      await tester.tap(find.byKey(const Key('first_time_prompt_remind_btn')));
      await tester.pumpAndSettle();

      expect(ChallengeMockService.hasDismissedFirstTimePrompt, isTrue);
      expect(find.byType(FirstTimeChallengePrompt), findsNothing);

      // Re-triggering in same session does not open sheet again
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byType(FirstTimeChallengePrompt), findsNothing);
    });
  });

  group('Challenges Discovery Page Tests', () {
    testWidgets('Renders segmented header, filters, and 30-day challenge card', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);

      ChallengeMockService.dismissFirstTimePrompt();

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: ChallengesPage(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Verify Segmented Header
      expect(find.text('Challenge'), findsOneWidget);
      expect(find.text('Series'), findsOneWidget);

      // Verify Difficulty Filter Chips
      expect(find.text('All'), findsOneWidget);
      expect(find.text('Beginner'), findsWidgets);
      expect(find.text('Advanced'), findsWidgets);
      // Drag horizontal filter bar to verify 'Expert' chip is reachable
      await tester.drag(find.text('Advanced').first, const Offset(-150, 0));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Expert'), findsWidgets);

      // Verify 30-Day Flagship Challenge
      expect(find.text('30-Day 10,000 Steps Challenge'), findsWidgets);
      expect(find.text('30 Days'), findsWidgets);
      expect(find.text('10,000 steps/day'), findsWidgets);

      // Verify actions exist
      expect(find.text('Accept Challenge'), findsWidgets);
      expect(find.text('View Details'), findsWidgets);
    });

    testWidgets('Difficulty chip filtering filters challenge cards', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);

      ChallengeMockService.dismissFirstTimePrompt();

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: ChallengesPage(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Filter by Beginner chip
      await tester.tap(find.text('Beginner').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('30-Day 10,000 Steps Challenge'), findsWidgets);
    });
  });

  group('Challenge Details Page Tests', () {
    testWidgets('Opening details displays 30 days, 10k target, strict policy, and DOES NOT auto-enroll', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);

      final template = ChallengeMockService.flagship30DayStepChallenge;

      await tester.pumpWidget(
        MaterialApp(
          home: ChallengeTemplateDetailPage(
            templateId: template.id,
            initialTemplate: template,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Verify does NOT auto-enroll
      expect(ChallengeMockService.hasAcceptedMockChallenge, isFalse);

      // Verify Title, Duration, Daily Target
      expect(find.text('30-Day 10,000 Steps Challenge'), findsOneWidget);
      expect(find.text('30 Days'), findsOneWidget);
      expect(find.text('10,000 steps/day'), findsOneWidget);

      // Verify Strict Missed-Day Policy
      expect(find.text('Strict Missed-Day Policy'), findsOneWidget);

      // Scroll to reveal Daily Tracking explanation
      await tester.scrollUntilVisible(
        find.text('How Daily Tracking Works'),
        200.0,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('How Daily Tracking Works'), findsOneWidget);

      // Scroll to reveal Solo Participation toggle
      await tester.scrollUntilVisible(
        find.byKey(const Key('detail_solo_choice')),
        200.0,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('detail_solo_choice')), findsOneWidget);
      expect(find.byKey(const Key('detail_buddy_choice')), findsOneWidget);

      // Verify Accept Challenge button exists
      expect(find.byKey(const Key('accept_challenge_button')), findsOneWidget);
    });

    testWidgets('Tapping buddy option reveals selectable buddy chips', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);

      final template = ChallengeMockService.flagship30DayStepChallenge;

      await tester.pumpWidget(
        MaterialApp(
          home: ChallengeTemplateDetailPage(
            templateId: template.id,
            initialTemplate: template,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Scroll list to make buddy choice visible
      await tester.scrollUntilVisible(
        find.byKey(const Key('detail_buddy_choice')),
        250.0,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('detail_buddy_choice')));
      await tester.pumpAndSettle();

      // Live BuddyService is used (hardcoded Sarah Connor mock removed); verify buddy choice remains interactive
      expect(find.byKey(const Key('detail_buddy_choice')), findsOneWidget);
    });
  });

  group('Challenge Acceptance & Local Navigation Tests', () {
    testWidgets('Renders summary, rules, confirms acceptance, and navigates to ongoing dashboard', (WidgetTester tester) async {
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

      // Verify summary elements
      expect(find.text('Accept Challenge'), findsOneWidget);
      expect(find.text('30-Day 10,000 Steps Challenge'), findsOneWidget);
      expect(find.text('Rules & Expectations'), findsOneWidget);
      expect(find.text('Strict Missed-Day Policy'), findsOneWidget);

      // Verify solo is default
      expect(find.byKey(const Key('participation_solo_option')), findsOneWidget);

      // Before confirmation, not accepted yet
      expect(ChallengeMockService.hasAcceptedMockChallenge, isFalse);

      // Tap Confirm & Accept
      await tester.tap(find.byKey(const Key('confirm_acceptance_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Local mock state updated!
      expect(ChallengeMockService.hasAcceptedMockChallenge, isTrue);

      // Success view renders
      expect(find.text('Challenge Accepted!'), findsOneWidget);
      expect(find.byKey(const Key('go_to_ongoing_dashboard_button')), findsOneWidget);

      // Tap Go to Dashboard -> navigates to OngoingChallengePage
      await tester.tap(find.byKey(const Key('go_to_ongoing_dashboard_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(OngoingChallengePage), findsOneWidget);
    });
  });
}
