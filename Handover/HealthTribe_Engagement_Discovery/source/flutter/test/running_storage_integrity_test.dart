import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/features/challenges/services/run_challenge_store.dart';
import 'package:health_tribe_app/features/challenges/services/run_tracker.dart';
import 'package:health_tribe_app/features/challenges/services/running_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Group G/H: Storage integrity, HTTP status matrix & 7-day boundaries', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('running_store_step2a_');
      Hive.init(tempDir.path);
      SharedPreferences.setMockInitialValues({});
    });

    tearDown(() async {
      await Hive.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<void> seedRun(
      RunChallengeStore store,
      String id,
      DateTime started, {
      int pointCount = 3,
    }) async {
      final ended = started.add(const Duration(minutes: 10));
      final additions = <int, (int, RunCoordinate)>{
        for (var i = 0; i < pointCount; i++)
          i: (
            0,
            RunCoordinate(
              19.0 + i * 0.0001,
              72.0,
              recordedAt: started.add(Duration(seconds: i * 2)),
              accuracy: 4.0,
            ),
          ),
      };
      await store.record(
        RecordedRun(
          id: id,
          started: started,
          elapsed: const Duration(minutes: 10),
          meters: 1000,
          route: const [],
        ),
        RunState.completed,
        pointCount,
        additions,
        end: ended,
      );
      await store.mark(id, RunState.pendingSync);
    }

    test('rejected runs stay in history without giving day credit', () async {
      final store = RunChallengeStore('rejected-history');
      final start = DateTime(2026, 12, 15, 12);
      await seedRun(store, 'rejected', start);
      await store.recoverHistory();
      await store.mark('rejected', RunState.rejected);
      final data = await store.recoverHistory();
      final run = RecordedRun.fromJson((data['runs'] as List).single);
      expect(run.meters, 1000);
      expect(run.rejected, isTrue);
      expect(RunDailyProgress(start, [run]).completedDays, isEmpty);
    });

    test(
      'G15-G18: HTTP 400/403/404/408/429/500/502/503/504 classification preserves local GPS data',
      () async {
        final store = RunChallengeStore('http-matrix');
        final t0 = DateTime.utc(2026, 12, 15, 6, 0, 0);

        // Transient HTTP codes: 408, 429, 500, 502, 503, 504 -> syncFailed + permanentFailure != true
        for (final code in [408, 429, 500, 502, 503, 504]) {
          final id = '10000000-0000-4000-8000-000000000$code';
          await seedRun(store, id, t0);
          final api = _StatusApiClient(code);
          final queue = RunningQueue(
            store,
            ApiRunningRepository(api),
            () => 'http-matrix',
          );
          final res = await queue.syncPending(force: true);
          expect(res.pendingCount, 1, reason: 'HTTP $code should stay retryable');
          final h = await store.sessionHeader(id);
          expect(h?['permanent_failure'], isNot(true));
          await store.mark(id, RunState.rejected); // isolate next iteration
        }

        // Permanent HTTP codes: 400, 404 -> permanentFailure == true
        var expectedPerm = 0;
        for (final code in [400, 404]) {
          expectedPerm++;
          final id = '20000000-0000-4000-8000-000000000$code';
          await seedRun(store, id, t0);
          final api = _StatusApiClient(code);
          final queue = RunningQueue(
            store,
            ApiRunningRepository(api),
            () => 'http-matrix',
          );
          final res = await queue.syncPending(force: true);
          expect(res.permanentFailedCount, expectedPerm);
          final h = await store.sessionHeader(id);
          expect(h?['permanent_failure'], isTrue);
          expect(h?['count'], 3); // Original GPS points preserved!
        }

        // Auth HTTP 403 -> authRequired, preserves pendingSync
        const id403 = '30000000-0000-4000-8000-000000000403';
        await seedRun(store, id403, t0);
        final queue403 = RunningQueue(
          store,
          ApiRunningRepository(_StatusApiClient(403)),
          () => 'http-matrix',
        );
        final res403 = await queue403.syncPending(force: true);
        expect(res403.authRequired, isTrue);
        expect(
          (await store.sessionHeader(id403))?['state'],
          RunState.pendingSync.name,
        );
      },
    );

    test(
      'H07/H09/H10/H11: legacy format preserved, retry metadata survives restart, and recoverHistory never duplicates',
      () async {
        final store = RunChallengeStore('legacy-user');
        // Legacy draft without running_v1 journal
        final legacy = RecordedRun(
          id: 'legacy-1',
          started: DateTime(2026, 12, 10, 7, 0),
          elapsed: const Duration(minutes: 15),
          meters: 2000,
          route: const [
            [RunCoordinate(19.0, 72.0), RunCoordinate(19.01, 72.0)],
          ],
        );
        await store.saveDraft(legacy);
        expect((await store.loadDraft())?.id, 'legacy-1');
        expect(await store.hasPendingUploads(), isFalse);

        // Pending run + retry metadata survives Hive close/reopen
        const pendingId = '40000000-0000-4000-8000-000000000001';
        await seedRun(store, pendingId, DateTime.utc(2026, 12, 15, 7, 0));
        await RunningQueue(
          store,
          ApiRunningRepository(_StatusApiClient(503)),
          () => 'legacy-user',
        ).syncPending(force: true);

        await Hive.close();
        Hive.init(tempDir.path);

        final reopenedHeader = await store.sessionHeader(pendingId);
        expect(reopenedHeader?['attempt_count'], 1);
        expect(reopenedHeader?['next_retry_at'], isNotNull);

        // Repeated recoverHistory() never duplicates runs
        final firstHist = await store.recoverHistory();
        final secondHist = await store.recoverHistory();
        expect((firstHist['runs'] as List).length, 1);
        expect((secondHist['runs'] as List).length, 1);
      },
    );

    test(
      'STORE-02..19: failed checkpoint, insufficient storage on finish, recovery of last checkpoint, and retry success',
      () async {
        final priorGeo = GeolocatorPlatform.instance;
        final gps = _FakeGeo();
        GeolocatorPlatform.instance = gps;
        addTearDown(() async {
          await gps.fixes.close();
          GeolocatorPlatform.instance = priorGeo;
        });

        final realBox = await Hive.openBox('running_v1');
        var failWrites = false;
        final faultyBox = _FaultyBox(realBox, shouldFail: () => failWrites);
        final store = RunChallengeStore(
          'fault-user',
          boxOpener: () async => faultyBox,
        );

        var clock = DateTime.utc(2026, 12, 15, 8, 0, 0);
        final tracker = RunTracker(store: store, now: () => clock);
        await tracker.resume();

        // 1. Successful coordinate checkpoints
        gps.fixes.add(_geoFix(19.0, clock));
        clock = clock.add(const Duration(seconds: 2));
        gps.fixes.add(_geoFix(19.0001, clock));
        await tracker.checkpoint();
        expect(tracker.checkpointFailed, isFalse);
        expect(tracker.diagnostics.checkpointCount, greaterThanOrEqualTo(1));

        // 2. Simulate insufficient storage during coordinate checkpoint (STORE-02/07)
        failWrites = true;
        clock = clock.add(const Duration(seconds: 2));
        gps.fixes.add(_geoFix(19.0002, clock));
        await tracker.checkpoint();
        expect(tracker.checkpointFailed, isTrue);
        expect(tracker.diagnostics.storageFailureCount, greaterThanOrEqualTo(1));

        // 3. Final save fails -> finish() throws, keeps paused state & preserves earlier checkpoint (STORE-06/14)
        await expectLater(tracker.finish(), throwsStateError);
        expect(tracker.state, RunState.paused);
        final draft = await store.loadDraft();
        expect(draft, isNotNull);
        expect(draft!.id, tracker.id);

        // 4. Storage becomes available again -> finish() succeeds without duplicating (STORE-17/19)
        failWrites = false;
        final finished = await tracker.finish();
        expect(finished.id, tracker.id);
        expect(tracker.state, RunState.pendingSync);
        expect(tracker.checkpointFailed, isFalse);

        final pending = await store.sessions({RunState.pendingSync});
        expect(pending.length, 1);
        tracker.dispose();
      },
    );
  });
}

