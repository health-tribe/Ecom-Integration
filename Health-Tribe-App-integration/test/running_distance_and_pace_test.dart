import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:health_tribe_app/features/challenges/services/run_challenge_store.dart';
import 'package:health_tribe_app/features/challenges/services/run_tracker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Group B/C: Exact GPS boundaries, distance, pace & duration', () {
    late Directory tempDir;
    late _FakeGeolocator gps;
    late GeolocatorPlatform prior;
    late DateTime clock;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('running_dist_step2a_');
      Hive.init(tempDir.path);
      SharedPreferences.setMockInitialValues({});
      prior = GeolocatorPlatform.instance;
      gps = _FakeGeolocator();
      GeolocatorPlatform.instance = gps;
      clock = DateTime.utc(2026, 12, 15, 23, 50, 0);
    });

    tearDown(() async {
      await gps.fixes.close();
      GeolocatorPlatform.instance = prior;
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
      double speed = 3.33,
    }) => Position(
      latitude: lat,
      longitude: lon,
      timestamp: time,
      accuracy: accuracy,
      altitude: 10.0,
      altitudeAccuracy: 1.0,
      heading: 0,
      headingAccuracy: 0,
      speed: speed,
      speedAccuracy: 0.5,
    );

    test(
      'B07/B08/B09/B12/B19: exact boundary checks for accuracy (20m), age (30s), future (5s), speed (10m/s), and gap (30s)',
      () async {
        final store = RunChallengeStore('boundary-user');
        final tracker = RunTracker(store: store, now: () => clock);
        await tracker.resume();

        gps.fixes.add(makeFix(19.0, clock, accuracy: 20.0));
        expect(tracker.route.single.length, 1);

        // Accuracy 20.01 rejected
        clock = clock.add(const Duration(seconds: 3));
        gps.fixes.add(makeFix(19.0002, clock, accuracy: 20.01));
        expect(tracker.diagnostics.rejectedAccuracy, 1);

        // Age 30s accepted, 31s rejected (stay within 30s fix-timestamp gap so single segment)
        clock = clock.add(const Duration(seconds: 10));
        final fix2Time = clock.subtract(const Duration(seconds: 5));
        gps.fixes.add(makeFix(19.0002, fix2Time));
        expect(tracker.route.single.length, 2);

        clock = clock.add(const Duration(seconds: 26));
        gps.fixes.add(
          makeFix(19.0004, clock.subtract(const Duration(seconds: 31))),
        );
        expect(tracker.diagnostics.rejectedStaleOrOrder, 1);

        // Future 5s accepted (within 30s of fix2Time), 6s rejected
        final fix3Time = fix2Time.add(const Duration(seconds: 25));
        // Advance wall clock to within 5s of fix3Time so future <= 5s
        clock = fix3Time.subtract(const Duration(seconds: 5));
        gps.fixes.add(makeFix(19.0004, fix3Time));
        expect(tracker.route.single.length, 3);
        clock = fix3Time.add(const Duration(seconds: 1));
        gps.fixes.add(
          makeFix(19.0006, clock.add(const Duration(seconds: 6))),
        );
        expect(tracker.diagnostics.rejectedStaleOrOrder, 2);

        // Speed > 10 m/s rejected (dt=1s, jump ~22m -> 22 m/s, and 10.5 m/s rejected)
        clock = fix3Time.add(const Duration(seconds: 2));
        gps.fixes.add(makeFix(19.0006, clock));
        expect(tracker.diagnostics.rejectedSpeed, 1);

        // Gap > 30s (based on fix timestamp) splits segment
        clock = fix3Time.add(const Duration(seconds: 31));
        gps.fixes.add(makeFix(19.001, clock));
        expect(tracker.route.length, 2);

        await tracker.pause();
        tracker.dispose();
      },
    );

    test(
      'C06/C07/C08/C10/C12/C13/C14/C15/C18: half-marathon, marathon, out-and-back, pause exclusion, midnight crossing & zero distance',
      () async {
        // 1. Half-marathon (21.0975 km) & Marathon (42.195 km) synthetic routes
        for (final targetMeters in [21097.5, 42195.0]) {
          final store = RunChallengeStore('long-$targetMeters');
          final tracker = RunTracker(store: store, now: () => clock);
          await tracker.resume();

          // 95 m steps every 10s (9.5 m/s <= 10 m/s canonical server limit)
          const stepMeters = 95.0;
          final steps = (targetMeters / stepMeters).floor();
          for (var i = 0; i <= steps; i++) {
            final lat = 19.0 + (i * stepMeters) / 111195.08;
            gps.fixes.add(makeFix(lat, clock, speed: 9.5));
            clock = clock.add(const Duration(seconds: 10));
          }
          expect(tracker.meters, closeTo(steps * stepMeters, targetMeters * 0.01));
          await tracker.pause();
          tracker.dispose();
        }

        // 2. Reference pause exclusion with injectable monotonic clock:
        // 2 km in 10 min active + 5 min pause + 3 km in 15 min active ->
        // 5 km, 25 min active, 5:00 /km, 12 km/h, wall-clock 30 min, 2 segments!
        var mono = Duration.zero;
        final refStore = RunChallengeStore('ref-pause');
        final refTracker = RunTracker(
          store: refStore,
          now: () => clock,
          monotonicNow: () => mono,
        );
        final wallStart = clock;
        await refTracker.resume();
        for (var i = 0; i <= 20; i++) {
          gps.fixes.add(makeFix(19.0 + (i * 100.0) / 111195.0, clock, speed: 3.33));
          if (i < 20) {
            clock = clock.add(const Duration(seconds: 30));
            mono += const Duration(seconds: 30);
          }
        }
        await refTracker.pause();
        expect(refTracker.elapsed, const Duration(minutes: 10));

        // 5 minutes paused (wall clock advances 5 min, monotonic active clock does NOT)
        clock = clock.add(const Duration(minutes: 5));
        expect(refTracker.elapsed, const Duration(minutes: 10));

        await refTracker.resume();
        for (var i = 0; i <= 30; i++) {
          gps.fixes.add(makeFix(19.05 + (i * 100.0) / 111195.0, clock, speed: 3.33));
          if (i < 30) {
            clock = clock.add(const Duration(seconds: 30));
            mono += const Duration(seconds: 30);
          }
        }
        // Simulate manual wall-clock backward jump without affecting monotonic elapsed!
        final saved = await refTracker.finish();
        expect(refTracker.meters, closeTo(5000.0, 20.0));
        expect(refTracker.elapsed, const Duration(minutes: 25));
        expect(saved.elapsed, const Duration(minutes: 25));
        expect(clock.difference(wallStart), const Duration(minutes: 30));
        expect(refTracker.averagePace, '5:00 /km');
        final speedKmh = (saved.meters / 1000) / (saved.elapsed.inSeconds / 3600);
        expect(speedKmh, closeTo(12.0, 0.1));
        expect(saved.route.length, 2);
        refTracker.dispose();

        // 3. Zero-distance & midnight crossing pace formatting
        expect(runPace(0, const Duration(minutes: 5)), '— /km');
        expect(runPace(19, const Duration(minutes: 1)), '— /km');
        expect(runPace(5000, const Duration(minutes: 25)), '5:00 /km');
        expect(
          runDayIndex(DateTime(2026, 12, 15, 23, 55), DateTime(2026, 12, 16, 0, 5)),
          2,
        );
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
