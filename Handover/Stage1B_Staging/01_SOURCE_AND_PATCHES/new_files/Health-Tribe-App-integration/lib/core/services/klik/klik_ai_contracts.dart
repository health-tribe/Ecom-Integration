import 'package:health_tribe_app/core/models/nutrition_model.dart';

/// Retained canonical Gemini model identifier (Founder decision: do not change).
const String kCanonicalGeminiModel = 'gemini-flash-latest';

/// Supported KliK AI task types separated by responsibility (Section 5 A–G).
enum KlikAiTaskType {
  foodImageIdentification('A', 'food_image_identification', 'scan-food-v2'),
  textOrVoiceMealInterpretation('B', 'text_voice_meal_parse', 'parse-voice-v2'),
  mealRefinementAndCorrection('C', 'meal_refinement', 'meal-refine-v1'),
  nutritionTrendInterpretation('D', 'nutrition_trend', 'nutrition-trend-v1'),
  contextualFoodSuggestions('E', 'contextual_suggestions', 'contextual-suggest-v1'),
  sevenDayMealPlanning('F', 'seven_day_meal_plan', 'meal-plan-7d-v1'),
  groceryListGeneration('G', 'grocery_list', 'grocery-list-v1');

  const KlikAiTaskType(this.code, this.taskId, this.promptVersion);
  final String code;
  final String taskId;
  final String promptVersion;
}

/// Provenance of nutrition numbers so estimated AI values are never confused
/// with verified food database or user-confirmed records.
enum NutritionValueSource {
  verifiedDatabase('VERIFIED_DATABASE'),
  aiEstimated('AI_ESTIMATED'),
  userConfirmed('USER_CONFIRMED');

  const NutritionValueSource(this.wireValue);
  final String wireValue;
}

/// Structured evaluation of confidence & ambiguity on an AI meal output.
enum KlikConfidenceLevel {
  high('HIGH'),
  medium('MEDIUM'),
  low('LOW');

  const KlikConfidenceLevel(this.wireValue);
  final String wireValue;
}

/// Structured validated response from KliK food image/voice/refinement tasks.
class ValidatedMealInference {
  const ValidatedMealInference({
    required this.isFood,
    required this.items,
    required this.total,
    required this.confidenceLevel,
    required this.valueSource,
    required this.needsClarification,
    this.clarificationPrompt,
    this.portionAssumptions = const [],
    this.errorCode,
    this.schemaErrors = const [],
  });

  final bool isFood;
  final List<NutritionFoodItem> items;
  final NutritionFoodItem total;
  final KlikConfidenceLevel confidenceLevel;
  final NutritionValueSource valueSource;
  final bool needsClarification;
  final String? clarificationPrompt;
  final List<String> portionAssumptions;
  final String? errorCode;
  final List<String> schemaErrors;

  bool get isValid => errorCode == null && schemaErrors.isEmpty && items.isNotEmpty;
}

/// Metrics record used for before-and-after prompt & payload benchmarks.
class KlikAiBenchmarkSample {
  const KlikAiBenchmarkSample({
    required this.task,
    required this.promptChars,
    required this.estimatedPromptTokens,
    required this.responseChars,
    required this.estimatedResponseTokens,
    required this.imagePayloadBytes,
    required this.inferenceCalls,
    required this.structuredValid,
    required this.latencyMs,
  });

  final KlikAiTaskType task;
  final int promptChars;
  final int estimatedPromptTokens;
  final int responseChars;
  final int estimatedResponseTokens;
  final int imagePayloadBytes;
  final int inferenceCalls;
  final bool structuredValid;
  final int latencyMs;

  Map<String, dynamic> toJson() => {
    'task': task.taskId,
    'prompt_version': task.promptVersion,
    'model': kCanonicalGeminiModel,
    'prompt_chars': promptChars,
    'estimated_prompt_tokens': estimatedPromptTokens,
    'response_chars': responseChars,
    'estimated_response_tokens': estimatedResponseTokens,
    'image_payload_bytes': imagePayloadBytes,
    'inference_calls': inferenceCalls,
    'structured_valid': structuredValid,
    'latency_ms': latencyMs,
  };
}
