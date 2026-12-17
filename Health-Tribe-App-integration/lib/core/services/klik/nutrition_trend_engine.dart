import 'dart:math' as math;

import 'package:health_tribe_app/core/database/nutrition_local_store.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/health_sync_service.dart';

/// Consented user dietary preferences, allergies, and constraints used to
/// keep observations and suggestions safe and aligned with user preferences.
class UserDietaryPreferences {
  const UserDietaryPreferences({
    this.dietType = 'omnivore', // omnivore | vegetarian | eggetarian | vegan
    this.allergies = const [],
    this.excludedIngredients = const [],
    this.medicalConditions = const [],
    this.mealsPerDayPreference = 3,
    this.practicalCookingLevel = 'moderate', // quick | moderate | elaborate
  });

  final String dietType;
  final List<String> allergies;
  final List<String> excludedIngredients;
  final List<String> medicalConditions;
  final int mealsPerDayPreference;
  final String practicalCookingLevel;

  List<String> get allExclusions =>
      {...allergies, ...excludedIngredients}
          .map((e) => e.trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toList();

  Map<String, dynamic> toJson() => {
    'diet_type': dietType,
    'allergies': allergies,
    'excluded_ingredients': excludedIngredients,
    'medical_conditions': medicalConditions,
    'meals_per_day_preference': mealsPerDayPreference,
    'practical_cooking_level': practicalCookingLevel,
  };
}

enum ObservationCategory {
  fibreTrend('FIBRE_TREND'),
  proteinVariance('PROTEIN_VARIANCE'),
  missingMeals('MISSING_MEALS'),
  vegetableVariety('VEGETABLE_VARIETY'),
  mealTimingIrregularity('MEAL_TIMING_IRREGULARITY'),
  insufficientData('INSUFFICIENT_DATA');

  const ObservationCategory(this.wireValue);
  final String wireValue;
}

class NutritionObservation {
  const NutritionObservation({
    required this.id,
    required this.category,
    required this.windowDays,
    required this.recordedDays,
    required this.dataCompleteness,
    required this.message,
    required this.evidenceSummary,
    required this.limitations,
    required this.confidence,
    this.applicableTarget,
    this.contextualCtas = const [],
  });

  final String id;
  final ObservationCategory category;
  final int windowDays;
  final int recordedDays;
  final double dataCompleteness;
  final String message;
  final String evidenceSummary;
  final String limitations;
  final String confidence; // high | medium | low
  final String? applicableTarget;
  final List<String> contextualCtas;
}

class NutritionTrendReport {
  const NutritionTrendReport({
    required this.windowDays,
    required this.recordedDays,
    required this.dataCompleteness,
    required this.avgDailyCalories,
    required this.avgDailyProtein,
    required this.avgDailyCarbs,
    required this.avgDailyFat,
    required this.avgDailyFiber,
    required this.estimatedItemCount,
    required this.confirmedItemCount,
    required this.distinctFoodCount,
    required this.distinctVegetableFruitCount,
    required this.mealCountsByType,
    required this.observations,
    this.healthSummary,
  });

  final int windowDays;
  final int recordedDays;
  final double dataCompleteness;
  final double avgDailyCalories;
  final double avgDailyProtein;
  final double avgDailyCarbs;
  final double avgDailyFat;
  final double avgDailyFiber;
  final int estimatedItemCount;
  final int confirmedItemCount;
  final int distinctFoodCount;
  final int distinctVegetableFruitCount;
  final Map<NutritionMealType, int> mealCountsByType;
  final List<NutritionObservation> observations;
  final HealthDailySummary? healthSummary;
}

/// Deterministic 7/14/30-day nutrition trend analyzer.
///
/// Explicitly distinguishes recorded intake, estimated AI intake, and missing
/// diary days, and never infers medical diagnoses or fabricates targets.
class NutritionTrendEngine {
  const NutritionTrendEngine._();

  static const Set<String> _produceTokens = {
    'spinach',
    'palak',
    'broccoli',
    'carrot',
    'tomato',
    'cucumber',
    'bhindi',
    'okra',
    'gobi',
    'cauliflower',
    'cabbage',
    'beans',
    'peas',
    'matar',
    'brinjal',
    'eggplant',
    'lauki',
    'tinda',
    'methi',
    'capsicum',
    'onion',
    'salad',
    'lettuce',
    'kale',
    'zucchini',
    'beetroot',
    'apple',
    'banana',
    'orange',
    'papaya',
    'guava',
    'berries',
    'sabji',
    'vegetable',
  };

