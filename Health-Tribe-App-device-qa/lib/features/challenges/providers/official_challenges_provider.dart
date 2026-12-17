import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/services/activity_steps_service.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_models.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_overview.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';

enum ChallengePendingSyncStatus {
  none,
  syncing,
}

String _widgetSelectionKey(String account) =>
    'android_challenge_widget_selection_v1_$account';

final widgetChallengeSelectionProvider =
    FutureProvider.family<String?, String>((ref, account) async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getString(_widgetSelectionKey(account));
});

class OfficialChallengesState {
  final bool isAuthenticated;
  final String? accountId;
  final int sessionEpoch;
  final Map<String, OfficialChallengeOverview> overviews;
  final Map<String, OfficialChallengeProgress> progresses;
  final Map<String, OfficialChallengeRewards> rewards;
  final List<OfficialChallengeEnrollment> enrollments;
  final Set<String> loadingOverviewIds;
  final Set<String> mutatingIds;
  final Map<String, ChallengePendingSyncStatus> pendingSyncByChallengeId;
  final Set<String> unchangedSyncChallengeIds;

  const OfficialChallengesState({
    this.isAuthenticated = false,
    this.accountId,
    this.sessionEpoch = 0,
    this.overviews = const {},
    this.progresses = const {},
    this.rewards = const {},
    this.enrollments = const [],
    this.loadingOverviewIds = const {},
    this.mutatingIds = const {},
    this.pendingSyncByChallengeId = const {},
    this.unchangedSyncChallengeIds = const {},
  });

  OfficialChallengeOverview? overviewFor(String challengeId) =>
      overviews[challengeId.trim()];

  OfficialChallengeProgress? progressFor(String challengeId) =>
      progresses[challengeId.trim()];

  OfficialChallengeRewards? rewardsFor(String challengeId) =>
      rewards[challengeId.trim()];

  bool isLoadingOverview(String challengeId) =>
      loadingOverviewIds.contains(challengeId.trim());

  bool isMutating(String challengeId) =>
      mutatingIds.contains(challengeId.trim());

  ChallengePendingSyncStatus pendingSyncFor(String challengeId) =>
      pendingSyncByChallengeId[challengeId.trim()] ??
      ChallengePendingSyncStatus.none;

  bool isSyncUnchanged(String challengeId) =>
      unchangedSyncChallengeIds.contains(challengeId.trim());

  bool isJoined(String challengeId) {
    final cleanId = challengeId.trim();
    final overview = overviews[cleanId];
    if (overview?.isJoined != null) return overview!.isJoined!;
    return enrollments.any((e) => e.challengeId == cleanId && e.isActive);
  }

  OfficialChallengesState copyWith({
    bool? isAuthenticated,
    String? accountId,
    bool clearAccountId = false,
    int? sessionEpoch,
    Map<String, OfficialChallengeOverview>? overviews,
    Map<String, OfficialChallengeProgress>? progresses,
    Map<String, OfficialChallengeRewards>? rewards,
    List<OfficialChallengeEnrollment>? enrollments,
    Set<String>? loadingOverviewIds,
    Set<String>? mutatingIds,
    Map<String, ChallengePendingSyncStatus>? pendingSyncByChallengeId,
    Set<String>? unchangedSyncChallengeIds,
  }) {
    return OfficialChallengesState(
      isAuthenticated: isAuthenticated ?? this.isAuthenticated,
      accountId: clearAccountId ? null : (accountId ?? this.accountId),
      sessionEpoch: sessionEpoch ?? this.sessionEpoch,
      overviews: overviews ?? this.overviews,
      progresses: progresses ?? this.progresses,
      rewards: rewards ?? this.rewards,
      enrollments: enrollments ?? this.enrollments,
      loadingOverviewIds: loadingOverviewIds ?? this.loadingOverviewIds,
      mutatingIds: mutatingIds ?? this.mutatingIds,
      pendingSyncByChallengeId:
          pendingSyncByChallengeId ?? this.pendingSyncByChallengeId,
      unchangedSyncChallengeIds:
          unchangedSyncChallengeIds ?? this.unchangedSyncChallengeIds,
    );
  }
}

