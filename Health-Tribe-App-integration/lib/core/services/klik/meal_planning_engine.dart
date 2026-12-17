import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:health_tribe_app/core/database/local_cache_store.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/saved_meal_model.dart';
import 'package:health_tribe_app/core/services/klik/klik_session_guard.dart';
import 'package:health_tribe_app/core/services/klik/nutrition_trend_engine.dart';

enum GroceryCategory {
  vegetablesAndFruits('Vegetables and fruits'),
  grainsAndPulses('Grains and pulses'),
  dairyAndAlternatives('Dairy and alternatives'),
  proteinSources('Eggs or permitted protein sources'),
  pantryIngredients('Pantry ingredients');

  const GroceryCategory(this.label);
  final String label;
}

class PlannedIngredient {
  const PlannedIngredient({
    required this.name,
    required this.category,
    this.approximateQuantity,
    this.allergenTags = const {},
    this.reliableUnitAmount,
    this.reliableUnitLabel,
  });

  final String name;
  final GroceryCategory category;
  final String? approximateQuantity;
  final Set<AllergenGroup> allergenTags;
  final double? reliableUnitAmount;
  final String? reliableUnitLabel;

  Map<String, dynamic> toJson() => {
    'name': name,
    'category': category.label,
    if (approximateQuantity != null) 'approximate_quantity': approximateQuantity,
    if (allergenTags.isNotEmpty)
      'allergen_tags': allergenTags.map((a) => a.wireValue).toList(),
    if (reliableUnitAmount != null) 'reliable_unit_amount': reliableUnitAmount,
    if (reliableUnitLabel != null) 'reliable_unit_label': reliableUnitLabel,
  };

  factory PlannedIngredient.fromJson(Map<String, dynamic> json) {
    final catLabel = json['category']?.toString() ?? '';
    final category = GroceryCategory.values.firstWhere(
      (c) => c.label == catLabel,
      orElse: () => GroceryCategory.pantryIngredients,
    );
    final tags = <AllergenGroup>{};
    if (json['allergen_tags'] is List) {
      for (final raw in json['allergen_tags'] as List) {
        final match = AllergenGroup.fromToken(raw.toString());
        if (match != null) tags.add(match);
      }
    } else {
      final inferred = AllergenGroup.fromToken((json['name'] ?? '').toString());
      if (inferred != null) tags.add(inferred);
    }
    return PlannedIngredient(
      name: (json['name'] ?? '').toString(),
      category: category,
      approximateQuantity: json['approximate_quantity']?.toString(),
      allergenTags: tags,
      reliableUnitAmount: (json['reliable_unit_amount'] as num?)?.toDouble(),
      reliableUnitLabel: json['reliable_unit_label']?.toString(),
    );
  }
}

class PlannedMealSlot {
  const PlannedMealSlot({
    required this.mealType,
    required this.title,
    required this.ingredients,
    required this.estimatedCalories,
    required this.estimatedProtein,
    required this.estimatedFiber,
    this.isFromSavedMeal = false,
  });

  final NutritionMealType mealType;
  final String title;
  final List<PlannedIngredient> ingredients;
  final int estimatedCalories;
  final int estimatedProtein;
  final int estimatedFiber;
  final bool isFromSavedMeal;

  PlannedMealSlot copyWith({
    String? title,
    List<PlannedIngredient>? ingredients,
    int? estimatedCalories,
    int? estimatedProtein,
    int? estimatedFiber,
    bool? isFromSavedMeal,
  }) {
    return PlannedMealSlot(
      mealType: mealType,
      title: title ?? this.title,
      ingredients: ingredients ?? this.ingredients,
      estimatedCalories: estimatedCalories ?? this.estimatedCalories,
      estimatedProtein: estimatedProtein ?? this.estimatedProtein,
      estimatedFiber: estimatedFiber ?? this.estimatedFiber,
      isFromSavedMeal: isFromSavedMeal ?? this.isFromSavedMeal,
    );
  }

  Map<String, dynamic> toJson() => {
    'meal_type': mealType.apiValue,
    'title': title,
    'ingredients': ingredients.map((e) => e.toJson()).toList(),
    'estimated_calories': estimatedCalories,
    'estimated_protein': estimatedProtein,
    'estimated_fiber': estimatedFiber,
    'is_from_saved_meal': isFromSavedMeal,
  };

