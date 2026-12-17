import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/config/env.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/network/connectivity_monitor.dart';
import '../../providers/running_sync_coordinator.dart';
import '../../services/run_challenge_store.dart';
import '../../services/run_tracker.dart';
import '../../services/running_repository.dart';

const bool kGpsTestMode =
    bool.fromEnvironment('GPS_TEST_MODE') && !kReleaseMode;

const String _gpsTestAccountId = 'gps_test_local_user';

/// Simulated ApiClient for dev-only offline GPS testing (makes zero live API calls).
class _SimulatedRunningApiClient extends ApiClient {
  _SimulatedRunningApiClient() : super(Dio());

  int _seq = 0;

  @override
  Future<T> post<T>(String path, {Object? body, bool skipAuth = false}) async {
    final map = Map<String, dynamic>.from(body! as Map);
    final clientId = map['client_session_id'] as String;
    if (path.endsWith('/start')) {
      return {
            'session_id': 'sim-${++_seq}',
            'client_session_id': clientId,
            'status': 'ACTIVE',
            'validation_status': 'PENDING',
            'distance_metres': 0.0,
          }
          as T;
    }
    if (path.endsWith('/complete')) {
      return {
            'session_id': 'sim-$_seq',
            'client_session_id': clientId,
            'status': 'COMPLETED',
            'validation_status': 'ACCEPTED',
            'distance_metres': 1.0,
            'duration_seconds': 1,
            'challenge_sync_status': 'NOT_IMPLEMENTED',
          }
          as T;
    }
    throw UnimplementedError(path);
  }

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query}) async {
    return const <dynamic>[] as T;
  }
}

RunningRepository createSimulatedOfflineRunningRepository() =>
    ApiRunningRepository(_SimulatedRunningApiClient());

class GpsManualTestScreen extends ConsumerStatefulWidget {
  const GpsManualTestScreen({super.key});

  @override
  ConsumerState<GpsManualTestScreen> createState() =>
      _GpsManualTestScreenState();
}

