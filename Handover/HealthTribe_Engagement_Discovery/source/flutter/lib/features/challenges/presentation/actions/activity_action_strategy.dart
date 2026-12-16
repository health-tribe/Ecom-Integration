import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_models.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/full_camera_screen.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/create_story_page.dart';

/// Encapsulates the dependencies needed by an [ActivityActionStrategy] to execute
/// a check-in action without coupling strategies directly to widget state.
class ActivityActionContext {
  final BuildContext context;
  final String challengeId;
  final Future<void> Function(NutritionMealType mealType)? onLaunchMealCamera;
  final Future<void> Function() onSyncSteps;
  final Future<void> Function(String activityCode) onManualCheckIn;
  final Future<void> Function() onRefresh;

  const ActivityActionContext({
    required this.context,
    required this.challengeId,
    this.onLaunchMealCamera,
    required this.onSyncSteps,
    required this.onManualCheckIn,
    required this.onRefresh,
  });
}

/// Strategy abstraction for challenge activity CTA labels and execution flows.
abstract class ActivityActionStrategy {
  const ActivityActionStrategy();

  /// Canonical tracker group used to detect when multiple activities
  /// (e.g. `NUTRITION_DIARY` and `NUTRITION_SCAN`) are fulfilled by the same action.
  String get trackerGroup;

  /// Optional helper hint shown when an optional activity shares its tracker
  /// with a required activity on the same day.
  String? get sharedSourceHint => null;

  /// Resolves the action button label for [activity].
  String resolveLabel(OfficialChallengeActivityProgress activity);

  /// Runs the action associated with [activity].
  Future<void> execute(
    ActivityActionContext actionContext,
    OfficialChallengeActivityProgress activity,
  );
}

class NutritionActionStrategy extends ActivityActionStrategy {
  const NutritionActionStrategy();

  static const Map<String, String> _unitLabelMap = {
    'kcal': 'Log Calories',
    'cal': 'Log Calories',
    'calories': 'Log Calories',
    'meal': 'Track Meal',
    'meals': 'Track Meal',
    'g': 'Log Nutrition',
    'gram': 'Log Nutrition',
    'grams': 'Log Nutrition',
    'protein': 'Log Nutrition',
    'carbs': 'Log Nutrition',
    'fat': 'Log Nutrition',
    'ml': 'Log Water',
    'l': 'Log Water',
    'water': 'Log Water',
  };

  @override
  String get trackerGroup => 'NUTRITION';

  @override
  String get sharedSourceHint => 'Updates automatically when you track a meal';

  @override
  String resolveLabel(OfficialChallengeActivityProgress activity) {
    final normalizedUnit = activity.targetUnit.trim().toLowerCase();
    return _unitLabelMap[normalizedUnit] ?? 'Track Meal';
  }

  @override
  Future<void> execute(
    ActivityActionContext actionContext,
    OfficialChallengeActivityProgress activity,
  ) async {
    final meal = NutritionMealType.values.asNameMap()[activity.mealSlot] ??
        NutritionMealType.lunch;
    if (actionContext.onLaunchMealCamera != null) {
      await actionContext.onLaunchMealCamera!(meal);
    } else {
      await Navigator.of(actionContext.context).push<bool>(
        MaterialPageRoute(
          builder: (_) => FullCameraScreen(
            initToHealth: false,
            initialMealType: meal,
            returnOnMealLogged: true,
            activeChallengeId: actionContext.challengeId,
          ),
        ),
      );
    }
    await actionContext.onRefresh();
  }
}

class StepCountActionStrategy extends ActivityActionStrategy {
  const StepCountActionStrategy();

  @override
  String get trackerGroup => 'STEPS';

  @override
  String get sharedSourceHint => 'Updates automatically when you sync steps';

  @override
  String resolveLabel(OfficialChallengeActivityProgress activity) => 'Sync Steps';

  @override
  Future<void> execute(
    ActivityActionContext actionContext,
    OfficialChallengeActivityProgress activity,
  ) async {
    await actionContext.onSyncSteps();
    await actionContext.onRefresh();
  }
}

class StoryActionStrategy extends ActivityActionStrategy {
  const StoryActionStrategy();

  @override
  String get trackerGroup => 'STORY';

  @override
  String get sharedSourceHint => 'Updates automatically when you post a story';

  @override
  String resolveLabel(OfficialChallengeActivityProgress activity) => 'Post Story';

  @override
  Future<void> execute(
    ActivityActionContext actionContext,
    OfficialChallengeActivityProgress activity,
  ) async {
    await Navigator.push(
      actionContext.context,
      MaterialPageRoute(
        builder: (_) => const CreateStoryPage(),
      ),
    );
    await actionContext.onRefresh();
  }
}

class ManualCheckInStrategy extends ActivityActionStrategy {
  const ManualCheckInStrategy();

  @override
  String get trackerGroup => 'MANUAL';

