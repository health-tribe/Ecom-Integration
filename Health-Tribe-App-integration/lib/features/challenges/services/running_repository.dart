import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';

import '../../../core/network/api_client.dart';
import 'run_challenge_store.dart';

typedef RunJson = Map<String, dynamic>;

const int minRunningPoints = 2;
const int maxRunningPoints = 20000;

class RunTimestampIntegrity {
  const RunTimestampIntegrity({
    required this.missingRecordedAtCount,
    required this.outOfOrderCount,
    required this.hasNegativeClockSkewEnd,
  });

  final int missingRecordedAtCount;
  final int outOfOrderCount;
  final bool hasNegativeClockSkewEnd;

  bool get isValid =>
      missingRecordedAtCount == 0 && outOfOrderCount == 0;
}

class RunSubmission {
  RunSubmission(this.run, this.end);
  final RecordedRun run;
  final DateTime end;

  int get pointCount =>
      run.route.fold<int>(0, (sum, leg) => sum + leg.length);

  RunTimestampIntegrity inspectTimestampIntegrity() {
    var missing = 0;
    var outOfOrder = 0;
    DateTime? prev;
    for (final leg in run.route) {
      for (final pt in leg) {
        final ts = pt.recordedAt?.toUtc();
        if (ts == null) {
          missing++;
          continue;
        }
        if (prev != null && ts.isBefore(prev)) {
          outOfOrder++;
        }
        prev = ts;
      }
    }
    return RunTimestampIntegrity(
      missingRecordedAtCount: missing,
      outOfOrderCount: outOfOrder,
      hasNegativeClockSkewEnd: end.isBefore(_effectiveStarted),
    );
  }

  /// Splits points into server-compatible batches (default <= 5,000 points/chunk)
  /// for the proposed `POST /api/v1/activity/running/{session_id}/points` extension.
  List<RunJson> buildChunkedPointBatches({int maxPointsPerChunk = 5000}) {
    if (maxPointsPerChunk <= 0) {
      throw ArgumentError.value(
        maxPointsPerChunk,
        'maxPointsPerChunk',
        'Must be positive.',
      );
    }
    final allPoints = <Map<String, dynamic>>[];
    var sequence = 0;
    for (final (index, leg) in run.route.indexed) {
      for (final point in leg) {
        final recorded = point.recordedAt;
        if (recorded == null) {
          throw StateError('Missing recordedAt timestamp on GPS point $sequence.');
        }
        allPoints.add({
          'sequence_number': sequence++,
          'segment_index': index,
          'latitude': point.latitude,
          'longitude': point.longitude,
          'accuracy_metres': point.accuracy ?? 0.0,
          if (point.altitude != null) 'altitude_metres': point.altitude,
          'recorded_at': recorded.toUtc().toIso8601String(),
        });
      }
    }
    final batches = <RunJson>[];
    for (var offset = 0; offset < allPoints.length; offset += maxPointsPerChunk) {
      final slice = allPoints.sublist(
        offset,
        math.min(offset + maxPointsPerChunk, allPoints.length),
      );
      batches.add({
        'client_session_id': run.id,
        'chunk_index': batches.length,
        'start_sequence': offset,
        'total_points': allPoints.length,
        'points': slice,
      });
    }
    return batches;
  }

  DateTime get _effectiveStarted {
    DateTime? firstFix;
    for (final leg in run.route) {
      if (leg.isNotEmpty && leg.first.recordedAt != null) {
        firstFix = leg.first.recordedAt;
        break;
      }
    }
    if (firstFix != null && firstFix.isBefore(run.started)) {
      return firstFix;
    }
    return run.started;
  }

  DateTime get _effectiveEnded {
    final start = _effectiveStarted;
    var candidate = end;
    for (final leg in run.route.reversed) {
      if (leg.isNotEmpty && leg.last.recordedAt != null) {
        final lastFix = leg.last.recordedAt!;
        if (lastFix.isAfter(candidate)) candidate = lastFix;
        break;
      }
    }
    final minEnd = start.add(const Duration(seconds: 1));
    return candidate.isBefore(minEnd) ? minEnd : candidate;
  }