class OfficialChallengesNotifier extends StateNotifier<OfficialChallengesState> {
  final OfficialChallengesService _service;
  final Ref? _ref;

  int _sessionEpoch = 0;
  bool _authGateActive = false;
  bool _isAuthenticated = false;
  String? _accountId;

  final Map<String, Future<void>> _challengeQueues = {};
  final Map<String, int> _mutationSeq = {};
  final Map<String, int> _overviewRefreshSeq = {};
  final Map<String, int> _progressRefreshSeq = {};
  final Map<String, int> _rewardsRefreshSeq = {};
  final Set<String> _knownActiveOfficialIds = {};
  int _enrollmentsRefreshSeq = 0;

  OfficialChallengesNotifier({
    OfficialChallengesService? service,
    Ref? ref,
  })  : _service = service ?? OfficialChallengesService.instance,
        _ref = ref,
        super(const OfficialChallengesState());

  bool get _canAccessPersonalized {
    if (!_authGateActive) return true;
    return _isAuthenticated && _accountId != null && _accountId!.isNotEmpty;
  }

  bool _isSameSession(int epoch, String? accountId) {
    if (!mounted) return false;
    if (_sessionEpoch != epoch || _accountId != accountId) return false;
    if (_authGateActive &&
        (!_isAuthenticated || accountId == null || accountId.isEmpty)) {
      return false;
    }
    return true;
  }

  void setAuthState({
    required bool isAuthenticated,
    String? accountId,
  }) {
    _authGateActive = true;
    final normalized = accountId?.trim();
    final nextAccount =
        (isAuthenticated && normalized != null && normalized.isNotEmpty)
            ? normalized
            : null;
    _sessionEpoch++;
    _isAuthenticated = nextAccount != null;
    _accountId = nextAccount;
    _challengeQueues.clear();
    _mutationSeq.clear();
    _overviewRefreshSeq.clear();
    _progressRefreshSeq.clear();
    _rewardsRefreshSeq.clear();
    _knownActiveOfficialIds.clear();
    _enrollmentsRefreshSeq++;

    _service.setAuthState(
      isAuthenticated: _isAuthenticated,
      accountId: nextAccount,
    );

    if (mounted) {
      state = OfficialChallengesState(
        isAuthenticated: _isAuthenticated,
        accountId: nextAccount,
        sessionEpoch: _sessionEpoch,
      );
    }
  }

  Future<T> _enqueueForChallenge<T>(
    String cleanId,
    Future<T> Function() action,
  ) {
    final previous = _challengeQueues[cleanId];
    final completer = Completer<void>();
    final nextQueue = completer.future;
    _challengeQueues[cleanId] = nextQueue;

    Future<T> run() async {
      if (previous != null) {
        try {
          await previous;
        } catch (_) {}
      }
      try {
        return await action();
      } finally {
        if (identical(_challengeQueues[cleanId], nextQueue)) {
          _challengeQueues.remove(cleanId);
        }
        completer.complete();
      }
    }

    return run();
  }

  void seedFromServiceCache(String challengeId) {
    final cleanId = challengeId.trim();
    if (!OfficialChallengesService.isValidUuid(cleanId) ||
        !_canAccessPersonalized) {
      return;
    }
    final cachedOverview = _service.getCachedOverview(cleanId);
    final cachedProgress = _service.getCachedProgress(cleanId);
    final cachedRewards = _service.getCachedRewards(cleanId);
    if (cachedOverview == null &&
        cachedProgress == null &&
        cachedRewards == null) {
      return;
    }
    state = state.copyWith(
      overviews: cachedOverview != null
          ? {...state.overviews, cleanId: cachedOverview}
          : null,
      progresses: cachedProgress != null
          ? {...state.progresses, cleanId: cachedProgress}
          : null,
      rewards: cachedRewards != null
          ? {...state.rewards, cleanId: cachedRewards}
          : null,
    );
  }

