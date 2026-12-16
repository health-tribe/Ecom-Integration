import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/discover/domain/trending_highlight_ranker.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';

/// Supported Dynamic Discovery filter content types returned by the backend.
enum DiscoveryContentType {
  profile,
  story,
  challenge,
  product,
  unknown;

  static DiscoveryContentType fromApi(dynamic raw) {
    switch (raw?.toString().trim().toUpperCase()) {
      case 'PROFILE':
        return DiscoveryContentType.profile;
      case 'STORY':
        return DiscoveryContentType.story;
      case 'CHALLENGE':
        return DiscoveryContentType.challenge;
      case 'PRODUCT':
      case 'PRODUCTS':
        return DiscoveryContentType.product;
      default:
        return DiscoveryContentType.unknown;
    }
  }
}

/// Active Dynamic Discovery tab definition from `GET /api/discovery/filters`.
class DiscoveryFilter {
  final String id;
  final String name;
  final String? description;
  final DiscoveryContentType contentType;
  final int displayOrder;

  const DiscoveryFilter({
    required this.id,
    required this.name,
    this.description,
    required this.contentType,
    required this.displayOrder,
  });

  factory DiscoveryFilter.fromJson(Map<String, dynamic> json) {
    final rawOrder = json['display_order'];
    return DiscoveryFilter(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      description: json['description']?.toString(),
      contentType: DiscoveryContentType.fromApi(json['content_type']),
      displayOrder: rawOrder is num ? rawOrder.toInt() : int.tryParse('${rawOrder ?? ''}') ?? 0,
    );
  }
}

/// Profile discovery item returned when `content_type == "PROFILE"`.
class DiscoveryProfileItem {
  final String id;
  final String fullName;
  final String? avatarUrl;
  final bool hasActiveStory;
  final String? latestStoryId;

  const DiscoveryProfileItem({
    required this.id,
    required this.fullName,
    this.avatarUrl,
    required this.hasActiveStory,
    this.latestStoryId,
  });

  factory DiscoveryProfileItem.fromJson(Map<String, dynamic> json) {
    final name = TrendingHighlightRanker.sanitizeDisplayName(
      json['full_name']?.toString(),
    );
    return DiscoveryProfileItem(
      id: (json['id'] ?? '').toString(),
      fullName: name.isNotEmpty ? name : 'Tribe Member',
      avatarUrl: TrendingHighlightRanker.sanitizeMediaUrl(
        json['avatar_url']?.toString(),
      ),
      hasActiveStory: json['has_active_story'] == true,
      latestStoryId: json['latest_story_id']?.toString(),
    );
  }

  DiscoveryProfileItem copyWith({
    String? id,
    String? fullName,
    String? avatarUrl,
    bool? hasActiveStory,
    String? latestStoryId,
  }) {
    return DiscoveryProfileItem(
      id: id ?? this.id,
      fullName: fullName ?? this.fullName,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      hasActiveStory: hasActiveStory ?? this.hasActiveStory,
      latestStoryId: latestStoryId ?? this.latestStoryId,
    );
  }
}

/// Paginated tab payload returned by `GET /api/discovery/filters/{filter_id}/content`.
class DiscoveryContentPage {
  final String filterId;
  final String filterName;
  final DiscoveryContentType contentType;
  final List<DiscoveryProfileItem> profiles;
  final List<StoryPost> stories;
  final List<DiscoverChallenge> challenges;
  final int page;
  final int limit;
  final bool hasMore;

  const DiscoveryContentPage({
    required this.filterId,
    required this.filterName,
    required this.contentType,
    this.profiles = const [],
    this.stories = const [],
    this.challenges = const [],
    required this.page,
    required this.limit,
    required this.hasMore,
  });

  factory DiscoveryContentPage.fromJson(Map<String, dynamic> json) {
    final contentType = DiscoveryContentType.fromApi(json['content_type']);
    final rawItems = (json['items'] as List<dynamic>?) ?? const [];
    final itemMaps = rawItems
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList(growable: false);

    List<DiscoveryProfileItem> profiles = const [];
    List<StoryPost> stories = const [];
    List<DiscoverChallenge> challenges = const [];

    switch (contentType) {
      case DiscoveryContentType.profile:
        profiles = itemMaps
            .map(DiscoveryProfileItem.fromJson)
            .where((p) => p.id.isNotEmpty)
            .toList(growable: false);
        break;
      case DiscoveryContentType.story:
        stories = itemMaps
            .map(StoryPost.fromJson)
            .where((s) => s.id.isNotEmpty)
            .toList(growable: false);
        break;
      case DiscoveryContentType.challenge:
        challenges = itemMaps
            .map(DiscoverChallenge.fromJson)
            .where((c) => c.id.isNotEmpty)
            .toList(growable: false);
        break;
      case DiscoveryContentType.product:
      case DiscoveryContentType.unknown:
        break;
    }

    final rawPage = json['page'];
    final rawLimit = json['limit'];

    return DiscoveryContentPage(
      filterId: (json['filter_id'] ?? '').toString(),
      filterName: (json['filter_name'] ?? '').toString(),
      contentType: contentType,
      profiles: profiles,
      stories: stories,
      challenges: challenges,
      page: rawPage is num ? rawPage.toInt() : int.tryParse('${rawPage ?? ''}') ?? 1,
      limit: rawLimit is num ? rawLimit.toInt() : int.tryParse('${rawLimit ?? ''}') ?? 20,
      hasMore: json['has_more'] == true,
    );
  }
}

/// Response from `GET /api/discovery/profiles/{user_id}/stories/latest`.
class LatestAccessibleStoryResult {
  final String profileId;
  final bool hasStory;
  final StoryPost? story;

  const LatestAccessibleStoryResult({
    required this.profileId,
    required this.hasStory,
    this.story,
  });

  factory LatestAccessibleStoryResult.fromJson(Map<String, dynamic> json) {
    final rawStory = json['story'];
    return LatestAccessibleStoryResult(
      profileId: (json['profile_id'] ?? '').toString(),
      hasStory: json['has_story'] == true,
      story: rawStory is Map
          ? StoryPost.fromJson(Map<String, dynamic>.from(rawStory))
          : null,
    );
  }
}

/// Standardized error thrown by Dynamic Discovery endpoints.
class DiscoveryException implements Exception {
  final int? statusCode;
  final String code;
  final String message;

  const DiscoveryException({
    this.statusCode,
    required this.code,
    required this.message,
  });

  bool get isUnauthorized => statusCode == 401 || code == 'AUTH_INVALID_CREDENTIALS';
  bool get isAccountRestricted =>
      code == 'ACCOUNT_DELETION_PENDING' || code == 'ACCOUNT_ACCESS_RESTRICTED';
  bool get isFilterNotFound =>
      statusCode == 404 && code == 'DISCOVERY_FILTER_NOT_FOUND';
  bool get isProfileForbidden =>
      statusCode == 403 && code == 'DISCOVERY_PROFILE_FORBIDDEN';
  bool get isNotFound => statusCode == 404;

  @override
  String toString() => 'DiscoveryException($statusCode, $code: $message)';
}
