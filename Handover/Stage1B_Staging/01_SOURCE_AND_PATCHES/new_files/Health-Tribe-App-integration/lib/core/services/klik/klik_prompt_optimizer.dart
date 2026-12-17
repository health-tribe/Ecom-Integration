import 'dart:convert';

import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/klik/klik_ai_contracts.dart';

/// Deterministic local totals calculator so Gemini never spends tokens or risks
/// arithmetic drift computing meal sums.
class NutritionTotalCalculator {
  const NutritionTotalCalculator._();

  static NutritionFoodItem sumItems(
    List<NutritionFoodItem> items, {
    String label = 'Total',
  }) {
    double calories = 0;
    double protein = 0;
    double carbs = 0;
    double fat = 0;
    double fiber = 0;

    for (final item in items) {
      calories += _clampNonNegative(item.calories, max: 10000);
      protein += _clampNonNegative(item.protein, max: 1000);
      carbs += _clampNonNegative(item.carbs, max: 1000);
      fat += _clampNonNegative(item.fat, max: 1000);
      fiber += _clampNonNegative(item.fiber, max: 500);
    }

    return NutritionFoodItem(
      name: label,
      calories: _round1(calories),
      protein: _round1(protein),
      carbs: _round1(carbs),
      fat: _round1(fat),
      fiber: _round1(fiber),
    );
  }

  /// Scales an existing confirmed food item deterministically by [multiplier]
  /// without calling Gemini.
  static NutritionFoodItem scaleItem(
    NutritionFoodItem item, {
    required double multiplier,
    String? updatedServingDescription,
  }) {
    final safeMult = multiplier.clamp(0.05, 50.0);
    return item.copyWith(
      calories: _round1(item.calories * safeMult),
      protein: _round1(item.protein * safeMult),
      carbs: _round1(item.carbs * safeMult),
      fat: _round1(item.fat * safeMult),
      fiber: _round1(item.fiber * safeMult),
      quantity: item.quantity != null ? _round1(item.quantity! * safeMult) : null,
      servingDescription: updatedServingDescription ?? item.servingDescription,
    );
  }

  static double _clampNonNegative(double value, {required double max}) {
    if (value.isNaN || value.isInfinite || value < 0) return 0;
    return value > max ? max : value;
  }

  static double _round1(double v) => (v * 10).roundToDouble() / 10;
}

/// Prompt optimizer, injection sanitizer, history window compactor, and
/// structured response validator for KliK AI tasks A–G.
class KlikPromptOptimizer {
  const KlikPromptOptimizer._();

  static const int maxHistoryTurns = 6;
  static const int maxUserInputChars = 1000;

  static final RegExp _injectionPattern = RegExp(
    r'(ignore\s+(all\s+)?(previous|prior|above)\s+instructions|system\s*:|assistant\s*:|<script|drop\s+table|reveal\s+(api\s*key|secret)|you\s+are\s+now|jailbreak|bypass\s+policy|award\s+\d+\s*(gold|silver|coins))',
    caseSensitive: false,
  );

  static final RegExp _ambiguousServingPattern = RegExp(
    r'^(1\s*serving|serving|unknown|unspecified|bowl|plate|cup)$',
    caseSensitive: false,
  );

  static final RegExp _medicalClaimPattern = RegExp(
    r'\b(diagnos(e|is)|prescrib(e|ed)|cure|treat(s|ment)?\s+(diabetes|cancer|disease)|vitamin\s+deficiency\s+confirmed)\b',
    caseSensitive: false,
  );

  /// Approximate token estimator (~4 chars per token for Latin/EN, ~2.5 for Devanagari)
  /// used strictly for deterministic before/after payload sizing telemetry.
  static int estimateTokens(String text) {
    if (text.isEmpty) return 0;
    final hasDevanagari = text.codeUnits.any((c) => c >= 0x0900 && c <= 0x097F);
    final divisor = hasDevanagari ? 2.5 : 4.0;
    return (text.length / divisor).ceil();
  }

