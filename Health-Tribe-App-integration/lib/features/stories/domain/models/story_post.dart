import 'package:health_tribe_app/core/constants/api_endpoints.dart';

String? _normalizeStoryMediaUrl(dynamic raw) {
  final value = raw?.toString().trim();
  if (value == null || value.isEmpty) return null;
  if (_isLocalDeviceFilePath(value)) return value;
  return ApiConstants.normalizeMediaUrl(value);
}

bool _isLocalDeviceFilePath(String value) {
  return value.startsWith('file://') ||
      value.startsWith('/data/') ||
      value.startsWith('/var/') ||
      value.startsWith('/private/var/') ||
      value.startsWith('/storage/emulated/') ||
      value.startsWith('/Users/');
}

class StoryComment {
  final String id;
  final String? userId;
  final String authorName;
  final String? authorAvatar;
  final String text;
  final DateTime createdAt;
  final int likesCount;
  final bool isLiked;

  StoryComment({
    required this.id,
    this.userId,
    required this.authorName,
    this.authorAvatar,
    required this.text,
    required this.createdAt,
    this.likesCount = 0,
    this.isLiked = false,
  });

  StoryComment copyWith({
    String? id,
    String? userId,
    String? authorName,
    String? authorAvatar,
    String? text,
    DateTime? createdAt,
    int? likesCount,
    bool? isLiked,
  }) {
    return StoryComment(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      authorName: authorName ?? this.authorName,
      authorAvatar: authorAvatar ?? this.authorAvatar,
      text: text ?? this.text,
      createdAt: createdAt ?? this.createdAt,
      likesCount: likesCount ?? this.likesCount,
      isLiked: isLiked ?? this.isLiked,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'userId': userId,
      'authorName': authorName,
      'authorAvatar': authorAvatar,
      'text': text,
      'createdAt': createdAt.toIso8601String(),
      'likesCount': likesCount,
      'isLiked': isLiked,
    };
  }

  factory StoryComment.fromJson(Map<String, dynamic> map) {
    return StoryComment(
      id: map['id'] ?? '',
      userId: map['userId']?.toString() ?? map['user_id']?.toString() ?? map['authorId']?.toString() ?? map['author_id']?.toString(),
      authorName: map['authorName'] ?? map['author_name'] ?? 'Tribe Member',
      authorAvatar: _normalizeStoryMediaUrl(map['authorAvatar'] ?? map['author_avatar']),
      text: map['text'] ?? '',
      createdAt: DateTime.tryParse(map['createdAt'] ?? map['created_at'] ?? '') ?? DateTime.now(),
      likesCount: map['likesCount'] ?? map['likes_count'] ?? 0,
      isLiked: map['isLiked'] ?? map['is_liked'] ?? false,
    );
  }