  RunJson get start => {
    'client_session_id': run.id,
    'started_at': _effectiveStarted.toUtc().toIso8601String(),
  };

  RunJson get complete {
    var sequence = 0;
    final startUtc = _effectiveStarted.toUtc();
    final endUtc = _effectiveEnded.toUtc();
    final wallSecondsFloat =
        endUtc.difference(startUtc).inMilliseconds / 1000.0;
    // Backend requires total_paused_seconds < elapsed_seconds AND int(elapsed_seconds - total_paused_seconds) > 0.
    final maxPausedSeconds = wallSecondsFloat > 1.0
        ? math.max(0, (wallSecondsFloat - 1.0).floor())
        : 0;
    final derivedPaused =
        ((endUtc.difference(startUtc) - run.elapsed).inMilliseconds / 1000.0)
            .floor();
    final preferredPaused =
        run.pausedSeconds > 0 ? run.pausedSeconds : derivedPaused;
    final totalPausedSeconds = preferredPaused.clamp(0, maxPausedSeconds);

    return {
      'client_session_id': run.id,
      'started_at': startUtc.toIso8601String(),
      'ended_at': endUtc.toIso8601String(),
      'total_paused_seconds': totalPausedSeconds,
      'points': [
        for (final (index, leg) in run.route.indexed)
          for (final point in leg)
            {
              'sequence_number': sequence++,
              'segment_index': index,
              'latitude': point.latitude,
              'longitude': point.longitude,
              'accuracy_metres': point.accuracy ?? 0.0,
              if (point.altitude != null) 'altitude_metres': point.altitude,
              // Never fabricate timestamps for corrupted missing-timestamp points.
              'recorded_at': (point.recordedAt ??
                      (throw StateError(
                        'Missing recordedAt timestamp on GPS point $sequence.',
                      )))
                  .toUtc()
                  .toIso8601String(),
            },
      ],
    };
  }
}

class RunReceipt {
  RunReceipt.fromJson(RunJson json)
    : clientId = json['client_session_id'] as String,
      serverId = json['session_id'] as String?,
      status = json['status'] as String,
      validationStatus = json['validation_status'] as String?,
      metres = (json['distance_metres'] as num?)?.toDouble(),
      durationSeconds = (json['duration_seconds'] as num?)?.toInt(),
      challengeSyncStatus = json['challenge_sync_status'] as String?;

  final String clientId, status;
  final String? serverId;
  final String? validationStatus;
  final double? metres;
  final int? durationSeconds;
  final String? challengeSyncStatus;

  bool get isRejected =>
      validationStatus?.toUpperCase() == 'REJECTED' ||
      status.toUpperCase() == 'ABORTED' ||
      status.toLowerCase() == 'rejected';

  bool get isValidationPending =>
      status.toUpperCase() == 'COMPLETED' &&
      validationStatus?.toUpperCase() == 'PENDING';

  bool get isCompleted =>
      (status.toUpperCase() == 'COMPLETED' &&
          validationStatus?.toUpperCase() == 'ACCEPTED') ||
      status.toLowerCase() == 'synced';
}

abstract interface class RunningRepository {
  Future<RunReceipt> start(RunSubmission request);
  Future<RunReceipt> complete(RunSubmission request);
  Future<List<RunReceipt>> history();
  Future<RunReceipt> detail(String sessionId);
}

abstract interface class PaginatedRunningRepository
    implements RunningRepository {
  Future<List<RunReceipt>> historyPage({int limit = 100, int offset = 0});
}

final class ApiRunningRepository implements RunningRepository {
  ApiRunningRepository(this._api);
  final ApiClient _api;
  static const enabled = true;
  static const _base = '/api/v1/activity/running';
  ApiClient get _client {
    if (!enabled) throw StateError('Running ingestion disabled');
    return _api;
  }

