import 'dart:async';
import 'package:uuid/uuid.dart';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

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
  }) : _monotonicNow = monotonicNow,
       started = draft?.started ?? now(),
       id = draft?.id ?? const Uuid().v4(),
       state = draft == null ? RunState.idle : RunState.paused,
       _count = draft?.route.expand((leg) => leg).length ?? 0,
       _legacy =
           draft?.route.expand((leg) => leg).any((p) => p.recordedAt == null) ??
           false,
       route = draft?.route.map((segment) => [...segment]).toList() ?? [],
       meters = draft?.meters ?? 0,
       _savedDuration = draft?.elapsed ?? Duration.zero;

  static final _recordingAccounts = <String>{};
  final DateTime Function() now;
  final Duration Function()? _monotonicNow;
  final RunChallengeStore store;
  final DateTime started;
  final String id;
  final List<List<RunCoordinate>> route;
  final Stopwatch _stopwatch = Stopwatch();
  final Duration _savedDuration;
  Duration _monotonicAccumulated = Duration.zero;
  Duration? _monotonicSegmentStart;
  bool _manualActive = false;
  StreamSubscription<Position>? _subscription;
  DateTime? _latestFix;
  RunCoordinate? _candidate;
  bool get waitingForMovement => active && _candidate != null && meters == 0;
  DateTime? _segmentStart, _lastSignal;
  Timer? _heartbeat;
  final bool _legacy;
  int _count;
  final _pending = <int, (int, RunCoordinate)>{};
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
  double? get currentSpeed =>
      _lastSignal == null || now().difference(_lastSignal!).inSeconds > 8
      ? null
      : _speed;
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
    if (kIsWeb)
      return const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 0,
      );
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => AndroidSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 0,
        intervalDuration: const Duration(seconds: 2),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'Run in progress',
          notificationText: 'Health Tribe is recording your active run.',
          enableWakeLock: true,
        ),
      ),
      TargetPlatform.iOS => AppleSettings(
        accuracy: LocationAccuracy.best,
        activityType: ActivityType.fitness,
        distanceFilter: 0,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: true,
      ),
      _ => const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 0,
      ),
    };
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
      if (_disposed) return;
      if (!_recordingAccounts.add(store.accountId)) {
        error = 'Another run is already active.';
        return;
      }
      state = RunState.gpsReady;
      notifyListeners();
      error = null;
      _segmentStart = now();
      _lastSignal = null;
      _latestFix = null;
      _candidate = null;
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
      _subscription = Geolocator.getPositionStream(
        locationSettings: _settings(),
      ).listen(_accept, onDone: _lost, onError: (Object _) => _lost());
      unawaited(checkpoint());
      _heartbeat = Timer.periodic(const Duration(seconds: 5), (_) {
        if (!active) return;
        if (now().difference(_lastSignal ?? _segmentStart!).inSeconds >= 10) {
          error = 'Weak GPS signal';
          notifyListeners();
        }
        unawaited(checkpoint());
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
    if (_disposed || !active) return;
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
    final gapSeconds = _lastSignal == null
        ? 0
        : now.difference(_lastSignal!).inSeconds;
    if (gapSeconds > _longestGapSeconds) {
      _longestGapSeconds = gapSeconds;
    }
    final gap = _lastSignal != null && gapSeconds > 30;
    final seconds = _latestFix == null
        ? 0.0
        : fix.timestamp.difference(_latestFix!).inMilliseconds / 1000;
    if (gap && route.last.isNotEmpty) {
      route.add([]);
      _candidate = null;
    }
    final segment = route.last;
    final distance = segment.isEmpty ? 0.0 : segment.last.distanceTo(point);
    if (segment.isNotEmpty && (seconds <= 0 || distance / seconds > 12)) {
      _rejectedSpeed++;
      return;
    }
    _lastSignal = now;
    error = null;
    final moving = fix.speed.isFinite && fix.speed > 0.6 && fix.speed <= 12;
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
          (matchesSpeed ? distance >= 2 : fix.speed <= 0 && distance >= 5);
    }
    final threshold = moving && fix.accuracy <= 5
        ? runMinimumSaveMeters
        : fix.accuracy.clamp(4, 20);
    if (segment.isEmpty || distance >= threshold || walking) {
      _candidate = null;
      segment.add(point);
      _acceptedSamples++;
      if (!_legacy) _pending[_count++] = (route.length - 1, point);
      meters += distance;
      _latestFix = fix.timestamp;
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
    }
    notifyListeners();
  }

  Future<void> pause() {
    if (_pausing != null) return _pausing!;
    if (_disposed || !active) return Future<void>.value();
    final future = _performPause();
    _pausing = future;
    return future.whenComplete(() {
      if (identical(_pausing, future)) _pausing = null;
    });
  }

  Future<void> _performPause() async {
    _recordingAccounts.remove(store.accountId);
    _stopClock();
    state = RunState.paused;
    _heartbeat?.cancel();
    _speed = null;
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

  RecordedRun snapshot() => RecordedRun(
    id: id,
    started: started,
    elapsed: elapsed,
    meters: meters,
    route: route.where((leg) => leg.isNotEmpty).map((leg) => [...leg]).toList(),
  );

  Future<void> checkpoint({DateTime? end}) {
    final header = RecordedRun(
      id: id,
      started: started,
      elapsed: elapsed,
      meters: meters,
      route: const [],
    );
    final count = _count;
    final status = state;
    final legacy = _legacy ? snapshot() : null;
    _writes = _writes.then((_) async {
      final wasFailed = checkpointFailed;
      try {
        if (legacy != null) {
          await store.saveDraft(legacy);
        } else {
          final batch = Map.of(_pending)..removeWhere((i, _) => i >= count);
          await store.record(header, status, count, batch, end: end);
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
      final result = snapshot();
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
    if (active) {
      _recordingAccounts.remove(store.accountId);
      unawaited(checkpoint());
    }
    _stopClock();
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
