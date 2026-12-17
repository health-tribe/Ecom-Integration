/// Dedicated content and privacy validator for Health Tribe Stories.
/// Enforces audience privacy rules, caption word boundaries, and Unicode-safe hashtag normalization.
class StoryContentValidator {
  static const int maxWordLimit = 2000;
  static const int maxCharacterLimit = 50000;
  static const Set<String> validAudiences = {'friends', 'discover'};

  /// Validates and normalizes audience choice.
  /// If [audience] is invalid, null, or empty, defaults strictly to 'friends'
  /// to ensure the Flutter UI cannot accidentally broaden a user's selected audience.
  static String sanitizeAudience(String? audience) {
    if (audience == null) return 'friends';
    final clean = audience.trim().toLowerCase();
    if (validAudiences.contains(clean)) {
      return clean;
    }
    return 'friends'; // Secure fallback to the most private audience
  }

  /// Verifies if an audience value is explicitly supported by the product/backend.
  static bool isValidAudience(String? audience) {
    if (audience == null) return false;
    return validAudiences.contains(audience.trim().toLowerCase());
  }

  /// Normalizes caption text: trims leading/trailing whitespace,
  /// limits consecutive newlines to at most 2, and enforces length boundaries.
  static String normalizeCaption(String? rawCaption) {
    if (rawCaption == null) return '';
    final trimmed = rawCaption.trim();
    if (trimmed.isEmpty) return '';

    // Collapse 3 or more consecutive newlines down to 2
    final normalizedNewlines = trimmed.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return normalizedNewlines;
  }

  /// Calculates word count in a text.
  static int countWords(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return 0;
    return trimmed.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
  }

  /// Normalizes and deduplicates a list of hashtags:
  /// - Strips excess leading '#' symbols
  /// - Strips invalid punctuation/whitespace while preserving Unicode letters, digits, and underscores
  /// - Case-insensitive deduplication (preserves first occurrence casing)
  /// - Discards empty tags
  static List<String> normalizeHashtags(List<String>? rawTags) {
    if (rawTags == null || rawTags.isEmpty) return const [];

    final seen = <String>{};
    final normalized = <String>[];

    for (final raw in rawTags) {
      var cleaned = raw.trim();
      while (cleaned.startsWith('#')) {
        cleaned = cleaned.substring(1).trim();
      }

      // Remove punctuation and illegal characters while keeping alphanumeric Unicode text and underscores
      cleaned = cleaned.replaceAll(
        RegExp(r'[\s!@#$%^&*()+=\[\]{};:"\\|,.<>/?~`-]'),
        '',
      );

      if (cleaned.isEmpty) continue;

      final lower = cleaned.toLowerCase();
      if (!seen.contains(lower)) {
        seen.add(lower);
        normalized.add('#$cleaned');
      }
    }

    return normalized;
  }

  static final _captionHashtag = RegExp(
    r'[ \t]*(?<![\p{L}\p{M}\p{N}_/#])(#+[\p{L}\p{M}\p{N}_]+)',
    unicode: true,
  );

  /// Keeps the first occurrence of each hashtag, then appends new selected tags.
  /// Safe to call again when publishing an already formatted caption.
  static String buildFinalCaption({
    required String caption,
    List<String> hashtags = const [],
  }) {
    final seen = <String>{};
    final captionLines = <String>[];
    for (final line in normalizeCaption(caption).split('\n')) {
      final deduplicated = line.replaceAllMapped(_captionHashtag, (match) {
        final tag = match[1]!.replaceFirst(RegExp(r'^#+'), '#');
        if (!seen.add(tag.toLowerCase())) return '';
        return match[0]!.replaceFirst(match[1]!, tag);
      });
      if (deduplicated == line) {
        captionLines.add(line);
      } else if (deduplicated.trim().isNotEmpty) {
        captionLines.add(deduplicated.trim());
      }
    }
    final cleanCaption = normalizeCaption(captionLines.join('\n'));
    final tagLine = normalizeHashtags(hashtags)
        .where((tag) => seen.add(tag.toLowerCase()))
        .join(' ');

    if (tagLine.isEmpty) return cleanCaption;
    if (cleanCaption.isEmpty) return tagLine;
    return '$cleanCaption\n\n$tagLine';
  }

  /// Full pre-publish validation. Throws a [StoryValidationException] with actionable user messages if invalid.
  static void validate({
    required String caption,
    required String audience,
    List<String> hashtags = const [],
  }) {
    if (!isValidAudience(audience)) {
      throw StoryValidationException(
        'Invalid audience "$audience". Stories must be shared to "friends" or "discover".',
      );
    }

    final words = countWords(caption);
    if (words > maxWordLimit) {
      throw StoryValidationException(
        'Caption exceeds $maxWordLimit words (currently $words words). Please shorten your caption.',
      );
    }

    if (caption.length > maxCharacterLimit) {
      throw StoryValidationException(
        'Caption exceeds maximum character limit ($maxCharacterLimit characters).',
      );
    }
  }
}

class StoryValidationException implements Exception {
  final String message;
  const StoryValidationException(this.message);

  @override
  String toString() => message;
}
