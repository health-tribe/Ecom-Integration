import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';
import 'package:health_tribe_app/features/stories/presentation/widgets/challenge_details_drawer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('hive_challenge_mapping_test_');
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

  group('Challenge Story Dynamic Mapping Tests', () {
    testWidgets('ChallengeDetailsDrawer displays 7 Day Running exact words and sentences', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ChallengeDetailsDrawer(
                challengeTitle: '7 Days Running',
                challengeId: 'mock-7-day-running',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Title mapped
      expect(find.text('7 Day Running'), findsOneWidget);
      // Dynamic description from current ChallengeDetailsDrawer contract
      expect(
        find.textContaining(
          'Join our 7 Days Running Challenge! Each day, push your limits to build endurance and achieve your fitness goals.',
        ),
        findsOneWidget,
      );
      // Creator card
      expect(find.text('CREATED BY'), findsOneWidget);
      expect(find.text('HEALTH TRIBE'), findsOneWidget);
      expect(find.text('View'), findsOneWidget);
      // Participants header
      expect(find.text('Participants'), findsOneWidget);
      expect(find.text('0 Joined'), findsOneWidget);
      // Join challenge button
      expect(find.text('Join Challenge'), findsOneWidget);
    });

    testWidgets('ChallengeDetailsDrawer maps Snap Meal with KLIK dynamic title, description, and participant count', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ChallengeDetailsDrawer(
                challengeTitle: 'Snap Meal with KLIK',
                challengeId: 'challenge_klik_meal_1',
                description: 'Try KLIK AI camera and snap a photo of your meal.',
                participantsCount: 25,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Title mapped
      expect(find.text('Snap Meal with KLIK'), findsOneWidget);
      expect(
        find.textContaining('Try KLIK AI camera and snap a photo of your meal.'),
        findsOneWidget,
      );
      expect(find.text('25 Joined'), findsOneWidget);
      expect(find.text('Join Challenge'), findsOneWidget);
    });

    testWidgets('ChallengeDetailsDrawer maps 30-Day Step Challenge dynamic title and fallback copy', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ChallengeDetailsDrawer(
                challengeTitle: '30-Day 10,000 Steps Challenge',
                challengeId: 'flagship-30-day-10k-steps',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Title mapped
      expect(find.text('30-Day 10,000 Steps Challenge'), findsOneWidget);
      expect(
        find.textContaining(
          'Join our 30-Day 10,000 Steps Challenge Challenge! Each day, push your limits to build endurance and achieve your fitness goals.',
        ),
        findsOneWidget,
      );
      expect(find.text('Join Challenge'), findsOneWidget);
    });
  });
}
