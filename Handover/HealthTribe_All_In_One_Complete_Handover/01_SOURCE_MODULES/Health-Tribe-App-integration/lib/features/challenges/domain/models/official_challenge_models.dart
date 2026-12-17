import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';

/// Enrollment summary item returned by
/// `GET /api/challenges-v2/official/enrollments` (and `/api/challenges-v2/enrollments`).
class OfficialChallengeEnrollment {
  final String enrollmentId;
  final String challengeId;
  final String title;
  final String description;
  final String? instructions;
  final String? progressPromptText;
  final int durationDays;
  final String? configVersionId;
  final String? experienceHint;
  final List<String> activitySourceTypes;
  final String completionMode;
  final String timezone;
  final String status;
  final String enrollmentStatus;
  final DateTime? joinedAt;
  final int currentDay;
  final int completedDays;
  final int currentStreak;
  final int longestStreak;
  final int progressPercentage;
  final String? cardImageUrl;
  final bool isSvg;

  const OfficialChallengeEnrollment({
    required this.enrollmentId,
    required this.challengeId,
    required this.title,
    required this.description,
    this.instructions,
    this.progressPromptText,
    required this.durationDays,
    this.configVersionId,
    this.experienceHint,
    this.activitySourceTypes = const [],
    required this.completionMode,
    required this.timezone,
    required this.status,
    required this.enrollmentStatus,
    this.joinedAt,
    required this.currentDay,
    required this.completedDays,
    required this.currentStreak,
    required this.longestStreak,
    required this.progressPercentage,
    this.cardImageUrl,
    this.isSvg = false,
  });

  bool get isActive => enrollmentStatus == 'ACTIVE' || status == 'ONGOING';
  bool get isCompleted => status == 'COMPLETED' || enrollmentStatus == 'COMPLETED';
  bool get isAborted => status == 'ABORTED' || enrollmentStatus == 'ABORTED';
  bool get isExpired => status == 'EXPIRED';