  Future<OfficialChallengeOverview?> loadOverview(
    String challengeId, {
    bool forceRefresh = false,
  }) async {
    final cleanId = challengeId.trim();
    if (!OfficialChallengesService.isValidUuid(cleanId) ||
        !_canAccessPersonalized) {
      return null;
    }

    final capturedEpoch = _sessionEpoch;
    final capturedAccount = _accountId;
    final capturedMutationSeq = _mutationSeq[cleanId] ?? 0;
    final refreshSeq = (_overviewRefreshSeq[cleanId] ?? 0) + 1;
    _overviewRefreshSeq[cleanId] = refreshSeq;

    if (mounted) {
      state = state.copyWith(
        loadingOverviewIds: {...state.loadingOverviewIds, cleanId},
      );
    }

    bool shouldCommit() =>
        _isSameSession(capturedEpoch, capturedAccount) &&
        (_mutationSeq[cleanId] ?? 0) == capturedMutationSeq &&
        (_overviewRefreshSeq[cleanId] ?? 0) == refreshSeq;

    try {
      final overview = await _service.fetchOverview(
        cleanId,
        forceRefresh: forceRefresh,
        shouldCommit: shouldCommit,
      );
      if (!shouldCommit()) return null;

      if (overview != null) {
        state = state.copyWith(
          overviews: {...state.overviews, cleanId: overview},
        );
      }
      return overview;
    } finally {
      if (_isSameSession(capturedEpoch, capturedAccount) &&
          (_overviewRefreshSeq[cleanId] ?? 0) == refreshSeq) {
        final nextLoading = Set<String>.from(state.loadingOverviewIds)
          ..remove(cleanId);
        state = state.copyWith(loadingOverviewIds: nextLoading);
      }
    }
  }

  Future<OfficialChallengeProgress?> loadProgress(
    String challengeId, {
    bool forceRefresh = false,
  }) async {
    final cleanId = challengeId.trim();
    if (!OfficialChallengesService.isValidUuid(cleanId) ||
        !_canAccessPersonalized) {
      return null;
    }

    final capturedEpoch = _sessionEpoch;
    final capturedAccount = _accountId;
    final capturedMutationSeq = _mutationSeq[cleanId] ?? 0;
    final refreshSeq = (_progressRefreshSeq[cleanId] ?? 0) + 1;
    _progressRefreshSeq[cleanId] = refreshSeq;

    bool shouldCommit() =>
        _isSameSession(capturedEpoch, capturedAccount) &&
        (_mutationSeq[cleanId] ?? 0) == capturedMutationSeq &&
        (_progressRefreshSeq[cleanId] ?? 0) == refreshSeq;

    final progress = await _service.fetchProgress(
      cleanId,
      forceRefresh: forceRefresh,
      shouldCommit: shouldCommit,
    );
    if (!shouldCommit()) return null;

    if (progress != null) {
      final prev = state.progresses[cleanId];
      final advanced = prev == null ||
          progress.completedDays > prev.completedDays ||
          progress.progressPercentage > prev.progressPercentage ||
          (progress.currentDayProgress?.isCompleted ?? false) ||
          progress.isCompleted;
      Set<String>? nextUnchanged;
      if (advanced && state.unchangedSyncChallengeIds.contains(cleanId)) {
        nextUnchanged = Set<String>.from(state.unchangedSyncChallengeIds)
          ..remove(cleanId);
      }
      state = state.copyWith(
        progresses: {...state.progresses, cleanId: progress},
        unchangedSyncChallengeIds: nextUnchanged,
      );
    }
    return progress;
  }

