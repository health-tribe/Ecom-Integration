import 'package:uuid/uuid.dart';
import 'package:health_tribe_app/core/database/local_cache_store.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/saved_meal_model.dart';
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
  });

  final String name;
  final GroceryCategory category;
  final String? approximateQuantity;

  Map<String, dynamic> toJson() => {
    'name': name,
    'category': category.label,
    if (approximateQuantity != null) 'approximate_quantity': approximateQuantity,
  };

  factory PlannedIngredient.fromJson(Map<String, dynamic> json) {
    final catLabel = json['category']?.toString() ?? '';
    final category = GroceryCategory.values.firstWhere(
      (c) => c.label == catLabel,
      orElse: () => GroceryCategory.pantryIngredients,
    );
    return PlannedIngredient(
      name: (json['name'] ?? '').toString(),
      category: category,
      approximateQuantity: json['approximate_quantity']?.toString(),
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
  });

  final String planId;
  final String accountId;
  final List<PlannedDay> days;
  final bool isConfirmed;
  final DateTime createdAt;

  SevenDayMealPlan copyWith({
    List<PlannedDay>? days,
    bool? isConfirmed,
  }) {
    return SevenDayMealPlan(
      planId: planId,
      accountId: accountId,
      days: days ?? this.days,
      isConfirmed: isConfirmed ?? this.isConfirmed,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'plan_id': planId,
    'account_id': accountId,
    'days': days.map((d) => d.toJson()).toList(),
    'is_confirmed': isConfirmed,
    'created_at': createdAt.toUtc().toIso8601String(),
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
    );
  }
}

class ConsolidatedGroceryItem {
  const ConsolidatedGroceryItem({
    required this.ingredientName,
    required this.category,
    required this.mealOccurrences,
    this.approximateNotes = const [],
  });