  @override
  Future<RunReceipt> start(RunSubmission request) async => RunReceipt.fromJson(
    await _client.post<RunJson>('$_base/start', body: request.start),
  );
  @override
  Future<RunReceipt> complete(RunSubmission request) async =>
      RunReceipt.fromJson(
        await _client.post<RunJson>('$_base/complete', body: request.complete),
      );
  @override
  Future<List<RunReceipt>> history({int limit = 20, int offset = 0}) async {
    final result = await _client.get<dynamic>(
      '$_base/history',
      query: {'limit': limit, 'offset': offset},
    );
    final items = result is List
        ? result
        : (result is Map && result['items'] is List
              ? result['items'] as List
              : const <dynamic>[]);
    return items
        .map((item) => Map<String, dynamic>.from(item as Map))
        .map(RunReceipt.fromJson)
        .toList();
  }

  @override
  Future<RunReceipt> detail(String sessionId) async {
    final result = await _client.get<RunJson>(
      '$_base/${Uri.encodeComponent(sessionId)}',
    );
    final sessionJson = result['session'] is Map
        ? Map<String, dynamic>.from(result['session'] as Map)
        : result;
    return RunReceipt.fromJson(sessionJson);
  }

  Future<RunReceipt> abort(String sessionId) async => RunReceipt.fromJson(
    await _client.post<RunJson>(
      '$_base/${Uri.encodeComponent(sessionId)}/abort',
      body: const <String, dynamic>{},
    ),
  );
}

enum RunSyncFailureKind { transient, authRequired, conflict, permanent }

class RunningSyncResult {
  const RunningSyncResult({
    this.syncedCount = 0,
    this.pendingCount = 0,
    this.failedCount = 0,
    this.permanentFailedCount = 0,
    this.validationPendingCount = 0,
    this.rejectedCount = 0,
    this.authRequired = false,
    this.earliestNextRetryAt,
    this.lastErrorCategory,
    this.lastErrorMessage,
  });

  final int syncedCount;
  final int pendingCount;
  final int failedCount;
  final int permanentFailedCount;
  final int validationPendingCount;
  final int rejectedCount;
  final bool authRequired;
  final DateTime? earliestNextRetryAt;
  final String? lastErrorCategory;
  final String? lastErrorMessage;
}

class RunningQueue {
  RunningQueue(
    this.store,
    this.repository,
    this.currentAccount, {
    DateTime Function()? now,
    Duration Function(int attempt)? backoffDelay,
  }) : _now = now ?? DateTime.now,
       _backoffDelay = backoffDelay ?? defaultBackoffDelay;

  final RunChallengeStore store;
  final RunningRepository repository;
  final String? Function() currentAccount;
  final DateTime Function() _now;
  final Duration Function(int attempt) _backoffDelay;
  static final _busyOwners = <String, bool Function()>{};
  static final _random = math.Random();

  bool get _owned =>
      store.accountId.isNotEmpty && currentAccount() == store.accountId;

  static Duration defaultBackoffDelay(int attempt) {
    final baseSeconds = switch (attempt) {
      <= 1 => 30,
      2 => 120,
      3 => 300,
      4 => 900,
      _ => math.min(3600, 900 * (1 << math.min(attempt - 4, 2))),
    };
    final jitterFactor = 0.9 + (_random.nextDouble() * 0.2);
    return Duration(milliseconds: (baseSeconds * 1000 * jitterFactor).round());
  }

  Future<void> retry() => syncPending(force: true);

