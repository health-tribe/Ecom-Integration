import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/features/rewards/models/tribe_rewards_model.dart';
import 'package:health_tribe_app/features/rewards/services/tribe_rewards_service.dart';

@immutable
class PointAwardEvent {
  final int awardedPoints;
  final int previousBalance;
  final int newBalance;
  final String activityType;

  const PointAwardEvent({
    required this.awardedPoints,
    required this.previousBalance,
    required this.newBalance,
    required this.activityType,
  });
}

@immutable
class TribeRewardsState {
  final bool isLoading;
  final TribePointsSummary? summary;
  final String? error;
  final PointAwardEvent? unconsumedAward;
  final Set<String> pendingActivityIds;

  const TribeRewardsState({
    this.isLoading = false,
    this.summary,
    this.error,
    this.unconsumedAward,
    this.pendingActivityIds = const {},
  });

  bool isActivityPending(String activityId) =>
      pendingActivityIds.contains(activityId);

  TribeRewardsState copyWith({
    bool? isLoading,
    TribePointsSummary? summary,
    String? error,
    PointAwardEvent? unconsumedAward,
    Set<String>? pendingActivityIds,
    bool clearUnconsumedAward = false,
    bool clearError = false,
  }) {
    return TribeRewardsState(
      isLoading: isLoading ?? this.isLoading,
      summary: summary ?? this.summary,
      error: clearError ? null : (error ?? this.error),
      unconsumedAward: clearUnconsumedAward
          ? null
          : (unconsumedAward ?? this.unconsumedAward),
      pendingActivityIds: pendingActivityIds ?? this.pendingActivityIds,
    );
  }
}

class TribeRewardsNotifier extends StateNotifier<TribeRewardsState> {
  TribeRewardsNotifier({
    bool autoLoad = true,
    TribePointsSummary? initialSummary,
    bool? isLoading,
  }) : super(TribeRewardsState(
          isLoading: isLoading ?? (initialSummary == null),
          summary: initialSummary,
        )) {
    if (autoLoad && initialSummary == null) {
      loadSummary();
    }
  }

  /// Loads the authoritative rewards summary.
  Future<void> loadSummary({bool forceRefresh = false}) async {
    // If we already have a summary and not force refreshing, just show it
    if (state.summary != null && !forceRefresh) return;

    state = state.copyWith(isLoading: state.summary == null, clearError: true);

    try {
      final summary = await TribeRewardsService.getSummary(forceRefresh: forceRefresh);
      state = state.copyWith(
        isLoading: false,
        summary: summary ?? state.summary ?? TribePointsSummary.initial(),
        clearError: true,
      );
    } catch (e) {
      debugPrint('[TribeRewardsNotifier] Failed to load summary: $e');
      state = state.copyWith(
        isLoading: false,
        error: e.toString(),
        summary: state.summary ?? TribePointsSummary.initial(),
      );
    }
  }

  /// Records an authoritative activity completion reward.
  /// Triggered strictly after verification from trusted activity source.
  /// Enforces in-flight duplicate prevention and updates balance ONLY after server confirmation.
  Future<bool> recordActivityCompletion({
    required String activityType,
    required String activityId,
    required int points,
    String? title,
  }) async {
    // Prevent duplicate concurrent requests
    if (state.pendingActivityIds.contains(activityId)) {
      debugPrint(
        '[TribeRewardsNotifier] Activity $activityId claim already pending. Blocking duplicate submission.',
      );
      return false;
    }

    state = state.copyWith(
      pendingActivityIds: {...state.pendingActivityIds, activityId},
    );

    final previousBalance = state.summary?.availableBalance ?? 0;

    try {
      final freshSummary = await TribeRewardsService.claimActivityReward(
        activityType: activityType,
        activityId: activityId,
        points: points,
        title: title,
      );

      final updatedPending = Set<String>.from(state.pendingActivityIds)
        ..remove(activityId);

      if (freshSummary != null) {
        // Authoritative reward confirmed by backend!
        state = state.copyWith(
          summary: freshSummary,
          pendingActivityIds: updatedPending,
          unconsumedAward: PointAwardEvent(
            awardedPoints: points,
            previousBalance: previousBalance,
            newBalance: freshSummary.availableBalance,
            activityType: activityType,
          ),
        );
        return true;
      } else {
        // Backend not available (404/501), rejected, or timeout. Do NOT fake reward!
        state = state.copyWith(pendingActivityIds: updatedPending);
        return false;
      }
    } catch (e) {
      debugPrint('[TribeRewardsNotifier] Failed to record activity reward: $e');
      final updatedPending = Set<String>.from(state.pendingActivityIds)
        ..remove(activityId);
      state = state.copyWith(pendingActivityIds: updatedPending);
      return false;
    }
  }

  /// Redirects to authoritative [recordActivityCompletion] to guarantee
  /// duplicate protection, idempotency, and server authority.
  Future<bool> claimReward({
    required String activityType,
    required String activityId,
    required int points,
    required String title,
  }) async {
    return recordActivityCompletion(
      activityType: activityType,
      activityId: activityId,
      points: points,
      title: title,
    );
  }

  /// Consumes the award animation so it never replays on screen pop/push or rebuild.
  void consumeAwardAnimation() {
    if (state.unconsumedAward != null) {
      state = state.copyWith(clearUnconsumedAward: true);
    }
  }

  @visibleForTesting
  void setSummaryForTesting(TribePointsSummary summary) {
    state = state.copyWith(
      isLoading: false,
      summary: summary,
      clearError: true,
    );
  }

  @visibleForTesting
  void setAwardEventForTesting(PointAwardEvent event) {
    state = state.copyWith(unconsumedAward: event);
  }
}

final tribeRewardsProvider =
    StateNotifierProvider<TribeRewardsNotifier, TribeRewardsState>(
  (ref) => TribeRewardsNotifier(),
);
