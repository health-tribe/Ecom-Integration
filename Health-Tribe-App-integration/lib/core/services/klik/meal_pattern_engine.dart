import 'package:flutter/foundation.dart';
import 'package:health_tribe_app/core/database/local_cache_store.dart';
import 'package:health_tribe_app/core/database/nutrition_local_store.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/saved_meal_model.dart';
import 'package:health_tribe_app/core/services/klik/saved_meals_service.dart';

/// Configurable thresholds for deterministic meal-pattern detection.
class MealPatternConfig {
  const MealPatternConfig({
    this.lookbackDays = 28,
    this.minDailyOccurrences = 3,
    this.minWeeklySameDayOccurrences = 2,
    this.minConfidence = 0.55,
    this.timeWindowToleranceMinutes = 60,
    this.staleExpirationDays = 21,
    this.frequencyWeight = 0.60,
    this.recencyWeight = 0.40,
    this.snoozeDuration = const Duration(hours: 24),
  });

  final int lookbackDays;
  final int minDailyOccurrences;
  final int minWeeklySameDayOccurrences;
  final double minConfidence;
  final int timeWindowToleranceMinutes;
  final int staleExpirationDays;
  final double frequencyWeight;
  final double recencyWeight;
  final Duration snoozeDuration;
}

enum MealPatternType {
  dailyTimeWindow('DAILY_TIME_WINDOW'),
  weeklyDayOfWeek('WEEKLY_DAY_OF_WEEK'),
  rotatingCategory('ROTATING_CATEGORY'),
  eveningSnack('EVENING_SNACK');

  const MealPatternType(this.wireValue);
  final String wireValue;
}

/// Explainable meal suggestion derived strictly from confirmed diary history
/// and saved meals. Never automatically logs a diary record.
class MealPatternSuggestion {
  const MealPatternSuggestion({
    required this.suggestionId,
    required this.accountId,
    required this.patternType,
    required this.foodName,
    required this.mealType,
    required this.items,
    required this.displayPrompt,
    required this.confidence,
    required this.evidenceCount,
    required this.lastSeenAt,
    required this.deduplicationKey,
    this.savedMealId,
    this.typicalMinutesFromMidnight,
    this.targetWeekday,
  });

  final String suggestionId;
  final String accountId;
  final MealPatternType patternType;
  final String foodName;
  final NutritionMealType mealType;
  final List<NutritionFoodItem> items;
  final String displayPrompt;
  final double confidence;
  final int evidenceCount;
  final DateTime lastSeenAt;
  final String deduplicationKey;
  final String? savedMealId;
  final int? typicalMinutesFromMidnight;
  final int? targetWeekday;
}

/// Per-account personalization consent & suppression store.
class PersonalizationPreferences {
  const PersonalizationPreferences({
    this.enabled = true,
    this.suppressedPatternKeys = const {},
    this.snoozedUntilUtc = const {},
  });

  final bool enabled;
  final Set<String> suppressedPatternKeys;
  final Map<String, DateTime> snoozedUntilUtc;

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'suppressed_pattern_keys': suppressedPatternKeys.toList(),
    'snoozed_until_utc': snoozedUntilUtc.map(
      (k, v) => MapEntry(k, v.toUtc().toIso8601String()),
    ),
  };

  factory PersonalizationPreferences.fromJson(Map<String, dynamic> json) {
    final rawSuppressed = json['suppressed_pattern_keys'];
    final suppressed = rawSuppressed is List
        ? rawSuppressed.map((e) => e.toString()).toSet()
        : <String>{};
    final rawSnooze = json['snoozed_until_utc'];
    final snoozed = <String, DateTime>{};
    if (rawSnooze is Map) {
      for (final entry in rawSnooze.entries) {
        final dt = DateTime.tryParse(entry.value.toString());
        if (dt != null) snoozed[entry.key.toString()] = dt.toUtc();
      }
    }
    return PersonalizationPreferences(
      enabled: json['enabled'] != false,
      suppressedPatternKeys: suppressed,
      snoozedUntilUtc: snoozed,
    );
  }
}

class _Observation {
  const _Observation({
    required this.date,
    required this.mealType,
    required this.entry,
    required this.minutesFromMidnight,
  });

  final DateTime date;
  final NutritionMealType mealType;
  final NutritionDiaryEntry entry;
  final int? minutesFromMidnight;
}

