import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_widget_config.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/widget_setup_screen.dart';
import 'package:health_tribe_app/features/challenges/providers/widget_setup_provider.dart';

void main() {
  const runningChallenge = DiscoverChallenge(
    id: 'local_run_your_way',
    title: 'Run your way',
    description: 'Run 15 km in 10 days.',
    category: 'Challenge',
    tags: ['Running', 'Fitness'],
    participantCount: 0,
    assetPath: 'assets/images/run.svg',
    duration: '10 days',
    goalValue: '15',
    goalUnit: 'km',
  );

  const mealChallenge = DiscoverChallenge(
    id: 'local_klik_your_meal',
    title: 'KliK Your Meal',
    description: 'Log a meal each day for 30 days.',
    category: 'Nutrition',
    tags: ['Meal', 'KliK', 'Nutrition'],
    participantCount: 0,
    assetPath: 'assets/images/klik_challenge.png',
    duration: '30 days',
    goalValue: '3',
    goalUnit: 'meals',
  );

  group('ChallengeWidgetConfig.fromChallenge', () {
    test('resolves running challenge config dynamically', () {
      final config = ChallengeWidgetConfig.fromChallenge(
        runningChallenge,
        currentValue: 3,
        currentDay: 4,
      );

      expect(config.kind, ChallengeWidgetKind.running);
      expect(config.metricHeadline, '3/15 km');
      expect(config.totalDays, 10);
      expect(config.currentDay, 4);
      expect(config.mascotAsset, 'assets/images/run_your_way_widget_mascot.png');
      expect(
        config.androidProviderName,
        'com.healthtribe.app.RunYourWayWidgetProvider',
      );
      expect(config.visibleDayNumbers, [3, 4, 5, 6, 7, 8, 9]);
    });

    test('resolves meal challenge config dynamically', () {
      final config = ChallengeWidgetConfig.fromChallenge(
        mealChallenge,
        currentValue: 1,
        currentDay: 2,
      );

      expect(config.kind, ChallengeWidgetKind.meal);
      expect(config.metricHeadline, '1/30 days');
      expect(config.totalDays, 30);
      expect(config.mascotAsset, 'assets/images/new_nutrition_character.svg');
      expect(
        config.androidProviderName,
        'com.healthtribe.app.KlikMealWidgetProvider',
      );
      expect(config.iosWidgetKind, 'HealthTribeNutritionWidget');
    });
  });

  group('WidgetSetupNotifier', () {
    test('advances through 3 iOS steps and marks added', () {
      final notifier = WidgetSetupNotifier(
        const WidgetSetupArgs(
          challenge: runningChallenge,
          platformOverride: TargetPlatform.iOS,
        ),
      );

      expect(notifier.state.isIos, isTrue);
      expect(notifier.state.currentStep, 0);
      expect(notifier.state.isAdded, isFalse);

      notifier.nextStep();
      expect(notifier.state.currentStep, 1);

      notifier.nextStep();
      expect(notifier.state.currentStep, 2);

      notifier.previousStep();
      expect(notifier.state.currentStep, 1);

      notifier.nextStep();
      notifier.nextStep();
      expect(notifier.state.isAdded, isTrue);
    });
  });

  group('WidgetSetupScreen', () {
    testWidgets('renders iOS 3-step guide and navigates Next -> Done', (
      tester,
    ) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: WidgetSetupScreen(
              args: WidgetSetupArgs(
                challenge: runningChallenge,
                currentValue: 3,
                currentDay: 4,
                platformOverride: TargetPlatform.iOS,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Widget setup'), findsOneWidget);
      expect(find.text('Press and hold'), findsNWidgets(2));
      expect(find.text('Next'), findsOneWidget);

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Open the widget picker'), findsOneWidget);

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Add Challenge Streak'), findsOneWidget);
      expect(find.text('3/15 km'), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);
    });

    testWidgets('recognizes the short Android widget provider name', (
      tester,
    ) async {
      const channel = MethodChannel('home_widget');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var pinRequested = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'isRequestPinWidgetSupported':
            return true;
          case 'requestPinWidget':
            expect(
              (call.arguments as Map)['qualifiedAndroidName'],
              'com.healthtribe.app.KlikMealWidgetProvider',
            );
            pinRequested = true;
            return null;
          case 'getInstalledWidgets':
            return pinRequested
                ? [
                    {'androidWidgetId': 13, 'androidClassName': '.KlikMealWidgetProvider'},
                  ]
                : [];
          default:
            throw MissingPluginException();
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: WidgetSetupScreen(
              args: WidgetSetupArgs(
                challenge: mealChallenge,
                platformOverride: TargetPlatform.android,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Add widget'));
      await tester.pump();
      expect(pinRequested, isTrue);
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pumpAndSettle();
      expect(find.text('Widget added'), findsOneWidget);
    });

    testWidgets('renders Android 1-tap screen for Meal challenge', (
      tester,
    ) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: WidgetSetupScreen(
              args: WidgetSetupArgs(
                challenge: mealChallenge,
                currentValue: 1,
                currentDay: 1,
                platformOverride: TargetPlatform.android,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Add your widget in one tap'), findsOneWidget);
      expect(find.text('1/30 days'), findsOneWidget);
      expect(find.text('Add widget'), findsOneWidget);
    });
  });
}
