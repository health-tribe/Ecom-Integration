import '../language/text_normalizer.dart';
import '../models/safety_models.dart';

/// Deterministic P0 safety escalation guidance aligned with Health Tribe's
/// `customer_support/domain/phase4c_models.py` (`BUILTIN_SAFETY_OVERRIDE`,
/// `FOOD_SAFETY_ALERT`, `P0`).
///
/// Key invariants:
/// - Escalates **product safety concerns** without offering medical diagnoses or
///   treatment recommendations.
/// - Uses **clause-aware and symptom-specific negation scoping**: negating an
///   earlier clause (e.g. `"Earlier I had no allergic reaction, but now my baby
///   got hives and vomiting"`) NEVER suppresses a genuine subsequent adverse
///   event, contamination, or tampering signal.
/// - Handles singular/plural symptom tokens, caregiver/pediatric phrasing,
///   post-consumption adverse reactions (immediate or delayed), contamination,
///   tampered packaging, and English / Hindi / Hinglish spelling variants.
/// - Never depends on ML Kit confidence, OCR blur, or evidence availability.
class SafetyEscalationDetector {
  const SafetyEscalationDetector();

  static final RegExp _clauseSplitRegex = RegExp(
    r'(?:[.,;!?।\n]+|\b(?:but|however|yet|though|although|except|now|later|afterwards|lekin|par|magar)\b)',
    caseSensitive: false,
  );

