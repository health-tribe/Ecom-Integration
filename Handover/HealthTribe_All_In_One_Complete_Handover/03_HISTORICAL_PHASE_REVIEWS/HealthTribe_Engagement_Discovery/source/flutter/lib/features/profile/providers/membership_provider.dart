import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/features/profile/domain/membership_state.dart';
import 'package:health_tribe_app/features/rewards/providers/tribe_rewards_provider.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Minimum lifetime points required to upgrade a claimed Silver membership to Gold.
const int kGoldMembershipPointsThreshold = 500;

/// Manages profile membership tier persistence, eligibility, and tasks.
class MembershipNotifier extends StateNotifier<ProfileMembershipState> {
  MembershipNotifier({
    String? userId,
    Future<bool> Function()? claimSilverOverride,
    bool autoLoad = true,
  }) : _userId = userId,
       _claimSilverOverride = claimSilverOverride,
       super(ProfileMembershipState(tasks: _buildTasks(), isLoaded: !autoLoad)) {
    if (autoLoad) {
      unawaited(loadSavedTier());
    }
  }

  final String? _userId;
  final Future<bool> Function()? _claimSilverOverride;
  bool _hasCompletedProfile = false;
  bool _hasLoggedMeal = false;
  bool _hasConnectedHealth = false;
  bool _hasJoinedMealChallenge = false;
  String? _mealChallengeId;

  String get _storageKey {
    final cleanId = _userId?.trim() ?? '';
    return cleanId.isEmpty
        ? 'profile_membership_tier'
        : 'profile_membership_tier_$cleanId';
  }