  Future<RunningSyncResult> syncPending({
    bool force = false,
    bool bypassNetworkBackoff = false,
  }) async {
    if (!_owned ||
        (repository is ApiRunningRepository && !ApiRunningRepository.enabled)) {
      return const RunningSyncResult();
    }
    final existingOwner = _busyOwners[store.accountId];
    if (existingOwner != null && existingOwner()) {
      return const RunningSyncResult();
    }
    bool myOwnership() => _owned;
    _busyOwners[store.accountId] = myOwnership;

    var syncedCount = 0;
    var pendingCount = 0;
    var failedCount = 0;
    var permanentFailedCount = 0;
    var validationPendingCount = 0;
    var rejectedCount = 0;
    var authRequired = false;
    DateTime? earliestNextRetryAt;
    String? lastErrorCategory;
    String? lastErrorMessage;

    void trackNextRetry(DateTime candidate) {
      if (earliestNextRetryAt == null ||
          candidate.isBefore(earliestNextRetryAt!)) {
        earliestNextRetryAt = candidate;
      }
    }

    try {
      final headers = await store.sessions({
        RunState.completed,
        RunState.pendingSync,
        RunState.syncFailed,
      });
      headers.sort((a, b) {
        final aStart = a['started'] as String? ?? '';
        final bStart = b['started'] as String? ?? '';
        return aStart.compareTo(bStart);
      });

      for (var index = 0; index < headers.length; index++) {
        final header = headers[index];
        final runId = header['id'] as String;
        if (!_owned) break;

        if (header['permanent_failure'] == true) {
          permanentFailedCount++;
          lastErrorCategory ??= header['last_error_category'] as String?;
          lastErrorMessage ??= header['last_error_message'] as String?;
          continue;
        }

        final now = _now().toUtc();
        final nextRetryRaw = header['next_retry_at'] as String?;
        final nextRetryAt =
            nextRetryRaw != null ? DateTime.tryParse(nextRetryRaw) : null;
        final errorCat = header['last_error_category'] as String?;
        final isNetworkWait =
            errorCat == 'transientNetwork' || errorCat == 'reconcileTransient';
        final canBypassBackoff = bypassNetworkBackoff && isNetworkWait;

        if (!force &&
            !canBypassBackoff &&
            nextRetryAt != null &&
            now.isBefore(nextRetryAt)) {
          pendingCount++;
          trackNextRetry(nextRetryAt);
          if (header['validation_status'] == 'PENDING') {
            validationPendingCount++;
          }
          continue;
        }

        final RecordedRun run;
        final RunSubmission request;
        try {
          run = await store.restore(header);
          request = RunSubmission(run, DateTime.parse(header['ended_at']));
        } catch (_) {
          if (!_owned) break;
          await store.mark(
            runId,
            RunState.syncFailed,
            lastAttemptAt: now,
            permanentFailure: true,
            errorCategory: 'corruptLocalRecord',
            errorMessage: 'Saved run data is incomplete.',
            clearNextRetryAt: true,
          );
          permanentFailedCount++;
          lastErrorCategory = 'corruptLocalRecord';
          lastErrorMessage = 'Saved run data is incomplete.';
          continue;
        }
        if (!_owned) break;

        final points = request.pointCount;
        if (points < minRunningPoints || points > maxRunningPoints) {
          final category = points < minRunningPoints
              ? 'permanentInsufficientPoints'
              : 'permanentOversizedPayload';
          final message = points < minRunningPoints
              ? 'Run has fewer than $minRunningPoints GPS points.'
              : 'Saved on device. Runs over $maxRunningPoints GPS points exceed the current single-upload limit pending chunked sync.';
          await store.mark(
            run.id,
            RunState.syncFailed,
            permanentFailure: true,
            errorCategory: category,
            errorMessage: message,
            clearNextRetryAt: true,
          );
          permanentFailedCount++;
          lastErrorCategory = category;
          lastErrorMessage = message;
          continue;
        }

        final attemptCount = (header['attempt_count'] as int? ?? 0) + 1;
        final knownServerId = header['session_id'] as String?;
        final wasValidationPending = header['validation_status'] == 'PENDING';

        try {
          final RunReceipt receipt;
          if (wasValidationPending &&
              knownServerId != null &&
              knownServerId.isNotEmpty) {
            receipt = await _pollValidationStatus(run.id, knownServerId);
          } else {
            final start = await repository.start(request);
            if (!_owned) break;
            if (start.clientId != run.id) throw const FormatException();
            receipt = start.isRejected || start.isCompleted
                ? start
                : await repository.complete(request);
          }
          if (!_owned) break;
          if (receipt.clientId != run.id) throw const FormatException();

          if (receipt.isRejected) {
            await store.mark(
              run.id,
              RunState.rejected,
              serverId: receipt.serverId,
              validationStatus: receipt.validationStatus,
              challengeSyncStatus: receipt.challengeSyncStatus,
              clearNextRetryAt: true,
              clearError: true,
            );
            rejectedCount++;
          } else if (receipt.isValidationPending) {
            final delay = _backoffDelay(attemptCount);
            final retryAt = now.add(delay);
            if (repository is ApiRunningRepository) {
              await store.mark(
                run.id,
                RunState.pendingSync,
                serverId: receipt.serverId,
                attemptCount: attemptCount,
                lastAttemptAt: now,
                nextRetryAt: retryAt,
                errorCategory: 'validationPending',
                validationStatus: receipt.validationStatus,
                challengeSyncStatus: receipt.challengeSyncStatus,
              );
            }
            validationPendingCount++;
            pendingCount++;
            trackNextRetry(retryAt);
          } else if (receipt.isCompleted &&
              receipt.serverId?.isNotEmpty == true &&
              receipt.metres?.isFinite == true &&
              receipt.metres! >= 0) {
            // Fixtures can exercise the contract but never confirm a local run.
            if (repository is ApiRunningRepository) {
              await store.mark(
                run.id,
                RunState.synced,
                confirmedMeters: receipt.metres,
                serverId: receipt.serverId,
                validationStatus: receipt.validationStatus,
                challengeSyncStatus: receipt.challengeSyncStatus,
                lastConfirmedAt: now,
                clearNextRetryAt: true,
                clearError: true,
              );
              syncedCount++;
            } else {
              pendingCount++;
            }
          } else {
            throw const FormatException();
          }
        } catch (error) {
          if (!_owned) break;
          final classified = _classifyError(error);
          if (classified.kind == RunSyncFailureKind.authRequired) {
            await store.mark(
              runId,
              RunState.pendingSync,
              lastAttemptAt: now,
              errorCategory: classified.category,
              errorMessage: classified.message,
              clearNextRetryAt: true,
            );
            authRequired = true;
            lastErrorCategory = classified.category;
            lastErrorMessage = classified.message;
            pendingCount += headers.length - index;
            break;
          }

          if (classified.kind == RunSyncFailureKind.conflict) {
            final outcome = await _tryReconcileConflict(
              run.id,
              knownServerId: knownServerId,
              now: now,
            );
            if (!_owned) break;
            switch (outcome.resolution) {
              case _ConflictResolution.synced:
                syncedCount++;
                continue;
              case _ConflictResolution.rejected:
                rejectedCount++;
                continue;
              case _ConflictResolution.validationPending:
                final delay = _backoffDelay(attemptCount);
                final retryAt = now.add(delay);
                if (repository is ApiRunningRepository) {
                  await store.mark(
                    run.id,
                    RunState.pendingSync,
                    serverId: outcome.receipt?.serverId,
                    attemptCount: attemptCount,
                    lastAttemptAt: now,
                    nextRetryAt: retryAt,
                    errorCategory: 'validationPending',
                    validationStatus: outcome.receipt?.validationStatus,
                    challengeSyncStatus: outcome.receipt?.challengeSyncStatus,
                  );
                }
                validationPendingCount++;
                pendingCount++;
                trackNextRetry(retryAt);
                continue;
              case _ConflictResolution.authRequired:
                await store.mark(
                  runId,
                  RunState.pendingSync,
                  lastAttemptAt: now,
                  errorCategory: 'authRequired',
                  errorMessage: 'Sign in to synchronize your saved run.',
                  clearNextRetryAt: true,
                );
                authRequired = true;
                lastErrorCategory = 'authRequired';
                lastErrorMessage = 'Sign in to synchronize your saved run.';
                pendingCount += headers.length - index;
                index = headers.length;
                continue;
              case _ConflictResolution.transientFailure:
                final delay = _backoffDelay(attemptCount);
                final retryAt = now.add(delay);
                await store.mark(
                  run.id,
                  RunState.syncFailed,
                  attemptCount: attemptCount,
                  lastAttemptAt: now,
                  nextRetryAt: retryAt,
                  errorCategory: outcome.errorCategory ?? 'reconcileTransient',
                  errorMessage:
                      outcome.errorMessage ?? 'Could not verify run status.',
                );
                failedCount++;
                pendingCount++;
                trackNextRetry(retryAt);
                lastErrorCategory =
                    outcome.errorCategory ?? 'reconcileTransient';
                lastErrorMessage =
                    outcome.errorMessage ?? 'Could not verify run status.';
                continue;
              case _ConflictResolution.permanentConflict:
                await store.mark(
                  run.id,
                  RunState.syncFailed,
                  attemptCount: attemptCount,
                  lastAttemptAt: now,
                  permanentFailure: true,
                  errorCategory: 'permanentConflict',
                  errorMessage: classified.message,
                  clearNextRetryAt: true,
                );
                permanentFailedCount++;
                lastErrorCategory = 'permanentConflict';
                lastErrorMessage = classified.message;
                continue;
              case _ConflictResolution.aborted:
                index = headers.length;
                continue;
            }
          }

          if (classified.kind == RunSyncFailureKind.permanent) {
            await store.mark(
              run.id,
              RunState.syncFailed,
              attemptCount: attemptCount,
              lastAttemptAt: now,
              permanentFailure: true,
              errorCategory: classified.category,
              errorMessage: classified.message,
              clearNextRetryAt: true,
            );
            permanentFailedCount++;
            lastErrorCategory = classified.category;
            lastErrorMessage = classified.message;
            continue;
          }

          final delay = _backoffDelay(attemptCount);
          final retryAt = now.add(delay);
          await store.mark(
            run.id,
            RunState.syncFailed,
            attemptCount: attemptCount,
            lastAttemptAt: now,
            nextRetryAt: retryAt,
            errorCategory: classified.category,
            errorMessage: classified.message,
          );
          failedCount++;
          pendingCount++;
          trackNextRetry(retryAt);
          lastErrorCategory = classified.category;
          lastErrorMessage = classified.message;
        }
      }
    } finally {
      if (identical(_busyOwners[store.accountId], myOwnership)) {
        _busyOwners.remove(store.accountId);
      }
    }

    return RunningSyncResult(
      syncedCount: syncedCount,
      pendingCount: pendingCount,
      failedCount: failedCount,
      permanentFailedCount: permanentFailedCount,
      validationPendingCount: validationPendingCount,
      rejectedCount: rejectedCount,
      authRequired: authRequired,
      earliestNextRetryAt: earliestNextRetryAt,
      lastErrorCategory: lastErrorCategory,
      lastErrorMessage: lastErrorMessage,
    );
  }

