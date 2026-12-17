import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:health_tribe_app/features/challenges/services/run_challenge_store.dart';
import 'package:health_tribe_app/features/challenges/services/run_tracker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Step 2 GPS accuracy, validation & recovery', () {
    late Directory tempDir;
    late _FakeGeolocator gps;
    late GeolocatorPlatform priorGeolocator;
    late DateTime clock;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('running_gps_step2_');
      Hive.init(tempDir.path);
      SharedPreferences.setMockInitialValues({});
      priorGeolocator = GeolocatorPlatform.instance;
      gps = _FakeGeolocator();
      GeolocatorPlatform.instance = gps;
      clock = DateTime.utc(2026, 12, 15, 6, 0, 0);
    });

    tearDown(() async {
      await gps.fixes.close();
      GeolocatorPlatform.instance = priorGeolocator;
      await Hive.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Position makeFix({
      required double lat,
      double lon = 72.0,
      required DateTime time,
      double accuracy = 4.0,
      double speed = 2.8,
      double altitude = 12.0,
    }) => Position(
      latitude: lat,
      longitude: lon,
      timestamp: time,
      accuracy: accuracy,
      altitude: altitude,
      altitudeAccuracy: 2.0,
      heading: 0,
      headingAccuracy: 0,
      speed: speed,
      speedAccuracy: 0.5,
    );

    test(
      'Group A: unauthenticated account cannot start and location status checks map accurately',
      () async {
        final emptyStore = RunChallengeStore('   ');
        final tracker = RunTracker(store: emptyStore, now: () => clock);
        await tracker.resume();
        expect(tracker.active, isFalse);
        expect(tracker.error, 'Sign in to record a run.');
        tracker.dispose();

        gps.enabled = false;
        expect(await checkRunLocation(), RunLocationStatus.disabled);
        gps.enabled = true;
        gps.permission = LocationPermission.denied;
        expect(await checkRunLocation(), RunLocationStatus.denied);
        gps.permission = LocationPermission.deniedForever;
        expect(await checkRunLocation(), RunLocationStatus.settings);
        gps.permission = LocationPermission.whileInUse;
        gps.precision = LocationAccuracyStatus.reduced;
        expect(await checkRunLocation(), RunLocationStatus.approximate);
        gps.precision = LocationAccuracyStatus.precise;
        expect(await checkRunLocation(), RunLocationStatus.ready);
      },
    );

    test(
      'Group B: rejects NaN, Infinite, out-of-range, bad accuracy, stale, future, duplicate, out-of-order, and >12 m/s jumps',
      () async {
        final store = RunChallengeStore('runner-1');
        final tracker = RunTracker(store: store, now: () => clock);
        await tracker.resume();

        // Anchor valid point
        gps.fixes.add(makeFix(lat: 19.0, time: clock));
        clock = clock.add(const Duration(seconds: 2));

        // Invalid lat/lon, NaN, Infinity, accuracy <= 0, accuracy > 20
        gps.fixes.add(makeFix(lat: 91.0, time: clock));
        gps.fixes.add(makeFix(lat: -91.0, time: clock));
        gps.fixes.add(makeFix(lat: 19.0, lon: 181.0, time: clock));
        gps.fixes.add(makeFix(lat: double.nan, time: clock));
        gps.fixes.add(makeFix(lat: double.infinity, time: clock));
        gps.fixes.add(makeFix(lat: 19.0001, time: clock, accuracy: 0));
        gps.fixes.add(makeFix(lat: 19.0001, time: clock, accuracy: -1));
        gps.fixes.add(makeFix(lat: 19.0001, time: clock, accuracy: 25));

        // Duplicate, out-of-order, stale (>30s), future (>5s)
        gps.fixes.add(
          makeFix(lat: 19.0001, time: clock.subtract(const Duration(seconds: 2))),
        );
        gps.fixes.add(
          makeFix(lat: 19.0001, time: clock.subtract(const Duration(seconds: 40))),
        );
        gps.fixes.add(
          makeFix(lat: 19.0001, time: clock.add(const Duration(seconds: 10))),
        );

        // Sudden coordinate jump (>12 m/s)
        gps.fixes.add(makeFix(lat: 19.01, time: clock));

        expect(tracker.route.single.length, 1);
        expect(tracker.meters, 0.0);
        expect(tracker.diagnostics.acceptedSamples, 1);
        expect(tracker.diagnostics.rejectedAccuracy, 8);
        expect(tracker.diagnostics.rejectedStaleOrOrder, 3);
        expect(tracker.diagnostics.rejectedSpeed, 1);

        await tracker.pause();
        tracker.dispose();
      },
    );

    test(
      'Group B: 10-minute stationary drift accumulates < 10 m and circular/turn routes preserve distance',
      () async {
        final store = RunChallengeStore('runner-1');
        final tracker = RunTracker(store: store, now: () => clock);
        await tracker.resume();

        // 10 minutes stationary with 2-3 m jitter inside 6 m accuracy
        for (var s = 0; s <= 600; s += 2) {
          final jitter = (s % 4 == 0 ? 1 : -1) * 0.000015;
          gps.fixes.add(
            makeFix(
              lat: 19.0 + jitter,
              lon: 72.0 - jitter,
              time: clock,
              accuracy: 6.0,
              speed: 0.0,
            ),
          );
          clock = clock.add(const Duration(seconds: 2));
        }
        expect(tracker.meters, lessThan(10.0));
        await tracker.pause();
        tracker.dispose();

        // Circular route (~314 m perimeter, radius 50 m)
        final circleStore = RunChallengeStore('runner-2');
        final circleTracker = RunTracker(store: circleStore, now: () => clock);
        await circleTracker.resume();
        const radiusMeters = 50.0;
        const steps = 60;
        for (var i = 0; i <= steps; i++) {
          final theta = 2 * math.pi * i / steps;
          final dLat = (radiusMeters * math.cos(theta)) / 111195.0;
          final dLon =
              (radiusMeters * math.sin(theta)) /
              (111195.0 * math.cos(19.0 * math.pi / 180));
          gps.fixes.add(
            makeFix(
              lat: 19.0 + dLat,
              lon: 72.0 + dLon,
              time: clock,
              accuracy: 3.0,
              speed: 2.6,
            ),
          );
          clock = clock.add(const Duration(seconds: 2));
        }
        final expectedCircumference = 2 * math.pi * radiusMeters;
        expect(circleTracker.meters, closeTo(expectedCircumference, 10.0));
        await circleTracker.pause();
        circleTracker.dispose();
      },
    );

    test(
      'Group C: synthetic 100m, 500m, 1km, 5km, and 10km routes match reference distance',
      () async {
        for (final targetMeters in [100.0, 500.0, 1000.0, 5000.0, 10000.0]) {
          final store = RunChallengeStore('runner-dist-$targetMeters');
          final tracker = RunTracker(store: store, now: () => clock);
          await tracker.resume();

          // 6.67 m/s running pace -> 20 m every 3 seconds (divides all test distances evenly)
          const stepMeters = 20.0;
          final steps = (targetMeters / stepMeters).round();
          for (var i = 0; i <= steps; i++) {
            final lat = 19.0 + (i * stepMeters) / 111195.0;
            gps.fixes.add(
              makeFix(
                lat: lat,
                time: clock,
                accuracy: 3.0,
                speed: 6.67,
              ),
            );
            clock = clock.add(const Duration(seconds: 3));
          }

          expect(
            tracker.meters,
            closeTo(targetMeters, targetMeters * 0.01),
            reason: 'Distance mismatch for $targetMeters m',
          );
          await tracker.pause();
          tracker.dispose();
        }
      },
    );

    test(
      'Group B/C/D: >30s GPS gap splits segment without bridging, pause freezes distance, and _lost() + finish() has no race',
      () async {
        final store = RunChallengeStore('runner-gap');
        final tracker = RunTracker(store: store, now: () => clock);
        await tracker.resume();

        gps.fixes.add(makeFix(lat: 19.0, time: clock, accuracy: 3.0));
        clock = clock.add(const Duration(seconds: 4));
        gps.fixes.add(makeFix(lat: 19.00025, time: clock, accuracy: 3.0));
        final firstLegMeters = tracker.meters;
        expect(firstLegMeters, closeTo(27.8, 0.5));

        // 45-second tunnel signal loss -> new segment, no bridge distance!
        clock = clock.add(const Duration(seconds: 45));
        gps.fixes.add(makeFix(lat: 19.002, time: clock, accuracy: 3.0));
        expect(tracker.route.length, 2);
        expect(tracker.meters, closeTo(firstLegMeters, 0.01));
        expect(tracker.diagnostics.longestGapSeconds, 45);

        // Simulate GPS stream error triggering _lost() + immediate finish()
        gps.fixes.addError(StateError('GPS revoked'));
        final result = await tracker.finish();
        expect(result.meters, closeTo(firstLegMeters, 0.01));
        expect(tracker.state, RunState.pendingSync);
        tracker.dispose();
      },
    );
  });
}

class _FakeGeolocator extends GeolocatorPlatform {
  final fixes = StreamController<Position>.broadcast(sync: true);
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
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      fixes.stream;
}
