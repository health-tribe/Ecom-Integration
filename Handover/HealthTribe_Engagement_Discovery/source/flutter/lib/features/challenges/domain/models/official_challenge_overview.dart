import 'package:health_tribe_app/core/constants/api_endpoints.dart';

/// Represents the authoritative overview of a published official challenge
/// from GET /api/challenges-v2/official/{challenge_id}/overview
class OfficialChallengeOverview {
  final OfficialRunConfig? running;
  final String? configVersionId;
  final String? experienceHint;
  final String? goalValue;
  final String? goalUnit;
  final List<String>? activitySourceTypes;
  final Map<String, dynamic> widgetStyle;
  final String title;
  final String description;
  final String? instructions;
  final String? cardImageUrl;
  final bool isSvg;
  final String? progressPromptText;
  final String? completionMode;
  final bool? isRewardEnabled;
  final int durationDays;
  final int joinedCount;
  final String? enrollmentId;
  final String? enrollmentStatus;
  final bool? isJoined;

  const OfficialChallengeOverview({
    this.widgetStyle = const {},
    required this.title,
    required this.description,
    this.instructions,
    this.cardImageUrl,
    this.isSvg = false,
    this.progressPromptText,
    this.completionMode,
    this.isRewardEnabled,
    this.running,
    this.configVersionId,
    this.experienceHint,
    this.goalValue,
    this.goalUnit,
    this.activitySourceTypes,
    required this.durationDays,
    required this.joinedCount,
    this.enrollmentId,
    this.enrollmentStatus,
    this.isJoined,
  });