  Future<RunReceipt> _pollValidationStatus(
    String clientSessionId,
    String serverId,
  ) async {
    try {
      final detail = await repository.detail(serverId);
      if (detail.clientId == clientSessionId) return detail;
    } on ApiException catch (e) {
      if (e.status != 404) rethrow;
    }
    // Fallback to paginated history if detail returned 404 or mismatched ID.
    final found = await _scanHistoryForSession(clientSessionId);
    if (found.receipt != null) return found.receipt!;
    throw const FormatException();
  }

  Future<List<RunReceipt>> _fetchHistoryPage(int limit, int offset) {
    final repo = repository;
    if (repo is ApiRunningRepository) {
      return repo.history(limit: limit, offset: offset);
    }
    if (repo is PaginatedRunningRepository) {
      return repo.historyPage(limit: limit, offset: offset);
    }
    if (offset > 0) return Future.value(const <RunReceipt>[]);
    return repo.history();
  }

  Future<({RunReceipt? receipt, bool completeLookup})> _scanHistoryForSession(
    String clientSessionId,
  ) async {
    const pageSize = 100;
    const maxPages = 20;
    var offset = 0;
    String? previousSignature;

    for (var page = 0; page < maxPages; page++) {
      if (!_owned) return (receipt: null, completeLookup: false);
      final items = await _fetchHistoryPage(pageSize, offset);
      if (!_owned) return (receipt: null, completeLookup: false);

      if (items.isEmpty) {
        return (receipt: null, completeLookup: true);
      }

      for (final receipt in items) {
        if (receipt.clientId == clientSessionId) {
          return (receipt: receipt, completeLookup: true);
        }
      }

      final signature = items
          .map((e) => '${e.serverId ?? ''}:${e.clientId}')
          .join('|');
      if (signature == previousSignature) {
        return (receipt: null, completeLookup: false);
      }
      previousSignature = signature;

      if (items.length < pageSize) {
        return (receipt: null, completeLookup: true);
      }
      offset += items.length;
    }

    return (receipt: null, completeLookup: false);
  }

