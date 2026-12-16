import 'package:flutter/material.dart';

enum ChallengeLifecycleState {
  locked,
  inProgress,
  claimable,
  claimed,
}

enum ClubEvaluatorType {
  profileFields,
  mealLogsTotal,
  healthSyncConnected,
  challengeJoined,
  dailyMealStreak,
  rollingActiveDays,
  consecutiveStreak,
  customServerMetric;

  static ClubEvaluatorType fromKey(String key) {
    switch (key) {
      case 'profile_fields':
        return ClubEvaluatorType.profileFields;
      case 'meal_logs_total':
        return ClubEvaluatorType.mealLogsTotal;
      case 'health_sync_connected':
        return ClubEvaluatorType.healthSyncConnected;
      case 'challenge_joined':
        return ClubEvaluatorType.challengeJoined;
      case 'daily_meal_streak':
        return ClubEvaluatorType.dailyMealStreak;
      case 'rolling_active_days':
        return ClubEvaluatorType.rollingActiveDays;
      case 'consecutive_streak':
        return ClubEvaluatorType.consecutiveStreak;
      default:
        return ClubEvaluatorType.customServerMetric;
    }
  }
}

/// Real user telemetry passed into the universal evaluator.
class UserClubTelemetry {
  final int completedProfileFields;
  final int totalProfileFields;
  final int totalMealsLogged;
  final bool isHealthAppConnected;
  final bool hasJoinedChallenge;
  final int sevenDayMealQualifyingDays;
  final int activeDaysInLast28;
  final int currentStreakDays;
  final Map<String, int> serverMetricOverrides;

  const UserClubTelemetry({
    this.completedProfileFields = 0,
    this.totalProfileFields = 5,
    this.totalMealsLogged = 0,
    this.isHealthAppConnected = false,
    this.hasJoinedChallenge = false,
    this.sevenDayMealQualifyingDays = 0,
    this.activeDaysInLast28 = 0,
    this.currentStreakDays = 0,
    this.serverMetricOverrides = const {},
  });
}

class DynamicClubChallenge {
  final String id;
  final String title;
  final String subtitle;
  final ClubEvaluatorType evaluatorType;
  final int currentProgress;
  final int targetProgress;
  final String unitLabel;
  final int silverReward;
  final int goldReward;
  final bool grantsBadge;
  final String? badgeShortLabel;
  final String? bonusPerkLabel;
  final String actionRoute;
  final String ctaLabel;
  final String? prerequisiteId;
  final bool isPrerequisiteMet;
  final bool isClaimed;

  const DynamicClubChallenge({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.evaluatorType,
    required this.currentProgress,
    required this.targetProgress,
    this.unitLabel = '',
    this.silverReward = 0,
    this.goldReward = 0,
    this.grantsBadge = true,
    this.badgeShortLabel,
    this.bonusPerkLabel,
    this.actionRoute = '',
    this.ctaLabel = 'Continue',
    this.prerequisiteId,
    this.isPrerequisiteMet = true,
    this.isClaimed = false,
  });

  /// Single source of truth: strictly determines where and how this item renders.
  ChallengeLifecycleState get state {
    if (!isPrerequisiteMet) return ChallengeLifecycleState.locked;
    if (currentProgress < targetProgress) {
      return ChallengeLifecycleState.inProgress;
    }
    if (!isClaimed) return ChallengeLifecycleState.claimable;
    return ChallengeLifecycleState.claimed;
  }

  double get progressRatio => targetProgress > 0
      ? (currentProgress / targetProgress).clamp(0.0, 1.0)
      : 0.0;

  String get formattedProgress {
    final capped = currentProgress.clamp(0, targetProgress);
    return unitLabel.isEmpty
        ? '$capped of $targetProgress'
        : '$capped of $targetProgress $unitLabel';
  }

