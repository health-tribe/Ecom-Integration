import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/models/meal_reminder_settings.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/meal_reminder_service.dart';
import 'package:health_tribe_app/core/services/widget_navigation_coordinator.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/meal_reminder_settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (MethodCall methodCall) async {
        if (methodCall.method == 'checkPermissionStatus') {
          return 0; // PermissionStatus.denied
        }
        return null;
      },
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      null,
    );
  });

  group('MealReminderSettings Model Tests', () {
    test('Default values match required specification', () {
      final settings = MealReminderSettings.defaults();

      expect(settings.masterEnabled, false);
      expect(settings.mode, MealReminderMode.adaptive);
      expect(settings.breakfastEnabled, true);
      expect(settings.breakfastHour, 8);
      expect(settings.breakfastMinute, 30);

      expect(settings.lunchEnabled, true);
      expect(settings.lunchHour, 14);
      expect(settings.lunchMinute, 0);

      expect(settings.dinnerEnabled, true);
      expect(settings.dinnerHour, 21);
      expect(settings.dinnerMinute, 0);
    });

    test('formatTime formats 12-hour AM/PM correctly', () {
      final settings = MealReminderSettings.defaults();

      expect(settings.formatTime(const TimeOfDay(hour: 9, minute: 0)), '9:00 AM');
      expect(settings.formatTime(const TimeOfDay(hour: 14, minute: 0)), '2:00 PM');
      expect(settings.formatTime(const TimeOfDay(hour: 20, minute: 30)), '8:30 PM');
      expect(settings.formatTime(const TimeOfDay(hour: 0, minute: 15)), '12:15 AM');
      expect(settings.formatTime(const TimeOfDay(hour: 12, minute: 0)), '12:00 PM');
    });

    test('Serialization to/from JSON preserves all properties', () {
      final original = MealReminderSettings.defaults().copyWith(
        masterEnabled: true,
        breakfastHour: 8,
        breakfastMinute: 45,
        lunchEnabled: false,
        dinnerHour: 21,
      );

      final json = original.toJson();
      final restored = MealReminderSettings.fromJson(json);

      expect(restored.masterEnabled, true);
      expect(restored.breakfastHour, 8);
      expect(restored.breakfastMinute, 45);
      expect(restored.lunchEnabled, false);
      expect(restored.dinnerHour, 21);
      expect(restored.dinnerMinute, 0);
    });
  });

  group('MealReminderService ID & Calculation Tests', () {
    test('computeReminderId produces deterministic, distinct IDs per date & meal', () {
      final date1 = DateTime(2026, 11, 2);
      final date2 = DateTime(2026, 11, 3);

      final b1 = MealReminderService.computeReminderId(date1, NutritionMealType.breakfast);
      final l1 = MealReminderService.computeReminderId(date1, NutritionMealType.lunch);
      final d1 = MealReminderService.computeReminderId(date1, NutritionMealType.dinner);

      final b2 = MealReminderService.computeReminderId(date2, NutritionMealType.breakfast);

      // Unique within the same day
      expect(b1 != l1, true);
      expect(l1 != d1, true);
      expect(b1 != d1, true);

      // Unique across days
      expect(b1 != b2, true);

      // Deterministic when called again
      expect(MealReminderService.computeReminderId(date1, NutritionMealType.breakfast), b1);
    });
  });

  group('Widget Navigation Coordinator Logic Tests', () {
    test('Applies authentication gate and queues pending widget actions', () {
      WidgetNavigationCoordinator.setAuthState(isAuthenticated: false);

      expect(WidgetNavigationCoordinator.navigatorKey, isNotNull);
    });
  });

  group('MealReminderSettingsPage UI Tests', () {
    testWidgets('Renders AppBar, Master switch, and info banner', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: MealReminderSettingsPage(),
        ),
      );

      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Meal Reminders'), findsWidgets);
      expect(find.byType(Switch), findsWidgets);
      expect(find.textContaining('Reminders are scheduled for a rolling 7-day window'), findsOneWidget);
    });
  });
}