  factory OfficialChallengeOverview.fromJson(Map<String, dynamic> json) {
    String? rawImageUrl = json['card_image_url'] ??
        json['image_url'] ??
        json['banner_url'];
    if (rawImageUrl != null && rawImageUrl.trim().isEmpty) {
      rawImageUrl = null;
    }
    final normalizedImageUrl = rawImageUrl != null
        ? ApiConstants.normalizeMediaUrl(rawImageUrl)
        : null;

    final isSvg = (json['is_svg'] == true) ||
        (normalizedImageUrl != null &&
            (Uri.tryParse(normalizedImageUrl)?.path.toLowerCase().endsWith('.svg') ??
                false));

    final promptText = json['progress_prompt_text']?.toString().trim();
    final rawInstructions = json['instructions']?.toString().trim();
    final rawCompletionMode = json['completion_mode']?.toString().trim().toUpperCase();
    final isRewardEnabled = json.containsKey('is_reward_enabled')
        ? json['is_reward_enabled'] == true
        : null;
    final durationDays = int.tryParse(json['duration_days']?.toString() ?? '') ?? 0;
    final rawEnrollmentId = json['enrollment_id']?.toString().trim();
    final enrollmentId =
        (rawEnrollmentId != null && rawEnrollmentId.isNotEmpty) ? rawEnrollmentId : null;
    final rawStatus = json['enrollment_status']?.toString().trim().toUpperCase();
    final enrollmentStatus =
        (rawStatus != null && rawStatus.isNotEmpty) ? rawStatus : null;
    final hasEnrollmentFields = json.containsKey('is_joined') ||
        json.containsKey('enrollment_status') ||
        json.containsKey('enrollment_id');
    final isJoined = hasEnrollmentFields
        ? ((json['is_joined'] == true) || enrollmentStatus == 'ACTIVE')
        : null;

    return OfficialChallengeOverview(
      running: OfficialRunConfig.parse(json),
      widgetStyle: json['widget_style'] is Map<String, dynamic> ? json['widget_style'] as Map<String, dynamic> : const {},
      title: (json['title'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      instructions: (rawInstructions != null && rawInstructions.isNotEmpty)
          ? rawInstructions
          : null,
      cardImageUrl: normalizedImageUrl,
      isSvg: isSvg,
      progressPromptText: (promptText != null && promptText.isNotEmpty) ? promptText : null,
      completionMode: (rawCompletionMode != null && rawCompletionMode.isNotEmpty)
          ? rawCompletionMode
          : null,
      isRewardEnabled: isRewardEnabled,
      configVersionId: json['config_version_id']?.toString(),
      experienceHint: json['experience_hint']?.toString(),
      goalValue: (json['target_distance']??json['goal_value'])?.toString(),
      goalUnit: (json['target_unit']??json['goal_unit'])?.toString(),
      activitySourceTypes: json['activity_source_types'] is List
          ? (json['activity_source_types'] as List).whereType<String>().toList()
          : null,
      durationDays: durationDays > 0 ? durationDays : 0,
      joinedCount: int.tryParse(json['joined_count']?.toString() ?? '0') ?? 0,
      enrollmentId: enrollmentId,
      enrollmentStatus: enrollmentStatus,
      isJoined: isJoined,
    );
  }

  OfficialChallengeOverview copyWith({
    String? title,
    String? description,
    String? instructions,
    String? cardImageUrl,
    bool? isSvg,
    String? progressPromptText,
    String? completionMode,
    bool? isRewardEnabled,
    int? durationDays,
    int? joinedCount,
    String? enrollmentId,
    String? enrollmentStatus,
    bool? isJoined,
  }) {
    return OfficialChallengeOverview(
      running: running,
      widgetStyle: widgetStyle,
      title: title ?? this.title,
      description: description ?? this.description,
      instructions: instructions ?? this.instructions,
      cardImageUrl: cardImageUrl ?? this.cardImageUrl,
      isSvg: isSvg ?? this.isSvg,
      progressPromptText: progressPromptText ?? this.progressPromptText,
      completionMode: completionMode ?? this.completionMode,
      isRewardEnabled: isRewardEnabled ?? this.isRewardEnabled,
      configVersionId: configVersionId,
      experienceHint: experienceHint,
      goalValue: goalValue,
      goalUnit: goalUnit,
      activitySourceTypes: activitySourceTypes,
      durationDays: durationDays ?? this.durationDays,
      joinedCount: joinedCount ?? this.joinedCount,
      enrollmentId: enrollmentId ?? this.enrollmentId,
      enrollmentStatus: enrollmentStatus ?? this.enrollmentStatus,
      isJoined: isJoined ?? this.isJoined,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      ...?running?.toJson(),
      if (widgetStyle.isNotEmpty) 'widget_style': widgetStyle,
      'title': title,
      'description': description,
      if (instructions != null) 'instructions': instructions,
      if (cardImageUrl != null) 'card_image_url': cardImageUrl,
      'is_svg': isSvg,
      if (progressPromptText != null) 'progress_prompt_text': progressPromptText,
      if (completionMode != null) 'completion_mode': completionMode,
      if (isRewardEnabled != null) 'is_reward_enabled': isRewardEnabled,
      'duration_days': durationDays,
      if (configVersionId != null) 'config_version_id': configVersionId,
      if (experienceHint != null) 'experience_hint': experienceHint,
      if (goalValue != null) 'goal_value': goalValue,
      if (goalUnit != null) 'goal_unit': goalUnit,
      if (activitySourceTypes != null) 'activity_source_types': activitySourceTypes,
      'joined_count': joinedCount,
      if (enrollmentId != null) 'enrollment_id': enrollmentId,
      if (enrollmentStatus != null) 'enrollment_status': enrollmentStatus,
      if (isJoined != null) 'is_joined': isJoined,
    };
  }

  String get displayJoinedCount {
    if (joinedCount >= 1000) {
      final k = (joinedCount / 1000).toStringAsFixed(1);
      final cleanK = k.endsWith('.0') ? k.substring(0, k.length - 2) : k;
      return '${cleanK}K Joined';
    }
    return '$joinedCount Joined';
  }
}

/// Authoritative overview only. Local GPS totals never enter this model.
class OfficialRunConfig {
  OfficialRunConfig._(
    this.challengeId,
    this.configVersionId,
    this.enrollmentId,
    this.target,
    this.unit,
    this.durationDays,
    this.aggregation,
    this.rules,
    this.confirmedProgress,
  );
  final String challengeId, configVersionId, unit, aggregation;
  final String? enrollmentId;
  final double target;
  final int durationDays;
  final Map<String, dynamic> rules;
  final Object? confirmedProgress;
  static bool matches(String? hint, Iterable<String>? sources) =>
      [if (hint != null) hint, ...?sources].any(
        (value) => const {
          'RUNNING',
          'GPS_RUNNING',
          'RUNNING_DISTANCE',
          'RUNNING_SESSION',
          'OUTDOOR_RUN',
          'RUN_DISTANCE',
        }.contains(value.toUpperCase()),
      );

  static OfficialRunConfig? parse(Map<String, dynamic> data) {
    final id = data['challenge_id']?.toString() ?? '';
    final version = data['config_version_id']?.toString() ?? '';
    final distance = double.tryParse(data['target_distance'].toString());
    final days = int.tryParse(data['duration_days'].toString());
    final unit = data['target_unit']?.toString() ?? '';
    final aggregation = data['aggregation_type']?.toString() ?? '';
    final rules = data['completion_rules'];
    if (id.isEmpty ||
        version.isEmpty ||
        distance == null ||
        !distance.isFinite ||
        distance <= 0 ||
        unit.isEmpty ||
        days == null ||
        days <= 0 ||
        aggregation.isEmpty ||
        rules is! Map)
      return null;
    return OfficialRunConfig._(
      id,
      version,
      data['enrollment_id']?.toString(),
      distance,
      unit,
      days,
      aggregation,
      Map<String, dynamic>.from(rules),
      data['backend_confirmed_progress'] ?? data['confirmed_progress'],
    );
  }

  Map<String, dynamic> toJson() => {
    'challenge_id': challengeId,
    'config_version_id': configVersionId,
    'enrollment_id': enrollmentId,
    'target_distance': target,
    'target_unit': unit,
    'duration_days': durationDays,
    'aggregation_type': aggregation,
    'completion_rules': rules,
    'backend_confirmed_progress': confirmedProgress,
  };
}