  IconData get resolvedIcon {
    switch (evaluatorType) {
      case ClubEvaluatorType.profileFields:
        return Icons.person_outline_rounded;
      case ClubEvaluatorType.mealLogsTotal:
        return Icons.restaurant_rounded;
      case ClubEvaluatorType.healthSyncConnected:
        return Icons.favorite_border_rounded;
      case ClubEvaluatorType.challengeJoined:
        return Icons.flag_outlined;
      case ClubEvaluatorType.dailyMealStreak:
        return Icons.emoji_events_outlined;
      case ClubEvaluatorType.rollingActiveDays:
        return Icons.calendar_today_rounded;
      case ClubEvaluatorType.consecutiveStreak:
        return Icons.local_fire_department_outlined;
      case ClubEvaluatorType.customServerMetric:
        return Icons.stars_rounded;
    }
  }

  DynamicClubChallenge copyWith({
    int? currentProgress,
    bool? isPrerequisiteMet,
    bool? isClaimed,
  }) {
    return DynamicClubChallenge(
      id: id,
      title: title,
      subtitle: subtitle,
      evaluatorType: evaluatorType,
      currentProgress: currentProgress ?? this.currentProgress,
      targetProgress: targetProgress,
      unitLabel: unitLabel,
      silverReward: silverReward,
      goldReward: goldReward,
      grantsBadge: grantsBadge,
      badgeShortLabel: badgeShortLabel,
      bonusPerkLabel: bonusPerkLabel,
      actionRoute: actionRoute,
      ctaLabel: ctaLabel,
      prerequisiteId: prerequisiteId,
      isPrerequisiteMet: isPrerequisiteMet ?? this.isPrerequisiteMet,
      isClaimed: isClaimed ?? this.isClaimed,
    );
  }

  factory DynamicClubChallenge.fromJson(Map<String, dynamic> json) {
    return DynamicClubChallenge(
      id: json['id'] as String,
      title: json['title'] as String,
      subtitle: json['subtitle'] as String? ?? '',
      evaluatorType:
          ClubEvaluatorType.fromKey(json['evaluator_type'] as String? ?? ''),
      currentProgress: (json['current_progress'] as num?)?.toInt() ?? 0,
      targetProgress: (json['target_value'] as num?)?.toInt() ?? 1,
      unitLabel: json['unit_label'] as String? ?? '',
      silverReward: (json['silver_reward'] as num?)?.toInt() ?? 0,
      goldReward: (json['gold_reward'] as num?)?.toInt() ?? 0,
      grantsBadge: json['grants_badge'] as bool? ?? true,
      badgeShortLabel: json['badge_label'] as String?,
      bonusPerkLabel: json['bonus_perk_label'] as String?,
      actionRoute: json['action_route'] as String? ?? '',
      ctaLabel: json['cta_label'] as String? ?? 'Continue',
      prerequisiteId: json['prerequisite_challenge_id'] as String?,
      isPrerequisiteMet: json['is_prerequisite_met'] as bool? ?? true,
      isClaimed: json['is_claimed'] as bool? ?? false,
    );
  }
}

/// Partitioned snapshot guaranteeing Available + Completed + Locked == Total.
class ClubLifecycleSnapshot {
  final List<DynamicClubChallenge> all;
  final List<DynamicClubChallenge> available; // inProgress + claimable
  final List<DynamicClubChallenge> claimableOnly;
  final List<DynamicClubChallenge> completed; // strictly claimed
  final List<DynamicClubChallenge> locked;

  ClubLifecycleSnapshot(this.all)
      : available = all
            .where((c) =>
                c.state == ChallengeLifecycleState.inProgress ||
                c.state == ChallengeLifecycleState.claimable)
            .toList(),
        claimableOnly = all
            .where((c) => c.state == ChallengeLifecycleState.claimable)
            .toList(),
        completed = all
            .where((c) => c.state == ChallengeLifecycleState.claimed)
            .toList(),
        locked = all
            .where((c) => c.state == ChallengeLifecycleState.locked)
            .toList();

  /// Strictly sums rewards ONLY from challenges verified >= target and not yet claimed.
  int get verifiedPendingSilver =>
      claimableOnly.fold(0, (sum, c) => sum + c.silverReward);

