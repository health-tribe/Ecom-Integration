import '../contracts/adapter_contracts.dart';
import '../models/analysis_status.dart';
import '../models/confidence.dart';
import '../models/language_models.dart';
import 'text_normalizer.dart';

/// Phase ML-A Language Identification coordinator.
///
/// Combines optional native ML Kit Language Identification with deterministic
/// script detection and Romanized Hindi / Hinglish lexical heuristics.
///
/// Preserves [originalText] verbatim, never auto-translates, and treats the
/// customer's existing language preference as authoritative.
class CareLanguageDetector {
  CareLanguageDetector({required LanguageIdentifierAdapter nativeAdapter})
    : _nativeAdapter = nativeAdapter;

  final LanguageIdentifierAdapter _nativeAdapter;

  /// Strong Romanized Hindi lexical markers (function words, verbs, nouns).
  static const Set<String> _romanizedHindiTokens = {
    'mera',
    'meri',
    'mere',
    'mujhe',
    'mujhko',
    'humara',
    'humko',
    'aap',
    'aapka',
    'tum',
    'kahan',
    'kaha',
    'kha',
    'kidhar',
    'kab',
    'kaise',
    'kyun',
    'kyu',
    'kya',
    'kaun',
    'kisko',
    'hai',
    'hain',
    'ho',
    'hua',
    'huwa',
    'hui',
    'huye',
    'nahi',
    'nahin',
    'nhi',
    'mat',
    'karo',
    'karna',
    'karen',
    'kijiye',
    'kardo',
    'kiya',
    'gaya',
    'gayi',
    'gaye',
    'aaya',
    'aayi',
    'aaye',
    'aayega',
    'ayega',
    'aaega',
    'hoga',
    'hogi',
    'honge',
    'raha',
    'rahi',
    'rahe',
    'tha',
    'thi',
    'tak',
    'abhi',
    'jaldi',
    'mila',
    'mili',
    'mile',
    'mil',
    'chahiye',
    'batao',
    'bataiye',
    'bhejo',
    'bhej',
    'dikhao',
    'paise',
    'paisa',
    'pese',
    'wapas',
    'vapas',
    'sikke',
    'khata',
    'saman',
    'saaman',
    'dabba',
    'toota',
    'tuta',
    'tuti',
    'tooti',
    'kharab',
    'kharaab',
    'galat',
    'nakli',
    'asli',
    'kat',
    'kata',
    'katega',
    'lekin',
    'par',
    'aur',
    'bhi',
    'mein',
    'ko',
    'ka',
    'ki',
    'ke',
    'se',
    'pe',
    'wala',
    'wali',
    'wale',
    'baat',
    'karni',
    'karwani',
    'karwana',
    'samasya',
    'shikayat',
    'madad',
    'kripya',
    'dusra',
    'pichla',
    'pehle',
    'baad',
    'khatam',
    'nikla',
    'keeda',
    'faphundi',
    'ulti',
    'tabiyat',
    'pet',
    'badbu',
    'chuka',
    'chuki',
    'bhai',
    'yaar',
    'dena',
    'dijiye',
    'lena',
    'lijiye',
    'ruk',
    'ruka',
    'atkaa',
    'atka',
    'khul',
    'chal',
    'chala',
    'tk',
    'kb',
    'pr',
    'rha',
    'rhi',
    'rhe',
    'phuncha',
    'pahuncha',
    'kr',
    'krna',
    'kro',
    'karke',
    'krke',
    'krwaya',
    'krwao',
    'dubara',
    'chipkaya',
    'daane',
    'khujli',
    'soojan',
    'dast',
    'bacha',
    'baccha',
    'peene',
    'khane',
    'bheja',
    'btao',
    'rifnd',
    'botle',
    'dhakkan',
    'kam',
    'sachet',
    'khrb',
    'gya',
    'gyi',
    'gye',
    'h',
    'm',
  };

  /// Common English words frequently mixed into Hinglish support queries.
  static const Set<String> _englishAnchorTokens = {
    'where',
    'is',
    'my',
    'the',
    'order',
    'payment',
    'refund',
    'cancel',
    'cancelled',
    'return',
    'replace',
    'replacement',
    'delivery',
    'delivered',
    'shipment',
    'track',
    'tracking',
    'status',
    'bottle',
    'product',
    'item',
    'damaged',
    'broken',
    'missing',
    'wrong',
    'expired',
    'expiry',
    'batch',
    'confirm',
    'confirmed',
    'pending',
    'failed',
    'fail',
    'deducted',
    'duplicate',
    'double',
    'but',
    'and',
    'not',
    'please',
    'help',
    'support',
    'ticket',
    'callback',
    'call',
    'agent',
    'login',
    'account',
    'subscription',
    'wallet',
    'coins',
    'gold',
    'silver',
    'reward',
    'rewards',
    'challenge',
    'steps',
    'step',
    'running',
    'meal',
    'device',
    'sync',
    'error',
    'app',
    'pack',
    'packet',
    'seal',
    'amount',
    'money',
    'invoice',
    'bill',
    'received',
    'receive',
    'delay',
    'delayed',
    'late',
    'issue',
    'problem',
    'still',
    'when',
    'why',
    'how',
    'what',
    'can',
    'could',
    'need',
    'want',
    'have',
    'has',
    'was',
    'were',
    'for',
    'from',
    'with',
  };

