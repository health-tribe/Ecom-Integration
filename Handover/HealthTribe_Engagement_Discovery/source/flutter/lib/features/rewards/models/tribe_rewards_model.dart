import 'package:flutter/foundation.dart';

/// Levels based on lifetime earned Tribe Points.
enum TribeLevel {
  beginner(
    name: 'Beginner',
    minPoints: 0,
    maxPoints: 199,
    badgeAsset: 'assets/images/profile_vitory_start_emoji.svg',
  ),
  consistent(
    name: 'Consistent',
    minPoints: 200,
    maxPoints: 599,
    badgeAsset: 'assets/images/profile_vitory_start_emoji.svg',
  ),
  achiever(
    name: 'Achiever',
    minPoints: 600,
    maxPoints: 1499,
    badgeAsset: 'assets/images/profile_vitory_start_emoji.svg',
  ),
  tribeChampion(
    name: 'Tribe Champion',
    minPoints: 1500,
    maxPoints: 999999,
    badgeAsset: 'assets/images/profile_vitory_start_emoji.svg',
  );

  final String name;
  final int minPoints;
  final int maxPoints;
  final String badgeAsset;

  const TribeLevel({
    required this.name,
    required this.minPoints,
    required this.maxPoints,
    required this.badgeAsset,
  });

  static TribeLevel fromLifetimePoints(int points) {
    if (points >= 1500) return TribeLevel.tribeChampion;
    if (points >= 600) return TribeLevel.achiever;
    if (points >= 200) return TribeLevel.consistent;
    return TribeLevel.beginner;
  }

  TribeLevel? get nextLevel {
    switch (this) {
      case TribeLevel.beginner:
        return TribeLevel.consistent;
      case TribeLevel.consistent:
        return TribeLevel.achiever;
      case TribeLevel.achiever:
        return TribeLevel.tribeChampion;
      case TribeLevel.tribeChampion:
        return null;
    }
  }
}

/// A confirmed point transaction received from the authoritative backend.
@immutable
class PointTransaction {
  final String id;
  final String title;
  final int points;
  final String activityType; // 'challenge', 'mindscore', 'reset', 'transform', 'series', 'streak'
  final DateTime createdAt;
  final String status; // 'confirmed', 'pending'

  const PointTransaction({
    required this.id,
    required this.title,
    required this.points,
    required this.activityType,
    required this.createdAt,
    this.status = 'confirmed',
  });

  factory PointTransaction.fromJson(Map<String, dynamic> json) {
    return PointTransaction(
      id: json['id']?.toString() ?? json['transaction_id']?.toString() ?? '',
      title: json['title']?.toString() ?? json['description']?.toString() ?? 'Activity Reward',
      points: (json['points'] as num?)?.toInt() ?? (json['amount'] as num?)?.toInt() ?? 0,
      activityType: json['activity_type']?.toString() ?? json['source']?.toString() ?? 'activity',
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
      status: json['status']?.toString() ?? 'confirmed',
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'points': points,
    'activity_type': activityType,
    'created_at': createdAt.toIso8601String(),
    'status': status,
  };
}

/// An achievement unlockable through Tribe Points milestones.
@immutable
class RewardAchievement {
  final String id;
  final String title;
  final String description;
  final int rewardPoints;
  final bool isUnlocked;
  final DateTime? unlockedAt;
  final String icon;

  const RewardAchievement({
    required this.id,
    required this.title,
    required this.description,
    required this.rewardPoints,
    required this.isUnlocked,
    this.unlockedAt,
    this.icon = 'trophy',
  });

  factory RewardAchievement.fromJson(Map<String, dynamic> json) {
    return RewardAchievement(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      rewardPoints: (json['reward_points'] as num?)?.toInt() ?? 0,
      isUnlocked: json['is_unlocked'] == true || json['unlocked'] == true,
      unlockedAt: json['unlocked_at'] != null
          ? DateTime.tryParse(json['unlocked_at'].toString())
          : null,
      icon: json['icon']?.toString() ?? 'trophy',
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'description': description,
    'reward_points': rewardPoints,
    'is_unlocked': isUnlocked,
    'unlocked_at': unlockedAt?.toIso8601String(),
    'icon': icon,
  };
}

/// Description of an eligible activity where rewards can be earned.
@immutable
class EligibleActivity {
  final String id;
  final String title;
  final String rewardRange;
  final String description;
  final String category; // 'challenge', 'mindscore', 'reset', 'transform', 'series'

  const EligibleActivity({
    required this.id,
    required this.title,
    required this.rewardRange,
    required this.description,
    required this.category,
  });

