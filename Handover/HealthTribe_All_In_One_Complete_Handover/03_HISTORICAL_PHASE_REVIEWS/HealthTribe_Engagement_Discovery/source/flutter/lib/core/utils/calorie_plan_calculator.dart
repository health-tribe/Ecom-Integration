import 'dart:math' as math;

import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/user_profile_extended_model.dart';
import 'package:health_tribe_app/core/services/onboarding_service.dart';

/// Immutable nutrition & wellness plan derived from user profile & goals.
class CaloriePlanResult {
  final int calories;
  final int protein;
  final int fats;
  final int carbs;
  final int fiber;
  final int waterMl;
  final double bmi;
  final String bmiCategory;
  final int bmr;
  final int tdee;
  final double expectedWeeklyWeightChange;
  final int daysToGoal;
  final int weeksToGoal;
  final DateTime estimatedGoalDate;

  const CaloriePlanResult({
    required this.calories,
    required this.protein,
    required this.fats,
    required this.carbs,
    required this.fiber,
    required this.waterMl,
    required this.bmi,
    required this.bmiCategory,
    required this.bmr,
    required this.tdee,
    required this.expectedWeeklyWeightChange,
    required this.daysToGoal,
    required this.weeksToGoal,
    required this.estimatedGoalDate,
  });

  NutritionGoals toNutritionGoals() {
    return NutritionGoals(
      dailyCalories: calories.toDouble(),
      dailyProtein: protein.toDouble(),
      dailyCarbs: carbs.toDouble(),
      dailyFat: fats.toDouble(),
      dailyFiber: fiber.toDouble(),
    );
  }
}

/// Shared Mifflin-St Jeor + macro + hydration calculator used across onboarding,
/// settings, and silent goal backfill so targets never diverge across screens.
class CaloriePlanCalculator {
  const CaloriePlanCalculator._();

  static const Map<String, int> _ageCategoryMidpoints = {
    '18-25': 21,
    '26-35': 30,
    '36-45': 40,
    '46-55': 50,
    '55+': 60,
  };

  /// Maps an onboarding age bracket label (e.g. `26-35`) to a representative age.
  static int ageFromCategory(String? ageCategory, {int fallback = 25}) {
    final normalized = (ageCategory ?? '').trim();
    if (_ageCategoryMidpoints.containsKey(normalized)) {
      return _ageCategoryMidpoints[normalized]!;
    }
    if (normalized.contains('18')) return 21;
    if (normalized.contains('26')) return 30;
    if (normalized.contains('36') || normalized.contains('43')) return 40;
    if (normalized.contains('46') || normalized.contains('50')) return 50;
    if (normalized.contains('55')) return 60;
    return fallback;
  }

  /// Resolves an adult age in `[18, 120]` from explicit age, ISO DOB, or age bracket.
  static int resolveAge({
    int? explicitAge,
    String? dateOfBirth,
    String? ageCategory,
    int fallback = 25,
    DateTime? now,
  }) {
    if (explicitAge != null && explicitAge >= 13 && explicitAge <= 120) {
      return explicitAge.clamp(18, 120);
    }

    final dobStr = (dateOfBirth ?? '').trim();
    final dob = dobStr.isNotEmpty ? DateTime.tryParse(dobStr) : null;
    if (dob != null) {
      final ref = now ?? DateTime.now();
      int age = ref.year - dob.year;
      if (ref.month < dob.month ||
          (ref.month == dob.month && ref.day < dob.day)) {
        age--;
      }
      if (age >= 13 && age <= 120) {
        return age.clamp(18, 120);
      }
    }

    if (ageCategory != null && ageCategory.trim().isNotEmpty) {
      return ageFromCategory(ageCategory, fallback: fallback).clamp(18, 120);
    }

    return fallback.clamp(18, 120);
  }

  /// Resolves an activity multiplier from workout frequency or descriptive activity level.
  static double activityMultiplier({
    String? workoutFrequency,
    String? activityLevel,
  }) {
    final activity = (activityLevel ?? '').trim().toLowerCase();
    if (activity.isNotEmpty) {
      if (activity.contains('sedentary')) return 1.2;
      if (activity.contains('lightly')) return 1.375;
      if (activity.contains('moderately') || activity.contains('moderate')) {
        return 1.55;
      }
      if (activity.contains('very')) return 1.725;
      if (activity.contains('super')) return 1.9;
      if (activity.contains('enough') || activity.contains('can')) return 2.1;
    }

    final freq = (workoutFrequency ?? '').trim().toLowerCase();
    if (freq.startsWith('0')) return 1.2;
    if (freq.startsWith('1')) return 1.375;
    if (freq.startsWith('3')) return 1.55;
    if (freq.startsWith('5') || freq.startsWith('7') || freq.contains('plus')) {
      return 1.8;
    }

    return 1.375;
  }

