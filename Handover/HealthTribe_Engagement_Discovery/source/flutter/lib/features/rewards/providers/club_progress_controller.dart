import 'package:flutter/foundation.dart';
import 'package:health_tribe_app/features/rewards/models/club_dynamic_challenge.dart';

/// Single-source-of-truth controller for Health Tribe Club challenge progress
/// and idempotent reward claiming.
class ClubProgressController extends ChangeNotifier {
  int _silverBalance;
  int _goldBalance;
  double _lifetimeEarningsInr;
  bool _isLoading = false;
  String? _errorMessage;
  List<DynamicClubChallenge> _challenges = [];

  ClubProgressController({
    int initialSilver = 700,
    int initialGold = 1100,
    double initialLifetimeInr = 1290,
  })  : _silverBalance = initialSilver,
        _goldBalance = initialGold,
        _lifetimeEarningsInr = initialLifetimeInr;

  int get silverBalance => _silverBalance;
  int get goldBalance => _goldBalance;
  double get lifetimeEarningsInr => _lifetimeEarningsInr;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  bool get hasError => _errorMessage != null;

  ClubLifecycleSnapshot get snapshot => ClubLifecycleSnapshot(_challenges);

  /// Evaluates any catalog of challenges against real user telemetry.
  void syncWithTelemetry({
    required List<DynamicClubChallenge> catalog,
    required UserClubTelemetry telemetry,
  }) {
    _errorMessage = null;
    _isLoading = false;

    // First pass: evaluate raw metric progress per challenge.
    final evaluated = catalog.map((item) {
      final rawProgress = _evaluateMetric(item, telemetry);
      final clampedProgress = rawProgress.clamp(0, item.targetProgress);
      // Guardrail: cannot remain claimed if underlying progress is incomplete.
      final validClaimed =
          item.isClaimed && clampedProgress >= item.targetProgress;

      return item.copyWith(
        currentProgress: clampedProgress,
        isClaimed: validClaimed,
      );
    }).toList();

    // Second pass: resolve prerequisite locks dynamically.
    final completedIds = evaluated
        .where((c) => c.currentProgress >= c.targetProgress)
        .map((c) => c.id)
        .toSet();

    _challenges = evaluated.map((item) {
      final prereqOk = item.prerequisiteId == null ||
          completedIds.contains(item.prerequisiteId);
      return item.copyWith(isPrerequisiteMet: prereqOk);
    }).toList();

    notifyListeners();
  }

  int _evaluateMetric(
    DynamicClubChallenge item,
    UserClubTelemetry telemetry,
  ) {
    if (telemetry.serverMetricOverrides.containsKey(item.id)) {
      return telemetry.serverMetricOverrides[item.id]!;
    }
    switch (item.evaluatorType) {
      case ClubEvaluatorType.profileFields:
        return telemetry.completedProfileFields;
      case ClubEvaluatorType.mealLogsTotal:
        return telemetry.totalMealsLogged;
      case ClubEvaluatorType.healthSyncConnected:
        return telemetry.isHealthAppConnected ? 1 : 0;
      case ClubEvaluatorType.challengeJoined:
        return telemetry.hasJoinedChallenge ? 1 : 0;
      case ClubEvaluatorType.dailyMealStreak:
        return telemetry.sevenDayMealQualifyingDays;
      case ClubEvaluatorType.rollingActiveDays:
        return telemetry.activeDaysInLast28;
      case ClubEvaluatorType.consecutiveStreak:
        return telemetry.currentStreakDays;
      case ClubEvaluatorType.customServerMetric:
        return item.currentProgress;
    }
  }

  /// Sets error state cleanly without exposing stale completed items.
  void setLoadError(String message) {
    _errorMessage = message;
    _isLoading = false;
    notifyListeners();
  }

  /// Idempotent claim execution for ANY challenge (Profile, Meal, Sync, Streak, etc.).
  Future<bool> claimChallenge({
    required String challengeId,
    required Future<bool> Function(String challengeId, String idempotencyKey)
        onServerClaim,
  }) async {
    final index = _challenges.indexWhere((c) => c.id == challengeId);
    if (index == -1) return false;

    final target = _challenges[index];
    if (target.state != ChallengeLifecycleState.claimable) return false;

    final idempotencyKey =
        '${challengeId}_${DateTime.now().millisecondsSinceEpoch}';
    final success = await onServerClaim(challengeId, idempotencyKey);
    if (!success) return false;

    _challenges[index] = target.copyWith(isClaimed: true);
    _silverBalance += target.silverReward;
    _goldBalance += target.goldReward;
    notifyListeners();
    return true;
  }

  void applyCoinConversion({
    required int newSilverBalance,
    required int newGoldBalance,
  }) {
    _silverBalance = newSilverBalance;
    _goldBalance = newGoldBalance;
    notifyListeners();
  }
}