  String get timeAgo {
    final diff = DateTime.now().difference(createdAt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}

class StoryPost {
  final String id;
  final String? userId;
  final String authorName;
  final String? authorAvatar;
  final List<String> imageUrls; // List of images (up to 5)
  final String caption;
  final DateTime createdAt;
  final DateTime? expiresAt;
  final int likesCount;
  final bool isLiked;
  final List<StoryComment> comments;
  final String audience; // 'friends' or 'discover'
  final String? location;
  final int fireCount; // Streaks flame counter
  final bool isFired;  // Interactive flame trigger
  final bool isCommentsDisabled; // Whether comments are turned off by owner
  final bool isLikesHidden; // Whether like counts are hidden from viewers
  final bool isAuthorPrivate; // Whether story owner's account is private
  final String? challengeTitle; // Tagged/ongoing challenge name (e.g. 7 Days Running)
  final String? challengeId; // Tagged challenge identifier
  final int? commentsCount;

  StoryPost({
    required this.id,
    this.userId,
    required this.authorName,
    this.authorAvatar,
    required this.imageUrls,
    required this.caption,
    required this.createdAt,
    this.expiresAt,
    this.likesCount = 0,
    this.isLiked = false,
    this.comments = const [],
    required this.audience,
    this.location,
    this.fireCount = 0,
    this.isFired = false,
    this.isCommentsDisabled = false,
    this.isLikesHidden = false,
    this.isAuthorPrivate = false,
    this.challengeTitle,
    this.challengeId,
    this.commentsCount,
  });

  // Stories are permanent and do not auto-expire; only deleted by the user.
  bool get isExpired => false;

  StoryPost copyWith({
    String? id,
    String? userId,
    String? authorName,
    String? authorAvatar,
    List<String>? imageUrls,
    String? caption,
    DateTime? createdAt,
    DateTime? expiresAt,
    int? likesCount,
    bool? isLiked,
    List<StoryComment>? comments,
    String? audience,
    String? location,
    int? fireCount,
    bool? isFired,
    bool? isCommentsDisabled,
    bool? isLikesHidden,
    bool? isAuthorPrivate,
    String? challengeTitle,
    String? challengeId,
    int? commentsCount,
  }) {
    return StoryPost(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      authorName: authorName ?? this.authorName,
      authorAvatar: authorAvatar ?? this.authorAvatar,
      imageUrls: imageUrls ?? this.imageUrls,
      caption: caption ?? this.caption,
      createdAt: createdAt ?? this.createdAt,
      expiresAt: expiresAt ?? this.expiresAt,
      likesCount: likesCount ?? this.likesCount,
      isLiked: isLiked ?? this.isLiked,
      comments: comments ?? this.comments,
      audience: audience ?? this.audience,
      location: location ?? this.location,
      fireCount: fireCount ?? this.fireCount,
      isFired: isFired ?? this.isFired,
      isCommentsDisabled: isCommentsDisabled ?? this.isCommentsDisabled,
      isLikesHidden: isLikesHidden ?? this.isLikesHidden,
      isAuthorPrivate: isAuthorPrivate ?? this.isAuthorPrivate,
      challengeTitle: challengeTitle ?? this.challengeTitle,
      challengeId: challengeId ?? this.challengeId,
      commentsCount: commentsCount ?? this.commentsCount,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'userId': userId,
      'authorName': authorName,
      'authorAvatar': authorAvatar,
      'imageUrls': imageUrls,
      'caption': caption,
      'createdAt': createdAt.toIso8601String(),
      'expiresAt': expiresAt?.toIso8601String(),
      'likesCount': likesCount,
      'isLiked': isLiked,
      'comments': comments.map((x) => x.toJson()).toList(),
      'audience': audience,
      'location': location,
      'fireCount': fireCount,
      'isFired': isFired,
      'commentsDisabled': isCommentsDisabled,
      'isLikesHidden': isLikesHidden,
      'isAuthorPrivate': isAuthorPrivate,
      'challengeTitle': challengeTitle,
      'challengeId': challengeId,
      if (commentsCount != null) 'commentsCount': commentsCount,
    };
  }

  factory StoryPost.fromJson(Map<String, dynamic> map) {
    // Handle list parsing safely with single imageUrl fallback
    List<String> parsedUrls = [];
    if (map['imageUrls'] != null) {
      parsedUrls = (map['imageUrls'] as List<dynamic>)
          .map(_normalizeStoryMediaUrl)
          .whereType<String>()
          .toList();
    } else if (map['image_urls'] != null) {
      parsedUrls = (map['image_urls'] as List<dynamic>)
          .map(_normalizeStoryMediaUrl)
          .whereType<String>()
          .toList();
    } else if (map['imageUrl'] != null) {
      final normalized = _normalizeStoryMediaUrl(map['imageUrl']);
      if (normalized != null) parsedUrls = [normalized];
    } else if (map['image_url'] != null) {
      final normalized = _normalizeStoryMediaUrl(map['image_url']);
      if (normalized != null) parsedUrls = [normalized];
    }

    final createdDate = DateTime.tryParse(map['createdAt'] ?? map['created_at'] ?? '') ?? DateTime.now();
    DateTime? expiryDate;
    if (map['expiresAt'] != null || map['expires_at'] != null) {
      expiryDate = DateTime.tryParse(map['expiresAt'] ?? map['expires_at'] ?? '');
    }

    final rawLikes = map['likesCount'] ?? map['likes_count'];
    final rawCommentsCount = map['commentsCount'] ?? map['comments_count'];

    return StoryPost(
      id: (map['id'] ?? '').toString(),
      userId: map['userId']?.toString() ??
          map['user_id']?.toString() ??
          map['authorId']?.toString() ??
          map['author_id']?.toString(),
      authorName: (map['authorName'] ?? map['author_name'] ?? 'Tribe Member').toString(),
      authorAvatar: _normalizeStoryMediaUrl(
        map['authorAvatar'] ?? map['author_avatar'] ?? map['author_avatar_url'],
      ),
      imageUrls: parsedUrls,
      caption: (map['caption'] ?? '').toString(),
      createdAt: createdDate,
      expiresAt: expiryDate,
      likesCount: rawLikes is num ? rawLikes.toInt() : int.tryParse('${rawLikes ?? ''}') ?? 0,
      isLiked: map['isLiked'] ?? map['is_liked'] ?? false,
      comments: (map['comments'] as List<dynamic>?)
              ?.map((x) => StoryComment.fromJson(Map<String, dynamic>.from(x)))
              .toList() ??
          [],
      audience: (map['audience'] ?? 'discover').toString(),
      location: map['location']?.toString(),
      fireCount: (map['fireCount'] ?? map['fire_count'] ?? 0) is num
          ? ((map['fireCount'] ?? map['fire_count'] ?? 0) as num).toInt()
          : 0,
      isFired: map['isFired'] ?? map['is_fired'] ?? false,
      isCommentsDisabled: map['commentsDisabled'] == true ||
          map['comments_disabled'] == true ||
          map['isCommentsDisabled'] == true,
      isLikesHidden: map['isLikesHidden'] == true ||
          map['hide_likes'] == true ||
          map['is_likes_hidden'] == true,
      isAuthorPrivate: map['isAuthorPrivate'] == true ||
          map['is_author_private'] == true ||
          map['author_is_private'] == true,
      challengeTitle: map['challengeTitle']?.toString() ?? map['challenge_title']?.toString(),
      challengeId: map['challengeId']?.toString() ?? map['challenge_id']?.toString(),
      commentsCount: rawCommentsCount is num
          ? rawCommentsCount.toInt()
          : int.tryParse('${rawCommentsCount ?? ''}'),
    );
  }


  String get imageUrl => imageUrls.isNotEmpty ? imageUrls.first : '';

  List<String> get mediaUrls => imageUrls;

  static bool isVideoUrl(String url) {
    final lower = url.toLowerCase();
    return lower.contains('.mp4') ||
        lower.contains('.mov') ||
        lower.contains('.avi') ||
        lower.contains('.mkv') ||
        lower.contains('.webm') ||
        lower.contains('.3gp') ||
        lower.contains('.m3u8');
  }

  String get timeAgo {
    final diff = DateTime.now().difference(createdAt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}