  /// Calculates daily calories, macros, hydration, BMI/BMR/TDEE, and goal timeline.
  static CaloriePlanResult calculate({
    required double weightKg,
    required double heightCm,
    required int age,
    required UserGender? gender,
    required FitnessGoal fitnessGoal,
    String? workoutFrequency,
    String? activityLevel,
    String? dietPreference,
    double? targetWeightKg,
    DateTime? now,
  }) {
    final safeWeight = weightKg > 0 ? weightKg : 70.0;
    final safeHeight = heightCm > 0 ? heightCm : 170.0;
    final safeAge = age.clamp(18, 120);
    final isMale = gender == UserGender.male;

    final heightMeters = safeHeight / 100.0;
    final bmi = safeWeight / (heightMeters * heightMeters);
    final String bmiCategory;
    if (bmi < 18.5) {
      bmiCategory = 'Underweight';
    } else if (bmi < 25.0) {
      bmiCategory = 'Healthy';
    } else if (bmi < 30.0) {
      bmiCategory = 'Overweight';
    } else {
      bmiCategory = 'Obese';
    }

    final double bmr = isMale
        ? (10.0 * safeWeight + 6.25 * safeHeight - 5.0 * safeAge + 5.0)
        : (10.0 * safeWeight + 6.25 * safeHeight - 5.0 * safeAge - 161.0);

    final multiplier = activityMultiplier(
      workoutFrequency: workoutFrequency,
      activityLevel: activityLevel,
    );
    final tdee = bmr * multiplier;

    double targetCalories = tdee;
    double expectedWeeklyWeightChange = 0.0;

    switch (fitnessGoal) {
      case FitnessGoal.weightLoss:
        targetCalories = tdee - 500.0;
        expectedWeeklyWeightChange = -0.5;
      case FitnessGoal.muscleGain:
        targetCalories = tdee + 300.0;
        expectedWeeklyWeightChange = 0.25;
      case FitnessGoal.weightGain:
        targetCalories = tdee + 400.0;
        expectedWeeklyWeightChange = 0.4;
      case FitnessGoal.maintenance:
      case FitnessGoal.endurance:
      case FitnessGoal.improveNutrition:
      case FitnessGoal.unknown:
        targetCalories = tdee;
        expectedWeeklyWeightChange = 0.0;
    }

    final minSafeCalories = isMale ? 1500.0 : 1200.0;
    if (targetCalories < minSafeCalories) {
      targetCalories = minSafeCalories;
    }

    final dietLower = (dietPreference ?? '').trim().toLowerCase();
    final double proteinG;
    final double fatsG;
    final double carbsG;
    final double fiberG = (targetCalories / 1000.0 * 14.0).clamp(25.0, 45.0);

    if (dietLower.contains('keto')) {
      proteinG = (targetCalories * 0.25) / 4.0;
      fatsG = (targetCalories * 0.70) / 9.0;
      carbsG = (targetCalories * 0.05) / 4.0;
    } else if (dietLower.contains('low carb')) {
      proteinG = (targetCalories * 0.35) / 4.0;
      fatsG = (targetCalories * 0.40) / 9.0;
      carbsG = (targetCalories * 0.25) / 4.0;
    } else if (dietLower.contains('high protein')) {
      proteinG = (targetCalories * 0.35) / 4.0;
      fatsG = (targetCalories * 0.25) / 9.0;
      carbsG = (targetCalories * 0.40) / 4.0;
    } else if (dietLower.contains('mediterranean')) {
      proteinG = (targetCalories * 0.25) / 4.0;
      fatsG = (targetCalories * 0.35) / 9.0;
      carbsG = (targetCalories * 0.40) / 4.0;
    } else {
      proteinG = (safeWeight * 2.0).clamp(60.0, 220.0);
      fatsG = ((targetCalories * 0.25) / 9.0).clamp(35.0, 95.0);
      final remainingCalories =
          targetCalories - (proteinG * 4.0) - (fatsG * 9.0);
      carbsG = (remainingCalories / 4.0).clamp(50.0, 450.0);
    }

    final waterMl = (safeWeight * 35.0).round();

    int daysToGoal = 90;
    if (targetWeightKg != null && (safeWeight - targetWeightKg).abs() > 0.1) {
      final weightDiff = (safeWeight - targetWeightKg).abs();
      if (fitnessGoal == FitnessGoal.weightLoss) {
        final deficit = (tdee - targetCalories).clamp(100.0, 1000.0);
        daysToGoal = math.max(7, ((weightDiff * 7700.0) / deficit).round());
      } else if (fitnessGoal == FitnessGoal.muscleGain ||
          fitnessGoal == FitnessGoal.weightGain) {
        final surplus = (targetCalories - tdee).clamp(100.0, 1000.0);
        daysToGoal = math.max(7, ((weightDiff * 7700.0) / surplus).round());
      }
    }

    final weeksToGoal = math.max(1, (daysToGoal / 7.0).ceil());
    final referenceDate = now ?? DateTime.now();

    return CaloriePlanResult(
      calories: targetCalories.round(),
      protein: proteinG.round(),
      fats: fatsG.round(),
      carbs: carbsG.round(),
      fiber: fiberG.round(),
      waterMl: waterMl,
      bmi: double.parse(bmi.toStringAsFixed(1)),
      bmiCategory: bmiCategory,
      bmr: bmr.round(),
      tdee: tdee.round(),
      expectedWeeklyWeightChange: expectedWeeklyWeightChange,
      daysToGoal: daysToGoal,
      weeksToGoal: weeksToGoal,
      estimatedGoalDate: referenceDate.add(Duration(days: daysToGoal)),
    );
  }

