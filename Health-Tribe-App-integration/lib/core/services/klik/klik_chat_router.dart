import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/saved_meal_model.dart';
import 'package:health_tribe_app/core/services/klik/klik_prompt_optimizer.dart';
import 'package:health_tribe_app/core/services/klik/meal_planning_engine.dart';
import 'package:health_tribe_app/core/services/klik/nutrition_trend_engine.dart';
import 'package:health_tribe_app/core/services/klik/saved_meals_service.dart';

enum KlikChatIntent {
  mealTracking('MEAL_TRACKING'),
  mealCorrection('MEAL_CORRECTION'),
  nutritionTrends('NUTRITION_TRENDS'),
  contextualFoodSuggestions('CONTEXTUAL_FOOD_SUGGESTIONS'),
  savedMeals('SAVED_MEALS'),
  mealPlanning('MEAL_PLANNING'),
  groceryList('GROCERY_LIST'),
  serviceNavigation('SERVICE_NAVIGATION'),
  unsupportedRedirect('UNSUPPORTED_REDIRECT');

  const KlikChatIntent(this.wireValue);
  final String wireValue;
}

class KlikContextualResponse {
  const KlikContextualResponse({
    required this.intent,
    required this.replyText,
    this.ctas = const [],
    this.generatedPlan,
    this.groceryList,
    this.trendReport,
    this.savedMeals = const [],
  });

  final KlikChatIntent intent;
  final String replyText;
  final List<String> ctas;
  final SevenDayMealPlan? generatedPlan;
  final Map<GroceryCategory, List<ConsolidatedGroceryItem>>? groceryList;
  final NutritionTrendReport? trendReport;
  final List<SavedMeal> savedMeals;
}

/// Bounded contextual chat router extending the existing KliK interactive chat
/// without turning it into an unrestricted general-purpose chatbot.
class KlikChatRouter {
  const KlikChatRouter._();

  static KlikChatIntent classifyIntent(String rawMessage) {
    final lower = rawMessage.trim().toLowerCase();
    if (!KlikPromptOptimizer.isWithinKlikScope(lower)) {
      return KlikChatIntent.unsupportedRedirect;
    }
    if (lower.contains('grocery') || lower.contains('shopping list')) {
      return KlikChatIntent.groceryList;
    }
    if (lower.contains('7-day') ||
        lower.contains('seven day') ||
        lower.contains('meal plan') ||
        lower.contains('plan meals') ||
        lower.contains('plan my meals')) {
      return KlikChatIntent.mealPlanning;
    }
    if (lower.contains('trend') ||
        lower.contains('fibre') ||
        lower.contains('fiber') ||
        lower.contains('protein intake') ||
        lower.contains('nutrition summary')) {
      if (lower.contains('suggest') || lower.contains('rich')) {
        return KlikChatIntent.contextualFoodSuggestions;
      }
      return KlikChatIntent.nutritionTrends;
    }
    if (lower.contains('suggest') ||
        lower.contains('breakfast option') ||
        lower.contains('snack option') ||
        lower.contains('fibre-rich') ||
        lower.contains('fiber-rich')) {
      return KlikChatIntent.contextualFoodSuggestions;
    }
    if (lower.contains('saved meal') ||
        lower.contains('regular meal') ||
        lower.contains('my meals')) {
      return KlikChatIntent.savedMeals;
    }
    return KlikChatIntent.mealTracking;
  }