  final String ingredientName;
  final GroceryCategory category;
  final int mealOccurrences;
  final List<String> approximateNotes;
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
        PlannedIngredient(name: 'Peanuts', category: GroceryCategory.pantryIngredients),
      ],
    ),
    const PlannedMealSlot(
      mealType: NutritionMealType.breakfast,
      title: 'Oats Porridge with Chia & Banana',
      estimatedCalories: 330,
      estimatedProtein: 11,
      estimatedFiber: 8,
      ingredients: [
        PlannedIngredient(name: 'Rolled oats', category: GroceryCategory.grainsAndPulses),
        PlannedIngredient(name: 'Banana', category: GroceryCategory.vegetablesAndFruits),
        PlannedIngredient(name: 'Milk or oat milk', category: GroceryCategory.dairyAndAlternatives),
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
        PlannedIngredient(name: 'Eggs', category: GroceryCategory.proteinSources),
        PlannedIngredient(name: 'Whole wheat bread', category: GroceryCategory.grainsAndPulses),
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
        PlannedIngredient(name: 'Paneer', category: GroceryCategory.dairyAndAlternatives),
        PlannedIngredient(name: 'Whole wheat flour (Atta)', category: GroceryCategory.grainsAndPulses),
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
        PlannedIngredient(name: 'Tofu', category: GroceryCategory.proteinSources),
        PlannedIngredient(name: 'Broccoli', category: GroceryCategory.vegetablesAndFruits),
        PlannedIngredient(name: 'Carrot', category: GroceryCategory.vegetablesAndFruits),
        PlannedIngredient(name: 'Brown rice', category: GroceryCategory.grainsAndPulses),
      ],
    ),
    const PlannedMealSlot(
      mealType: NutritionMealType.dinner,
      title: 'Bhindi Masala, Chana Dal & 2 Rotis',
      estimatedCalories: 440,
      estimatedProtein: 16,
      estimatedFiber: 11,
      ingredients: [
        PlannedIngredient(name: 'Okra (Bhindi)', category: GroceryCategory.vegetablesAndFruits),
        PlannedIngredient(name: 'Chana dal', category: GroceryCategory.grainsAndPulses),
        PlannedIngredient(name: 'Whole wheat flour (Atta)', category: GroceryCategory.grainsAndPulses),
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
        PlannedIngredient(name: 'Guava', category: GroceryCategory.vegetablesAndFruits),
        PlannedIngredient(name: 'Roasted chickpeas (Chana)', category: GroceryCategory.grainsAndPulses),
      ],
    ),
  ];

  /// Checks whether a candidate meal complies with [prefs] (diet type & exclusions).
  static bool isMealPermitted(
    PlannedMealSlot slot,
    UserDietaryPreferences prefs,
  ) {
    final exclusions = prefs.allExclusions;
    final lowerTitle = slot.title.toLowerCase();
    final ingText = slot.ingredients
        .map((i) => i.name.toLowerCase())
        .join(' ');
    final combined = '$lowerTitle $ingText';

    for (final ex in exclusions) {
      if (combined.contains(ex)) return false;
    }

    if (prefs.dietType == 'vegetarian') {
      if (combined.contains('chicken') ||
          combined.contains('fish') ||
          combined.contains('meat') ||
          combined.contains('egg')) {
        return false;
      }
    } else if (prefs.dietType == 'eggetarian') {
      if (combined.contains('chicken') ||
          combined.contains('fish') ||
          combined.contains('meat')) {
        return false;
      }
    } else if (prefs.dietType == 'vegan') {
      if (combined.contains('chicken') ||
          combined.contains('fish') ||
          combined.contains('meat') ||
          combined.contains('egg') ||
          combined.contains('paneer') ||
          combined.contains('curd') ||
          combined.contains('yogurt') ||
          (combined.contains('milk') && !combined.contains('oat milk'))) {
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

    final days = <PlannedDay>[];
    for (var day = 1; day <= 7; day++) {
      final dayMeals = <NutritionMealType, PlannedMealSlot>{};
      for (final mt in mealTypesToPlan) {
        // Reuse a saved meal on alternating days if permitted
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
        }
      }
      days.add(PlannedDay(dayNumber: day, meals: dayMeals));
    }

    return SevenDayMealPlan(
      planId: _uuid.v4(),
      accountId: accountId,
      days: days,
      isConfirmed: false,
      createdAt: (now ?? DateTime.now()).toUtc(),
    );
  }

  /// Replaces or regenerates ONE specific meal slot on [dayNumber] without
  /// modifying the other 6 days or other slots.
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

    return plan.copyWith(days: nextDays, isConfirmed: false);
  }

  /// Persists the meal plan strictly in its dedicated plan storage (never diary!).
  static Future<SevenDayMealPlan> confirmAndSavePlan(
    SevenDayMealPlan plan,
  ) async {
    final confirmed = plan.copyWith(isConfirmed: true);
    await LocalCacheStore.writeMap(
      '$_planPrefix:${plan.accountId}',
      confirmed.toJson(),
    );
    return confirmed;
  }

  static Future<SevenDayMealPlan?> loadActivePlan(String accountId) async {
    final clean = accountId.trim();
    if (clean.isEmpty) return null;
    final raw = await LocalCacheStore.readMap('$_planPrefix:$clean');
    if (raw == null || raw['account_id']?.toString() != clean) return null;
    return SevenDayMealPlan.fromJson(raw);
  }

  /// Deterministically builds and consolidates a categorized grocery list from
  /// [plan], filtering out any [preferences.allExclusions] and avoiding
  /// fabricated household quantities.
  static Map<GroceryCategory, List<ConsolidatedGroceryItem>> buildGroceryList(
    SevenDayMealPlan plan, {
    UserDietaryPreferences preferences = const UserDietaryPreferences(),
  }) {
    final exclusions = preferences.allExclusions;
    final aggregated = <String, _GroceryAcc>{};

    for (final day in plan.days) {
      for (final slot in day.meals.values) {
        for (final ing in slot.ingredients) {
          final norm = ing.name.trim().toLowerCase();
          if (norm.isEmpty) continue;
          if (exclusions.any((ex) => norm.contains(ex))) continue;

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
        }
      }
    }

    final grouped = <GroceryCategory, List<ConsolidatedGroceryItem>>{
      for (final c in GroceryCategory.values) c: [],
    };
    for (final acc in aggregated.values) {
      grouped[acc.category]!.add(
        ConsolidatedGroceryItem(
          ingredientName: acc.displayName,
          category: acc.category,
          mealOccurrences: acc.count,
          approximateNotes: acc.notes.toList(),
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
      ingredients: saved.items
          .map(
            (i) => PlannedIngredient(
              name: i.name,
              category: _guessCategory(i.name),
              approximateQuantity: i.servingDescription,
            ),
          )
          .toList(),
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
}
