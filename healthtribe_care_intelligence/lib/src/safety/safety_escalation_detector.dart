import '../language/text_normalizer.dart';
import '../models/safety_models.dart';

/// Deterministic P0 safety escalation guidance aligned with Health Tribe's
/// `customer_support/domain/phase4c_models.py` (`BUILTIN_SAFETY_OVERRIDE`,
/// `FOOD_SAFETY_ALERT`, `P0`).
///
/// Key invariants:
/// - Escalates **product safety concerns** without offering medical diagnoses or
///   treatment recommendations.
/// - Handles singular/plural symptom tokens, caregiver/pediatric phrasing,
///   post-consumption adverse reactions (immediate or delayed), contamination,
///   tampered packaging, and English / Hindi / Hinglish spelling variants.
/// - Category-scoped negations (e.g. `"not expired"` or `"seal not broken"`)
///   suppress ONLY that specific sub-check and never suppress co-occurring
///   adverse symptoms, contamination, or tampering indicators.
/// - Never depends on ML Kit confidence, OCR blur, or evidence availability.
class SafetyEscalationDetector {
  const SafetyEscalationDetector();

  // ---------------- Category 1: Adverse Reactions & Symptoms ----------------
  static const List<String> _adverseSymptomTokens = [
    // Singular & plural dermal / allergic symptoms
    'rash',
    'rashes',
    'hive',
    'hives',
    'blister',
    'blisters',
    'itch',
    'itches',
    'itching',
    'itchy',
    'khujli',
    'daane',
    'dane',
    'allergy',
    'allergies',
    'allergic',
    // Singular & plural GI / systemic symptoms
    'vomit',
    'vomits',
    'vomited',
    'vomiting',
    'puke',
    'puked',
    'puking',
    'nausea',
    'nauseous',
    'diarrhea',
    'diarrhoea',
    'cramp',
    'cramps',
    'ulti',
    'ultiyan',
    'dast',
    // Swelling / airway / cardiac / neuro urgency
    'swelling',
    'swollen',
    'soojan',
    'sujan',
    'choking',
    'dizzy',
    'dizziness',
    'faint',
    'fainted',
    'fainting',
    'unconscious',
    'chakkar',
    // Severity & acute clinical escalation cues
    'poisoning',
    'hospitalized',
    'hospitalised',
    'beemar',
    'bimar',
    // Devanagari single/inflected words
    'उल्टी',
    'उल्टियां',
    'दाने',
    'खुजली',
    'सूजन',
    'दस्त',
    'चक्कर',
    'एलर्जी',
    'अस्पताल',
    'जहर',
  ];

  static const List<String> _adversePhrases = [
    'food poisoning',
    'allergic reaction',
    'allergy ho gayi',
    'allergy reaction',
    'adverse reaction',
    'bad reaction',
    'side effect',
    'side effects',
    'throwing up',
    'threw up',
    'loose motion',
    'loose motions',
    'stomach pain',
    'stomach ache',
    'stomach cramps',
    'abdominal pain',
    'pet kharab',
    'pet dard',
    'pet mein dard',
    'tabiyat kharab',
    'tabiyat bigad',
    'chakkar aa rahe',
    'breathing issue',
    'difficulty breathing',
    'trouble breathing',
    'shortness of breath',
    'saans lene mein',
    'saans phool',
    'chest pain',
    'chest tightness',
    'seene mein dard',
    'swelling after',
    'urgent health',
    'medical emergency',
    'sick after eating',
    'sick after drinking',
    'sick after taking',
    'sick after consuming',
    'reaction after taking',
    'reaction after eating',
    'reaction after drinking',
    'ulti ho rahi',
    'ulti aa rahi',
    'तीव्र दर्द',
    'तबीयत खराब',
    'पेट दर्द',
    'सीने में दर्द',
    'सांस लेने',
  ];

  // Contextual co-occurrence: caregiver / pediatric subject or post-consumption
  // trigger + non-specific distress/illness cues that alone might be casual.
  static const List<String> _pediatricOrCaregiverTokens = [
    'baby',
    'babies',
    'infant',
    'infants',
    'toddler',
    'toddlers',
    'kid',
    'kids',
    'child',
    'children',
    'son',
    'daughter',
    'mom',
    'mother',
    'father',
    'dad',
    'parent',
    'parents',
    'bacha',
    'baccha',
    'bachhe',
    'bachi',
    'बच्चा',
    'बच्चे',
    'बच्ची',
  ];

