import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_overview.dart';

enum LocalChallengePromotion { meal, running }

class DiscoverChallenge {
  final LocalChallengePromotion? localPromotion;
  final String? configVersionId;
  final String? experienceHint;
  final int? durationDays;
  final String id;
  final String title;
  final String description;
  final String category; // 'Challenge', 'For you', 'Trending', 'Nutrition', 'Wellness'
  final List<String> tags;
  final int participantCount;
  final String? joinedCount;
  final List<String> joinedAvatars;
  final String? assetPath;
  final String? imageUrl;
  final bool isSvg;
  final double bottomImageHeight;
  final int points;
  final String? rewardPrefix;
  final String? rewardSuffix;
  final String? cardBgColor;
  final String? cardBgColorDark;
  final String? badgeBgColor;
  final String? badgeTextColor;
  final String? rewardTextColor;
  final String? cardImageBgColor;
  final String? cardBorderColor;
  final String? titleTextColor;
  final String? subtitleTextColor;
  final String? metaTextColor;
  final String? goalPrefix;
  final String? goalValue;
  final String? goalUnit;
  final String? goalSuffix;
  final String? goalTextColor;
  final String duration;
  final bool isJoined;
  final double progress; // 0.0 to 1.0
  final String? progressPromptText;
  final String? instructions;
  final String? completionMode;
  final bool? isRewardEnabled;
  final List<String> activitySourceTypes;
  final OfficialChallengeOverview? overview;

  const DiscoverChallenge({
    this.localPromotion,
    this.configVersionId,
    this.experienceHint,
    this.durationDays,
    required this.id,
    required this.title,
    required this.description,
    required this.category,
    this.tags = const [],
    this.participantCount = 1000,
    this.joinedCount,
    this.joinedAvatars = const [],
    this.assetPath,
    this.imageUrl,
    this.isSvg = false,
    this.bottomImageHeight = 100.0,
    this.points = 0,
    this.rewardPrefix,
    this.rewardSuffix,
    this.cardBgColor,
    this.cardBgColorDark,
    this.badgeBgColor,
    this.badgeTextColor,
    this.rewardTextColor,
    this.cardImageBgColor,
    this.cardBorderColor,
    this.titleTextColor,
    this.subtitleTextColor,
    this.metaTextColor,
    this.goalPrefix,
    this.goalValue,
    this.goalUnit,
    this.goalSuffix,
    this.goalTextColor,
    this.duration = '',
    this.isJoined = false,
    this.progress = 0.0,
    this.progressPromptText,
    this.instructions,
    this.completionMode,
    this.isRewardEnabled,
    this.activitySourceTypes = const [],
    this.overview,
  });

