import '../language/text_normalizer.dart';
import '../models/safety_models.dart';

/// Deterministic P0 safety detector aligned with `customer_support/domain/phase4c_models.py`
/// (`_SAFETY_TERMS`, `BUILTIN_SAFETY_OVERRIDE`, `FOOD_SAFETY_ALERT`, `P0`).
///
/// Safety escalation NEVER depends on ML Kit confidence, never downgrades
/// because of low OCR confidence or image blur, and never offers medical advice.
class SafetyEscalationDetector {
  const SafetyEscalationDetector();

  static const List<String> _englishAndHinglishSafetyPhrases = [
    // Adverse reaction / urgent health
    'food poisoning',
    'poisoning',
    'allergic reaction',
    'allergy ho gayi',
    'allergy reaction',
    'adverse reaction',
    'side effect',
    'side effects',
    'sick after eating',
    'sick after drinking',
    'sick after taking',
    'hospitalized',
    'hospitalised',
    'vomiting',
    'ulti ho rahi',
    'ulti aa rahi',
    'pet kharab',
    'tabiyat kharab',
    'chakkar aa rahe',
    'breathing issue',
    'difficulty breathing',
    'chest pain',
    'dizziness',
    'swelling after',
    'urgent health',
    'health concern',
    'medical emergency',
    'reaction after taking',
    'reaction after eating',
    // Contamination & foreign object
    'contaminated',
    'contamination',
    'insect in',
    'keeda nikla',
    'kida nikla',
    'worm in',
    'fungus',
    'faphundi',
    'mold',
    'mould',
    'foreign object',
    'glass piece',
    'plastic piece',
    'metal piece',
    'spoiled',
    'spoilt',
    'rotten',
    'foul smell',
    'badbu aa rahi',
    'stinking',
    // Tampered packaging & safety seal
    'tampered',
    'seal broken',
    'seal tuti',
    'seal tooti',
    'seal open',
    'already opened',
    'tamper evident',
    // Expired product / safety concern
    'expired product',
    'expired medicine',
    'expired supplement',
    'expired protein',
    'expired item',
    'already expired',
    'past expiry',
    'expiry nikal chuki',
    'expire ho chuka',
    'expire ho gaya',
    'expire product',
    'product safety',
    'unsafe product',
    'health hazard',
    'dangerous product',
  ];

  static const List<String> _devanagariSafetyTerms = [
    'खराब',
    'सड़ा',
    'फफूंद',
    'कीड़ा',
    'उल्टी',
    'एलर्जी',
    'तबीयत खराब',
    'एक्सपायर',
    'सील टूटी',
    'दूषित',
    'जहर',
  ];

  /// Negation phrases that negate safety only when explicitly saying "not expired / not spoiled / no reaction".
  static const List<String> _safetyNegationGuards = [
    'not expired',
    'not spoiled',
    'no adverse reaction',
    'no allergic reaction',
    'not contaminated',
    'seal is intact',
    'seal not broken',
    'expire nahi hai',
    'kharab nahi hai',
  ];

  SafetyEscalationHint evaluate({
    String? customerText,
    String? ocrText,
    bool hasExpiredDateCandidate = false,
  }) {
    final matched = <String>[];
    final combinedRaw = [
      if (customerText != null && customerText.trim().isNotEmpty) customerText,
      if (ocrText != null && ocrText.trim().isNotEmpty) ocrText,
    ].join(' ');

    if (combinedRaw.isNotEmpty) {
      final rawLower = combinedRaw.toLowerCase();
      final norm = TextNormalizer.normalizeForIntentMatching(combinedRaw);
      final paddedNorm = ' $norm ';

      // Check Devanagari terms directly on original normalized Unicode.
      for (final term in _devanagariSafetyTerms) {
        if (combinedRaw.contains(term)) {
          matched.add('devanagari:$term');
        }
      }

      final hasExplicitSafetyNegation = _safetyNegationGuards.any(
        (g) => paddedNorm.contains(' $g ') || rawLower.contains(g),
      );

      if (!hasExplicitSafetyNegation) {
        for (final phrase in _englishAndHinglishSafetyPhrases) {
          if (paddedNorm.contains(' $phrase ') || rawLower.contains(phrase)) {
            matched.add(phrase);
          }
        }
      }
    }

    if (hasExpiredDateCandidate) {
      // If an OCR expiry date in the past appears alongside complaint/product context,
      // escalate as safety candidate unless explicitly negated.
      final textNorm = TextNormalizer.normalizeForIntentMatching(
        customerText ?? '',
      );
      if (!textNorm.contains('not expired') &&
          !textNorm.contains('expire nahi')) {
        matched.add('expired_date_detected');
      }
    }

    if (matched.isEmpty) {
      return const SafetyEscalationHint.none();
    }

    return SafetyEscalationHint(
      triggered: true,
      priority: 'P0',
      severity: 'CRITICAL',
      recommendedCategoryCode: 'FOOD_SAFETY_ALERT',
      recommendedHandler: 'safety.immediate_escalate',
      matchedSignals: matched.toSet().toList(growable: false),
      evidenceOptional: true,
      requiresManualFallbackAlwaysAvailable: true,
    );
  }
}