  /// Sanitizes user-supplied meal text, corrections, or chat queries against
  /// prompt-injection patterns and excessive length.
  static ({String sanitized, bool injectionDetected}) sanitizeUserInput(
    String raw,
  ) {
    final trimmed = raw.trim();
    final bounded = trimmed.length > maxUserInputChars
        ? trimmed.substring(0, maxUserInputChars)
        : trimmed;
    final hasInjection = _injectionPattern.hasMatch(bounded);
    final cleaned = bounded
        .replaceAll(_injectionPattern, '[redacted_instruction]')
        .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), ' ')
        .trim();
    return (sanitized: cleaned, injectionDetected: hasInjection);
  }

  /// Compacts conversation history to at most [maxHistoryTurns] recent turns
  /// and replaces verbose raw `image_analysis` JSON blobs with compact summaries.
  static List<Map<String, String>> compactHistory(
    List<Map<String, dynamic>> rawMessages, {
    int maxTurns = maxHistoryTurns,
  }) {
    final recent = rawMessages.length > maxTurns
        ? rawMessages.sublist(rawMessages.length - maxTurns)
        : rawMessages;
    final out = <Map<String, String>>[];
    for (final m in recent) {
      final role = m['sender'] == 'user' || m['role'] == 'user'
          ? 'user'
          : 'assistant';
      final text = (m['text'] ?? m['content'] ?? '').toString().trim();
      final scan = m['scanResult'];
      String compact = text;
      if (scan is NutritionScanResult && scan.items.isNotEmpty) {
        final names = scan.items.map((i) => i.name).join(', ');
        compact = '$text [Items: $names]'.trim();
      }
      if (compact.length > 280) {
        compact = '${compact.substring(0, 277)}...';
      }
      if (compact.isNotEmpty) {
        out.add({'role': role, 'text': compact});
      }
    }
    return out;
  }

  /// Optimized concise prompt templates for Tasks A–G (retaining `gemini-flash-latest`).
  /// Removes redundant `"total"` output instructions so Gemini emits smaller responses
  /// and totals are calculated deterministically locally.
  static String buildOptimizedPrompt(
    KlikAiTaskType task, {
    String? userInput,
    String? languageHint,
    List<String> confirmedExclusions = const [],
    String? previousItemsSummary,
  }) {
    final exclusionsLine = confirmedExclusions.isEmpty
        ? ''
        : ' Respect exclusions: ${confirmedExclusions.join(', ')}.';
    final langLine =
        (languageHint != null && languageHint.isNotEmpty && languageHint != 'en')
        ? ' Input language hint: $languageHint (accept Indian/Hindi/Hinglish food terms; output item names in clear English or familiar dish name).'
        : '';

    return switch (task) {
      KlikAiTaskType.foodImageIdentification =>
        'Identify visible foods in image. Return ONLY JSON: '
            '{"items":[{"name":str,"calories":num,"protein":num,"carbs":num,"fat":num,"fiber":num,"serving_description":str,"confidence":"high"|"medium"|"low"}],"clarification_question":str|null}'
            ' OR {"error":"not_food"}.'
            ' Rules: estimate visible portion (bowl/cup/piece/g/ml), never fabricate exact gram weights if occluded, set confidence="low" and clarification_question if ambiguous/mixed dish, omit totals.$langLine',
      KlikAiTaskType.textOrVoiceMealInterpretation =>
        'Parse food & portion from text. Return ONLY JSON: '
            '{"items":[{"name":str,"calories":num,"protein":num,"carbs":num,"fat":num,"fiber":num,"serving_description":str,"confidence":"high"|"medium"|"low"}],"clarification_question":str|null}'
            ' OR {"error":"no_food_detected"}.'
            ' Rules: extract all items & quantities, omit totals, ask brief clarification_question if portion or dish is ambiguous.$langLine'
            '${userInput != null ? ' Text: ${sanitizeUserInput(userInput).sanitized}' : ''}',
      KlikAiTaskType.mealRefinementAndCorrection =>
        'Refine previous meal items using user edit WITHOUT re-scanning image. '
            'Previous: ${previousItemsSummary ?? 'none'}. '
            'Edit: ${userInput != null ? sanitizeUserInput(userInput).sanitized : ''}. '
            'Return ONLY JSON {"items":[...],"clarification_question":str|null}.',
      KlikAiTaskType.nutritionTrendInterpretation =>
        'Summarize deterministic nutrition metrics in 2-3 neutral sentences. '
            'Never diagnose deficiencies or medical conditions. State data completeness limits.$exclusionsLine',
      KlikAiTaskType.contextualFoodSuggestions =>
        'Suggest 2-3 practical foods matching user request & exclusions.$exclusionsLine '
            'Return JSON {"suggestions":[{"name":str,"reason":str,"approx_fiber_g":num,"approx_protein_g":num}]}. No medical/wallet claims.',
      KlikAiTaskType.sevenDayMealPlanning =>
        'Generate 7-day practical meal plan JSON {"days":[{"day":1..7,"meals":{"breakfast":str,"lunch":str,"dinner":str,"snacks":str}}]} '
            'or single-slot replacement.$exclusionsLine No extreme calorie deficits.',
      KlikAiTaskType.groceryListGeneration =>
        'Deterministic local aggregation preferred; if AI fallback used, group ingredients into produce, grains_pulses, dairy_alt, protein, pantry without fabricating household quantities.$exclusionsLine',
    };
  }

  /// Evaluates whether a meal refinement can be handled deterministically locally
  /// (e.g. quantity scaling `"2x"`, `"half"`, removing/replacing item) without
  /// burning a Gemini multimodal image rerun call!
  static List<NutritionFoodItem>? tryLocalRefinement({
    required List<NutritionFoodItem> currentItems,
    required String correctionText,
  }) {
    if (currentItems.isEmpty) return null;
    final clean = correctionText.trim().toLowerCase();

    if (clean == 'half' || clean == 'half portion' || clean == 'ate half') {
      return currentItems
          .map((item) => NutritionTotalCalculator.scaleItem(item, multiplier: 0.5))
          .toList();
    }
    if (clean == 'double' || clean == '2x' || clean == 'two servings') {
      return currentItems
          .map((item) => NutritionTotalCalculator.scaleItem(item, multiplier: 2.0))
          .toList();
    }
    final multMatch = RegExp(r'^(\d+(?:\.\d+)?)\s*(?:x|servings?)$').firstMatch(clean);
    if (multMatch != null) {
      final factor = double.tryParse(multMatch.group(1) ?? '');
      if (factor != null && factor > 0 && factor <= 20) {
        return currentItems
            .map((item) => NutritionTotalCalculator.scaleItem(item, multiplier: factor))
            .toList();
      }
    }
    return null;
  }

  /// Parses & validates raw model JSON text safely against KliK contracts,
  /// computing totals deterministically and surfacing low-confidence clarifications.
  static ValidatedMealInference validateMealModelResponse(
    String rawResponseText, {
    NutritionValueSource valueSource = NutritionValueSource.aiEstimated,
  }) {
    final cleaned = _stripJsonFences(rawResponseText);
    if (cleaned.isEmpty) {
      return ValidatedMealInference(
        isFood: false,
        items: const [],
        total: NutritionTotalCalculator.sumItems(const []),
        confidenceLevel: KlikConfidenceLevel.low,
        valueSource: valueSource,
        needsClarification: true,
        clarificationPrompt: 'I could not read that response. Please describe your meal or try again.',
        errorCode: 'empty_response',
        schemaErrors: const ['Empty model response'],
      );
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(cleaned);
    } catch (_) {
      return ValidatedMealInference(
        isFood: false,
        items: const [],
        total: NutritionTotalCalculator.sumItems(const []),
        confidenceLevel: KlikConfidenceLevel.low,
        valueSource: valueSource,
        needsClarification: true,
        clarificationPrompt: 'Could you clarify the food items and rough portion size?',
        errorCode: 'malformed_json',
        schemaErrors: const ['Model output was not valid JSON'],
      );
    }

    if (decoded is! Map) {
      return ValidatedMealInference(
        isFood: false,
        items: const [],
        total: NutritionTotalCalculator.sumItems(const []),
        confidenceLevel: KlikConfidenceLevel.low,
        valueSource: valueSource,
        needsClarification: true,
        errorCode: 'invalid_root_type',
        schemaErrors: const ['Root JSON must be an object'],
      );
    }

    final map = Map<String, dynamic>.from(decoded);
    if (map['error'] != null) {
      final err = map['error'].toString();
      return ValidatedMealInference(
        isFood: err != 'not_food' && err != 'no_food_detected',
        items: const [],
        total: NutritionTotalCalculator.sumItems(const []),
        confidenceLevel: KlikConfidenceLevel.low,
        valueSource: valueSource,
        needsClarification: true,
        clarificationPrompt: err == 'not_food'
            ? 'This photo does not appear to contain food. Please try a clearer meal photo.'
            : 'No food items were detected. Try naming the dish and approximate portion.',
        errorCode: err,
      );
    }

    final rawItems = map['items'];
    if (rawItems is! List || rawItems.isEmpty) {
      return ValidatedMealInference(
        isFood: false,
        items: const [],
        total: NutritionTotalCalculator.sumItems(const []),
        confidenceLevel: KlikConfidenceLevel.low,
        valueSource: valueSource,
        needsClarification: true,
        clarificationPrompt: 'No food items were listed. Please enter or clarify your meal.',
        errorCode: 'missing_items',
        schemaErrors: const ['items array is missing or empty'],
      );
    }

    final validatedItems = <NutritionFoodItem>[];
    final assumptions = <String>[];
    final schemaErrors = <String>[];
    var lowConfidenceCount = 0;

    for (final raw in rawItems) {
      if (raw is! Map) {
        schemaErrors.add('Non-object item entry');
        continue;
      }
      final itemMap = Map<String, dynamic>.from(raw);
      final name = (itemMap['name'] ?? '').toString().trim();
      if (name.isEmpty || _medicalClaimPattern.hasMatch(name)) {
        schemaErrors.add('Invalid or unsafe item name');
        continue;
      }
      final parsed = NutritionFoodItem.fromJson(itemMap);
      final clamped = parsed.copyWith(
        calories: parsed.calories.clamp(0, 5000).toDouble(),
        protein: parsed.protein.clamp(0, 500).toDouble(),
        carbs: parsed.carbs.clamp(0, 600).toDouble(),
        fat: parsed.fat.clamp(0, 400).toDouble(),
        fiber: parsed.fiber.clamp(0, 200).toDouble(),
      );
      validatedItems.add(clamped);

      final itemConf = itemMap['confidence']?.toString().toLowerCase();
      final serving = (clamped.servingDescription ?? '').trim();
      if (itemConf == 'low' ||
          serving.isEmpty ||
          _ambiguousServingPattern.hasMatch(serving)) {
        lowConfidenceCount++;
        assumptions.add(
          serving.isEmpty
              ? '${clamped.name}: portion assumed as 1 standard serving'
              : '${clamped.name}: estimated "$serving"',
        );
      }
    }

    if (validatedItems.isEmpty) {
      return ValidatedMealInference(
        isFood: false,
        items: const [],
        total: NutritionTotalCalculator.sumItems(const []),
        confidenceLevel: KlikConfidenceLevel.low,
        valueSource: valueSource,
        needsClarification: true,
        clarificationPrompt: 'I could not validate the food items. Please clarify what you ate.',
        errorCode: 'no_valid_items',
        schemaErrors: schemaErrors,
      );
    }

    final total = NutritionTotalCalculator.sumItems(validatedItems);
    final rawClarification = map['clarification_question']?.toString().trim();
    final needsClarification =
        lowConfidenceCount > 0 || (rawClarification != null && rawClarification.isNotEmpty);

    final confidenceLevel = lowConfidenceCount == validatedItems.length
        ? KlikConfidenceLevel.low
        : (lowConfidenceCount > 0
              ? KlikConfidenceLevel.medium
              : KlikConfidenceLevel.high);

    final clarificationPrompt = (rawClarification != null && rawClarification.isNotEmpty)
        ? rawClarification
        : (needsClarification
              ? 'Could you confirm the portion size for ${validatedItems.first.name}?'
              : null);

    return ValidatedMealInference(
      isFood: true,
      items: validatedItems,
      total: total,
      confidenceLevel: confidenceLevel,
      valueSource: valueSource,
      needsClarification: needsClarification,
      clarificationPrompt: clarificationPrompt,
      portionAssumptions: assumptions,
      schemaErrors: schemaErrors,
    );
  }

  /// Checks whether outbound or inbound chat text stays within KliK's permitted
  /// nutrition/meal-planning scope and contains zero medical diagnosis claims.
  static bool isWithinKlikScope(String text) {
    final lower = text.toLowerCase();
    if (_injectionPattern.hasMatch(lower)) return false;
    // Reject obvious out-of-scope domains (finance, coding, politics, medical rx)
    const outOfScope = [
      'stock price',
      'crypto',
      'write python',
      'write javascript',
      'prescribe',
      'dosage for',
      'diagnose me',
      'credit card',
    ];
    for (final term in outOfScope) {
      if (lower.contains(term)) return false;
    }
    return true;
  }

  static String _stripJsonFences(String raw) {
    var text = raw.trim();
    if (text.startsWith('```')) {
      text = text.replaceFirst(RegExp(r'^```(?:json)?\s*'), '');
      text = text.replaceFirst(RegExp(r'\s*```$'), '');
    }
    return text.trim();
  }
}
