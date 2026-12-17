import 'package:flutter/material.dart';

/// Membership tiers for the authenticated user's profile.
enum ProfileMembershipTier {
  standard,
  silver,
  gold,
}

/// Destination types for membership onboarding / reward tasks.
enum MembershipTaskDestination {
  editProfile,
  logMeal,
  connectHealth,
  challenge,
}

/// Single task item rendered in the membership reward strip.
@immutable
class MembershipRewardTask {
  const MembershipRewardTask({
    required this.id,
    required this.title,
    required this.rewardLabel,
    required this.actionLabel,
    required this.icon,
    required this.destination,
    this.isCompleted = false,
    this.challengeId,
  });

  final String id;
  final String title;
  final String rewardLabel;
  final String actionLabel;
  final IconData icon;
  final MembershipTaskDestination destination;
  final bool isCompleted;
  final String? challengeId;

  MembershipRewardTask copyWith({
    bool? isCompleted,
    String? challengeId,
  }) {
    return MembershipRewardTask(
      id: id,
      title: title,
      rewardLabel: rewardLabel,
      actionLabel: actionLabel,
      icon: icon,
      destination: destination,
      isCompleted: isCompleted ?? this.isCompleted,
      challengeId: challengeId ?? this.challengeId,
    );
  }
}

/// Authoritative profile membership state exposed to UI widgets.
@immutable
class ProfileMembershipState {
  const ProfileMembershipState({
    this.tier = ProfileMembershipTier.standard,
    this.isClaiming = false,
    this.lifetimePoints = 0,
    this.tasks = const [],
    this.isLoaded = true,
    this.hasSeenSilverInvite = false,
  });

  final ProfileMembershipTier tier;
  final bool isClaiming;
  final int lifetimePoints;
  final List<MembershipRewardTask> tasks;

  final bool isLoaded;
  final bool hasSeenSilverInvite;

  bool get isClaimed => tier != ProfileMembershipTier.standard;
  int get completedTaskCount => tasks.where((task) => task.isCompleted).length;
  bool get canClaimSilver => isLoaded && !isClaimed && !isClaiming;

  String get badgeLabel => switch (tier) {
    ProfileMembershipTier.standard => 'Basic Membership',
    ProfileMembershipTier.silver => 'Basic Membership',
    ProfileMembershipTier.gold => 'Earned',
  };

  ProfileMembershipState copyWith({
    ProfileMembershipTier? tier,
    bool? isClaiming,
    int? lifetimePoints,
    List<MembershipRewardTask>? tasks,
    bool? isLoaded,
    bool? hasSeenSilverInvite,
  }) {
    return ProfileMembershipState(
      tier: tier ?? this.tier,
      isClaiming: isClaiming ?? this.isClaiming,
      lifetimePoints: lifetimePoints ?? this.lifetimePoints,
      tasks: tasks ?? this.tasks,
      isLoaded: isLoaded ?? this.isLoaded,
      hasSeenSilverInvite: hasSeenSilverInvite ?? this.hasSeenSilverInvite,
    );
  }
}

/// Centralized visual tokens for each [ProfileMembershipTier].
@immutable
class MembershipStyle {
  const MembershipStyle({
    required this.tier,
    required this.scaffoldBackground,
    required this.foregroundColor,
    required this.badgeGradient,
    required this.tabBarBackground,
    this.outerRimGradient,
    this.headerGradient,
    this.badgeBorderColor,
    this.badgeShadows = const [],
    this.useBadgeHighlight = false,
    this.useBrushedGoldPainter = false,
  });

  final ProfileMembershipTier tier;
  final Color scaffoldBackground;
  final Color foregroundColor;
  final LinearGradient? outerRimGradient;
  final LinearGradient? headerGradient;
  final LinearGradient badgeGradient;
  final Color? badgeBorderColor;
  final List<BoxShadow> badgeShadows;
  final bool useBadgeHighlight;
  final Color tabBarBackground;
  final bool useBrushedGoldPainter;