  Future<OfficialChallengeRewards?> loadRewards(
    String challengeId, {
    bool forceRefresh = false,
    bool requireFresh = false,
  }) async {
    final cleanId = challengeId.trim();
    if (!OfficialChallengesService.isValidUuid(cleanId) ||
        !_canAccessPersonalized) {
      return null;
    }

    final capturedEpoch = _sessionEpoch;
    final capturedAccount = _accountId;
    final capturedMutationSeq = _mutationSeq[cleanId] ?? 0;
    final refreshSeq = (_rewardsRefreshSeq[cleanId] ?? 0) + 1;
    _rewardsRefreshSeq[cleanId] = refreshSeq;

    bool shouldCommit() =>
        _isSameSession(capturedEpoch, capturedAccount) &&
        (_mutationSeq[cleanId] ?? 0) == capturedMutationSeq &&
        (_rewardsRefreshSeq[cleanId] ?? 0) == refreshSeq;

    final rewards = await _service.fetchRewards(
      cleanId,
      forceRefresh: forceRefresh,
      requireFresh: requireFresh,
      shouldCommit: shouldCommit,
    );
    if (!shouldCommit()) return null;

    if (rewards != null) {
      state = state.copyWith(
        rewards: {...state.rewards, cleanId: rewards},
      );
    }
    return rewards;
  }

  Future<void> refreshHubData(String challengeId) async {
    final cleanId = challengeId.trim();
    if (!OfficialChallengesService.isValidUuid(cleanId) ||
        !_canAccessPersonalized) {
      return;
    }
    await Future.wait([
      loadProgress(cleanId, forceRefresh: true),
      loadRewards(cleanId, forceRefresh: true),
    ]);
  }

  Future<List<OfficialChallengeEnrollment>> loadEnrollments({
    bool forceRefresh = false,
  }) async {
    if (!_canAccessPersonalized) return const [];
    final capturedEpoch = _sessionEpoch;
    final capturedAccount = _accountId;
    final refreshSeq = ++_enrollmentsRefreshSeq;

    final list = await _service.fetchEnrollments(forceRefresh: forceRefresh);
    if (!_isSameSession(capturedEpoch, capturedAccount) ||
        _enrollmentsRefreshSeq != refreshSeq) {
      return const [];
    }
    state = state.copyWith(enrollments: list);
    return list;
  }

  Future<OfficialChallengeJoinResult> joinChallenge(String challengeId) {
    final cleanId = challengeId.trim();
    if (!_canAccessPersonalized) {
      return Future.value(
        OfficialChallengeJoinResult(
          success: false,
          challengeId: cleanId,
          errorMessage: 'Authentication required',
        ),
      );
    }
    if (!OfficialChallengesService.isValidUuid(cleanId)) {
      return Future.value(
        OfficialChallengeJoinResult(
          success: false,
          challengeId: cleanId,
          errorMessage: 'Invalid challenge ID',
        ),
      );
    }

    return _enqueueForChallenge(cleanId, () async {
      final capturedEpoch = _sessionEpoch;
      final capturedAccount = _accountId;
      if (!_isSameSession(capturedEpoch, capturedAccount)) {
        return OfficialChallengeJoinResult(
          success: false,
          challengeId: cleanId,
          errorMessage: 'Session changed',
        );
      }

      _mutationSeq[cleanId] = (_mutationSeq[cleanId] ?? 0) + 1;
      state = state.copyWith(mutatingIds: {...state.mutatingIds, cleanId});

      try {
        final result = await _service.joinOfficialChallenge(cleanId);
        if (!_isSameSession(capturedEpoch, capturedAccount)) {
          return OfficialChallengeJoinResult(
            success: false,
            challengeId: cleanId,
            errorMessage: 'Session changed',
          );
        }

        if (result.success) {
          if (capturedAccount != null && capturedAccount.isNotEmpty) {
            try {
              final prefs = await SharedPreferences.getInstance();
              if (_isSameSession(capturedEpoch, capturedAccount)) {
                await prefs.setString(_widgetSelectionKey(capturedAccount), cleanId);
                if (_isSameSession(capturedEpoch, capturedAccount)) {
                  _ref?.invalidate(widgetChallengeSelectionProvider(capturedAccount));
                }
              }
            } catch (error) {
              debugPrint('Could not save challenge widget selection: $error');
            }
          }
          _mutationSeq[cleanId] = (_mutationSeq[cleanId] ?? 0) + 1;
          final existingOverview = _service.getCachedOverview(cleanId) ??
              state.overviews[cleanId];
          if (existingOverview != null) {
            state = state.copyWith(
              overviews: {
                ...state.overviews,
                cleanId: existingOverview,
              },
            );
          }
          // Reconcile authoritative progress and rewards (and overview if missing) from server.
          await Future.wait([
            if (existingOverview == null) loadOverview(cleanId, forceRefresh: true),
            loadProgress(cleanId, forceRefresh: true),
            loadRewards(cleanId, forceRefresh: true),
          ]);
        } else if (result.isConflict) {
          await loadOverview(cleanId, forceRefresh: true);
        }

        return result;
      } finally {
        if (_isSameSession(capturedEpoch, capturedAccount)) {
          final nextMutating = Set<String>.from(state.mutatingIds)
            ..remove(cleanId);
          state = state.copyWith(mutatingIds: nextMutating);
        }
      }
    });
  }

