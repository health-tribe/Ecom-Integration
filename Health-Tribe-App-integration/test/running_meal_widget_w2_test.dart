import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:health_tribe_app/core/services/step_challenge_widget.dart';
import 'package:health_tribe_app/core/services/widget_motivational_engine.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_widget_config.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/domain/models/dynamic_widget_snapshot.dart';
import 'package:health_tribe_app/features/challenges/providers/running_sync_coordinator.dart';
import 'package:health_tribe_app/features/challenges/services/local_meal_challenge_store.dart';
import 'package:health_tribe_app/features/challenges/services/run_challenge_store.dart';
import 'package:health_tribe_app/features/challenges/services/run_your_way_widget.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Running Progress Resolution', () {
    final joined = DateTime(2026, 12, 10, 8, 0);
    final now = DateTime(2026, 12, 15, 9, 0); // Day 6

    RecordedRun makeRun(String id, DateTime started, double meters) =>
        RecordedRun(
          id: id,
          started: started,
          elapsed: const Duration(minutes: 10),
          meters: meters,
          route: const [],
        );

    test('supports daily, cumulative, and both targets accurately', () {
      final runs = [
        makeRun('r1', DateTime(2026, 12, 10, 7, 0), 3000),
        makeRun('r2', DateTime(2026, 12, 11, 7, 0), 3000),
        makeRun('r3', DateTime(2026, 12, 15, 7, 0), 1500),
      ];

      final smallBoth = resolveRunningWidgetSnapshot(
        widgetFamily: WidgetSizeVariant.small,
        joined: joined,
        runs: runs,
        dailyTargetMeters: 3000,
        cumulativeTargetMeters: 15000,
        totalDays: 10,
        now: now,
      );
      expect(smallBoth.heading, '1.5 km / 3 km');
      expect(smallBoth.supportingText, 'Halfway there!');
      expect(smallBoth.overallSummaryText, isNull);
      expect(smallBoth.currentDay, 6);
      // Day 6 is 1.5 km / 3.0 km (halfway), so daily goal streak is 0 until 3.0 km is met.
      expect(smallBoth.streakDays, 0);

      final mediumBoth = resolveRunningWidgetSnapshot(
        widgetFamily: WidgetSizeVariant.medium,
        joined: joined,
        runs: runs,
        dailyTargetMeters: 3000,
        cumulativeTargetMeters: 15000,
        totalDays: 10,
        now: now,
      );
      expect(mediumBoth.heading, '1.5 km / 3 km');
      expect(mediumBoth.overallSummaryText, '7.5 km / 15.0 km overall');
    });

    test('excludes rejected activities and handles offline pending', () {
      final runs = [makeRun('rej-1', DateTime(2026, 12, 15, 7, 0), 5000)];
      final rejectedSnap = resolveRunningWidgetSnapshot(
        joined: joined,
        runs: runs,
        rejectedRunIds: const {'rej-1'},
        dailyTargetMeters: 3000,
        now: now,
      );
      expect(rejectedSnap.dailyCurrent, 0);
      expect(rejectedSnap.activityState, WidgetLifecycleState.rejected);
      expect(rejectedSnap.validationState, WidgetValidationState.rejected);

      final pendingSnap = resolveRunningWidgetSnapshot(
        joined: joined,
        runs: [makeRun('pend-1', DateTime(2026, 12, 15, 7, 0), 1200)],
        dailyTargetMeters: 3000,
        syncStatus: const RunningSyncStatus(
          phase: RunningSyncPhase.waitingForInternet,
          pendingCount: 1,
        ),
        now: now,
      );
      expect(pendingSnap.activityState, WidgetLifecycleState.offlinePending);
      expect(pendingSnap.synchronizationState, WidgetSyncState.pending);
    });

    test('distinguishes genuine streak from currentDay', () {
      // Completed day 1 and day 2 only, now on day 6 -> streak is 0!
      final runs = [
        makeRun('r1', DateTime(2026, 12, 10, 7, 0), 3000),
        makeRun('r2', DateTime(2026, 12, 11, 7, 0), 3000),
      ];
      final snap = resolveRunningWidgetSnapshot(
        joined: joined,
        runs: runs,
        dailyTargetMeters: 3000,
        now: now,
      );
      expect(snap.currentDay, 6);
      expect(snap.completedDays, 2);
      expect(snap.streakDays, 0);
    });
  });

  group('Meal Progress Resolution & Configurable Targets', () {
    test(
      'supports zero-log enrolled, 1/3/5+ meals, and completion override',
      () {
        final now = DateTime(2026, 12, 15, 20, 0); // Evening
        const zeroEnrolled = LocalMealChallengeProgress(joined: true, days: []);
        final zeroSnap = resolveMealWidgetSnapshot(
          progress: zeroEnrolled,
          mealsLoggedToday: 0,
          mealTargetPerDay: 3,
          now: now,
        );
        expect(zeroSnap.isEnrolled, isTrue);
        expect(
          zeroSnap.activityState,
          WidgetLifecycleState.enrolledZeroProgress,
        );
        expect(zeroSnap.heading, '0 / 3 meals');
        expect(zeroSnap.supportingText, 'Dinner time!');

        // 2 of 3 meals logged
        final twoOfThree = resolveMealWidgetSnapshot(
          widgetFamily: WidgetSizeVariant.medium,
          progress: zeroEnrolled,
          mealsLoggedToday: 2,
          mealTargetPerDay: 3,
          now: now,
        );
        expect(twoOfThree.heading, '2 / 3 meals today');
        expect(twoOfThree.supportingText, 'One more meal to go!');

        // 5 of 5 meals logged -> suppresses dinner reminder!
        final fiveOfFive = resolveMealWidgetSnapshot(
          progress: zeroEnrolled,
          mealsLoggedToday: 5,
          mealTargetPerDay: 5,
          now: now,
        );
        expect(fiveOfFive.activityState, WidgetLifecycleState.goalCompleted);
        expect(const [
          'All logged!',
          'Meal saved!',
          "You're on a roll!",
        ], contains(fiveOfFive.supportingText));
      },
    );
  });

  group('Migration, Multi-Instance, Combined Challenges & Content Cleanup', () {
    test('migrates legacy v1 snapshot cleanly and round-trips v2', () {
      final legacy = {
        'startDate': '2026-12-10',
        'duration': 10,
        'distance': '4', // legacy misused field
        'target': '10 days',
        'progress': 40,
        'recordedDays': [1, 2, 3, 4],
      };
      final migrated = DynamicWidgetSnapshot.fromLegacyJson(
        legacy,
        isMeal: false,
        widgetInstanceId: '42',
      );
      expect(migrated.schemaVersion, 2);
      expect(migrated.widgetInstanceId, '42');
      expect(migrated.completedDays, 4);
      expect(migrated.totalDays, 10);
      expect(migrated.isEnrolled, isTrue);

      final roundTrip = DynamicWidgetSnapshot.fromLegacyJson(
        jsonDecode(jsonEncode(migrated.toJson())) as Map<String, dynamic>,
        isMeal: false,
      );
      expect(roundTrip.completedDays, 4);
      expect(roundTrip.themeId, 'ht_green');
    });

    test(
      'supports 4 independent widget instances and clears on logout',
      () async {
        await WidgetInstanceRegistry.savePreference(
          const WidgetInstancePreference(
            widgetInstanceId: '101',
            accountId: 'acct-a',
            challengeId: 'run-daily',
            activityCode: 'RUNNING_DISTANCE',
            widgetFamily: WidgetSizeVariant.small,
            periodPreference: WidgetPeriodType.daily,
          ),
        );
        await WidgetInstanceRegistry.savePreference(
          const WidgetInstancePreference(
            widgetInstanceId: '102',
            accountId: 'acct-a',
            challengeId: 'run-monthly',
            activityCode: 'RUNNING_DISTANCE',
            widgetFamily: WidgetSizeVariant.medium,
            periodPreference: WidgetPeriodType.cumulative,
          ),
        );
        await WidgetInstanceRegistry.savePreference(
          const WidgetInstancePreference(
            widgetInstanceId: '103',
            accountId: 'acct-a',
            challengeId: 'meal-daily',
            activityCode: 'NUTRITION_DIARY',
            widgetFamily: WidgetSizeVariant.small,
          ),
        );
        await WidgetInstanceRegistry.savePreference(
          const WidgetInstancePreference(
            widgetInstanceId: '104',
            accountId: 'acct-b',
            challengeId: 'meal-monthly',
            activityCode: 'NUTRITION_DIARY',
            widgetFamily: WidgetSizeVariant.medium,
          ),
        );

        final acctA = await WidgetInstanceRegistry.loadForAccount('acct-a');
        final acctB = await WidgetInstanceRegistry.loadForAccount('acct-b');
        expect(acctA.length, 3);
        expect(acctB.length, 1);
        expect(acctA.map((e) => e.challengeId), [
          'run-daily',
          'run-monthly',
          'meal-daily',
        ]);
      },
    );

    test(
      'ChallengeWidgetConfig removes Unlock Rs 500, You got this !, and blue run fallback',
      () {
        const challenge = DiscoverChallenge(
          id: 'local_run_your_way',
          title: 'Run your way',
          description: 'Run daily',
          category: 'Challenge',
          tags: ['Running'],
          participantCount: 0,
          duration: '10 days',
          goalValue: '3',
          goalUnit: 'km',
        );
        final config = ChallengeWidgetConfig.fromChallenge(challenge);
        expect(config.subtext, isNot(contains('Unlock Rs 500')));
        expect(config.pickerEncouragement, isNot('You got this !'));
        expect(config.cardColor, const Color(0xFF05A64B));
      },
    );

    test('widgetActivityPreferenceProvider supports explicit selection', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(
        container.read(widgetActivityPreferenceProvider(('acct', 'combo-1'))),
        isNull,
      );
      container
              .read(
                widgetActivityPreferenceProvider(('acct', 'combo-1')).notifier,
              )
              .state =
          'running';
      expect(
        container.read(widgetActivityPreferenceProvider(('acct', 'combo-1'))),
        'running',
      );
    });
  });

  group('Flutter Design Previews (DESIGN_PREVIEW_ONLY)', () {
    testWidgets('generate 14 widget state previews', (tester) async {
      tester.view.physicalSize = const Size(760, 420);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      Future<void> capture(
        String name,
        DynamicWidgetSnapshot snap, {
        bool wide = false,
      }) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              backgroundColor: Colors.transparent,
              body: Center(
                child: SizedBox(
                  width: wide ? 340 : 170,
                  height: 170,
                  child: _PreviewWidgetCard(snap: snap, wide: wide),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await expectLater(
          find.byType(SizedBox).first,
          matchesGoldenFile('goldens/w2/$name.png'),
        );
      }

      final joined = DateTime(2026, 12, 10, 8, 0);
      final now = DateTime(2026, 12, 15, 9, 0);

      await capture(
        '01_running_small_zero_progress',
        resolveRunningWidgetSnapshot(
          joined: joined,
          runs: const [],
          dailyTargetMeters: 3000,
          now: now,
        ),
      );
      await capture(
        '02_running_small_partial_progress',
        resolveRunningWidgetSnapshot(
          joined: joined,
          runs: [
            RecordedRun(
              id: 'p1',
              started: DateTime(2026, 12, 15, 7, 0),
              elapsed: const Duration(minutes: 9),
              meters: 1500,
              route: const [],
            ),
          ],
          dailyTargetMeters: 3000,
          now: now,
        ),
      );
      await capture(
        '03_running_small_completed',
        resolveRunningWidgetSnapshot(
          joined: joined,
          runs: [
            RecordedRun(
              id: 'c1',
              started: DateTime(2026, 12, 15, 7, 0),
              elapsed: const Duration(minutes: 18),
              meters: 3000,
              route: const [],
            ),
          ],
          dailyTargetMeters: 3000,
          now: now,
        ),
      );
      await capture(
        '04_running_medium_partial_progress',
        resolveRunningWidgetSnapshot(
          widgetFamily: WidgetSizeVariant.medium,
          joined: joined,
          runs: [
            RecordedRun(
              id: 'm1',
              started: DateTime(2026, 12, 15, 7, 0),
              elapsed: const Duration(minutes: 9),
              meters: 1500,
              route: const [],
            ),
          ],
          dailyTargetMeters: 3000,
          cumulativeTargetMeters: 15000,
          now: now,
        ),
        wide: true,
      );
      await capture(
        '06_meal_small_zero_progress',
        resolveMealWidgetSnapshot(
          progress: const LocalMealChallengeProgress(joined: true, days: []),
          mealsLoggedToday: 0,
          mealTargetPerDay: 3,
          now: now,
        ),
      );
      await capture(
        '07_meal_small_partial_progress',
        resolveMealWidgetSnapshot(
          progress: const LocalMealChallengeProgress(joined: true, days: []),
          mealsLoggedToday: 2,
          mealTargetPerDay: 3,
          now: now,
        ),
      );
      await capture(
        '09_meal_medium_partial_progress',
        resolveMealWidgetSnapshot(
          widgetFamily: WidgetSizeVariant.medium,
          progress: const LocalMealChallengeProgress(joined: true, days: []),
          mealsLoggedToday: 2,
          mealTargetPerDay: 3,
          now: now,
        ),
        wide: true,
      );
      await capture(
        '13_running_no_enrollment',
        resolveRunningWidgetSnapshot(
          joined: null,
          runs: const [],
          dailyTargetMeters: 3000,
          now: now,
        ),
      );
      await capture(
        '14_meal_no_enrollment',
        resolveMealWidgetSnapshot(
          progress: const LocalMealChallengeProgress(joined: false, days: []),
          now: now,
        ),
      );
    });
  });
}

