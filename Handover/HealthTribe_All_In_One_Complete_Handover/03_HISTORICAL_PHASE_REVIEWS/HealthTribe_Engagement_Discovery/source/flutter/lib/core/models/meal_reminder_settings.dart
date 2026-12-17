import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';

enum MealReminderMode {
  adaptive,
  fixed,
}

class MealReminderSettings {
  final bool masterEnabled;
  final MealReminderMode mode;

  // Enabled toggles
  final bool breakfastEnabled;
  final bool lunchEnabled;
  final bool dinnerEnabled;

  // Static fallback / fixed times (Defaults: 8:30 AM, 2:00 PM, 9:00 PM)
  final int breakfastHour;
  final int breakfastMinute;
  final int lunchHour;
  final int lunchMinute;
  final int dinnerHour;
  final int dinnerMinute;

  // Learned times (from MealTimingService, null if insufficient history)
  final int? learnedBreakfastHour;
  final int? learnedBreakfastMinute;
  final int? learnedLunchHour;
  final int? learnedLunchMinute;
  final int? learnedDinnerHour;
  final int? learnedDinnerMinute;

  // Effective times (learned time adjusted by max 15m/day, or fallback time)
  final int? effectiveBreakfastHour;
  final int? effectiveBreakfastMinute;
  final int? effectiveLunchHour;
  final int? effectiveLunchMinute;
  final int? effectiveDinnerHour;
  final int? effectiveDinnerMinute;

  final String? lastAdjustmentDate;
  final String timezone;

  const MealReminderSettings({
    required this.masterEnabled,
    this.mode = MealReminderMode.adaptive,
    required this.breakfastEnabled,
    required this.breakfastHour,
    required this.breakfastMinute,
    required this.lunchEnabled,
    required this.lunchHour,
    required this.lunchMinute,
    required this.dinnerEnabled,
    required this.dinnerHour,
    required this.dinnerMinute,
    this.learnedBreakfastHour,
    this.learnedBreakfastMinute,
    this.learnedLunchHour,
    this.learnedLunchMinute,
    this.learnedDinnerHour,
    this.learnedDinnerMinute,
    this.effectiveBreakfastHour,
    this.effectiveBreakfastMinute,
    this.effectiveLunchHour,
    this.effectiveLunchMinute,
    this.effectiveDinnerHour,
    this.effectiveDinnerMinute,
    this.lastAdjustmentDate,
    required this.timezone,
  });

  /// Default configuration:
  /// Adaptive mode: ON
  /// Breakfast: 8:30 AM
  /// Lunch: 2:00 PM
  /// Dinner: 9:00 PM
  factory MealReminderSettings.defaults() {
    return const MealReminderSettings(
      masterEnabled: false,
      mode: MealReminderMode.adaptive,
      breakfastEnabled: true,
      breakfastHour: 8,
      breakfastMinute: 30,
      lunchEnabled: true,
      lunchHour: 14,
      lunchMinute: 0,
      dinnerEnabled: true,
      dinnerHour: 21,
      dinnerMinute: 0,
      effectiveBreakfastHour: 8,
      effectiveBreakfastMinute: 30,
      effectiveLunchHour: 14,
      effectiveLunchMinute: 0,
      effectiveDinnerHour: 21,
      effectiveDinnerMinute: 0,
      timezone: 'local',
    );
  }

  // Fallback / Fixed times
  TimeOfDay get breakfastFallbackTime => TimeOfDay(hour: breakfastHour, minute: breakfastMinute);
  TimeOfDay get lunchFallbackTime => TimeOfDay(hour: lunchHour, minute: lunchMinute);
  TimeOfDay get dinnerFallbackTime => TimeOfDay(hour: dinnerHour, minute: dinnerMinute);

  // Backward compatibility getters
  TimeOfDay get breakfastTime => effectiveBreakfastTime;
  TimeOfDay get lunchTime => effectiveLunchTime;
  TimeOfDay get dinnerTime => effectiveDinnerTime;

  // Effective times (used for actual notification scheduling)
  TimeOfDay get effectiveBreakfastTime => mode == MealReminderMode.fixed
      ? breakfastFallbackTime
      : TimeOfDay(
          hour: effectiveBreakfastHour ?? breakfastHour,
          minute: effectiveBreakfastMinute ?? breakfastMinute,
        );

  TimeOfDay get effectiveLunchTime => mode == MealReminderMode.fixed
      ? lunchFallbackTime
      : TimeOfDay(
          hour: effectiveLunchHour ?? lunchHour,
          minute: effectiveLunchMinute ?? lunchMinute,
        );