  factory EligibleActivity.fromJson(Map<String, dynamic> json) {
    return EligibleActivity(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      rewardRange: json['reward_range']?.toString() ?? json['reward_value']?.toString() ?? '25 TP',
      description: json['description']?.toString() ?? '',
      category: json['category']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'reward_range': rewardRange,
    'description': description,
    'category': category,
  };
}

/// Comprehensive summary of a user's Tribe Points and gamification status.
@immutable
class TribePointsSummary {
  final int availableBalance;
  final int lifetimePoints;
  final TribeLevel currentLevel;
  final int activeStreakDays;
  final List<PointTransaction> recentTransactions;
  final List<RewardAchievement> achievements;
  final List<EligibleActivity> eligibleActivities;
  final bool isFromCache;
  final DateTime? lastSyncedAt;

  const TribePointsSummary({
    required this.availableBalance,
    required this.lifetimePoints,
    required this.currentLevel,
    required this.activeStreakDays,
    this.recentTransactions = const [],
    this.achievements = const [],
    this.eligibleActivities = const [],
    this.isFromCache = false,
    this.lastSyncedAt,
  });

  /// Points needed to reach the next tier.
  int get pointsToNextLevel {
    final next = currentLevel.nextLevel;
    if (next == null) return 0;
    final needed = next.minPoints - lifetimePoints;
    return needed > 0 ? needed : 0;
  }

  /// Progress (0.0 to 1.0) toward the next level tier.
  double get progressToNextLevel {
    final next = currentLevel.nextLevel;
    if (next == null) return 1.0;
    final range = next.minPoints - currentLevel.minPoints;
    if (range <= 0) return 1.0;
    final currentOffset = lifetimePoints - currentLevel.minPoints;
    return (currentOffset / range).clamp(0.0, 1.0);
  }