  factory PlannedMealSlot.fromJson(Map<String, dynamic> json) {
    final rawIng = json['ingredients'];
    return PlannedMealSlot(
      mealType: nutritionMealTypeFromValue(json['meal_type']?.toString()),
      title: (json['title'] ?? '').toString(),
      ingredients: rawIng is List
          ? rawIng
                .whereType<Map>()
                .map(
                  (e) => PlannedIngredient.fromJson(
                    Map<String, dynamic>.from(e),
                  ),
                )
                .toList()
          : const [],
      estimatedCalories: (json['estimated_calories'] as num?)?.toInt() ?? 0,
      estimatedProtein: (json['estimated_protein'] as num?)?.toInt() ?? 0,
      estimatedFiber: (json['estimated_fiber'] as num?)?.toInt() ?? 0,
      isFromSavedMeal: json['is_from_saved_meal'] == true,
    );
  }
}

class PlannedDay {
  const PlannedDay({required this.dayNumber, required this.meals});

  final int dayNumber;
  final Map<NutritionMealType, PlannedMealSlot> meals;

  Map<String, dynamic> toJson() => {
    'day_number': dayNumber,
    'meals': meals.map((k, v) => MapEntry(k.apiValue, v.toJson())),
  };

  factory PlannedDay.fromJson(Map<String, dynamic> json) {
    final rawMeals = json['meals'];
    final map = <NutritionMealType, PlannedMealSlot>{};
    if (rawMeals is Map) {
      for (final e in rawMeals.entries) {
        if (e.value is Map) {
          final mt = nutritionMealTypeFromValue(e.key.toString());
          map[mt] = PlannedMealSlot.fromJson(
            Map<String, dynamic>.from(e.value as Map),
          );
        }
      }
    }
    return PlannedDay(
      dayNumber: (json['day_number'] as num?)?.toInt() ?? 1,
      meals: map,
    );
  }
}

class SevenDayMealPlan {
  const SevenDayMealPlan({
    required this.planId,
    required this.accountId,
    required this.days,
    required this.isConfirmed,
    required this.createdAt,
    this.version = 1,
    this.isCancelled = false,
    this.isLimitedByConstraints = false,
    this.constraintNotice,
  });

  final String planId;
  final String accountId;
  final List<PlannedDay> days;
  final bool isConfirmed;
  final DateTime createdAt;
  final int version;
  final bool isCancelled;
  final bool isLimitedByConstraints;
  final String? constraintNotice;

  bool get hasAllSevenDaysComplete =>
      days.length == 7 && days.every((d) => d.meals.isNotEmpty);

  SevenDayMealPlan copyWith({
    List<PlannedDay>? days,
    bool? isConfirmed,
    int? version,
    bool? isCancelled,
    bool? isLimitedByConstraints,
    String? constraintNotice,
  }) {
    return SevenDayMealPlan(
      planId: planId,
      accountId: accountId,
      days: days ?? this.days,
      isConfirmed: isConfirmed ?? this.isConfirmed,
      createdAt: createdAt,
      version: version ?? this.version,
      isCancelled: isCancelled ?? this.isCancelled,
      isLimitedByConstraints:
          isLimitedByConstraints ?? this.isLimitedByConstraints,
      constraintNotice: constraintNotice ?? this.constraintNotice,
    );
  }

  Map<String, dynamic> toJson() => {
    'plan_id': planId,
    'account_id': accountId,
    'days': days.map((d) => d.toJson()).toList(),
    'is_confirmed': isConfirmed,
    'created_at': createdAt.toUtc().toIso8601String(),
    'version': version,
    'is_cancelled': isCancelled,
    'is_limited_by_constraints': isLimitedByConstraints,
    if (constraintNotice != null) 'constraint_notice': constraintNotice,
  };

  factory SevenDayMealPlan.fromJson(Map<String, dynamic> json) {
    final rawDays = json['days'];
    return SevenDayMealPlan(
      planId: (json['plan_id'] ?? '').toString(),
      accountId: (json['account_id'] ?? '').toString(),
      days: rawDays is List
          ? rawDays
                .whereType<Map>()
                .map((d) => PlannedDay.fromJson(Map<String, dynamic>.from(d)))
                .toList()
          : const [],
      isConfirmed: json['is_confirmed'] == true,
      createdAt:
          DateTime.tryParse((json['created_at'] ?? '').toString()) ??
          DateTime.now().toUtc(),
      version: (json['version'] as num?)?.toInt() ?? 1,
      isCancelled: json['is_cancelled'] == true,
      isLimitedByConstraints: json['is_limited_by_constraints'] == true,
      constraintNotice: json['constraint_notice']?.toString(),
    );
  }
}

