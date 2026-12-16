import 'package:flutter/foundation.dart';

enum WidgetActivityFamily { running, meal, steps }

enum WidgetSizeVariant { small, medium }

enum WidgetLifecycleState {
  notEnrolled,
  enrolledZeroProgress,
  partialProgress,
  goalCompleted,
  challengeCompleted,
  offlinePending,
  syncFailed,
  rejected,
  expired,
  signedOut,
  missingConfig,
}

@immutable
class WidgetMotivationResult {
  const WidgetMotivationResult({
    required this.messageId,
    required this.text,
    required this.mascotState,
  });

  final String messageId;
  final String text;
  final String mascotState;
}

/// Shared, localization-ready motivational message resolver for Running & Meal widgets.
/// Enforces progress-over-schedule priority, avoids guilt/negative copy,
/// and never fabricates financial rewards.
class WidgetMotivationalEngine {
  const WidgetMotivationalEngine._();

  static WidgetMotivationResult resolve({
    required WidgetActivityFamily family,
    required WidgetSizeVariant size,
    required WidgetLifecycleState state,
    required double progressRatio,
    int? remainingMeals,
    double? remainingMeters,
    int streakDays = 0,
    DateTime? now,
    String languageCode = 'en',
    int rotationSeed = 0,
    String? adminOverride,
  }) {
    final cleanOverride = adminOverride?.trim();
    if (cleanOverride != null &&
        cleanOverride.isNotEmpty &&
        state != WidgetLifecycleState.signedOut &&
        state != WidgetLifecycleState.goalCompleted &&
        state != WidgetLifecycleState.challengeCompleted) {
      return WidgetMotivationResult(
        messageId: 'admin_override',
        text: cleanOverride,
        mascotState: _mascotForState(family, state),
      );
    }

    if (family == WidgetActivityFamily.meal) {
      return _resolveMeal(
        size: size,
        state: state,
        progressRatio: progressRatio,
        remainingMeals: remainingMeals,
        streakDays: streakDays,
        now: now ?? DateTime.now(),
        rotationSeed: rotationSeed,
      );
    }

    return _resolveRunning(
      size: size,
      state: state,
      progressRatio: progressRatio,
      remainingMeters: remainingMeters,
      now: now ?? DateTime.now(),
      rotationSeed: rotationSeed,
    );
  }

