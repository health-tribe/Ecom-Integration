import 'dart:async';
import 'dart:math' as math;
import 'package:uuid/uuid.dart';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import 'run_challenge_store.dart';

enum RunLocationStatus {
  ready,
  disabled,
  denied,
  settings,
  approximate,
  unavailable,
}

/// Privacy-safe aggregate GPS diagnostics (contains no coordinates or PII).
class RunDiagnostics {
  const RunDiagnostics({
    this.receivedSamples = 0,
    this.acceptedSamples = 0,
    this.rejectedAccuracy = 0,
    this.rejectedStaleOrOrder = 0,
    this.rejectedSpeed = 0,
    this.rejectedDrift = 0,
    this.checkpointCount = 0,
    this.storageFailureCount = 0,
    this.longestGapSeconds = 0,
    this.segmentCount = 0,
    this.lastAccuracyMetres,
  });

  final int receivedSamples;
  final int acceptedSamples;
  final int rejectedAccuracy;
  final int rejectedStaleOrOrder;
  final int rejectedSpeed;
  final int rejectedDrift;
  final int checkpointCount;
  final int storageFailureCount;
  final int longestGapSeconds;
  final int segmentCount;
  final double? lastAccuracyMetres;

  int get rejectedSamples =>
      rejectedAccuracy + rejectedStaleOrOrder + rejectedSpeed + rejectedDrift;
}

Future<RunLocationStatus> checkRunLocation() async {
  try {
    if (!await Geolocator.isLocationServiceEnabled())
      return RunLocationStatus.disabled;
    final permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.deniedForever)
      return RunLocationStatus.settings;
    if (permission != LocationPermission.always &&
        permission != LocationPermission.whileInUse) {
      return RunLocationStatus.denied;
    }
    final accuracy = await Geolocator.getLocationAccuracy();
    return accuracy == LocationAccuracyStatus.reduced
        ? RunLocationStatus.approximate
        : RunLocationStatus.ready;
  } catch (_) {
    return RunLocationStatus.unavailable;
  }
}

class RunTracker extends ChangeNotifier {
  RunTracker({
    required this.store,
    RecordedRun? draft,
    this.now = DateTime.now,
    Duration Function()? monotonicNow,
    bool autoPauseEnabled = false,
    this.batterySaverMode = false,
  }) : autoPauseEnabled = autoPauseEnabled || (draft?.autoPauseUsed ?? false),
       _monotonicNow = monotonicNow,
       started = draft?.started ?? now(),
       id = draft?.id ?? const Uuid().v4(),
       state = draft == null ? RunState.idle : RunState.paused,
       _count = draft?.route.expand((leg) => leg).length ?? 0,
       _legacy =
           draft?.route.expand((leg) => leg).any((p) => p.recordedAt == null) ??
           false,
       route = draft?.route.map((segment) => [...segment]).toList() ?? [],
       meters = draft?.meters ?? 0,
       _elevationGainMeters = draft?.elevationGainMeters ?? 0,
       _explicitPausedDuration = Duration(seconds: draft?.pausedSeconds ?? 0),
       _savedDuration = draft?.elapsed ?? Duration.zero;

  static final _recordingAccounts = <String>{};
  static const Duration autoPauseStationaryDuration = Duration(seconds: 12);
  static const double autoPauseStationarySpeedMps = 0.5;
  static const double autoResumeSpeedMps = 1.2;
  static const int autoResumeRequiredSamples = 2;

