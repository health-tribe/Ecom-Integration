import 'dart:math' as math;

import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';

/// Represents a single creator's grouped trending highlight ring on Discover.
class TrendingAuthorGroup {
  final String authorKey;
  final String displayName;
  final String? avatarUrl;
  final List<StoryPost> stories;
  final double score;
  final bool hasUnseen;
  final bool isFriend;

  const TrendingAuthorGroup({
    required this.authorKey,
    required this.displayName,
    this.avatarUrl,
    required this.stories,
    required this.score,
    required this.hasUnseen,
    required this.isFriend,
  });
}

/// Dynamic ranking, privacy-filtering, and sanitization engine for
/// Discover's "View trending posts" highlight strip.
class TrendingHighlightRanker {
  TrendingHighlightRanker._();

  static const int maxDisplayAuthors = 20;
  static const int maxStoriesPerAuthor = 8;
  static const int maxUsernameLength = 40;

  // Strips ASCII control chars and Unicode bidirectional/zero-width overrides
  // to prevent UI spoofing or text-rendering attacks.
  static final RegExp _unsafeTextPattern = RegExp(
    r'[\x00-\x1F\x7F\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]',
  );

  static String sanitizeDisplayName(String? raw) {
    final cleaned = (raw ?? '').replaceAll(_unsafeTextPattern, '').trim();
    if (cleaned.isEmpty) return 'tribe_member';
    if (cleaned.length <= maxUsernameLength) return cleaned;
    return cleaned.substring(0, maxUsernameLength);
  }