  static WidgetMotivationResult _resolveRunning({
    required WidgetSizeVariant size,
    required WidgetLifecycleState state,
    required double progressRatio,
    double? remainingMeters,
    required DateTime now,
    required int rotationSeed,
  }) {
    switch (state) {
      case WidgetLifecycleState.signedOut:
        return const WidgetMotivationResult(
          messageId: 'MOT-R-09',
          text: 'Sign in to track',
          mascotState: 'ready',
        );
      case WidgetLifecycleState.missingConfig:
        return const WidgetMotivationResult(
          messageId: 'MOT-R-00',
          text: 'Tap to open challenge',
          mascotState: 'ready',
        );
      case WidgetLifecycleState.notEnrolled:
        return WidgetMotivationResult(
          messageId: 'MOT-R-01',
          text: _pick(const [
            "Let's get moving!",
            'Ready to run?',
            'Start your run!',
          ], rotationSeed),
          mascotState: 'ready',
        );
      case WidgetLifecycleState.expired:
        return const WidgetMotivationResult(
          messageId: 'MOT-R-EXP',
          text: 'Challenge ended',
          mascotState: 'resting',
        );
      case WidgetLifecycleState.challengeCompleted:
        return WidgetMotivationResult(
          messageId: 'MOT-R-07',
          text: _pick(const [
            'Challenge completed!',
            'All days complete!',
            'You did it!',
          ], rotationSeed),
          mascotState: 'celebrating',
        );
      case WidgetLifecycleState.goalCompleted:
        // Progress overrides evening/morning reminders.
        return WidgetMotivationResult(
          messageId: 'MOT-R-06',
          text: _pick(const [
            'Goal achieved!',
            'Run saved!',
            'Great work today!',
          ], rotationSeed),
          mascotState: 'happy',
        );
      case WidgetLifecycleState.offlinePending:
        return const WidgetMotivationResult(
          messageId: 'MOT-R-08',
          text: 'Saved on device · Sync pending',
          mascotState: 'waiting_for_sync',
        );
      case WidgetLifecycleState.syncFailed:
        return const WidgetMotivationResult(
          messageId: 'MOT-R-SYNC-FAIL',
          text: 'Saved locally · Tap to retry sync',
          mascotState: 'waiting_for_sync',
        );
      case WidgetLifecycleState.rejected:
        return const WidgetMotivationResult(
          messageId: 'MOT-R-REJ',
          text: 'Activity needs review',
          mascotState: 'resting',
        );
      case WidgetLifecycleState.enrolledZeroProgress:
        final hour = now.hour;
        if (hour >= 5 && hour < 11) {
          return WidgetMotivationResult(
            messageId: 'MOT-R-02',
            text: _pick(const [
              'Rise and run!',
              'Fresh start today!',
              'Lace up and go!',
            ], rotationSeed),
            mascotState: 'encouraging',
          );
        }
        return WidgetMotivationResult(
          messageId: 'MOT-R-03',
          text: _pick(const [
            "Let's get moving!",
            'Ready for your run?',
            'Every step counts!',
          ], rotationSeed),
          mascotState: 'encouraging',
        );
      case WidgetLifecycleState.partialProgress:
        final pct = (progressRatio * 100).clamp(0, 100).round();
        if (pct >= 90) {
          return const WidgetMotivationResult(
            messageId: 'MOT-R-90',
            text: 'Finish strong!',
            mascotState: 'running',
          );
        }
        if (pct >= 75) {
          return const WidgetMotivationResult(
            messageId: 'MOT-R-75',
            text: 'Almost there!',
            mascotState: 'running',
          );
        }
        if (pct >= 50) {
          return const WidgetMotivationResult(
            messageId: 'MOT-R-05',
            text: 'Halfway there!',
            mascotState: 'running',
          );
        }
        if (pct >= 25) {
          return const WidgetMotivationResult(
            messageId: 'MOT-R-25',
            text: 'Keep moving!',
            mascotState: 'running',
          );
        }
        if (pct >= 1) {
          return const WidgetMotivationResult(
            messageId: 'MOT-R-04',
            text: 'Great start!',
            mascotState: 'running',
          );
        }
        return const WidgetMotivationResult(
          messageId: 'MOT-R-03',
          text: "Let's get moving!",
          mascotState: 'encouraging',
        );
    }
  }