  Future<LanguageIdentificationResult> identify(
    String text, {
    String? authoritativeLocale,
    bool preferNativeMlKit = true,
    CareCancellationToken? cancellationToken,
  }) async {
    final originalText = text;
    final basic = TextNormalizer.normalizeBasic(text);
    final normalized = TextNormalizer.normalizeForIntentMatching(text);

    if (basic.isEmpty) {
      return LanguageIdentificationResult(
        status: AnalysisStatus.unsupportedInput,
        originalText: originalText,
        normalizedText: normalized,
        primaryCategory: CareLanguageCategory.unknown,
        candidates: const [],
        hasDevanagariScript: false,
        hasLatinScript: false,
        hasUnsupportedScript: false,
        authoritativePreferencePreserved: true,
        authoritativeLocale: authoritativeLocale,
        errorMessage: 'Empty input text.',
      );
    }

    final scripts = TextNormalizer.analyzeScripts(basic);
    if (scripts.totalLetters == 0) {
      return LanguageIdentificationResult(
        status: AnalysisStatus.unsupportedInput,
        originalText: originalText,
        normalizedText: normalized,
        primaryCategory: CareLanguageCategory.unknown,
        candidates: const [],
        hasDevanagariScript: false,
        hasLatinScript: false,
        hasUnsupportedScript: false,
        authoritativePreferencePreserved: true,
        authoritativeLocale: authoritativeLocale,
        clarificationPrompt:
            'Please share a short description in English, Hindi, or Hinglish.',
      );
    }

    if (cancellationToken?.isCancelled == true) {
      return LanguageIdentificationResult(
        status: AnalysisStatus.cancelled,
        originalText: originalText,
        normalizedText: normalized,
        primaryCategory: CareLanguageCategory.unknown,
        candidates: const [],
        hasDevanagariScript: scripts.hasDevanagari,
        hasLatinScript: scripts.hasLatin,
        hasUnsupportedScript: scripts.hasUnsupportedScript,
        authoritativePreferencePreserved: true,
        authoritativeLocale: authoritativeLocale,
      );
    }

    LanguageAdapterOutput? nativeOutput;
    if (preferNativeMlKit && await _nativeAdapter.isAvailable()) {
      nativeOutput = await _nativeAdapter.identifyPossibleLanguages(
        basic,
        cancellationToken: cancellationToken,
      );
      if (nativeOutput.status == AnalysisStatus.cancelled) {
        return LanguageIdentificationResult(
          status: AnalysisStatus.cancelled,
          originalText: originalText,
          normalizedText: normalized,
          primaryCategory: CareLanguageCategory.unknown,
          candidates: const [],
          hasDevanagariScript: scripts.hasDevanagari,
          hasLatinScript: scripts.hasLatin,
          hasUnsupportedScript: scripts.hasUnsupportedScript,
          authoritativePreferencePreserved: true,
          authoritativeLocale: authoritativeLocale,
        );
      }
    }

    final candidates = <LanguageCandidate>[];
    if (nativeOutput != null) {
      for (final p in nativeOutput.predictions) {
        final mapped = _mapBcp47ToCategory(p.bcp47Tag);
        candidates.add(
          LanguageCandidate(
            category: mapped,
            bcp47Tag: p.bcp47Tag,
            source: CandidateSource.mlKitLanguageId,
            confidence: ConfidenceBreakdown(
              nativeModelConfidence: p.confidence,
              provenanceNote: 'ML Kit Language ID',
            ),
          ),
        );
      }
    }

    // Check unsupported non-Latin/non-Devanagari scripts first.
    if (scripts.hasUnsupportedScript &&
        scripts.otherLetterChars >
            (scripts.devanagariChars + scripts.latinChars)) {
      return LanguageIdentificationResult(
        status: AnalysisStatus.unsupportedInput,
        originalText: originalText,
        normalizedText: normalized,
        primaryCategory: CareLanguageCategory.unsupported,
        candidates: [
          ...candidates,
          const LanguageCandidate(
            category: CareLanguageCategory.unsupported,
            bcp47Tag: 'und',
            source: CandidateSource.deterministicRule,
            confidence: ConfidenceBreakdown(
              deterministicScore: 0.95,
              provenanceNote: 'Non-Latin/Non-Devanagari script detected',
            ),
          ),
        ],
        hasDevanagariScript: scripts.hasDevanagari,
        hasLatinScript: scripts.hasLatin,
        hasUnsupportedScript: true,
        authoritativePreferencePreserved: true,
        authoritativeLocale: authoritativeLocale,
        clarificationPrompt:
            'We currently support English, Hindi, and Hinglish. Please rephrase or pick a category.',
      );
    }

    // Pure or mixed Devanagari detection.
    if (scripts.hasDevanagari) {
      final hasNonIdLatinWords = _countMeaningfulLatinWords(basic) > 0;
      final category = hasNonIdLatinWords
          ? CareLanguageCategory.mixedEnglishHindi
          : CareLanguageCategory.hindiDevanagari;
      final score = hasNonIdLatinWords ? 0.94 : 0.97;

      final combined = [
        LanguageCandidate(
          category: category,
          bcp47Tag: category.bcp47Hint,
          source: CandidateSource.deterministicRule,
          confidence: ConfidenceBreakdown(
            deterministicScore: score,
            provenanceNote: hasNonIdLatinWords
                ? 'Devanagari script mixed with Latin words'
                : 'Devanagari script detected',
          ),
        ),
        ...candidates,
      ];

      return LanguageIdentificationResult(
        status: AnalysisStatus.success,
        originalText: originalText,
        normalizedText: normalized,
        primaryCategory: category,
        candidates: combined,
        hasDevanagariScript: true,
        hasLatinScript: scripts.hasLatin,
        hasUnsupportedScript: scripts.hasUnsupportedScript,
        authoritativePreferencePreserved: true,
        authoritativeLocale: authoritativeLocale,
      );
    }

    // Latin-script analysis: distinguish English vs Romanized Hindi vs Hinglish vs unsupported Latin language.
    final latinTokens = _extractLowercaseAlphaTokens(basic);
    final normTokens = normalized.isEmpty
        ? const <String>[]
        : normalized.split(' ');
    var hindiHits = 0;
    var englishHits = 0;

    for (final t in {...latinTokens, ...normTokens}) {
      if (_romanizedHindiTokens.contains(t)) {
        hindiHits++;
      } else if (_englishAnchorTokens.contains(t)) {
        englishHits++;
      }
    }

    // Also inspect native ML Kit prediction if present for Latin text.
    final topNative = nativeOutput?.predictions.isNotEmpty == true
        ? nativeOutput!.predictions.first
        : null;

    if (hindiHits > 0 && englishHits > 0) {
      final category = CareLanguageCategory.hinglish;
      final score = (0.74 + (hindiHits * 0.05).clamp(0.0, 0.22)).clamp(
        0.0,
        0.96,
      );

      return LanguageIdentificationResult(
        status: AnalysisStatus.success,
        originalText: originalText,
        normalizedText: normalized,
        primaryCategory: category,
        candidates: [
          LanguageCandidate(
            category: category,
            bcp47Tag: category.bcp47Hint,
            source: CandidateSource.deterministicRule,
            confidence: ConfidenceBreakdown(
              deterministicScore: score,
              provenanceNote:
                  'Code-mixed lexical analysis (hi=$hindiHits, en=$englishHits)',
            ),
          ),
          ...candidates,
        ],
        hasDevanagariScript: false,
        hasLatinScript: true,
        hasUnsupportedScript: scripts.hasUnsupportedScript,
        authoritativePreferencePreserved: true,
        authoritativeLocale: authoritativeLocale,
      );
    }

    if (hindiHits > 0 && englishHits == 0) {
      final score = (0.75 + (hindiHits * 0.05).clamp(0.0, 0.22));
      return LanguageIdentificationResult(
        status: AnalysisStatus.success,
        originalText: originalText,
        normalizedText: normalized,
        primaryCategory: CareLanguageCategory.romanizedHindi,
        candidates: [
          LanguageCandidate(
            category: CareLanguageCategory.romanizedHindi,
            bcp47Tag: 'hi-Latn',
            source: CandidateSource.deterministicRule,
            confidence: ConfidenceBreakdown(
              deterministicScore: score,
              provenanceNote: 'Romanized Hindi lexical tokens ($hindiHits)',
            ),
          ),
          ...candidates,
        ],
        hasDevanagariScript: false,
        hasLatinScript: true,
        hasUnsupportedScript: scripts.hasUnsupportedScript,
        authoritativePreferencePreserved: true,
        authoritativeLocale: authoritativeLocale,
      );
    }

    // Check if native ML Kit strongly flags a non-EN/non-HI Latin language (e.g., French, Spanish).
    if (topNative != null &&
        topNative.bcp47Tag != 'en' &&
        topNative.bcp47Tag != 'hi' &&
        topNative.bcp47Tag != 'hi-Latn' &&
        topNative.bcp47Tag != 'und' &&
        topNative.confidence >= 0.70 &&
        englishHits == 0) {
      return LanguageIdentificationResult(
        status: AnalysisStatus.unsupportedInput,
        originalText: originalText,
        normalizedText: normalized,
        primaryCategory: CareLanguageCategory.unsupported,
        candidates: candidates,
        hasDevanagariScript: false,
        hasLatinScript: true,
        hasUnsupportedScript: scripts.hasUnsupportedScript,
        authoritativePreferencePreserved: true,
        authoritativeLocale: authoritativeLocale,
        clarificationPrompt:
            'Detected language (${topNative.bcp47Tag}) is outside English/Hindi/Hinglish support.',
      );
    }

    // Check short/ambiguous Latin utterances.
    if (englishHits == 0 && latinTokens.length <= 2) {
      final isEnNative =
          topNative?.bcp47Tag == 'en' && (topNative?.confidence ?? 0.0) >= 0.65;
      return LanguageIdentificationResult(
        status: isEnNative
            ? AnalysisStatus.lowConfidence
            : AnalysisStatus.ambiguous,
        originalText: originalText,
        normalizedText: normalized,
        primaryCategory: isEnNative
            ? CareLanguageCategory.english
            : CareLanguageCategory.unknown,
        candidates: [
          ...candidates,
          LanguageCandidate(
            category: isEnNative
                ? CareLanguageCategory.english
                : CareLanguageCategory.unknown,
            bcp47Tag: isEnNative ? 'en' : 'und',
            source: CandidateSource.deterministicRule,
            confidence: ConfidenceBreakdown(
              deterministicScore: isEnNative ? 0.55 : 0.30,
              provenanceNote: 'Short utterance without clear language markers',
            ),
          ),
        ],
        hasDevanagariScript: false,
        hasLatinScript: true,
        hasUnsupportedScript: scripts.hasUnsupportedScript,
        authoritativePreferencePreserved: true,
        authoritativeLocale: authoritativeLocale,
        clarificationPrompt:
            'Could you add a few more words in English or Hindi so we understand better?',
      );
    }

    // Default English when English anchors or ML Kit `en` match cleanly.
    final enScore = englishHits > 0
        ? (0.72 + (englishHits * 0.04).clamp(0.0, 0.24))
        : (topNative?.bcp47Tag == 'en' ? topNative!.confidence : 0.65);

    return LanguageIdentificationResult(
      status: englishHits > 0 || (topNative?.bcp47Tag == 'en')
          ? AnalysisStatus.success
          : AnalysisStatus.lowConfidence,
      originalText: originalText,
      normalizedText: normalized,
      primaryCategory: CareLanguageCategory.english,
      candidates: [
        LanguageCandidate(
          category: CareLanguageCategory.english,
          bcp47Tag: 'en',
          source: CandidateSource.deterministicRule,
          confidence: ConfidenceBreakdown(
            deterministicScore: enScore,
            provenanceNote: 'English lexical/structural match',
          ),
        ),
        ...candidates,
      ],
      hasDevanagariScript: false,
      hasLatinScript: true,
      hasUnsupportedScript: scripts.hasUnsupportedScript,
      authoritativePreferencePreserved: true,
      authoritativeLocale: authoritativeLocale,
    );
  }