class ConsolidatedGroceryItem {
  const ConsolidatedGroceryItem({
    required this.ingredientName,
    required this.category,
    required this.mealOccurrences,
    this.approximateNotes = const [],
    this.totalReliableAmount,
    this.reliableUnitLabel,
  });

  final String ingredientName;
  final GroceryCategory category;
  final int mealOccurrences;
  final List<String> approximateNotes;
  final double? totalReliableAmount;
  final String? reliableUnitLabel;

  /// Displays reliable consolidated quantity if established, or honest
  /// approximate meal count without fabricating unestablished household weights.
  String get quantityDisplay {
    if (totalReliableAmount != null &&
        totalReliableAmount! > 0 &&
        reliableUnitLabel != null &&
        reliableUnitLabel!.isNotEmpty) {
      final rounded = totalReliableAmount == totalReliableAmount!.roundToDouble()
          ? totalReliableAmount!.toInt().toString()
          : totalReliableAmount!.toStringAsFixed(1);
      return '$rounded $reliableUnitLabel ($mealOccurrences meals)';
    }
    if (approximateNotes.isNotEmpty) {
      return '$mealOccurrences meals · qty approx (${approximateNotes.first})';
    }
    return '$mealOccurrences meals (qty approx/household dependent)';
  }
}

/// Seven-day meal planner and categorized grocery list engine.
///
/// Strictly separated from diary entries, challenge points, nutrition goals,
/// and commerce orders: confirming a plan or generating a grocery list never
/// logs meals or triggers purchases.
class MealPlanningEngine {
  const MealPlanningEngine._();

  static const String _planPrefix = 'klik_meal_plans';
  static const Uuid _uuid = Uuid();

  @visibleForTesting
  static Future<bool> Function(SevenDayMealPlan plan)? testPlanSaver;

