import 'dart:async';
import 'dart:io';
import 'package:hive/hive.dart';

import 'package:health_tribe_app/features/challenges/services/running_repository.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_overview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:health_tribe_app/features/challenges/presentation/screens/run_tracking_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/run_challenge_ui.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/run_route_preview.dart';
import 'package:health_tribe_app/features/challenges/services/run_challenge_store.dart';
import 'package:health_tribe_app/features/challenges/services/run_tracker.dart';
import 'package:health_tribe_app/features/challenges/services/run_your_way_widget.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('running panel paints tappable tiles on its own Material', (
    tester,
  ) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RunPanel(
            padding: 0,
            child: ListTile(
              title: const Text('Destination'),
              onTap: () => tapped = true,
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Destination'));
    await tester.pumpAndSettle();
    expect(tapped, isTrue);
    expect(tester.takeException(), isNull);
  });

  test(
    'daily goal combines same-day runs without carrying extra distance forward',
    () {
      final start = DateTime(2026, 12, 13, 12);
      RecordedRun run(String id, int day, double meters) => RecordedRun(
        id: id,
        started: start.add(Duration(days: day - 1)),
        elapsed: const Duration(seconds: 30),
        meters: meters,
        route: const [],
      );

      const goal = 1000.0;
      final snapshot = RunYourWayWidget.snapshot(
        joined: start,
        runs: [run('a', 1, goal / 2), run('b', 1, goal / 2), run('c', 3, goal)],
        goalMeters: goal,
      );

      expect(snapshot['startDate'], '2026-12-13');
      expect(snapshot['recordedDays'], [1, 3]);
      expect(snapshot['distance'], '2');
      expect(snapshot['target'], '10 days');
      expect(snapshot['remaining'], '8 days');
      expect(snapshot['progress'], 20);

      final firstDay = RunDailyProgress(
        start,
        [run('long', 1, 1500)],
        goalMeters: goal,
      );
      expect(firstDay.complete, isFalse);
      expect(firstDay.creditedMeters, goal);
      final rejected = RecordedRun.fromJson({
        ...run('rejected', 2, goal).toJson(),
        'rejected': true,
      });
      final retry = rejected.withPhoto('selfie.jpg').withPublication(
        RunVisibility.statsOnly, const [], includePhoto: false,
      );
      final restored = RecordedRun.fromJson(retry.toJson());
      expect(restored.sharePhoto, isFalse);
      expect(restored.rejected, isTrue);
      expect(
        RunDailyProgress(start, [restored], goalMeters: goal).creditedMeters,
        0,
      );
      expect(
        RunYourWayWidget.snapshot(
          joined: start,
          runs: [restored],
          goalMeters: goal,
        )['recordedDays'],
        isEmpty,
      );
      expect(firstDay.metersOn(2), 0);
      expect(firstDay.completedDays, {1});
      final runs = [
        for (var day = 0; day <= 11; day++)
          if (day != 5) run('day$day', day, goal),
      ];
      expect(RunDailyProgress(start, runs, goalMeters: goal).complete, isFalse);
      expect(
        RunYourWayWidget.snapshot(
          joined: start,
          runs: runs,
          goalMeters: goal,
        )['progress'],
        90,
      );
      runs.add(run('five', 5, goal));
      expect(RunDailyProgress(start, runs, goalMeters: goal).complete, isTrue);
      expect(
        RunYourWayWidget.snapshot(
          joined: start,
          runs: runs,
          goalMeters: goal,
        )['progress'],
        100,
      );

      // Without structured challenge config (goalMeters == null), runs record distance
      // without fabricating challenge completions or reward credit.
      final generalOnly = RunDailyProgress(null, [run('gen', 1, 500)]);
      expect(generalOnly.hasChallengeGoal, isFalse);
      expect(generalOnly.totalMeters, 500);
      expect(generalOnly.completedDays, isEmpty);
      expect(generalOnly.creditedMeters, 0);
      expect(generalOnly.complete, isFalse);
    },
  );

  test(
    'public route removes protected points and never bridges a protected zone',
    () {
      const zone = RunPrivacyZone(
        place: RunPlace(name: 'Home', coordinate: RunCoordinate(19, 72)),
        center: RunCoordinate(19, 72.0003),
        radius: 150,
      );
      const first = RunCoordinate(19, 72);
      const outsideLeft = RunCoordinate(19, 71.997);
      const farLeft = RunCoordinate(19, 71.996);
      const outsideRight = RunCoordinate(19, 72.003);
      const farRight = RunCoordinate(19, 72.004);
      const last = RunCoordinate(19, 72.0004);
      final result = publicRunRoute(
        [
          [first, farLeft, outsideLeft, outsideRight, farRight, last],
        ],
        [zone],
      );
      expect(result, [
        [farLeft, outsideLeft],
        [outsideRight, farRight],
      ]);
      expect(
        publicRunRoute(
          [
            [first, last],
          ],
          [zone],
        ),
        isEmpty,
      );
    },
  );

  test('stats-only post image is independent of private route', () async {
    final started = DateTime(2026, 12, 13, 8);
    RecordedRun run(List<List<RunCoordinate>> points) => RecordedRun(
      id: 'example',
      started: started,
      elapsed: const Duration(minutes: 9),
      meters: 1500,
      route: points,
    );
    final a = await renderRunPost(
      run(const [
        [RunCoordinate(19, 72), RunCoordinate(19.002, 72)],
      ]),
      const [],
    );
    final b = await renderRunPost(
      run(const [
        [RunCoordinate(10, 34), RunCoordinate(10.004, 35)],
      ]),
      const [],
    );
    expect(a, b);
    expect(runPace(1500, const Duration(minutes: 9)), '6:00 /km');
  });

  test(
    'official configuration round trips without local targets or credit',
    () {
      final data = {
        'challenge_id': 'event',
        'config_version_id': 'v',
        'enrollment_id': 'e',
        'duration_days': 23,
        'target_distance': 12.5,
        'target_unit': 'km',
        'aggregation_type': 'SUM',
        'completion_rules': {'minimum': 2},
        'confirmed_progress': 3.5,
      };
      final overview = OfficialChallengeOverview.fromJson(data);
      final restored = OfficialChallengeOverview.fromJson(
        overview.toJson(),
      ).running!;
      expect(OfficialRunConfig.matches('RUNNING', null), isTrue);
      expect(OfficialRunConfig.matches('STEPS', ['STEP_COUNT']), isFalse);
      expect(restored.durationDays, 23);
      expect(restored.target, 12.5);
      expect(restored.confirmedProgress, 3.5);
      expect(OfficialRunConfig.parse({...data, 'duration_days': null}), isNull);
    },
  );

  testWidgets('live map follows new fixes and paints no bridge between legs', (
    tester,
  ) async {
    final route = <List<RunCoordinate>>[
      [const RunCoordinate(0, -.0008), const RunCoordinate(0, -.0006)],
    ];
    Future<void> draw() =>
        tester.pumpWidget(MaterialApp(home: LiveRunMap(route)));
    RunRoutePainter painter() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<RunRoutePainter>()
        .single;
    await draw();
    expect(painter().center, route.first.last);
    route.add([const RunCoordinate(0, -.0002), const RunCoordinate(0, 0)]);
    await draw();
    expect(painter().center, route.last.last);
    void render(Canvas canvas) => painter().paint(canvas, const Size(300, 200));
    expect(
      render,
      paints
        ..path()
        ..path()
        ..circle()
        ..circle(),
    );
    expect(
      render,
      isNot(
        paints
          ..path()
          ..path()
          ..path(),
      ),
    );
    await tester.drag(find.byType(LiveRunMap), const Offset(90, 0));
    await tester.pump(const Duration(milliseconds: 350));
    expect(painter().pan, isNot(Offset.zero));
  });

  group('offline recorder', () {
    late _Location gps;
    late RunChallengeStore store;
    late RunTracker tracker;
    setUp(() async {
      final prior = GeolocatorPlatform.instance;
      final dir = await Directory.systemTemp.createTemp();
      Hive.init(dir.path);
      SharedPreferences.setMockInitialValues({});
      gps = _Location();
      GeolocatorPlatform.instance = gps;
      store = RunChallengeStore('a');
      tracker = RunTracker(store: store);
      addTearDown(() async {
        tracker.dispose();
        await gps.fixes.close();
        GeolocatorPlatform.instance = prior;
        await Hive.close();
        await dir.delete(recursive: true);
      });
    });
    test(
      'five minutes walking short laps with 12 m accuracy counts movement',
      () async {
        tracker.dispose();
        var time = DateTime.utc(2026, 12, 13);
        tracker = RunTracker(store: store, now: () => time);
        await tracker.resume();
        for (var seconds = 0; seconds <= 300; seconds += 2) {
          final metres = 8 - (8 - seconds % 16).abs();
          gps.fixes.add(_fix(10 + metres / 111195, time, 12, speed: 1));
          time = time.add(const Duration(seconds: 2));
        }
        await tracker.pause();
        expect(tracker.meters, closeTo(300, 5));
        expect((await store.loadDraft())!.meters, tracker.meters);
      },
    );

    test('stationary drift and weak GPS do not add walking distance', () async {
      await tracker.resume();
      final now = DateTime.now();
      for (var i = 0; i <= 5; i++) {
        gps.fixes.add(
          _fix(
            10 + (i % 2) * .00005,
            now.add(Duration(seconds: i)),
            12,
            speed: 0,
          ),
        );
      }
      gps.fixes.add(_fix(10.0001, now.add(const Duration(seconds: 6)), 45));
      await tracker.pause();
      expect(tracker.meters, 0);
    });

    Future<void> record() async {
      await Future.wait([tracker.resume(), tracker.resume()]);
      final now = DateTime.now();
      gps.fixes.add(_fix(10, now, 4));
      gps.fixes.add(_fix(11, now.add(const Duration(seconds: 1)), 2));
      gps.fixes.add(_fix(10.00025, now.add(const Duration(seconds: 4)), 4));
      expect(tracker.route.single.length, 2);
      expect(tracker.meters, closeTo(27.8, .5));
    }

    test(
      'a second tracker cannot start while recording, paused time stays frozen',
      () async {
        await record();
        final duplicate = RunTracker(store: store);
        await duplicate.resume();
        expect(duplicate.active, isFalse);
        duplicate.dispose();
        await tracker.pause();
        final paused = tracker.elapsed;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(tracker.elapsed, paused);
        expect(tracker.currentSpeed, isNull);
      },
    );

    test(
      'interruption with no explicit pause restores the last committed fixes',
      () async {
        await record();
        await tracker.checkpoint();
        final draft = await RunChallengeStore('a').loadDraft();
        expect(draft!.route.single.length, 2);
        expect(draft.route.single.first.recordedAt, isNotNull);
        await tracker.pause();
      },
    );

    test(
      'disabled, denied, permanently denied and approximate do not record',
      () async {
        gps.enabled = false;
        expect(await checkRunLocation(), RunLocationStatus.disabled);
        gps.enabled = true;
        gps.permission = LocationPermission.denied;
        await tracker.resume();
        expect(tracker.active, isFalse);
        expect(await checkRunLocation(), RunLocationStatus.denied);
        gps.permission = LocationPermission.deniedForever;
        expect(await checkRunLocation(), RunLocationStatus.settings);
        gps.permission = LocationPermission.whileInUse;
        gps.precision = LocationAccuracyStatus.reduced;
        expect(await checkRunLocation(), RunLocationStatus.approximate);
        expect(await store.loadDraft(), isNull);
      },
    );

    test('GPS loss pauses, abort leaves no upload', () async {
      await tracker.resume();
      gps.fixes.addError(StateError('unavailable'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(tracker.active, isFalse);
      await tracker.finish();
      expect(tracker.state, RunState.aborted);
      expect(await store.sessions({RunState.pendingSync}), isEmpty);
    });

    test(
      'restart restores samples paused, isolated by account, and finish is idempotent',
      () async {
        await record();
        await tracker.checkpoint();
        await tracker.pause();
        final elapsed = tracker.elapsed;
        tracker.dispose();
        await Hive.close();
        final draft = await RunChallengeStore('a').loadDraft();
        tracker = RunTracker(store: store, draft: draft);
        expect(tracker.state, RunState.paused);
        expect(tracker.elapsed.inMilliseconds, elapsed.inMilliseconds);
        expect(await RunChallengeStore('b').loadDraft(), isNull);
        expect(tracker.route.first.first.accuracy, 4);
        await tracker.resume();
        gps.fixes.add(_fix(12, DateTime.now(), 4));
        await Future.wait([tracker.finish(), tracker.finish()]);
        await tracker.resume();
        expect(tracker.active, isFalse);
        expect(tracker.meters, closeTo(27.8, .5));
        expect(await store.loadDraft(), isNull);
        final header = (await store.sessions({RunState.pendingSync})).single;
        final run = await store.restore(header);
        expect(run.id, hasLength(36));
        expect((await store.recoverHistory())['runs'], hasLength(1));
        expect((await store.recoverHistory())['runs'], hasLength(1));
        final body = RunSubmission(
          run,
          DateTime.parse(header['ended_at']),
        ).complete;
        final points = body['points'] as List;
        expect(points.map((p) => p['segment_index']), [0, 0, 1]);
        expect(points.map((p) => p['sequence_number']), [0, 1, 2]);
        expect(points.first['recorded_at'], endsWith('Z'));
      },
    );

    test(
      'retry serializes duplicate calls, checks ownership and never trusts fixture success',
      () async {
        await record();
        await tracker.finish();
        var account = 'b';
        final repo = _Fixture();
        final queue = RunningQueue(store, repo, () => account);
        await queue.retry();
        expect(repo.starts, 0);
        account = 'a';
        repo.afterStart = () => account = 'b';
        await queue.retry();
        expect(repo.completions, 0);
        account = 'a';
        repo.afterStart = null;
        await Future.wait([queue.retry(), queue.retry()]);
        expect(repo.completions, 1);
        expect(await store.sessions({RunState.pendingSync}), hasLength(1));
        repo.status = 'offline';
        await queue.retry();
        expect(await store.sessions({RunState.syncFailed}), hasLength(1));
        repo.status = 'rejected';
        await queue.retry();
        await queue.retry();
        expect(repo.completions, 3);
        expect(await store.sessions({RunState.rejected}), hasLength(1));
      },
    );
  });

  test(
    'existing precise permission is reused, inaccurate fixes are dropped and resume does not bridge a pause',
    () async {
      final temp = await Directory.systemTemp.createTemp();
      Hive.init(temp.path);
      addTearDown(() async {
        await Hive.close();
        await temp.delete(recursive: true);
      });
      SharedPreferences.setMockInitialValues({});
      final prior = GeolocatorPlatform.instance;
      final location = _Location();
      GeolocatorPlatform.instance = location;
      final store = RunChallengeStore('runner-test');
      final tracker = RunTracker(store: store);
      addTearDown(() async {
        tracker.dispose();
        await location.fixes.close();
        GeolocatorPlatform.instance = prior;
      });

      expect(await checkRunLocation(), RunLocationStatus.ready);
      await tracker.resume();
      final now = DateTime.now();
      location.fixes.add(_fix(19, now, 3));
      // 1m indoor jitter must NOT be counted as GPS movement (< 3.0 m floor).
      location.fixes.add(
        _fix(19.00001, now.add(const Duration(seconds: 1)), 3),
      );
      expect(tracker.meters, 0);
      location.fixes.add(_fix(19.009, now.add(const Duration(seconds: 2)), 60));
      location.fixes.add(
        _fix(19.00025, now.add(const Duration(seconds: 5)), 3),
      );
      await tracker.pause();
      final firstDistance = tracker.meters;
      expect(firstDistance, greaterThanOrEqualTo(runMinimumSaveMeters));
      expect(firstDistance, closeTo(27.8, 1));
      expect((await store.loadDraft())?.meters, closeTo(27.8, 1));

      await tracker.resume();
      location.fixes.add(_fix(19.01, DateTime.now(), 3));
      final result = await tracker.finish();
      expect(result.route.length, 2);
      expect(result.meters, firstDistance);
      expect(location.permissionRequests, 0);
    },
  );

  testWidgets('scoped running SVG assets render with flutter_svg', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              SvgPicture.asset(runKettlebellSvg, width: 64, height: 64),
              SvgPicture.asset(runMonsterSvg, width: 64, height: 64),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SvgPicture), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  test(
    'route cache reuses projected paths and invalidates on route or zoom change',
    () {
      final cache = RunRouteCache();
      final route = [
        [const RunCoordinate(19.0, 72.0), const RunCoordinate(19.001, 72.0)],
        [const RunCoordinate(19.002, 72.0), const RunCoordinate(19.003, 72.0)],
      ];
      final first = cache.resolve(
        route,
        const Size(300, 160),
        null,
        Offset.zero,
        1.0,
      );
      final second = cache.resolve(
        route,
        const Size(300, 160),
        null,
        Offset.zero,
        1.0,
      );
      expect(identical(first, second), isTrue);
      expect(cache.recomputeCount, 1);
      expect(first!.segments.length, 2);

      final zoomed = cache.resolve(
        route,
        const Size(300, 160),
        null,
        Offset.zero,
        2.0,
      );
      expect(identical(first, zoomed), isFalse);
      expect(cache.recomputeCount, 2);
    },
  );

  testWidgets(
    'map geography toggle switches background without altering route',
    (tester) async {
      const route = [
        [RunCoordinate(19.0, 72.0), RunCoordinate(19.001, 72.0)],
      ];
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: RunRoutePreview(route: route, showMapGeography: true),
          ),
        ),
      );
      expect(
        tester
            .widget<ColoredBox>(
              find.descendant(
                of: find.byType(RunRoutePreview),
                matching: find.byType(ColoredBox),
              ),
            )
            .color,
        runMapColor,
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: RunRoutePreview(route: route, showMapGeography: false),
          ),
        ),
      );
      expect(
        tester
            .widget<ColoredBox>(
              find.descendant(
                of: find.byType(RunRoutePreview),
                matching: find.byType(ColoredBox),
              ),
            )
            .color,
        runSurface,
      );
    },
  );

  test(
    'checkpoint does not emit redundant notifyListeners when unchanged',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('run_notify_test');
      addTearDown(() async {
        await Hive.close();
        await dir.delete(recursive: true);
      });
      Hive.init(dir.path);
      final tracker = RunTracker(store: RunChallengeStore('a'));
      var notifications = 0;
      tracker.addListener(() => notifications++);
      await tracker.checkpoint();
      expect(notifications, 0);
      tracker.dispose();
    },
  );

  testWidgets(
    'tracking page hides unavailable stride and toggles map geography without changing route',
    (tester) async {
      tester.view.physicalSize = const Size(720, 1640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final location = _Location()..enabled = false;
      GeolocatorPlatform.instance = location;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [walletAccountProvider.overrideWithValue('a')],
          child: MaterialApp(
            home: RunTrackingPage(
              store: RunChallengeStore('a'),
              day: 1,
              metersBeforeRun: 0,
              zones: const [],
              draft: RecordedRun(
                id: 'draft-1',
                started: DateTime(2026, 1, 1),
                elapsed: const Duration(minutes: 2),
                meters: 250,
                route: const [
                  [RunCoordinate(19.0, 72.0), RunCoordinate(19.002, 72.0)],
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Avg. stride (unavailable)'), findsNothing);
      expect(find.text('Average speed'), findsOneWidget);
      expect(find.text('Line only'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('run_map_geography_toggle')));
      await tester.pump();
      expect(find.text('Show map'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}

Position _fix(
  double latitude,
  DateTime time,
  double accuracy, {
  double speed = 2,
}) => Position(
  latitude: latitude,
  longitude: 72,
  timestamp: time,
  accuracy: accuracy,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: speed,
  speedAccuracy: 1,
);

class _Location extends GeolocatorPlatform {
  final fixes = StreamController<Position>.broadcast(sync: true);
  int permissionRequests = 0;
  bool enabled = true;
  LocationPermission permission = LocationPermission.whileInUse;
  LocationAccuracyStatus precision = LocationAccuracyStatus.precise;

  @override
  Future<bool> isLocationServiceEnabled() async => enabled;
  @override
  Future<LocationPermission> checkPermission() async => permission;
  @override
  Future<LocationAccuracyStatus> getLocationAccuracy() async => precision;
  @override
  Future<LocationPermission> requestPermission() async {
    permissionRequests++;
    return LocationPermission.whileInUse;
  }

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      fixes.stream;
}

class _Fixture implements RunningRepository {
  int starts = 0, completions = 0;
  String status = 'synced';
  void Function()? afterStart;
  @override
  Future<RunReceipt> start(RunSubmission request) async {
    starts++;
    afterStart?.call();
    return RunReceipt.fromJson({...request.start, 'status': 'started'});
  }

  @override
  Future<RunReceipt> complete(RunSubmission request) async {
    completions++;
    if (status == 'offline') throw const SocketException('Offline');
    return RunReceipt.fromJson({
      ...request.start,
      'session_id': 'server',
      'status': status,
      'distance_metres': 12,
    });
  }

  @override
  Future<List<RunReceipt>> history() async => [];
  @override
  Future<RunReceipt> detail(String sessionId) async => RunReceipt.fromJson({
    'session_id': sessionId,
    'client_session_id': 'client',
    'status': 'synced',
    'distance_metres': 12,
  });
}