  static const List<String> _postConsumptionCues = [
    'after drinking',
    'after eating',
    'after taking',
    'after having',
    'after consuming',
    'after consuming this',
    'next day',
    'hours after',
    'later that night',
    'pine ke baad',
    'peene ke baad',
    'khane ke baad',
    'lene ke baad',
    'पीने के बाद',
    'खाने के बाद',
    'लेने के बाद',
  ];

  static const List<String> _contextualDistressTokens = [
    'sick',
    'ill',
    'unwell',
    'fever',
    'crying',
    'pain',
    'reaction',
    'reactions',
    'symptom',
    'symptoms',
    'weakness',
    'weak',
    'doctor',
    'clinic',
    'emergency',
    'er',
    'icu',
    'hospital',
    'बुखार',
    'बीमार',
    'रिएक्शन',
  ];

  static const List<String> _adverseNegationGuards = [
    'no adverse reaction',
    'no allergic reaction',
    'no side effect',
    'no side effects',
    'not sick',
    'no symptoms',
    'koi reaction nahi',
  ];

  // ---------------- Category 2: Contamination & Spoilage ----------------
  static const List<String> _contaminationTokens = [
    'contaminated',
    'contamination',
    'fungus',
    'faphundi',
    'mold',
    'moldy',
    'mould',
    'mouldy',
    'spoiled',
    'spoilt',
    'rotten',
    'stinking',
    'stinks',
    'keeda',
    'kida',
    'worms',
    'worm',
    'insects',
    'insect',
    'खराब',
    'सड़ा',
    'फफूंद',
    'कीड़ा',
    'दूषित',
  ];

  static const List<String> _contaminationPhrases = [
    'insect in',
    'worm in',
    'bugs in',
    'bug in',
    'hair in',
    'keeda nikla',
    'kida nikla',
    'foreign object',
    'foreign particle',
    'glass piece',
    'plastic piece',
    'metal piece',
    'foul smell',
    'weird smell',
    'strange smell',
    'chemical smell',
    'chemical taste',
    'metallic taste',
    'badbu aa rahi',
    'ajeeb smell',
    'ajeeb badbu',
    'tastes sour',
    'sour taste',
    'bad taste',
    'rancid smell',
    'अजीब बदबू',
  ];

  static const List<String> _contaminationNegationGuards = [
    'not contaminated',
    'not spoiled',
    'not rotten',
    'kharab nahi hai',
    'kharab nahi',
  ];

  // ---------------- Category 3: Tampered Packaging ----------------
  static const List<String> _tamperTokens = [
    'tampered',
    'tampering',
    'unsealed',
    'resealed',
  ];

  static const List<String> _tamperPhrases = [
    'seal broken',
    'seal cut',
    'seal tape cut',
    'tape cut',
    'seal tuti',
    'seal tooti',
    'seal open',
    'broken seal',
    'missing seal',
    'already opened',
    'previously opened',
    'dubara chipkaya',
    're taped',
    'retaped',
    'tamper evident',
    'pack open',
    'packet khula',
    'सील टूटी',
    'खुला हुआ',
    'टेप कटा',
  ];

  static const List<String> _tamperNegationGuards = [
    'seal is intact',
    'seal intact',
    'seal not broken',
    'not tampered',
    'seal sahi hai',
  ];

  // ---------------- Category 4: Expired / Unsafe Product ----------------
  static const List<String> _expirySafetyPhrases = [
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
    'एक्सपायर',
    'एक्सपायर्ड',
  ];

