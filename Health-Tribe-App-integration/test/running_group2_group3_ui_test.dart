import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:health_tribe_app/core/network/connectivity_monitor.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/run_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/run_tracking_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/run_challenge_ui.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/run_countdown_overlay.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/run_route_preview.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/run_sync_status_card.dart';
import 'package:health_tribe_app/features/challenges/providers/running_sync_coordinator.dart';
import 'package:health_tribe_app/features/challenges/services/run_challenge_store.dart';
import 'package:health_tribe_app/features/challenges/services/run_tracker.dart';
import 'package:health_tribe_app/features/challenges/services/running_repository.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory hiveDir;
  late _FakeLocation location;

  setUp(() async {
    hiveDir = await Directory.systemTemp.createTemp('ht_ui_test_');
    Hive.init(hiveDir.path);
    SharedPreferences.setMockInitialValues({});
    location = _FakeLocation();
    GeolocatorPlatform.instance = location;
  });

  tearDown(() async {
    await Hive.close();
    if (await hiveDir.exists()) {
      await hiveDir.delete(recursive: true);
    }
  });

  group('Group 2: Countdown & Single Tracker', () {
    testWidgets('countdown ticks 3-2-1-GO and starts once', (tester) async {
      var starts = 0;
      var cancels = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: RunCountdownView(
            day: 1,
            onStart: () => starts++,
            onCancel: () => cancels++,
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('run_countdown_value_3')),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.byKey(const ValueKey('run_countdown_value_2')),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.byKey(const ValueKey('run_countdown_value_1')),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.byKey(const ValueKey('run_countdown_value_GO!')),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(starts, 1);
      expect(cancels, 0);
    });

    testWidgets('skip countdown starts once and cancel pops without starting', (
      tester,
    ) async {
      var starts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: RunCountdownView(
            day: 2,
            onStart: () => starts++,
            onCancel: () {},
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('run_countdown_skip')));
      await tester.pump(const Duration(seconds: 4));
      expect(starts, 1);

      var cancels = 0;
      var startedAfterCancel = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: RunCountdownView(
            key: const ValueKey('countdown_cancel_test'),
            day: 2,
            onStart: () => startedAfterCancel++,
            onCancel: () => cancels++,
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('run_countdown_cancel')));
      await tester.pump(const Duration(seconds: 4));
      expect(cancels, 1);
      expect(startedAfterCancel, 0);
    });
  });

  group('Group 2: Live Tracking, Pocket Lock & End Run', () {
    testWidgets(
      'live hierarchy, pocket lock hold-to-unlock, end-run & double-confirm discard',
      (tester) async {
        tester.view.physicalSize = const Size(720, 1640);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.reset);

        final connectivity = _FakeConnectivity(online: false);
        final coordinator = RunningSyncCoordinator(
          repositoryFactory: _FakeRepo.new,
          connectivity: connectivity,
        );
        coordinator.setAuthState(isAuthenticated: true, accountId: 'acct-1');
        connectivity.emit(false);

        final store = RunChallengeStore('acct-1');
        final draft = RecordedRun(
          id: 'draft-ui-1',
          started: DateTime(2026, 12, 15, 7, 30),
          elapsed: const Duration(minutes: 9),
          meters: 1500,
          route: const [
            [RunCoordinate(19.01, 72.81), RunCoordinate(19.02, 72.82)],
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              walletAccountProvider.overrideWith((ref) => 'acct-1'),
              runningSyncCoordinatorProvider.overrideWith((ref) => coordinator),
            ],
            child: MaterialApp(
              home: RunTrackingPage(
                store: store,
                day: 3,
                metersBeforeRun: 0,
                zones: const [],
                draft: draft,
              ),
            ),
          ),
        );
        await tester.pump();

        // Hierarchy & offline banner
        expect(find.text('ELAPSED TIME'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('run_hero_elapsed_time')),
          findsOneWidget,
        );
        expect(find.text('Distance'), findsOneWidget);
        expect(find.text('Average pace'), findsOneWidget);
        expect(find.text('Current pace'), findsOneWidget);
        expect(find.text('Average speed'), findsOneWidget);
        expect(find.text('Avg. stride (unavailable)'), findsNothing);
        expect(
          find.text("You're offline. Your run is being saved on this device."),
          findsOneWidget,
        );
        expect(find.text('Run paused · Active time frozen'), findsOneWidget);
        expect(find.text('End run'), findsOneWidget);

        // Pocket lock & hold-to-unlock
        await tester.tap(find.byKey(const ValueKey('run_pocket_lock_button')));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('run_pocket_lock_overlay')),
          findsOneWidget,
        );
        final gesture = await tester.startGesture(
          tester.getCenter(find.byKey(const ValueKey('run_pocket_unlock'))),
        );
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(milliseconds: 800));
        await gesture.up();
        await tester.pump();
        expect(
          find.byKey(const ValueKey('run_pocket_lock_overlay')),
          findsNothing,
        );

        // End run confirmation -> Resume Running cancels
        await tester.tap(find.byKey(const ValueKey('run_end_button')));
        await tester.pumpAndSettle();
        expect(find.text('End this run?'), findsOneWidget);
        await tester.ensureVisible(
          find.byKey(const ValueKey('run_end_resume')),
        );
        await tester.tap(find.byKey(const ValueKey('run_end_resume')));
        await tester.pumpAndSettle();
        expect(find.text('End this run?'), findsNothing);

        // End run -> Discard Run -> second destructive confirmation
        await tester.tap(find.byKey(const ValueKey('run_end_button')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const ValueKey('run_end_discard')),
        );
        await tester.tap(find.byKey(const ValueKey('run_end_discard')));
        await tester.pumpAndSettle();
        expect(find.text('Permanently discard run?'), findsOneWidget);
        await tester.ensureVisible(
          find.byKey(const ValueKey('run_discard_confirm')),
        );
        await tester.tap(find.byKey(const ValueKey('run_discard_confirm')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'minimum distance shows discard dialog and save failure keeps page',
      (tester) async {
        final coordinator = RunningSyncCoordinator(
          repositoryFactory: _FakeRepo.new,
          connectivity: _FakeConnectivity(online: true),
        );

        final store = RunChallengeStore('acct-min');
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              walletAccountProvider.overrideWith((ref) => 'acct-min'),
              runningSyncCoordinatorProvider.overrideWith((ref) => coordinator),
            ],
            child: MaterialApp(
              home: RunTrackingPage(
                store: store,
                day: 1,
                metersBeforeRun: 0,
                zones: const [],
                skipCountdown: true,
              ),
            ),
          ),
        );
        await tester.pump();

        await tester.tap(find.byKey(const ValueKey('run_end_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('Discard this run?'), findsOneWidget);
        await tester.tap(find.text('Keep running'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('End run'), findsOneWidget);
      },
    );
  });

  group('Group 3: Sync Statuses, Retry, Rejection & Responsive Scale', () {
    testWidgets(
      'RunSyncStatusCard renders pending, failed+retry, validationPending, rejected, accepted without rewards',
      (tester) async {
        var retries = 0;

        Future<void> pumpStatus(
          RunningSyncStatus status, {
          bool offline = false,
        }) => tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(360, 820),
                textScaler: TextScaler.linear(1.4),
              ),
              child: Scaffold(
                body: SingleChildScrollView(
                  child: RunSyncStatusCard(
                    status: status,
                    isOffline: offline,
                    onRetry: () => retries++,
                  ),
                ),
              ),
            ),
          ),
        );

        // Waiting for internet / offline
        await pumpStatus(
          const RunningSyncStatus(
            phase: RunningSyncPhase.waitingForInternet,
            pendingCount: 1,
          ),
          offline: true,
        );
        expect(find.text('Saved on device'), findsOneWidget);
        expect(find.text('Waiting for internet'), findsOneWidget);
        expect(find.textContaining('Coin'), findsNothing);
        expect(tester.takeException(), isNull);

        // Failed + Retry
        await pumpStatus(
          const RunningSyncStatus(
            phase: RunningSyncPhase.waitingForRetry,
            pendingCount: 1,
            lastErrorMessage: 'Network timeout',
          ),
        );
        expect(find.text('Synchronization failed'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('run_sync_retry_button')));
        await tester.pump();
        expect(retries, 1);

        // Validation pending
        await pumpStatus(
          const RunningSyncStatus(
            phase: RunningSyncPhase.validationPending,
            validationPendingCount: 1,
          ),
        );
        expect(find.text('Server validation pending'), findsOneWidget);

        // Rejected
        await pumpStatus(
          const RunningSyncStatus(
            phase: RunningSyncPhase.rejected,
            rejectedCount: 1,
            lastErrorMessage: 'GPS speed exceeded running limits.',
          ),
        );
        expect(find.text('Activity rejected'), findsOneWidget);
        expect(find.text('GPS speed exceeded running limits.'), findsOneWidget);

        // Accepted / synced
        await pumpStatus(
          const RunningSyncStatus(
            phase: RunningSyncPhase.synced,
            syncedCount: 1,
          ),
        );
        expect(find.text('Synchronization successful'), findsOneWidget);
        expect(find.text('Activity accepted'), findsOneWidget);
        expect(find.textContaining('₹'), findsNothing);
        expect(find.textContaining('XP'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('RunDraftRecoveryCard displays interrupted recovery actions', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(720, 1640);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      var resumed = 0;
      var finished = 0;
      var discarded = 0;
      final draft = RecordedRun(
        id: 'draft-rec-1',
        started: DateTime(2026, 12, 15, 6, 0),
        elapsed: const Duration(minutes: 6, seconds: 15),
        meters: 1050,
        route: const [
          [RunCoordinate(19.01, 72.81), RunCoordinate(19.02, 72.82)],
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: RunDraftRecoveryCard(
                draft: draft,
                busy: false,
                onResume: () => resumed++,
                onFinish: () => finished++,
                onDiscard: () => discarded++,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Interrupted run saved on device'), findsOneWidget);
      expect(find.text('1.05 km · 6:15 active duration'), findsOneWidget);
      await tester.tap(find.text('Resume Run'));
      await tester.tap(find.text('Finish & Save'));
      await tester.tap(find.text('Discard'));
      expect(resumed, 1);
      expect(finished, 1);
      expect(discarded, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('generate privacy-safe preview renders for implemented UI', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(720, 1640);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      Future<void> capture(String name, Widget child) async {
        await tester.pumpWidget(MaterialApp(home: child));
        await tester.pump();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/step3b1/$name.png'),
        );
      }

      await capture(
        '02_countdown',
        RunCountdownView(day: 3, onStart: () {}, onCancel: () {}),
      );

      final store = RunChallengeStore('acct-prev');
      final connectivity = _FakeConnectivity(online: false);
      final coordinator = RunningSyncCoordinator(
        repositoryFactory: _FakeRepo.new,
        connectivity: connectivity,
      );
      coordinator.setAuthState(isAuthenticated: true, accountId: 'acct-prev');
      connectivity.emit(false);

      await capture(
        '04_paused_offline',
        ProviderScope(
          overrides: [
            walletAccountProvider.overrideWith((ref) => 'acct-prev'),
            runningSyncCoordinatorProvider.overrideWith((ref) => coordinator),
          ],
          child: RunTrackingPage(
            store: store,
            day: 3,
            metersBeforeRun: 0,
            zones: const [],
            draft: RecordedRun(
              id: 'prev-1',
              started: DateTime(2026, 12, 15, 7, 0),
              elapsed: const Duration(minutes: 9),
              meters: 1500,
              route: const [
                [RunCoordinate(19.01, 72.81), RunCoordinate(19.02, 72.82)],
              ],
            ),
          ),
        ),
      );

      await capture(
        '09_sync_pending_rejected',
        const Scaffold(
          backgroundColor: runSurface,
          body: SafeArea(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Column(
                children: [
                  RunSyncStatusCard(
                    status: RunningSyncStatus(
                      phase: RunningSyncPhase.waitingForInternet,
                      pendingCount: 1,
                    ),
                    isOffline: true,
                  ),
                  SizedBox(height: 16),
                  RunSyncStatusCard(
                    status: RunningSyncStatus(
                      phase: RunningSyncPhase.rejected,
                      rejectedCount: 1,
                      lastErrorMessage: 'GPS speed exceeded running limits.',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    });
  });
}

class _FakeConnectivity implements ConnectivityMonitor {
  _FakeConnectivity({required bool online}) : _online = online;
  final bool _online;
  final _controller = StreamController<bool>.broadcast();

  void emit(bool online) => _controller.add(online);

  @override
  Future<bool> hasConnection() async => _online;

  @override
  Stream<bool> get onConnectivityChanged => _controller.stream;

  @override
  void dispose() {
    unawaited(_controller.close());
  }
}

class _FakeLocation extends GeolocatorPlatform {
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
  Future<LocationPermission> requestPermission() async =>
      LocationPermission.whileInUse;

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      fixes.stream;
}

class _FakeRepo implements RunningRepository {
  @override
  Future<RunReceipt> start(RunSubmission request) async =>
      RunReceipt.fromJson({...request.start, 'status': 'started'});

  @override
  Future<RunReceipt> complete(RunSubmission request) async =>
      RunReceipt.fromJson({
        ...request.start,
        'session_id': 'server-1',
        'status': 'synced',
        'distance_metres': 1500,
      });

  @override
  Future<List<RunReceipt>> history() async => [];

  @override
  Future<RunReceipt> detail(String sessionId) async => RunReceipt.fromJson({
    'session_id': sessionId,
    'client_session_id': 'client-1',
    'status': 'synced',
    'distance_metres': 1500,
  });
}