  static final List<PlannedMealSlot> _templateCatalog = [
    // Breakfasts
    const PlannedMealSlot(
      mealType: NutritionMealType.breakfast,
      title: 'Vegetable Poha with Peanuts',
      estimatedCalories: 310,
      estimatedProtein: 8,
      estimatedFiber: 5,
      ingredients: [
        PlannedIngredient(name: 'Flattened rice (Poha)', category: GroceryCategory.grainsAndPulses),
        PlannedIngredient(name: 'Onion', category: GroceryCategory.vegetablesAndFruits),
        PlannedIngredient(name: 'Green peas', category: GroceryCategory.vegetablesAndFruits),
        PlannedIngredient(
          name: 'Peanuts',
          category: GroceryCategory.pantryIngredients,
          allergenTags: {AllergenGroup.peanut},
        ),
      ],
    ),
    const PlannedMealSlot(
      mealType: NutritionMealType.breakfast,
      title: 'Oats Porridge with Chia & Banana',
      estimatedCalories: 330,
      estimatedProtein: 11,
      estimatedFiber: 8,
      ingredients: [
        PlannedIngredient(
          name: 'Rolled oats',
          category: GroceryCategory.grainsAndPulses,
          allergenTags: {AllergenGroup.gluten},
        ),
        PlannedIngredient(
          name: 'Banana',
          category: GroceryCategory.vegetablesAndFruits,
          reliableUnitAmount: 1,
          reliableUnitLabel: 'piece',
        ),
        PlannedIngredient(
          name: 'Dairy milk',
          category: GroceryCategory.dairyAndAlternatives,
          allergenTags: {AllergenGroup.dairy},
        ),
        PlannedIngredient(name: 'Chia seeds', category: GroceryCategory.pantryIngredients),
      ],
    ),
    const PlannedMealSlot(
      mealType: NutritionMealType.breakfast,
      title: 'Boiled Eggs & Whole Wheat Toast',
      estimatedCalories: 320,
      estimatedProtein: 18,
      estimatedFiber: 4,
      ingredients: [
        PlannedIngredient(
          name: 'Eggs',
          category: GroceryCategory.proteinSources,
          allergenTags: {AllergenGroup.egg},
          reliableUnitAmount: 2,
          reliableUnitLabel: 'eggs',
        ),
        PlannedIngredient(
          name: 'Whole wheat bread',
          category: GroceryCategory.grainsAndPulses,
          allergenTags: {AllergenGroup.gluten},
          reliableUnitAmount: 2,
          reliableUnitLabel: 'slices',
        ),
        PlannedIngredient(name: 'Tomato', category: GroceryCategory.vegetablesAndFruits),
      ],
    ),
    const PlannedMealSlot(
      mealType: NutritionMealType.breakfast,
      title: 'Moong Dal Chilla with Mint Chutney',
      estimatedCalories: 290,
      estimatedProtein: 14,
      estimatedFiber: 6,
      ingredients: [
        PlannedIngredient(name: 'Yellow moong dal', category: GroceryCategory.grainsAndPulses),
        PlannedIngredient(name: 'Spinach', category: GroceryCategory.vegetablesAndFruits),
        PlannedIngredient(name: 'Coriander & mint', category: GroceryCategory.vegetablesAndFruits),
      ],
    ),
    // Lunches
    const PlannedMealSlot(
      mealType: NutritionMealType.lunch,
      title: 'Dal Tadka, Brown Rice & Cucumber Salad',
      estimatedCalories: 490,
      estimatedProtein: 18,
      estimatedFiber: 10,
      ingredients: [
        PlannedIngredient(name: 'Toor dal', category: GroceryCategory.grainsAndPulses),
        PlannedIngredient(name: 'Brown rice', category: GroceryCategory.grainsAndPulses),
        PlannedIngredient(name: 'Cucumber', category: GroceryCategory.vegetablesAndFruits),
        PlannedIngredient(name: 'Tomato', category: GroceryCategory.vegetablesAndFruits),
        PlannedIngredient(name: 'Turmeric & cumin', category: GroceryCategory.pantryIngredients),
      ],
    ),
    const PlannedMealSlot(
      mealType: NutritionMealType.lunch,
      title: 'Rajma Chawal with Onion Salad',
      estimatedCalories: 520,
      estimatedProtein: 19,
      estimatedFiber: 12,
      ingredients: [
        PlannedIngredient(name: 'Kidney beans (Rajma)', category: GroceryCategory.grainsAndPulses),
        PlannedIngredient(name: 'Basmati or brown rice', category: GroceryCategory.grainsAndPulses),
        PlannedIngredient(name: 'Onion', category: GroceryCategory.vegetablesAndFruits),
        PlannedIngredient(name: 'Tomato', category: GroceryCategory.vegetablesAndFruits),
      ],
    ),
    const PlannedMealSlot(
      mealType: NutritionMealType.lunch,
      title: 'Grilled Chicken Bowl with Quinoa & Greens',
      estimatedCalories: 510,
      estimatedProtein: 36,
      estimatedFiber: 7,
      ingredients: [
        PlannedIngredient(name: 'Chicken breast', category: GroceryCategory.proteinSources),
        PlannedIngredient(name: 'Quinoa', category: GroceryCategory.grainsAndPulses),
        PlannedIngredient(name: 'Spinach', category: GroceryCategory.vegetablesAndFruits),
        PlannedIngredient(name: 'Bell pepper', category: GroceryCategory.vegetablesAndFruits),
        PlannedIngredient(name: 'Olive oil', category: GroceryCategory.pantryIngredients),
      ],
    ),
    // Dinners
    const PlannedMealSlot(
      mealType: NutritionMealType.dinner,
      title: 'Palak Paneer with 2 Whole Wheat Rotis',
      estimatedCalories: 460,
      estimatedProtein: 20,
      estimatedFiber: 8,
      ingredients: [
        PlannedIngredient(name: 'Spinach', category: GroceryCategory.vegetablesAndFruits),
        PlannedIngredient(
          name: 'Paneer',
          category: GroceryCategory.dairyAndAlternatives,
          allergenTags: {AllergenGroup.dairy},
        ),
        PlannedIngredient(
          name: 'Whole wheat flour (Atta)',
          category: GroceryCategory.grainsAndPulses,
          allergenTags: {AllergenGroup.gluten},
        ),
        PlannedIngredient(name: 'Garlic & ginger', category: GroceryCategory.pantryIngredients),
      ],
    ),
    const PlannedMealSlot(
      mealType: NutritionMealType.dinner,
      title: 'Stir-fried Tofu & Mixed Vegetables with Rice',
      estimatedCalories: 430,
      estimatedProtein: 21,
      estimatedFiber: 9,
      ingredients: [
        PlannedIngredient(
          name: 'Tofu',
          category: GroceryCategory.proteinSources,
          allergenTags: {AllergenGroup.soy},
        ),
        PlannedIngredient(name: 'Broccoli', category: GroceryCategory.vegetablesAndFruits),
        PlannedIngredient(name: 'Carrot', category: GroceryCategory.vegetablesAndFruits),
        PlannedIngredient(name: 'Brown rice', category: GroceryCategory.grainsAndPulses),
      ],
    ),
    const PlannedMealSlot(
      mealType: NutritionMealType.dinner,
      title: 'Bhindi Masala, Chana Dal & 2 Gluten-Free Jowar Rotis',
      estimatedCalories: 440,
      estimatedProtein: 16,
      estimatedFiber: 11,
      ingredients: [
        PlannedIngredient(name: 'Okra (Bhindi)', category: GroceryCategory.vegetablesAndFruits),
        PlannedIngredient(name: 'Chana dal', category: GroceryCategory.grainsAndPulses),
        PlannedIngredient(name: 'Sorghum flour (Jowar)', category: GroceryCategory.grainsAndPulses),
        PlannedIngredient(name: 'Onion', category: GroceryCategory.vegetablesAndFruits),
      ],
    ),
    // Snacks
    const PlannedMealSlot(
      mealType: NutritionMealType.snacks,
      title: 'Roasted Makhana & Green Tea',
      estimatedCalories: 130,
      estimatedProtein: 4,
      estimatedFiber: 3,
      ingredients: [
        PlannedIngredient(name: 'Fox nuts (Makhana)', category: GroceryCategory.pantryIngredients),
      ],
    ),
    const PlannedMealSlot(
      mealType: NutritionMealType.snacks,
      title: 'Guava & Roasted Chana',
      estimatedCalories: 170,
      estimatedProtein: 7,
      estimatedFiber: 7,
      ingredients: [
        PlannedIngredient(
          name: 'Guava',
          category: GroceryCategory.vegetablesAndFruits,
          reliableUnitAmount: 1,
          reliableUnitLabel: 'piece',
        ),
        PlannedIngredient(name: 'Roasted chickpeas (Chana)', category: GroceryCategory.grainsAndPulses),
      ],
    ),
  ];

