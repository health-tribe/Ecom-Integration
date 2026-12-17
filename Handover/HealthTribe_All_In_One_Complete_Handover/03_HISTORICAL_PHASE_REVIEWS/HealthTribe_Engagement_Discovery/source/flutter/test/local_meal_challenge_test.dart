import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:health_tribe_app/features/challenges/presentation/screens/local_meal_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/services/local_meal_challenge_store.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'offer and quick tap do not join, holding opens the first meal sheet',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(393, 852));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [walletAccountProvider.overrideWithValue('meal-tester')],
          child: const MaterialApp(
            home: LocalMealChallengePage(accountId: 'meal-tester'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('View Offer'));
      await tester.tap(find.text('View Offer'));
      await tester.pumpAndSettle();
      expect(find.text('How to Earn Reward'), findsOneWidget);
      expect(find.text('HT rewards · Earn Gold Coins'), findsOneWidget);
      expect(
        (await LocalMealChallengeStore('meal-tester').load()).joined,
        isFalse,
      );
      await tester.tap(find.text('Hide Offer'));
      await tester.pumpAndSettle();

      final hold = find.byKey(const ValueKey('local_meal_hold'));
      await tester.tap(hold);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Start your first meal'), findsNothing);

      final gesture = await tester.startGesture(tester.getCenter(hold));
      await tester.pump(const Duration(milliseconds: 110));
      await tester.pump(const Duration(milliseconds: 850));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('Add to Home screen'), findsNothing);
      expect(find.text('Start your first meal'), findsOneWidget);
      expect(
        (await LocalMealChallengeStore('meal-tester').load()).joined,
        isTrue,
      );
    },
  );

  test('invalid records cannot overwrite saved meal history', () async {
    const key = 'local_meal_challenge_v1_broken';
    SharedPreferences.setMockInitialValues({key: '{"days":"bad"}'});
    final store = LocalMealChallengeStore('broken');
    await expectLater(store.join(), throwsFormatException);
    expect((await SharedPreferences.getInstance()).getString(key), '{"days":"bad"}');
    final empty = LocalMealChallengeStore('empty');
    await empty.join();
    await expectLater(empty.saveSelfie(0, File('unused')), throwsStateError);
  });

  testWidgets('today’s meal opens from its timeline thumbnail', (tester) async {
    await tester.binding.setSurfaceSize(const Size(393, 852));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final progress = LocalMealChallengeProgress(
      joined: true,
      days: [
        LocalMealDay(
          date: LocalMealChallengeProgress.dateKey(DateTime.now()),
          meal: 'Breakfast',
          foodName: 'Avocado toast',
          itemCount: 2,
          calories: 360,
          mealPhoto: 'meal-photo.jpg',
          protein: 12,
          carbs: 28,
          fat: 21,
          fiber: 10,
        ),
      ],
    );
    SharedPreferences.setMockInitialValues({
      'local_meal_challenge_v1_meal-tester': jsonEncode(progress.toJson()),
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [walletAccountProvider.overrideWithValue('meal-tester')],
        child: const MaterialApp(
          home: LocalMealChallengePage(accountId: 'meal-tester'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Add to Home screen'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();

    expect(find.text('View today’s meal'), findsNothing);
    final thumbnail = find.descendant(
      of: find.byKey(const ValueKey('local_meal_day_1')),
      matching: find.byType(Image),
    );
    await tester.ensureVisible(thumbnail);
    await tester.pumpAndSettle();
    await tester.tap(thumbnail);
    await tester.pumpAndSettle();

    expect(find.text('Previous meals'), findsOneWidget);
    expect(find.text('Day 1 · Breakfast'), findsOneWidget);

    final photo = find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.label == 'View Meal photo',
    );
    await tester.ensureVisible(photo);
    await tester.tap(photo);
    await tester.pumpAndSettle();
    expect(find.text('Meal photo'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.text('Protein'), findsOneWidget);
    expect(find.text('12 g'), findsOneWidget);
    expect(find.text('Carbs'), findsOneWidget);
    expect(find.text('28 g'), findsOneWidget);
    expect(find.text('Fat'), findsOneWidget);
    expect(find.text('21 g'), findsOneWidget);
    expect(find.text('Fiber'), findsOneWidget);
    expect(find.text('10 g'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Previous meals'), findsOneWidget);
  });

  test(
    'restores meals and selfies, limits credit to one meal per day and caps cashback',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'meal-challenge-test',
      );
      addTearDown(() async => folder.delete(recursive: true));
      final photo = await File('${folder.path}/photo').writeAsBytes([1, 2, 3]);
      final store = LocalMealChallengeStore(
        'account-a',
        supportDirectory: () async => folder,
      );
      await store.join();

      Future<LocalMealChallengeProgress> logMeal(DateTime date) =>
          store.saveMeal(
            photo: photo,
            date: date,
            meal: 'Breakfast',
            foodName: 'Avocado toast',
            itemCount: 2,
            calories: 360,
          );

      for (var i = 0; i < 30; i++) {
        final today = DateTime(2026, 1, i + 1);
        final logged = await logMeal(today);
        expect(logged.days.length, i + 1);
        if (i < 8) await store.saveSelfie(i, photo);
        if (i == 0) {
          await expectLater(
            logMeal(today.add(const Duration(hours: 8))),
            throwsStateError,
          );
          final retry = await store.saveSelfie(i, photo);
          expect(retry.selfieCount, 1);
        }
      }

      final saved = await LocalMealChallengeStore('account-a').load();
      expect(saved.complete, isTrue);
      expect(saved.goldCoins, 84);
      expect(saved.earnedSelfieCashback, 300);
      expect(saved.availableCashback, 500);
      expect(saved.selfieCashbackForDay(0), 50);
      expect(saved.selfieCashbackForDay(6), 0);
      expect(saved.days.first.foodName, 'Avocado toast');
      expect(await File(saved.days.first.mealPhoto).exists(), isTrue);
      expect(await File(saved.days.first.selfiePhoto!).exists(), isTrue);
      expect(
        (await LocalMealChallengeStore('account-b').load()).joined,
        isFalse,
      );
    },
  );
}