/// Deterministic, explainable meal-pattern detection engine.
/// Uses zero LLM calls to discover daily, weekly, and rotating meal habits.
class MealPatternEngine {
  const MealPatternEngine._();

  static const String _prefsPrefix = 'klik_personalization_prefs';

  static Future<PersonalizationPreferences> getPreferences(
    String accountId,
  ) async {
    final clean = accountId.trim();
    if (clean.isEmpty || clean == 'local_guest') {
      return const PersonalizationPreferences(enabled: false);
    }
    final raw = await LocalCacheStore.readMap('$_prefsPrefix:$clean');
    if (raw == null || raw['account_id']?.toString() != clean) {
      return const PersonalizationPreferences();
    }
    return PersonalizationPreferences.fromJson(raw);
  }

  static Future<void> setPersonalizationEnabled({
    required String accountId,
    required bool enabled,
  }) async {
    final clean = accountId.trim();
    if (clean.isEmpty || clean == 'local_guest') return;
    final current = await getPreferences(clean);
    final updated = PersonalizationPreferences(
      enabled: enabled,
      suppressedPatternKeys: current.suppressedPatternKeys,
      snoozedUntilUtc: current.snoozedUntilUtc,
    );
    await _savePrefs(clean, updated);
  }

  /// Snoozes a suggestion for "Not today" (default 24h) without suppressing it forever.
  static Future<void> dismissForToday({
    required String accountId,
    required String deduplicationKey,
    DateTime? now,
    MealPatternConfig config = const MealPatternConfig(),
  }) async {
    final clean = accountId.trim();
    if (clean.isEmpty) return;
    final current = await getPreferences(clean);
    final until = (now ?? DateTime.now()).toUtc().add(config.snoozeDuration);
    final nextSnoozed = Map<String, DateTime>.from(current.snoozedUntilUtc)
      ..[deduplicationKey] = until;
    await _savePrefs(
      clean,
      PersonalizationPreferences(
        enabled: current.enabled,
        suppressedPatternKeys: current.suppressedPatternKeys,
        snoozedUntilUtc: nextSnoozed,
      ),
    );
  }

  /// Permanently suppresses a pattern when user taps "Don't suggest this again".
  static Future<void> suppressForever({
    required String accountId,
    required String deduplicationKey,
  }) async {
    final clean = accountId.trim();
    if (clean.isEmpty) return;
    final current = await getPreferences(clean);
    final nextSuppressed = Set<String>.from(current.suppressedPatternKeys)
      ..add(deduplicationKey);
    await _savePrefs(
      clean,
      PersonalizationPreferences(
        enabled: current.enabled,
        suppressedPatternKeys: nextSuppressed,
        snoozedUntilUtc: current.snoozedUntilUtc,
      ),
    );
  }

  static Future<void> _savePrefs(
    String accountId,
    PersonalizationPreferences prefs,
  ) async {
    await LocalCacheStore.writeMap('$_prefsPrefix:$accountId', {
      'account_id': accountId,
      ...prefs.toJson(),
    });
  }

