import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/connectivity_monitor.dart';
import '../../../core/services/engagement/engagement_hooks.dart';
import '../services/run_challenge_store.dart';
import '../services/running_repository.dart';

enum RunningSyncTrigger {
  appStartup,
  appResumed,
  connectivityRestored,
  authRestored,
  runCompleted,
  challengePageOpened,
  manual,
  scheduledRetry,
}

enum RunningSyncPhase {
  idle,
  waitingForInternet,
  syncing,
  waitingForRetry,
  authRequired,
  synced,
  validationPending,
  rejected,
  retryRequired,
}

class RunningSyncStatus {
  const RunningSyncStatus({
    this.phase = RunningSyncPhase.idle,
    this.pendingCount = 0,
    this.syncedCount = 0,
    this.permanentFailedCount = 0,
    this.validationPendingCount = 0,
    this.rejectedCount = 0,
    this.isSyncing = false,
    this.lastSyncedAt,
    this.lastErrorMessage,
  });

  final RunningSyncPhase phase;
  final int pendingCount;
  final int syncedCount;
  final int permanentFailedCount;
  final int validationPendingCount;
  final int rejectedCount;
  final bool isSyncing;
  final DateTime? lastSyncedAt;
  final String? lastErrorMessage;

  bool get canManualRetry =>
      !isSyncing &&
      (phase == RunningSyncPhase.waitingForInternet ||
          phase == RunningSyncPhase.waitingForRetry ||
          phase == RunningSyncPhase.validationPending);

  String? get bannerMessage => switch (phase) {
    RunningSyncPhase.idle => null,
    RunningSyncPhase.waitingForInternet =>
      "Your run will sync when you're connected.",
    RunningSyncPhase.syncing => 'Syncing your run...',
    RunningSyncPhase.waitingForRetry =>
      "We couldn't sync your run. We'll try again.",
    RunningSyncPhase.authRequired => 'Sign in to synchronize your saved run.',
    RunningSyncPhase.synced => 'Run synchronized successfully.',
    RunningSyncPhase.validationPending => 'Your run is being verified.',
    RunningSyncPhase.rejected => 'Your activity could not be verified.',
    RunningSyncPhase.retryRequired =>
      'Your run is saved locally but requires attention.',
  };
}

class RunningSyncCoordinator extends ChangeNotifier {
  RunningSyncCoordinator({
    required RunningRepository Function() repositoryFactory,
    required ConnectivityMonitor connectivity,
    RunChallengeStore Function(String accountId)? storeFactory,
    DateTime Function()? now,
  }) : _repositoryFactory = repositoryFactory,
       _connectivity = connectivity,
       _storeFactory = storeFactory ?? RunChallengeStore.new,
       _now = now ?? DateTime.now {
    _connectivitySubscription = _connectivity.onConnectivityChanged.listen(
      _handleConnectivityChanged,
    );
  }

  final RunningRepository Function() _repositoryFactory;
  final ConnectivityMonitor _connectivity;
  final RunChallengeStore Function(String accountId) _storeFactory;
  final DateTime Function() _now;

  StreamSubscription<bool>? _connectivitySubscription;
  Timer? _retryTimer;
  Future<RunningSyncStatus>? _inFlight;
  int _inFlightEpoch = 0;

  String? _accountId;
  bool _isAuthenticated = false;
  int _sessionEpoch = 0;
  bool _isOnline = true;
  bool _disposed = false;
  RunningSyncStatus _status = const RunningSyncStatus();

  RunningSyncStatus get status => _status;
  String? get accountId => _accountId;
  bool get isAuthenticated => _isAuthenticated;
  bool get isOnline => _isOnline;

  void setAuthState({required bool isAuthenticated, String? accountId}) {
    if (_disposed) return;
    final normalized = accountId?.trim();
    if (!isAuthenticated || normalized == null || normalized.isEmpty) {
      if (!_isAuthenticated && _accountId == null) return;
      _sessionEpoch++;
      _isAuthenticated = false;
      _accountId = null;
      _retryTimer?.cancel();
      _retryTimer = null;
      _inFlight = null;
      _inFlightEpoch = 0;
      _status = const RunningSyncStatus();
      notifyListeners();
      return;
    }

    final changed = !_isAuthenticated || _accountId != normalized;
    if (!changed) return;

    _sessionEpoch++;
    _isAuthenticated = true;
    _accountId = normalized;
    _retryTimer?.cancel();
    _retryTimer = null;
    _inFlight = null;
    _inFlightEpoch = 0;
    _status = const RunningSyncStatus();
    notifyListeners();

    unawaited(syncNow(trigger: RunningSyncTrigger.authRestored));
  }

