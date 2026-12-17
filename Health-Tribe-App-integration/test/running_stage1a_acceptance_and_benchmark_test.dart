import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:health_tribe_app/core/network/connectivity_monitor.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/run_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/run_route_preview.dart';
import 'package:health_tribe_app/features/challenges/providers/running_sync_coordinator.dart';
import 'package:health_tribe_app/features/challenges/services/run_challenge_store.dart';
import 'package:health_tribe_app/features/challenges/services/run_health_dedup.dart';
import 'package:health_tribe_app/features/challenges/services/run_tracker.dart';
import 'package:health_tribe_app/features/challenges/services/running_repository.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Stage 1A Acceptance & Benchmarks', () {
    late Directory tempDir;
    late _FakeGeolocator gps;
    late GeolocatorPlatform priorGeo;
    late DateTime clock;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('stage1a_run_');
      Hive.init(tempDir.path);
      SharedPreferences.setMockInitialValues({});
      priorGeo = GeolocatorPlatform.instance;
      gps = _FakeGeolocator();
      GeolocatorPlatform.instance = gps;
      clock = DateTime.utc(2026, 12, 17, 6, 0, 0);
    });

    tearDown(() async {
      await gps.fixes.close();
      GeolocatorPlatform.instance = priorGeo;
      await Hive.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Position makeFix(
      double lat,
      DateTime time, {
      double lon = 72.0,
      double accuracy = 4.0,
      double speed = 3.0,
      double altitude = 10.0,
    }) => Position(
      latitude: lat,
      longitude: lon,
      timestamp: time,
      accuracy: accuracy,
      altitude: altitude,
      altitudeAccuracy: 1.5,
      heading: 0,
      headingAccuracy: 0,
      speed: speed,
      speedAccuracy: 0.5,
    );

    test(
      'A1: Client/server Haversine parity (R=6371008.8), 10 m/s speed cap, and fix-timestamp gap segmentation',
      () async {
        // 1. Exact WGS-84 mean radius parity check (19.0, 72.0) -> (19.01, 72.01)
        const p1 = RunCoordinate(19.0, 72.0);
        const p2 = RunCoordinate(19.01, 72.01);
        final clientDist = p1.distanceTo(p2);
        // Python distance_calculator.py reference: 6371008.8 * c = 1530.276875... m
        expect(clientDist, closeTo(1530.276875, 0.001));

        // 2. Speed 10.5 m/s (> 10.0 m/s server limit, < old 12.0 m/s client limit) must be rejected!
        final store = RunChallengeStore('parity-user');
        final tracker = RunTracker(store: store, now: () => clock);
        await tracker.resume();
        gps.fixes.add(makeFix(19.0, clock, speed: 3.0));
        clock = clock.add(const Duration(seconds: 2));
        // 21m in 2s = 10.5 m/s -> rejected!
        gps.fixes.add(makeFix(19.0 + 21.0 / 111195.08, clock, speed: 10.5));
        expect(tracker.diagnostics.rejectedSpeed, 1);
        expect(tracker.route.single.length, 1);

        // 3. Stationary drift for 40s (updates wall clock) followed by movement:
        // must split segment because fix-timestamp gap > 30s!
        for (var s = 0; s < 40; s += 5) {
          clock = clock.add(const Duration(seconds: 5));
          // 1.5m jitter inside accuracy -> rejected as drift
          gps.fixes.add(
            makeFix(19.0 + 1.5 / 111195.08, clock, accuracy: 6.0, speed: 0.2),
          );
        }
        clock = clock.add(const Duration(seconds: 5));
        // Valid move 40m after >45s fix-timestamp gap -> new segment, no teleport!
        gps.fixes.add(makeFix(19.0 + 40.0 / 111195.08, clock, speed: 3.0));
        expect(tracker.route.length, 2);
        expect(tracker.diagnostics.longestGapSeconds, greaterThan(30));

        await tracker.pause();
        tracker.dispose();
      },
    );

    test(
      'A2: 1m indoor jitter rejected; elevation hysteresis (3m) and rolling pace work accurately',
      () async {
        final store = RunChallengeStore('elev-pace-user');
        final tracker = RunTracker(store: store, now: () => clock);
        await tracker.resume();

        // 1m jitter must not accumulate or save
        gps.fixes.add(makeFix(19.0, clock, accuracy: 3.0, altitude: 10.0));
        clock = clock.add(const Duration(seconds: 2));
        gps.fixes.add(makeFix(19.00001, clock, accuracy: 3.0, altitude: 11.5));
        expect(tracker.meters, 0.0);

        // Valid 12m step + 5m elevation gain (> 3m hysteresis)
        clock = clock.add(const Duration(seconds: 4));
        gps.fixes.add(
          makeFix(19.0 + 12.0 / 111195.08, clock, accuracy: 3.0, altitude: 15.0),
        );
        // Sub-threshold 1.5m altitude wiggle ignored, then +4m gain counted
        clock = clock.add(const Duration(seconds: 4));
        gps.fixes.add(
          makeFix(19.0 + 24.0 / 111195.08, clock, accuracy: 3.0, altitude: 16.5),
        );
        clock = clock.add(const Duration(seconds: 4));
        gps.fixes.add(
          makeFix(19.0 + 36.0 / 111195.08, clock, accuracy: 3.0, altitude: 19.0),
        );

        expect(tracker.elevationGainMeters, closeTo(9.0, 0.1));
        expect(tracker.rollingSpeed, closeTo(2.57, 0.2));
        expect(tracker.currentSpeed, closeTo(2.57, 0.2));

        final saved = await tracker.finish();
        expect(saved.elevationGainMeters, closeTo(9.0, 0.1));
        expect(tracker.state, RunState.pendingSync);
        tracker.dispose();
      },
    );

    test(
      'B1: Opt-in auto-pause hysteresis (off by default) & authoritative manual pause',
      () async {
        // Default tracker has autoPauseEnabled == false
        final defaultTracker = RunTracker(
          store: RunChallengeStore('auto-off'),
          now: () => clock,
        );
        expect(defaultTracker.autoPauseEnabled, isFalse);
        defaultTracker.dispose();

        // Opt-in auto-pause tracker
        var mono = Duration.zero;
        final tracker = RunTracker(
          store: RunChallengeStore('auto-on'),
          now: () => clock,
          monotonicNow: () => mono,
          autoPauseEnabled: true,
        );
        await tracker.resume();
        gps.fixes.add(makeFix(19.0, clock, speed: 3.0));
        clock = clock.add(const Duration(seconds: 4));
        mono += const Duration(seconds: 4);
        gps.fixes.add(makeFix(19.0 + 12.0 / 111195.08, clock, speed: 3.0));

        // Stationary for 13s (< 0.5 m/s) -> triggers auto-pause
        for (var i = 0; i < 4; i++) {
          clock = clock.add(const Duration(seconds: 4));
          mono += const Duration(seconds: 4);
          gps.fixes.add(
            makeFix(
              19.0 + 12.5 / 111195.08,
              clock,
              accuracy: 6.0,
              speed: 0.1,
            ),
          );
        }
        expect(tracker.isAutoPaused, isTrue);
        expect(tracker.active, isFalse);
        final elapsedAtAutoPause = tracker.elapsed;

        // Time advances 20s while auto-paused -> elapsed stays frozen
        clock = clock.add(const Duration(seconds: 20));
        expect(tracker.elapsed, elapsedAtAutoPause);

        // 1 movement sample is not enough (2 required for hysteresis)
        clock = clock.add(const Duration(seconds: 2));
        gps.fixes.add(makeFix(19.0 + 18.0 / 111195.08, clock, speed: 2.5));
        expect(tracker.isAutoPaused, isTrue);

        // 2nd movement sample -> auto-resumes in a new segment!
        clock = clock.add(const Duration(seconds: 2));
        gps.fixes.add(makeFix(19.0 + 24.0 / 111195.08, clock, speed: 2.5));
        expect(tracker.isAutoPaused, isFalse);
        expect(tracker.active, isTrue);
        expect(tracker.route.length, 2);

        // Manual pause is authoritative: stops subscription & never auto-resumes
        await tracker.pause();
        expect(tracker.isManualPaused, isTrue);
        clock = clock.add(const Duration(seconds: 2));
        gps.fixes.add(makeFix(19.0 + 40.0 / 111195.08, clock, speed: 3.5));
        gps.fixes.add(makeFix(19.0 + 50.0 / 111195.08, clock, speed: 3.5));
        expect(tracker.active, isFalse);
        expect(tracker.isAutoPaused, isFalse);
        tracker.dispose();
      },
    );

    test(
      'C1: RunSubmission total_paused_seconds never fails backend bounds on 0s, paused, or clock-skewed runs',
      () {
        final t0 = DateTime.utc(2026, 12, 17, 7, 0, 0);
        final pts = [
          [
            RunCoordinate(19.0, 72.0, recordedAt: t0, accuracy: 3),
            RunCoordinate(
              19.0003,
              72.0,
              recordedAt: t0.add(const Duration(milliseconds: 500)),
              accuracy: 3,
            ),
          ],
        ];
        // Case 1: Ultra-short < 1s run
        final subShort = RunSubmission(
          RecordedRun(
            id: 's1',
            started: t0,
            elapsed: const Duration(milliseconds: 400),
            meters: 33,
            route: pts,
          ),
          t0.add(const Duration(milliseconds: 500)),
        ).complete;
        final s1Start = DateTime.parse(subShort['started_at'] as String);
        final s1End = DateTime.parse(subShort['ended_at'] as String);
        final wall1 = s1End.difference(s1Start).inMilliseconds / 1000.0;
        final paused1 = subShort['total_paused_seconds'] as int;
        expect(wall1, greaterThanOrEqualTo(1.0));
        expect(paused1, lessThan(wall1));
        expect((wall1 - paused1).floor(), greaterThan(0));

        // Case 2: Heavy pause where elapsed = 400ms and wall = 5.4s
        final subPaused = RunSubmission(
          RecordedRun(
            id: 's2',
            started: t0,
            elapsed: const Duration(milliseconds: 400),
            pausedSeconds: 5,
            meters: 33,
            route: pts,
          ),
          t0.add(const Duration(milliseconds: 5400)),
        ).complete;
        final wall2 = 5.4;
        final paused2 = subPaused['total_paused_seconds'] as int;
        expect(paused2, lessThan(wall2));
        expect((wall2 - paused2).floor(), greaterThan(0));

        // Case 3: Negative clock skew (end < started!)
        final subSkew = RunSubmission(
          RecordedRun(
            id: 's3',
            started: t0,
            elapsed: const Duration(seconds: 10),
            meters: 33,
            route: pts,
          ),
          t0.subtract(const Duration(seconds: 30)),
        ).complete;
        final s3Start = DateTime.parse(subSkew['started_at'] as String);
        final s3End = DateTime.parse(subSkew['ended_at'] as String);
        expect(s3End.isAfter(s3Start), isTrue);
        expect(subSkew['total_paused_seconds'], 0);
      },
    );

    test(
      'C2/F1: Summary-only SharedPreferences migration from legacy 1000-pt record & cross-account isolation',
      () async {
        // Seed legacy SharedPreferences record containing 1,000 raw coordinates
        final storeA = RunChallengeStore('acct-a');
        final legacyCoords = [
          for (var i = 0; i < 1000; i++)
            RunCoordinate(
              19.0 + i * 0.00003,
              72.0,
              recordedAt: clock.add(Duration(seconds: i * 2)),
              accuracy: 4.0,
            ),
        ];
        final legacyRun = RecordedRun(
          id: 'legacy-1000',
          started: clock,
          elapsed: const Duration(seconds: 2000),
          meters: 3330,
          route: [legacyCoords],
        );
        final prefs = await SharedPreferences.getInstance();
        final legacyPayload = jsonEncode({
          'runs': [legacyRun.toJson()],
        });
        await prefs.setString(
          'run_challenge_v1_${Uri.encodeComponent('acct-a')}',
          legacyPayload,
        );

        // recoverHistory migrates raw points into Hive and compacts SharedPreferences!
        final recovered = await storeA.recoverHistory();
        final compactPayload =
            prefs.getString('run_challenge_v1_${Uri.encodeComponent('acct-a')}')!;
        expect(
          compactPayload.length,
          lessThan(legacyPayload.length * 0.05),
        ); // >95% smaller!
        final summary = RecordedRun.fromJson(
          (recovered['runs'] as List).single as Map<String, dynamic>,
        );
        expect(summary.route, isEmpty);
        expect(summary.resolvedPointCount, 1000);

        // On-demand hydration restores all 1,000 points from Hive
        final hydrated = await storeA.hydrateRun(summary);
        expect(hydrated.route.single.length, 1000);

        // Account B & empty account cannot access Account A's runs
        expect(await RunChallengeStore('acct-b').loadActivityHistory(), isEmpty);
        expect(await RunChallengeStore('').loadActivityHistory(), isEmpty);
      },
    );

    test(
      'D1: HealthKit/Health Connect deduplication prevents double counting with GPS runs',
      () {
        final t0 = DateTime.utc(2026, 12, 17, 6, 0);
        final gpsRuns = [
          RecordedGpsRunWindow(
            sessionId: 'gps-1',
            start: t0,
            end: t0.add(const Duration(minutes: 30)),
            distanceMeters: 5000,
          ),
        ];
        final external = [
          // Duplicate from own app source
          ExternalHealthWorkoutInterval(
            start: t0.add(const Duration(minutes: 60)),
            end: t0.add(const Duration(minutes: 70)),
            distanceMeters: 1500,
            sourceId: 'com.healthtribe.app',
          ),
          // Overlapping watch workout during the same GPS run
          ExternalHealthWorkoutInterval(
            start: t0.add(const Duration(minutes: 1)),
            end: t0.add(const Duration(minutes: 29)),
            distanceMeters: 4950,
            sourceName: 'Apple Watch',
          ),
          // Manual entry (excluded)
          ExternalHealthWorkoutInterval(
            start: t0.add(const Duration(hours: 2)),
            end: t0.add(const Duration(hours: 2, minutes: 10)),
            distanceMeters: 2000,
            isManualEntry: true,
          ),
          // Separate afternoon walk from Health Connect (valid, non-overlapping)
          ExternalHealthWorkoutInterval(
            start: t0.add(const Duration(hours: 5)),
            end: t0.add(const Duration(hours: 5, minutes: 20)),
            distanceMeters: 1200,
            sourceName: 'Google Fit',
          ),
        ];

        final total = RunHealthDeduplication.aggregateDeduplicatedDistanceMeters(
          gpsRuns: gpsRuns,
          externalWorkouts: external,
        );
        expect(total, 6200.0); // 5000 + 1200 only!
      },
    );

    testWidgets(
      'B2: RunChallengePage supports general running without active challenge or rewards',
      (tester) async {
        final box = await tester.runAsync(() => Hive.openBox('running_v1_b2'));
        final store = RunChallengeStore(
          'general-runner',
          boxOpener: () async => box!,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              walletAccountProvider.overrideWithValue('general-runner'),
              runningSyncCoordinatorProvider.overrideWith(
                (ref) => RunningSyncCoordinator(
                  repositoryFactory: () => _DummyRepo(),
                  connectivity: _FakeConnectivityMonitor(),
                ),
              ),
            ],
            child: MaterialApp(
              home: RunChallengePage(
                accountId: 'general-runner',
                store: store,
              ),
            ),
          ),
        );
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
        await tester.pump();

        expect(find.text('Run your way'), findsWidgets);
        expect(find.text('General running activity'), findsOneWidget);
        expect(find.text('Start your first run'), findsOneWidget);
        expect(find.textContaining('1 m daily'), findsNothing);
        expect(find.text('Hold to start challenge'), findsNothing);
      },
    );

    test(
      'E1: Performance & memory benchmark across 1,000, 5,000, and 20,000 GPS points',
      () async {
        for (final count in [1000, 5000, 20000]) {
          // Realistic curved outdoor track (~4.5m per 2s step with gentle turns)
          final points = [
            for (var i = 0; i < count; i++)
              RunCoordinate(
                19.0 + i * 0.00004,
                72.0 + math.sin(i * 0.005) * 0.001,
                recordedAt: clock.add(Duration(seconds: i * 2)),
                accuracy: 4.0,
              ),
          ];
          final run = RecordedRun(
            id: 'bench-$count',
            started: clock,
            ended: clock.add(Duration(seconds: count * 2)),
            elapsed: Duration(seconds: count * 2),
            meters: count * 4.5,
            route: [points],
          );

          // 1. Legacy full-route JSON vs Summary-only SharedPreferences serialization
          final swLegacy = Stopwatch()..start();
          final legacyBytes = utf8.encode(jsonEncode(run.toJson())).length;
          swLegacy.stop();

          final swSummary = Stopwatch()..start();
          final summaryBytes =
              utf8.encode(jsonEncode(run.toSummaryJson())).length;
          swSummary.stop();

          // 2. Hive record + recoverHistory benchmark
          final store = RunChallengeStore('bench-user-$count');
          final additions = <int, (int, RunCoordinate)>{
            for (var i = 0; i < count; i++) i: (0, points[i]),
          };
          final swHive = Stopwatch()..start();
          await store.record(
            run,
            RunState.completed,
            count,
            additions,
            end: run.ended,
          );
          await store.mark(run.id, RunState.pendingSync);
          swHive.stop();

          final swRecover = Stopwatch()..start();
          await store.recoverHistory();
          swRecover.stop();

          // 3. RunRouteCache initial build + incremental 1-point append + pan/zoom + RDP reduction
          final cache = RunRouteCache();
          final swMapBuild = Stopwatch()..start();
          final initialPaths = cache.resolve(
            [points],
            const Size(360, 200),
            points.last,
            Offset.zero,
            1.0,
          )!;
          swMapBuild.stop();

          final extendedPoints = [
            ...points,
            RunCoordinate(
              19.0 + count * 0.00004,
              72.0,
              recordedAt: clock.add(Duration(seconds: count * 2 + 2)),
              accuracy: 4.0,
            ),
          ];
          final swMapAppend = Stopwatch()..start();
          cache.resolve(
            [extendedPoints],
            const Size(360, 200),
            extendedPoints.last,
            Offset.zero,
            1.0,
          );
          swMapAppend.stop();

          final swMapPan = Stopwatch()..start();
          cache.resolve(
            [extendedPoints],
            const Size(360, 200),
            extendedPoints.last,
            const Offset(24, -12),
            1.0,
          );
          swMapPan.stop();

          expect(summaryBytes, lessThan(1024));
          expect(summaryBytes, lessThan(legacyBytes ~/ 20));
          expect(
            initialPaths.renderedVertexCount,
            lessThanOrEqualTo(count),
          );

          // ignore: avoid_print
          print(
            'BENCH_STAGE1A count=$count legacy_bytes=$legacyBytes summary_bytes=$summaryBytes '
            'legacy_json_ms=${swLegacy.elapsedMilliseconds} summary_json_ms=${swSummary.elapsedMilliseconds} '
            'hive_record_ms=${swHive.elapsedMilliseconds} recover_ms=${swRecover.elapsedMilliseconds} '
            'map_build_ms=${swMapBuild.elapsedMilliseconds} map_append_ms=${swMapAppend.elapsedMilliseconds} '
            'map_pan_ms=${swMapPan.elapsedMilliseconds} rdp_vertices=${initialPaths.renderedVertexCount}',
          );
        }
      },
    );
  });
}

class _FakeGeolocator extends GeolocatorPlatform {
  final fixes = StreamController<Position>.broadcast(sync: true);

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;

  @override
  Future<LocationAccuracyStatus> getLocationAccuracy() async =>
      LocationAccuracyStatus.precise;

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      fixes.stream;
}

class _FakeConnectivityMonitor implements ConnectivityMonitor {
  @override
  Stream<bool> get onConnectivityChanged => const Stream<bool>.empty();

  @override
  Future<bool> hasConnection() async => true;

  @override
  void dispose() {}
}

class _DummyRepo implements RunningRepository {
  @override
  Future<RunReceipt> complete(RunSubmission request) =>
      throw UnimplementedError();

  @override
  Future<RunReceipt> detail(String sessionId) => throw UnimplementedError();

  @override
  Future<List<RunReceipt>> history() async => const [];

  @override
  Future<RunReceipt> start(RunSubmission request) => throw UnimplementedError();
}
