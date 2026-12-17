import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/saved_meal_model.dart';
import 'package:health_tribe_app/core/services/health_sync_service.dart';
import 'package:health_tribe_app/core/services/klik/klik_prompt_optimizer.dart';
import 'package:health_tribe_app/core/services/klik/klik_user_preferences_service.dart';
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
    String? accountId,
    UserDietaryPreferences? dietaryPreferences,
    Map<String, dynamic>? diseaseProfile,
    HealthDailySummary? healthSummary,
    SevenDayMealPlan? activePlan,
  }) async {
    final cleanAccount = accountId?.trim() ?? '';
    final resolvedPrefs = dietaryPreferences ??
        await KlikUserPreferencesService.loadForAccount(
          accountId: cleanAccount,
          diseaseProfile: diseaseProfile,
        );

    final trimmedLower = message.trim().toLowerCase();
    // Handle quick preference capture answers directly inside chat
    final parsedInlineDiet = _tryParseInlineDietChoice(trimmedLower);
    if (parsedInlineDiet != null) {
      final updated = await KlikUserPreferencesService.saveForAccount(
        accountId: cleanAccount,
        preferences: resolvedPrefs.copyWith(dietType: parsedInlineDiet),
      );
      return _buildMealPlanResponse(
        accountId: cleanAccount,
        prefs: updated,
      );
    }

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
          goals: resolvedPrefs.nutritionGoals,
          dietaryPreferences: resolvedPrefs,
          healthSummary: healthSummary,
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
        if (!resolvedPrefs.hasConfiguredDiet) {
          return const KlikContextualResponse(
            intent: KlikChatIntent.contextualFoodSuggestions,
            replyText:
                'Before I suggest foods tailored to you, please confirm your dietary preference so I never assume one. Do you have any allergies too?',
            ctas: [
              'Dietary pref: Vegetarian',
              'Dietary pref: Eggetarian',
              'Dietary pref: Non-vegetarian',
              'Dietary pref: Vegan',
            ],
          );
        }

        final lower = trimmedLower;
        final wantsFibre =
            lower.contains('fibre') || lower.contains('fiber');
        final wantsBreakfast = lower.contains('breakfast');
        final exclusions = resolvedPrefs.allExclusions;
        final activeGroups = resolvedPrefs.effectiveAllergenGroups;

        const pool = <_SuggestedFoodItem>[
          _SuggestedFoodItem(
            title: 'Oats porridge with chia seeds & apple (~8g fibre)',
            tags: {AllergenGroup.gluten},
            isFibreRich: true,
            isBreakfast: true,
          ),
          _SuggestedFoodItem(
            title: 'Roasted chana & guava (~7g fibre)',
            tags: {},
            isFibreRich: true,
          ),
          _SuggestedFoodItem(
            title: 'Moong dal chilla with spinach (~6g fibre)',
            tags: {},
            isFibreRich: true,
            isBreakfast: true,
          ),
          _SuggestedFoodItem(
            title: 'Bhindi & chana dal with jowar roti (~9g fibre)',
            tags: {},
            isFibreRich: true,
          ),
          _SuggestedFoodItem(
            title: 'Vegetable poha with peas & peanuts',
            tags: {AllergenGroup.peanut},
            isBreakfast: true,
          ),
          _SuggestedFoodItem(
            title: 'Boiled eggs with whole grain toast',
            tags: {AllergenGroup.egg, AllergenGroup.gluten},
            isBreakfast: true,
          ),
          _SuggestedFoodItem(
            title: 'Dal tadka with brown rice & cucumber salad',
            tags: {},
          ),
          _SuggestedFoodItem(
            title: 'Palak paneer with whole wheat roti',
            tags: {AllergenGroup.dairy, AllergenGroup.gluten},
          ),
          _SuggestedFoodItem(
            title: 'Roasted makhana & fruit bowl',
            tags: {},
          ),
        ];

        final filtered = pool.where((item) {
          if (wantsFibre && !item.isFibreRich) return false;
          if (!wantsFibre && wantsBreakfast && !item.isBreakfast) return false;
          if (item.tags.any(activeGroups.contains)) return false;
          final titleLower = item.title.toLowerCase();
          if (exclusions.any((ex) => UserDietaryPreferences.textMatchesExclusion(titleLower, ex))) {
            return false;
          }
          if (resolvedPrefs.dietType == 'vegetarian' &&
              (item.tags.contains(AllergenGroup.egg) ||
                  UserDietaryPreferences.textMatchesExclusion(titleLower, 'chicken'))) {
            return false;
          }
          if (resolvedPrefs.dietType == 'vegan' &&
              (item.tags.contains(AllergenGroup.egg) ||
                  item.tags.contains(AllergenGroup.dairy))) {
            return false;
          }
          return true;
        }).toList();

        final caution =
            'Filtered for your recorded diet (${resolvedPrefs.dietType})${exclusions.isNotEmpty ? ' & exclusions (${exclusions.join(', ')})' : ''}; not a medical or allergen-free guarantee—always check ingredients.';
        final body = filtered.isEmpty
            ? 'No standard suggestions matched all active exclusions. Please review or adjust your saved meals.'
            : filtered.map((c) => '• ${c.title}').join('\n');
        return KlikContextualResponse(
          intent: KlikChatIntent.contextualFoodSuggestions,
          replyText:
              'Here are practical food ideas matching your recorded preferences:\n\n$body\n\n$caution',
          ctas: const [
            'Help me plan meals',
            'Show my recent nutrition trends',
          ],
        );

      case KlikChatIntent.savedMeals:
        final saved = await SavedMealsService.listSavedMeals(
          accountId: cleanAccount,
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
        if (!resolvedPrefs.hasConfiguredDiet) {
          return const KlikContextualResponse(
            intent: KlikChatIntent.mealPlanning,
            replyText:
                'To prepare a tailored 7-day meal plan without guessing your diet, please choose your dietary preference below (and mention any food allergies if needed):',
            ctas: [
              'Dietary pref: Vegetarian',
              'Dietary pref: Eggetarian',
              'Dietary pref: Non-vegetarian',
              'Dietary pref: Vegan',
            ],
          );
        }
        return _buildMealPlanResponse(
          accountId: cleanAccount,
          prefs: resolvedPrefs,
        );

      case KlikChatIntent.groceryList:
        final planToUse =
            activePlan ??
            await MealPlanningEngine.loadActivePlan(cleanAccount) ??
            (resolvedPrefs.hasConfiguredDiet
                ? MealPlanningEngine.generateSevenDayPlan(
                    accountId: cleanAccount,
                    preferences: resolvedPrefs,
                  )
                : null);
        if (planToUse == null) {
          return const KlikContextualResponse(
            intent: KlikChatIntent.groceryList,
            replyText:
                'I need your dietary preference or an active 7-day meal plan before building a grocery list.',
            ctas: [
              'Dietary pref: Vegetarian',
              'Dietary pref: Eggetarian',
              'Dietary pref: Non-vegetarian',
              'Dietary pref: Vegan',
            ],
          );
        }
        final grouped = MealPlanningEngine.buildGroceryList(
          planToUse,
          preferences: resolvedPrefs,
        );
        return KlikContextualResponse(
          intent: KlikChatIntent.groceryList,
          replyText: formatGroceryReply(grouped),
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

  static Future<KlikContextualResponse> _buildMealPlanResponse({
    required String accountId,
    required UserDietaryPreferences prefs,
  }) async {
    final saved = await SavedMealsService.listSavedMeals(accountId: accountId);
    final plan = MealPlanningEngine.generateSevenDayPlan(
      accountId: accountId,
      preferences: prefs,
      savedMeals: saved,
    );
    final grouped = MealPlanningEngine.buildGroceryList(plan, preferences: prefs);
    final noticeLine = plan.constraintNotice != null
        ? '\n\nNote: ${plan.constraintNotice}'
        : '';
    return KlikContextualResponse(
      intent: KlikChatIntent.mealPlanning,
      replyText:
          'Created a 7-day meal plan (${prefs.dietType}; separate from your food diary—nothing is logged automatically). Review all 7 days below, swap individual meals, build a grocery list, or confirm:$noticeLine',
      ctas: const ['Build grocery list', 'Confirm meal plan'],
      generatedPlan: plan,
      groceryList: grouped,
    );
  }

  /// Renders grouped grocery items distinguishing reliable counts vs approximate quantities.
  static String formatGroceryReply(
    Map<GroceryCategory, List<ConsolidatedGroceryItem>> grouped,
  ) {
    final buf = StringBuffer(
      'Grocery List from your 7-day plan (quantities marked "approx" reflect unestablished household amounts):\n',
    );
    for (final cat in GroceryCategory.values) {
      final items = grouped[cat] ?? const [];
      if (items.isEmpty) continue;
      buf.write('\n**${cat.label}**\n');
      for (final item in items) {
        buf.write('• ${item.ingredientName} — ${item.quantityDisplay}\n');
      }
    }
    return buf.toString();
  }

  static String? _tryParseInlineDietChoice(String lower) {
    if (lower == 'dietary pref: vegetarian' || lower == 'vegetarian' || lower == 'pure vegetarian') {
      return 'vegetarian';
    }
    if (lower == 'dietary pref: eggetarian' || lower == 'eggetarian') {
      return 'eggetarian';
    }
    if (lower == 'dietary pref: non-vegetarian' || lower == 'non-vegetarian' || lower == 'omnivore') {
      return 'omnivore';
    }
    if (lower == 'dietary pref: vegan' || lower == 'vegan') {
      return 'vegan';
    }
    return null;
  }
}

class _SuggestedFoodItem {
  const _SuggestedFoodItem({
    required this.title,
    required this.tags,
    this.isFibreRich = false,
    this.isBreakfast = false,
  });

  final String title;
  final Set<AllergenGroup> tags;
  final bool isFibreRich;
  final bool isBreakfast;
}