  Future<OfficialChallengeQuitResult> quitChallenge(String challengeId) {
    final cleanId = challengeId.trim();
    if (!_canAccessPersonalized) {
      return Future.value(
        OfficialChallengeQuitResult(
          success: false,
          challengeId: cleanId,
          errorMessage: 'Authentication required',
        ),
      );
    }
    if (!OfficialChallengesService.isValidUuid(cleanId)) {
      return Future.value(
        OfficialChallengeQuitResult(
          success: false,
          challengeId: cleanId,
          errorMessage: 'Invalid challenge ID',
        ),
      );
    }

    return _enqueueForChallenge(cleanId, () async {
      final capturedEpoch = _sessionEpoch;
      final capturedAccount = _accountId;
      if (!_isSameSession(capturedEpoch, capturedAccount)) {
        return OfficialChallengeQuitResult(
          success: false,
          challengeId: cleanId,
          errorMessage: 'Session changed',
        );
      }

      _mutationSeq[cleanId] = (_mutationSeq[cleanId] ?? 0) + 1;
      state = state.copyWith(mutatingIds: {...state.mutatingIds, cleanId});

      try {
        final result = await _service.quitOfficialChallenge(cleanId);
        if (!_isSameSession(capturedEpoch, capturedAccount)) {
          return OfficialChallengeQuitResult(
            success: false,
            challengeId: cleanId,
            errorMessage: 'Session changed',
          );
        }

        if (result.success) {
          _mutationSeq[cleanId] = (_mutationSeq[cleanId] ?? 0) + 1;
          final nextProgresses =
              Map<String, OfficialChallengeProgress>.from(state.progresses)
                ..remove(cleanId);
          final nextRewards =
              Map<String, OfficialChallengeRewards>.from(state.rewards)
                ..remove(cleanId);
          final nextPending = Map<String, ChallengePendingSyncStatus>.from(
            state.pendingSyncByChallengeId,
          )..remove(cleanId);
          final nextEnrollments = state.enrollments
              .where((e) => e.challengeId != cleanId)
              .toList(growable: false);

          final updatedOverview = _service.getCachedOverview(cleanId) ??
              state.overviews[cleanId]?.copyWith(
                enrollmentStatus: result.status ?? 'ABORTED',
                isJoined: false,
              );

          state = state.copyWith(
            overviews: updatedOverview != null
                ? {...state.overviews, cleanId: updatedOverview}
                : null,
            progresses: nextProgresses,
            rewards: nextRewards,
            enrollments: nextEnrollments,
            pendingSyncByChallengeId: nextPending,
          );

          // Defensively clean up any legacy shadow v1 enrollment for this UUID.
          if (_ref != null) {
            try {
              final coordinator = _ref.read(challengesCoordinatorProvider);
              if (coordinator.isEnrolled(cleanId)) {
                await coordinator.leaveChallenge(cleanId);
              }
            } catch (_) {}
          }

          if (updatedOverview == null) {
            await loadOverview(cleanId, forceRefresh: true);
          }
        }

        return result;
      } finally {
        if (_isSameSession(capturedEpoch, capturedAccount)) {
          final nextMutating = Set<String>.from(state.mutatingIds)
            ..remove(cleanId);
          state = state.copyWith(mutatingIds: nextMutating);
        }
      }
    });
  }