  static CareLanguageCategory _mapBcp47ToCategory(String tag) {
    final lower = tag.toLowerCase();
    if (lower == 'en' || lower.startsWith('en-')) {
      return CareLanguageCategory.english;
    }
    if (lower == 'hi' || lower == 'hi-in') {
      return CareLanguageCategory.hindiDevanagari;
    }
    if (lower == 'hi-latn') {
      return CareLanguageCategory.romanizedHindi;
    }
    if (lower == 'und') return CareLanguageCategory.unknown;
    return CareLanguageCategory.unsupported;
  }

  static List<String> _extractLowercaseAlphaTokens(String input) {
    final matches = RegExp(r'[A-Za-z]+').allMatches(input);
    return matches
        .map((m) => m.group(0)!.toLowerCase())
        .toList(growable: false);
  }

  static int _countMeaningfulLatinWords(String input) {
    final matches = RegExp(r'\b[A-Za-z]{2,}\b').allMatches(input);
    var count = 0;
    for (final m in matches) {
      final word = m.group(0)!.toLowerCase();
      // Exclude pure ID prefixes like HT, ORD, PAY, AWB, UTR, RRN.
      if (const {
        'ht',
        'ord',
        'pay',
        'awb',
        'utr',
        'rrn',
        'inv',
        'sku',
      }.contains(word)) {
        continue;
      }
      count++;
    }
    return count;
  }
}