Position _geoFix(double lat, DateTime time) => Position(
  latitude: lat,
  longitude: 72.0,
  timestamp: time,
  accuracy: 3.0,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 3.0,
  speedAccuracy: 0.5,
);

class _FakeGeo extends GeolocatorPlatform {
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

class _FaultyBox implements Box<dynamic> {
  _FaultyBox(this._inner, {required this.shouldFail});
  final Box<dynamic> _inner;
  final bool Function() shouldFail;

  @override
  Future<void> putAll(Map<dynamic, dynamic> entries) async {
    if (shouldFail()) throw const FileSystemException('No space left on device');
    return _inner.putAll(entries);
  }

  @override
  Future<void> put(dynamic key, dynamic value) async {
    if (shouldFail()) throw const FileSystemException('No space left on device');
    return _inner.put(key, value);
  }

  @override
  Future<void> flush() async {
    if (shouldFail()) throw const FileSystemException('No space left on device');
    return _inner.flush();
  }

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      _inner.get(key, defaultValue: defaultValue);

  @override
  Iterable<dynamic> get keys => _inner.keys;

  @override
  Future<void> deleteAll(Iterable<dynamic> keys) => _inner.deleteAll(keys);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StatusApiClient extends ApiClient {
  _StatusApiClient(this.statusCode) : super(Dio());
  final int statusCode;

  @override
  Future<T> post<T>(String path, {Object? body, bool skipAuth = false}) async {
    final map = Map<String, dynamic>.from(body! as Map);
    final clientId = map['client_session_id'] as String;
    if (path.endsWith('/start')) {
      return {
            'session_id': 'srv-1',
            'client_session_id': clientId,
            'status': 'ACTIVE',
            'validation_status': 'PENDING',
            'distance_metres': 0.0,
          }
          as T;
    }
    throw ApiException(
      code: 'HTTP_$statusCode',
      message: 'Simulated HTTP $statusCode',
      status: statusCode,
    );
  }
}