  /// Evaluates recurring meal patterns from [diaryByDate] (or SQLite diary store)
  /// and [savedMeals] at reference timestamp [now].
  static Future<List<MealPatternSuggestion>> detectSuggestions({
    required String accountId,
    DateTime? now,
    MealPatternConfig config = const MealPatternConfig(),
    Map<DateTime, Map<NutritionMealType, List<NutritionDiaryEntry>>>?
        diaryByDate,
    List<SavedMeal>? savedMeals,
    PersonalizationPreferences? prefsOverride,
  }) async {
    final cleanAccount = accountId.trim();
    if (cleanAccount.isEmpty || cleanAccount == 'local_guest') return const [];

    final prefs = prefsOverride ?? await getPreferences(cleanAccount);
    if (!prefs.enabled) return const [];

    final refNow = now ?? DateTime.now();
    final today = DateTime(refNow.year, refNow.month, refNow.day);
    final nowMinutes = refNow.hour * 60 + refNow.minute;

    final history = diaryByDate ?? await _loadDiaryRange(today, config.lookbackDays);
    final meals = savedMeals ?? await SavedMealsService.listSavedMeals(accountId: cleanAccount);

    final byNormalizedName = <String, List<_Observation>>{};
    for (final dayEntry in history.entries) {
      final day = DateTime(dayEntry.key.year, dayEntry.key.month, dayEntry.key.day);
      if (day.isAfter(today)) continue;
      if (today.difference(day).inDays > config.lookbackDays) continue;

      for (final mealBucket in dayEntry.value.entries) {
        for (final entry in mealBucket.value) {
          final norm = entry.item.name.trim().toLowerCase();
          if (norm.isEmpty) continue;
          final mins = entry.eatingTime != null
              ? entry.eatingTime!.hour * 60 + entry.eatingTime!.minute
              : null;
          byNormalizedName
              .putIfAbsent(norm, () => [])
              .add(
                _Observation(
                  date: day,
                  mealType: mealBucket.key,
                  entry: entry,
                  minutesFromMidnight: mins,
                ),
              );
        }
      }
    }

    final suggestions = <MealPatternSuggestion>[];

    for (final group in byNormalizedName.entries) {
      final observations = group.value
        ..sort((a, b) => b.date.compareTo(a.date));
      final latest = observations.first;
      final daysSinceLast = today.difference(latest.date).inDays;

      // Expiration of stale preferences
      if (daysSinceLast > config.staleExpirationDays) continue;

      // Check 1: Weekly same-day pattern (e.g., Omelette every Sunday morning)
      final sameWeekdayObs = observations
          .where((o) => o.date.weekday == refNow.weekday)
          .toList();
      if (sameWeekdayObs.length >= config.minWeeklySameDayOccurrences) {
        final dedupKey = 'weekly:${refNow.weekday}:${group.key}';
        if (_isSuppressed(prefs, dedupKey, refNow)) {
          continue;
        }
        final confidence = _scorePattern(
          occurrences: sameWeekdayObs.length,
          targetThreshold: config.minWeeklySameDayOccurrences,
          daysSinceLast: today.difference(sameWeekdayObs.first.date).inDays,
          config: config,
        );
        if (confidence >= config.minConfidence) {
          final matchingSaved = _findMatchingSavedMeal(meals, group.key);
          final weekdayLabel = _weekdayName(refNow.weekday);
          suggestions.add(
            MealPatternSuggestion(
              suggestionId: dedupKey,
              accountId: cleanAccount,
              patternType: MealPatternType.weeklyDayOfWeek,
              foodName: latest.entry.item.name,
              mealType: sameWeekdayObs.first.mealType,
              items: matchingSaved?.items ?? [latest.entry.item],
              displayPrompt:
                  'You usually have ${latest.entry.item.name} on $weekdayLabel ${sameWeekdayObs.first.mealType.label.toLowerCase()}.',
              confidence: confidence,
              evidenceCount: sameWeekdayObs.length,
              lastSeenAt: sameWeekdayObs.first.date,
              deduplicationKey: dedupKey,
              savedMealId: matchingSaved?.id,
              targetWeekday: refNow.weekday,
            ),
          );
          continue;
        }
      }

      // Check 2: Daily time-of-day recurring pattern (e.g., Coffee around 11 AM)
      final timedObs = observations
          .where((o) => o.minutesFromMidnight != null)
          .toList();
      if (timedObs.length >= config.minDailyOccurrences) {
        final times = timedObs.map((o) => o.minutesFromMidnight!).toList()..sort();
        final medianMin = times[times.length ~/ 2];
        final withinTolerance = (nowMinutes - medianMin).abs() <= config.timeWindowToleranceMinutes;
        if (withinTolerance) {
          final dedupKey = 'daily_time:${group.key}:$medianMin';
          if (_isSuppressed(prefs, dedupKey, refNow)) {
            continue;
          }
          final confidence = _scorePattern(
            occurrences: timedObs.length,
            targetThreshold: config.minDailyOccurrences,
            daysSinceLast: daysSinceLast,
            config: config,
          );
          if (confidence >= config.minConfidence) {
            final matchingSaved = _findMatchingSavedMeal(meals, group.key);
            final isEveningSnack =
                latest.mealType == NutritionMealType.snacks &&
                medianMin >= 16 * 60;
            suggestions.add(
              MealPatternSuggestion(
                suggestionId: dedupKey,
                accountId: cleanAccount,
                patternType: isEveningSnack
                    ? MealPatternType.eveningSnack
                    : MealPatternType.dailyTimeWindow,
                foodName: latest.entry.item.name,
                mealType: latest.mealType,
                items: matchingSaved?.items ?? [latest.entry.item],
                displayPrompt:
                    'You usually have ${latest.entry.item.name} around ${_formatMinutes(medianMin)}.',
                confidence: confidence,
                evidenceCount: timedObs.length,
                lastSeenAt: latest.date,
                deduplicationKey: dedupKey,
                savedMealId: matchingSaved?.id,
                typicalMinutesFromMidnight: medianMin,
              ),
            );
            continue;
          }
        }
      }

      // Check 3: Rotating preferred category items (>= minDailyOccurrences across lookback)
      if (observations.length >= config.minDailyOccurrences) {
        final dedupKey = 'rotating:${latest.mealType.apiValue}:${group.key}';
        if (!_isSuppressed(prefs, dedupKey, refNow)) {
          final confidence = _scorePattern(
            occurrences: observations.length,
            targetThreshold: config.minDailyOccurrences,
            daysSinceLast: daysSinceLast,
            config: config,
          );
          if (confidence >= config.minConfidence) {
            final matchingSaved = _findMatchingSavedMeal(meals, group.key);
            suggestions.add(
              MealPatternSuggestion(
                suggestionId: dedupKey,
                accountId: cleanAccount,
                patternType: MealPatternType.rotatingCategory,
                foodName: latest.entry.item.name,
                mealType: latest.mealType,
                items: matchingSaved?.items ?? [latest.entry.item],
                displayPrompt:
                    '${latest.entry.item.name} is one of your regular ${latest.mealType.label.toLowerCase()} choices.',
                confidence: confidence,
                evidenceCount: observations.length,
                lastSeenAt: latest.date,
                deduplicationKey: dedupKey,
                savedMealId: matchingSaved?.id,
              ),
            );
          }
        }
      }
    }

    suggestions.sort((a, b) => b.confidence.compareTo(a.confidence));
    return suggestions;
  }

