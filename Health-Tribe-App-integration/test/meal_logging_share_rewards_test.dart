import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/features/rewards/widgets/coins_earned_celebration_sheet.dart';
import 'package:health_tribe_app/features/nutrition/presentation/widgets/meal_share_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CoinsEarnedCelebrationSheet Tests', () {
    testWidgets('renders celebratory copy with coins and reason', (tester) async {
      bool actionTriggered = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CoinsEarnedCelebrationSheet(
              coins: 5,
              reason: 'joining this challenge',
              primaryActionLabel: 'View Challenge',
              onPrimaryAction: () => actionTriggered = true,
            ),
          ),
        ),
      );

      expect(
        find.text('You have earned 5 coins by\njoining this challenge'),
        findsOneWidget,
      );
      expect(find.text('View Challenge'), findsOneWidget);

      await tester.tap(find.text('View Challenge'));
      await tester.pump();
      expect(actionTriggered, isTrue);
    });
  });

  group('MealShareSheet Tests', () {
    testWidgets('renders all 4 sharing destinations and social proof', (tester) async {
      final fakeImage = File('fake_food.png');

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: MealShareSheet(
                imageFile: fakeImage,
                foodName: 'Avocado Toast',
                calories: 342,
                protein: 12,
                carbs: 28,
                fat: 21,
                fiber: 10,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Post & Earn Rewards'), findsOneWidget);
      expect(find.text('Your friends are already using this feature'), findsOneWidget);
      expect(find.text('Share now'), findsOneWidget);
      expect(find.text('Post on wall'), findsOneWidget);
      expect(find.text('Challenge Board'), findsOneWidget);
      expect(find.text('Post as Story'), findsOneWidget);
      expect(find.text('Copy link'), findsOneWidget);
    });
  });
}