  static WidgetMotivationResult _resolveMeal({
    required WidgetSizeVariant size,
    required WidgetLifecycleState state,
    required double progressRatio,
    int? remainingMeals,
    required int streakDays,
    required DateTime now,
    required int rotationSeed,
  }) {
    switch (state) {
      case WidgetLifecycleState.signedOut:
        return const WidgetMotivationResult(
          messageId: 'MOT-M-08',
          text: 'Sign in to KliK',
          mascotState: 'ready',
        );
      case WidgetLifecycleState.missingConfig:
        return const WidgetMotivationResult(
          messageId: 'MOT-M-00',
          text: 'Tap to open KliK',
          mascotState: 'ready',
        );
      case WidgetLifecycleState.notEnrolled:
        return WidgetMotivationResult(
          messageId: 'MOT-M-01',
          text: _pick(const [
            "Let's KliK!",
            'Track your meals!',
            'Join meal challenge',
          ], rotationSeed),
          mascotState: 'ready',
        );
      case WidgetLifecycleState.expired:
        return const WidgetMotivationResult(
          messageId: 'MOT-M-EXP',
          text: 'Challenge ended',
          mascotState: 'resting',
        );
      case WidgetLifecycleState.challengeCompleted:
        return WidgetMotivationResult(
          messageId: 'MOT-M-07',
          text: _pick(const [
            'Well done!',
            'Challenge completed!',
            'Habit built!',
          ], rotationSeed),
          mascotState: 'celebrating',
        );
      case WidgetLifecycleState.goalCompleted:
        // Progress overrides meal-slot reminders.
        return WidgetMotivationResult(
          messageId: 'MOT-M-06',
          text: _pick(const [
            'All logged!',
            'Meal saved!',
            "You're on a roll!",
          ], rotationSeed),
          mascotState: 'happy',
        );
      case WidgetLifecycleState.offlinePending:
        return const WidgetMotivationResult(
          messageId: 'MOT-M-OFF',
          text: 'Saved on device · Sync pending',
          mascotState: 'waiting_for_sync',
        );
      case WidgetLifecycleState.syncFailed:
        return const WidgetMotivationResult(
          messageId: 'MOT-M-SYNC-FAIL',
          text: 'Saved locally · Tap to retry',
          mascotState: 'waiting_for_sync',
        );
      case WidgetLifecycleState.rejected:
        return const WidgetMotivationResult(
          messageId: 'MOT-M-REJ',
          text: 'Meal log needs review',
          mascotState: 'resting',
        );
      case WidgetLifecycleState.enrolledZeroProgress:
        final hour = now.hour;
        if (hour >= 6 && hour < 11) {
          return const WidgetMotivationResult(
            messageId: 'MOT-M-02',
            text: 'Breakfast time!',
            mascotState: 'encouraging',
          );
        }
        if (hour >= 11 && hour < 15) {
          return const WidgetMotivationResult(
            messageId: 'MOT-M-03',
            text: 'Lunch is calling!',
            mascotState: 'encouraging',
          );
        }
        if (hour >= 18 && hour < 22) {
          return const WidgetMotivationResult(
            messageId: 'MOT-M-04',
            text: 'Dinner time!',
            mascotState: 'encouraging',
          );
        }
        return WidgetMotivationResult(
          messageId: 'MOT-M-01',
          text: _pick(const [
            "Let's KliK!",
            'Fresh start!',
            'Snap your meal',
          ], rotationSeed),
          mascotState: 'encouraging',
        );
      case WidgetLifecycleState.partialProgress:
        if (remainingMeals == 1) {
          return WidgetMotivationResult(
            messageId: 'MOT-M-05',
            text: size == WidgetSizeVariant.medium
                ? 'One more meal to go!'
                : 'One more to go!',
            mascotState: 'eating',
          );
        }
        final pct = (progressRatio * 100).clamp(0, 100).round();
        if (pct >= 50) {
          return const WidgetMotivationResult(
            messageId: 'MOT-M-HALF',
            text: 'Keep it up!',
            mascotState: 'eating',
          );
        }
        return const WidgetMotivationResult(
          messageId: 'MOT-M-START',
          text: 'Great start!',
          mascotState: 'eating',
        );
    }
  }

  static String _mascotForState(
    WidgetActivityFamily family,
    WidgetLifecycleState state,
  ) => switch (state) {
    WidgetLifecycleState.challengeCompleted => 'celebrating',
    WidgetLifecycleState.goalCompleted => 'happy',
    WidgetLifecycleState.offlinePending ||
    WidgetLifecycleState.syncFailed => 'waiting_for_sync',
    WidgetLifecycleState.expired || WidgetLifecycleState.rejected => 'resting',
    WidgetLifecycleState.partialProgress =>
      family == WidgetActivityFamily.meal ? 'eating' : 'running',
    WidgetLifecycleState.enrolledZeroProgress => 'encouraging',
    _ => 'ready',
  };

  static String _pick(List<String> options, int seed) =>
      options[seed.abs() % options.length];

  /// Formats singular/plural counts safely (e.g. `1 day`, `2 days`, `1 meal`).
  static String pluralize(int count, String singular, String plural) =>
      count == 1 ? '1 $singular' : '$count $plural';

  /// Formats metres cleanly without negative values or NaN.
  static String formatDistance(double meters) {
    if (!meters.isFinite || meters <= 0) return '0 m';
    if (meters < 1000) return '${meters.round()} m';
    final km = meters / 1000;
    final formatted = km >= 10
        ? km.toStringAsFixed(1)
        : km.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
    return '$formatted km';
  }
}