  /// Validates that a media URL uses http/https (or normalizes relative /api/
  /// paths) and rejects dangerous schemes such as javascript:, data:, or file://.
  static String? sanitizeMediaUrl(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('javascript:') ||
        lower.startsWith('data:') ||
        lower.startsWith('file:') ||
        lower.startsWith('vbscript:')) {
      return null;
    }
    final normalized = ApiConstants.normalizeMediaUrl(trimmed);
    final uri = Uri.tryParse(normalized);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return null;
    }
    return normalized;
  }

  static String _authorKeyFor(StoryPost post) {
    final uid = post.userId?.trim();
    if (uid != null && uid.isNotEmpty) return 'uid:$uid';
    return 'name:${sanitizeDisplayName(post.authorName).toLowerCase()}';
  }

  static bool _isAllowedForViewer({
    required StoryPost post,
    required bool isFriend,
    required Set<String> blockedIds,
    required Set<String> mutedIds,
    required Set<String> hiddenStoryIds,
  }) {
    if (post.id.trim().isEmpty || hiddenStoryIds.contains(post.id)) {
      return false;
    }

    final uid = post.userId?.trim();
    if (uid != null && uid.isNotEmpty) {
      if (blockedIds.contains(uid) || mutedIds.contains(uid)) {
        return false;
      }
    }

    // Enforce privacy boundary: private accounts are only visible to friends.
    if (post.isAuthorPrivate && !isFriend) {
      return false;
    }

    // Must have at least one valid remote media URL.
    final hasValidMedia =
        post.imageUrls.any((url) => sanitizeMediaUrl(url) != null);
    if (!hasValidMedia) {
      return false;
    }

    return true;
  }

  /// Computes a dynamic engagement-velocity + time-decay score for a story.
  static double scoreStory(
    StoryPost post, {
    required bool isFriend,
    required String selectedCategory,
    required Set<String> viewedStoryIds,
    DateTime? now,
  }) {
    final currentTime = now ?? DateTime.now();
    final ageMinutes =
        math.max(0, currentTime.difference(post.createdAt).inMinutes);
    final ageHours = ageMinutes / 60.0;

    // Weighted engagement signals (streaks/fires & comments weigh more than passive likes).
    final engagement = (post.likesCount.clamp(0, 100000) * 1.0) +
        (post.fireCount.clamp(0, 100000) * 2.0) +
        (post.comments.length.clamp(0, 10000) * 3.0);

    // Gravity time-decay keeps fresh posts competitive while letting high-velocity posts rise.
    final decay = math.pow(ageHours + 2.0, 1.5);
    final baseVelocity = (engagement + 1.0) / decay;

    final categoryLower = selectedCategory.trim().toLowerCase();
    double affinityMultiplier = 1.0;
    if (isFriend && categoryLower != 'trending') {
      affinityMultiplier *= 1.5;
    }
    if ((post.challengeId != null && post.challengeId!.trim().isNotEmpty) ||
        (post.challengeTitle != null &&
            post.challengeTitle!.trim().isNotEmpty)) {
      affinityMultiplier *= (categoryLower == 'challenge' ? 1.8 : 1.25);
    }

    final isViewed = viewedStoryIds.contains(post.id);
    final unseenMultiplier = isViewed ? 0.35 : 2.0;

    return baseVelocity * affinityMultiplier * unseenMultiplier;
  }

  /// Merges, filters, scores, and groups stories into ranked creator rings.
  static List<TrendingAuthorGroup> rank({
    required List<StoryPost> friendsStories,
    required List<StoryPost> discoverStories,
    List<StoryPost> challengeStories = const [],
    String selectedCategory = 'For you',
    Set<String> viewedStoryIds = const {},
    Set<String> blockedIds = const {},
    Set<String> mutedIds = const {},
    Set<String> hiddenStoryIds = const {},
    Set<String> friendIds = const {},
    DateTime? now,
  }) {
    final currentTime = now ?? DateTime.now();
    final categoryLower = selectedCategory.trim().toLowerCase();

    // Track friend author keys from both explicit friendIds and friendsStories.
    final friendAuthorKeys = <String>{
      for (final id in friendIds)
        if (id.trim().isNotEmpty) 'uid:${id.trim()}',
      for (final post in friendsStories) _authorKeyFor(post),
    };

    // Deduplicate stories by ID, preserving order.
    final dedupedById = <String, StoryPost>{};
    final sourceLists = switch (categoryLower) {
      'trending' => [discoverStories, challengeStories, friendsStories],
      'challenge' => [challengeStories, discoverStories, friendsStories],
      _ => [friendsStories, discoverStories, challengeStories],
    };

    for (final list in sourceLists) {
      for (final post in list) {
        dedupedById.putIfAbsent(post.id, () => post);
      }
    }

    // Filter by privacy/moderation & active category.
    final eligible = <StoryPost>[];
    for (final post in dedupedById.values) {
      final authorKey = _authorKeyFor(post);
      final isFriend = friendAuthorKeys.contains(authorKey);

      if (!_isAllowedForViewer(
        post: post,
        isFriend: isFriend,
        blockedIds: blockedIds,
        mutedIds: mutedIds,
        hiddenStoryIds: hiddenStoryIds,
      )) {
        continue;
      }

      if (categoryLower == 'challenge') {
        final hasChallenge = (post.challengeId?.trim().isNotEmpty ?? false) ||
            (post.challengeTitle?.trim().isNotEmpty ?? false);
        if (!hasChallenge) continue;
      }

      eligible.add(post);
    }

    // Group by author so each creator occupies at most one ring in the strip.
    final groupedPosts = <String, List<StoryPost>>{};
    for (final post in eligible) {
      final key = _authorKeyFor(post);
      groupedPosts.putIfAbsent(key, () => []).add(post);
    }

    final groups = <TrendingAuthorGroup>[];
    for (final entry in groupedPosts.entries) {
      final authorKey = entry.key;
      final isFriend = friendAuthorKeys.contains(authorKey);
      final posts = entry.value;

      final scoredPosts = posts
          .map((p) => (
                post: p,
                score: scoreStory(
                  p,
                  isFriend: isFriend,
                  selectedCategory: selectedCategory,
                  viewedStoryIds: viewedStoryIds,
                  now: currentTime,
                ),
              ))
          .toList()
        ..sort((a, b) => b.score.compareTo(a.score));

      final cappedStories = scoredPosts
          .take(maxStoriesPerAuthor)
          .map((e) => e.post)
          .toList(growable: false);

      final hasUnseen =
          cappedStories.any((p) => !viewedStoryIds.contains(p.id));
      final topScore = scoredPosts.first.score;

      final firstPost = cappedStories.first;
      final avatarUrl = sanitizeMediaUrl(firstPost.authorAvatar) ??
          sanitizeMediaUrl(firstPost.imageUrls.firstOrNull);

      groups.add(
        TrendingAuthorGroup(
          authorKey: authorKey,
          displayName: sanitizeDisplayName(firstPost.authorName),
          avatarUrl: avatarUrl,
          stories: cappedStories,
          score: topScore,
          hasUnseen: hasUnseen,
          isFriend: isFriend,
        ),
      );
    }

    groups.sort((a, b) {
      if (a.hasUnseen != b.hasUnseen) {
        return a.hasUnseen ? -1 : 1;
      }
      return b.score.compareTo(a.score);
    });

    if (groups.length > maxDisplayAuthors) {
      return groups.sublist(0, maxDisplayAuthors);
    }
    return groups;
  }
}
