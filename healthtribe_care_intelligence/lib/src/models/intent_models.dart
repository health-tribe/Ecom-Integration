import 'analysis_status.dart';
import 'confidence.dart';

/// Canonical domain categories matching `customer_support.domain.enums.DomainCategory`.
enum SupportDomainCategory {
  commerce('COMMERCE'),
  delivery('DELIVERY'),
  product('PRODUCT'),
  foodSafety('FOOD_SAFETY'),
  cancellation('CANCELLATION'),
  refunds('REFUNDS'),
  payments('PAYMENTS'),
  rewards('REWARDS'),
  wallet('WALLET'),
  challenges('CHALLENGES'),
  diagnostics('DIAGNOSTICS'),
  devices('DEVICES'),
  account('ACCOUNT'),
  technical('TECHNICAL'),
  general('GENERAL');

  const SupportDomainCategory(this.wireValue);
  final String wireValue;
}

class CandidateIntent {
  const CandidateIntent({
    required this.intentId,
    required this.ruleCode,
    required this.domainCategory,
    required this.suggestedCategoryCode,
    required this.allowedHandler,
    required this.requiresConfirmation,
    required this.safetyCritical,
    required this.confidence,
    required this.source,
    this.requiredEntityType,
    this.matchedPhrases = const [],
    this.matchedKeywords = const [],
    this.negated = false,
    this.clarificationQuestion,
  });

  final String intentId;
  final String ruleCode;
  final SupportDomainCategory domainCategory;
  final String suggestedCategoryCode;
  final String allowedHandler;
  final bool requiresConfirmation;
  final bool safetyCritical;
  final ConfidenceBreakdown confidence;
  final CandidateSource source;
  final String? requiredEntityType;
  final List<String> matchedPhrases;
  final List<String> matchedKeywords;
  final bool negated;
  final String? clarificationQuestion;

  Map<String, dynamic> toJson() => {
    'intent_id': intentId,
    'rule_code': ruleCode,
    'domain_category': domainCategory.wireValue,
    'suggested_category_code': suggestedCategoryCode,
    'allowed_handler': allowedHandler,
    'requires_confirmation': requiresConfirmation,
    'safety_critical': safetyCritical,
    'source': source.wireValue,
    'confidence': confidence.toJson(),
    if (requiredEntityType != null) 'required_entity_type': requiredEntityType,
    'matched_phrases': matchedPhrases,
    'matched_keywords': matchedKeywords,
    'negated': negated,
    if (clarificationQuestion != null)
      'clarification_question': clarificationQuestion,
  };
}

class IntentSuggestionResult {
  const IntentSuggestionResult({
    required this.status,
    required this.originalText,
    required this.normalizedText,
    required this.candidates,
    required this.hasMultipleIntents,
    required this.isAmbiguous,
    required this.negationDetected,
    this.clarificationOptions = const [],
    this.errorMessage,
  });

  final AnalysisStatus status;
  final String originalText;
  final String normalizedText;
  final List<CandidateIntent> candidates;
  final bool hasMultipleIntents;
  final bool isAmbiguous;
  final bool negationDetected;
  final List<String> clarificationOptions;
  final String? errorMessage;

  CandidateIntent? get topIntent =>
      candidates.isEmpty ? null : candidates.first;

  Map<String, dynamic> toJson() => {
    'status': status.wireValue,
    'has_multiple_intents': hasMultipleIntents,
    'is_ambiguous': isAmbiguous,
    'negation_detected': negationDetected,
    'clarification_options': clarificationOptions,
    'candidates': candidates.map((c) => c.toJson()).toList(growable: false),
  };
}

class CategorySuggestion {
  const CategorySuggestion({
    required this.categoryCode,
    required this.displayName,
    required this.domainCategory,
    required this.priority,
    required this.safetyCritical,
    required this.evidenceRecommended,
    required this.confidence,
    required this.supportingIntentIds,
  });

  final String categoryCode;
  final String displayName;
  final SupportDomainCategory domainCategory;
  final String priority;
  final bool safetyCritical;
  final bool evidenceRecommended;
  final ConfidenceBreakdown confidence;
  final List<String> supportingIntentIds;

  Map<String, dynamic> toJson() => {
    'category_code': categoryCode,
    'display_name': displayName,
    'domain_category': domainCategory.wireValue,
    'priority': priority,
    'safety_critical': safetyCritical,
    'evidence_recommended': evidenceRecommended,
    'confidence': confidence.toJson(),
    'supporting_intent_ids': supportingIntentIds,
  };
}

class CategorySuggestionResult {
  const CategorySuggestionResult({
    required this.status,
    required this.suggestions,
    this.isAmbiguous = false,
  });

  final AnalysisStatus status;
  final List<CategorySuggestion> suggestions;
  final bool isAmbiguous;

  Map<String, dynamic> toJson() => {
    'status': status.wireValue,
    'is_ambiguous': isAmbiguous,
    'suggestions': suggestions.map((s) => s.toJson()).toList(growable: false),
  };
}
