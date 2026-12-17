import '../language/text_normalizer.dart';
import '../models/analysis_status.dart';
import '../models/confidence.dart';
import '../models/intent_models.dart';
import '../safety/safety_escalation_detector.dart';
import 'intent_taxonomy.dart';

/// Phase ML-B deterministic multilingual intent & category suggestion engine.
///
/// Reuses Health Tribe's backend taxonomy (`IntentTaxonomy.rules`), detects
/// multiple simultaneous intents, respects negation, flags ambiguity, and
/// guarantees P0 safety never gets downgraded.
class DeterministicIntentEngine {
  DeterministicIntentEngine({
    SafetyEscalationDetector safetyDetector = const SafetyEscalationDetector(),
  }) : _safetyDetector = safetyDetector;

  final SafetyEscalationDetector _safetyDetector;

  static const List<String> _globalNegationPhrases = [
    'do not cancel',
    'dont cancel',
    'not cancel',
    'cancel mat',
    'mat cancel',
    'cancel nahi',
    'nahi cancel',
    'no need to cancel',
    'not damaged',
    'not expired',
    'no refund needed',
  ];

  static const List<String> _ambiguityTriggers = [
    'the other order',
    'previous order',
    'dusra order',
    'pichla order',
    'can i cancel',
    'could i cancel',
    'which order',
    'kaunsa order',
    'kya karu',
    'confused',
  ];

  static const List<String> _productDiscoveryComplaintGuardTokens = [
    'damaged',
    'damage',
    'broken',
    'defective',
    'leaking',
    'missing',
    'wrong',
    'refund',
    'cancel',
    'cancelled',
    'canceled',
    'fake',
    'counterfeit',
    'nakli',
    'expired',
    'expiry',
    'tampered',
    'spoiled',
    'fungus',
    'worm',
    'insect',
    'complaint',
    'ticket',
    'delayed',
    'return',
    'replacement',
    'order',
    'orders',
    'delivery',
    'shipment',
    'parcel',
    'package',
    'payment',
    'transaction',
    'upi',
    'wallet',
    'challenge',
    'coins',
    'courier',
    'invoice',
    'tracking',
    'support',
    'assistance',
    'address',
    'plan',
    'plans',
  ];

  static const List<String> _medicalAdviceGuardTokens = [
    'diabetes',
    'diabetic',
    'hypertension',
    'pregnancy',
    'pregnant',
    'pcod',
    'pcos',
    'thyroid',
    'kidney',
    'liver',
    'disease',
    'illness',
    'symptom',
    'symptoms',
    'fever',
    'pain',
    'cure',
    'treat',
    'treatment',
    'medicine',
    'prescribe',
    'prescription',
    'dosage',
    'bimari',
    'ilaj',
    'dawai',
  ];

  static const List<String> _medicalAdviceGuardPhrases = [
    'blood pressure',
    'blood sugar',
    'medical condition',
    'for my condition',
    'health condition',
    'side effect',
    'side effects',
  ];

  static const List<String> _discoveryCategoryTerms = [
    'protein',
    'supplements',
    'supplement',
    'hydration',
    'snacks',
    'bars',
    'electrolytes',
    'vitamins',
    'bottle',
    'sipper',
  ];

  static const Set<String> _discoveryFillerTokens = {
    'hi',
    'hello',
    'please',
    'can',
    'you',
    'show',
    'me',
    'find',
    'a',
    'an',
    'the',
    'product',
    'products',
    'search',
    'browse',
    'shop',
    'marketplace',
    'looking',
    'for',
    'want',
    'to',
    'buy',
    'where',
    'is',
    'are',
    'in',
    'stock',
    'available',
    'availability',
    'price',
    'of',
    'brand',
    'category',
    'dikhao',
    'kya',
    'hai',
    'kaunse',
    'kaun',
    'se',
    'mein',
    'kimat',
    'khareedna',
    'kharidna',
    'milega',
  };