  /// Checks whether a candidate meal complies with [prefs] using structured
  /// [AllergenGroup] metadata first plus word-boundary token matching.
  static bool isMealPermitted(
    PlannedMealSlot slot,
    UserDietaryPreferences prefs,
  ) {
    final activeAllergenGroups = prefs.effectiveAllergenGroups;
    for (final ing in slot.ingredients) {
      if (ing.allergenTags.any(activeAllergenGroups.contains)) {
        return false;
      }
    }

    final exclusions = prefs.allExclusions;
    final combined =
        '${slot.title} ${slot.ingredients.map((i) => i.name).join(' ')}'
            .toLowerCase();

    for (final ex in exclusions) {
      if (UserDietaryPreferences.textMatchesExclusion(combined, ex)) {
        return false;
      }
    }

    final diet = prefs.dietType.trim().toLowerCase();
    if (diet == 'vegetarian') {
      if (slot.ingredients.any((i) => i.allergenTags.contains(AllergenGroup.egg) || i.allergenTags.contains(AllergenGroup.fish) || i.allergenTags.contains(AllergenGroup.shellfish)) ||
          UserDietaryPreferences.textMatchesExclusion(combined, 'chicken') ||
          UserDietaryPreferences.textMatchesExclusion(combined, 'meat')) {
        return false;
      }
    } else if (diet == 'eggetarian') {
      if (slot.ingredients.any((i) => i.allergenTags.contains(AllergenGroup.fish) || i.allergenTags.contains(AllergenGroup.shellfish)) ||
          UserDietaryPreferences.textMatchesExclusion(combined, 'chicken') ||
          UserDietaryPreferences.textMatchesExclusion(combined, 'meat')) {
        return false;
      }
    } else if (diet == 'vegan') {
      if (slot.ingredients.any((i) => i.allergenTags.contains(AllergenGroup.egg) || i.allergenTags.contains(AllergenGroup.dairy) || i.allergenTags.contains(AllergenGroup.fish) || i.allergenTags.contains(AllergenGroup.shellfish)) ||
          UserDietaryPreferences.textMatchesExclusion(combined, 'chicken') ||
          UserDietaryPreferences.textMatchesExclusion(combined, 'meat')) {
        return false;
      }
    }
    return true;
  }