  void onAppResumed() {
    if (_disposed || !_isAuthenticated || _accountId == null) return;
    unawaited(syncNow(trigger: RunningSyncTrigger.appResumed));
  }

  void onRunCompleted() {
    if (_disposed || !_isAuthenticated || _accountId == null) return;
    unawaited(syncNow(trigger: RunningSyncTrigger.runCompleted, force: true));
  }

  void _handleConnectivityChanged(bool online) {
    if (_disposed) return;
    final wasOffline = !_isOnline;
    _isOnline = online;

    if (!online) {
      if (_status.pendingCount > 0 && !_status.isSyncing) {
        _status = RunningSyncStatus(
          phase: RunningSyncPhase.waitingForInternet,
          pendingCount: _status.pendingCount,
          syncedCount: _status.syncedCount,
          permanentFailedCount: _status.permanentFailedCount,
          validationPendingCount: _status.validationPendingCount,
          rejectedCount: _status.rejectedCount,
        );
        notifyListeners();
      }
      return;
    }

    if (wasOffline && _isAuthenticated && _accountId != null) {
      unawaited(
        syncNow(
          trigger: RunningSyncTrigger.connectivityRestored,
          bypassNetworkBackoff: true,
        ),
      );
    }
  }

  Future<RunningSyncStatus> syncNow({
    required RunningSyncTrigger trigger,
    bool force = false,
    bool bypassNetworkBackoff = false,
  }) async {
    if (_disposed) return _status;
    if (!_isAuthenticated || _accountId == null) {
      _status = const RunningSyncStatus(phase: RunningSyncPhase.authRequired);
      notifyListeners();
      return _status;
    }

    final epoch = _sessionEpoch;
    final existing = _inFlight;
    if (existing != null && _inFlightEpoch == epoch) {
      final result = await existing;
      if (force &&
          !_disposed &&
          _sessionEpoch == epoch &&
          _isAuthenticated &&
          _accountId != null) {
        final store = _storeFactory(_accountId!);
        if (await store.hasPendingUploads()) {
          return syncNow(
            trigger: trigger,
            force: true,
            bypassNetworkBackoff: bypassNetworkBackoff,
          );
        }
      }
      return result;
    }

    final future = _performSync(
      trigger: trigger,
      force: force,
      bypassNetworkBackoff: bypassNetworkBackoff,
    );
    _inFlight = future;
    _inFlightEpoch = epoch;
    try {
      return await future;
    } finally {
      if (_inFlightEpoch == epoch && identical(_inFlight, future)) {
        _inFlight = null;
        _inFlightEpoch = 0;
      }
    }
  }