  @override
  String resolveLabel(OfficialChallengeActivityProgress activity) => 'Check In';

  @override
  Future<void> execute(
    ActivityActionContext actionContext,
    OfficialChallengeActivityProgress activity,
  ) async {
    await actionContext.onManualCheckIn(activity.activityCode);
    await actionContext.onRefresh();
  }
}

class DefaultRefreshStrategy extends ActivityActionStrategy {
  const DefaultRefreshStrategy();

  @override
  String get trackerGroup => 'DEFAULT';

  @override
  String resolveLabel(OfficialChallengeActivityProgress activity) => 'Refresh';

  @override
  Future<void> execute(
    ActivityActionContext actionContext,
    OfficialChallengeActivityProgress activity,
  ) async {
    await actionContext.onRefresh();
  }
}

/// Result of a single-pass O(n) partition of a day's activities.
class ActivityPartitionResult {
  final List<OfficialChallengeActivityProgress> requiredActivities;
  final List<OfficialChallengeActivityProgress> optionalActivities;
  final Set<String> requiredTrackerGroups;

  const ActivityPartitionResult({
    required this.requiredActivities,
    required this.optionalActivities,
    required this.requiredTrackerGroups,
  });
}

/// Registry that resolves [ActivityActionStrategy] instances in O(1) time
/// via a hash map keyed by normalized `sourceType`.
class ActivityActionRegistry {
  static final ActivityActionRegistry instance = ActivityActionRegistry.defaults();

  final Map<String, ActivityActionStrategy> _strategies;
  final ActivityActionStrategy _fallback;

  ActivityActionRegistry({
    required Map<String, ActivityActionStrategy> strategies,
    ActivityActionStrategy fallback = const DefaultRefreshStrategy(),
  })  : _strategies = {
          for (final entry in strategies.entries)
            entry.key.trim().toUpperCase(): entry.value,
        },
        _fallback = fallback;

  factory ActivityActionRegistry.defaults() {
    const nutrition = NutritionActionStrategy();
    return ActivityActionRegistry(
      strategies: const {
        'NUTRITION_DIARY': nutrition,
        'NUTRITION_SCAN': nutrition,
        'STEP_COUNT': StepCountActionStrategy(),
        'STORY': StoryActionStrategy(),
        'MANUAL': ManualCheckInStrategy(),
      },
    );
  }

  /// Registers or overrides a strategy for [sourceType] (Open/Closed Principle).
  void register(String sourceType, ActivityActionStrategy strategy) {
    _strategies[sourceType.trim().toUpperCase()] = strategy;
  }

  ActivityActionStrategy strategyFor(String sourceType) {
    return _strategies[sourceType.trim().toUpperCase()] ?? _fallback;
  }

  /// Priority fallback chain:
  /// 1. Completed state -> 'Done'
  /// 2. Optional backend/admin `actionLabel` override
  /// 3. Strategy label (sourceType + targetUnit -> sourceType default)
  /// 4. Fallback ('Refresh')
  String resolveLabel(OfficialChallengeActivityProgress activity) {
    if (activity.isCompleted) return 'Done';
    final override = activity.actionLabel?.trim();
    if (override != null && override.isNotEmpty) return override;
    return strategyFor(activity.sourceType).resolveLabel(activity);
  }

  Future<void> execute(
    ActivityActionContext actionContext,
    OfficialChallengeActivityProgress activity,
  ) {
    return strategyFor(activity.sourceType).execute(actionContext, activity);
  }

  /// Partitions [activities] into required and optional lists while collecting
  /// required tracker groups in a single O(n) pass.
  ActivityPartitionResult partition(
    List<OfficialChallengeActivityProgress> activities,
  ) {
    final requiredList = <OfficialChallengeActivityProgress>[];
    final optionalList = <OfficialChallengeActivityProgress>[];
    final requiredGroups = <String>{};

    for (final activity in activities) {
      if (activity.isRequired) {
        requiredList.add(activity);
        final strategy = strategyFor(activity.sourceType);
        if (strategy.sharedSourceHint != null) {
          requiredGroups.add(strategy.trackerGroup);
        }
      } else {
        optionalList.add(activity);
      }
    }

    return ActivityPartitionResult(
      requiredActivities: requiredList,
      optionalActivities: optionalList,
      requiredTrackerGroups: requiredGroups,
    );
  }

  /// Returns a helper hint if [activity] is optional and shares a tracker with
  /// a required activity on the same day (O(1) set lookup).
  String? sharedTrackerHintFor(
    OfficialChallengeActivityProgress activity,
    Set<String> requiredTrackerGroups,
  ) {
    if (activity.isRequired || activity.isCompleted) return null;
    final strategy = strategyFor(activity.sourceType);
    if (strategy.sharedSourceHint == null) return null;
    return requiredTrackerGroups.contains(strategy.trackerGroup)
        ? strategy.sharedSourceHint
        : null;
  }
}