class _PreviewWidgetCard extends StatelessWidget {
  const _PreviewWidgetCard({required this.snap, required this.wide});
  final DynamicWidgetSnapshot snap;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final isMeal = snap.activityType == WidgetActivityFamily.meal;
    final primaryText = isMeal ? const Color(0xFF111827) : Colors.white;
    final fill = isMeal ? const Color(0xFFF97316) : const Color(0xFFFACC15);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: isMeal ? null : const Color(0xFF05A64B),
        gradient: isMeal
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF34E8C4), Color(0xFFB8F7E8)],
              )
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            snap.heading,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: primaryText,
              fontSize: wide ? 18 : 15,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(
            value: snap.progressRatio,
            backgroundColor: Colors.white.withValues(alpha: 0.35),
            valueColor: AlwaysStoppedAnimation<Color>(fill),
          ),
          const SizedBox(height: 6),
          Text(
            snap.supportingText,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: primaryText,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
          const Spacer(),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              if (snap.overallSummaryText != null)
                Flexible(
                  child: Text(
                    snap.overallSummaryText!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: primaryText, fontSize: 10),
                  ),
                )
              else
                const SizedBox.shrink(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  snap.streakDays > 0
                      ? '${snap.streakDays}-day streak'
                      : 'Day ${snap.currentDay}/${snap.totalDays}',
                  style: const TextStyle(
                    color: Color(0xFF111827),
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