  // ---------------- Category 1: Adverse Reactions & Symptoms ----------------
  static const List<String> _adverseSymptomTokens = [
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
    'poisoning',
    'hospitalized',
    'hospitalised',
    'beemar',
    'bimar',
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

  static const List<String> _contaminationNegationGuards = [
    'not contaminated',
    'not spoiled',
    'not rotten',
    'no fungus',
    'no mold',
    'no mould',
    'kharab nahi hai',
    'kharab nahi',
  ];

  static const List<String> _tamperNegationGuards = [
    'seal is intact',
    'seal intact',
    'seal not broken',
    'not tampered',
    'seal sahi hai',
  ];

  SafetyEscalationHint evaluate({
    String? customerText,
    String? ocrText,
    bool hasExpiredDateCandidate = false,
  }) {
    final matched = <String>[];
    final segments = <_SafetyInputSegment>[
      if (customerText != null && customerText.trim().isNotEmpty)
        ..._splitClauses(customerText),
      if (ocrText != null && ocrText.trim().isNotEmpty)
        ..._splitClauses(ocrText),
    ];

    for (final seg in segments) {
      _evaluateSingleClause(seg.raw, matched);
    }

    if (hasExpiredDateCandidate) {
      final customerClauses = customerText == null
          ? const <_SafetyInputSegment>[]
          : _splitClauses(customerText);
      final explicitNoExpiry =
          customerClauses.isNotEmpty &&
          customerClauses.every(
            (c) => _matchesAny(
              ' ${TextNormalizer.normalizeForIntentMatching(c.raw)} ',
              c.raw.toLowerCase(),
              _expiryNegationGuards,
            ),
          );
      if (!explicitNoExpiry) {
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

  static List<_SafetyInputSegment> _splitClauses(String text) {
    final rawParts = text.split(_clauseSplitRegex);
    final out = <_SafetyInputSegment>[];
    for (final part in rawParts) {
      final trimmed = part.trim();
      if (trimmed.isNotEmpty) {
        out.add(_SafetyInputSegment(trimmed));
      }
    }
    return out;
  }

  static void _evaluateSingleClause(String clauseRaw, List<String> matched) {
    final rawLower = clauseRaw.toLowerCase();
    final norm = TextNormalizer.normalizeForIntentMatching(clauseRaw);
    if (norm.isEmpty && clauseRaw.trim().isEmpty) return;
    final paddedNorm = ' $norm ';
    final tokens = norm.split(' ').where((t) => t.isNotEmpty).toSet();

    // 1. Adverse reactions & symptom-specific negation within this clause only.
    for (final tok in _adverseSymptomTokens) {
      final present =
          tokens.contains(tok) ||
          (!_isAsciiWord(tok) && clauseRaw.contains(tok));
      if (present && !_isSignalNegatedInClause(paddedNorm, rawLower, tok)) {
        matched.add(tok);
      }
    }
    for (final phrase in _adversePhrases) {
      final present =
          paddedNorm.contains(' $phrase ') || rawLower.contains(phrase);
      if (present && !_isSignalNegatedInClause(paddedNorm, rawLower, phrase)) {
        matched.add(phrase);
      }
    }

    final hasPediatric = _pediatricOrCaregiverTokens.any(
      (t) => tokens.contains(t) || (!_isAsciiWord(t) && clauseRaw.contains(t)),
    );
    final hasPostConsumption = _postConsumptionCues.any(
      (c) => paddedNorm.contains(' $c ') || rawLower.contains(c),
    );
    final hasDistress = _contextualDistressTokens.any(
      (t) =>
          (tokens.contains(t) || (!_isAsciiWord(t) && clauseRaw.contains(t))) &&
          !_isSignalNegatedInClause(paddedNorm, rawLower, t),
    );
    if ((hasPediatric || hasPostConsumption) && hasDistress) {
      matched.add(
        hasPediatric
            ? 'pediatric_or_caregiver_adverse_event'
            : 'post_consumption_adverse_event',
      );
    }

    // 2. Contamination & spoilage scoped per-signal within this clause.
    for (final tok in _contaminationTokens) {
      if ((tokens.contains(tok) ||
              (!_isAsciiWord(tok) && clauseRaw.contains(tok))) &&
          !_isSignalNegatedInClause(paddedNorm, rawLower, tok)) {
        matched.add(tok);
      }
    }
    for (final phrase in _contaminationPhrases) {
      if ((paddedNorm.contains(' $phrase ') || rawLower.contains(phrase)) &&
          !_isSignalNegatedInClause(paddedNorm, rawLower, phrase)) {
        matched.add(phrase);
      }
    }

    // 3. Tampered packaging scoped per-signal within this clause.
    for (final tok in _tamperTokens) {
      if (tokens.contains(tok) &&
          !_isSignalNegatedInClause(paddedNorm, rawLower, tok)) {
        matched.add(tok);
      }
    }
    for (final phrase in _tamperPhrases) {
      if ((paddedNorm.contains(' $phrase ') || rawLower.contains(phrase)) &&
          !_isSignalNegatedInClause(paddedNorm, rawLower, phrase)) {
        matched.add(phrase);
      }
    }
    final sealStateNegated = _matchesAny(
      paddedNorm,
      rawLower,
      _tamperNegationGuards,
    );
    if (!sealStateNegated &&
        tokens.contains('seal') &&
        (tokens.contains('cut') ||
            tokens.contains('torn') ||
            tokens.contains('damaged') ||
            tokens.contains('broken') ||
            tokens.contains('opened') ||
            tokens.contains('chipkaya'))) {
      matched.add('seal_tampering_detected');
    }

    // 4. Expired / unsafe product scoped per-signal within this clause.
    final expiryOnlyNegated = _matchesAny(
      paddedNorm,
      rawLower,
      _expiryNegationGuards,
    );
    for (final phrase in _expirySafetyPhrases) {
      final isExpiryTerm =
          phrase.contains('expir') || phrase.contains('एक्सपायर');
      if (isExpiryTerm && expiryOnlyNegated) continue;
      if ((paddedNorm.contains(' $phrase ') ||
              rawLower.contains(phrase) ||
              (!_isAsciiWord(phrase) && clauseRaw.contains(phrase))) &&
          !_isSignalNegatedInClause(paddedNorm, rawLower, phrase)) {
        matched.add(phrase);
      }
    }
  }

  /// Checks signal-specific negation in the immediate local window preceding or
  /// immediately following [signal] within the same clause (e.g. `"no mold"`,
  /// `"no allergic reaction"`, `"kharab nahi"`, `"not vomiting"`), without ever
  /// suppressing a different genuine signal such as `"chemical smell"` or
  /// `"vomiting"` in the same or later clause.
  static bool _isSignalNegatedInClause(
    String paddedNorm,
    String rawLower,
    String signal,
  ) {
    final escaped = RegExp.escape(signal);
    final negPattern = RegExp(
      '(?:no|not|without|nahi|koi\\s+nahi|never|zero|none)\\s+(?:any\\s+|severe\\s+|major\\s+)?$escaped',
      caseSensitive: false,
    );
    if (negPattern.hasMatch(paddedNorm) || negPattern.hasMatch(rawLower)) {
      return true;
    }
    final hiSuffixPattern = RegExp(
      '$escaped\\s+(?:nahi|nhi|nai)',
      caseSensitive: false,
    );
    if (hiSuffixPattern.hasMatch(paddedNorm) ||
        hiSuffixPattern.hasMatch(rawLower)) {
      return true;
    }
    if (signal == 'seal' &&
        _matchesAny(paddedNorm, rawLower, _tamperNegationGuards)) {
      return true;
    }
    if ((signal == 'kharab' || signal == 'खराब') &&
        _matchesAny(paddedNorm, rawLower, _contaminationNegationGuards)) {
      return true;
    }
    if ((signal == 'mold' || signal == 'mould' || signal == 'fungus') &&
        (paddedNorm.contains(' no $signal ') ||
            rawLower.contains('no $signal'))) {
      return true;
    }
    if (signal == 'allergic' &&
        (paddedNorm.contains(' no allergic reaction ') ||
            rawLower.contains('no allergic reaction'))) {
      return true;
    }
    if ((signal == 'chemical smell' ||
            signal == 'foul smell' ||
            signal == 'weird smell') &&
        (paddedNorm.contains(' no $signal ') ||
            rawLower.contains('no $signal'))) {
      return true;
    }
    if ((signal == 'side effect' || signal == 'side effects') &&
        (paddedNorm.contains(' no side effect') ||
            rawLower.contains('no side effect'))) {
      return true;
    }
    if ((signal == 'allergy' || signal == 'reaction') &&
        (paddedNorm.contains(' no allergy ') ||
            paddedNorm.contains(' no reaction ') ||
            paddedNorm.contains(' no adverse reaction ') ||
            paddedNorm.contains(' no allergic reaction '))) {
      return true;
    }
    return false;
  }

  static bool _matchesAny(
    String paddedNorm,
    String rawLower,
    List<String> guards,
  ) => guards.any((g) => paddedNorm.contains(' $g ') || rawLower.contains(g));

  static bool _isAsciiWord(String s) =>
      s.codeUnits.every((c) => (c >= 97 && c <= 122) || c == 32);
}

class _SafetyInputSegment {
  const _SafetyInputSegment(this.raw);
  final String raw;
}