  final DateTime Function() now;
  final Duration Function()? _monotonicNow;
  final RunChallengeStore store;
  final bool autoPauseEnabled;
  final bool batterySaverMode;
  final DateTime started;
  final String id;
  final List<List<RunCoordinate>> route;
  final Stopwatch _stopwatch = Stopwatch();
  final Duration _savedDuration;
  Duration _explicitPausedDuration;
  DateTime? _pausedAt;
  Duration _monotonicAccumulated = Duration.zero;
  Duration? _monotonicSegmentStart;
  bool _manualActive = false;
  bool _manualPaused = false;
  bool _autoPaused = false;
  DateTime? _stationarySince;
  int _autoResumeStreak = 0;
  StreamSubscription<Position>? _subscription;
  DateTime? _latestFix;
  RunCoordinate? _candidate;
  bool get waitingForMovement => active && _candidate != null && meters == 0;
  bool get isAutoPaused => _autoPaused;
  bool get isManualPaused => _manualPaused;
  DateTime? _segmentStart, _lastSignal;
  DateTime? _lastHeartbeatCheckpoint;
  Timer? _heartbeat;
  final bool _legacy;
  int _count;
  final _pending = <int, (int, RunCoordinate)>{};
  final List<({DateTime time, double meters})> _paceWindow = [];
  double _elevationGainMeters;
  double? _lastElevationAnchor;
  RunState state;
  Future<RecordedRun>? _ending;
  Future<void>? _pausing;
  int _receivedSamples = 0;
  int _acceptedSamples = 0;
  int _rejectedAccuracy = 0;
  int _rejectedStaleOrOrder = 0;
  int _rejectedSpeed = 0;
  int _rejectedDrift = 0;
  int _checkpointCount = 0;
  int _storageFailureCount = 0;
  int _longestGapSeconds = 0;

  double get elevationGainMeters => _elevationGainMeters;
  Duration get pausedDuration {
    final openPause = (!active && _pausedAt != null)
        ? now().difference(_pausedAt!)
        : Duration.zero;
    final total =
        _explicitPausedDuration +
        (openPause.isNegative ? Duration.zero : openPause);
    return total.isNegative ? Duration.zero : total;
  }

  RunDiagnostics get diagnostics => RunDiagnostics(
    receivedSamples: _receivedSamples,
    acceptedSamples: _acceptedSamples,
    rejectedAccuracy: _rejectedAccuracy,
    rejectedStaleOrOrder: _rejectedStaleOrOrder,
    rejectedSpeed: _rejectedSpeed,
    rejectedDrift: _rejectedDrift,
    checkpointCount: _checkpointCount,
    storageFailureCount: _storageFailureCount,
    longestGapSeconds: _longestGapSeconds,
    segmentCount: route.where((leg) => leg.isNotEmpty).length,
    lastAccuracyMetres: accuracy,
  );
  double? get currentSpeed {
    if (!active ||
        _lastSignal == null ||
        now().difference(_lastSignal!).inSeconds > 8) {
      return null;
    }
    return rollingSpeed ?? _speed;
  }

  /// Smoothed speed (m/s) across the recent 15-second moving window.
  double? get rollingSpeed {
    if (_paceWindow.length < 2) return _speed;
    final dtMs = _paceWindow.last.time
        .difference(_paceWindow.first.time)
        .inMilliseconds;
    if (dtMs <= 0) return _speed;
    var sumMeters = 0.0;
    for (var i = 1; i < _paceWindow.length; i++) {
      sumMeters += _paceWindow[i].meters;
    }
    return sumMeters / (dtMs / 1000.0);
  }

  String get averagePace => runPace(meters, elapsed);
  Future<void> _writes = Future.value();
  bool _disposed = false;
  bool _transitioning = false;
  double meters;
  double? accuracy;
  double? _speed;
  String? error;
  bool checkpointFailed = false;

  bool get active =>
      _monotonicNow != null ? _manualActive : _stopwatch.isRunning;
  bool get busy => _transitioning;
  Duration get elapsed {
    if (_monotonicNow != null) {
      final runningSegment = _manualActive && _monotonicSegmentStart != null
          ? _monotonicNow() - _monotonicSegmentStart!
          : Duration.zero;
      final total = _savedDuration + _monotonicAccumulated + runningSegment;
      return total.isNegative ? Duration.zero : total;
    }
    return _savedDuration + _stopwatch.elapsed;
  }
  RunCoordinate? get position =>
      route.isEmpty || route.last.isEmpty ? null : route.last.last;