  static bool _isSuppressed(
    PersonalizationPreferences prefs,
    String key,
    DateTime now,
  ) {
    if (prefs.suppressedPatternKeys.contains(key)) return true;
    final snoozeUntil = prefs.snoozedUntilUtc[key];
    if (snoozeUntil != null && now.toUtc().isBefore(snoozeUntil)) {
      return true;
    }
    return false;
  }

  static double _scorePattern({
    required int occurrences,
    required int targetThreshold,
    required int daysSinceLast,
    required MealPatternConfig config,
  }) {
    final freqScore = (occurrences / (targetThreshold * 2.0)).clamp(0.0, 1.0);
    final recencyScore =
        (1.0 - (daysSinceLast / config.staleExpirationDays)).clamp(0.0, 1.0);
    final raw =
        (freqScore * config.frequencyWeight) +
        (recencyScore * config.recencyWeight);
    return double.parse(raw.clamp(0.0, 1.0).toStringAsFixed(2));
  }

  static SavedMeal? _findMatchingSavedMeal(
    List<SavedMeal> savedMeals,
    String normalizedFoodName,
  ) {
    for (final m in savedMeals) {
      if (m.name.trim().toLowerCase() == normalizedFoodName ||
          m.items.any((i) => i.name.trim().toLowerCase() == normalizedFoodName)) {
        return m;
      }
    }
    return null;
  }

  static Future<Map<DateTime, Map<NutritionMealType, List<NutritionDiaryEntry>>>>
  _loadDiaryRange(DateTime today, int days) async {
    final out = <DateTime, Map<NutritionMealType, List<NutritionDiaryEntry>>>{};
    for (var i = 0; i < days; i++) {
      final date = today.subtract(Duration(days: i));
      out[date] = await NutritionLocalStore.getDiary(date);
    }
    return out;
  }

  static String _formatMinutes(int totalMinutes) {
    final h24 = (totalMinutes ~/ 60) % 24;
    final m = totalMinutes % 60;
    final suffix = h24 >= 12 ? 'PM' : 'AM';
    final h12 = h24 % 12 == 0 ? 12 : h24 % 12;
    return '$h12:${m.toString().padLeft(2, '0')} $suffix';
  }

  static String _weekdayName(int weekday) => switch (weekday) {
    DateTime.monday => 'Monday',
    DateTime.tuesday => 'Tuesday',
    DateTime.wednesday => 'Wednesday',
    DateTime.thursday => 'Thursday',
    DateTime.friday => 'Friday',
    DateTime.saturday => 'Saturday',
    _ => 'Sunday',
  };
}