  Future<OfficialChallengeProgress?> submitManualCheckIn(
    String challengeId, {
    String? activityCode,
    String? notes,
  }) {
    final cleanId = challengeId.trim();
    if (!_canAccessPersonalized ||
        !OfficialChallengesService.isValidUuid(cleanId)) {
      return Future.value(null);
    }

    return _enqueueForChallenge(cleanId, () async {
      final capturedEpoch = _sessionEpoch;
      final capturedAccount = _accountId;
      if (!_isSameSession(capturedEpoch, capturedAccount)) return null;

      _mutationSeq[cleanId] = (_mutationSeq[cleanId] ?? 0) + 1;
      state = state.copyWith(mutatingIds: {...state.mutatingIds, cleanId});

      try {
        await _service.submitManualCheckIn(
          cleanId,
          activityCode: activityCode,
          notes: notes,
        );
        if (!_isSameSession(capturedEpoch, capturedAccount)) return null;
        _mutationSeq[cleanId] = (_mutationSeq[cleanId] ?? 0) + 1;

        final results = await Future.wait<dynamic>([
          loadProgress(cleanId, forceRefresh: true),
          loadRewards(cleanId, forceRefresh: true),
        ]);
        return results[0] as OfficialChallengeProgress?;
      } finally {
        if (_isSameSession(capturedEpoch, capturedAccount)) {
          final nextMutating = Set<String>.from(state.mutatingIds)
            ..remove(cleanId);
          state = state.copyWith(mutatingIds: nextMutating);
        }
      }
    });
  }

  /// Registers active joined official challenge IDs discovered from catalog/overview
  /// sources so activity sync refreshes all active official challenges without
  /// introducing a circular provider dependency.
  void registerActiveOfficialIds(Iterable<String> challengeIds) {
    if (!_canAccessPersonalized) return;
    _knownActiveOfficialIds
      ..clear()
      ..addAll(
        challengeIds
            .map((id) => id.trim())
            .where(OfficialChallengesService.isValidUuid),
      );
  }

  int? _currentDioEpoch() {
    try {
      return DioClient.instance.sessionEpoch;
    } catch (_) {
      return null;
    }
  }