  /// Generates a structured 7-day plan respecting [preferences], incorporating
  /// permitted [savedMeals] when available, without writing any diary record.
  static SevenDayMealPlan generateSevenDayPlan({
    required String accountId,
    UserDietaryPreferences preferences = const UserDietaryPreferences(),
    List<SavedMeal> savedMeals = const [],
    DateTime? now,
  }) {
    final mealTypesToPlan = [
      NutritionMealType.breakfast,
      NutritionMealType.lunch,
      NutritionMealType.dinner,
      if (preferences.mealsPerDayPreference >= 4) NutritionMealType.snacks,
    ];

    bool anySlotMissing = false;
    final days = <PlannedDay>[];
    for (var day = 1; day <= 7; day++) {
      final dayMeals = <NutritionMealType, PlannedMealSlot>{};
      for (final mt in mealTypesToPlan) {
        final matchingSaved = savedMeals.where((sm) {
          if (sm.defaultMealType != mt) return false;
          final asSlot = _slotFromSavedMeal(sm);
          return isMealPermitted(asSlot, preferences);
        }).toList();

        if (day.isOdd && matchingSaved.isNotEmpty) {
          final picked = matchingSaved[(day ~/ 2) % matchingSaved.length];
          dayMeals[mt] = _slotFromSavedMeal(picked);
          continue;
        }

        final candidates = _templateCatalog
            .where((s) => s.mealType == mt && isMealPermitted(s, preferences))
            .toList();
        if (candidates.isNotEmpty) {
          dayMeals[mt] = candidates[(day - 1) % candidates.length];
        } else {
          anySlotMissing = true;
        }
      }
      days.add(PlannedDay(dayNumber: day, meals: dayMeals));
    }

    final limited = anySlotMissing || !preferences.hasConfiguredDiet || preferences.medicalConditions.isNotEmpty;
    String? notice;
    if (!preferences.hasConfiguredDiet) {
      notice = 'Dietary preference is not yet configured; review slots carefully and set your diet preference.';
    } else if (anySlotMissing) {
      notice = 'Limited options matched all active exclusions; some meal slots are left blank rather than using excluded foods.';
    } else if (preferences.medicalConditions.isNotEmpty) {
      notice = 'General wellness suggestions filtered by listed exclusions; consult your clinician for condition-specific targets.';
    }

    return SevenDayMealPlan(
      planId: _uuid.v4(),
      accountId: accountId,
      days: days,
      isConfirmed: false,
      createdAt: (now ?? DateTime.now()).toUtc(),
      version: 1,
      isLimitedByConstraints: limited,
      constraintNotice: notice,
    );
  }

  /// Replaces or regenerates ONE specific meal slot on [dayNumber] cleanly,
  /// leaving confirmed/unrelated meals on all other slots & days unchanged
  /// and incrementing [version].
  static SevenDayMealPlan replaceSingleMeal({
    required SevenDayMealPlan plan,
    required int dayNumber,
    required NutritionMealType mealType,
    PlannedMealSlot? replacement,
    UserDietaryPreferences preferences = const UserDietaryPreferences(),
  }) {
    final nextDays = plan.days.map((day) {
      if (day.dayNumber != dayNumber) return day;
      final currentTitle = day.meals[mealType]?.title ?? '';
      PlannedMealSlot? nextSlot = replacement;
      if (nextSlot == null) {
        final candidates = _templateCatalog
            .where(
              (s) =>
                  s.mealType == mealType &&
                  s.title != currentTitle &&
                  isMealPermitted(s, preferences),
            )
            .toList();
        nextSlot = candidates.isNotEmpty
            ? candidates.first
            : day.meals[mealType];
      }
      if (nextSlot == null) return day;
      final updatedMeals = Map<NutritionMealType, PlannedMealSlot>.from(day.meals)
        ..[mealType] = nextSlot;
      return PlannedDay(dayNumber: day.dayNumber, meals: updatedMeals);
    }).toList();

    return plan.copyWith(
      days: nextDays,
      isConfirmed: false,
      version: plan.version + 1,
    );
  }