  /// Extracts read-only marketplace search filters (`query`, optional `brand`,
  /// optional `category`) without guessing medical diagnoses or mutating state.
  static Map<String, String> extractProductDiscoveryParameters(String rawText) {
    final norm = TextNormalizer.normalizeForIntentMatching(rawText);
    if (norm.isEmpty) return const {};
    final tokens = norm.split(' ').where((t) => t.isNotEmpty).toList();
    String? brand;
    String? category;

    for (var i = 0; i < tokens.length - 1; i++) {
      if (tokens[i] == 'brand' && !_discoveryFillerTokens.contains(tokens[i + 1])) {
        brand = tokens[i + 1];
        break;
      }
    }
    for (final cat in _discoveryCategoryTerms) {
      if (tokens.contains(cat)) {
        category = cat;
        break;
      }
    }
    final meaningful = tokens
        .where((t) => !_discoveryFillerTokens.contains(t))
        .take(6)
        .join(' ')
        .trim();
    final query = meaningful.isNotEmpty
        ? meaningful
        : (brand ?? category ?? norm.trim());
    final truncated = query.length > 120 ? query.substring(0, 120).trim() : query;
    return <String, String>{
      if (truncated.isNotEmpty) 'query': truncated,
      if (brand != null && brand.isNotEmpty) 'brand': brand,
      if (category != null && category.isNotEmpty) 'category': category,
    };
  }