  /// Handles deterministic local KliK intents (trends, contextual food
  /// suggestions, saved meals, 7-day meal plan, grocery list, or unsupported
  /// redirect) without hitting Gemini unnecessarily. Returns `null` when the
  /// message should proceed to the existing meal parser / Gemini nutrition chat.
  static Future<KlikContextualResponse?> tryHandleLocalIntent({
    required String message,
    required String accountId,
    UserDietaryPreferences dietaryPreferences = const UserDietaryPreferences(),
    SevenDayMealPlan? activePlan,
  }) async {
    final intent = classifyIntent(message);
    switch (intent) {
      case KlikChatIntent.unsupportedRedirect:
        return const KlikContextualResponse(
          intent: KlikChatIntent.unsupportedRedirect,
          replyText:
              'I stay focused on KliK nutrition: meal tracking, portion corrections, saved meals, nutrition trends, 7-day meal planning, and grocery lists. What would you like to do next?',
          ctas: [
            'Show my recent nutrition trends',
            'Help me plan meals',
            'View saved meals',
          ],
        );

      case KlikChatIntent.nutritionTrends:
        final report = await NutritionTrendEngine.analyzeWindow(
          windowDays: 14,
          dietaryPreferences: dietaryPreferences,
        );
        final obsText = report.observations.isEmpty
            ? 'Your tracked meals over the past ${report.windowDays} days look balanced against your recorded entries (${report.recordedDays}/${report.windowDays} days tracked).'
            : report.observations.map((o) => '• ${o.message}').join('\n');
        final ctas = report.observations
            .expand((o) => o.contextualCtas)
            .toSet()
            .take(4)
            .toList();
        return KlikContextualResponse(
          intent: KlikChatIntent.nutritionTrends,
          replyText:
              '14-Day Nutrition Summary (${report.recordedDays}/${report.windowDays} days tracked)\n\n$obsText',
          ctas: ctas.isEmpty
              ? const ['Suggest fibre-rich foods', 'Help me plan meals']
              : ctas,
          trendReport: report,
        );

      case KlikChatIntent.contextualFoodSuggestions:
        final lower = message.toLowerCase();
        final wantsFibre =
            lower.contains('fibre') || lower.contains('fiber');
        final wantsBreakfast = lower.contains('breakfast');
        final exclusions = dietaryPreferences.allExclusions;
        final candidates = [
          if (wantsFibre) ...[
            'Oats porridge with chia seeds & apple (~8g fibre)',
            'Roasted chana & guava (~7g fibre)',
            'Moong dal chilla with spinach (~6g fibre)',
            'Bhindi & chana dal with whole wheat roti (~9g fibre)',
          ] else if (wantsBreakfast) ...[
            'Vegetable poha with peas & peanuts',
            'Moong dal chilla with mint chutney',
            'Boiled eggs with whole grain toast',
            'Oats porridge with banana',
          ] else ...[
            'Dal tadka with brown rice & cucumber salad',
            'Palak paneer with whole wheat roti',
            'Roasted makhana & fruit bowl',
          ],
        ].where((item) {
          final l = item.toLowerCase();
          if (exclusions.any((ex) => l.contains(ex))) return false;
          if (dietaryPreferences.dietType == 'vegetarian' &&
              (l.contains('egg') || l.contains('chicken'))) {
            return false;
          }
          if (dietaryPreferences.dietType == 'vegan' &&
              (l.contains('egg') || l.contains('paneer'))) {
            return false;
          }
          return true;
        }).toList();

        final body = candidates.isEmpty
            ? 'No standard suggestions matched your active exclusions. Tell me a few ingredients you prefer and I will tailor options.'
            : candidates.map((c) => '• $c').join('\n');
        return KlikContextualResponse(
          intent: KlikChatIntent.contextualFoodSuggestions,
          replyText:
              'Here are practical options aligned with your preferences (${dietaryPreferences.dietType}):\n\n$body',
          ctas: const [
            'Help me plan meals',
            'Show my recent nutrition trends',
          ],
        );

      case KlikChatIntent.savedMeals:
        final saved = await SavedMealsService.listSavedMeals(
          accountId: accountId,
        );
        if (saved.isEmpty) {
          return const KlikContextualResponse(
            intent: KlikChatIntent.savedMeals,
            replyText:
                'You do not have any saved regular meals yet. After tracking a meal, tap "Save as meal" to reuse it anytime.',
            ctas: ['Help me plan meals'],
          );
        }
        final lines = saved
            .take(5)
            .map(
              (m) =>
                  '• ${m.name} (${m.totals.calories.round()} kcal • ${m.defaultMealType.label})',
            )
            .join('\n');
        return KlikContextualResponse(
          intent: KlikChatIntent.savedMeals,
          replyText: 'Your saved meals:\n\n$lines',
          ctas: const ['Show my recent nutrition trends', 'Help me plan meals'],
          savedMeals: saved,
        );

      case KlikChatIntent.mealPlanning:
        final saved = await SavedMealsService.listSavedMeals(
          accountId: accountId,
        );
        final plan = MealPlanningEngine.generateSevenDayPlan(
          accountId: accountId,
          preferences: dietaryPreferences,
          savedMeals: saved,
        );
        final summary = plan.days
            .take(3)
            .map((d) {
              final b = d.meals[NutritionMealType.breakfast]?.title ?? '-';
              final l = d.meals[NutritionMealType.lunch]?.title ?? '-';
              final dn = d.meals[NutritionMealType.dinner]?.title ?? '-';
              return 'Day ${d.dayNumber}: $b | $l | $dn';
            })
            .join('\n');
        return KlikContextualResponse(
          intent: KlikChatIntent.mealPlanning,
          replyText:
              'Created a 7-day meal plan (separate from your food diary—nothing is logged automatically).\n\n$summary\n…and 4 more days ready to review, swap single meals, or build a grocery list.',
          ctas: const ['Build grocery list', 'Confirm meal plan'],
          generatedPlan: plan,
        );

      case KlikChatIntent.groceryList:
        final planToUse =
            activePlan ??
            await MealPlanningEngine.loadActivePlan(accountId) ??
            MealPlanningEngine.generateSevenDayPlan(
              accountId: accountId,
              preferences: dietaryPreferences,
            );
        final grouped = MealPlanningEngine.buildGroceryList(
          planToUse,
          preferences: dietaryPreferences,
        );
        final buf = StringBuffer(
          'Grocery List from your 7-day plan (approximate meal counts only):\n',
        );
        for (final cat in GroceryCategory.values) {
          final items = grouped[cat] ?? const [];
          if (items.isEmpty) continue;
          buf.write('\n**${cat.label}**\n');
          for (final item in items) {
            buf.write('• ${item.ingredientName} (${item.mealOccurrences} meals)\n');
          }
        }
        return KlikContextualResponse(
          intent: KlikChatIntent.groceryList,
          replyText: buf.toString(),
          ctas: const ['Help me plan meals', 'Show my recent nutrition trends'],
          generatedPlan: planToUse,
          groceryList: grouped,
        );

      case KlikChatIntent.mealTracking:
      case KlikChatIntent.mealCorrection:
      case KlikChatIntent.serviceNavigation:
        return null;
    }
  }
}
