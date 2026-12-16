import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/services/widget_motivational_engine.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_task_config.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/services/run_your_way_widget.dart';
import 'package:health_tribe_app/features/challenges/services/klik_meal_widget.dart';

/// Supported challenge widget families rendered by the reusable setup flow.
enum ChallengeWidgetKind { running, meal, steps }

/// Immutable configuration driving both the Widget Setup preview screens
/// and native home-screen widget sync payloads for any challenge.
@immutable
class ChallengeWidgetConfig {
  final ChallengeWidgetKind kind;
  final String challengeId;
  final String challengeTitle;
  final String widgetDisplayName;
  final String metricHeadline;
  final String subtext;
  final int totalDays;
  final int currentDay;
  final double progressRatio;
  final String mascotAsset;
  final Color cardColor;
  final Color accentYellow;
  final String androidProviderName;
  final String iosWidgetKind;
  final String pickerEncouragement;

  const ChallengeWidgetConfig({
    required this.kind,
    required this.challengeId,
    required this.challengeTitle,
    this.widgetDisplayName = 'Challenge Streak',
    required this.metricHeadline,
    required this.subtext,
    required this.totalDays,
    required this.currentDay,
    required this.progressRatio,
    required this.mascotAsset,
    this.cardColor = const Color(0xFF05A64B),
    this.accentYellow = const Color(0xFFFACC15),
    required this.androidProviderName,
    required this.iosWidgetKind,
    this.pickerEncouragement = "Let's get moving!",
  });

  /// Resolves the dynamic widget configuration from any [DiscoverChallenge].
  factory ChallengeWidgetConfig.fromChallenge(
    DiscoverChallenge challenge, {
    double? currentValue,
    double? targetValue,
    int currentDay = 1,
    String? rewardText,
  }) {
    final bool isLocalRun = challenge.id == 'local_run_your_way';
    final bool isLocalMeal = challenge.id == 'local_klik_your_meal';
    final bool isMeal = ChallengeTaskConfig.isMealChallenge(challenge);
    final bool isRunning =
        !isMeal && ChallengeTaskConfig.isRunningChallenge(challenge);
    final ChallengeWidgetKind kind = isMeal
        ? ChallengeWidgetKind.meal
        : isRunning
        ? ChallengeWidgetKind.running
        : ChallengeWidgetKind.steps;

    final int parsedDays =
        challenge.durationDays ??
        ChallengeTaskConfig.parseDurationDays(
          challenge.duration,
          fallback: challenge.hasOfficialExperience
              ? 0
              : kind == ChallengeWidgetKind.running
              ? 10
              : kind == ChallengeWidgetKind.meal
              ? 30
              : 7,
        );
    final int safeDay = parsedDays > 0 ? currentDay.clamp(1, parsedDays) : 0;

    final double resolvedTarget =
        targetValue ??
        double.tryParse(challenge.goalValue ?? '') ??
        (kind == ChallengeWidgetKind.running
            ? 15
            : kind == ChallengeWidgetKind.meal
            ? 3
            : 6000);
    final double resolvedCurrent =
        currentValue ??
        (challenge.hasOfficialExperience
            ? 0
            : kind == ChallengeWidgetKind.running
            ? 3
            : kind == ChallengeWidgetKind.meal
            ? 1
            : 4250);

    final double ratio = resolvedTarget > 0
        ? (resolvedCurrent / resolvedTarget).clamp(0.0, 1.0)
        : 0.0;

    final String goalUnit = challenge.goalUnit ?? '';
    final String unit = goalUnit.isNotEmpty
        ? goalUnit
        : (kind == ChallengeWidgetKind.running
              ? 'km'
              : kind == ChallengeWidgetKind.meal
              ? 'meals'
              : 'steps');

    final String currentStr = _formatMetric(resolvedCurrent);
    final String targetStr = _formatMetric(resolvedTarget);
    final String headline = '$currentStr/$targetStr $unit';

    final String resolvedSubtext =
        (rewardText != null && rewardText.trim().isNotEmpty)
        ? rewardText.trim()
        : WidgetMotivationalEngine.resolve(
            family: kind == ChallengeWidgetKind.meal
                ? WidgetActivityFamily.meal
                : kind == ChallengeWidgetKind.running
                ? WidgetActivityFamily.running
                : WidgetActivityFamily.steps,
            size: WidgetSizeVariant.small,
            state: ratio >= 1.0
                ? WidgetLifecycleState.goalCompleted
                : resolvedCurrent <= 0
                ? WidgetLifecycleState.enrolledZeroProgress
                : WidgetLifecycleState.partialProgress,
            progressRatio: ratio,
          ).text;

    switch (kind) {
      case ChallengeWidgetKind.running:
        return ChallengeWidgetConfig(
          kind: kind,
          challengeId: challenge.id,
          challengeTitle: challenge.title,
          widgetDisplayName: isLocalRun ? 'Run Your Way' : 'Challenge Streak',
          metricHeadline: headline,
          subtext: resolvedSubtext,
          totalDays: parsedDays,
          currentDay: safeDay,
          progressRatio: ratio,
          mascotAsset: isLocalRun
              ? 'assets/images/run_your_way_widget_mascot.png'
              : 'assets/images/run_your_way_mascot.png',
          cardColor: const Color(0xFF05A64B),
          androidProviderName: isLocalRun
              ? runYourWayWidgetProviderName
              : 'com.healthtribe.app.ChallengeWidgetProvider',
          iosWidgetKind: 'HealthTribeChallengeStreakWidget',
        );
      case ChallengeWidgetKind.meal:
        return ChallengeWidgetConfig(
          kind: kind,
          challengeId: challenge.id,
          challengeTitle: challenge.title,
          metricHeadline: headline,
          subtext: resolvedSubtext,
          totalDays: parsedDays,
          currentDay: safeDay,
          progressRatio: ratio,
          widgetDisplayName: isLocalMeal
              ? 'KliK Your Meal'
              : 'Challenge Streak',
          mascotAsset: isLocalMeal
              ? 'assets/images/new_nutrition_character.svg'
              : 'assets/images/klik_challenge.png',
          cardColor: const Color(0xFF34E8C4),
          pickerEncouragement: "Let's KliK!",
          androidProviderName: isLocalMeal
              ? klikMealWidgetProviderName
              : 'com.healthtribe.app.NutritionWidgetProvider',
          iosWidgetKind: 'HealthTribeNutritionWidget',
        );
      case ChallengeWidgetKind.steps:
        return ChallengeWidgetConfig(
          kind: kind,
          challengeId: challenge.id,
          challengeTitle: challenge.title,
          metricHeadline: headline,
          subtext: resolvedSubtext,
          totalDays: parsedDays,
          currentDay: safeDay,
          progressRatio: ratio,
          mascotAsset: 'assets/images/kettlebell.png',
          androidProviderName: 'com.healthtribe.app.ChallengeWidgetProvider',
          iosWidgetKind: 'HealthTribeChallengeStreakWidget',
        );
    }
  }

  /// Returns a compact window of day numbers (up to 7 pills) for the widget bar.
  List<int> get visibleDayNumbers {
    const int maxPills = 7;
    if (totalDays <= maxPills) {
      return List<int>.generate(totalDays, (i) => i + 1);
    }
    int start = (currentDay - 1).clamp(1, totalDays - maxPills + 1);
    return List<int>.generate(maxPills, (i) => start + i);
  }

  static String _formatMetric(double value) {
    if (value == value.roundToDouble()) {
      return value.round().toString();
    }
    return value.toStringAsFixed(1);
  }
}