  IntentSuggestionResult suggestIntents(String rawText) {
    final original = rawText;
    final norm = TextNormalizer.normalizeForIntentMatching(rawText);
    if (norm.isEmpty) {
      return IntentSuggestionResult(
        status: AnalysisStatus.unsupportedInput,
        originalText: original,
        normalizedText: norm,
        candidates: const [],
        hasMultipleIntents: false,
        isAmbiguous: false,
        negationDetected: false,
        errorMessage: 'Empty input after normalization.',
      );
    }

    final padded = ' $norm ';
    final tokens = norm.split(' ').where((t) => t.isNotEmpty).toSet();
    final globalNegated = _globalNegationPhrases.any(
      (neg) => padded.contains(' $neg '),
    );
    final ambiguousTrigger = _ambiguityTriggers.any(
      (amb) => padded.contains(' $amb '),
    );

    final safetyHint = _safetyDetector.evaluate(customerText: rawText);

    final matchedCandidates = <CandidateIntent>[];

    for (final rule in IntentTaxonomy.rules) {
      // Check rule-specific negations using padded boundary matching.
      final ruleNegated = rule.ruleNegations.any(
        (neg) => padded.contains(' $neg '),
      );
      if (ruleNegated) {
        continue;
      }

      // Protect against treating post-purchase complaints, P0 safety, or medical-condition
      // queries as marketplace shopping discovery.
      if (rule.allowedHandler == 'marketplace.search') {
        final hasMedicalOrComplaintGuard =
            safetyHint.triggered ||
            _productDiscoveryComplaintGuardTokens.any(tokens.contains) ||
            _medicalAdviceGuardTokens.any(tokens.contains) ||
            _medicalAdviceGuardPhrases.any((p) => padded.contains(' $p '));
        if (hasMedicalOrComplaintGuard) {
          continue;
        }
      }

      final matchedPhrases = <String>[];
      final matchedKeywords = <String>[];
      var score = 0.0;

      for (final phrase in rule.phrases) {
        final normPhrase = TextNormalizer.normalizeForIntentMatching(phrase);
        if (normPhrase.isNotEmpty && padded.contains(' $normPhrase ')) {
          matchedPhrases.add(phrase);
          if (0.94 > score) score = 0.94;
        }
      }

      for (final group in rule.keywordGroups) {
        if (group.isNotEmpty && group.every(tokens.contains)) {
          matchedKeywords.add(group.join('+'));
          if (0.86 > score) score = 0.86;
        }
      }

      var singleKeywordHits = 0;
      for (final kw in rule.keywords) {
        if (tokens.contains(kw)) {
          singleKeywordHits++;
          matchedKeywords.add(kw);
        }
      }
      if (singleKeywordHits > 0) {
        final kwScore = (0.62 + 0.14 * singleKeywordHits).clamp(0.0, 0.88);
        if (kwScore > score) score = kwScore;
      }

      if (score >= 0.60) {
        matchedCandidates.add(
          CandidateIntent(
            intentId: rule.intentId,
            ruleCode: rule.ruleCode,
            displayLabel: IntentTaxonomy.ctaLabelFor(rule),
            domainCategory: rule.domainCategory,
            suggestedCategoryCode: rule.suggestedCategoryCode,
            allowedHandler: rule.allowedHandler,
            requiresConfirmation: rule.requiresConfirmation,
            safetyCritical: rule.safetyCritical,
            confidence: ConfidenceBreakdown(
              deterministicScore: double.parse(score.toStringAsFixed(4)),
              provenanceNote:
                  'Deterministic phrase/token rule ${rule.ruleCode}',
            ),
            source: CandidateSource.deterministicRule,
            requiredEntityType: rule.requiredEntityType,
            matchedPhrases: matchedPhrases,
            matchedKeywords: matchedKeywords,
            negated: globalNegated && rule.intentId == 'ORDER_CANCEL',
            clarificationQuestion: rule.clarificationQuestion,
            actionParameters: rule.allowedHandler == 'marketplace.search'
                ? extractProductDiscoveryParameters(rawText)
                : const {},
          ),
        );
      }
    }

    // Ensure safety escalation is ALWAYS surfaced at the top if triggered.
    if (safetyHint.triggered &&
        !matchedCandidates.any((c) => c.safetyCritical)) {
      matchedCandidates.insert(
        0,
        CandidateIntent(
          intentId: 'SAFETY_PRODUCT_CONCERN',
          ruleCode: 'BUILTIN_SAFETY_OVERRIDE',
          displayLabel:
              IntentTaxonomy.customerCtaLabels['SAFETY_PRODUCT_CONCERN'] ??
              'Report Urgent Product Safety Issue',
          domainCategory: SupportDomainCategory.foodSafety,
          suggestedCategoryCode: 'FOOD_SAFETY_ALERT',
          allowedHandler: 'safety.immediate_escalate',
          requiresConfirmation: false,
          safetyCritical: true,
          confidence: const ConfidenceBreakdown(
            deterministicScore: 1.0,
            provenanceNote: 'Deterministic safety escalation override',
          ),
          source: CandidateSource.deterministicRule,
          matchedPhrases: safetyHint.matchedSignals,
        ),
      );
    }

    // Sort: safetyCritical first, then deterministic score descending, then ruleCode.
    matchedCandidates.sort((a, b) {
      if (a.safetyCritical != b.safetyCritical) {
        return a.safetyCritical ? -1 : 1;
      }
      final cmp = b.confidence.rankingScore.compareTo(
        a.confidence.rankingScore,
      );
      if (cmp != 0) return cmp;
      return a.ruleCode.compareTo(b.ruleCode);
    });

    if (matchedCandidates.isEmpty) {
      return IntentSuggestionResult(
        status: AnalysisStatus.ambiguous,
        originalText: original,
        normalizedText: norm,
        candidates: const [],
        hasMultipleIntents: false,
        isAmbiguous: true,
        negationDetected: globalNegated,
        clarificationOptions: const [
          'Track or report an order/delivery issue',
          'Payment or refund enquiry',
          'Rewards, challenges, or app sync',
          'Request a callback or speak to support',
        ],
      );
    }

    // Detect distinct simultaneous intents (ignoring redundant safety sub-rules).
    final distinctNonSafety = matchedCandidates
        .where((c) => !c.safetyCritical)
        .map((c) => c.intentId)
        .toSet();
    final hasSafety = matchedCandidates.any((c) => c.safetyCritical);
    final hasMultiple =
        distinctNonSafety.length >= 2 ||
        (hasSafety && distinctNonSafety.isNotEmpty);

    final topScore = matchedCandidates.first.confidence.rankingScore;
    final runnerUpScore = matchedCandidates.length > 1
        ? matchedCandidates[1].confidence.rankingScore
        : 0.0;

    final closeTie =
        matchedCandidates.length > 1 &&
        !matchedCandidates.first.safetyCritical &&
        (topScore - runnerUpScore).abs() < 0.06 &&
        matchedCandidates[0].domainCategory ==
            matchedCandidates[1].domainCategory;

    final isAmbiguous =
        !hasSafety && (ambiguousTrigger || globalNegated || closeTie);

    final clarifications = <String>[];
    if (isAmbiguous) {
      if (ambiguousTrigger) {
        clarifications.add('Select which order or item you are referring to.');
      }
      if (globalNegated) {
        clarifications.add(
          'Confirm whether you want to keep your order or check its status.',
        );
      }
      if (closeTie) {
        for (final c in matchedCandidates.take(3)) {
          clarifications.add('${c.intentId}: ${c.suggestedCategoryCode}');
        }
      }
    }

    final status = hasSafety
        ? AnalysisStatus.success
        : isAmbiguous
        ? AnalysisStatus.ambiguous
        : topScore < 0.70
        ? AnalysisStatus.lowConfidence
        : AnalysisStatus.success;

    return IntentSuggestionResult(
      status: status,
      originalText: original,
      normalizedText: norm,
      candidates: matchedCandidates,
      hasMultipleIntents: hasMultiple,
      isAmbiguous: isAmbiguous,
      negationDetected: globalNegated,
      clarificationOptions: clarifications,
    );
  }