  Future<_ReconcileOutcome> _tryReconcileConflict(
    String clientSessionId, {
    String? knownServerId,
    required DateTime now,
  }) async {
    try {
      RunReceipt? matched;
      var completeLookup = false;

      if (knownServerId != null && knownServerId.isNotEmpty) {
        try {
          final detail = await repository.detail(knownServerId);
          if (!_owned) {
            return const _ReconcileOutcome(_ConflictResolution.aborted);
          }
          if (detail.clientId == clientSessionId) {
            matched = detail;
            completeLookup = true;
          }
        } on ApiException catch (e) {
          if (e.status != 404) rethrow;
        }
      }

      if (matched == null) {
        final scan = await _scanHistoryForSession(clientSessionId);
        if (!_owned) {
          return const _ReconcileOutcome(_ConflictResolution.aborted);
        }
        matched = scan.receipt;
        completeLookup = scan.completeLookup;
      }

      if (matched != null) {
        if (matched.isRejected) {
          await store.mark(
            clientSessionId,
            RunState.rejected,
            serverId: matched.serverId,
            validationStatus: matched.validationStatus,
            challengeSyncStatus: matched.challengeSyncStatus,
            clearNextRetryAt: true,
            clearError: true,
          );
          return _ReconcileOutcome(
            _ConflictResolution.rejected,
            receipt: matched,
          );
        }
        if (matched.isValidationPending) {
          return _ReconcileOutcome(
            _ConflictResolution.validationPending,
            receipt: matched,
          );
        }
        if (matched.isCompleted &&
            matched.serverId?.isNotEmpty == true &&
            matched.metres?.isFinite == true &&
            matched.metres! >= 0 &&
            repository is ApiRunningRepository) {
          await store.mark(
            clientSessionId,
            RunState.synced,
            confirmedMeters: matched.metres,
            serverId: matched.serverId,
            validationStatus: matched.validationStatus,
            challengeSyncStatus: matched.challengeSyncStatus,
            lastConfirmedAt: now,
            clearNextRetryAt: true,
            clearError: true,
          );
          return _ReconcileOutcome(
            _ConflictResolution.synced,
            receipt: matched,
          );
        }
        // Matched session is still ACTIVE or in an unconfirmed state.
        return _ReconcileOutcome(
          _ConflictResolution.transientFailure,
          receipt: matched,
          errorCategory: 'reconcilePending',
          errorMessage: 'Server session is still processing.',
        );
      }

      if (!completeLookup) {
        return const _ReconcileOutcome(
          _ConflictResolution.transientFailure,
          errorCategory: 'reconcileIncomplete',
          errorMessage: 'Could not complete run history lookup.',
        );
      }

      return const _ReconcileOutcome(_ConflictResolution.permanentConflict);
    } catch (error) {
      if (!_owned) {
        return const _ReconcileOutcome(_ConflictResolution.aborted);
      }
      final classified = _classifyError(error);
      if (classified.kind == RunSyncFailureKind.authRequired) {
        return const _ReconcileOutcome(_ConflictResolution.authRequired);
      }
      return _ReconcileOutcome(
        _ConflictResolution.transientFailure,
        errorCategory: classified.category == 'transientNetwork'
            ? 'reconcileTransient'
            : classified.category,
        errorMessage: classified.message,
      );
    }
  }