  factory OfficialChallengeEnrollment.fromJson(Map<String, dynamic> json) {
    String? rawImageUrl = json['card_image_url']?.toString() ??
        json['image_url']?.toString();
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

    final prompt = json['progress_prompt_text']?.toString().trim();

    return OfficialChallengeEnrollment(
      enrollmentId: (json['enrollment_id'] ?? '').toString(),
      challengeId: (json['challenge_id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      progressPromptText: (prompt != null && prompt.isNotEmpty) ? prompt : null,
      configVersionId: json['config_version_id']?.toString(),
      experienceHint: json['experience_hint']?.toString(),
      activitySourceTypes: json['activity_source_types'] is List
          ? (json['activity_source_types'] as List).whereType<String>().toList()
          : const [],
      durationDays: _parseInt(json['duration_days'], fallback: 7),
      completionMode: (json['completion_mode'] ?? 'STREAK').toString().toUpperCase(),
      timezone: (json['timezone'] ?? 'Asia/Kolkata').toString(),
      status: (json['status'] ?? 'ONGOING').toString().toUpperCase(),
      enrollmentStatus: (json['enrollment_status'] ?? 'ACTIVE').toString().toUpperCase(),
      joinedAt: DateTime.tryParse(json['joined_at']?.toString() ?? ''),
      currentDay: _parseInt(json['current_day'], fallback: 1),
      completedDays: _parseInt(json['completed_days'], fallback: 0),
      currentStreak: _parseInt(json['current_streak'], fallback: 0),
      longestStreak: _parseInt(json['longest_streak'], fallback: 0),
      progressPercentage: _parseInt(json['progress_percentage'], fallback: 0),
      cardImageUrl: normalizedImageUrl,
      isSvg: isSvg,
    );
  }
}

/// Activity-level progress inside a single day of an Official Challenge.
class OfficialChallengeActivityProgress {
  final String activityCode;
  final String displayName;
  final String activityName;
  final String sourceType;
  final num targetValue;
  final num achievedValue;
  final num currentValue;
  final num remainingValue;
  final String targetUnit;
  final String? mealSlot;
  final String? aggregation;
  final int progressPercentage;
  final bool isCompleted;
  final String status;
  final bool isRequired;
  final DateTime? lastSyncedAt;
  final String? source;
  final String? actionLabel;

  const OfficialChallengeActivityProgress({
    required this.activityCode,
    required this.displayName,
    required this.activityName,
    required this.sourceType,
    required this.targetValue,
    required this.achievedValue,
    required this.currentValue,
    required this.remainingValue,
    required this.targetUnit,
    this.mealSlot,
    this.aggregation,
    required this.progressPercentage,
    required this.isCompleted,
    required this.status,
    required this.isRequired,
    this.lastSyncedAt,
    this.source,
    this.actionLabel,
  });

  factory OfficialChallengeActivityProgress.fromJson(Map<String, dynamic> json) {
    final target = _parseNum(json['target_value'], fallback: 1);
    final achieved = _parseNum(json['achieved_value'] ?? json['current_value'], fallback: 0);
    final current = _parseNum(json['current_value'] ?? json['achieved_value'], fallback: achieved);
    final remaining = _parseNum(
      json['remaining_value'],
      fallback: (target - current) > 0 ? (target - current) : 0,
    );
    final rawActionLabel = (json['action_label'] ?? json['cta_label'])?.toString().trim();

    return OfficialChallengeActivityProgress(
      activityCode: (json['activity_code'] ?? '').toString(),
      displayName: (json['display_name'] ?? json['activity_name'] ?? '').toString(),
      activityName: (json['activity_name'] ?? json['display_name'] ?? '').toString(),
      sourceType: (json['source_type'] ?? '').toString().toUpperCase(),
      targetValue: target,
      achievedValue: achieved,
      currentValue: current,
      remainingValue: remaining,
      mealSlot: json['action_parameters'] is Map
          ? (json['action_parameters'] as Map)['meal_slot']?.toString()
          : null,
      aggregation: json['aggregation']?.toString(),
      targetUnit: (json['target_unit'] ?? 'count').toString(),
      progressPercentage: _parseInt(json['progress_percentage'], fallback: 0),
      isCompleted: json['is_completed'] == true ||
          (json['status']?.toString().toUpperCase() == 'COMPLETED'),
      status: (json['status'] ?? 'PENDING').toString().toUpperCase(),
      isRequired: json['is_required'] != false,
      lastSyncedAt: DateTime.tryParse(json['last_synced_at']?.toString() ?? ''),
      source: json['source']?.toString(),
      actionLabel: (rawActionLabel != null && rawActionLabel.isNotEmpty)
          ? rawActionLabel
          : null,
    );
  }

  String get resolvedLabel {
    final name = displayName.trim().isNotEmpty ? displayName.trim() : activityName.trim();
    if (name.isNotEmpty) return name;
    return activityCode.replaceAll('_', ' ');
  }

  String get formattedProgress {
    final unit = targetUnit.trim();
    final currentText = _formatMetricNumber(achievedValue);
    final targetText = _formatMetricNumber(targetValue);
    return unit.isEmpty ? '$currentText / $targetText' : '$currentText / $targetText $unit';
  }
}

/// Day-level progress inside `GET /api/challenges-v2/official/{challenge_id}/progress`.
class OfficialChallengeDayProgress {
  final String? publishedThumbnailUrl;
  final int day;
  final String date;
  final String status;
  final int completedActivities;
  final int totalActivities;
  final DateTime? lastSyncedAt;
  final List<OfficialChallengeActivityProgress> activities;
  final List<NutritionMealReceipt> meals;

  const OfficialChallengeDayProgress({
    this.publishedThumbnailUrl,
    required this.day,
    required this.date,
    required this.status,
    required this.completedActivities,
    required this.totalActivities,
    this.lastSyncedAt,
    required this.activities,
    this.meals = const [],
  });

  static String? _publishedThumbnail(Map<String, dynamic> json) {
    final raw = json['published_thumbnail_url']?.toString().trim();
    return raw == null || raw.isEmpty ? null : ApiConstants.normalizeMediaUrl(raw);
  }

  bool get isCompleted => status == 'COMPLETED';
  bool get isMissed => status == 'MISSED';
  bool get isCurrent => status == 'CURRENT';
  bool get isUpcoming => status == 'UPCOMING';

  factory OfficialChallengeDayProgress.fromJson(Map<String, dynamic> json) {
    final rawActivities = json['activities'];
    final activities = rawActivities is List
        ? rawActivities
            .whereType<Map>()
            .map((e) => OfficialChallengeActivityProgress.fromJson(
                  Map<String, dynamic>.from(e),
                ))
            .toList()
        : const <OfficialChallengeActivityProgress>[];

    final rawStatus = (json['status'] ?? json['day_status'] ?? 'UPCOMING')
        .toString()
        .toUpperCase();
    final isToday = json['is_today'] == true;
    final isCompletedFlag = json['is_completed'] == true;
    final isFuture = json['is_future'] == true;
    final normalizedStatus = isCompletedFlag
        ? 'COMPLETED'
        : isToday
            ? 'CURRENT'
            : (isFuture && rawStatus == 'PENDING' ? 'UPCOMING' : rawStatus);

    final rawMeals = json['meals'];
    final meals = rawMeals is List
        ? rawMeals
            .whereType<Map>()
            .map((e) => NutritionMealReceipt.fromJson(
                  Map<String, dynamic>.from(e),
                ))
            .toList()
        : const <NutritionMealReceipt>[];

    return OfficialChallengeDayProgress(
      publishedThumbnailUrl: _publishedThumbnail(json),
      day: _parseInt(json['day'] ?? json['day_number'], fallback: 1),
      date: (json['date'] ?? '').toString(),
      status: normalizedStatus,
      completedActivities: _parseInt(
        json['completed_activities'],
        fallback: activities.where((a) => a.isCompleted).length,
      ),
      totalActivities: _parseInt(json['total_activities'], fallback: activities.length),
      lastSyncedAt: DateTime.tryParse(json['last_synced_at']?.toString() ?? ''),
      activities: activities,
      meals: meals,
    );
  }
}

/// Full authoritative progress payload from
/// `GET /api/challenges-v2/official/{challenge_id}/progress`.
class OfficialChallengeProgress {
  final String challengeId;
  final String enrollmentId;
  final String title;
  final String description;
  final String? instructions;
  final String? progressPromptText;
  final String timezone;
  final String completionMode;
  final int durationDays;
  final String? configVersionId;
  final String? experienceHint;
  final List<String> activitySourceTypes;
  final int currentDay;
  final int completedDays;
  final int currentStreak;
  final int longestStreak;
  final int progressPercentage;
  final String status;
  final String enrollmentStatus;
  final DateTime? lastSyncedAt;
  final List<OfficialChallengeDayProgress> days;

  const OfficialChallengeProgress({
    required this.challengeId,
    required this.enrollmentId,
    required this.title,
    required this.description,
    this.instructions,
    this.progressPromptText,
    required this.timezone,
    required this.completionMode,
    required this.durationDays,
    this.configVersionId,
    this.experienceHint,
    this.activitySourceTypes = const [],
    required this.currentDay,
    required this.completedDays,
    required this.currentStreak,
    required this.longestStreak,
    required this.progressPercentage,
    required this.status,
    required this.enrollmentStatus,
    this.lastSyncedAt,
    required this.days,
  });

  bool get isOngoing => status == 'ONGOING';
  bool get isCompleted => status == 'COMPLETED';
  bool get isAborted => status == 'ABORTED';
  bool get isExpired => status == 'EXPIRED';

  OfficialChallengeDayProgress? get currentDayProgress {
    for (final d in days) {
      if (d.isCurrent || d.day == currentDay) return d;
    }
    return days.isNotEmpty ? days.first : null;
  }

  factory OfficialChallengeProgress.fromJson(Map<String, dynamic> json) {
    final rawDays = json['days'];
    final days = rawDays is List
        ? rawDays
            .whereType<Map>()
            .map((e) => OfficialChallengeDayProgress.fromJson(
                  Map<String, dynamic>.from(e),
                ))
            .toList()
        : const <OfficialChallengeDayProgress>[];
    final prompt = json['progress_prompt_text']?.toString().trim();
    final rawInstructions = json['instructions']?.toString().trim();

    return OfficialChallengeProgress(
      challengeId: (json['challenge_id'] ?? '').toString(),
      enrollmentId: (json['enrollment_id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      instructions: (rawInstructions != null && rawInstructions.isNotEmpty)
          ? rawInstructions
          : null,
      progressPromptText: (prompt != null && prompt.isNotEmpty) ? prompt : null,
      timezone: (json['timezone'] ?? 'Asia/Kolkata').toString(),
      completionMode: (json['completion_mode'] ?? 'STREAK').toString().toUpperCase(),
      configVersionId: json['config_version_id']?.toString(),
      experienceHint: json['experience_hint']?.toString(),
      activitySourceTypes: json['activity_source_types'] is List
          ? (json['activity_source_types'] as List).whereType<String>().toList()
          : const [],
      durationDays: _parseInt(json['duration_days'], fallback: days.length),
      currentDay: _parseInt(json['current_day'] ?? json['today_day_number'], fallback: 1),
      completedDays: _parseInt(json['completed_days'], fallback: 0),
      currentStreak: _parseInt(json['current_streak'], fallback: 0),
      longestStreak: _parseInt(json['longest_streak'], fallback: 0),
      progressPercentage: _parseInt(
        json['progress_percentage'] ?? json['overall_progress'],
        fallback: 0,
      ),
      status: (json['status'] ?? 'ONGOING').toString().toUpperCase(),
      enrollmentStatus: (json['enrollment_status'] ?? 'ACTIVE').toString().toUpperCase(),
      lastSyncedAt: DateTime.tryParse(json['last_synced_at']?.toString() ?? ''),
      days: days,
    );
  }
}

/// Result returned by `POST /api/challenges-v2/official/{challenge_id}/quit`.
class OfficialChallengeQuitResult {
  final bool success;
  final String challengeId;
  final String? enrollmentId;
  final String? status;
  final bool alreadyQuit;
  final int? statusCode;
  final String? errorMessage;

  const OfficialChallengeQuitResult({
    required this.success,
    required this.challengeId,
    this.enrollmentId,
    this.status,
    this.alreadyQuit = false,
    this.statusCode,
    this.errorMessage,
  });
}

/// Configured reward rule from `GET /api/challenges-v2/official/{challenge_id}/rewards` (`upcoming_rewards`).
class OfficialChallengeRewardRule {
  final String id;
  final String rewardCode;
  final String rewardName;
  final String? description;
  final String triggerType;
  final int triggerValue;
  final String? activityCode;
  final int coinsSilver;
  final int goldAmount;
  final int silverAmount;
  final int xpAmount;
  final String? evaluationPeriod;
  final String? frequency;
  final bool isActive;
  final int? silverPerGold;
  final bool hasExplicitDenominationSplit;

  const OfficialChallengeRewardRule({
    required this.id,
    required this.rewardCode,
    required this.rewardName,
    this.description,
    required this.triggerType,
    required this.triggerValue,
    this.activityCode,
    required this.coinsSilver,
    required this.goldAmount,
    required this.silverAmount,
    required this.xpAmount,
    this.evaluationPeriod,
    this.frequency,
    this.isActive = true,
    this.silverPerGold,
    this.hasExplicitDenominationSplit = false,
  });

  String get formattedReward {
    if (silverPerGold != null && silverPerGold! > 0) {
      return formatUcgeReward(
        totalSilver: coinsSilver > 0
            ? coinsSilver
            : (goldAmount * silverPerGold! + silverAmount),
        xp: xpAmount,
        silverPerGold: silverPerGold,
      );
    }
    if (hasExplicitDenominationSplit) {
      return _formatExplicitParts(
        gold: goldAmount,
        silver: silverAmount,
        xp: xpAmount,
      );
    }
    return formatUcgeReward(totalSilver: coinsSilver, xp: xpAmount);
  }

  factory OfficialChallengeRewardRule.fromJson(
    Map<String, dynamic> json, {
    int? defaultSilverPerGold,
  }) {
    final coinsSilver = _parseInt(json['coins_silver'], fallback: 0);
    final spgRaw =
        json['silver_per_gold'] ?? json['silver_per_gold_snapshot'];
    final parsedSpg = spgRaw == null ? null : _parseInt(spgRaw, fallback: 0);
    final effectiveSpg = (parsedSpg != null && parsedSpg > 0)
        ? parsedSpg
        : ((defaultSilverPerGold != null && defaultSilverPerGold > 0)
              ? defaultSilverPerGold
              : null);
    final ratio = effectiveSpg ?? 1000;
    final hasExplicit =
        json.containsKey('gold_amount') || json.containsKey('silver_amount');
    final gold = _parseInt(json['gold_amount'], fallback: coinsSilver ~/ ratio);
    final silver =
        _parseInt(json['silver_amount'], fallback: coinsSilver % ratio);
    return OfficialChallengeRewardRule(
      id: (json['id'] ?? '').toString(),
      rewardCode: (json['reward_code'] ?? '').toString(),
      rewardName: (json['reward_name'] ?? json['reward_code'] ?? 'Reward').toString(),
      description: json['description']?.toString().trim(),
      triggerType: (json['trigger_type'] ?? '').toString().toUpperCase(),
      triggerValue: _parseInt(json['trigger_value'], fallback: 1),
      activityCode: json['activity_code']?.toString(),
      coinsSilver: coinsSilver > 0 ? coinsSilver : (gold * ratio + silver),
      goldAmount: gold,
      silverAmount: silver,
      xpAmount: _parseInt(json['xp_amount'], fallback: 0),
      evaluationPeriod: json['evaluation_period']?.toString(),
      frequency: json['frequency']?.toString(),
      isActive: json['is_active'] != false,
      silverPerGold: effectiveSpg,
      hasExplicitDenominationSplit: hasExplicit,
    );
  }
}

/// Earned / reversed reward claim from `GET /api/challenges-v2/official/{challenge_id}/rewards` (`earned_claims`).
class OfficialChallengeRewardClaim {
  final String claimId;
  final String rewardId;
  final String rewardCode;
  final String rewardName;
  final int coinsAwarded;
  final int xpAwarded;
  final String reversalStatus;
  final int reversedCoins;
  final int reversedXp;
  final DateTime? awardedAt;
  final int? silverPerGold;

  const OfficialChallengeRewardClaim({
    required this.claimId,
    required this.rewardId,
    required this.rewardCode,
    required this.rewardName,
    required this.coinsAwarded,
    required this.xpAwarded,
    required this.reversalStatus,
    this.reversedCoins = 0,
    this.reversedXp = 0,
    this.awardedAt,
    this.silverPerGold,
  });

  bool get isReversed => reversalStatus == 'REVERSED' || reversalStatus == 'PARTIAL';
  bool get isPendingReversal => reversalStatus == 'PENDING';
  bool get isEarned => reversalStatus == 'NONE';

  String get formattedReward => formatUcgeReward(
        totalSilver: coinsAwarded,
        xp: xpAwarded,
        silverPerGold: silverPerGold,
      );

  factory OfficialChallengeRewardClaim.fromJson(
    Map<String, dynamic> json, {
    int? defaultSilverPerGold,
  }) {
    final spgRaw =
        json['silver_per_gold'] ?? json['silver_per_gold_snapshot'];
    final parsedSpg = spgRaw == null ? null : _parseInt(spgRaw, fallback: 0);
    return OfficialChallengeRewardClaim(
      claimId: (json['claim_id'] ?? '').toString(),
      rewardId: (json['reward_id'] ?? '').toString(),
      rewardCode: (json['reward_code'] ?? '').toString(),
      rewardName: (json['reward_name'] ?? json['reward_code'] ?? 'Reward').toString(),
      coinsAwarded: _parseInt(json['coins_awarded'], fallback: 0),
      xpAwarded: _parseInt(json['xp_awarded'], fallback: 0),
      reversalStatus: (json['reversal_status'] ?? 'NONE').toString().toUpperCase(),
      reversedCoins: _parseInt(json['reversed_coins'], fallback: 0),
      reversedXp: _parseInt(json['reversed_xp'], fallback: 0),
      awardedAt: DateTime.tryParse(json['awarded_at']?.toString() ?? ''),
      silverPerGold: (parsedSpg != null && parsedSpg > 0)
          ? parsedSpg
          : ((defaultSilverPerGold != null && defaultSilverPerGold > 0)
                ? defaultSilverPerGold
                : null),
    );
  }
}

/// Full reward summary from `GET /api/challenges-v2/official/{challenge_id}/rewards`.
class OfficialChallengeRewards {
  final String challengeId;
  final String enrollmentId;
  final bool isRewardEnabled;
  final List<OfficialChallengeRewardClaim> earnedClaims;
  final List<OfficialChallengeRewardRule> upcomingRewards;
  final int totalEarnedSilver;
  final int totalEarnedXp;
  final int? silverPerGold;

  const OfficialChallengeRewards({
    required this.challengeId,
    required this.enrollmentId,
    required this.isRewardEnabled,
    required this.earnedClaims,
    required this.upcomingRewards,
    required this.totalEarnedSilver,
    required this.totalEarnedXp,
    this.silverPerGold,
  });

  bool get hasRewards =>
      isRewardEnabled && (upcomingRewards.isNotEmpty || earnedClaims.isNotEmpty);

  /// Single concise backend-authoritative reward summary line using backend
  /// `silver_per_gold` when present (defaults to canonical 1000:1 when omitted;
  /// explicit historical ratios like 100:1 on stored records remain preserved).
  String? get summaryLine {
    if (!isRewardEnabled) return null;
    if (totalEarnedSilver > 0 || totalEarnedXp > 0) {
      final earned = formatUcgeReward(
        totalSilver: totalEarnedSilver,
        xp: totalEarnedXp,
        silverPerGold: silverPerGold,
      );
      if (earned.isNotEmpty) return 'Earned: $earned';
    }
    final activeUpcoming = upcomingRewards.where((r) => r.isActive).toList();
    if (activeUpcoming.isNotEmpty) {
      final first = activeUpcoming.first;
      final formatted = first.formattedReward;
      if (formatted.isNotEmpty) {
        return 'Potential reward: $formatted';
      }
      return 'Reward: ${first.rewardName}';
    }
    if (earnedClaims.any((c) => c.isReversed)) {
      return 'Reward reversed';
    }
    return null;
  }

  factory OfficialChallengeRewards.fromJson(Map<String, dynamic> json) {
    final spgRaw =
        json['silver_per_gold'] ?? json['silver_per_gold_snapshot'];
    final parsedSpg = spgRaw == null ? null : _parseInt(spgRaw, fallback: 0);
    final topSpg = (parsedSpg != null && parsedSpg > 0) ? parsedSpg : null;

    final rawClaims = json['earned_claims'];
    final claims = rawClaims is List
        ? rawClaims
            .whereType<Map>()
            .map((e) => OfficialChallengeRewardClaim.fromJson(
                  Map<String, dynamic>.from(e),
                  defaultSilverPerGold: topSpg,
                ))
            .toList()
        : const <OfficialChallengeRewardClaim>[];

    final rawUpcoming = json['upcoming_rewards'];
    final upcoming = rawUpcoming is List
        ? rawUpcoming
            .whereType<Map>()
            .map((e) => OfficialChallengeRewardRule.fromJson(
                  Map<String, dynamic>.from(e),
                  defaultSilverPerGold: topSpg,
                ))
            .toList()
        : const <OfficialChallengeRewardRule>[];

    return OfficialChallengeRewards(
      challengeId: (json['challenge_id'] ?? '').toString(),
      enrollmentId: (json['enrollment_id'] ?? '').toString(),
      isRewardEnabled: json['is_reward_enabled'] == true,
      earnedClaims: claims,
      upcomingRewards: upcoming,
      totalEarnedSilver: _parseInt(json['total_earned_silver'], fallback: 0),
      totalEarnedXp: _parseInt(json['total_earned_xp'], fallback: 0),
      silverPerGold: topSpg,
    );
  }
}

String _formatExplicitParts({
  required int gold,
  required int silver,
  required int xp,
}) {
  final parts = <String>[];
  if (gold > 0 && silver > 0) {
    parts.add('$gold Gold $silver Silver');
  } else if (gold > 0) {
    parts.add('$gold Gold');
  } else if (silver > 0) {
    parts.add('$silver Silver');
  }
  if (xp > 0) {
    parts.add('$xp XP');
  }
  return parts.join(' • ');
}

/// Formats backend Silver & XP using the authoritative backend [silverPerGold] ratio
/// when available (defaults to canonical 1000:1 when omitted; historical annotated ratios
/// remain preserved). XP is non-spendable.
String formatUcgeReward({
  required int totalSilver,
  required int xp,
  int? silverPerGold,
}) {
  final ratio = (silverPerGold != null && silverPerGold > 0) ? silverPerGold : 1000;
  final gold = totalSilver > 0 ? (totalSilver ~/ ratio) : 0;
  final silver = totalSilver > 0 ? (totalSilver % ratio) : 0;
  return _formatExplicitParts(gold: gold, silver: silver, xp: xp);
}

String _formatMetricNumber(num value) {
  if (value == value.roundToDouble()) {
    return value.toInt().toString();
  }
  return value.toStringAsFixed(1);
}

int _parseInt(dynamic value, {required int fallback}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}

num _parseNum(dynamic value, {required num fallback}) {
  if (value is num) return value;
  return num.tryParse(value?.toString() ?? '') ?? fallback;
}