  LocationSettings _settings() {
    final distanceFilter = batterySaverMode ? 4 : 0;
    final interval = batterySaverMode
        ? const Duration(seconds: 3)
        : const Duration(seconds: 2);
    if (kIsWeb)
      return LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: distanceFilter,
      );
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => AndroidSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: distanceFilter,
        intervalDuration: interval,
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'Run in progress',
          notificationText: 'Health Tribe is recording your active run.',
          enableWakeLock: true,
        ),
      ),
      TargetPlatform.iOS => AppleSettings(
        accuracy: LocationAccuracy.best,
        activityType: ActivityType.fitness,
        distanceFilter: distanceFilter,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: true,
      ),
      _ => LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: distanceFilter,
      ),
    };
  }

  Future<void> _ensureAndroidNotificationPermission() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final status = await Permission.notification.status;
      if (status.isDenied) {
        await Permission.notification.request();
      }
    } catch (_) {
      // Non-fatal in unit tests or devices without notification channel.
    }
  }

  Future<void> resume() async {
    if (active || busy || _disposed || _ending != null) return;
    if (store.accountId.trim().isEmpty) {
      error = 'Sign in to record a run.';
      notifyListeners();
      return;
    }
    _transitioning = true;
    notifyListeners();
    try {
      if (await checkRunLocation() != RunLocationStatus.ready) {
        error = 'Precise location is needed to resume this run.';
        return;
      }
      // Request Android 13+ notification permission without blocking GPS start on unmocked channels.
      unawaited(_ensureAndroidNotificationPermission());
      if (_disposed) return;
      if (!_recordingAccounts.add(store.accountId)) {
        error = 'Another run is already active.';
        return;
      }
      final resumedAt = now();
      if (_pausedAt != null) {
        final delta = resumedAt.difference(_pausedAt!);
        if (!delta.isNegative) _explicitPausedDuration += delta;
        _pausedAt = null;
      }
      _manualPaused = false;
      _autoPaused = false;
      _stationarySince = null;
      _autoResumeStreak = 0;
      state = RunState.gpsReady;
      notifyListeners();
      error = null;
      _segmentStart = resumedAt;
      _lastSignal = null;
      _latestFix = null;
      _candidate = null;
      _paceWindow.clear();
      accuracy = null;
      _speed = null;
      if (route.isEmpty || route.last.isNotEmpty) route.add([]);
      if (_monotonicNow != null) {
        _monotonicSegmentStart = _monotonicNow();
        _manualActive = true;
      } else {
        _stopwatch.start();
      }
      state = RunState.running;
      await _subscription?.cancel();
      _subscription = Geolocator.getPositionStream(
        locationSettings: _settings(),
      ).listen(_accept, onDone: _lost, onError: (Object _) => _lost());
      unawaited(checkpoint());
      _heartbeat?.cancel();
      _heartbeat = Timer.periodic(const Duration(seconds: 5), (_) {
        if (!active && !_autoPaused) return;
        final currentWall = now();
        if (active &&
            currentWall.difference(_lastSignal ?? _segmentStart!).inSeconds >=
                10) {
          error = 'Weak GPS signal';
          notifyListeners();
        }
        if (_pending.isNotEmpty ||
            _lastHeartbeatCheckpoint == null ||
            currentWall.difference(_lastHeartbeatCheckpoint!).inSeconds >= 10) {
          _lastHeartbeatCheckpoint = currentWall;
          unawaited(checkpoint());
        }
      });
    } catch (_) {
      if (active) _recordingAccounts.remove(store.accountId);
      _stopClock();
      state = RunState.paused;
      error = 'Could not start GPS updates.';
    } finally {
      _transitioning = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _stopClock() {
    if (_monotonicNow != null) {
      if (_manualActive && _monotonicSegmentStart != null) {
        final delta = _monotonicNow() - _monotonicSegmentStart!;
        if (!delta.isNegative) _monotonicAccumulated += delta;
      }
      _monotonicSegmentStart = null;
      _manualActive = false;
    } else {
      _stopwatch.stop();
    }
  }

  void _lost() {
    if (_disposed || !active) return;
    error = 'GPS updates stopped. Check location and then resume.';
    unawaited(pause());
  }

  void _accept(Position fix) {
    if (_disposed || _manualPaused || (!active && !_autoPaused)) return;
    final now = this.now();
    _receivedSamples++;
    accuracy = fix.accuracy;
    if (!fix.accuracy.isFinite ||
        fix.accuracy <= 0 ||
        fix.accuracy > 20 ||
        !(fix.latitude.abs() <= 90 && fix.longitude.abs() <= 180)) {
      _rejectedAccuracy++;
      error = 'Weak GPS signal';
      _candidate = null;
      _speed = null;
      notifyListeners();
      return;
    }
    if (fix.timestamp.isBefore(_segmentStart!) ||
        now.difference(fix.timestamp).inSeconds > 30 ||
        fix.timestamp.difference(now).inSeconds > 5 ||
        (_latestFix != null && !fix.timestamp.isAfter(_latestFix!))) {
      _rejectedStaleOrOrder++;
      return;
    }
    final point = RunCoordinate(
      fix.latitude,
      fix.longitude,
      recordedAt: fix.timestamp,
      accuracy: fix.accuracy,
      altitude:
          fix.altitude.isFinite &&
              (fix.altitudeAccuracy > 0 || fix.altitude != 0)
          ? fix.altitude
          : null,
    );

    // Handle opt-in auto-pause resume hysteresis when auto-paused.
    if (_autoPaused) {
      _lastSignal = now;
      error = null;
      final reportedMoving =
          fix.speed.isFinite &&
          fix.speed >= autoResumeSpeedMps &&
          fix.speed <= runMaxSpeedMetersPerSecond;
      final displacement = _candidate == null
          ? 0.0
          : _candidate!.distanceTo(point);
      final dtCand = _candidate?.recordedAt == null
          ? 0.0
          : fix.timestamp.difference(_candidate!.recordedAt!).inMilliseconds /
                1000.0;
      final impliedMove =
          dtCand > 0 &&
          displacement / dtCand >= autoResumeSpeedMps &&
          displacement / dtCand <= runMaxSpeedMetersPerSecond;
      if (reportedMoving || impliedMove) {
        _autoResumeStreak++;
        _candidate ??= point;
        if (_autoResumeStreak >= autoResumeRequiredSamples) {
          _resumeFromAutoPause(now, point);
        }
      } else {
        _autoResumeStreak = 0;
        _candidate = point;
      }
      notifyListeners();
      return;
    }

    // Use GPS fix timestamp gap (not wall-clock _lastSignal) to stay aligned with gps_validator.py.
    final seconds = _latestFix == null
        ? 0.0
        : fix.timestamp.difference(_latestFix!).inMilliseconds / 1000.0;
    final fixGapSeconds = seconds.floor();
    if (fixGapSeconds > _longestGapSeconds) {
      _longestGapSeconds = fixGapSeconds;
    }
    final gap = _latestFix != null && seconds > 30.0;
    if (gap && route.last.isNotEmpty) {
      route.add([]);
      _candidate = null;
      _paceWindow.clear();
    }
    final segment = route.last;
    final distance = segment.isEmpty ? 0.0 : segment.last.distanceTo(point);
    if (segment.isNotEmpty &&
        (seconds <= 0 || distance / seconds > runMaxSpeedMetersPerSecond)) {
      _rejectedSpeed++;
      return;
    }
    _lastSignal = now;
    error = null;
    final moving =
        fix.speed.isFinite &&
        fix.speed > 0.6 &&
        fix.speed <= runMaxSpeedMetersPerSecond;
    // A short lap may never leave the GPS uncertainty radius. Require two
    // successive displacements in the same direction before counting it.
    final candidate = _candidate;
    var walking = false;
    if (candidate != null && segment.isNotEmpty) {
      final dt =
          fix.timestamp.difference(candidate.recordedAt!).inMilliseconds / 1000;
      if (dt <= 0) return;
      final first = candidate.offsetFrom(segment.last);
      final next = point.offsetFrom(candidate);
      final step = candidate.distanceTo(point);
      final previous = segment.last.distanceTo(candidate);
      final aligned =
          first.x * next.x + first.y * next.y > .8 * previous * step;
      final matchesSpeed =
          moving && (distance / seconds - fix.speed).abs() <= .8;
      walking =
          aligned &&
          previous >= .75 &&
          step >= .75 &&
          dt <= 8 &&
          step / dt <= 3.5 &&
          distance / seconds <= 3.5 &&
          (matchesSpeed
              ? distance >= runGpsMinMovementMeters
              : fix.speed <= 0 && distance >= 5);
    }
    final prevAcc = segment.isEmpty
        ? fix.accuracy
        : (segment.last.accuracy ?? fix.accuracy);
    final serverMovementFloor = math.max(
      runGpsMinMovementMeters,
      0.5 * math.max(prevAcc, fix.accuracy),
    );
    final threshold = moving && fix.accuracy <= 5
        ? serverMovementFloor
        : math.max(serverMovementFloor, fix.accuracy.clamp(4, 20).toDouble());
    if (segment.isEmpty || distance >= threshold || walking) {
      _candidate = null;
      _stationarySince = null;
      segment.add(point);
      _acceptedSamples++;
      if (!_legacy) _pending[_count++] = (route.length - 1, point);
      meters += distance;
      _latestFix = fix.timestamp;
      _updateElevation(point.altitude);
      _updatePaceWindow(fix.timestamp, distance);
      _speed = moving
          ? fix.speed
          : distance > 0
          ? distance / seconds
          : null;
      unawaited(checkpoint());
    } else {
      _rejectedDrift++;
      _candidate = point;
      if (!moving) _speed = null;
      _evaluateAutoPause(fix, now);
    }
    notifyListeners();
  }

  void _updateElevation(double? altitude) {
    if (altitude == null || !altitude.isFinite) return;
    if (_lastElevationAnchor == null) {
      _lastElevationAnchor = altitude;
      return;
    }
    final delta = altitude - _lastElevationAnchor!;
    if (delta >= 3.0) {
      _elevationGainMeters += delta;
      _lastElevationAnchor = altitude;
    } else if (delta <= -3.0) {
      _lastElevationAnchor = altitude;
    }
  }

  void _updatePaceWindow(DateTime time, double stepMeters) {
    _paceWindow.add((time: time, meters: stepMeters));
    final cutoff = time.subtract(const Duration(seconds: 15));
    while (_paceWindow.length > 2 &&
        (_paceWindow.first.time.isBefore(cutoff) || _paceWindow.length > 12)) {
      _paceWindow.removeAt(0);
    }
  }

  void _evaluateAutoPause(Position fix, DateTime currentWall) {
    if (!autoPauseEnabled || _manualPaused || _autoPaused || !active) return;
    final speed = fix.speed;
    final isStationary = !speed.isFinite || speed < autoPauseStationarySpeedMps;
    if (!isStationary) {
      _stationarySince = null;
      return;
    }
    _stationarySince ??= currentWall;
    if (currentWall.difference(_stationarySince!) >= autoPauseStationaryDuration) {
      _autoPaused = true;
      _autoResumeStreak = 0;
      _pausedAt = currentWall;
      _stopClock();
      state = RunState.paused;
      _speed = null;
      unawaited(checkpoint());
    }
  }

  void _resumeFromAutoPause(DateTime resumedAt, RunCoordinate anchorPoint) {
    if (_pausedAt != null) {
      final delta = resumedAt.difference(_pausedAt!);
      if (!delta.isNegative) _explicitPausedDuration += delta;
      _pausedAt = null;
    }
    _autoPaused = false;
    _stationarySince = null;
    _autoResumeStreak = 0;
    _candidate = null;
    _paceWindow.clear();
    if (route.isEmpty || route.last.isNotEmpty) route.add([]);
    _segmentStart = resumedAt;
    _latestFix = anchorPoint.recordedAt;
    route.last.add(anchorPoint);
    _acceptedSamples++;
    if (!_legacy) _pending[_count++] = (route.length - 1, anchorPoint);
    if (_monotonicNow != null) {
      _monotonicSegmentStart = _monotonicNow();
      _manualActive = true;
    } else {
      _stopwatch.start();
    }
    state = RunState.running;
    unawaited(checkpoint());
  }

  Future<void> pause() {
    if (_pausing != null) return _pausing!;
    if (_disposed || (!active && !_autoPaused)) return Future<void>.value();
    final future = _performPause();
    _pausing = future;
    return future.whenComplete(() {
      if (identical(_pausing, future)) _pausing = null;
    });
  }

  Future<void> _performPause() async {
    _recordingAccounts.remove(store.accountId);
    _manualPaused = true;
    _autoPaused = false;
    _stationarySince = null;
    _autoResumeStreak = 0;
    _pausedAt ??= now();
    _stopClock();
    state = RunState.paused;
    _heartbeat?.cancel();
    _speed = null;
    _paceWindow.clear();
    _transitioning = true;
    notifyListeners();
    try {
      await _subscription?.cancel();
      _subscription = null;
      await checkpoint();
    } finally {
      _transitioning = false;
      if (!_disposed) notifyListeners();
    }
  }

  RecordedRun snapshot({DateTime? end}) => RecordedRun(
    id: id,
    started: started,
    ended: end,
    elapsed: elapsed,
    pausedSeconds: pausedDuration.inSeconds,
    elevationGainMeters: _elevationGainMeters,
    pointCount: _count,
    meters: meters,
    route: route.where((leg) => leg.isNotEmpty).map((leg) => [...leg]).toList(),
    autoPauseUsed: autoPauseEnabled,
  );

  Future<void> checkpoint({DateTime? end}) {
    final header = RecordedRun(
      id: id,
      started: started,
      ended: end,
      elapsed: elapsed,
      pausedSeconds: pausedDuration.inSeconds,
      elevationGainMeters: _elevationGainMeters,
      pointCount: _count,
      meters: meters,
      route: const [],
    );
    final count = _count;
    final status = state;
    final currentPaused = pausedDuration;
    final currentElevation = _elevationGainMeters;
    final legacy = _legacy ? snapshot(end: end) : null;
    _writes = _writes.then((_) async {
      final wasFailed = checkpointFailed;
      try {
        if (legacy != null) {
          await store.saveDraft(legacy);
        } else {
          final batch = Map.of(_pending)..removeWhere((i, _) => i >= count);
          await store.record(
            header,
            status,
            count,
            batch,
            end: end,
            pausedDuration: currentPaused,
            elevationGainMeters: currentElevation,
            autoPauseUsed: autoPauseEnabled,
          );
          _pending.removeWhere((i, _) => i < count);
        }
        checkpointFailed = false;
        _checkpointCount++;
      } catch (_) {
        checkpointFailed = true;
        _storageFailureCount++;
      }
      if (!_disposed && checkpointFailed != wasFailed) notifyListeners();
    });
    return _writes;
  }

  Future<RecordedRun> finish() {
    if (busy && _ending == null && _pausing == null) {
      throw StateError('Transition in progress');
    }
    return _ending ??= _finish();
  }

  Future<RecordedRun> _finish() async {
    try {
      final end = now();
      if (_pausing != null) await _pausing;
      await pause();
      await _writes;
      final result = snapshot(end: end);
      state = meters < runMinimumSaveMeters
          ? RunState.aborted
          : RunState.completed;
      await checkpoint(end: end);
      if (checkpointFailed) throw StateError('Recording not saved');
      if (state == RunState.completed && !_legacy) {
        await store.mark(id, RunState.pendingSync);
        state = RunState.pendingSync;
      }
      return result;
    } catch (_) {
      _ending = null;
      state = RunState.paused;
      rethrow;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _heartbeat?.cancel();
    if (active || _autoPaused) {
      _recordingAccounts.remove(store.accountId);
      unawaited(checkpoint());
    }
    _stopClock();
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