  int get verifiedPendingGold =>
      claimableOnly.fold(0, (sum, c) => sum + c.goldReward);

  int get totalBadges => all.where((c) => c.grantsBadge).length;

  int get earnedBadges => completed.where((c) => c.grantsBadge).length;

  double get badgeProgressRatio =>
      totalBadges > 0 ? (earnedBadges / totalBadges).clamp(0.0, 1.0) : 0.0;
}

/// Default 8-challenge catalog for Health Tribe Club.
const defaultClubChallengeCatalog = <DynamicClubChallenge>[
  DynamicClubChallenge(
    id: 'all_set',
    title: 'All set',
    subtitle: 'Complete your 5 core profile fields.',
    evaluatorType: ClubEvaluatorType.profileFields,
    currentProgress: 0,
    targetProgress: 5,
    unitLabel: 'fields',
    silverReward: 50,
    badgeShortLabel: 'Profile',
    actionRoute: '/profile/edit',
    ctaLabel: 'Complete',
  ),
  DynamicClubChallenge(
    id: 'first_bite',
    title: 'First bite',
    subtitle: 'Log your very first meal.',
    evaluatorType: ClubEvaluatorType.mealLogsTotal,
    currentProgress: 0,
    targetProgress: 1,
    unitLabel: 'meal',
    silverReward: 50,
    badgeShortLabel: 'First meal',
    actionRoute: '/meals/log',
    ctaLabel: 'Log meal',
  ),
  DynamicClubChallenge(
    id: 'in_sync',
    title: 'In sync',
    subtitle: 'Connect Apple Health or Health Connect.',
    evaluatorType: ClubEvaluatorType.healthSyncConnected,
    currentProgress: 0,
    targetProgress: 1,
    silverReward: 50,
    badgeShortLabel: 'Health app',
    actionRoute: '/settings/health-sync',
    ctaLabel: 'Connect',
  ),
  DynamicClubChallenge(
    id: 'challenger',
    title: 'Challenger',
    subtitle: 'Join your first community habit challenge.',
    evaluatorType: ClubEvaluatorType.challengeJoined,
    currentProgress: 0,
    targetProgress: 1,
    silverReward: 50,
    badgeShortLabel: 'Joined',
    actionRoute: '/challenges',
    ctaLabel: 'Join',
  ),
  DynamicClubChallenge(
    id: 'meal_7_day',
    title: '7-day meal finisher',
    subtitle: 'Log 2 meals a day for 7 days.',
    evaluatorType: ClubEvaluatorType.dailyMealStreak,
    currentProgress: 0,
    targetProgress: 7,
    unitLabel: 'days',
    silverReward: 100,
    bonusPerkLabel: 'Free whey for the first 500 finishers',
    actionRoute: '/meals/log',
    ctaLabel: 'Continue',
  ),
  DynamicClubChallenge(
    id: 'consistency_starter',
    title: 'Consistency starter',
    subtitle: 'Reach 8 active days in 28 days.',
    evaluatorType: ClubEvaluatorType.rollingActiveDays,
    currentProgress: 0,
    targetProgress: 8,
    unitLabel: 'active days',
    silverReward: 100,
    actionRoute: '/activity',
    ctaLabel: 'Continue',
  ),
  DynamicClubChallenge(
    id: 'streak_14_day',
    title: '14-day streak',
    subtitle: 'Maintain a 14-day active streak.',
    evaluatorType: ClubEvaluatorType.consecutiveStreak,
    currentProgress: 0,
    targetProgress: 14,
    unitLabel: 'days',
    silverReward: 150,
    prerequisiteId: 'consistency_starter',
  ),
  DynamicClubChallenge(
    id: 'streak_30_day',
    title: '30-day streak',
    subtitle: 'Maintain a 30-day active streak.',
    evaluatorType: ClubEvaluatorType.consecutiveStreak,
    currentProgress: 0,
    targetProgress: 30,
    unitLabel: 'days',
    silverReward: 300,
    prerequisiteId: 'streak_14_day',
  ),
];