  TimeOfDay get effectiveDinnerTime => mode == MealReminderMode.fixed
      ? dinnerFallbackTime
      : TimeOfDay(
          hour: effectiveDinnerHour ?? dinnerHour,
          minute: effectiveDinnerMinute ?? dinnerMinute,
        );

  TimeOfDay? get learnedBreakfastTime =>
      (learnedBreakfastHour != null && learnedBreakfastMinute != null)
          ? TimeOfDay(hour: learnedBreakfastHour!, minute: learnedBreakfastMinute!)
          : null;

  TimeOfDay? get learnedLunchTime =>
      (learnedLunchHour != null && learnedLunchMinute != null)
          ? TimeOfDay(hour: learnedLunchHour!, minute: learnedLunchMinute!)
          : null;

  TimeOfDay? get learnedDinnerTime =>
      (learnedDinnerHour != null && learnedDinnerMinute != null)
          ? TimeOfDay(hour: learnedDinnerHour!, minute: learnedDinnerMinute!)
          : null;

  bool hasLearnedTime(NutritionMealType meal) {
    if (mode == MealReminderMode.fixed) return false;
    return switch (meal) {
      NutritionMealType.breakfast => learnedBreakfastTime != null,
      NutritionMealType.lunch => learnedLunchTime != null,
      NutritionMealType.dinner => learnedDinnerTime != null,
      _ => false,
    };
  }

  String sourceLabel(NutritionMealType meal) {
    if (mode == MealReminderMode.fixed) {
      return 'Fixed schedule';
    }
    return hasLearnedTime(meal) ? 'Recent meal history (Adaptive)' : 'Saved fallback';
  }

  String formatTime(TimeOfDay time) {
    final hour = time.hourOfPeriod == 0 ? 12 : time.hourOfPeriod;
    final minute = time.minute.toString().padLeft(2, '0');
    final period = time.period == DayPeriod.am ? 'AM' : 'PM';
    return '$hour:$minute $period';
  }

  MealReminderSettings copyWith({
    bool? masterEnabled,
    MealReminderMode? mode,
    bool? breakfastEnabled,
    int? breakfastHour,
    int? breakfastMinute,
    bool? lunchEnabled,
    int? lunchHour,
    int? lunchMinute,
    bool? dinnerEnabled,
    int? dinnerHour,
    int? dinnerMinute,
    int? learnedBreakfastHour,
    int? learnedBreakfastMinute,
    int? learnedLunchHour,
    int? learnedLunchMinute,
    int? learnedDinnerHour,
    int? learnedDinnerMinute,
    int? effectiveBreakfastHour,
    int? effectiveBreakfastMinute,
    int? effectiveLunchHour,
    int? effectiveLunchMinute,
    int? effectiveDinnerHour,
    int? effectiveDinnerMinute,
    String? lastAdjustmentDate,
    String? timezone,
  }) {
    return MealReminderSettings(
      masterEnabled: masterEnabled ?? this.masterEnabled,
      mode: mode ?? this.mode,
      breakfastEnabled: breakfastEnabled ?? this.breakfastEnabled,
      breakfastHour: breakfastHour ?? this.breakfastHour,
      breakfastMinute: breakfastMinute ?? this.breakfastMinute,
      lunchEnabled: lunchEnabled ?? this.lunchEnabled,
      lunchHour: lunchHour ?? this.lunchHour,
      lunchMinute: lunchMinute ?? this.lunchMinute,
      dinnerEnabled: dinnerEnabled ?? this.dinnerEnabled,
      dinnerHour: dinnerHour ?? this.dinnerHour,
      dinnerMinute: dinnerMinute ?? this.dinnerMinute,
      learnedBreakfastHour: learnedBreakfastHour ?? this.learnedBreakfastHour,
      learnedBreakfastMinute: learnedBreakfastMinute ?? this.learnedBreakfastMinute,
      learnedLunchHour: learnedLunchHour ?? this.learnedLunchHour,
      learnedLunchMinute: learnedLunchMinute ?? this.learnedLunchMinute,
      learnedDinnerHour: learnedDinnerHour ?? this.learnedDinnerHour,
      learnedDinnerMinute: learnedDinnerMinute ?? this.learnedDinnerMinute,
      effectiveBreakfastHour: effectiveBreakfastHour ?? this.effectiveBreakfastHour,
      effectiveBreakfastMinute: effectiveBreakfastMinute ?? this.effectiveBreakfastMinute,
      effectiveLunchHour: effectiveLunchHour ?? this.effectiveLunchHour,
      effectiveLunchMinute: effectiveLunchMinute ?? this.effectiveLunchMinute,
      effectiveDinnerHour: effectiveDinnerHour ?? this.effectiveDinnerHour,
      effectiveDinnerMinute: effectiveDinnerMinute ?? this.effectiveDinnerMinute,
      lastAdjustmentDate: lastAdjustmentDate ?? this.lastAdjustmentDate,
      timezone: timezone ?? this.timezone,
    );
  }

