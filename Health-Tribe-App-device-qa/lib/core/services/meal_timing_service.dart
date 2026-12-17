import 'dart:math';
import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/database/nutrition_local_store.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';

enum MealTimingSource {
  fixed,
  fallback,
  adaptiveLearned,
}

class MealTimingResult {
  final MealTimingSource source;
  final TimeOfDay effectiveTime;
  final TimeOfDay? learnedTime;
  final int distinctDaysCount;
  final String sourceDescription;
  final bool hasSufficientHistory;

  const MealTimingResult({
    required this.source,
    required this.effectiveTime,
    this.learnedTime,
    required this.distinctDaysCount,
    required this.sourceDescription,
    required this.hasSufficientHistory,
  });
}

/// Service that computes learned meal timing using recent eating history (14-day rolling window).
///
/// Rules:
/// - History window: Last 14 days
/// - Minimum history: 4 distinct days per meal
/// - Learned time: Median of reliable eating times
/// - Reminder delay: Zero (notification fires at meal time)
/// - Gradual adjustment: Maximum 15 minutes per day shift
/// - Insufficient history (<4 days): Uses saved static fallback time
/// - Count: Exactly one observation per meal per day
class MealTimingService {
  const MealTimingService._();
  static const MealTimingService instance = MealTimingService._();

  static const int _historyDays = 14;
  static const int _minDistinctDays = 4;
  static const int _maxDailyAdjustmentMinutes = 15;

  /// Pre-loads the past [_historyDays] days of diary entries in parallel so
  /// multiple meal timing calculations can share a single DB pass.
  Future<Map<String, Map<NutritionMealType, List<NutritionDiaryEntry>>>>
      loadHistoryWindow() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dates = List<DateTime>.generate(
      _historyDays,
      (i) => today.subtract(Duration(days: i + 1)),
    );
    final results = await Future.wait(
      dates.map((targetDate) async {
        try {
          return await NutritionLocalStore.getDiary(targetDate);
        } catch (e) {
          debugPrint('[MealTimingService] Error reading diary for $targetDate: $e');
          return <NutritionMealType, List<NutritionDiaryEntry>>{};
        }
      }),
    );
    final history = <String, Map<NutritionMealType, List<NutritionDiaryEntry>>>{};
    for (int i = 0; i < dates.length; i++) {
      history[_formatDate(dates[i])] = results[i];
    }
    return history;
  }

  /// Calculate adaptive timing for a specific meal type.
  Future<MealTimingResult> calculateMealTiming({
    required NutritionMealType mealType,
    required TimeOfDay fallbackTime,
    TimeOfDay? currentEffectiveTime,
    String? lastAdjustmentDate,
    bool isFixedMode = false,
    Map<String, Map<NutritionMealType, List<NutritionDiaryEntry>>>? prefetchedHistory,
  }) async {
    // 1. Explicit fixed setting takes priority
    if (isFixedMode) {
      return MealTimingResult(
        source: MealTimingSource.fixed,
        effectiveTime: fallbackTime,
        learnedTime: null,
        distinctDaysCount: 0,
        sourceDescription: 'Fixed schedule',
        hasSufficientHistory: false,
      );
    }

    // 2. Scan past 14 days of diary history
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final todayStr = _formatDate(today);

    final dailyObservations = <int>[];

    for (int offset = 1; offset <= _historyDays; offset++) {
      final targetDate = today.subtract(Duration(days: offset));
      final dateKey = _formatDate(targetDate);
      try {
        final meals = prefetchedHistory?[dateKey] ??
            await NutritionLocalStore.getDiary(targetDate);
        final entries = meals[mealType] ?? const <NutritionDiaryEntry>[];
        if (entries.isEmpty) continue;

        // Extract reliable eating times for this day
        final dayMinutes = <int>[];
        for (final entry in entries) {
          final t = entry.eatingTime;
          if (t == null) continue;

          // Discard midnight timestamps (synthetic/creation times)
          if (t.hour == 0 && t.minute == 0 && t.second == 0) continue;

          // Validate against plausible physiological eating windows
          if (!_isPlausibleWindow(mealType, t.hour, t.minute)) continue;

          dayMinutes.add(t.hour * 60 + t.minute);
        }

        // Count exactly one observation per meal per day (median of that day)
        if (dayMinutes.isNotEmpty) {
          dayMinutes.sort();
          final dayMedian = _computeMedian(dayMinutes);
          dailyObservations.add(dayMedian);
        }
      } catch (e) {
        debugPrint('[MealTimingService] Error reading diary for $targetDate: $e');
      }
    }

    final count = dailyObservations.length;

    // 3. Insufficient history (< 4 distinct days) -> use fallback
    if (count < _minDistinctDays) {
      return MealTimingResult(
        source: MealTimingSource.fallback,
        effectiveTime: fallbackTime,
        learnedTime: null,
        distinctDaysCount: count,
        sourceDescription: 'Saved fallback (needs 4+ days of history)',
        hasSufficientHistory: false,
      );
    }

    // 4. Calculate overall median across distinct days
    dailyObservations.sort();
    final medianMinutes = _computeMedian(dailyObservations);
    final learnedTime = TimeOfDay(
      hour: (medianMinutes ~/ 60) % 24,
      minute: medianMinutes % 60,
    );

    // 5. Apply gradual adjustment (maximum 15 minutes per day)
    TimeOfDay effectiveTime = learnedTime;
    if (currentEffectiveTime != null) {
      final baseMinutes = currentEffectiveTime.hour * 60 + currentEffectiveTime.minute;
      final diff = medianMinutes - baseMinutes;

      // Only adjust once per calendar day
      if (lastAdjustmentDate != todayStr && diff != 0) {
        final step = diff.clamp(-_maxDailyAdjustmentMinutes, _maxDailyAdjustmentMinutes);
        final adjustedMinutes = (baseMinutes + step) % 1440;
        effectiveTime = TimeOfDay(
          hour: adjustedMinutes ~/ 60,
          minute: adjustedMinutes % 60,
        );
      } else {
        effectiveTime = currentEffectiveTime;
      }
    }

    return MealTimingResult(
      source: MealTimingSource.adaptiveLearned,
      effectiveTime: effectiveTime,
      learnedTime: learnedTime,
      distinctDaysCount: count,
      sourceDescription: 'Learned from $count days of meal history',
      hasSufficientHistory: true,
    );
  }

  /// Check if the time falls into a plausible window for the meal type
  static bool _isPlausibleWindow(NutritionMealType mealType, int hour, int minute) {
    final m = hour * 60 + minute;
    return switch (mealType) {
      // 05:00 to 12:00
      NutritionMealType.breakfast => m >= (5 * 60) && m <= (12 * 60),
      // 11:30 to 16:30
      NutritionMealType.lunch => m >= (11 * 60 + 30) && m <= (16 * 60 + 30),
      // 17:30 to 23:59
      NutritionMealType.dinner => m >= (17 * 60 + 30) && m <= (23 * 60 + 59),
      NutritionMealType.snacks => true,
    };
  }

  static int _computeMedian(List<int> sorted) {
    if (sorted.isEmpty) return 0;
    final middle = sorted.length ~/ 2;
    if (sorted.length % 2 == 1) {
      return sorted[middle];
    } else {
      return ((sorted[middle - 1] + sorted[middle]) / 2.0).round();
    }
  }

  static String _formatDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}