  Future<RunningSyncStatus> _performSync({
    required RunningSyncTrigger trigger,
    required bool force,
    required bool bypassNetworkBackoff,
  }) async {
    final epoch = _sessionEpoch;
    final account = _accountId;
    if (account == null || !_isAuthenticated) {
      return _status;
    }

    final store = _storeFactory(account);
    final pendingHeaders = await store.sessions({
      RunState.completed,
      RunState.pendingSync,
      RunState.syncFailed,
    });
    if (_disposed || epoch != _sessionEpoch || _accountId != account) {
      return _status;
    }

    final retryableCount = pendingHeaders
        .where((h) => h['permanent_failure'] != true)
        .length;
    final permanentCount = pendingHeaders.length - retryableCount;

    if (retryableCount == 0) {
      final rejectedHeaders = await store.sessions({RunState.rejected});
      if (_disposed || epoch != _sessionEpoch || _accountId != account) {
        return _status;
      }
      String? permMsg;
      for (final h in pendingHeaders) {
        if (h['permanent_failure'] == true &&
            h['last_error_message'] is String) {
          permMsg = h['last_error_message'] as String;
          break;
        }
      }
      _status = RunningSyncStatus(
        phase: permanentCount > 0
            ? RunningSyncPhase.retryRequired
            : (rejectedHeaders.isNotEmpty && _status.syncedCount == 0
                  ? RunningSyncPhase.rejected
                  : (_status.phase == RunningSyncPhase.synced
                        ? RunningSyncPhase.synced
                        : RunningSyncPhase.idle)),
        permanentFailedCount: permanentCount,
        rejectedCount: rejectedHeaders.length,
        lastSyncedAt: _status.lastSyncedAt,
        lastErrorMessage: permMsg,
      );
      notifyListeners();
      return _status;
    }

    final online = await _connectivity.hasConnection();
    if (_disposed || epoch != _sessionEpoch || _accountId != account) {
      return _status;
    }
    _isOnline = online;

    if (!online) {
      _status = RunningSyncStatus(
        phase: RunningSyncPhase.waitingForInternet,
        pendingCount: retryableCount,
        permanentFailedCount: permanentCount,
      );
      notifyListeners();
      return _status;
    }

    _retryTimer?.cancel();
    _retryTimer = null;
    _status = RunningSyncStatus(
      phase: RunningSyncPhase.syncing,
      pendingCount: retryableCount,
      permanentFailedCount: permanentCount,
      isSyncing: true,
    );
    notifyListeners();

    final queue = RunningQueue(
      store,
      _repositoryFactory(),
      () => (_isAuthenticated && _sessionEpoch == epoch) ? _accountId : null,
      now: _now,
    );
    final result = await queue.syncPending(
      force: force,
      bypassNetworkBackoff:
          bypassNetworkBackoff ||
          trigger == RunningSyncTrigger.connectivityRestored ||
          trigger == RunningSyncTrigger.authRestored,
    );

    if (_disposed || epoch != _sessionEpoch || _accountId != account) {
      return _status;
    }
    if (result.syncedCount > 0) {
      unawaited(EngagementHooks.onRunsSynced(syncedCount: result.syncedCount));
    }

    final nextPhase = _resolvePhase(result);
    _status = RunningSyncStatus(
      phase: nextPhase,
      pendingCount: result.pendingCount,
      syncedCount: result.syncedCount,
      permanentFailedCount: result.permanentFailedCount,
      validationPendingCount: result.validationPendingCount,
      rejectedCount: result.rejectedCount,
      lastSyncedAt: result.syncedCount > 0 ? _now().toUtc() : _status.lastSyncedAt,
      lastErrorMessage: result.lastErrorMessage,
    );
    _scheduleRetryIfNeeded(result, epoch, account);
    notifyListeners();
    return _status;
  }

  RunningSyncPhase _resolvePhase(RunningSyncResult result) {
    if (result.authRequired) return RunningSyncPhase.authRequired;
    if (result.pendingCount > 0) {
      if (!_isOnline ||
          result.lastErrorCategory == 'transientNetwork' ||
          result.lastErrorCategory == 'reconcileTransient') {
        return RunningSyncPhase.waitingForInternet;
      }
      if (result.validationPendingCount > 0 && result.failedCount == 0) {
        return RunningSyncPhase.validationPending;
      }
      return RunningSyncPhase.waitingForRetry;
    }
    if (result.permanentFailedCount > 0) return RunningSyncPhase.retryRequired;
    if (result.syncedCount > 0) return RunningSyncPhase.synced;
    if (result.rejectedCount > 0) return RunningSyncPhase.rejected;
    return RunningSyncPhase.idle;
  }

  void _scheduleRetryIfNeeded(
    RunningSyncResult result,
    int epoch,
    String account,
  ) {
    final nextRetryAt = result.earliestNextRetryAt;
    if (nextRetryAt == null || result.pendingCount == 0 || result.authRequired) {
      return;
    }
    final delay = nextRetryAt.difference(_now().toUtc());
    final safeDelay = delay.isNegative ? const Duration(seconds: 5) : delay;
    _retryTimer = Timer(safeDelay, () {
      if (_disposed || epoch != _sessionEpoch || _accountId != account) return;
      unawaited(syncNow(trigger: RunningSyncTrigger.scheduledRetry));
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    _connectivitySubscription?.cancel();
    _connectivitySubscription = null;
    super.dispose();
  }
}

final runningRepositoryProvider = Provider<RunningRepository>((ref) {
  return ApiRunningRepository(ref.watch(apiClientProvider));
});

final runningSyncCoordinatorProvider =
    ChangeNotifierProvider<RunningSyncCoordinator>((ref) {
      return RunningSyncCoordinator(
        repositoryFactory: () => ref.read(runningRepositoryProvider),
        connectivity: ref.watch(connectivityMonitorProvider),
      );
    });
