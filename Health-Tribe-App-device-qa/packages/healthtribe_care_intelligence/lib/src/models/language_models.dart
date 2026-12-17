import 'analysis_status.dart';
import 'confidence.dart';

/// Supported language categories aligned with Health Tribe EN / HI / Hinglish care.
enum CareLanguageCategory {
  english('en', 'English'),
  hindiDevanagari('hi', 'Hindi (Devanagari)'),
  romanizedHindi('hi-Latn', 'Romanized Hindi'),
  hinglish('hinglish', 'Hinglish'),
  mixedEnglishHindi('hi-IN', 'Mixed English & Hindi'),
  unknown('und', 'Unknown'),
  unsupported('unsupported', 'Unsupported');

  const CareLanguageCategory(this.bcp47Hint, this.displayName);
  final String bcp47Hint;
  final String displayName;
}

class LanguageCandidate {
  const LanguageCandidate({
    required this.category,
    required this.bcp47Tag,
    required this.source,
    required this.confidence,
  });

  final CareLanguageCategory category;
  final String bcp47Tag;
  final CandidateSource source;
  final ConfidenceBreakdown confidence;

  Map<String, dynamic> toJson() => {
    'category': category.name,
    'bcp47_tag': bcp47Tag,
    'source': source.wireValue,
    'confidence': confidence.toJson(),
  };
}

class LanguageIdentificationResult {
  const LanguageIdentificationResult({
    required this.status,
    required this.originalText,
    required this.normalizedText,
    required this.primaryCategory,
    required this.candidates,
    required this.hasDevanagariScript,
    required this.hasLatinScript,
    required this.hasUnsupportedScript,
    required this.authoritativePreferencePreserved,
    this.authoritativeLocale,
    this.clarificationPrompt,
    this.errorMessage,
  });

  final AnalysisStatus status;
  final String originalText;
  final String normalizedText;
  final CareLanguageCategory primaryCategory;
  final List<LanguageCandidate> candidates;
  final bool hasDevanagariScript;
  final bool hasLatinScript;
  final bool hasUnsupportedScript;
  final bool authoritativePreferencePreserved;
  final String? authoritativeLocale;
  final String? clarificationPrompt;
  final String? errorMessage;

  Map<String, dynamic> toJson() => {
    'status': status.wireValue,
    'primary_category': primaryCategory.name,
    'bcp47_hint': primaryCategory.bcp47Hint,
    'has_devanagari_script': hasDevanagariScript,
    'has_latin_script': hasLatinScript,
    'has_unsupported_script': hasUnsupportedScript,
    'authoritative_preference_preserved': authoritativePreferencePreserved,
    if (authoritativeLocale != null)
      'authoritative_locale': authoritativeLocale,
    if (clarificationPrompt != null)
      'clarification_prompt': clarificationPrompt,
    'candidates': candidates.map((c) => c.toJson()).toList(growable: false),
  };
}