  /// Factory constructor to parse official challenges from backend API
  /// (e.g. GET /api/challenges-v2/official/available)
  factory DiscoverChallenge.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? json['_id'] ?? json['challenge_id'] ?? '').toString();
    final title = (json['title'] ?? json['name'] ?? '').toString();
    final description = (json['description'] ?? json['desc'] ?? json['summary'] ?? '').toString();
    final category = (json['category'] ?? json['type'] ?? 'Challenge').toString();

    List<String> tags = [];
    if (json['tags'] is List) {
      tags = (json['tags'] as List).map((e) => e.toString()).toList();
    } else if (json['tags'] is String && (json['tags'] as String).isNotEmpty) {
      tags = (json['tags'] as String).split(',').map((e) => e.trim()).toList();
    }

    final participantCount = int.tryParse(
          (json['participant_count'] ??
                  json['participants_count'] ??
                  json['participants'] ??
                  json['joined_count'] ??
                  0)
              .toString(),
        ) ??
        0;

    final points = int.tryParse(
          (json['points'] ??
                  json['reward_points'] ??
                  json['points_reward'] ??
                  0)
              .toString(),
        ) ??
        0;

    String duration = '';
    if (json['duration'] != null && json['duration'].toString().isNotEmpty) {
      duration = json['duration'].toString();
    } else if (json['duration_days'] != null) {
      final days = int.tryParse(json['duration_days'].toString());
      duration = days != null ? _formatDurationDays(days) : '${json['duration_days']} Days';
    } else if (json['total_days'] != null) {
      final days = int.tryParse(json['total_days'].toString());
      duration = days != null ? _formatDurationDays(days) : '${json['total_days']} Days';
    }

    // Extract & normalize image URL from possible backend keys
    String? rawImageUrl = json['card_image_url'] ??
        json['image_url'] ??
        json['banner_url'] ??
        json['cover_url'] ??
        json['media_url'] ??
        json['thumbnail_url'] ??
        json['icon_url'];
    if (rawImageUrl != null && rawImageUrl.trim().isEmpty) {
      rawImageUrl = null;
    }
    final normalizedImageUrl =
        rawImageUrl != null ? ApiConstants.normalizeMediaUrl(rawImageUrl) : null;

    final assetPath = json['asset_path']?.toString();

    final isSvg = (json['is_svg'] == true) ||
        (assetPath != null && assetPath.toLowerCase().endsWith('.svg')) ||
        isSvgUrl(normalizedImageUrl);

    final isJoined = json['is_joined'] == true ||
        json['joined'] == true ||
        json['enrolled'] == true;
    final progress =
        double.tryParse((json['progress'] ?? 0.0).toString()) ?? 0.0;

    return DiscoverChallenge(
      configVersionId: _optionalTrimmedString(json['config_version_id']),
      experienceHint: _optionalTrimmedString(json['experience_hint']),
      durationDays: int.tryParse((json['duration_days'] ?? '').toString()),
      id: id,
      title: title,
      description: description,
      category: category,
      tags: tags,
      participantCount: participantCount,
      joinedCount: json['joined_count']?.toString(),
      joinedAvatars: (json['joined_avatars'] is List)
          ? (json['joined_avatars'] as List).map((e) => e.toString()).toList()
          : const [],
      imageUrl: normalizedImageUrl,
      assetPath: assetPath,
      isSvg: isSvg,
      bottomImageHeight: double.tryParse(
            (json['bottom_image_height'] ?? 100.0).toString(),
          ) ??
          100.0,
      points: points,
      rewardPrefix: _optionalTrimmedString(json['reward_prefix']),
      rewardSuffix: _optionalTrimmedString(json['reward_suffix']),
      cardBgColor: _optionalTrimmedString(json['card_bg_color']),
      cardBgColorDark: _optionalTrimmedString(json['card_bg_color_dark']),
      badgeBgColor: _optionalTrimmedString(json['badge_bg_color']),
      badgeTextColor: _optionalTrimmedString(json['badge_text_color']),
      rewardTextColor: _optionalTrimmedString(json['reward_text_color']),
      cardImageBgColor: _optionalTrimmedString(json['card_image_bg_color']),
      cardBorderColor: _optionalTrimmedString(json['card_border_color']),
      titleTextColor: _optionalTrimmedString(json['title_text_color']),
      subtitleTextColor: _optionalTrimmedString(json['subtitle_text_color']),
      metaTextColor: _optionalTrimmedString(json['meta_text_color']),
      goalPrefix: _optionalTrimmedString(json['goal_prefix']),
      goalValue: _optionalTrimmedString(json['goal_value']),
      goalUnit: _optionalTrimmedString(json['goal_unit']),
      goalSuffix: _optionalTrimmedString(json['goal_suffix']),
      goalTextColor: _optionalTrimmedString(json['goal_text_color']),
      duration: duration,
      isJoined: isJoined,
      progress: progress,
      progressPromptText: _optionalTrimmedString(json['progress_prompt_text']),
      instructions: _optionalTrimmedString(json['instructions']),
      completionMode: _optionalTrimmedString(json['completion_mode'])?.toUpperCase(),
      isRewardEnabled: json.containsKey('is_reward_enabled')
          ? json['is_reward_enabled'] == true
          : null,
      activitySourceTypes: (json['activity_source_types'] is List)
          ? (json['activity_source_types'] as List)
              .map((e) => e.toString().trim().toUpperCase())
              .where((e) => e.isNotEmpty)
              .toList()
          : const [],
    );
  }

  static String _formatDurationDays(int days) => days == 1 ? '1 Day' : '$days Days';

  static String? _optionalTrimmedString(dynamic value) {
    if (value == null) return null;
    final trimmed = value.toString().trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      if (configVersionId != null) 'config_version_id': configVersionId,
      if (experienceHint != null) 'experience_hint': experienceHint,
      if (durationDays != null) 'duration_days': durationDays,
      'title': title,
      'description': description,
      'category': category,
      'tags': tags,
      'participant_count': participantCount,
      if (joinedCount != null) 'joined_count': joinedCount,
      'joined_avatars': joinedAvatars,
      if (assetPath != null) 'asset_path': assetPath,
      if (imageUrl != null) 'image_url': imageUrl,
      'is_svg': isSvg,
      'bottom_image_height': bottomImageHeight,
      'points': points,
      if (rewardPrefix != null) 'reward_prefix': rewardPrefix,
      if (rewardSuffix != null) 'reward_suffix': rewardSuffix,
      if (cardBgColor != null) 'card_bg_color': cardBgColor,
      if (cardBgColorDark != null) 'card_bg_color_dark': cardBgColorDark,
      if (badgeBgColor != null) 'badge_bg_color': badgeBgColor,
      if (badgeTextColor != null) 'badge_text_color': badgeTextColor,
      if (rewardTextColor != null) 'reward_text_color': rewardTextColor,
      if (cardImageBgColor != null) 'card_image_bg_color': cardImageBgColor,
      if (cardBorderColor != null) 'card_border_color': cardBorderColor,
      if (titleTextColor != null) 'title_text_color': titleTextColor,
      if (subtitleTextColor != null) 'subtitle_text_color': subtitleTextColor,
      if (metaTextColor != null) 'meta_text_color': metaTextColor,
      if (goalPrefix != null) 'goal_prefix': goalPrefix,
      if (goalValue != null) 'goal_value': goalValue,
      if (goalUnit != null) 'goal_unit': goalUnit,
      if (goalSuffix != null) 'goal_suffix': goalSuffix,
      if (goalTextColor != null) 'goal_text_color': goalTextColor,
      'duration': duration,
      'is_joined': isJoined,
      'progress': progress,
      if (progressPromptText != null) 'progress_prompt_text': progressPromptText,
      if (instructions != null) 'instructions': instructions,
      if (completionMode != null) 'completion_mode': completionMode,
      if (isRewardEnabled != null) 'is_reward_enabled': isRewardEnabled,
      if (activitySourceTypes.isNotEmpty) 'activity_source_types': activitySourceTypes,
    };
  }

  bool get hasOfficialExperience =>
      configVersionId != null || experienceHint != null || activitySourceTypes.isNotEmpty;

  String get displayJoinedCount {
    if (joinedCount != null && joinedCount!.isNotEmpty && participantCount == 1000) {
      return joinedCount!;
    }
    if (participantCount >= 1000) {
      final k = (participantCount / 1000).toStringAsFixed(1);
      final cleanK = k.endsWith('.0') ? k.substring(0, k.length - 2) : k;
      return '${cleanK}K Joined';
    }
    return '$participantCount Joined';
  }

  static bool isSvgUrl(String? url) {
    if (url == null || url.isEmpty) return false;
    try {
      return Uri.parse(url).path.toLowerCase().endsWith('.svg');
    } catch (_) {
      return url.toLowerCase().contains('.svg');
    }
  }

  DiscoverChallenge applyOverview(OfficialChallengeOverview overview) {
    final resolvedImageUrl = overview.cardImageUrl ?? imageUrl;
    return copyWith(
      title: overview.title.isNotEmpty ? overview.title : title,
      description: overview.description.isNotEmpty ? overview.description : description,
      imageUrl: resolvedImageUrl,
      isSvg: overview.cardImageUrl != null
          ? (overview.isSvg || isSvgUrl(overview.cardImageUrl))
          : isSvg,
      duration: overview.durationDays > 0
          ? _formatDurationDays(overview.durationDays)
          : duration,
      participantCount: overview.joinedCount,
      joinedCount: overview.displayJoinedCount,
      progressPromptText: overview.progressPromptText ?? progressPromptText,
      instructions: overview.instructions ?? instructions,
      completionMode: overview.completionMode ?? completionMode,
      isRewardEnabled: overview.isRewardEnabled ?? isRewardEnabled,
      isJoined: overview.isJoined ?? isJoined,
      goalValue: overview.goalValue,
      goalUnit: overview.goalUnit,
      configVersionId: overview.configVersionId,
      experienceHint: overview.experienceHint,
      durationDays: overview.durationDays > 0 ? overview.durationDays : null,
      activitySourceTypes: overview.activitySourceTypes ?? activitySourceTypes,
      overview: overview,
    );
  }

  DiscoverChallenge copyWith({
    String? configVersionId,
    String? experienceHint,
    int? durationDays,
    String? id,
    String? title,
    String? description,
    String? category,
    List<String>? tags,
    int? participantCount,
    String? joinedCount,
    List<String>? joinedAvatars,
    String? assetPath,
    String? imageUrl,
    bool? isSvg,
    double? bottomImageHeight,
    int? points,
    String? rewardPrefix,
    String? rewardSuffix,
    String? cardBgColor,
    String? cardBgColorDark,
    String? badgeBgColor,
    String? badgeTextColor,
    String? rewardTextColor,
    String? cardImageBgColor,
    String? cardBorderColor,
    String? titleTextColor,
    String? subtitleTextColor,
    String? metaTextColor,
    String? goalPrefix,
    String? goalValue,
    String? goalUnit,
    String? goalSuffix,
    String? goalTextColor,
    String? duration,
    bool? isJoined,
    double? progress,
    String? progressPromptText,
    String? instructions,
    String? completionMode,
    bool? isRewardEnabled,
    List<String>? activitySourceTypes,
    OfficialChallengeOverview? overview,
  }) {
    return DiscoverChallenge(
      localPromotion: localPromotion,
      configVersionId: configVersionId ?? this.configVersionId,
      experienceHint: experienceHint ?? this.experienceHint,
      durationDays: durationDays ?? this.durationDays,
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      category: category ?? this.category,
      tags: tags ?? this.tags,
      participantCount: participantCount ?? this.participantCount,
      joinedCount: joinedCount ?? this.joinedCount,
      joinedAvatars: joinedAvatars ?? this.joinedAvatars,
      assetPath: assetPath ?? this.assetPath,
      imageUrl: imageUrl ?? this.imageUrl,
      isSvg: isSvg ?? this.isSvg,
      bottomImageHeight: bottomImageHeight ?? this.bottomImageHeight,
      points: points ?? this.points,
      rewardPrefix: rewardPrefix ?? this.rewardPrefix,
      rewardSuffix: rewardSuffix ?? this.rewardSuffix,
      cardBgColor: cardBgColor ?? this.cardBgColor,
      cardBgColorDark: cardBgColorDark ?? this.cardBgColorDark,
      badgeBgColor: badgeBgColor ?? this.badgeBgColor,
      badgeTextColor: badgeTextColor ?? this.badgeTextColor,
      rewardTextColor: rewardTextColor ?? this.rewardTextColor,
      cardImageBgColor: cardImageBgColor ?? this.cardImageBgColor,
      cardBorderColor: cardBorderColor ?? this.cardBorderColor,
      titleTextColor: titleTextColor ?? this.titleTextColor,
      subtitleTextColor: subtitleTextColor ?? this.subtitleTextColor,
      metaTextColor: metaTextColor ?? this.metaTextColor,
      goalPrefix: goalPrefix ?? this.goalPrefix,
      goalValue: goalValue ?? this.goalValue,
      goalUnit: goalUnit ?? this.goalUnit,
      goalSuffix: goalSuffix ?? this.goalSuffix,
      goalTextColor: goalTextColor ?? this.goalTextColor,
      duration: duration ?? this.duration,
      isJoined: isJoined ?? this.isJoined,
      progress: progress ?? this.progress,
      progressPromptText: progressPromptText ?? this.progressPromptText,
      instructions: instructions ?? this.instructions,
      completionMode: completionMode ?? this.completionMode,
      isRewardEnabled: isRewardEnabled ?? this.isRewardEnabled,
      activitySourceTypes: activitySourceTypes ?? this.activitySourceTypes,
      overview: overview ?? this.overview,
    );
  }
}