  static const List<String> _expiryNegationGuards = [
    'not expired',
    'product is not expired',
    'not past expiry',
    'expire nahi hai',
    'expire nahi',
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

    final customerOnlyNorm = TextNormalizer.normalizeForIntentMatching(
      customerText ?? '',
    );
    final paddedCustomer = ' $customerOnlyNorm ';

    if (combinedRaw.isNotEmpty) {
      final rawLower = combinedRaw.toLowerCase();
      final norm = TextNormalizer.normalizeForIntentMatching(combinedRaw);
      final paddedNorm = ' $norm ';
      final tokens = norm.split(' ').where((t) => t.isNotEmpty).toSet();

      // 1. Adverse reactions (only suppressed by explicit adverse-reaction negations).
      final adverseNegated = _matchesAny(
        paddedNorm,
        rawLower,
        _adverseNegationGuards,
      );
      if (!adverseNegated) {
        for (final tok in _adverseSymptomTokens) {
          if (tokens.contains(tok) ||
              (!_isAsciiWord(tok) && combinedRaw.contains(tok))) {
            matched.add(tok);
          }
        }
        for (final phrase in _adversePhrases) {
          if (paddedNorm.contains(' $phrase ') || rawLower.contains(phrase)) {
            matched.add(phrase);
          }
        }

        final hasPediatricSubject = _pediatricOrCaregiverTokens.any(
          (t) =>
              tokens.contains(t) ||
              (!_isAsciiWord(t) && combinedRaw.contains(t)),
        );
        final hasPostConsumption = _postConsumptionCues.any(
          (c) => paddedNorm.contains(' $c ') || rawLower.contains(c),
        );
        final hasDistressCue = _contextualDistressTokens.any(
          (t) =>
              tokens.contains(t) ||
              (!_isAsciiWord(t) && combinedRaw.contains(t)),
        );
        if ((hasPediatricSubject || hasPostConsumption) && hasDistressCue) {
          matched.add(
            hasPediatricSubject
                ? 'pediatric_or_caregiver_adverse_event'
                : 'post_consumption_adverse_event',
          );
        }
        if (hasPediatricSubject && hasPostConsumption) {
          // High sensitivity for infants/children + consumption report even with mild wording.
          final ambiguousSymptomWords = [
            'vomit',
            'rash',
            'redness',
            'upset',
            'uncomfortable',
            'diarrhea',
            'allergy',
            'ulti',
          ];
          if (ambiguousSymptomWords.any(rawLower.contains)) {
            matched.add('pediatric_post_consumption_signal');
          }
        }
      }

      // 2. Contamination & spoilage.
      final contaminationNegated = _matchesAny(
        paddedNorm,
        rawLower,
        _contaminationNegationGuards,
      );
      if (!contaminationNegated) {
        for (final tok in _contaminationTokens) {
          if (tokens.contains(tok) ||
              (!_isAsciiWord(tok) && combinedRaw.contains(tok))) {
            matched.add(tok);
          }
        }
        for (final phrase in _contaminationPhrases) {
          if (paddedNorm.contains(' $phrase ') || rawLower.contains(phrase)) {
            matched.add(phrase);
          }
        }
      }

      // 3. Tampered packaging & broken seals.
      final tamperNegated = _matchesAny(
        paddedNorm,
        rawLower,
        _tamperNegationGuards,
      );
      if (!tamperNegated) {
        for (final tok in _tamperTokens) {
          if (tokens.contains(tok)) {
            matched.add(tok);
          }
        }
        for (final phrase in _tamperPhrases) {
          if (paddedNorm.contains(' $phrase ') || rawLower.contains(phrase)) {
            matched.add(phrase);
          }
        }
        // Handle split seal + tamper/cut phrasing ("seal tape cut", "seal dubara chipkaya").
        if (tokens.contains('seal') &&
            (tokens.contains('cut') ||
                tokens.contains('torn') ||
                tokens.contains('damaged') ||
                tokens.contains('broken') ||
                tokens.contains('opened') ||
                tokens.contains('chipkaya'))) {
          matched.add('seal_tampering_detected');
        }
      }

      // 4. Expired / unsafe product (scoped so "not expired" does NOT block #1-#3).
      final expiryNegated = _matchesAny(
        paddedCustomer,
        (customerText ?? '').toLowerCase(),
        _expiryNegationGuards,
      );
      if (!expiryNegated) {
        for (final phrase in _expirySafetyPhrases) {
          if (paddedNorm.contains(' $phrase ') ||
              rawLower.contains(phrase) ||
              (!_isAsciiWord(phrase) && combinedRaw.contains(phrase))) {
            matched.add(phrase);
          }
        }
      }
    }

    if (hasExpiredDateCandidate) {
      final expiryNegated = _matchesAny(
        paddedCustomer,
        (customerText ?? '').toLowerCase(),
        _expiryNegationGuards,
      );
      if (!expiryNegated) {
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

  static bool _matchesAny(
    String paddedNorm,
    String rawLower,
    List<String> guards,
  ) => guards.any((g) => paddedNorm.contains(' $g ') || rawLower.contains(g));

  static bool _isAsciiWord(String s) =>
      s.codeUnits.every((c) => (c >= 97 && c <= 122) || c == 32);
}
