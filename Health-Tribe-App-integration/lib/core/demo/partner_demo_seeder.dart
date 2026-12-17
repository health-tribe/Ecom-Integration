import 'package:flutter/foundation.dart';
import 'package:health_tribe_app/core/database/nutrition_local_store.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/klik/saved_meals_service.dart';
import 'package:health_tribe_app/features/challenges/services/run_challenge_store.dart';

/// Idempotently seeds coherent on-device demonstration data (Saved Meals,
/// local Nutrition diary cache for offline viewing, and General Run History)
/// exclusively for the isolated synthetic Partner Demo account in non-release
/// development builds.
class PartnerDemoSeeder {
  const PartnerDemoSeeder._();

  static const String partnerDemoUserId = 'cust-partner-demo-1';

  static Future<void> ensureSeeded(String accountId) async {
    if (kReleaseMode || accountId.trim() != partnerDemoUserId) return;
    await _seedSavedMeals(accountId);
    await _seedLocalNutritionCache();
    await _seedRunHistory(accountId);
  }

  static Future<void> _seedSavedMeals(String accountId) async {
    try {
      final existing = await SavedMealsService.listSavedMeals(
        accountId: accountId,
      );
      if (existing.isNotEmpty) return;
      final now = DateTime.now().toUtc();

      await SavedMealsService.saveMeal(
        accountId: accountId,
        name: 'Morning Masala Oats + 2 Boiled Eggs',
        defaultMealType: NutritionMealType.breakfast,
        now: now.subtract(const Duration(days: 2)),
        items: const [
          NutritionFoodItem(
            id: 'sm-oats-1',
            name: 'Masala Oats Bowl',
            calories: 240,
            protein: 8.5,
            carbs: 38.0,
            fat: 5.5,
            fiber: 6.2,
            quantity: 1,
            unit: 'bowl',
            servingDescription: '1 bowl (220g)',
          ),
          NutritionFoodItem(
            id: 'sm-eggs-2',
            name: 'Boiled Eggs',
            calories: 156,
            protein: 12.6,
            carbs: 1.2,
            fat: 10.6,
            fiber: 0.0,
            quantity: 2,
            unit: 'eggs',
            servingDescription: '2 large eggs',
          ),
        ],
      );

      await SavedMealsService.saveMeal(
        accountId: accountId,
        name: 'Post-Run FORME BCAA + Protein Bar',
        defaultMealType: NutritionMealType.snacks,
        now: now.subtract(const Duration(days: 1)),
        items: const [
          NutritionFoodItem(
            id: 'sm-bcaa-1',
            name: 'FORME Nutrition BCAA – Citrus Lime',
            calories: 25,
            protein: 5.0,
            carbs: 1.0,
            fat: 0.0,
            fiber: 0.0,
            quantity: 1,
            unit: 'scoop',
            servingDescription: '1 scoop (10g)',
          ),
          NutritionFoodItem(
            id: 'sm-bar-1',
            name: 'FORME Protein Bar – Dark Chocolate Crunch',
            calories: 210,
            protein: 20.0,
            carbs: 18.0,
            fat: 6.5,
            fiber: 5.0,
            quantity: 1,
            unit: 'bar',
            servingDescription: '1 bar (60g)',
          ),
        ],
      );

      await SavedMealsService.saveMeal(
        accountId: accountId,
        name: 'Filter Coffee (Low Sugar)',
        defaultMealType: NutritionMealType.breakfast,
        now: now.subtract(const Duration(hours: 12)),
        items: const [
          NutritionFoodItem(
            id: 'sm-coffee-1',
            name: 'Filter Coffee (Low Sugar)',
            calories: 55,
            protein: 2.0,
            carbs: 5.5,
            fat: 2.5,
            fiber: 0.0,
            quantity: 1,
            unit: 'cup',
            servingDescription: '1 cup (150ml)',
          ),
        ],
      );
    } catch (e) {
      debugPrint('[PartnerDemoSeeder] SavedMeals seed skipped: $e');
    }
  }