  Map<String, dynamic> toJson() => {
    'masterEnabled': masterEnabled,
    'mode': mode.name,
    'breakfastEnabled': breakfastEnabled,
    'breakfastHour': breakfastHour,
    'breakfastMinute': breakfastMinute,
    'lunchEnabled': lunchEnabled,
    'lunchHour': lunchHour,
    'lunchMinute': lunchMinute,
    'dinnerEnabled': dinnerEnabled,
    'dinnerHour': dinnerHour,
    'dinnerMinute': dinnerMinute,
    'learnedBreakfastHour': learnedBreakfastHour,
    'learnedBreakfastMinute': learnedBreakfastMinute,
    'learnedLunchHour': learnedLunchHour,
    'learnedLunchMinute': learnedLunchMinute,
    'learnedDinnerHour': learnedDinnerHour,
    'learnedDinnerMinute': learnedDinnerMinute,
    'effectiveBreakfastHour': effectiveBreakfastHour,
    'effectiveBreakfastMinute': effectiveBreakfastMinute,
    'effectiveLunchHour': effectiveLunchHour,
    'effectiveLunchMinute': effectiveLunchMinute,
    'effectiveDinnerHour': effectiveDinnerHour,
    'effectiveDinnerMinute': effectiveDinnerMinute,
    'lastAdjustmentDate': lastAdjustmentDate,
    'timezone': timezone,
  };

  factory MealReminderSettings.fromJson(Map<String, dynamic> json) {
    final modeStr = json['mode']?.toString().toLowerCase();
    final mode = (modeStr == 'fixed') ? MealReminderMode.fixed : MealReminderMode.adaptive;

    return MealReminderSettings(
      masterEnabled: json['masterEnabled'] as bool? ?? false,
      mode: mode,
      breakfastEnabled: json['breakfastEnabled'] as bool? ?? true,
      breakfastHour: json['breakfastHour'] as int? ?? 8,
      breakfastMinute: json['breakfastMinute'] as int? ?? 30,
      lunchEnabled: json['lunchEnabled'] as bool? ?? true,
      lunchHour: json['lunchHour'] as int? ?? 14,
      lunchMinute: json['lunchMinute'] as int? ?? 0,
      dinnerEnabled: json['dinnerEnabled'] as bool? ?? true,
      dinnerHour: json['dinnerHour'] as int? ?? 21,
      dinnerMinute: json['dinnerMinute'] as int? ?? 0,
      learnedBreakfastHour: json['learnedBreakfastHour'] as int?,
      learnedBreakfastMinute: json['learnedBreakfastMinute'] as int?,
      learnedLunchHour: json['learnedLunchHour'] as int?,
      learnedLunchMinute: json['learnedLunchMinute'] as int?,
      learnedDinnerHour: json['learnedDinnerHour'] as int?,
      learnedDinnerMinute: json['learnedDinnerMinute'] as int?,
      effectiveBreakfastHour: json['effectiveBreakfastHour'] as int? ?? json['breakfastHour'] as int? ?? 8,
      effectiveBreakfastMinute: json['effectiveBreakfastMinute'] as int? ?? json['breakfastMinute'] as int? ?? 30,
      effectiveLunchHour: json['effectiveLunchHour'] as int? ?? json['lunchHour'] as int? ?? 14,
      effectiveLunchMinute: json['effectiveLunchMinute'] as int? ?? json['lunchMinute'] as int? ?? 0,
      effectiveDinnerHour: json['effectiveDinnerHour'] as int? ?? json['dinnerHour'] as int? ?? 21,
      effectiveDinnerMinute: json['effectiveDinnerMinute'] as int? ?? json['dinnerMinute'] as int? ?? 0,
      lastAdjustmentDate: json['lastAdjustmentDate'] as String?,
      timezone: json['timezone'] as String? ?? 'local',
    );
  }
}
