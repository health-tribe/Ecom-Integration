import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/core/network/connectivity_monitor.dart';
import 'package:health_tribe_app/features/challenges/providers/running_sync_coordinator.dart';
import 'package:health_tribe_app/features/challenges/services/run_challenge_store.dart';
import 'package:health_tribe_app/features/challenges/services/running_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Running offline sync & coordinator', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('running_sync_test_');
      Hive.init(tempDir.path);
      SharedPreferences.setMockInitialValues({});
    });

    tearDown(() async {
      await Hive.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<void> seedCompletedRun(
      RunChallengeStore store, {
      required String id,
      required DateTime started,
      required DateTime ended,
      int pointCount = 3,
      double meters = 1200,
    }) async {
      final additions = <int, (int, RunCoordinate)>{};
      for (var i = 0; i < pointCount; i++) {
        additions[i] = (
          0,
          RunCoordinate(
            19.0 + i * 0.0001,
            72.0,
            recordedAt: started.add(Duration(seconds: i * 2)),
            accuracy: 4.0,
          ),
        );
      }
      final run = RecordedRun(
        id: id,
        started: started,
        elapsed: ended.difference(started),
        meters: meters,
        route: const [],
      );
      await store.record(
        run,
        RunState.completed,
        pointCount,
        additions,
        end: ended,
      );
      await store.mark(id, RunState.pendingSync);
    }

    test(
      'offline run survives restart and syncs automatically when connectivity returns',
      () async {
        final store = RunChallengeStore('user-a');
        final started = DateTime.utc(2026, 12, 15, 6, 0, 0);
        final ended = started.add(const Duration(minutes: 25));
        await seedCompletedRun(
          store,
          id: '11111111-1111-4111-8111-111111111111',
          started: started,
          ended: ended,
          meters: 5000,
        );

        final connectivity = _FakeConnectivity(online: false);
        final transport = _FakeRunningApiClient();

        // First session: offline at startup -> stays pending without hitting API.
        final coordinator1 = RunningSyncCoordinator(
          repositoryFactory: () => ApiRunningRepository(transport),
          connectivity: connectivity,
        );
        coordinator1.setAuthState(isAuthenticated: true, accountId: 'user-a');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(coordinator1.status.phase, RunningSyncPhase.waitingForInternet);
        expect(coordinator1.status.pendingCount, 1);
        expect(transport.startCalls, 0);
        coordinator1.dispose();

        // Simulate app restart with Hive re-opened and connectivity restored on Discover.
        await Hive.close();
        Hive.init(tempDir.path);
        final coordinator2 = RunningSyncCoordinator(
          repositoryFactory: () => ApiRunningRepository(transport),
          connectivity: connectivity,
        );
        coordinator2.setAuthState(isAuthenticated: true, accountId: 'user-a');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(coordinator2.status.phase, RunningSyncPhase.waitingForInternet);
        expect(transport.completeCalls, 0);

        // Internet returns while user is on Discover (no running screen open).
        connectivity.emit(true);
        for (var i = 0; i < 100 && coordinator2.status.phase != RunningSyncPhase.synced; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }

        expect(transport.startCalls, 1);
        expect(transport.completeCalls, 1);
        expect(coordinator2.status.phase, RunningSyncPhase.synced);
        expect(coordinator2.status.syncedCount, 1);

        final header = await store.sessionHeader(
          '11111111-1111-4111-8111-111111111111',
        );
        expect(header?['state'], RunState.synced.name);
        expect(header?['session_id'], 'srv-1');
        expect(header?['confirmed_metres'], 5020.0);
        coordinator2.dispose();
      },
    );

    test(
      'permanent oversized payload does not block other eligible runs',
      () async {
        final store = RunChallengeStore('user-a');
        final t0 = DateTime.utc(2026, 12, 15, 5, 0, 0);
        await seedCompletedRun(
          store,
          id: '22222222-2222-4222-8222-222222222221',
          started: t0,
          ended: t0.add(const Duration(hours: 6)),
          pointCount: maxRunningPoints + 1,
          meters: 42000,
        );
        await seedCompletedRun(
          store,
          id: '22222222-2222-4222-8222-222222222222',
          started: t0.add(const Duration(hours: 7)),
          ended: t0.add(const Duration(hours: 7, minutes: 20)),
          pointCount: 4,
          meters: 3000,
        );

        final transport = _FakeRunningApiClient();
        final queue = RunningQueue(
          store,
          ApiRunningRepository(transport),
          () => 'user-a',
        );
        final result = await queue.syncPending(force: true);

        expect(result.permanentFailedCount, 1);
        expect(result.syncedCount, 1);
        expect(transport.completeCalls, 1);

        final oversized = await store.sessionHeader(
          '22222222-2222-4222-8222-222222222221',
        );
        expect(oversized?['state'], RunState.syncFailed.name);
        expect(oversized?['permanent_failure'], isTrue);
        expect(oversized?['last_error_category'], 'permanentOversizedPayload');
        expect(oversized?['count'], maxRunningPoints + 1);

        final valid = await store.sessionHeader(
          '22222222-2222-4222-8222-222222222222',
        );
        expect(valid?['state'], RunState.synced.name);
      },
    );

    test(
      'transient failure schedules backoff and bypasses network wait on reconnect',
      () async {
        final store = RunChallengeStore('user-a');
        var clock = DateTime.utc(2026, 12, 15, 7, 0, 0);
        final started = clock.subtract(const Duration(minutes: 15));
        await seedCompletedRun(
          store,
          id: '33333333-3333-4333-8333-333333333333',
          started: started,
          ended: clock,
        );

        final transport = _FakeRunningApiClient()
          ..nextCompleteError = const SocketException('Network unreachable');
        final queue = RunningQueue(
          store,
          ApiRunningRepository(transport),
          () => 'user-a',
          now: () => clock,
        );

        final first = await queue.syncPending();
        expect(first.failedCount, 1);
        expect(first.pendingCount, 1);
        expect(first.earliestNextRetryAt, isNotNull);

        // Immediate routine retry respects backoff window.
        transport.nextCompleteError = null;
        final skipped = await queue.syncPending();
        expect(skipped.syncedCount, 0);
        expect(skipped.pendingCount, 1);
        expect(transport.completeCalls, 1);

        // Connectivity restoration bypasses transientNetwork backoff.
        final recovered = await queue.syncPending(bypassNetworkBackoff: true);
        expect(recovered.syncedCount, 1);
        expect(transport.completeCalls, 2);
      },
    );

    test('HTTP 401 pauses queue with authRequired without permanent failure', () async {
      final store = RunChallengeStore('user-a');
      final started = DateTime.utc(2026, 12, 15, 8, 0, 0);
      await seedCompletedRun(
        store,
        id: '44444444-4444-4444-8444-444444444444',
        started: started,
        ended: started.add(const Duration(minutes: 10)),
      );

      final transport = _FakeRunningApiClient()
        ..nextCompleteError = ApiException(
          code: 'HTTP_401',
          message: 'Unauthorized',
          status: 401,
        );
      final connectivity = _FakeConnectivity(online: true);
      final coordinator = RunningSyncCoordinator(
        repositoryFactory: () => ApiRunningRepository(transport),
        connectivity: connectivity,
      );
      coordinator.setAuthState(isAuthenticated: true, accountId: 'user-a');
      for (var i = 0; i < 100 && coordinator.status.phase != RunningSyncPhase.authRequired; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      expect(coordinator.status.phase, RunningSyncPhase.authRequired);
      final header = await store.sessionHeader(
        '44444444-4444-4444-8444-444444444444',
      );
      expect(header?['state'], RunState.pendingSync.name);
      expect(header?['permanent_failure'], isNot(true));
      coordinator.dispose();
    });

    test('HTTP 409 reconciles already-completed session from history', () async {
      final store = RunChallengeStore('user-a');
      final started = DateTime.utc(2026, 12, 15, 8, 30, 0);
      const id = '55555555-5555-4555-8555-555555555555';
      await seedCompletedRun(
        store,
        id: id,
        started: started,
        ended: started.add(const Duration(minutes: 12)),
      );

      final transport = _FakeRunningApiClient()
        ..nextCompleteError = ApiException(
          code: 'HTTP_409',
          message: 'Session already completed with different data',
          status: 409,
        )
        ..historyItems = [
          {
            'session_id': 'srv-reconciled',
            'client_session_id': id,
            'status': 'COMPLETED',
            'validation_status': 'ACCEPTED',
            'distance_metres': 2100.0,
          },
        ];

      final queue = RunningQueue(
        store,
        ApiRunningRepository(transport),
        () => 'user-a',
      );
      final result = await queue.syncPending(force: true);
      expect(result.syncedCount, 1);

      final header = await store.sessionHeader(id);
      expect(header?['state'], RunState.synced.name);
      expect(header?['session_id'], 'srv-reconciled');
      expect(header?['confirmed_metres'], 2100.0);
    });

    test(
      'account switch isolates pending runs and discards stale in-flight responses',
      () async {
        final storeA = RunChallengeStore('user-a');
        final started = DateTime.utc(2026, 12, 15, 9, 0, 0);
        const idA = '66666666-6666-4666-8666-666666666666';
        await seedCompletedRun(
          storeA,
          id: idA,
          started: started,
          ended: started.add(const Duration(minutes: 15)),
        );

        final completer = Completer<void>();
        final transport = _FakeRunningApiClient()..holdComplete = completer;
        final connectivity = _FakeConnectivity(online: true);

        final coordinator = RunningSyncCoordinator(
          repositoryFactory: () => ApiRunningRepository(transport),
          connectivity: connectivity,
        );

        // User A starts syncing, then logs out and User B logs in mid-flight.
        coordinator.setAuthState(isAuthenticated: true, accountId: 'user-a');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(transport.completeCalls, 1);

        coordinator.setAuthState(isAuthenticated: false);
        coordinator.setAuthState(isAuthenticated: true, accountId: 'user-b');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(coordinator.status.phase, RunningSyncPhase.idle);

        // Late response for User A completes; must NOT mark User A's run or affect User B.
        completer.complete();
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(coordinator.accountId, 'user-b');
        expect(coordinator.status.phase, RunningSyncPhase.idle);
        final headerA = await storeA.sessionHeader(idA);
        expect(headerA?['state'], RunState.pendingSync.name);

        // When User A logs back in, User A's run syncs cleanly.
        transport.holdComplete = null;
        coordinator.setAuthState(isAuthenticated: true, accountId: 'user-a');
        for (var i = 0; i < 100 && coordinator.status.phase != RunningSyncPhase.synced; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(coordinator.status.phase, RunningSyncPhase.synced);
        expect((await storeA.sessionHeader(idA))?['state'], RunState.synced.name);
        coordinator.dispose();
      },
    );

    test('concurrent triggers coalesce into a single upload', () async {
      final store = RunChallengeStore('user-a');
      final started = DateTime.utc(2026, 12, 15, 10, 0, 0);
      await seedCompletedRun(
        store,
        id: '77777777-7777-4777-8777-777777777777',
        started: started,
        ended: started.add(const Duration(minutes: 10)),
      );

      final transport = _FakeRunningApiClient()
        ..completeDelay = const Duration(milliseconds: 30);
      final connectivity = _FakeConnectivity(online: true);
      final coordinator = RunningSyncCoordinator(
        repositoryFactory: () => ApiRunningRepository(transport),
        connectivity: connectivity,
      );
      coordinator.setAuthState(isAuthenticated: true, accountId: 'user-a');

      await Future.wait([
        coordinator.syncNow(trigger: RunningSyncTrigger.appResumed),
        coordinator.syncNow(trigger: RunningSyncTrigger.connectivityRestored),
        coordinator.syncNow(trigger: RunningSyncTrigger.challengePageOpened),
      ]);

      expect(transport.completeCalls, 1);
      expect(coordinator.status.phase, RunningSyncPhase.synced);
      coordinator.dispose();
    });

    test('validation PENDING keeps run pending instead of synced', () async {
      final store = RunChallengeStore('user-a');
      final started = DateTime.utc(2026, 12, 15, 11, 0, 0);
      const id = '88888888-8888-4888-8888-888888888888';
      await seedCompletedRun(
        store,
        id: id,
        started: started,
        ended: started.add(const Duration(minutes: 10)),
      );

      final transport = _FakeRunningApiClient()..validationStatus = 'PENDING';
      final connectivity = _FakeConnectivity(online: true);
      final coordinator = RunningSyncCoordinator(
        repositoryFactory: () => ApiRunningRepository(transport),
        connectivity: connectivity,
      );
      coordinator.setAuthState(isAuthenticated: true, accountId: 'user-a');
      for (var i = 0; i < 100 && coordinator.status.phase != RunningSyncPhase.validationPending; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      expect(coordinator.status.phase, RunningSyncPhase.validationPending);
      final header = await store.sessionHeader(id);
      expect(header?['state'], RunState.pendingSync.name);
      expect(header?['validation_status'], 'PENDING');
      coordinator.dispose();
    });

    test(
      'Group A: HTTP 409 transient history errors remain retryable and never mark permanentConflict',
      () async {
        final store = RunChallengeStore('user-a');
        final started = DateTime.utc(2026, 12, 15, 11, 10, 0);
        const id = '99999999-9999-4999-8999-999999999901';
        await seedCompletedRun(
          store,
          id: id,
          started: started,
          ended: started.add(const Duration(minutes: 10)),
        );

        for (final error in <Object>[
          const SocketException('History lookup offline'),
          ApiException(code: 'HTTP_500', message: 'Server error', status: 500),
          ApiException(code: 'HTTP_429', message: 'Rate limited', status: 429),
        ]) {
          final transport = _FakeRunningApiClient()
            ..nextCompleteError = ApiException(
              code: 'HTTP_409',
              message: 'Conflict',
              status: 409,
            )
            ..historyError = error;

          final queue = RunningQueue(
            store,
            ApiRunningRepository(transport),
            () => 'user-a',
          );
          final result = await queue.syncPending(force: true);
          expect(result.permanentFailedCount, 0);
          expect(result.pendingCount, 1);

          final header = await store.sessionHeader(id);
          expect(header?['state'], RunState.syncFailed.name);
          expect(header?['permanent_failure'], isNot(true));
        }

        // 401 during 409 reconciliation pauses with authRequired and preserves pendingSync.
        final authTransport = _FakeRunningApiClient()
          ..nextCompleteError = ApiException(
            code: 'HTTP_409',
            message: 'Conflict',
            status: 409,
          )
          ..historyError = ApiException(
            code: 'HTTP_401',
            message: 'Unauthorized',
            status: 401,
          );
        final authQueue = RunningQueue(
          store,
          ApiRunningRepository(authTransport),
          () => 'user-a',
        );
        final authRes = await authQueue.syncPending(force: true);
        expect(authRes.authRequired, isTrue);
        expect(
          (await store.sessionHeader(id))?['state'],
          RunState.pendingSync.name,
        );
      },
    );

    test(
      'Group A: HTTP 409 paginates >100 history records, handles repeated pages, and reconciles page 2 match',
      () async {
        final store = RunChallengeStore('user-a');
        final started = DateTime.utc(2026, 12, 15, 11, 20, 0);
        const id = '99999999-9999-4999-8999-999999999902';
        await seedCompletedRun(
          store,
          id: id,
          started: started,
          ended: started.add(const Duration(minutes: 10)),
        );

        final page1 = [
          for (var i = 0; i < 100; i++)
            {
              'session_id': 'other-$i',
              'client_session_id': '00000000-0000-4000-8000-${i.toString().padLeft(12, '0')}',
              'status': 'COMPLETED',
              'validation_status': 'ACCEPTED',
              'distance_metres': 1000.0,
            },
        ];

        // Repeated page1 -> incomplete lookup, must remain retryable.
        final repeatTransport = _FakeRunningApiClient()
          ..nextCompleteError = ApiException(
            code: 'HTTP_409',
            message: 'Conflict',
            status: 409,
          )
          ..historyPages = {0: page1, 100: page1};

        final repeatQueue = RunningQueue(
          store,
          ApiRunningRepository(repeatTransport),
          () => 'user-a',
        );
        final repeatResult = await repeatQueue.syncPending(force: true);
        expect(repeatResult.permanentFailedCount, 0);
        expect(repeatResult.pendingCount, 1);
        expect(
          (await store.sessionHeader(id))?['last_error_category'],
          'reconcileIncomplete',
        );

        // Match on page 2 (offset 100) -> reconciles to synced!
        final page2Transport = _FakeRunningApiClient()
          ..nextCompleteError = ApiException(
            code: 'HTTP_409',
            message: 'Conflict',
            status: 409,
          )
          ..historyPages = {
            0: page1,
            100: [
              {
                'session_id': 'srv-page2',
                'client_session_id': id,
                'status': 'COMPLETED',
                'validation_status': 'ACCEPTED',
                'distance_metres': 3450.0,
              },
            ],
          };

        final page2Queue = RunningQueue(
          store,
          ApiRunningRepository(page2Transport),
          () => 'user-a',
        );
        final page2Result = await page2Queue.syncPending(force: true);
        expect(page2Result.syncedCount, 1);
        final header = await store.sessionHeader(id);
        expect(header?['state'], RunState.synced.name);
        expect(header?['session_id'], 'srv-page2');
        expect(header?['confirmed_metres'], 3450.0);
      },
    );

    test(
      'Group B: User B syncs immediately when switching from User A mid-flight, and same-account re-login is isolated',
      () async {
        final storeA = RunChallengeStore('user-a');
        final storeB = RunChallengeStore('user-b');
        final started = DateTime.utc(2026, 12, 15, 11, 30, 0);
        const idA = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1';
        const idB = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb2';
        await seedCompletedRun(
          storeA,
          id: idA,
          started: started,
          ended: started.add(const Duration(minutes: 10)),
        );
        await seedCompletedRun(
          storeB,
          id: idB,
          started: started,
          ended: started.add(const Duration(minutes: 10)),
        );

        final holdA = Completer<void>();
        final transport = _FakeRunningApiClient()
          ..perSessionHoldComplete = {idA: holdA};
        final connectivity = _FakeConnectivity(online: true);
        final coordinator = RunningSyncCoordinator(
          repositoryFactory: () => ApiRunningRepository(transport),
          connectivity: connectivity,
        );

        Future<void> waitUntil(
          bool Function() cond, {
          Duration timeout = const Duration(seconds: 2),
        }) async {
          final deadline = DateTime.now().add(timeout);
          while (!cond()) {
            if (DateTime.now().isAfter(deadline)) {
              break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
        }

        // User A starts sync (in-flight on idA).
        coordinator.setAuthState(isAuthenticated: true, accountId: 'user-a');
        await waitUntil(() => transport.completeCalls >= 1);
        expect(transport.completeCalls, 1);

        // Switch to User B while A is still in flight.
        coordinator.setAuthState(isAuthenticated: false);
        coordinator.setAuthState(isAuthenticated: true, accountId: 'user-b');
        await waitUntil(
          () => coordinator.status.phase == RunningSyncPhase.synced,
        );

        // User B must NOT wait for User A and must sync idB immediately!
        expect(coordinator.status.phase, RunningSyncPhase.synced);
        expect(
          (await storeB.sessionHeader(idB))?['state'],
          RunState.synced.name,
        );
        expect(
          (await storeA.sessionHeader(idA))?['state'],
          RunState.pendingSync.name,
        );

        // Now User A's old request completes late; must NOT overwrite B's state or A's store.
        holdA.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(coordinator.accountId, 'user-b');
        expect(
          (await storeA.sessionHeader(idA))?['state'],
          RunState.pendingSync.name,
        );

        // Same-account re-login: User A logs in, starts, logs out, logs back in.
        final holdA2 = Completer<void>();
        transport.perSessionHoldComplete = {idA: holdA2};
        coordinator.setAuthState(isAuthenticated: false);
        coordinator.setAuthState(isAuthenticated: true, accountId: 'user-a');
        await waitUntil(() => transport.completeCalls >= 3);

        coordinator.setAuthState(isAuthenticated: false);
        transport.perSessionHoldComplete = {};
        coordinator.setAuthState(isAuthenticated: true, accountId: 'user-a');
        await waitUntil(
          () => coordinator.status.phase == RunningSyncPhase.synced,
        );
        expect(
          (await storeA.sessionHeader(idA))?['state'],
          RunState.synced.name,
        );

        holdA2.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        coordinator.dispose();
      },
    );

    test(
      'Group D/E: validation PENDING polls detail without re-uploading GPS points and transitions to ACCEPTED',
      () async {
        final store = RunChallengeStore('user-a');
        final started = DateTime.utc(2026, 12, 15, 11, 40, 0);
        const id = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee1';
        await seedCompletedRun(
          store,
          id: id,
          started: started,
          ended: started.add(const Duration(minutes: 10)),
        );

        final transport = _FakeRunningApiClient()..validationStatus = 'PENDING';
        final queue = RunningQueue(
          store,
          ApiRunningRepository(transport),
          () => 'user-a',
        );

        final first = await queue.syncPending(force: true);
        expect(first.validationPendingCount, 1);
        expect(transport.completeCalls, 1);
        expect(transport.detailCalls, 0);

        // Next sync polls detail(srv-1) instead of calling /complete again!
        transport.detailResponses['srv-1'] = {
          'session': {
            'session_id': 'srv-1',
            'client_session_id': id,
            'status': 'COMPLETED',
            'validation_status': 'ACCEPTED',
            'distance_metres': 1250.0,
          },
          'points': const [],
        };

        final second = await queue.syncPending(force: true);
        expect(second.syncedCount, 1);
        expect(transport.completeCalls, 1);
        expect(transport.detailCalls, 1);
        expect((await store.sessionHeader(id))?['state'], RunState.synced.name);
      },
    );

    test(
      'Group E/F: 7-day 422, <2 points, corrupt record isolation, and mixed queue never show synced banner',
      () async {
        final store = RunChallengeStore('user-a');
        final t0 = DateTime.utc(2026, 12, 15, 4, 0, 0);
        const idOld = 'ffffffff-ffff-4fff-8fff-fffffffffff1';
        const idShort = 'ffffffff-ffff-4fff-8fff-fffffffffff2';
        const idCorrupt = 'ffffffff-ffff-4fff-8fff-fffffffffff3';
        const idValid = 'ffffffff-ffff-4fff-8fff-fffffffffff4';

        await seedCompletedRun(
          store,
          id: idOld,
          started: t0.subtract(const Duration(days: 8)),
          ended: t0.subtract(const Duration(days: 8)).add(const Duration(minutes: 10)),
        );
        await seedCompletedRun(
          store,
          id: idShort,
          started: t0,
          ended: t0.add(const Duration(minutes: 1)),
          pointCount: 1,
        );
        await seedCompletedRun(
          store,
          id: idCorrupt,
          started: t0.add(const Duration(minutes: 5)),
          ended: t0.add(const Duration(minutes: 10)),
          pointCount: 3,
        );
        // Corrupt idCorrupt by deleting one fix from Hive directly.
        final box = await Hive.openBox('running_v1');
        await box.delete('user-a:fix:$idCorrupt:1');

        await seedCompletedRun(
          store,
          id: idValid,
          started: t0.add(const Duration(minutes: 20)),
          ended: t0.add(const Duration(minutes: 35)),
          pointCount: 3,
        );

        final transport = _FakeRunningApiClient()
          ..perSessionCompleteError = {
            idOld: ApiException(
              code: 'HTTP_422',
              message: 'Running session is too old',
              status: 422,
            ),
          };
        final connectivity = _FakeConnectivity(online: true);
        final coordinator = RunningSyncCoordinator(
          repositoryFactory: () => ApiRunningRepository(transport),
          connectivity: connectivity,
        );

        coordinator.setAuthState(isAuthenticated: true, accountId: 'user-a');
        await coordinator.syncNow(trigger: RunningSyncTrigger.manual);

        // idValid still synced despite idOld, idShort, and idCorrupt!
        expect(
          (await store.sessionHeader(idValid))?['state'],
          RunState.synced.name,
        );
        expect(
          (await store.sessionHeader(idOld))?['last_error_category'],
          'permanentTooOld',
        );
        expect(
          (await store.sessionHeader(idShort))?['last_error_category'],
          'permanentInsufficientPoints',
        );
        expect(
          (await store.sessionHeader(idCorrupt))?['last_error_category'],
          'corruptLocalRecord',
        );

        // Mixed queue with permanent failures must show retryRequired (no misleading Retry button or Synced banner).
        expect(coordinator.status.phase, RunningSyncPhase.retryRequired);
        expect(coordinator.status.canManualRetry, isFalse);
        coordinator.dispose();
      },
    );
  });
}

class _FakeConnectivity implements ConnectivityMonitor {
  _FakeConnectivity({required bool online}) : _online = online;

  bool _online;
  final _controller = StreamController<bool>.broadcast();

  void emit(bool online) {
    _online = online;
    _controller.add(online);
  }

  @override
  Stream<bool> get onConnectivityChanged => _controller.stream;

  @override
  Future<bool> hasConnection() async => _online;

  @override
  void dispose() {
    unawaited(_controller.close());
  }
}

class _FakeRunningApiClient extends ApiClient {
  _FakeRunningApiClient() : super(Dio());

  int startCalls = 0;
  int completeCalls = 0;
  int detailCalls = 0;
  Object? nextCompleteError;
  Map<String, Object> perSessionCompleteError = const {};
  Completer<void>? holdComplete;
  Map<String, Completer<void>> perSessionHoldComplete = const {};
  Duration? completeDelay;
  String validationStatus = 'ACCEPTED';
  List<Map<String, dynamic>> historyItems = const [];
  Map<int, List<Map<String, dynamic>>>? historyPages;
  Object? historyError;
  Map<String, Map<String, dynamic>> detailResponses = {};

  @override
  Future<T> post<T>(String path, {Object? body, bool skipAuth = false}) async {
    final map = Map<String, dynamic>.from(body! as Map);
    final clientId = map['client_session_id'] as String;
    if (path.endsWith('/start')) {
      startCalls++;
      return {
            'session_id': 'srv-1',
            'client_session_id': clientId,
            'status': 'ACTIVE',
            'validation_status': 'PENDING',
            'distance_metres': 0.0,
          }
          as T;
    }
    if (path.endsWith('/complete')) {
      completeCalls++;
      final sessionHold = perSessionHoldComplete[clientId] ?? holdComplete;
      if (sessionHold != null) {
        await sessionHold.future;
      }
      if (completeDelay != null) {
        await Future<void>.delayed(completeDelay!);
      }
      final sessionErr = perSessionCompleteError[clientId] ?? nextCompleteError;
      if (sessionErr != null) {
        throw sessionErr;
      }
      return {
            'session_id': 'srv-1',
            'client_session_id': clientId,
            'status': 'COMPLETED',
            'validation_status': validationStatus,
            'distance_metres': 5020.0,
            'duration_seconds': 1500,
            'challenge_sync_status': 'NOT_IMPLEMENTED',
          }
          as T;
    }
    throw UnimplementedError(path);
  }

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query}) async {
    if (path.endsWith('/history')) {
      if (historyError != null) throw historyError!;
      if (historyPages != null) {
        final offset = (query?['offset'] as int?) ?? 0;
        return (historyPages![offset] ?? const <Map<String, dynamic>>[]) as T;
      }
      return historyItems as T;
    }
    final id = path.split('/').last;
    if (detailResponses.containsKey(id)) {
      detailCalls++;
      return detailResponses[id]! as T;
    }
    throw ApiException(code: 'HTTP_404', message: 'Not found', status: 404);
  }
}