  /// Persists [plan] strictly bound to [plan.accountId], [plan.planId], and
  /// expected [version]. Throws on persistence failure, guest accounts, or
  /// account/version mismatch so UI never displays false confirmation.
  static Future<SevenDayMealPlan> confirmAndSavePlan(
    SevenDayMealPlan plan, {
    String? expectedAccountId,
    int? expectedVersion,
  }) async {
    final cleanAccount = plan.accountId.trim();
    if (cleanAccount.isEmpty || cleanAccount == 'local_guest') {
      throw StateError('Authenticated account required to persist meal plan.');
    }
    if (expectedAccountId != null && expectedAccountId.trim() != cleanAccount) {
      throw StateError('Account mismatch confirming meal plan.');
    }
    if (plan.isCancelled) {
      throw StateError('Cannot confirm a cancelled meal plan.');
    }
    final snapshot = KlikSessionGuard.capture();
    if (snapshot.accountId != null &&
        snapshot.accountId!.trim().isNotEmpty &&
        snapshot.accountId!.trim() != cleanAccount) {
      throw StateError('Session changed before meal plan persistence.');
    }

    if (expectedVersion != null && expectedVersion != plan.version) {
      throw StateError('Stale meal plan version ($expectedVersion vs ${plan.version}).');
    }

    final existing = await loadPlanById(accountId: cleanAccount, planId: plan.planId);
    if (existing != null && existing.version > plan.version) {
      throw StateError('A newer version of plan ${plan.planId} already exists.');
    }

    final confirmed = plan.copyWith(
      isConfirmed: true,
      version: plan.version + 1,
    );

    if (testPlanSaver != null) {
      final ok = await testPlanSaver!(confirmed);
      if (!ok) {
        throw StateError('Meal plan persistence failed.');
      }
      if (!KlikSessionGuard.isStillValid(snapshot)) {
        throw StateError('Session invalidated during meal plan confirmation.');
      }
      return confirmed;
    }

    await LocalCacheStore.writeMap(
      '$_planPrefix:$cleanAccount',
      confirmed.toJson(),
    );
    await LocalCacheStore.writeMap(
      '$_planPrefix:$cleanAccount:${confirmed.planId}',
      confirmed.toJson(),
    );
    final verify = await loadPlanById(
      accountId: cleanAccount,
      planId: confirmed.planId,
    );
    if (verify == null || !verify.isConfirmed || verify.version != confirmed.version) {
      throw StateError('Meal plan persistence verification failed.');
    }
    if (!KlikSessionGuard.isStillValid(snapshot)) {
      throw StateError('Session invalidated after meal plan confirmation.');
    }
    return verify;
  }

  /// Persists edits to a plan without marking it confirmed or altering diary.
  static Future<SevenDayMealPlan> saveDraftEdits(SevenDayMealPlan plan) async {
    final cleanAccount = plan.accountId.trim();
    if (cleanAccount.isEmpty || cleanAccount == 'local_guest') {
      throw StateError('Authenticated account required to save plan edits.');
    }
    await LocalCacheStore.writeMap('$_planPrefix:$cleanAccount', plan.toJson());
    await LocalCacheStore.writeMap(
      '$_planPrefix:$cleanAccount:${plan.planId}',
      plan.toJson(),
    );
    return plan;
  }

  /// Cancels ONLY the specific [planId] owned by [accountId].
  static Future<bool> cancelPlan({
    required String accountId,
    required String planId,
  }) async {
    final cleanAccount = accountId.trim();
    if (cleanAccount.isEmpty || cleanAccount == 'local_guest') return false;
    final active = await loadActivePlan(cleanAccount);
    if (active != null && active.planId == planId) {
      final cancelled = active.copyWith(
        isConfirmed: false,
        isCancelled: true,
        version: active.version + 1,
      );
      await LocalCacheStore.writeMap(
        '$_planPrefix:$cleanAccount:$planId',
        cancelled.toJson(),
      );
      await LocalCacheStore.deleteByPrefix('$_planPrefix:$cleanAccount');
      return true;
    }
    return false;
  }

  static Future<SevenDayMealPlan?> loadPlanById({
    required String accountId,
    required String planId,
  }) async {
    final clean = accountId.trim();
    if (clean.isEmpty || clean == 'local_guest') return null;
    final raw = await LocalCacheStore.readMap('$_planPrefix:$clean:$planId');
    if (raw == null || raw['account_id']?.toString() != clean) return null;
    return SevenDayMealPlan.fromJson(raw);
  }

  static Future<SevenDayMealPlan?> loadActivePlan(String accountId) async {
    final clean = accountId.trim();
    if (clean.isEmpty || clean == 'local_guest') return null;
    final raw = await LocalCacheStore.readMap('$_planPrefix:$clean');
    if (raw == null || raw['account_id']?.toString() != clean) return null;
    final plan = SevenDayMealPlan.fromJson(raw);
    if (plan.isCancelled) return null;
    return plan;
  }

