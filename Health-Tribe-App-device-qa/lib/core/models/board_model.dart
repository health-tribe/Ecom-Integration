import 'package:health_tribe_app/core/constants/api_endpoints.dart';

String? _normalizeBoardMediaUrl(dynamic raw) {
  final value = raw?.toString().trim();
  if (value == null || value.isEmpty) return null;
  if (value.startsWith('file://') ||
      value.startsWith('/data/') ||
      value.startsWith('/var/') ||
      value.startsWith('/private/var/') ||
      value.startsWith('/storage/emulated/') ||
      value.startsWith('/Users/')) {
    return value;
  }
  return ApiConstants.normalizeMediaUrl(value);
}

class BoardProfile {
  final String userId;
  final String name;
  final int year;
  final int progress;
  final String achievementBadge;
  final String? avatarUrl;

  const BoardProfile({
    required this.userId,
    required this.name,
    required this.year,
    required this.progress,
    required this.achievementBadge,
    this.avatarUrl,
  });

  factory BoardProfile.fromJson(Map<String, dynamic>? json) {
    final map = json ?? const <String, dynamic>{};
    return BoardProfile(
      userId: map['user_id']?.toString() ?? map['userId']?.toString() ?? '',
      name:
          map['profile_name']?.toString() ??
          map['name']?.toString() ??
          'My Board',
      year: _parseFlexibleInt(map['user_year'] ?? map['year']) ?? 1,
      progress:
          _parseFlexibleInt(map['progress_tracker'] ?? map['progress']) ?? 70,
      achievementBadge:
          map['achievement_badge']?.toString() ??
          map['achievementBadge']?.toString() ??
          'runner',
      avatarUrl: _normalizeBoardMediaUrl(
        map['avatar_url'] ??
            map['profile_avatar_url'] ??
            map['avatarUrl'],
      ),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'user_id': userId,
      'profile_name': name,
      'user_year': year,
      'progress_tracker': progress,
      'achievement_badge': achievementBadge,
      'avatar_url': avatarUrl,
    };
  }
}

class BoardConfig {
  final String userId;
  final String theme;
  final String? headerBgImageUrl;
  final String cardShape;
  final String profileShape;
  final String nameFont;
  final String floatingEffect;
  final String nameEffect;
  final String? effectColor;
  final String interactiveFx;
  final String activeBadge;
  final String? backgroundImageUrl;

  const BoardConfig({
    required this.userId,
    required this.theme,
    this.headerBgImageUrl,
    required this.cardShape,
    required this.profileShape,
    required this.nameFont,
    required this.floatingEffect,
    required this.nameEffect,
    this.effectColor,
    required this.interactiveFx,
    required this.activeBadge,
    this.backgroundImageUrl,
  });

  factory BoardConfig.fromJson(Map<String, dynamic>? json) {
    final map = json ?? const <String, dynamic>{};
    final headerImageUrl = _normalizeBoardMediaUrl(
      map['header_bg_image_url'] ??
          map['background_image_url'] ??
          map['background_url'] ??
          map['backgroundImageUrl'],
    );
    return BoardConfig(
      userId: map['user_id']?.toString() ?? map['userId']?.toString() ?? '',
      theme: map['theme']?.toString() ?? 'blue',
      headerBgImageUrl: headerImageUrl,
      cardShape:
          map['card_shape']?.toString() ?? map['shape']?.toString() ?? 'waves',
      profileShape:
          map['profile_shape']?.toString() ??
          map['avatar_shape']?.toString() ??
          'circle',
      nameFont:
          map['name_font']?.toString() ?? map['font']?.toString() ?? 'sans',
      floatingEffect:
          map['floating_effect']?.toString() ??
          map['effect']?.toString() ??
          'none',
      nameEffect:
          map['name_effect']?.toString() ??
          map['font_effect']?.toString() ??
          'none',
      effectColor: map['effect_color']?.toString(),
      interactiveFx:
          map['interactive_fx']?.toString() ??
          map['interactiveFx']?.toString() ??
          'none',
      activeBadge:
          map['active_badge']?.toString() ??
          map['activeBadge']?.toString() ??
          'none',
      backgroundImageUrl: headerImageUrl,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'user_id': userId,
      'theme': theme,
      'header_bg_image_url': headerBgImageUrl,
      'background_image_url': backgroundImageUrl,
      'card_shape': cardShape,
      'profile_shape': profileShape,
      'name_font': nameFont,
      'floating_effect': floatingEffect,
      'name_effect': nameEffect,
      'effect_color': effectColor,
      'interactive_fx': interactiveFx,
      'active_badge': activeBadge,
    };
  }
}