  static ({RunSyncFailureKind kind, String category, String message})
  _classifyError(Object error) {
    if (error is ApiException) {
      if (error.status == 401 || error.status == 403) {
        return (
          kind: RunSyncFailureKind.authRequired,
          category: 'authRequired',
          message: 'Sign in to synchronize your saved run.',
        );
      }
      if (error.status == 409) {
        return (
          kind: RunSyncFailureKind.conflict,
          category: 'conflict',
          message: 'Session conflict with server record.',
        );
      }
      if (error.status == 400 || error.status == 422) {
        final lower = error.message.toLowerCase();
        final isTooOld = lower.contains('too old');
        return (
          kind: RunSyncFailureKind.permanent,
          category: isTooOld ? 'permanentTooOld' : 'permanentValidation',
          message: isTooOld
              ? 'This run is older than 7 days and cannot be uploaded automatically.'
              : _sanitizeError(error.message),
        );
      }
      if (error.status == 429) {
        return (
          kind: RunSyncFailureKind.transient,
          category: 'rateLimited',
          message: 'Server busy. Will retry automatically.',
        );
      }
      if (error.status == 408 || error.status >= 500) {
        return (
          kind: RunSyncFailureKind.transient,
          category: 'serverUnavailable',
          message: 'Server temporarily unavailable.',
        );
      }
      return (
        kind: RunSyncFailureKind.permanent,
        category: 'permanentHttp${error.status}',
        message: _sanitizeError(error.message),
      );
    }

    if (error is DioException) {
      final status = error.response?.statusCode;
      if (status != null) {
        return _classifyError(
          ApiException(
            code: 'HTTP_$status',
            message: error.message ?? 'Request failed',
            status: status,
          ),
        );
      }
      return (
        kind: RunSyncFailureKind.transient,
        category: 'transientNetwork',
        message: 'Waiting for internet connection.',
      );
    }

    if (error is SocketException || error is TimeoutException) {
      return (
        kind: RunSyncFailureKind.transient,
        category: 'transientNetwork',
        message: 'Waiting for internet connection.',
      );
    }

    if (error is FormatException) {
      return (
        kind: RunSyncFailureKind.transient,
        category: 'invalidResponse',
        message: 'Unexpected server response. Will retry.',
      );
    }

    return (
      kind: RunSyncFailureKind.transient,
      category: 'transientUnknown',
      message: 'Temporary upload error. Will retry.',
    );
  }

  static String _sanitizeError(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'Upload rejected by server.';
    return trimmed.length > 160 ? '${trimmed.substring(0, 157)}...' : trimmed;
  }
}

enum _ConflictResolution {
  synced,
  rejected,
  validationPending,
  authRequired,
  transientFailure,
  permanentConflict,
  aborted,
}

class _ReconcileOutcome {
  const _ReconcileOutcome(
    this.resolution, {
    this.receipt,
    this.errorCategory,
    this.errorMessage,
  });

  final _ConflictResolution resolution;
  final RunReceipt? receipt;
  final String? errorCategory;
  final String? errorMessage;
}