  CategorySuggestionResult suggestCategories(IntentSuggestionResult intents) {
    if (intents.candidates.isEmpty) {
      return const CategorySuggestionResult(
        status: AnalysisStatus.ambiguous,
        isAmbiguous: true,
        suggestions: [
          CategorySuggestion(
            categoryCode: 'GENERAL_ENQUIRY',
            displayName: 'General Enquiry',
            domainCategory: SupportDomainCategory.general,
            priority: 'P3',
            safetyCritical: false,
            evidenceRecommended: false,
            confidence: ConfidenceBreakdown(
              deterministicScore: 0.35,
              provenanceNote: 'Fallback general category when intent unclear',
            ),
            supportingIntentIds: [],
          ),
        ],
      );
    }

    final ruleByCode = {for (final r in IntentTaxonomy.rules) r.ruleCode: r};
    final grouped = <String, List<CandidateIntent>>{};
    for (final c in intents.candidates) {
      grouped.putIfAbsent(c.suggestedCategoryCode, () => []).add(c);
    }

    final suggestions = <CategorySuggestion>[];
    grouped.forEach((catCode, items) {
      final lead = items.first;
      final rule = ruleByCode[lead.ruleCode];
      suggestions.add(
        CategorySuggestion(
          categoryCode: catCode,
          displayName: rule?.categoryDisplayName ?? catCode,
          domainCategory: lead.domainCategory,
          priority:
              rule?.defaultPriority ?? (lead.safetyCritical ? 'P0' : 'P2'),
          safetyCritical: items.any((i) => i.safetyCritical),
          evidenceRecommended:
              rule?.evidenceRecommended == true || catCode == 'PRODUCT_DAMAGED',
          confidence: lead.confidence,
          supportingIntentIds: items
              .map((i) => i.intentId)
              .toSet()
              .toList(growable: false),
        ),
      );
    });

    suggestions.sort((a, b) {
      if (a.safetyCritical != b.safetyCritical) {
        return a.safetyCritical ? -1 : 1;
      }
      return b.confidence.rankingScore.compareTo(a.confidence.rankingScore);
    });

    return CategorySuggestionResult(
      status: intents.isAmbiguous
          ? AnalysisStatus.ambiguous
          : AnalysisStatus.success,
      suggestions: suggestions,
      isAmbiguous: intents.isAmbiguous,
    );
  }
}