class _GpsManualTestScreenState extends ConsumerState<GpsManualTestScreen>
    with WidgetsBindingObserver {
  static const _batteryChannel = MethodChannel('com.healthtribe.app/battery');

  late final RunChallengeStore _store = RunChallengeStore(_gpsTestAccountId);
  RunTracker? _tracker;
  RecordedRun? _recoverableDraft;
  List<Map<String, dynamic>> _savedSessions = const [];

  RunLocationStatus _locationStatus = RunLocationStatus.unavailable;
  bool _isOnline = true;
  int? _batteryStart;
  int? _batteryCurrent;
  Timer? _ticker;
  StreamSubscription<bool>? _connSub;
  String? _bannerNotice;

  @override
  void initState() {
    super.initState();
    assert(kGpsTestMode && Env.isDev, 'GPS Test screen is dev-only.');
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(runningSyncCoordinatorProvider)
          .setAuthState(isAuthenticated: true, accountId: _gpsTestAccountId);
    });
    _connSub = ref
        .read(connectivityMonitorProvider)
        .onConnectivityChanged
        .listen((online) {
          if (mounted) setState(() => _isOnline = online);
        });
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_tracker?.active == true) setState(() {});
    });
    unawaited(_refreshEnvironment());
    unawaited(_loadSavedAndDrafts());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive && _tracker?.active == true) {
      unawaited(_tracker!.checkpoint());
    }
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshEnvironment());
      unawaited(_loadSavedAndDrafts());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _connSub?.cancel();
    _tracker?.removeListener(_onTrackerChanged);
    _tracker?.dispose();
    super.dispose();
  }

  void _onTrackerChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _refreshEnvironment() async {
    final loc = await checkRunLocation();
    final online = await ref.read(connectivityMonitorProvider).hasConnection();
    int? battery;
    try {
      battery = await _batteryChannel.invokeMethod<int>('getBatteryLevel');
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _locationStatus = loc;
      _isOnline = online;
      _batteryCurrent = battery;
      _batteryStart ??= battery;
    });
  }

  Future<void> _loadSavedAndDrafts() async {
    await _store.recoverHistory();
    final draft = await _store.loadDraft();
    final headers = await _store.sessions({
      RunState.completed,
      RunState.pendingSync,
      RunState.syncFailed,
      RunState.synced,
      RunState.rejected,
    });
    headers.sort(
      (a, b) => (b['started'] as String? ?? '').compareTo(
        a['started'] as String? ?? '',
      ),
    );
    if (!mounted) return;
    setState(() {
      _recoverableDraft = _tracker == null ? draft : null;
      _savedSessions = headers
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    });
  }

  Future<void> _requestLocationAccess() async {
    var status = await checkRunLocation();
    if (status == RunLocationStatus.disabled) {
      await Geolocator.openLocationSettings();
    } else if (status == RunLocationStatus.settings) {
      await Geolocator.openAppSettings();
    } else if (status == RunLocationStatus.denied ||
        status == RunLocationStatus.approximate) {
      await Geolocator.requestPermission();
    }
    await _refreshEnvironment();
  }

  Future<void> _startNewRun({RecordedRun? draft}) async {
    await _refreshEnvironment();
    if (_locationStatus != RunLocationStatus.ready) {
      await _requestLocationAccess();
      if (_locationStatus != RunLocationStatus.ready) {
        setState(
          () => _bannerNotice =
              'Precise GPS permission & Location Services are required.',
        );
        return;
      }
    }
    _tracker?.removeListener(_onTrackerChanged);
    _tracker?.dispose();
    final tracker = RunTracker(store: _store, draft: draft);
    tracker.addListener(_onTrackerChanged);
    setState(() {
      _tracker = tracker;
      _recoverableDraft = null;
      _batteryStart = _batteryCurrent;
      _bannerNotice = null;
    });
    await tracker.resume();
  }

  Future<void> _finishRun() async {
    final tracker = _tracker;
    if (tracker == null) return;
    try {
      final result = await tracker.finish();
      final savedLocally = result.meters >= runMinimumSaveMeters;
      if (!savedLocally) {
        await _store.saveDraft(null);
      }
      tracker.removeListener(_onTrackerChanged);
      tracker.dispose();
      if (!mounted) return;
      setState(() {
        _tracker = null;
        _bannerNotice = savedLocally
            ? 'Run saved locally on device (${runDistance(result.meters)}).'
            : 'Discarded short run (< ${runMinimumSaveMeters.toInt()} m).';
      });
      if (savedLocally) {
        ref.read(runningSyncCoordinatorProvider).onRunCompleted();
      }
      await _loadSavedAndDrafts();
    } catch (e) {
      if (!mounted) return;
      setState(() => _bannerNotice = 'Could not finish run: $e');
    }
  }

  Future<void> _discardDraft() async {
    final draft = _recoverableDraft;
    if (draft == null) return;
    await _store.record(draft, RunState.aborted, draft.route.expand((e) => e).length, {});
    await _store.saveDraft(null);
    await _loadSavedAndDrafts();
  }

  Future<void> _shareDiagnostics() async {
    final t = _tracker;
    final d = t?.diagnostics ?? const RunDiagnostics();
    final sync = ref.read(runningSyncCoordinatorProvider).status;
    final batteryDelta = (_batteryStart != null && _batteryCurrent != null)
        ? '${_batteryStart! - _batteryCurrent!}%'
        : 'N/A';
    final report = StringBuffer()
      ..writeln('Health Tribe GPS Test — Privacy-Safe Diagnostics')
      ..writeln('GPS Status: ${_locationStatus.name}')
      ..writeln('Internet: ${_isOnline ? "ONLINE" : "OFFLINE"}')
      ..writeln('Battery: ${_batteryCurrent ?? "N/A"}% (Delta: $batteryDelta)')
      ..writeln(
        'Distance: ${t != null ? "${t.meters.toStringAsFixed(1)} m (${(t.meters / 1000).toStringAsFixed(3)} km)" : "No active run"}',
      )
      ..writeln(
        'Active Duration: ${t != null ? runTime(t.elapsed, hours: true) : "00:00:00"}',
      )
      ..writeln('Avg Pace: ${t?.averagePace ?? "— /km"}')
      ..writeln('Samples Received: ${d.receivedSamples}')
      ..writeln('Samples Accepted: ${d.acceptedSamples}')
      ..writeln(
        'Samples Rejected: ${d.rejectedSamples} (acc=${d.rejectedAccuracy}, stale=${d.rejectedStaleOrOrder}, speed=${d.rejectedSpeed}, drift=${d.rejectedDrift})',
      )
      ..writeln('Checkpoints: ${d.checkpointCount} (failures=${d.storageFailureCount})')
      ..writeln('Longest GPS Gap: ${d.longestGapSeconds} s')
      ..writeln('Route Segments: ${d.segmentCount}')
      ..writeln('Sync Phase (Simulated): ${sync.phase.name}')
      ..writeln('Saved Sessions: ${_savedSessions.length}');
    await SharePlus.instance.share(ShareParams(text: report.toString()));
  }

  @override
  Widget build(BuildContext context) {
    final tracker = _tracker;
    final diag = tracker?.diagnostics ?? const RunDiagnostics();
    final syncStatus = ref.watch(runningSyncCoordinatorProvider).status;
    final speed = tracker?.currentSpeed;
    final currentPace = speed == null || speed < 0.3
        ? '— /km'
        : '${runTime(Duration(seconds: (1000 / speed).round()))} /km';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Health Tribe GPS Test'),
        actions: [
          IconButton(
            tooltip: 'Refresh status',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              unawaited(_refreshEnvironment());
              unawaited(_loadSavedAndDrafts());
            },
          ),
          IconButton(
            tooltip: 'Share diagnostics',
            icon: const Icon(Icons.share),
            onPressed: _shareDiagnostics,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: Colors.amber.shade50,
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'DEV ISOLATED GPS TEST MODE • Local Hive storage + Simulated Offline Sync (no production backend calls).',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          if (_bannerNotice != null) ...[
            const SizedBox(height: 8),
            Card(
              color: Colors.green.shade50,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_bannerNotice!),
              ),
            ),
          ],
          if (_recoverableDraft != null) ...[
            const SizedBox(height: 8),
            Card(
              color: Colors.orange.shade50,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Interrupted run found (${runDistance(_recoverableDraft!.meters)} · ${runTime(_recoverableDraft!.elapsed)})',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        ElevatedButton(
                          onPressed: () => _startNewRun(draft: _recoverableDraft),
                          child: const Text('Resume'),
                        ),
                        OutlinedButton(
                          onPressed: _discardDraft,
                          child: const Text('Discard'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Environment',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'GPS: ${_locationStatus.name.toUpperCase()}  |  Accuracy: ${tracker?.accuracy != null ? "±${tracker!.accuracy!.round()} m" : "—"}',
                  ),
                  Text(
                    'Internet: ${_isOnline ? "ON" : "OFF"}  |  Battery: ${_batteryCurrent != null ? "$_batteryCurrent%" : "N/A"}',
                  ),
                  Text('Sync (Simulated): ${syncStatus.phase.name}'),
                  if (_locationStatus != RunLocationStatus.ready)
                    TextButton(
                      onPressed: _requestLocationAccess,
                      child: const Text('Grant / Enable Precise GPS'),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tracker == null
                        ? 'Ready to Record'
                        : tracker.active
                        ? 'Recording Active'
                        : 'Recording Paused',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Distance: ${tracker != null ? "${tracker.meters.toStringAsFixed(1)} m (${(tracker.meters / 1000).toStringAsFixed(3)} km)" : "0.0 m (0.000 km)"}',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    'Active Duration: ${tracker != null ? runTime(tracker.elapsed, hours: true) : "00:00:00"}',
                  ),
                  Text(
                    'Current Pace: $currentPace  |  Avg Pace: ${tracker?.averagePace ?? "— /km"}',
                  ),
                  const Divider(),
                  Text(
                    'Samples: recv=${diag.receivedSamples}, acc=${diag.acceptedSamples}, rej=${diag.rejectedSamples}',
                  ),
                  Text(
                    'Rejected breakdown: acc=${diag.rejectedAccuracy}, stale=${diag.rejectedStaleOrOrder}, speed=${diag.rejectedSpeed}, drift=${diag.rejectedDrift}',
                  ),
                  Text(
                    'Checkpoints: ${diag.checkpointCount} (fail=${diag.storageFailureCount})  |  Segments: ${diag.segmentCount}  |  Max Gap: ${diag.longestGapSeconds}s',
                  ),
                  if (tracker?.error != null)
                    Text(
                      'Tracker notice: ${tracker!.error}',
                      style: const TextStyle(color: Colors.red),
                    ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (tracker == null)
                        ElevatedButton.icon(
                          onPressed: () => _startNewRun(),
                          icon: const Icon(Icons.play_arrow),
                          label: const Text('Start Run'),
                        )
                      else ...[
                        ElevatedButton.icon(
                          onPressed: tracker.busy
                              ? null
                              : (tracker.active ? tracker.pause : tracker.resume),
                          icon: Icon(
                            tracker.active ? Icons.pause : Icons.play_arrow,
                          ),
                          label: Text(tracker.active ? 'Pause' : 'Resume'),
                        ),
                        ElevatedButton.icon(
                          onPressed: tracker.busy ? null : _finishRun,
                          icon: const Icon(Icons.stop),
                          label: const Text('Finish & Save'),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Saved Local Runs (${_savedSessions.length})',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      TextButton(
                        onPressed: () async {
                          await ref
                              .read(runningSyncCoordinatorProvider)
                              .syncNow(
                                trigger: RunningSyncTrigger.manual,
                                force: true,
                              );
                          await _loadSavedAndDrafts();
                        },
                        child: const Text('Retry Sync'),
                      ),
                    ],
                  ),
                  if (_savedSessions.isEmpty)
                    const Text('No saved GPS test runs yet.')
                  else
                    for (final s in _savedSessions)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          '${((s['meters'] as num?)?.toDouble() ?? 0).toStringAsFixed(1)} m · ${runTime(Duration(milliseconds: s['elapsed'] as int? ?? 0))}',
                        ),
                        subtitle: Text(
                          'Local: saved (${s['count']} pts) · Sync: ${s['state']}',
                        ),
                      ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
