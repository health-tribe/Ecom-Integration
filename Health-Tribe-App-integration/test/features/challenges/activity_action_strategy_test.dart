import 'package:flutter/widgets.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_models.dart';
import 'package:health_tribe_app/features/challenges/presentation/actions/activity_action_strategy.dart';

OfficialChallengeActivityProgress _activity({
  String code = 'ACT',
  String sourceType = 'NUTRITION_DIARY',
  String targetUnit = 'meals',
  bool isRequired = true,
  bool isCompleted = false,
  String? actionLabel,
}) {
  return OfficialChallengeActivityProgress(
    activityCode: code,
    displayName: code,
    activityName: code,
    sourceType: sourceType,
    targetValue: 2,
    achievedValue: isCompleted ? 2 : 0,
    currentValue: isCompleted ? 2 : 0,
    remainingValue: isCompleted ? 0 : 2,
    targetUnit: targetUnit,
    progressPercentage: isCompleted ? 100 : 0,
    isCompleted: isCompleted,
    status: isCompleted ? 'COMPLETED' : 'PENDING',
    isRequired: isRequired,
    actionLabel: actionLabel,
  );
}

void main() {
  group('ActivityActionRegistry', () {
    final registry = ActivityActionRegistry.defaults();

    testWidgets('opens the configured meal slot and refreshes after saving', (tester) async {
      late BuildContext context;
      await tester.pumpWidget(Builder(builder: (value) {
        context = value;
        return const SizedBox();
      }));
      final calls = <Object>[];
      await registry.execute(
        ActivityActionContext(
          context: context,
          challengeId: 'challenge',
          onLaunchMealCamera: (meal) async { calls.add(meal); },
          onSyncSteps: () async {},
          onManualCheckIn: (_) async {},
          onRefresh: () async { calls.add('refresh'); },
        ),
        OfficialChallengeActivityProgress.fromJson({
          'activity_code': 'MEAL',
          'source_type': 'NUTRITION_DIARY',
          'action_parameters': {'meal_slot': 'dinner'},
        }),
      );
      expect(calls, [NutritionMealType.dinner, 'refresh']);
    });

    test('resolves nutrition labels dynamically by targetUnit', () {
      expect(
        registry.resolveLabel(_activity(sourceType: 'NUTRITION_DIARY', targetUnit: 'meals')),
        'Track Meal',
      );
      expect(
        registry.resolveLabel(_activity(sourceType: 'NUTRITION_DIARY', targetUnit: 'kcal')),
        'Log Calories',
      );
      expect(
        registry.resolveLabel(_activity(sourceType: 'NUTRITION_SCAN', targetUnit: 'g')),
        'Log Nutrition',
      );
    });

    test('respects priority chain: completed > backend override > strategy > fallback', () {
      expect(
        registry.resolveLabel(
          _activity(isCompleted: true, actionLabel: 'Custom CTA'),
        ),
        'Done',
      );
      expect(
        registry.resolveLabel(
          _activity(sourceType: 'NUTRITION_DIARY', actionLabel: 'Snap Lunch'),
        ),
        'Snap Lunch',
      );
      expect(
        registry.resolveLabel(_activity(sourceType: 'STEP_COUNT', targetUnit: 'steps')),
        'Sync Steps',
      );
      expect(
        registry.resolveLabel(_activity(sourceType: 'STORY')),
        'Post Story',
      );
      expect(
        registry.resolveLabel(_activity(sourceType: 'MANUAL')),
        'Check In',
      );
      expect(
        registry.resolveLabel(_activity(sourceType: 'UNKNOWN_SOURCE')),
        'Refresh',
      );
    });

    test('partitions activities in one pass and detects shared nutrition tracker', () {
      final mealRequired = _activity(
        code: 'MEALS',
        sourceType: 'NUTRITION_DIARY',
        targetUnit: 'meals',
        isRequired: true,
      );
      final kcalOptional = _activity(
        code: 'KCAL',
        sourceType: 'NUTRITION_SCAN',
        targetUnit: 'kcal',
        isRequired: false,
      );
      final stepsOptional = _activity(
        code: 'STEPS',
        sourceType: 'STEP_COUNT',
        targetUnit: 'steps',
        isRequired: false,
      );

      final result = registry.partition([mealRequired, kcalOptional, stepsOptional]);

      expect(result.requiredActivities, [mealRequired]);
      expect(result.optionalActivities, [kcalOptional, stepsOptional]);
      expect(result.requiredTrackerGroups, {'NUTRITION'});

      expect(
        registry.sharedTrackerHintFor(kcalOptional, result.requiredTrackerGroups),
        'Updates automatically when you track a meal',
      );
      expect(
        registry.sharedTrackerHintFor(stepsOptional, result.requiredTrackerGroups),
        isNull,
      );
      expect(
        registry.sharedTrackerHintFor(mealRequired, result.requiredTrackerGroups),
        isNull,
      );
    });

    test('parses optional action_label / cta_label from backend JSON', () {
      final fromActionLabel = OfficialChallengeActivityProgress.fromJson({
        'activity_code': 'MEALS',
        'source_type': 'NUTRITION_DIARY',
        'target_value': 2,
        'target_unit': 'meals',
        'action_label': 'Log Dinner',
      });
      expect(fromActionLabel.actionLabel, 'Log Dinner');

      final fromCtaLabel = OfficialChallengeActivityProgress.fromJson({
        'activity_code': 'MEALS',
        'source_type': 'NUTRITION_DIARY',
        'target_value': 2,
        'target_unit': 'meals',
        'cta_label': 'Scan Food',
      });
      expect(fromCtaLabel.actionLabel, 'Scan Food');
    });
  });
}
