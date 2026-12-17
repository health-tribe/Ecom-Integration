import 'dart:math' as math;

import 'package:health_tribe_app/core/database/nutrition_local_store.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/health_sync_service.dart';

/// Structured allergen categories for dual metadata + token exclusion safety.
enum AllergenGroup {
  dairy('dairy', 'Dairy / Milk'),
  egg('egg', 'Eggs'),
  peanut('peanut', 'Peanuts'),
  treeNut('tree_nut', 'Tree Nuts'),
  soy('soy', 'Soy'),
  gluten('gluten', 'Gluten / Wheat'),
  fish('fish', 'Fish'),
  shellfish('shellfish', 'Shellfish'),
  sesame('sesame', 'Sesame');

  const AllergenGroup(this.wireValue, this.label);
  final String wireValue;
  final String label;

  static AllergenGroup? fromToken(String raw) {
    final t = raw.trim().toLowerCase();
    if (t.isEmpty) return null;
    if (t.contains('dairy') || t == 'milk' || t.contains('lactose') || t == 'paneer' || t == 'curd' || t == 'yogurt' || t == 'cheese' || t == 'ghee' || t == 'butter') {
      return AllergenGroup.dairy;
    }
    if (t == 'egg' || t == 'eggs' || t.contains('egg')) return AllergenGroup.egg;
    if (t.contains('peanut') || t.contains('groundnut')) return AllergenGroup.peanut;
    if (t.contains('tree_nut') || t.contains('treenut') || t.contains('almond') || t.contains('cashew') || t.contains('walnut') || t.contains('pistachio')) {
      return AllergenGroup.treeNut;
    }
    if (t == 'soy' || t.contains('soy') || t.contains('tofu') || t.contains('soya')) return AllergenGroup.soy;
    if (t.contains('gluten') || t.contains('wheat') || t == 'atta' || t == 'roti') return AllergenGroup.gluten;
    if (t == 'fish' || t.contains('salmon') || t.contains('tuna')) return AllergenGroup.fish;
    if (t.contains('shellfish') || t.contains('prawn') || t.contains('shrimp') || t.contains('crab')) return AllergenGroup.shellfish;
    if (t.contains('sesame') || t == 'til') return AllergenGroup.sesame;
    return null;
  }
}

/// Consented user dietary preferences, allergies, and constraints used to
/// keep observations and suggestions safe and aligned with user preferences.
class UserDietaryPreferences {
  const UserDietaryPreferences({
    this.dietType = 'unspecified', // unspecified | omnivore | vegetarian | eggetarian | vegan
    this.allergies = const [],
    this.allergenGroups = const {},
    this.excludedIngredients = const [],
    this.medicalConditions = const [],
    this.mealsPerDayPreference = 3,
    this.practicalCookingLevel = 'moderate', // quick | moderate | elaborate
    this.fitnessGoal,
    this.nutritionGoals,
    this.hasExplicitHealthConsent = false,
  });

  final String dietType;
  final List<String> allergies;
  final Set<AllergenGroup> allergenGroups;
  final List<String> excludedIngredients;
  final List<String> medicalConditions;
  final int mealsPerDayPreference;
  final String practicalCookingLevel;
  final String? fitnessGoal;
  final NutritionGoals? nutritionGoals;
  final bool hasExplicitHealthConsent;

  bool get hasConfiguredDiet =>
      dietType.trim().isNotEmpty && dietType.trim().toLowerCase() != 'unspecified';

  Set<AllergenGroup> get effectiveAllergenGroups {
    final resolved = <AllergenGroup>{...allergenGroups};
    for (final raw in [...allergies, ...excludedIngredients]) {
      final parsed = AllergenGroup.fromToken(raw);
      if (parsed != null) resolved.add(parsed);
    }
    return resolved;
  }

