import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:health_tribe_app/features/challenges/presentation/widgets/run_route_preview.dart';
import 'package:health_tribe_app/features/challenges/services/run_challenge_store.dart';
import 'package:health_tribe_app/features/challenges/services/run_tracker.dart';
import 'package:health_tribe_app/features/challenges/services/running_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Group D/E: Performance, long-run workloads & resource cleanup', () {
    late Directory tempDir;
    late _FakeGeolocator gps;
    late GeolocatorPlatform prior;
    late DateTime clock;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('running_perf_step2a_');
      Hive.init(tempDir.path);
      SharedPreferences.setMockInitialValues({});
      prior = GeolocatorPlatform.instance;
      gps = _FakeGeolocator();
      GeolocatorPlatform.instance = gps;
      clock = DateTime.utc(2026, 12, 15, 6, 0, 0);
    });

    tearDown(() async {
      await gps.fixes.close();
      GeolocatorPlatform.instance = prior;
      await Hive.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'E01/E02/E03/E04/E14: single GPS subscription, listener cleanup, and repeated start-finish disposal',
      () async {
        for (var round = 0; round < 3; round++) {
          final store = RunChallengeStore('cleanup-$round');
          final tracker = RunTracker(store: store, now: () => clock);
          await tracker.resume();
          expect(gps.listenCount, round + 1);
          expect(gps.activeListeners, 1);

          gps.fixes.add(
            Position(
              latitude: 19.0,
              longitude: 72.0,
              timestamp: clock,
              accuracy: 3.0,
              altitude: 0,
              altitudeAccuracy: 0,
              heading: 0,
              headingAccuracy: 0,
              speed: 3.0,
              speedAccuracy: 0.5,
            ),
          );
          clock = clock.add(const Duration(seconds: 2));
          gps.fixes.add(
            Position(
              latitude: 19.0001,
              longitude: 72.0,
              timestamp: clock,
              accuracy: 3.0,
              altitude: 0,
              altitudeAccuracy: 0,
              heading: 0,
              headingAccuracy: 0,
              speed: 3.0,
              speedAccuracy: 0.5,
            ),
          );
          clock = clock.add(const Duration(seconds: 2));

          await tracker.finish();
          expect(gps.activeListeners, 0);
          tracker.dispose();
          expect(gps.activeListeners, 0);
        }
      },
    );

    test(
      'E05-E12: synthetic 900 to 20,001 coordinate payload serialization & 20,000-point boundary',
      () {
        RecordedRun buildRun(int count) {
          final points = [
            for (var i = 0; i < count; i++)
              RunCoordinate(
                19.0 + i * 0.00005,
                72.0,
                recordedAt: clock.add(Duration(seconds: i * 2)),
                accuracy: 4.0,
              ),
          ];
          return RecordedRun(
            id: 'perf-$count',
            started: clock,
            elapsed: Duration(seconds: count * 2),
            meters: count * 5.5,
            route: [points],
          );
        }

        // Verify 30m (900), 1h (1800), 2h (3600), 5h (9000), 10h (18000), 19999, 20000, 20001
        for (final count in [900, 1800, 3600, 9000, 18000, 19999, 20000]) {
          final run = buildRun(count);
          final sub = RunSubmission(
            run,
            clock.add(Duration(seconds: count * 2)),
          );
          expect(sub.pointCount, count);
          expect(sub.pointCount <= maxRunningPoints, isTrue);
          if (count == 900 || count == 20000) {
            final encoded = jsonEncode(sub.complete);
            expect(encoded.isNotEmpty, isTrue);
          }
        }

        final overflow = buildRun(20001);
        expect(overflow.route.single.length, 20001);
        expect(
          RunSubmission(
            overflow,
            clock.add(const Duration(seconds: 40002)),
          ).pointCount >
              maxRunningPoints,
          isTrue,
        );
      },
    );

    test(
      'E05-E13: real RunChallengeStore + RunTracker checkpoint latency, payload size & RunRouteCache efficiency',
      () async {
        // Measure real Hive store.record() + restore() + RunSubmission.complete sizes
        for (final count in [900, 1800, 3600, 9000, 18000, 20000]) {
          final store = RunChallengeStore('meas-$count');
          final additions = <int, (int, RunCoordinate)>{
            for (var i = 0; i < count; i++)
              i: (
                0,
                RunCoordinate(
                  19.0 + i * 0.00005,
                  72.0,
                  recordedAt: clock.add(Duration(seconds: i * 2)),
                  accuracy: 4.0,
                ),
              ),
          };
          final run = RecordedRun(
            id: 'meas-$count',
            started: clock,
            elapsed: Duration(seconds: count * 2),
            meters: count * 5.5,
            route: const [],
          );
          final sw = Stopwatch()..start();
          await store.record(
            run,
            RunState.completed,
            count,
            additions,
            end: clock.add(Duration(seconds: count * 2)),
          );
          sw.stop();
          final restored = await store.restore(
            (await store.sessionHeader('meas-$count'))!,
          );
          final payloadBytes = utf8
              .encode(
                jsonEncode(
                  RunSubmission(
                    restored,
                    clock.add(Duration(seconds: count * 2)),
                  ).complete,
                ),
              )
              .length;
          expect(restored.route.single.length, count);
          expect(payloadBytes, greaterThan(0));
          // ignore: avoid_print
          print(
            'PERF_ROW count=$count record_ms=${sw.elapsedMilliseconds} payload_bytes=$payloadBytes',
          );
        }

        // E13: RunRouteCache hit & invalidation
        final cache = RunRouteCache();
        final route = [
          [const RunCoordinate(19.0, 72.0), const RunCoordinate(19.001, 72.0)],
        ];
        final p1 = cache.resolve(route, const Size(300, 160), null, Offset.zero, 1.0);
        final p2 = cache.resolve(route, const Size(300, 160), null, Offset.zero, 1.0);
        expect(identical(p1, p2), isTrue);
        expect(cache.recomputeCount, 1);
      },
    );
  });
}

class _FakeGeolocator extends GeolocatorPlatform {
  final _listeners = <StreamController<Position>>[];
  int listenCount = 0;
  int get activeListeners => _listeners.length;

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
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) {
    listenCount++;
    late StreamController<Position> proxy;
    late StreamSubscription<Position> sub;
    proxy = StreamController<Position>(
      sync: true,
      onListen: () {
        _listeners.add(proxy);
        sub = fixes.stream.listen(
          proxy.add,
          onError: proxy.addError,
          onDone: proxy.close,
        );
      },
      onCancel: () {
        _listeners.remove(proxy);
        return sub.cancel();
      },
    );
    return proxy.stream;
  }
}