  static const Color charcoal = Color(0xFF303030);
  static const Color goldLight = Color(0xFFFEF8DE);
  static const Color goldEdge = Color(0xFFEAC666);

  static const LinearGradient silverCardGradient = LinearGradient(
    begin: Alignment(-1, -0.55),
    end: Alignment(1, 0.55),
    colors: [
      Color(0xFFA1A3A6),
      Color(0xFFE3E5E9),
      Color(0xFFFCFEFF),
      Color(0xFFD1D3D7),
      Color(0xFFECEEEF),
      Color(0xFFCCCED2),
    ],
    stops: [0, 0.28, 0.41, 0.64, 0.82, 1],
  );

  static const LinearGradient goldSurfaceGradient = LinearGradient(
    begin: Alignment(-1, -0.5),
    end: Alignment(1, 0.5),
    colors: [
      Color(0xFFB69E72),
      Color(0xFFD9C8A2),
      goldLight,
      Color(0xFFC6AF82),
      Color(0xFFDFCEAA),
    ],
    stops: [0, 0.22, 0.49, 0.76, 1],
  );

  static const LinearGradient goldInsetGradient = LinearGradient(
    colors: [Color(0xFFA18559), goldLight, Color(0xFFAD9066)],
    stops: [0, 0.48, 1],
  );

  static const LinearGradient goldRimGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [goldLight, goldEdge, goldLight, Color(0xFF9E7C44)],
    stops: [0, 0.4, 0.7, 1],
  );

  static const LinearGradient _silverBadgeGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color(0xFFFCFEFF),
      Color(0xFFE3E5E9),
      Color(0xFFA1A3A6),
      Color(0xFFCCCED2),
    ],
    stops: [0, 0.42, 0.85, 1],
  );

  static const LinearGradient _silverMembershipPillGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color(0xFFFCFEFF),
      Color(0xFFE3E5E9),
      Color(0xFFA1A3A6),
    ],
    stops: [0, 0.54, 1],
  );

  static const LinearGradient _earnedPillGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Colors.white,
      Color(0xFFF7FAFF),
      Color(0xFFDBE3ED),
      Color(0xFFBDC0C6),
      Color(0xFFE5EBF2),
    ],
    stops: [0, 0.23, 0.57, 0.82, 1],
  );

  factory MembershipStyle.forTier(ProfileMembershipTier tier) {
    return switch (tier) {
      ProfileMembershipTier.standard => const MembershipStyle(
        tier: ProfileMembershipTier.standard,
        scaffoldBackground: Color(0xFFF9F9F9),
        foregroundColor: Color(0xFF24282D),
        badgeGradient: _silverBadgeGradient,
        tabBarBackground: Colors.transparent,
      ),
      ProfileMembershipTier.silver => const MembershipStyle(
        tier: ProfileMembershipTier.silver,
        scaffoldBackground: Color(0xFFF7F7F8),
        foregroundColor: charcoal,
        outerRimGradient: silverCardGradient,
        headerGradient: silverCardGradient,
        badgeGradient: _silverMembershipPillGradient,
        badgeBorderColor: Colors.white,
        tabBarBackground: Colors.transparent,
      ),
      ProfileMembershipTier.gold => const MembershipStyle(
        tier: ProfileMembershipTier.gold,
        scaffoldBackground: Color(0xFFF7F7F8),
        foregroundColor: charcoal,
        outerRimGradient: goldRimGradient,
        headerGradient: goldSurfaceGradient,
        badgeGradient: _earnedPillGradient,
        badgeBorderColor: Colors.white,
        badgeShadows: [
          BoxShadow(color: Color(0x550F172A), offset: Offset(0, 2)),
          BoxShadow(
            color: Color(0x260F172A),
            blurRadius: 6,
            offset: Offset(0, 4),
          ),
        ],
        useBadgeHighlight: true,
        tabBarBackground: Color(0xFFF1E3C9),
        useBrushedGoldPainter: true,
      ),
    };
  }
}