  factory TribePointsSummary.fromJson(Map<String, dynamic> json) {
    final available = (json['available_balance'] as num?)?.toInt() ??
        (json['available_points'] as num?)?.toInt() ??
        (json['balance'] as num?)?.toInt() ??
        0;

    final lifetime = (json['lifetime_points'] as num?)?.toInt() ??
        (json['total_points'] as num?)?.toInt() ??
        available;

    final rawLevel = json['level']?.toString();
    final level = rawLevel != null && rawLevel.isNotEmpty
        ? _parseLevel(rawLevel, lifetime)
        : TribeLevel.fromLifetimePoints(lifetime);

    final streak = (json['active_streak_days'] as num?)?.toInt() ??
        (json['streak_days'] as num?)?.toInt() ??
        0;

    final rawTx = json['recent_transactions'] ?? json['transactions'];
    final txList = (rawTx is List)
        ? rawTx
            .whereType<Map>()
            .map((e) => PointTransaction.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <PointTransaction>[];

    final rawAch = json['achievements'];
    final achList = (rawAch is List)
        ? rawAch
            .whereType<Map>()
            .map((e) => RewardAchievement.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : defaultAchievements(lifetime);

    final rawActivities = json['eligible_activities'];
    final activitiesList = (rawActivities is List)
        ? rawActivities
            .whereType<Map>()
            .map((e) => EligibleActivity.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : defaultEligibleActivities();

    return TribePointsSummary(
      availableBalance: available,
      lifetimePoints: lifetime,
      currentLevel: level,
      activeStreakDays: streak,
      recentTransactions: txList,
      achievements: achList,
      eligibleActivities: activitiesList,
      isFromCache: json['is_from_cache'] == true,
      lastSyncedAt: json['last_synced_at'] != null
          ? DateTime.tryParse(json['last_synced_at'].toString())
          : null,
    );
  }

  /// Default baseline summary for initial state, offline mode, or when server endpoint is unavailable.
  factory TribePointsSummary.initial() => TribePointsSummary(
    availableBalance: 0,
    lifetimePoints: 0,
    currentLevel: TribeLevel.beginner,
    activeStreakDays: 0,
    recentTransactions: const [],
    achievements: defaultAchievements(0),
    eligibleActivities: defaultEligibleActivities(),
    isFromCache: true,
    lastSyncedAt: null,
  );

  Map<String, dynamic> toJson() => {
    'available_balance': availableBalance,
    'lifetime_points': lifetimePoints,
    'level': currentLevel.name,
    'active_streak_days': activeStreakDays,
    'recent_transactions': recentTransactions.map((e) => e.toJson()).toList(),
    'achievements': achievements.map((e) => e.toJson()).toList(),
    'eligible_activities': eligibleActivities.map((e) => e.toJson()).toList(),
    'is_from_cache': isFromCache,
    'last_synced_at': lastSyncedAt?.toIso8601String(),
  };

  TribePointsSummary copyWith({
    int? availableBalance,
    int? lifetimePoints,
    TribeLevel? currentLevel,
    int? activeStreakDays,
    List<PointTransaction>? recentTransactions,
    List<RewardAchievement>? achievements,
    List<EligibleActivity>? eligibleActivities,
    bool? isFromCache,
    DateTime? lastSyncedAt,
  }) {
    final newLifetime = lifetimePoints ?? this.lifetimePoints;
    return TribePointsSummary(
      availableBalance: availableBalance ?? this.availableBalance,
      lifetimePoints: newLifetime,
      currentLevel: currentLevel ?? TribeLevel.fromLifetimePoints(newLifetime),
      activeStreakDays: activeStreakDays ?? this.activeStreakDays,
      recentTransactions: recentTransactions ?? this.recentTransactions,
      achievements: achievements ?? this.achievements,
      eligibleActivities: eligibleActivities ?? this.eligibleActivities,
      isFromCache: isFromCache ?? this.isFromCache,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    );
  }

  static TribeLevel _parseLevel(String value, int lifetime) {
    final lower = value.toLowerCase();
    if (lower.contains('champion')) return TribeLevel.tribeChampion;
    if (lower.contains('achiever')) return TribeLevel.achiever;
    if (lower.contains('consistent')) return TribeLevel.consistent;
    if (lower.contains('beginner')) return TribeLevel.beginner;
    return TribeLevel.fromLifetimePoints(lifetime);
  }

  /// Initial configurable fallback activities according to design specification.
  static List<EligibleActivity> defaultEligibleActivities() => const [
    EligibleActivity(
      id: 'act_challenge',
      title: 'Challenge Completion',
      rewardRange: '25–100 TP',
      description: 'Complete verified group or buddy challenges.',
      category: 'challenge',
    ),
    EligibleActivity(
      id: 'act_mindscore',
      title: 'Mindscore Reflection',
      rewardRange: '20 TP',
      description: 'Complete a Mind Mirror reflection session.',
      category: 'mindscore',
    ),
    EligibleActivity(
      id: 'act_reset',
      title: 'Reset Session',
      rewardRange: '25 TP',
      description: 'Break mental loops and conquer thought battles.',
      category: 'reset',
    ),
    EligibleActivity(
      id: 'act_transform',
      title: 'Transform Activity',
      rewardRange: '30 TP',
      description: 'Finish a scheduled workout or AI pose exercise.',
      category: 'transform',
    ),
    EligibleActivity(
      id: 'act_series',
      title: 'Series Completion Bonus',
      rewardRange: '150 TP',
      description: 'Finish all routines in a guided multi-week series.',
      category: 'series',
    ),
    EligibleActivity(
      id: 'act_streak_3',
      title: '3-Day Active Streak',
      rewardRange: '25 TP',
      description: 'Log in and stay active 3 days in a row.',
      category: 'streak',
    ),
    EligibleActivity(
      id: 'act_streak_7',
      title: '7-Day Active Streak',
      rewardRange: '75 TP',
      description: 'Maintain consistency for a full week.',
      category: 'streak',
    ),
    EligibleActivity(
      id: 'act_milestone_30',
      title: '30-Day Milestone',
      rewardRange: '250 TP',
      description: 'Achieve a 30-day program milestone.',
      category: 'streak',
    ),
  ];

  /// Standard achievements list reflecting lifetime milestones.
  static List<RewardAchievement> defaultAchievements(int lifetimePoints) => [
    RewardAchievement(
      id: 'ach_first_steps',
      title: 'First Steps',
      description: 'Earn your first 25 Tribe Points.',
      rewardPoints: 25,
      isUnlocked: lifetimePoints >= 25,
      icon: 'star',
    ),
    RewardAchievement(
      id: 'ach_consistent',
      title: 'Consistent Explorer',
      description: 'Reach 200 lifetime Tribe Points and unlock Consistent tier.',
      rewardPoints: 50,
      isUnlocked: lifetimePoints >= 200,
      icon: 'shield',
    ),
    RewardAchievement(
      id: 'ach_achiever',
      title: 'Tribe Achiever',
      description: 'Amass 600 lifetime Tribe Points.',
      rewardPoints: 100,
      isUnlocked: lifetimePoints >= 600,
      icon: 'medal',
    ),
    RewardAchievement(
      id: 'ach_champion',
      title: 'Tribe Champion',
      description: 'Ascend to 1,500 lifetime Tribe Points.',
      rewardPoints: 200,
      isUnlocked: lifetimePoints >= 1500,
      icon: 'crown',
    ),
  ];
}