  Future<void> loadSavedTier() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_storageKey);
      final savedTier = switch (saved) {
        'silver' => ProfileMembershipTier.silver,
        'gold' => ProfileMembershipTier.gold,
        _ => ProfileMembershipTier.standard,
      };
      if (!mounted) return;
      state = state.copyWith(
        tier: _resolveTier(savedTier, state.lifetimePoints),
        isLoaded: true,
        hasSeenSilverInvite:
            state.hasSeenSilverInvite ||
            (prefs.getBool('${_storageKey}_invite_seen') ?? false),
      );
    } catch (_) {
      if (mounted) state = state.copyWith(isLoaded: true);
    }
  }

  Future<void> markSilverInviteSeen() async {
    if (state.hasSeenSilverInvite) return;
    state = state.copyWith(hasSeenSilverInvite: true);
    await _saveSetupFlag('invite_seen');
  }

  Future<void> _saveSetupFlag(String flag) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('${_storageKey}_$flag', true);
    } catch (_) {
      // The current setup session remains usable if preferences are unavailable.
    }
  }

  /// Updates points eligibility and task completion flags from live providers.
  void syncContext({
    int? lifetimePoints,
    bool? hasCompletedProfile,
    bool? hasLoggedMeal,
    bool? hasConnectedHealth,
    bool? hasJoinedMealChallenge,
    String? mealChallengeId,
  }) {
    final nextPoints = lifetimePoints ?? state.lifetimePoints;
    _hasCompletedProfile = hasCompletedProfile ?? _hasCompletedProfile;
    _hasLoggedMeal = hasLoggedMeal ?? _hasLoggedMeal;
    _hasConnectedHealth = hasConnectedHealth ?? _hasConnectedHealth;
    _hasJoinedMealChallenge =
        hasJoinedMealChallenge ?? _hasJoinedMealChallenge;
    if (mealChallengeId != null && mealChallengeId.isNotEmpty) {
      _mealChallengeId = mealChallengeId;
    }

    final resolvedTier = _resolveTier(state.tier, nextPoints);
    state = state.copyWith(
      tier: resolvedTier,
      lifetimePoints: nextPoints,
      tasks: _buildTasks(
        hasCompletedProfile: _hasCompletedProfile,
        hasLoggedMeal: _hasLoggedMeal,
        hasConnectedHealth: _hasConnectedHealth,
        hasJoinedMealChallenge: _hasJoinedMealChallenge,
        mealChallengeId: _mealChallengeId,
      ),
    );
  }

  /// Executes the Silver badge claim and persists the resolved tier on success.
  Future<bool> claimSilverBadge() async {
    if (!state.canClaimSilver) return false;
    state = state.copyWith(isClaiming: true);
    try {
      final succeeded = await (_claimSilverOverride?.call() ?? Future.value(true));
      if (!mounted) return false;
      if (!succeeded) {
        state = state.copyWith(isClaiming: false);
        return false;
      }

      final nextTier = _resolveTier(
        ProfileMembershipTier.silver,
        state.lifetimePoints,
      );
      await _persistTier(nextTier);
      if (!mounted) return false;
      state = state.copyWith(tier: nextTier, isClaiming: false);
      return true;
    } catch (_) {
      if (mounted) {
        state = state.copyWith(isClaiming: false);
      }
      return false;
    }
  }

  /// Sets and persists the membership tier directly for debug/QA testing.
  Future<void> setTierForTesting(ProfileMembershipTier tier) async {
    await _persistTier(tier);
    if (!mounted) return;
    state = state.copyWith(tier: tier, isClaiming: false);
  }

  ProfileMembershipTier _resolveTier(
    ProfileMembershipTier baseTier,
    int lifetimePoints,
  ) {
    if (baseTier == ProfileMembershipTier.standard) {
      return ProfileMembershipTier.standard;
    }
    if (baseTier == ProfileMembershipTier.gold ||
        lifetimePoints >= kGoldMembershipPointsThreshold) {
      return ProfileMembershipTier.gold;
    }
    return ProfileMembershipTier.silver;
  }

  Future<void> _persistTier(ProfileMembershipTier tier) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storageKey, tier.name);
    } catch (_) {
      // Ignore storage failures so the active session remains responsive.
    }
  }

  static List<MembershipRewardTask> _buildTasks({
    bool hasCompletedProfile = false,
    bool hasLoggedMeal = false,
    bool hasConnectedHealth = false,
    bool hasJoinedMealChallenge = false,
    String? mealChallengeId,
  }) {
    return [
      MembershipRewardTask(
        id: 'complete_profile',
        title: 'Complete your profile',
        rewardLabel: '+100 Silver Coins',
        actionLabel: hasCompletedProfile ? 'Completed' : 'Update',
        icon: Icons.person_outline,
        destination: MembershipTaskDestination.editProfile,
        isCompleted: hasCompletedProfile,
      ),
      MembershipRewardTask(
        id: 'log_first_meal',
        title: 'Log your first meal',
        rewardLabel: '+500 Silver Coins',
        actionLabel: hasLoggedMeal ? 'Completed' : 'Log meal',
        icon: Icons.restaurant_outlined,
        destination: MembershipTaskDestination.logMeal,
        isCompleted: hasLoggedMeal,
      ),
      MembershipRewardTask(
        id: 'connect_health',
        title: 'Connect your health app',
        rewardLabel: '+500 Silver Coins',
        actionLabel: hasConnectedHealth ? 'Connected' : 'Connect',
        icon: Icons.favorite_border,
        destination: MembershipTaskDestination.connectHealth,
        isCompleted: hasConnectedHealth,
      ),
      MembershipRewardTask(
        id: 'meal_challenge',
        title: 'Join the 7-day meal challenge',
        rewardLabel: '+100 Silver Coins',
        actionLabel: hasJoinedMealChallenge ? 'Joined' : 'View challenge',
        icon: Icons.flag_outlined,
        destination: MembershipTaskDestination.challenge,
        isCompleted: hasJoinedMealChallenge,
        challengeId: mealChallengeId,
      ),
    ];
  }
}

final profileMembershipProvider =
    StateNotifierProvider<MembershipNotifier, ProfileMembershipState>((ref) {
      final account = ref.watch(walletAccountProvider);
      final notifier = MembershipNotifier(userId: account, autoLoad: account != null);
      final initialPoints =
          ref.read(tribeRewardsProvider).summary?.lifetimePoints ?? 0;
      notifier.syncContext(lifetimePoints: initialPoints);
      ref.listen<TribeRewardsState>(tribeRewardsProvider, (_, next) {
        final points = next.summary?.lifetimePoints;
        if (points != null) {
          notifier.syncContext(lifetimePoints: points);
        }
      });
      return notifier;
    });