  List<String> get allExclusions =>
      {...allergies, ...excludedIngredients}
          .map((e) => e.trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toList();

  /// Word-boundary aware exclusion check to prevent partial substring accidents
  /// while catching singular/plural forms.
  static bool textMatchesExclusion(String haystack, String exclusionToken) {
    final cleanToken = exclusionToken.trim().toLowerCase();
    if (cleanToken.isEmpty) return false;
    final cleanText = haystack.toLowerCase();
    final escaped = RegExp.escape(cleanToken);
    final pattern = RegExp('(?:^|[^a-z0-9])${escaped}s?(?:\$|[^a-z0-9])');
    if (pattern.hasMatch(cleanText)) return true;
    return cleanText.contains(cleanToken);
  }

  UserDietaryPreferences copyWith({
    String? dietType,
    List<String>? allergies,
    Set<AllergenGroup>? allergenGroups,
    List<String>? excludedIngredients,
    List<String>? medicalConditions,
    int? mealsPerDayPreference,
    String? practicalCookingLevel,
    String? fitnessGoal,
    NutritionGoals? nutritionGoals,
    bool? hasExplicitHealthConsent,
  }) {
    return UserDietaryPreferences(
      dietType: dietType ?? this.dietType,
      allergies: allergies ?? this.allergies,
      allergenGroups: allergenGroups ?? this.allergenGroups,
      excludedIngredients: excludedIngredients ?? this.excludedIngredients,
      medicalConditions: medicalConditions ?? this.medicalConditions,
      mealsPerDayPreference: mealsPerDayPreference ?? this.mealsPerDayPreference,
      practicalCookingLevel: practicalCookingLevel ?? this.practicalCookingLevel,
      fitnessGoal: fitnessGoal ?? this.fitnessGoal,
      nutritionGoals: nutritionGoals ?? this.nutritionGoals,
      hasExplicitHealthConsent:
          hasExplicitHealthConsent ?? this.hasExplicitHealthConsent,
    );
  }

  Map<String, dynamic> toJson() => {
    'diet_type': dietType,
    'allergies': allergies,
    'allergen_groups': allergenGroups.map((a) => a.wireValue).toList(),
    'excluded_ingredients': excludedIngredients,
    'medical_conditions': medicalConditions,
    'meals_per_day_preference': mealsPerDayPreference,
    'practical_cooking_level': practicalCookingLevel,
    if (fitnessGoal != null) 'fitness_goal': fitnessGoal,
    if (nutritionGoals != null && nutritionGoals!.hasAnyTarget)
      'nutrition_goals': nutritionGoals!.toApiJson(),
    'has_explicit_health_consent': hasExplicitHealthConsent,
  };

  factory UserDietaryPreferences.fromJson(Map<String, dynamic> json) {
    final rawAllergies = (json['allergies'] as List?)
            ?.map((e) => e.toString())
            .toList() ??
        const <String>[];
    final rawGroups = <AllergenGroup>{};
    if (json['allergen_groups'] is List) {
      for (final g in json['allergen_groups'] as List) {
        for (final val in AllergenGroup.values) {
          if (val.wireValue == g.toString()) rawGroups.add(val);
        }
      }
    }
    return UserDietaryPreferences(
      dietType: (json['diet_type'] ?? 'unspecified').toString(),
      allergies: rawAllergies,
      allergenGroups: rawGroups,
      excludedIngredients: (json['excluded_ingredients'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          const <String>[],
      medicalConditions: (json['medical_conditions'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          const <String>[],
      mealsPerDayPreference:
          (json['meals_per_day_preference'] as num?)?.toInt() ?? 3,
      practicalCookingLevel:
          (json['practical_cooking_level'] ?? 'moderate').toString(),
      fitnessGoal: json['fitness_goal']?.toString(),
      nutritionGoals: json['nutrition_goals'] is Map
          ? NutritionGoals.fromJson(
              Map<String, dynamic>.from(json['nutrition_goals'] as Map),
            )
          : null,
      hasExplicitHealthConsent: json['has_explicit_health_consent'] == true,
    );
  }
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

    // 3. Repeatedly unlogged meals (distinguishing missing entries from skipped meals)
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
                '${meal.label} has not been logged on most tracked days ($loggedCount of $recordedDays recorded days); unlogged days are excluded from daily averages.',
            evidenceSummary:
                'Logged $loggedCount/$recordedDays days in the last $safeWindow days (zero-intake never inferred).',
            limitations:
                'Reflects unrecorded diary entries rather than confirmed skipped meals.',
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

    // 6. Contextual activity + nutrition observation using approved HealthSync metrics
    if (healthSummary != null &&
        (healthSummary.steps > 0 || healthSummary.activeCalories > 0)) {
      final parts = <String>[
        if (healthSummary.steps > 0) '${healthSummary.steps} recorded steps',
        if (healthSummary.activeCalories > 0)
          '~${healthSummary.activeCalories.round()} kcal active energy',
        if (healthSummary.sleepMinutes != null && healthSummary.sleepMinutes! > 0)
          '${(healthSummary.sleepMinutes! / 60).toStringAsFixed(1)}h sleep',
      ];
      observations.add(
        NutritionObservation(
          id: 'activity_nutrition_context_$safeWindow',
          category: ObservationCategory.proteinVariance,
          windowDays: safeWindow,
          recordedDays: recordedDays,
          dataCompleteness: completeness,
          message:
              'Alongside your synced activity (${parts.join(', ')}), your recorded average is ${avgCal.round()} kcal and ${avgPro}g protein across $recordedDays tracked days.',
          evidenceSummary:
              'Combines approved Health Summary metrics with $recordedDays/$safeWindow tracked diary days. $estimationCaveat',
          limitations:
              'Observational wellness summary only; does not infer clinical needs or causation.',
          confidence: completeness >= 0.7 ? 'high' : 'medium',
          contextualCtas: const [
            'Suggest a breakfast option',
            'Help me plan meals',
          ],
        ),
      );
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
              'Recorded preferences (${dietaryPreferences.dietType}) and listed exclusions are applied to suggestions. This is not clinical nutrition advice—consult your clinician for condition-specific guidance.',
          evidenceSummary:
              'Active exclusions: ${dietaryPreferences.allExclusions.length}.',
          limitations: 'Cannot guarantee clinical suitability or absence of trace allergens.',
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