  /// Bounded refresh after a meal save or step sync succeeds.
  /// Shows a temporary checking state ([ChallengePendingSyncStatus.syncing])
  /// during the bounded window, then always clears the busy state when the
  /// window ends even if progress is unchanged.
  Future<void> refreshAfterActivitySync({
    String? challengeId,
    String? expectedAccountId,
    int? expectedDioEpoch,
    Duration retryDelay = const Duration(milliseconds: 350),
    int maxAttempts = 3,
  }) async {
    if (!mounted || !_canAccessPersonalized) return;
    if (expectedAccountId != null && _accountId != expectedAccountId) return;
    if (expectedDioEpoch != null && _currentDioEpoch() != expectedDioEpoch) {
      return;
    }
    final capturedEpoch = _sessionEpoch;
    final capturedAccount = _accountId;

    bool isStillValidSession() =>
        _isSameSession(capturedEpoch, capturedAccount) &&
        (expectedAccountId == null || _accountId == expectedAccountId) &&
        (expectedDioEpoch == null || _currentDioEpoch() == expectedDioEpoch);

    final targetIds = <String>{
      if (challengeId != null &&
          OfficialChallengesService.isValidUuid(challengeId))
        challengeId.trim(),
      ...state.progresses.keys,
      ...state.rewards.keys,
      ...state.enrollments.where((e) => e.isActive).map((e) => e.challengeId),
      ...state.overviews.entries
          .where((e) => e.value.isJoined == true)
          .map((e) => e.key),
      ..._knownActiveOfficialIds,
    };
    if (targetIds.isEmpty) {
      await _service.refreshActiveProgresses();
      return;
    }

    final baseline = <String, ({int completedDays, double pct, bool alreadyCompleted})>{
      for (final id in targetIds)
        id: (
          completedDays: state.progresses[id]?.completedDays ?? 0,
          pct: (state.progresses[id]?.progressPercentage ?? 0.0).toDouble(),
          alreadyCompleted: (state.progresses[id]?.isCompleted ?? false) ||
              (state.progresses[id]?.currentDayProgress?.isCompleted ?? false),
        ),
    };

    final clearedUnchanged = Set<String>.from(state.unchangedSyncChallengeIds)
      ..removeAll(targetIds);

    state = state.copyWith(
      pendingSyncByChallengeId: {
        ...state.pendingSyncByChallengeId,
        for (final id in targetIds) id: ChallengePendingSyncStatus.syncing,
      },
      unchangedSyncChallengeIds: clearedUnchanged,
    );

    final confirmedIds = <String>{};

    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (!isStillValidSession()) return;
      final remaining = targetIds.difference(confirmedIds);
      if (remaining.isEmpty) break;

      await Future.wait([
        for (final id in remaining) ...[
          loadProgress(id, forceRefresh: true),
          loadRewards(id, forceRefresh: true),
        ],
      ]);

      if (!isStillValidSession()) return;

      for (final id in remaining) {
        final next = state.progresses[id];
        final prev = baseline[id]!;
        if (next != null &&
            (prev.alreadyCompleted ||
                next.completedDays > prev.completedDays ||
                next.progressPercentage > prev.pct ||
                (next.currentDayProgress?.isCompleted ?? false) ||
                next.isCompleted)) {
          confirmedIds.add(id);
        }
      }

      if (confirmedIds.length == targetIds.length) break;
      if (attempt + 1 < maxAttempts) {
        await Future<void>.delayed(retryDelay);
      }
    }

    if (!isStillValidSession()) return;

    final nextPending = Map<String, ChallengePendingSyncStatus>.from(
      state.pendingSyncByChallengeId,
    );
    final nextUnchanged = Set<String>.from(state.unchangedSyncChallengeIds);
    for (final id in targetIds) {
      nextPending[id] = ChallengePendingSyncStatus.none;
      if (confirmedIds.contains(id)) {
        nextUnchanged.remove(id);
      } else {
        nextUnchanged.add(id);
      }
    }
    state = state.copyWith(
      pendingSyncByChallengeId: nextPending,
      unchangedSyncChallengeIds: nextUnchanged,
    );
  }
}

final officialChallengesProvider =
    StateNotifierProvider<OfficialChallengesNotifier, OfficialChallengesState>(
  (ref) {
    final notifier = OfficialChallengesNotifier(ref: ref);
    Future<void> hook({
      String? expectedAccountId,
      int? expectedDioEpoch,
    }) {
      if (!notifier.mounted) return Future<void>.value();
      return notifier.refreshAfterActivitySync(
        expectedAccountId: expectedAccountId,
        expectedDioEpoch: expectedDioEpoch,
      );
    }
    NutritionService.officialProgressRefreshHook = hook;
    ActivityStepsService.instance.officialProgressRefreshHook = hook;
    ref.onDispose(() {
      if (identical(NutritionService.officialProgressRefreshHook, hook)) {
        NutritionService.officialProgressRefreshHook = null;
      }
      if (identical(
        ActivityStepsService.instance.officialProgressRefreshHook,
        hook,
      )) {
        ActivityStepsService.instance.officialProgressRefreshHook = null;
      }
    });
    return notifier;
  },
);