  /// Balanced macro breakdown when the user customizes a daily calorie target manually.
  static NutritionGoals macrosForCalories(int targetCalories) {
    final safeCalories = targetCalories.clamp(800, 10000);
    final protein = (safeCalories * 0.25 / 4).round().toDouble();
    final carbs = (safeCalories * 0.50 / 4).round().toDouble();
    final fat = (safeCalories * 0.25 / 9).round().toDouble();
    final fiber = ((safeCalories / 1000.0) * 14.0).clamp(25.0, 45.0).round().toDouble();

    return NutritionGoals(
      dailyCalories: safeCalories.toDouble(),
      dailyProtein: protein,
      dailyCarbs: carbs,
      dailyFat: fat,
      dailyFiber: fiber,
    );
  }

  /// Attempts to compute a [CaloriePlanResult] from onboarding answers and/or
  /// `/api/user/profile` for silent goal backfill when nutrition goals are missing.
  static CaloriePlanResult? tryCalculateFromSources({
    Map<String, dynamic>? onboardingData,
    UserProfileExtended? profile,
  }) {
    final demo = onboardingData?['demographics'] as Map<String, dynamic>?;
    final goals = onboardingData?['goals'] as Map<String, dynamic>?;
    final fitness = onboardingData?['fitness'] as Map<String, dynamic>?;
    final nutrition = onboardingData?['nutrition'] as Map<String, dynamic>?;

    final rawWeight = demo?['wt'];
    final double? weightKg = (rawWeight is num && rawWeight > 0)
        ? rawWeight.toDouble()
        : (profile?.weightKg != null && profile!.weightKg! > 0
              ? profile.weightKg
              : null);

    final rawHeight = demo?['ht'];
    final double? heightCm = (rawHeight is num && rawHeight > 0)
        ? rawHeight.toDouble()
        : (profile?.heightCm != null && profile!.heightCm! > 0
              ? profile.heightCm
              : null);

    if (weightKg == null || heightCm == null) {
      return null;
    }

    final genStr = demo?['gen']?.toString();
    final parsedGen = UserGender.fromApi(genStr);
    final gender = parsedGen != UserGender.unknown
        ? parsedGen
        : (profile?.gender ?? UserGender.unknown);

    final ageCat = demo?['age_cat']?.toString();
    final age = resolveAge(
      explicitAge: profile?.age,
      dateOfBirth: profile?.dateOfBirth,
      ageCategory: ageCat,
    );

    final fitGoalCode = goals?['fit_goal']?.toString();
    final parsedFitGoal = FitnessGoal.fromApi(fitGoalCode);
    final fitnessGoal = parsedFitGoal != FitnessGoal.unknown
        ? parsedFitGoal
        : (profile?.fitnessGoal ?? FitnessGoal.maintenance);

    final rawWoFreq = fitness?['wo_freq']?.toString();
    final workoutFreq = (rawWoFreq != null && rawWoFreq.isNotEmpty)
        ? OnboardingService.decodeWorkoutFrequency(rawWoFreq)
        : null;

    final rawFoodPref = nutrition?['food_pref']?.toString();
    final dietPref = (rawFoodPref != null && rawFoodPref.isNotEmpty)
        ? OnboardingService.decodeFoodPreference(rawFoodPref)
        : null;

    return calculate(
      weightKg: weightKg,
      heightCm: heightCm,
      age: age,
      gender: gender,
      fitnessGoal: fitnessGoal,
      workoutFrequency: workoutFreq,
      dietPreference: dietPref,
    );
  }
}