  static Future<NutritionTrendReport> analyzeWindow({
    int windowDays = 14,
    DateTime? now,
    NutritionGoals? goals,
    UserDietaryPreferences dietaryPreferences = const UserDietaryPreferences(),
    HealthDailySummary? healthSummary,
    Map<DateTime, Map<NutritionMealType, List<NutritionDiaryEntry>>>?
        diaryByDate,
  }) async {
    final safeWindow = (windowDays == 7 || windowDays == 14 || windowDays == 30)
        ? windowDays
        : 14;
    final refNow = now ?? DateTime.now();
    final today = DateTime(refNow.year, refNow.month, refNow.day);

    final effectiveGoals = goals ?? await NutritionLocalStore.getGoals();
    final history = diaryByDate ?? await _loadRange(today, safeWindow);

    int recordedDays = 0;
    double totalCal = 0;
    double totalPro = 0;
    double totalCarb = 0;
    double totalFat = 0;
    double totalFiber = 0;
    int estimatedItems = 0;
    int confirmedItems = 0;

    final distinctFoods = <String>{};
    final distinctProduce = <String>{};
    final mealCounts = <NutritionMealType, int>{
      for (final m in NutritionMealType.values) m: 0,
    };
    final dailyProteinList = <double>[];
    final dailyFiberList = <double>[];
    final mealTimingMinutes = <NutritionMealType, List<int>>{
      for (final m in NutritionMealType.values) m: [],
    };

    for (var i = 0; i < safeWindow; i++) {
      final date = today.subtract(Duration(days: i));
      final dayMap = history[date] ?? const {};
      var dayHasAnyEntry = false;
      double dayCal = 0;
      double dayPro = 0;
      double dayCarb = 0;
      double dayFat = 0;
      double dayFiber = 0;

      for (final mealBucket in dayMap.entries) {
        final entries = mealBucket.value;
        if (entries.isEmpty) continue;
        dayHasAnyEntry = true;
        mealCounts[mealBucket.key] = (mealCounts[mealBucket.key] ?? 0) + 1;

        for (final entry in entries) {
          dayCal += entry.item.calories;
          dayPro += entry.item.protein;
          dayCarb += entry.item.carbs;
          dayFat += entry.item.fat;
          dayFiber += entry.item.fiber;

          if (entry.source == 'ai_scan' || entry.source == 'voice') {
            estimatedItems++;
          } else {
            confirmedItems++;
          }

          final normName = entry.item.name.trim().toLowerCase();
          if (normName.isNotEmpty) {
            distinctFoods.add(normName);
            for (final token in _produceTokens) {
              if (normName.contains(token)) {
                distinctProduce.add(token);
              }
            }
          }

          if (entry.eatingTime != null) {
            final mins =
                entry.eatingTime!.hour * 60 + entry.eatingTime!.minute;
            mealTimingMinutes[mealBucket.key]!.add(mins);
          }
        }
      }

      if (dayHasAnyEntry) {
        recordedDays++;
        totalCal += dayCal;
        totalPro += dayPro;
        totalCarb += dayCarb;
        totalFat += dayFat;
        totalFiber += dayFiber;
        dailyProteinList.add(dayPro);
        dailyFiberList.add(dayFiber);
      }
    }

    final completeness =
        double.parse((recordedDays / safeWindow).toStringAsFixed(2));
    final divisor = recordedDays > 0 ? recordedDays : 1;
    final avgCal = _round1(totalCal / divisor);
    final avgPro = _round1(totalPro / divisor);
    final avgCarb = _round1(totalCarb / divisor);
    final avgFat = _round1(totalFat / divisor);
    final avgFiber = _round1(totalFiber / divisor);

    final observations = <NutritionObservation>[];
    final minDaysRequired = safeWindow >= 14 ? 4 : 3;
    final completenessPct = (completeness * 100).round();
    final estimationCaveat = estimatedItems > 0
        ? '$estimatedItems AI-estimated and $confirmedItems user-confirmed items included.'
        : 'All recorded entries are user-confirmed.';

    if (recordedDays < minDaysRequired) {
      observations.add(
        NutritionObservation(
          id: 'insufficient_data_$safeWindow',
          category: ObservationCategory.insufficientData,
          windowDays: safeWindow,
          recordedDays: recordedDays,
          dataCompleteness: completeness,
          message:
              'You have recorded meals on $recordedDays of the past $safeWindow days ($completenessPct% completeness). Track at least $minDaysRequired days to unlock reliable nutrition trend observations.',
          evidenceSummary: '$recordedDays/$safeWindow days recorded.',
          limitations: 'Insufficient tracking coverage; no nutrient trends inferred.',
          confidence: 'low',
          contextualCtas: const [
            'Add something to my regular meals',
            'Help me plan meals',
          ],
        ),
      );

      return NutritionTrendReport(
        windowDays: safeWindow,
        recordedDays: recordedDays,
        dataCompleteness: completeness,
        avgDailyCalories: avgCal,
        avgDailyProtein: avgPro,
        avgDailyCarbs: avgCarb,
        avgDailyFat: avgFat,
        avgDailyFiber: avgFiber,
        estimatedItemCount: estimatedItems,
        confirmedItemCount: confirmedItems,
        distinctFoodCount: distinctFoods.length,
        distinctVegetableFruitCount: distinctProduce.length,
        mealCountsByType: mealCounts,
        observations: observations,
        healthSummary: healthSummary,
      );
    }

    // 1. Fibre trend against authoritative target (only if target is configured!)
    final fiberTarget = effectiveGoals.dailyFiber;
    if (fiberTarget != null && fiberTarget > 0) {
      final lowDays =
          dailyFiberList.where((f) => f < fiberTarget * 0.75).length;
      if (avgFiber < fiberTarget * 0.8 || lowDays >= (recordedDays * 0.6).ceil()) {
        observations.add(
          NutritionObservation(
            id: 'low_fibre_$safeWindow',
            category: ObservationCategory.fibreTrend,
            windowDays: safeWindow,
            recordedDays: recordedDays,
            dataCompleteness: completeness,
            message:
                'Based on the meals you recorded over the past $safeWindow days, your recorded fibre intake (${avgFiber}g/day avg) is frequently below your configured target (${fiberTarget.round()}g/day).',
            evidenceSummary:
                '$recordedDays/$safeWindow days recorded; $lowDays days below 75% of target. $estimationCaveat',
            limitations: completeness < 0.7
                ? 'Incomplete diary days ($recordedDays/$safeWindow) may omit unlogged high-fibre foods.'
                : 'Values reflect recorded portions; non-medical observation.',
            confidence: completeness >= 0.7 ? 'high' : 'medium',
            applicableTarget: '${fiberTarget.round()} g/day fibre',
            contextualCtas: const [
              'Suggest fibre-rich foods',
              'Suggest a breakfast option',
              'Help me plan meals',
            ],
          ),
        );
      }
    }

    // 2. Protein variance across recorded days
    if (dailyProteinList.length >= 3) {
      final stdDev = _stdDev(dailyProteinList);
      if (avgPro > 0 && (stdDev / avgPro) >= 0.35) {
        observations.add(
          NutritionObservation(
            id: 'protein_variance_$safeWindow',
            category: ObservationCategory.proteinVariance,
            windowDays: safeWindow,
            recordedDays: recordedDays,
            dataCompleteness: completeness,
            message:
                'Recorded protein intake varies considerably across your tracked days (avg ${avgPro}g/day, spread ±${stdDev.round()}g).',
            evidenceSummary:
                'Across $recordedDays recorded days, daily protein ranged from ${dailyProteinList.reduce(math.min).round()}g to ${dailyProteinList.reduce(math.max).round()}g. $estimationCaveat',
            limitations: 'Reflects tracked days only; non-medical observation.',
            confidence: completeness >= 0.7 ? 'high' : 'medium',
            applicableTarget: effectiveGoals.dailyProtein != null
                ? '${effectiveGoals.dailyProtein!.round()} g/day protein'
                : null,
            contextualCtas: const [
              'Suggest a breakfast option',
              'Show my recent nutrition trends',
              'Help me plan meals',
            ],
          ),
        );
      }
    }

    // 3. Repeatedly missing meals
    for (final meal in [
      NutritionMealType.breakfast,
      NutritionMealType.lunch,
      NutritionMealType.dinner,
    ]) {
      final loggedCount = mealCounts[meal] ?? 0;
      if (loggedCount <= (recordedDays * 0.4).floor()) {
        observations.add(
          NutritionObservation(
            id: 'missing_${meal.apiValue}_$safeWindow',
            category: ObservationCategory.missingMeals,
            windowDays: safeWindow,
            recordedDays: recordedDays,
            dataCompleteness: completeness,
            message:
                '${meal.label} is frequently missing from your recorded diary ($loggedCount of $recordedDays tracked days).',
            evidenceSummary:
                'Tracked $loggedCount/$recordedDays days in the last $safeWindow days.',
            limitations:
                'May reflect skipped tracking rather than skipped meals.',
            confidence: 'medium',
            contextualCtas: [
              'Suggest a ${meal.label.toLowerCase()} option',
              'Add something to my regular meals',
            ],
          ),
        );
        break;
      }
    }

    // 4. Vegetable/fruit variety
    if (distinctProduce.length <= 2) {
      observations.add(
        NutritionObservation(
          id: 'veg_variety_$safeWindow',
          category: ObservationCategory.vegetableVariety,
          windowDays: safeWindow,
          recordedDays: recordedDays,
          dataCompleteness: completeness,
          message:
              'Vegetable and produce variety appears limited within tracked meals (${distinctProduce.length} distinct produce items identified over $recordedDays days).',
          evidenceSummary:
              '${distinctFoodCountString(distinctFoods.length, distinctProduce.length)}. $estimationCaveat',
          limitations:
              'Composite dish names without ingredient breakdowns may undercount vegetables.',
          confidence: 'medium',
          contextualCtas: const [
            'Suggest fibre-rich foods',
            'Help me plan meals',
          ],
        ),
      );
    }

    // 5. Meal timing irregularity
    for (final entry in mealTimingMinutes.entries) {
      if (entry.value.length >= 3) {
        final spread = _stdDev(entry.value.map((e) => e.toDouble()).toList());
        if (spread >= 75.0) {
          observations.add(
            NutritionObservation(
              id: 'timing_${entry.key.apiValue}_$safeWindow',
              category: ObservationCategory.mealTimingIrregularity,
              windowDays: safeWindow,
              recordedDays: recordedDays,
              dataCompleteness: completeness,
              message:
                  '${entry.key.label} timing varies widely across recorded days (typical shift ±${spread.round()} minutes).',
              evidenceSummary:
                  '${entry.value.length} timestamped ${entry.key.label.toLowerCase()} logs over $safeWindow days.',
              limitations: 'Only timestamped entries are included.',
              confidence: 'medium',
              contextualCtas: const [
                'Show my recent nutrition trends',
                'Help me plan meals',
              ],
            ),
          );
          break;
        }
      }
    }

    // Respect medical/dietary conditions note if present
    if (dietaryPreferences.medicalConditions.isNotEmpty &&
        observations.isNotEmpty) {
      observations.add(
        NutritionObservation(
          id: 'constraint_notice_$safeWindow',
          category: ObservationCategory.insufficientData,
          windowDays: safeWindow,
          recordedDays: recordedDays,
          dataCompleteness: completeness,
          message:
              'Suggestions automatically respect your configured preferences (${dietaryPreferences.dietType}) and exclusions. Consult your healthcare clinician for condition-specific guidance.',
          evidenceSummary:
              'Active exclusions: ${dietaryPreferences.allExclusions.length}.',
          limitations: 'General wellness guidance only; not medical advice.',
          confidence: 'high',
          contextualCtas: const ['Show my recent nutrition trends'],
        ),
      );
    }

    return NutritionTrendReport(
      windowDays: safeWindow,
      recordedDays: recordedDays,
      dataCompleteness: completeness,
      avgDailyCalories: avgCal,
      avgDailyProtein: avgPro,
      avgDailyCarbs: avgCarb,
      avgDailyFat: avgFat,
      avgDailyFiber: avgFiber,
      estimatedItemCount: estimatedItems,
      confirmedItemCount: confirmedItems,
      distinctFoodCount: distinctFoods.length,
      distinctVegetableFruitCount: distinctProduce.length,
      mealCountsByType: mealCounts,
      observations: observations,
      healthSummary: healthSummary,
    );
  }

  static String distinctFoodCountString(int foods, int produce) =>
      '$foods distinct food entries, $produce distinct vegetables/fruits';

  static Future<Map<DateTime, Map<NutritionMealType, List<NutritionDiaryEntry>>>>
  _loadRange(DateTime today, int days) async {
    final out = <DateTime, Map<NutritionMealType, List<NutritionDiaryEntry>>>{};
    for (var i = 0; i < days; i++) {
      final d = today.subtract(Duration(days: i));
      out[d] = await NutritionLocalStore.getDiary(d);
    }
    return out;
  }

  static double _stdDev(List<double> values) {
    if (values.length < 2) return 0;
    final mean = values.reduce((a, b) => a + b) / values.length;
    final variance =
        values
            .map((v) => math.pow(v - mean, 2).toDouble())
            .reduce((a, b) => a + b) /
        values.length;
    return math.sqrt(variance);
  }

  static double _round1(double v) => (v * 10).roundToDouble() / 10;
}