class BoardPost {
  final String id;
  final String userId;
  final String imageUrl;
  final String title;
  final String caption;
  final int order;
  final int likesCount;
  final int commentsCount;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const BoardPost({
    required this.id,
    required this.userId,
    required this.imageUrl,
    required this.title,
    required this.caption,
    required this.order,
    required this.likesCount,
    required this.commentsCount,
    this.createdAt,
    this.updatedAt,
  });

  factory BoardPost.fromJson(Map<String, dynamic> json) {
    return BoardPost(
      id: json['id']?.toString() ?? json['post_id']?.toString() ?? '',
      userId: json['user_id']?.toString() ?? json['userId']?.toString() ?? '',
      imageUrl: _normalizeBoardMediaUrl(
            json['image_url'] ??
                json['public_url'] ??
                json['url'],
          ) ??
          '',
      title: json['title']?.toString() ?? 'Memory',
      caption: json['caption']?.toString() ?? '',
      order:
          _parseFlexibleInt(
            json['display_order'] ?? json['order'] ?? json['position'],
          ) ??
          0,
      likesCount:
          _parseFlexibleInt(json['likes_count'] ?? json['likesCount']) ?? 0,
      commentsCount:
          _parseFlexibleInt(json['comments_count'] ?? json['commentsCount']) ??
          0,
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? ''),
      updatedAt: DateTime.tryParse(json['updated_at']?.toString() ?? ''),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'user_id': userId,
      'image_url': imageUrl,
      'title': title,
      'caption': caption,
      'display_order': order,
      'likes_count': likesCount,
      'comments_count': commentsCount,
      'created_at': createdAt?.toIso8601String(),
      'updated_at': updatedAt?.toIso8601String(),
    };
  }
}

class BoardUploadUrl {
  final String signedUrl;
  final String path;
  final String publicUrl;
  final String token;

  const BoardUploadUrl({
    required this.signedUrl,
    required this.path,
    required this.publicUrl,
    required this.token,
  });

  factory BoardUploadUrl.fromJson(Map<String, dynamic>? json) {
    final map = json ?? const <String, dynamic>{};
    return BoardUploadUrl(
      signedUrl: map['signed_url']?.toString() ?? '',
      path: map['path']?.toString() ?? '',
      publicUrl: map['public_url']?.toString() ?? '',
      token: map['token']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'signed_url': signedUrl,
      'path': path,
      'public_url': publicUrl,
      'token': token,
    };
  }
}

class BoardData {
  final BoardProfile profile;
  final BoardConfig config;
  final List<BoardPost> posts;

  const BoardData({
    required this.profile,
    required this.config,
    required this.posts,
  });

  factory BoardData.fromJson(Map<String, dynamic> json) {
    final source = _extractBoardRoot(json);
    final rawPosts = (source['posts'] ?? source['board_posts']) is List
        ? (source['posts'] ?? source['board_posts']) as List
        : const [];
    final posts =
        rawPosts
            .whereType<Map>()
            .map((item) => BoardPost.fromJson(Map<String, dynamic>.from(item)))
            .toList()
          ..sort((a, b) {
            final orderCompare = a.order.compareTo(b.order);
            if (orderCompare != 0) return orderCompare;

            final aTime = a.createdAt;
            final bTime = b.createdAt;
            if (aTime == null && bTime == null) return 0;
            if (aTime == null) return 1;
            if (bTime == null) return -1;
            return bTime.compareTo(aTime);
          });

    return BoardData(
      profile: BoardProfile.fromJson(
        _asMap(source['profile'] ?? source['board_profile']),
      ),
      config: BoardConfig.fromJson(
        _asMap(source['config'] ?? source['board_config']),
      ),
      posts: posts,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'profile': profile.toJson(),
      'config': config.toJson(),
      'posts': posts.map((post) => post.toJson()).toList(),
    };
  }
}

Map<String, dynamic> _extractBoardRoot(Map<String, dynamic> json) {
  final board = _asMap(json['board'] ?? json['board_data']);
  return board ?? json;
}

Map<String, dynamic>? _asMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

int? _parseInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}

int? _parseFlexibleInt(dynamic value) {
  final parsed = _parseInt(value);
  if (parsed != null) return parsed;

  final raw = value?.toString().trim() ?? '';
  if (raw.isEmpty) return null;

  final match = RegExp(r'-?\d+').firstMatch(raw);
  if (match == null) return null;
  return int.tryParse(match.group(0)!);
}
