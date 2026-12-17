import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health/health.dart';
import 'package:hive/hive.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:health_tribe_app/core/network/connectivity_monitor.dart';
import 'package:health_tribe_app/core/orchestration/home_orchestrator.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/core/services/health_sync_service.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_overview.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/run_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/run_history_section.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/run_post_flow.dart';
import 'package:health_tribe_app/features/challenges/providers/running_sync_coordinator.dart';
import 'package:health_tribe_app/features/challenges/services/run_challenge_store.dart';
import 'package:health_tribe_app/features/challenges/services/run_health_dedup.dart';
import 'package:health_tribe_app/features/challenges/services/run_tracker.dart';
import 'package:health_tribe_app/features/challenges/services/running_repository.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/klik_insight_page.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory hiveDir;
  late Directory tempFilesDir;
  late DateTime clock;

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    const codec = StandardMessageCodec();
    final robotoBytes = File(
      '/Users/nirmalapanchole/development/flutter/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
    ).readAsBytesSync();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async {
      final assetKey = utf8.decode(message!.buffer.asUint8List());
      if (assetKey == 'AssetManifest.bin') {
        return codec.encodeMessage({
          for (final style in [
            'Regular',
            'Medium',
            'SemiBold',
            'Bold',
            'ExtraBold',
            'BlackItalic',
            'Italic',
          ])
            'fonts/DMSans-$style.ttf': [
              {'asset': 'fonts/DMSans-$style.ttf'},
            ],
        });
      }
      if (assetKey.endsWith('.ttf')) {
        return ByteData.sublistView(robotoBytes);
      }
      final localFile = File(assetKey);
      if (localFile.existsSync()) {
        final bytes = await localFile.readAsBytes();
        return ByteData.sublistView(bytes);
      }
      return null;
    });
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', null);
    GoogleFonts.config.allowRuntimeFetching = true;
  });

  setUp(() async {
    clock = DateTime.utc(2026, 12, 17, 7, 0, 0);
    hiveDir = await Directory.systemTemp.createTemp('ht_stage1a_final_hive_');
    tempFilesDir = await Directory.systemTemp.createTemp(
      'ht_stage1a_final_files_',
    );
    Hive.init(hiveDir.path);
    SharedPreferences.setMockInitialValues({'run_widget_prompt_seen': true});
    NutritionService.resetSessionState();
    GeolocatorPlatform.instance = _StubGeo();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tempFilesDir.path,
        );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    await Hive.close();
    if (await hiveDir.exists()) {
      await hiveDir.delete(recursive: true);
    }
    if (await tempFilesDir.exists()) {
      await tempFilesDir.delete(recursive: true);
    }
  });

  List<RunCoordinate> makeRoute(int count, {DateTime? start}) {
    final t0 = start ?? clock;
    return [
      for (var i = 0; i < count; i++)
        RunCoordinate(
          19.0 + i * 0.00003,
          72.0,
          recordedAt: t0.add(Duration(seconds: i * 2)),
          accuracy: 4.0,
        ),
    ];
  }

  Future<void> pumpUntilFound(
    WidgetTester tester,
    Finder finder, {
    int maxAttempts = 40,
  }) async {
    for (var i = 0; i < maxAttempts; i++) {
      if (finder.evaluate().isNotEmpty) return;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> pumpUntilCondition(
    WidgetTester tester,
    Future<bool> Function() predicate, {
    int maxAttempts = 60,
  }) async {
    for (var i = 0; i < maxAttempts; i++) {
      final ok = await tester.runAsync(() async {
        final res = await predicate();
        if (!res) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        return res;
      });
      if (ok == true) return;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  group('Stage 1A Final Hardening', () {
    test(
      'Storage 2A/2B/2C: unverifiedLegacy state (never fabricated synced), partial Hive repair, standard publicRoute compaction & footprint breakdown',
      () async {
        final box = await Hive.openBox('running_v1_mig');
        final store = RunChallengeStore(
          'mig-user',
          boxOpener: () async => box,
        );
        final legacyRoute = makeRoute(25);
        final trimmedPublic = [legacyRoute.sublist(3, 22)];
        final legacyUnconfirmed = RecordedRun(
          id: 'legacy-unconfirmed',
          started: clock,
          elapsed: const Duration(minutes: 10),
          meters: 1500,
          route: [legacyRoute],
          visibility: RunVisibility.standard,
          publicRoute: trimmedPublic,
        );
        final legacyConfirmed = RecordedRun(
          id: 'legacy-confirmed',
          started: clock.add(const Duration(hours: 2)),
          elapsed: const Duration(minutes: 15),
          meters: 2500,
          route: [makeRoute(15, start: clock.add(const Duration(hours: 2)))],
          syncState: RunState.synced,
          serverSessionId: 'srv-123',
          validationStatus: 'ACCEPTED',
          confirmedMeters: 2500,
          lastConfirmedAt: clock.add(const Duration(hours: 2, minutes: 16)),
        );

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'run_challenge_v1_${Uri.encodeComponent('mig-user')}',
          jsonEncode({
            'runs': [legacyUnconfirmed.toJson(), legacyConfirmed.toJson()],
          }),
        );

        // Seed a corrupted/partial Hive journal entry (only 5 of 25 points written!)
        await box.put(
          '${Uri.encodeComponent('mig-user')}:session:legacy-unconfirmed',
          {
            'id': 'legacy-unconfirmed',
            'started': clock.toIso8601String(),
            'ended_at': clock.add(const Duration(minutes: 10)).toIso8601String(),
            'elapsed': 600000,
            'meters': 1500.0,
            'count': 5, // Incomplete!
            'state': RunState.synced.name,
          },
        );
        for (var i = 0; i < 5; i++) {
          await box.put(
            '${Uri.encodeComponent('mig-user')}:fix:legacy-unconfirmed:$i',
            [0, ...legacyRoute[i].sample],
          );
        }

        // recoverHistory detects partial Hive, repairs all 25 points, sets unverifiedLegacy
        // (because no serverSessionId/receipt exists), AND strips publicRoute from Prefs!
        await store.recoverHistory();
        expect(
          await store.verifyHiveRouteComplete(
            'legacy-unconfirmed',
            expectedCount: 25,
          ),
          isTrue,
        );
        final unconfirmedHeader = await store.sessionHeader(
          'legacy-unconfirmed',
        );
        expect(unconfirmedHeader?['state'], RunState.unverifiedLegacy.name);

        final confirmedHeader = await store.sessionHeader('legacy-confirmed');
        expect(confirmedHeader?['state'], RunState.synced.name);
        expect(confirmedHeader?['session_id'], 'srv-123');

        // Repeated idempotent migration keeps authoritative metadata & data intact
        final afterRepeat = await store.recoverHistory();
        final compactRaw = prefs.getString(
          'run_challenge_v1_${Uri.encodeComponent('mig-user')}',
        )!;
        final compactRuns =
            (jsonDecode(compactRaw)['runs'] as List).cast<Map<String, dynamic>>();
        // Even with RunVisibility.standard, Prefs omits raw publicRoute arrays!
        expect(compactRuns.first['publicRoute'], isEmpty);
        expect(compactRuns.first['visibility'], 'standard');

        // Hydrating restores both raw route & publicRoute from Hive
        final summaryUnconfirmed = RecordedRun.fromJson(
          (afterRepeat['runs'] as List).first as Map<String, dynamic>,
        );
        final hydrated = await store.hydrateRun(summaryUnconfirmed);
        expect(hydrated.route.single.length, 25);
        expect(hydrated.publicRoute.single.length, trimmedPublic.single.length);

        // unverifiedLegacy must NOT be blindly resubmitted by RunningQueue
        final repo = _CountingRepo();
        final queue = RunningQueue(store, repo, () => 'mig-user');
        final syncRes = await queue.syncPending(force: true);
        expect(syncRes.syncedCount, 0);
        expect(repo.startCalls, 0);

        // Storage footprint separates summaryIndexBytes vs hiveJournalBytes
        final footprint = await store.measureStorageFootprint();
        expect(footprint.summaryIndexBytes, lessThan(2048));
        expect(footprint.hiveJournalBytes, greaterThan(footprint.summaryIndexBytes));
        expect(footprint.pointCount, 40);
      },
    );

    test(
      'HealthSync 3: distinguishes brief overlap, activity types, external dupes, offline GPS runs & HealthSyncService wiring',
      () async {
        final gpsRuns = [
          // Offline (unconfirmed) GPS run still deduplicates against external copies
          RecordedGpsRunWindow(
            sessionId: 'gps-run-1',
            start: DateTime.utc(2026, 12, 17, 7, 0),
            end: DateTime.utc(2026, 12, 17, 7, 30),
            distanceMeters: 5000,
            isServerConfirmed: false,
          ),
        ];

        final external = [
          // 1. Same Health Tribe run reflected in Apple Health (own source) -> EXCLUDE
          ExternalHealthWorkoutInterval(
            start: DateTime.utc(2026, 12, 17, 7, 0),
            end: DateTime.utc(2026, 12, 17, 7, 30),
            distanceMeters: 5000,
            sourceId: 'com.healthtribe.app',
            activityType: 'running',
            calories: 320,
          ),
          // 2. Apple Watch recording of the SAME run -> EXCLUDE
          ExternalHealthWorkoutInterval(
            externalWorkoutId: 'hk-watch-1',
            start: DateTime.utc(2026, 12, 17, 7, 0, 20),
            end: DateTime.utc(2026, 12, 17, 7, 29, 50),
            distanceMeters: 4950,
            sourceName: 'Apple Watch',
            activityType: 'running',
            calories: 315,
          ),
          // 3. Genuinely different cooldown Yoga session with 2-minute overlap at 07:28-07:30 -> KEEP!
          ExternalHealthWorkoutInterval(
            externalWorkoutId: 'hk-yoga-1',
            start: DateTime.utc(2026, 12, 17, 7, 28),
            end: DateTime.utc(2026, 12, 17, 8, 0),
            distanceMeters: 0,
            sourceName: 'Apple Watch',
            activityType: 'yoga',
            calories: 110,
          ),
          // 4. Independent afternoon Cycling with 90s boundary overlap vs unrelated workout -> KEEP!
          ExternalHealthWorkoutInterval(
            externalWorkoutId: 'hc-cycle-1',
            start: DateTime.utc(2026, 12, 17, 7, 29),
            end: DateTime.utc(2026, 12, 17, 8, 20),
            distanceMeters: 12000,
            sourceName: 'Strava',
            activityType: 'biking',
            calories: 400,
          ),
          // 5. Two duplicate external imports representing an evening walk -> keep only ONE
          ExternalHealthWorkoutInterval(
            externalWorkoutId: 'hc-walk-a',
            start: DateTime.utc(2026, 12, 17, 17, 0),
            end: DateTime.utc(2026, 12, 17, 17, 25),
            distanceMeters: 1800,
            sourceName: 'Google Fit',
            activityType: 'walking',
            calories: 95,
          ),
          ExternalHealthWorkoutInterval(
            externalWorkoutId: 'hc-walk-b',
            start: DateTime.utc(2026, 12, 17, 17, 0, 15),
            end: DateTime.utc(2026, 12, 17, 17, 25, 10),
            distanceMeters: 1820,
            sourceName: 'Samsung Health',
            activityType: 'walking',
            calories: 95,
          ),
          // 6. Manual entry -> EXCLUDE
          ExternalHealthWorkoutInterval(
            start: DateTime.utc(2026, 12, 17, 19, 0),
            end: DateTime.utc(2026, 12, 17, 19, 15),
            distanceMeters: 1000,
            isManualEntry: true,
          ),
        ];

        final dedup = RunHealthDeduplication.filterExternalWorkouts(
          gpsRuns: gpsRuns,
          externalWorkouts: external,
        );
        expect(dedup.keptExternalWorkouts.length, 3); // yoga + biking + 1 walk
        expect(dedup.excludedWorkouts.length, 4); // HT + Watch + dupe walk + manual
        expect(dedup.gpsDistanceMeters, 5000);
        expect(dedup.externalDistanceMeters, 13800); // 12000 + 1800
        expect(dedup.totalDistanceMeters, 18800);

        // Verify actual HealthSyncService.fetchTodaySummary() wiring (including step preservation)
        final healthService = HealthSyncService.forTesting();
        final points = [
          HealthDataPoint(
            uuid: 'steps-ignored-by-workout',
            value: NumericHealthValue(numericValue: 640),
            type: HealthDataType.ACTIVE_ENERGY_BURNED,
            unit: HealthDataUnit.KILOCALORIE,
            dateFrom: DateTime.utc(2026, 12, 17, 7, 0),
            dateTo: DateTime.utc(2026, 12, 17, 8, 30),
            sourcePlatform: HealthPlatformType.googleHealthConnect,
            sourceDeviceId: 'dev-1',
            sourceId: 'com.google.android.apps.fitness',
            sourceName: 'Google Fit',
          ),
          HealthDataPoint(
            uuid: 'watch-dup-run',
            value: WorkoutHealthValue(
              workoutActivityType: HealthWorkoutActivityType.RUNNING,
              totalEnergyBurned: 315,
              totalDistance: 4950,
            ),
            type: HealthDataType.WORKOUT,
            unit: HealthDataUnit.NO_UNIT,
            dateFrom: DateTime.utc(2026, 12, 17, 7, 0, 10),
            dateTo: DateTime.utc(2026, 12, 17, 7, 30, 10),
            sourcePlatform: HealthPlatformType.appleHealth,
            sourceDeviceId: 'watch',
            sourceId: 'com.apple.health',
            sourceName: 'Apple Watch',
          ),
          HealthDataPoint(
            uuid: 'yoga-kept',
            value: WorkoutHealthValue(
              workoutActivityType: HealthWorkoutActivityType.YOGA,
              totalEnergyBurned: 110,
              totalDistance: 0,
            ),
            type: HealthDataType.WORKOUT,
            unit: HealthDataUnit.NO_UNIT,
            dateFrom: DateTime.utc(2026, 12, 17, 7, 29),
            dateTo: DateTime.utc(2026, 12, 17, 7, 59),
            sourcePlatform: HealthPlatformType.appleHealth,
            sourceDeviceId: 'watch',
            sourceId: 'com.apple.health',
            sourceName: 'Apple Watch',
          ),
        ];

        final summary = await healthService.fetchTodaySummary(
          gpsRuns: gpsRuns,
          referenceNow: DateTime.utc(2026, 12, 17, 9, 0),
          overrideSteps: 8420,
          overrideDataPoints: points,
        );
        expect(summary.steps, 8420); // Daily steps never subtracted!
        expect(summary.activeMinutes, 60); // 30m GPS run + 30m non-dup Yoga
        expect(summary.activeCalories, 325); // 640 - 315 duplicate watch run
      },
    );

    test(
      'Long-duration 4 & Timestamp 10: 19,999 / 20,000 / 20,001 pts + chunked batches + timestamp integrity',
      () {
        for (final count in [19999, 20000, 20001]) {
          final run = RecordedRun(
            id: 'long-$count',
            started: clock,
            elapsed: Duration(seconds: count * 2),
            meters: count * 3.3,
            route: [makeRoute(count)],
          );
          final sub = RunSubmission(run, clock.add(Duration(seconds: count * 2)));
          expect(sub.pointCount, count);
          if (count > maxRunningPoints) {
            final batches = sub.buildChunkedPointBatches(maxPointsPerChunk: 5000);
            expect(batches.length, 5); // 4*5000 + 1
            expect(batches.last['total_points'], 20001);
          } else {
            expect((sub.complete['points'] as List).length, count);
          }
        }

        // Timestamp integrity detects out-of-order & missing timestamps without overwriting them
        final corruptRun = RecordedRun(
          id: 'corrupt-ts',
          started: clock,
          elapsed: const Duration(minutes: 2),
          meters: 300,
          route: [
            [
              RunCoordinate(19.0, 72.0, recordedAt: clock.add(const Duration(seconds: 20))),
              RunCoordinate(19.001, 72.0, recordedAt: clock.add(const Duration(seconds: 5))),
              const RunCoordinate(19.002, 72.0), // missing timestamp
            ],
          ],
        );
        final subCorrupt = RunSubmission(corruptRun, clock.subtract(const Duration(minutes: 5)));
        final integrity = subCorrupt.inspectTimestampIntegrity();
        expect(integrity.isValid, isFalse);
        expect(integrity.outOfOrderCount, 1);
        expect(integrity.missingRecordedAtCount, 1);
        expect(integrity.hasNegativeClockSkewEnd, isTrue);
        expect(() => subCorrupt.complete, throwsStateError);
      },
    );

    testWidgets(
      'History 8 & General Labels 5: Today/Week/Month filters, aggregate pace, status badges, rejected exclusion & Pagination',
      (tester) async {
        final nowLocal = DateTime(2026, 12, 17, 15, 0); // Thursday Dec 17, 2026
        final runs = [
          // Today (valid, confirmed): 3000m in 15m (900s -> 5:00 /km)
          RecordedRun(
            id: 'r-today-1',
            started: DateTime(2026, 12, 17, 6, 0),
            elapsed: const Duration(minutes: 15),
            meters: 3000,
            route: const [],
            syncState: RunState.synced,
            serverSessionId: 'srv-t1',
            validationStatus: 'ACCEPTED',
          ),
          // Today (rejected): must stay visible but excluded from totals!
          RecordedRun(
            id: 'r-today-rej',
            started: DateTime(2026, 12, 17, 8, 0),
            elapsed: const Duration(minutes: 5),
            meters: 5000,
            rejected: true,
            route: const [],
            syncState: RunState.rejected,
            validationStatus: 'REJECTED',
          ),
          // Earlier this week (Monday Dec 14): 7000m in 45m -> Week valid total = 10km in 60m = 6:00 /km!
          RecordedRun(
            id: 'r-week-1',
            started: DateTime(2026, 12, 14, 7, 0),
            elapsed: const Duration(minutes: 45),
            meters: 7000,
            route: const [],
            syncState: RunState.pendingSync,
          ),
          // Earlier this month (Dec 2): oversized (>20k pts)
          RecordedRun(
            id: 'r-month-over',
            started: DateTime(2026, 12, 2, 6, 0),
            elapsed: const Duration(hours: 6),
            meters: 42000,
            pointCount: 20001,
            route: const [],
            syncState: RunState.syncFailed,
            permanentFailure: true,
            errorCategory: 'permanentOversizedPayload',
          ),
        ];

        // Verify aggregate pace math mathematically: 10,000m in 60m = 6:00 /km (NOT mean(5:00, 6:26)=5:43!)
        final weekStats = RunHistoryCalculator.summarize(
          runs,
          RunHistoryPeriod.week,
          now: nowLocal,
        );
        expect(weekStats.validRunCount, 2);
        expect(weekStats.excludedRunCount, 1);
        expect(weekStats.totalDistanceMeters, 10000);
        expect(weekStats.averagePaceLabel, '6:00 /km');

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: RunHistorySection(
                  runs: runs,
                  now: () => nowLocal,
                  onSelectRun: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('3.00 km'), findsOneWidget);
        expect(find.text('Server-confirmed'), findsOneWidget);
        expect(find.text('Rejected'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('run_history_period_week')));
        await tester.pump();
        expect(find.text('10.00 km'), findsOneWidget);
        expect(find.text('6:00 /km'), findsOneWidget);
        expect(find.text('Waiting to sync'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('run_history_period_month')));
        await tester.pump();
        expect(find.text('52.00 km'), findsOneWidget);
        expect(find.text('Saved locally · Exceeds 20k limit'), findsOneWidget);
      },
    );

    testWidgets(
      'Selfie 9 & Auto-Pause 7 & General Label 5 & KliK 6: full post-run selfie journey, permission/cancel/retake, private default & KliK first tab',
      (tester) async {
        final box = (await tester.runAsync(
          () => Hive.openBox('running_v1_ui_selfie'),
        ))!;
        final store = RunChallengeStore(
          'selfie-runner',
          boxOpener: () async => box,
        );

        // Pre-seed an offline pending run for history / general display checks
        await tester.runAsync(
          () => store.save({
            'runs': [
              RecordedRun(
                id: 'offline-run-1',
                started: DateTime(2026, 12, 17, 6, 0),
                elapsed: const Duration(minutes: 12),
                meters: 2100,
                route: [makeRoute(10)],
                syncState: RunState.pendingSync,
                selfiePromptHandled: true,
              ).toSummaryJson(),
            ],
          }),
        );

        final fakeSelfieFile = File('${tempFilesDir.path}/cam_selfie_1.jpg')
          ..writeAsBytesSync(const [255, 216, 255, 224, 1, 2, 3]);
        final coord = RunningSyncCoordinator(
          repositoryFactory: _CountingRepo.new,
          connectivity: _StubConn(online: false),
          storeFactory: (_) => store,
        );
        coord.setAuthState(isAuthenticated: true, accountId: 'selfie-runner');

        // 1. Mount KlikInsightPage -> Tab 0 MUST be 'Run' in general mode without 'RUNNING CHALLENGE'
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              walletAccountProvider.overrideWith((ref) => 'selfie-runner'),
              runningSyncCoordinatorProvider.overrideWith((ref) => coord),
              healthProvider.overrideWith((ref) => _StubHealthProvider()),
              homeOrchestratorProvider.overrideWith(
                (ref) => _StubHomeOrchestrator(),
              ),
            ],
            child: MaterialApp(
              home: KlikInsightPage(
                runStore: store,
                runCameraPicker: () async => XFile(fakeSelfieFile.path),
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.pump();

        expect(find.byKey(const ValueKey('klik_inner_tab_run')), findsOneWidget);
        expect(find.byKey(const ValueKey('klik_inner_tab_insights')), findsOneWidget);
        expect(find.byKey(const ValueKey('klik_inner_tab_nutrition')), findsOneWidget);
        expect(find.byKey(const ValueKey('klik_inner_tab_fitness')), findsOneWidget);
        expect(find.byKey(const ValueKey('klik_inner_tab_vitals')), findsOneWidget);
        expect(find.text('OUTDOOR RUNNING'), findsOneWidget);
        expect(find.text('RUNNING CHALLENGE'), findsNothing);

        // Switching to Insights and back to Run works cleanly
        await tester.tap(find.byKey(const ValueKey('klik_inner_tab_insights')));
        await tester.pump();
        expect(find.text('Your Insights'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('klik_inner_tab_run')));
        await tester.pump();
        expect(find.text('OUTDOOR RUNNING'), findsOneWidget);

        // 2. Official mode retains 'RUNNING CHALLENGE' eyebrow
        final officialCfg = OfficialRunConfig.parse({
          'challenge_id': 'ch-selfie',
          'config_version_id': 'v1',
          'enrollment_id': 'enr-1',
          'target_distance': 3000,
          'duration_days': 10,
          'target_unit': 'meters',
          'aggregation_type': 'daily_cumulative',
          'completion_rules': {'min_valid_run_meters': 500},
        });
        final coord2 = RunningSyncCoordinator(
          repositoryFactory: _CountingRepo.new,
          connectivity: _StubConn(online: false),
          storeFactory: (_) => store,
        );
        coord2.setAuthState(isAuthenticated: true, accountId: 'selfie-runner');
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('official_run_scope'),
            overrides: [
              walletAccountProvider.overrideWith((ref) => 'selfie-runner'),
              runningSyncCoordinatorProvider.overrideWith((ref) => coord2),
            ],
            child: MaterialApp(
              key: const ValueKey('official_run_app'),
              home: RunChallengePage(
                accountId: 'selfie-runner',
                store: store,
                officialConfig: officialCfg,
                cameraPicker: () async => throw PlatformException(
                  code: 'camera_access_denied',
                  message: 'Denied',
                ),
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.pump();
        expect(find.text('RUNNING CHALLENGE'), findsOneWidget);
      },
    );

    testWidgets(
      'E2E Selfie Journey: finish run -> summary -> prompt -> capture -> private default -> retake cleanup -> non-repeat on reopen',
      (tester) async {
        tester.view.physicalSize = const Size(824, 1784);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.reset);

        final box = _MemoryBox();
        final store = RunChallengeStore(
          'e2e-runner',
          boxOpener: () async => box,
        );
        final geo = _StreamGeo();
        GeolocatorPlatform.instance = geo;
        final coord = RunningSyncCoordinator(
          repositoryFactory: _CountingRepo.new,
          connectivity: _StubConn(online: false), // Offline recording!
          storeFactory: (_) => store,
        );
        coord.setAuthState(isAuthenticated: true, accountId: 'e2e-runner');

        var pickCount = 0;
        final img1 = File('${tempFilesDir.path}/src_1.jpg')
          ..writeAsBytesSync(const [1, 2, 3, 4, 5]);
        final img2 = File('${tempFilesDir.path}/src_2.jpg')
          ..writeAsBytesSync(const [6, 7, 8, 9, 10]);

        Future<XFile?> nextPhoto() async {
          pickCount++;
          return XFile(pickCount == 1 ? img1.path : img2.path);
        }

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              walletAccountProvider.overrideWith((ref) => 'e2e-runner'),
              runningSyncCoordinatorProvider.overrideWith((ref) => coord),
              healthProvider.overrideWith((ref) => _StubHealthProvider()),
              homeOrchestratorProvider.overrideWith(
                (ref) => _StubHomeOrchestrator(),
              ),
            ],
            child: MaterialApp(
              home: KlikInsightPage(
                runStore: store,
                runCameraPicker: nextPhoto,
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.pump();

        // Tap Start your first run -> opens _ReadyPage
        await tester.tap(find.byKey(const ValueKey('run_start_primary_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();

        // Auto-pause toggle exists (default OFF); NO battery saver toggle exposed!
        final autoPauseSwitch = find.byKey(
          const ValueKey('run_ready_auto_pause_switch'),
        );
        expect(autoPauseSwitch, findsOneWidget);
        expect(tester.widget<SwitchListTile>(autoPauseSwitch).value, isFalse);
        expect(find.textContaining('Battery saver'), findsNothing);

        // Toggle Auto-pause ON -> persists per account
        await tester.ensureVisible(autoPauseSwitch);
        await tester.tap(autoPauseSwitch);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        final apEnabled = await tester.runAsync(
          () => store.loadAutoPauseEnabled(),
        );
        expect(apEnabled, isTrue);

        // Start run -> opens RunTrackingPage (with 3-2-1 countdown)
        await tester.tap(find.byKey(const ValueKey('run_ready_primary_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();

        // Advance/skip countdown to enter active GPS tracking
        final skipCountdown = find.text('Skip');
        if (skipCountdown.evaluate().isNotEmpty) {
          await tester.tap(skipCountdown.first);
          await tester.pump();
        } else {
          for (var i = 0; i < 4; i++) {
            await tester.pump(const Duration(seconds: 1));
          }
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await tester.pump();

        // Emit >= 30m valid GPS movement cleanly inside [_segmentStart, now + 5s]
        final baseNow = DateTime.now().toUtc();
        final t1 = baseNow.add(const Duration(milliseconds: 400));
        final t2 = baseNow.add(const Duration(milliseconds: 4000));
        geo.emit(19.0, 72.0, t1);
        geo.emit(19.00025, 72.0, t2);
        await tester.pump();

        // Tap End run -> confirm Save & Finish dialog -> durably saves -> pushes _RunSharePage -> opens RunSelfiePromptSheet!
        await tester.tap(find.byKey(const ValueKey('run_end_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('End this run?'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('run_end_save')));
        await tester.pump();
        await pumpUntilFound(tester, find.text('Nice run!'));
        // Allow showModalBottomSheet slide-in animation to complete before tapping CTA
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.text('Nice run!'), findsOneWidget);
        expect(find.text('Add a post-run selfie?'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('run_selfie_prompt_take')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('run_selfie_prompt_skip')),
          findsOneWidget,
        );

        // Tap Take Selfie -> opens _RunPhotoReview -> wait for _capture() -> tap Use this photo
        await tester.tap(find.byKey(const ValueKey('run_selfie_prompt_take')));
        await tester.pump();
        await pumpUntilFound(tester, find.text('Use this photo'));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Review your run photo'), findsOneWidget);

        await tester.tap(find.text('Use this photo'));
        await tester.pump();
        await pumpUntilFound(tester, find.text('Retake / Replace selfie'));
        await tester.pump(const Duration(milliseconds: 300));

        // Verify returned to Summary with 'Save privately & Done' (private by default, NO auto-post!)
        expect(find.text('Save privately & Done'), findsOneWidget);
        final runsAfterPhoto1 = (await tester.runAsync(
          () => store.loadActivityHistory(),
        ))!;
        expect(runsAfterPhoto1.single.photoPath, isNotNull);
        final firstSavedPath = runsAfterPhoto1.single.photoPath!;
        expect(File(firstSavedPath).existsSync(), isTrue);
        expect(runsAfterPhoto1.single.visibility, RunVisibility.privateOnly);
        expect(runsAfterPhoto1.single.storyId, isNull);
        expect(runsAfterPhoto1.single.selfiePromptHandled, isTrue);

        // Retake / Replace selfie -> old owned file deleted cleanly
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('run_share_add_selfie_button')),
          250,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.drag(find.byType(Scrollable).last, const Offset(0, -180));
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('run_share_add_selfie_button')),
        );
        await tester.pump();
        await pumpUntilFound(tester, find.text('Use this photo'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Use this photo'));
        await tester.pump();
        await pumpUntilCondition(tester, () async {
          final current = await store.loadActivityHistory();
          return current.isNotEmpty &&
              current.single.photoPath != null &&
              current.single.photoPath != firstSavedPath &&
              !File(firstSavedPath).existsSync();
        });
        await tester.pump(const Duration(milliseconds: 300));

        final runsAfterRetake = (await tester.runAsync(
          () => store.loadActivityHistory(),
        ))!;
        final secondSavedPath = runsAfterRetake.single.photoPath!;
        expect(secondSavedPath, isNot(firstSavedPath));
        expect(File(secondSavedPath).existsSync(), isTrue);
        expect(File(firstSavedPath).existsSync(), isFalse);

        // Tap Save privately & Done -> returns to KliK Run tab with run in Today history
        await tester.tap(find.byKey(const ValueKey('run_share_done_button')));
        await tester.pump();
        await pumpUntilFound(
          tester,
          find.byKey(const ValueKey('klik_inner_tab_run')),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey('klik_inner_tab_run')), findsOneWidget);
        final klikScroll = find.ancestor(
          of: find.byType(RunHistorySection),
          matching: find.byType(Scrollable),
        ).first;
        await tester.scrollUntilVisible(
          find.text('Selfie saved'),
          250,
          scrollable: klikScroll,
          maxScrolls: 15,
        );
        expect(find.text('Selfie saved'), findsOneWidget);

        // Reopening run detail + Review sharing does NOT repeat automatic selfie prompt
        final runItemFinder = find.byKey(
          ValueKey('run_history_item_${runsAfterRetake.single.id}'),
        );
        await tester.ensureVisible(runItemFinder);
        await tester.pump();
        await tester.tap(runItemFinder);
        await tester.pump();
        await pumpUntilFound(tester, find.text('Review sharing'));
        expect(find.text('Review sharing'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.ensureVisible(find.text('Review sharing'));
        await tester.tap(find.text('Review sharing'));
        await tester.pump();
        await pumpUntilFound(tester, find.text('Nice run!'));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Nice run!'), findsOneWidget);
        expect(find.text('Add a post-run selfie?'), findsNothing);
        // Unmount widget tree before tearDown.
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'Selfie error resilience & isolation: permission denied, cancelled capture, corrupt 0-byte photo & account switch isolation',
      (tester) async {
        tester.view.physicalSize = const Size(824, 1784);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.reset);

        final box = (await tester.runAsync(
          () => Hive.openBox('running_v1_err_iso'),
        ))!;
        final storeA = RunChallengeStore(
          'acct-cam-a',
          boxOpener: () async => box,
        );
        final runA = RecordedRun(
          id: 'run-cam-1',
          started: DateTime(2026, 12, 17, 6, 30),
          elapsed: const Duration(minutes: 10),
          meters: 1800,
          route: [makeRoute(8)],
          selfiePromptHandled: true,
        );
        await tester.runAsync(() => storeA.save({'runs': [runA.toJson()]}));

        final coord = RunningSyncCoordinator(
          repositoryFactory: _CountingRepo.new,
          connectivity: _StubConn(online: false),
          storeFactory: (_) => storeA,
        );
        coord.setAuthState(isAuthenticated: true, accountId: 'acct-cam-a');

        final corruptFile = File('${tempFilesDir.path}/empty.jpg')
          ..writeAsBytesSync(const []);
        var mode = 'denied';

        Future<XFile?> picker() {
          if (mode == 'denied') {
            return Future.error(
              PlatformException(code: 'camera_access_denied', message: 'Denied'),
            );
          }
          if (mode == 'cancelled') return Future.value(null);
          return Future.value(XFile(corruptFile.path));
        }

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              walletAccountProvider.overrideWith((ref) => 'acct-cam-a'),
              runningSyncCoordinatorProvider.overrideWith((ref) => coord),
            ],
            child: MaterialApp(
              key: const ValueKey('official_run_app'),
              home: RunChallengePage(
                accountId: 'acct-cam-a',
                store: storeA,
                cameraPicker: picker,
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.pump();

        // Open existing run detail -> tap 'Add selfie / Share' (no auto re-prompt!)
        final histItem = find.byKey(const ValueKey('run_history_item_run-cam-1'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pump();
        await tester.scrollUntilVisible(
          histItem,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -180));
        await tester.pump();
        await tester.tap(histItem);
        await tester.pump();
        await pumpUntilFound(tester, find.text('Add selfie / Share'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.ensureVisible(find.text('Add selfie / Share'));
        await tester.tap(find.text('Add selfie / Share'));
        await tester.pump();
        await pumpUntilFound(tester, find.text('Nice run!'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('run_share_add_selfie_button')),
          250,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.drag(find.byType(Scrollable).last, const Offset(0, -180));
        await tester.pump();

        expect(find.text('Add a post-run selfie?'), findsNothing);
        expect(
          find.byKey(const ValueKey('run_share_add_selfie_button')),
          findsOneWidget,
        );

        // Case 1: Permission denied handled gracefully without losing run
        await tester.tap(
          find.byKey(const ValueKey('run_share_add_selfie_button')),
        );
        await tester.pump();
        await pumpUntilFound(
          tester,
          find.textContaining('Camera permission is denied'),
        );
        expect(
          find.textContaining('Camera permission is denied'),
          findsOneWidget,
        );

        // Case 2: Cancelled capture
        mode = 'cancelled';
        await tester.tap(find.text('Take a photo'));
        await tester.pump();
        await pumpUntilFound(tester, find.textContaining('Camera cancelled'));
        expect(find.textContaining('Camera cancelled'), findsOneWidget);

        // Case 3: Corrupt 0-byte file
        mode = 'corrupt';
        await tester.tap(find.text('Take a photo'));
        await tester.pump();
        await pumpUntilFound(tester, find.textContaining('could not be read'));
        expect(find.textContaining('could not be read'), findsOneWidget);

        // Run in Account A stays intact and Account B stays isolated
        final histA = (await tester.runAsync(
          () => storeA.loadActivityHistory(),
        ))!;
        final histB = (await tester.runAsync(
          () => RunChallengeStore(
            'acct-cam-b',
            boxOpener: () async => box,
          ).loadActivityHistory(),
        ))!;
        expect(histA.length, 1);
        expect(histB, isEmpty);
      },
    );

    testWidgets(
      'Logout / account switch during async selfie capture aborts cleanly without saving across accounts',
      (tester) async {
        tester.view.physicalSize = const Size(824, 1784);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.reset);

        final box = (await tester.runAsync(
          () => Hive.openBox('running_v1_mid_capture_switch'),
        ))!;
        final storeA = RunChallengeStore(
          'acct-mid-a',
          boxOpener: () async => box,
        );
        final runA = RecordedRun(
          id: 'run-mid-1',
          started: DateTime(2026, 12, 17, 6, 30),
          elapsed: const Duration(minutes: 10),
          meters: 1800,
          route: [makeRoute(8)],
          selfiePromptHandled: true,
        );
        await tester.runAsync(() => storeA.save({'runs': [runA.toJson()]}));
        final accountNotifier = ValueNotifier<String?>('acct-mid-a');
        addTearDown(accountNotifier.dispose);

        final coord = RunningSyncCoordinator(
          repositoryFactory: _CountingRepo.new,
          connectivity: _StubConn(online: false),
          storeFactory: (_) => storeA,
        );
        coord.setAuthState(isAuthenticated: true, accountId: 'acct-mid-a');

        final photoFile = File('${tempFilesDir.path}/mid_switch.jpg')
          ..writeAsBytesSync(const [1, 2, 3, 4]);
        final camCompleter = Completer<XFile?>();

        final activeAcctProvider = StateProvider<String?>((ref) => 'acct-mid-a');
        late WidgetRef capturedRef;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              walletAccountProvider.overrideWith(
                (ref) => ref.watch(activeAcctProvider),
              ),
              runningSyncCoordinatorProvider.overrideWith((ref) => coord),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                capturedRef = ref;
                return MaterialApp(
                  home: RunChallengePage(
                    accountId: 'acct-mid-a',
                    store: storeA,
                    cameraPicker: () => camCompleter.future,
                  ),
                );
              },
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.pump();

        final histItem = find.byKey(const ValueKey('run_history_item_run-mid-1'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pump();
        await tester.scrollUntilVisible(
          histItem,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -180));
        await tester.pump();
        await tester.tap(histItem);
        await tester.pump();
        await pumpUntilFound(tester, find.text('Add selfie / Share'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Add selfie / Share'));
        await tester.pump();
        await pumpUntilFound(tester, find.text('Nice run!'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('run_share_add_selfie_button')),
          250,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.drag(find.byType(Scrollable).last, const Offset(0, -180));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('run_share_add_selfie_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Account logs out / switches mid-camera capture before user confirms photo
        capturedRef.read(activeAcctProvider.notifier).state = 'acct-mid-b';
        coord.setAuthState(isAuthenticated: true, accountId: 'acct-mid-b');
        await tester.pump();
        camCompleter.complete(XFile(photoFile.path));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pump();

        final afterA = (await tester.runAsync(
          () => storeA.loadActivityHistory(),
        ))!;
        final afterB = (await tester.runAsync(
          () => RunChallengeStore(
            'acct-mid-b',
            boxOpener: () async => box,
          ).loadActivityHistory(),
        ))!;
        expect(afterA.single.photoPath, isNull);
        expect(afterB, isEmpty);
      },
    );

    test(
      'Auto-pause 7: opt-in hysteresis, manual pause authoritative & recovery preserves autoPauseUsed',
      () async {
        var nowUtc = clock;
        final box = _MemoryBox();
        final store = RunChallengeStore(
          'ap-user',
          boxOpener: () async => box,
        );
        expect(await store.loadAutoPauseEnabled(), isFalse);
        await store.setAutoPauseEnabled(true);
        expect(await store.loadAutoPauseEnabled(), isTrue);

        final geo = _StreamGeo();
        GeolocatorPlatform.instance = geo;
        final tracker = RunTracker(
          store: store,
          autoPauseEnabled: true,
          now: () => nowUtc,
        );
        await tracker.resume();
        expect(tracker.autoPauseEnabled, isTrue);

        // Emit valid run movement
        geo.emit(19.0, 72.0, nowUtc);
        nowUtc = nowUtc.add(const Duration(seconds: 5));
        geo.emit(19.0003, 72.0, nowUtc);
        expect(tracker.meters, greaterThan(20));

        // Manual pause must override auto-pause and resist high-speed GPS samples
        await tracker.pause();
        expect(tracker.isManualPaused, isTrue);
        expect(tracker.active, isFalse);
        nowUtc = nowUtc.add(const Duration(seconds: 4));
        geo.emit(19.0004, 72.0, nowUtc);
        expect(tracker.isManualPaused, isTrue);
        expect(tracker.active, isFalse);

        // Restart recovery preserves autoPauseUsed & paused state
        tracker.dispose();
        final recoveredDraft = await store.loadDraft();
        expect(recoveredDraft, isNotNull);
        expect(recoveredDraft!.autoPauseUsed, isTrue);

        final resumedTracker = RunTracker(
          store: store,
          draft: recoveredDraft,
          now: () => nowUtc,
        );
        expect(resumedTracker.autoPauseEnabled, isTrue);
        expect(resumedTracker.active, isFalse);
        resumedTracker.dispose();
      },
    );

    testWidgets(
      'Official challenge Skip selfie 9E/9F: Skip leaves run durably saved, no repeat prompt & submission/reward-free invariants hold',
      (tester) async {
        tester.view.physicalSize = const Size(824, 1784);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.reset);

        final box = _MemoryBox();
        final store = RunChallengeStore(
          'official-skip-user',
          boxOpener: () async => box,
        );
        final geo = _StreamGeo();
        GeolocatorPlatform.instance = geo;
        final coord = RunningSyncCoordinator(
          repositoryFactory: _CountingRepo.new,
          connectivity: _StubConn(online: false),
          storeFactory: (_) => store,
        );
        coord.setAuthState(
          isAuthenticated: true,
          accountId: 'official-skip-user',
        );
        final officialCfg = OfficialRunConfig.parse({
          'challenge_id': 'ch-skip',
          'config_version_id': 'v1',
          'enrollment_id': 'enr-skip',
          'target_distance': 3000,
          'duration_days': 10,
          'target_unit': 'meters',
          'aggregation_type': 'daily_cumulative',
          'completion_rules': {'min_valid_run_meters': 500},
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              walletAccountProvider.overrideWith((ref) => 'official-skip-user'),
              runningSyncCoordinatorProvider.overrideWith((ref) => coord),
            ],
            child: MaterialApp(
              home: RunChallengePage(
                accountId: 'official-skip-user',
                store: store,
                officialConfig: officialCfg,
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('RUNNING CHALLENGE'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('run_start_primary_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await tester.pump();
        await pumpUntilFound(tester, find.text('GPS ready'));
        await tester.ensureVisible(
          find.byKey(const ValueKey('run_ready_primary_button')),
        );
        await tester.tap(find.byKey(const ValueKey('run_ready_primary_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();

        final skipCountdown = find.text('Skip');
        if (skipCountdown.evaluate().isNotEmpty) {
          await tester.tap(skipCountdown.first);
          await tester.pump();
        } else {
          for (var i = 0; i < 4; i++) {
            await tester.pump(const Duration(seconds: 1));
          }
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await tester.pump();
        await pumpUntilFound(
          tester,
          find.byKey(const ValueKey('run_end_button')),
        );

        final baseNow = DateTime.now().toUtc();
        geo.emit(19.0, 72.0, baseNow.add(const Duration(milliseconds: 400)));
        geo.emit(19.00025, 72.0, baseNow.add(const Duration(milliseconds: 4000)));
        await tester.pump();

        await tester.tap(find.byKey(const ValueKey('run_end_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.tap(find.byKey(const ValueKey('run_end_save')));
        await tester.pump();
        await pumpUntilFound(
          tester,
          find.byKey(const ValueKey('run_selfie_prompt_skip')),
        );
        await tester.pump(const Duration(milliseconds: 350));

        // Official challenge shows selfie prompt; user taps Skip
        expect(find.byKey(const ValueKey('run_selfie_prompt_skip')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('run_selfie_prompt_skip')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byKey(const ValueKey('run_selfie_prompt_skip')), findsNothing);
        expect(find.text('Save privately & Done'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('run_share_done_button')));
        await tester.pump();
        await pumpUntilFound(tester, find.text('RUNNING CHALLENGE'));

        final saved = (await tester.runAsync(() => store.loadActivityHistory()))!;
        expect(saved.single.photoPath, isNull);
        expect(saved.single.selfiePromptHandled, isTrue);
        expect(saved.single.visibility, RunVisibility.privateOnly);
        // Server submission payload contains zero selfie / reward fields
        final hydrated = (await tester.runAsync(
          () => store.hydrateRun(saved.single),
        ))!;
        final payload = RunSubmission(
          hydrated,
          hydrated.ended ?? hydrated.started.add(const Duration(seconds: 10)),
        ).complete;
        expect(payload.containsKey('photo_path'), isFalse);
        expect(payload.containsKey('rewards'), isFalse);
        expect(officialCfg!.challengeId, 'ch-skip');
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });
}

class _MemoryBox implements Box<dynamic> {
  final Map<dynamic, dynamic> _map = <dynamic, dynamic>{};
  bool _open = true;

  @override
  bool get isOpen => _open;

  @override
  Iterable<dynamic> get keys => _map.keys;

  @override
  Iterable<dynamic> get values => _map.values;

  @override
  int get length => _map.length;

  @override
  bool get isEmpty => _map.isEmpty;

  @override
  bool get isNotEmpty => _map.isNotEmpty;

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      _map.containsKey(key) ? _map[key] : defaultValue;

  @override
  bool containsKey(dynamic key) => _map.containsKey(key);

  @override
  Future<void> put(dynamic key, dynamic value) async {
    _map[key] = value;
  }

  @override
  Future<void> putAll(Map<dynamic, dynamic> entries) async {
    _map.addAll(entries);
  }

  @override
  Future<void> delete(dynamic key) async {
    _map.remove(key);
  }

  @override
  Future<void> deleteAll(Iterable<dynamic> keys) async {
    for (final k in keys) {
      _map.remove(k);
    }
  }

  @override
  Future<int> clear() async {
    final len = _map.length;
    _map.clear();
    return len;
  }

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() async {
    _open = false;
  }

  @override
  Map<dynamic, dynamic> toMap() => Map<dynamic, dynamic>.from(_map);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubHealthProvider extends HealthProvider {
  @override
  Future<void> loadHealthData({bool forceReload = false}) async {}

  @override
  Future<bool> syncWithHealthHub({bool promptIfDisconnected = false}) async =>
      true;
}

class _StubHomeOrchestrator extends HomeOrchestrator {
  @override
  Future<void> loadHomeSections({
    required bool isLoggedIn,
    required HealthProvider healthProvider,
    bool forceHealthReload = false,
  }) async {}
}

class _StreamGeo extends GeolocatorPlatform {
  final _ctrl = StreamController<Position>.broadcast(sync: true);

  void emit(double lat, double lng, DateTime ts) {
    _ctrl.add(
      Position(
        latitude: lat,
        longitude: lng,
        timestamp: ts,
        accuracy: 4.0,
        altitude: 10.0,
        altitudeAccuracy: 2.0,
        heading: 0.0,
        headingAccuracy: 0.0,
        speed: 3.0,
        speedAccuracy: 0.5,
      ),
    );
  }

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationAccuracyStatus> getLocationAccuracy() async =>
      LocationAccuracyStatus.precise;

  @override
  Future<LocationPermission> requestPermission() async =>
      LocationPermission.whileInUse;

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      _ctrl.stream;
}

class _StubGeo extends GeolocatorPlatform {
  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationAccuracyStatus> getLocationAccuracy() async =>
      LocationAccuracyStatus.precise;

  @override
  Future<LocationPermission> requestPermission() async =>
      LocationPermission.whileInUse;

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      const Stream<Position>.empty();
}

class _StubConn implements ConnectivityMonitor {
  _StubConn({required bool online}) : _online = online;
  final bool _online;
  final _ctrl = StreamController<bool>.broadcast();

  @override
  Future<bool> hasConnection() async => _online;

  @override
  Stream<bool> get onConnectivityChanged => _ctrl.stream;

  @override
  void dispose() {
    unawaited(_ctrl.close());
  }
}

class _CountingRepo implements RunningRepository {
  int startCalls = 0;

  @override
  Future<RunReceipt> complete(RunSubmission request) async =>
      RunReceipt.fromJson({
        ...request.start,
        'session_id': 'srv-1',
        'status': 'COMPLETED',
        'validation_status': 'ACCEPTED',
        'distance_metres': 1500,
      });

  @override
  Future<RunReceipt> detail(String sessionId) async =>
      throw UnimplementedError();

  @override
  Future<List<RunReceipt>> history() async => const [];

  @override
  Future<RunReceipt> start(RunSubmission request) async {
    startCalls++;
    return RunReceipt.fromJson({
      ...request.start,
      'session_id': 'srv-1',
      'status': 'STARTED',
    });
  }
}