  static Future<void> _seedLocalNutritionCache() async {
    try {
      final today = DateTime.now();
      final existing = await NutritionLocalStore.getDiary(today);
      final hasAny = existing.values.any((list) => list.isNotEmpty);
      if (hasAny) return;

      await NutritionLocalStore.saveGoals(
        const NutritionGoals(
          dailyCalories: 2100,
          dailyProtein: 130,
          dailyCarbs: 210,
          dailyFat: 65,
          dailyFiber: 32,
        ),
      );
      final meals = <NutritionMealType, List<NutritionDiaryEntry>>{
        NutritionMealType.breakfast: [
          NutritionDiaryEntry(
            id: 'de-local-b1',
            mealType: NutritionMealType.breakfast,
            date: today,
            source: 'ai_scan',
            item: const NutritionFoodItem(
              name: 'Masala Oats Bowl',
              calories: 240,
              protein: 8.5,
              carbs: 38.0,
              fat: 5.5,
              fiber: 6.2,
              servingDescription: '1 bowl (220g)',
            ),
          ),
          NutritionDiaryEntry(
            id: 'de-local-b2',
            mealType: NutritionMealType.breakfast,
            date: today,
            source: 'voice_yap',
            item: const NutritionFoodItem(
              name: 'Boiled Eggs',
              calories: 156,
              protein: 12.6,
              carbs: 1.2,
              fat: 10.6,
              fiber: 0.0,
              servingDescription: '2 large eggs',
            ),
          ),
        ],
        NutritionMealType.lunch: [
          NutritionDiaryEntry(
            id: 'de-local-l1',
            mealType: NutritionMealType.lunch,
            date: today,
            source: 'ai_scan',
            item: const NutritionFoodItem(
              name: 'Grilled Paneer Quinoa Bowl',
              calories: 485,
              protein: 28.0,
              carbs: 42.0,
              fat: 21.0,
              fiber: 7.5,
              servingDescription: '1 bowl (340g)',
            ),
          ),
        ],
        NutritionMealType.dinner: const [],
        NutritionMealType.snacks: [
          NutritionDiaryEntry(
            id: 'de-local-s1',
            mealType: NutritionMealType.snacks,
            date: today,
            source: 'saved_meal',
            item: const NutritionFoodItem(
              name: 'FORME Protein Bar – Dark Chocolate Crunch',
              calories: 210,
              protein: 20.0,
              carbs: 18.0,
              fat: 6.5,
              fiber: 5.0,
              servingDescription: '1 bar (60g)',
            ),
          ),
        ],
      };
      await NutritionLocalStore.saveDiary(today, meals);
    } catch (e) {
      debugPrint('[PartnerDemoSeeder] Local nutrition cache seed skipped: $e');
    }
  }

  static Future<void> _seedRunHistory(String accountId) async {
    try {
      final store = RunChallengeStore(accountId);
      final existing = await store.loadActivityHistory();
      if (existing.isNotEmpty) return;

      final now = DateTime.now().toUtc();
      // Sample Bengaluru Cubbon Park loop coordinates (general outdoor runs; no fabricated challenge_id)
      const cubbonLeg1 = <RunCoordinate>[
        RunCoordinate(12.9763, 77.5929),
        RunCoordinate(12.9774, 77.5941),
        RunCoordinate(12.9788, 77.5955),
        RunCoordinate(12.9794, 77.5938),
        RunCoordinate(12.9778, 77.5919),
        RunCoordinate(12.9763, 77.5929),
      ];
      const indiranagarLeg = <RunCoordinate>[
        RunCoordinate(12.9784, 77.6408),
        RunCoordinate(12.9801, 77.6422),
        RunCoordinate(12.9815, 77.6441),
        RunCoordinate(12.9797, 77.6452),
        RunCoordinate(12.9784, 77.6408),
      ];

      final run1 = RecordedRun(
        id: 'demo-run-1',
        started: now.subtract(const Duration(days: 1, hours: 2)),
        ended: now.subtract(const Duration(days: 1, hours: 1, minutes: 32)),
        elapsed: const Duration(minutes: 28, seconds: 14),
        meters: 4820,
        elevationGainMeters: 24,
        route: const [cubbonLeg1],
        publicRoute: const [cubbonLeg1],
        visibility: RunVisibility.standard,
        syncState: RunState.synced,
        confirmedMeters: 4820,
        validationStatus: 'VALID',
        selfiePromptHandled: true,
        autoPauseUsed: true,
      );

      final run2 = RecordedRun(
        id: 'demo-run-2',
        started: now.subtract(const Duration(days: 3, hours: 3)),
        ended: now.subtract(const Duration(days: 3, hours: 2, minutes: 39)),
        elapsed: const Duration(minutes: 21, seconds: 5),
        meters: 3450,
        elevationGainMeters: 16,
        route: const [indiranagarLeg],
        publicRoute: const [indiranagarLeg],
        visibility: RunVisibility.privateOnly,
        syncState: RunState.synced,
        confirmedMeters: 3450,
        validationStatus: 'VALID',
        selfiePromptHandled: false,
        autoPauseUsed: true,
      );

      await store.save({
        'runs': [run1.toJson(), run2.toJson()],
      });
    } catch (e) {
      debugPrint('[PartnerDemoSeeder] Run history seed skipped: $e');
    }
  }
}