  /// Deterministically builds and consolidates a categorized grocery list from
  /// [plan], filtering out any [preferences] exclusions/allergens cleanly.
  static Map<GroceryCategory, List<ConsolidatedGroceryItem>> buildGroceryList(
    SevenDayMealPlan plan, {
    UserDietaryPreferences preferences = const UserDietaryPreferences(),
  }) {
    final exclusions = preferences.allExclusions;
    final activeGroups = preferences.effectiveAllergenGroups;
    final aggregated = <String, _GroceryAcc>{};

    for (final day in plan.days) {
      for (final slot in day.meals.values) {
        for (final ing in slot.ingredients) {
          if (ing.allergenTags.any(activeGroups.contains)) continue;
          final norm = ing.name.trim().toLowerCase();
          if (norm.isEmpty) continue;
          if (exclusions.any((ex) => UserDietaryPreferences.textMatchesExclusion(norm, ex))) {
            continue;
          }

          final acc = aggregated.putIfAbsent(
            norm,
            () => _GroceryAcc(
              displayName: ing.name.trim(),
              category: ing.category,
            ),
          );
          acc.count++;
          if (ing.approximateQuantity != null &&
              ing.approximateQuantity!.trim().isNotEmpty) {
            acc.notes.add(ing.approximateQuantity!.trim());
          }
          if (ing.reliableUnitAmount != null &&
              ing.reliableUnitLabel != null &&
              ing.reliableUnitLabel!.isNotEmpty) {
            if (acc.reliableUnit == null) {
              acc.reliableUnit = ing.reliableUnitLabel;
              acc.reliableTotal = ing.reliableUnitAmount!;
            } else if (acc.reliableUnit == ing.reliableUnitLabel &&
                acc.reliableTotal != null) {
              acc.reliableTotal = acc.reliableTotal! + ing.reliableUnitAmount!;
            } else {
              acc.reliableTotal = null;
            }
          } else {
            acc.hasMixedUnknownAmounts = true;
          }
        }
      }
    }

    final grouped = <GroceryCategory, List<ConsolidatedGroceryItem>>{
      for (final c in GroceryCategory.values) c: [],
    };
    for (final acc in aggregated.values) {
      final reliable = (!acc.hasMixedUnknownAmounts && acc.reliableTotal != null)
          ? acc.reliableTotal
          : null;
      grouped[acc.category]!.add(
        ConsolidatedGroceryItem(
          ingredientName: acc.displayName,
          category: acc.category,
          mealOccurrences: acc.count,
          approximateNotes: acc.notes.toList(),
          totalReliableAmount: reliable,
          reliableUnitLabel: reliable != null ? acc.reliableUnit : null,
        ),
      );
    }
    for (final list in grouped.values) {
      list.sort((a, b) => a.ingredientName.compareTo(b.ingredientName));
    }
    return grouped;
  }

  static PlannedMealSlot _slotFromSavedMeal(SavedMeal saved) {
    final totals = saved.totals;
    return PlannedMealSlot(
      mealType: saved.defaultMealType,
      title: saved.name,
      ingredients: saved.items.map((i) {
        final inferred = AllergenGroup.fromToken(i.name);
        return PlannedIngredient(
          name: i.name,
          category: _guessCategory(i.name),
          approximateQuantity: i.servingDescription,
          allergenTags: {if (inferred != null) inferred},
          reliableUnitAmount: i.quantity,
          reliableUnitLabel: i.unit,
        );
      }).toList(),
      estimatedCalories: totals.calories.round(),
      estimatedProtein: totals.protein.round(),
      estimatedFiber: totals.fiber.round(),
      isFromSavedMeal: true,
    );
  }

  static GroceryCategory _guessCategory(String foodName) {
    final lower = foodName.toLowerCase();
    if (lower.contains('egg') ||
        lower.contains('chicken') ||
        lower.contains('fish') ||
        lower.contains('tofu')) {
      return GroceryCategory.proteinSources;
    }
    if (lower.contains('milk') ||
        lower.contains('curd') ||
        lower.contains('yogurt') ||
        lower.contains('paneer') ||
        lower.contains('cheese')) {
      return GroceryCategory.dairyAndAlternatives;
    }
    if (lower.contains('dal') ||
        lower.contains('rice') ||
        lower.contains('roti') ||
        lower.contains('oats') ||
        lower.contains('bread') ||
        lower.contains('poha') ||
        lower.contains('quinoa')) {
      return GroceryCategory.grainsAndPulses;
    }
    if (lower.contains('salad') ||
        lower.contains('apple') ||
        lower.contains('banana') ||
        lower.contains('spinach') ||
        lower.contains('tomato') ||
        lower.contains('onion') ||
        lower.contains('vegetable')) {
      return GroceryCategory.vegetablesAndFruits;
    }
    return GroceryCategory.pantryIngredients;
  }
}

class _GroceryAcc {
  _GroceryAcc({required this.displayName, required this.category});
  final String displayName;
  final GroceryCategory category;
  int count = 0;
  final Set<String> notes = {};
  double? reliableTotal;
  String? reliableUnit;
  bool hasMixedUnknownAmounts = false;
}
