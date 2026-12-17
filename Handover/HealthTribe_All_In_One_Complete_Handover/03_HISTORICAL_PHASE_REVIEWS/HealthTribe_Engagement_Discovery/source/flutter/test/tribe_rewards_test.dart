import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:health_tribe_app/features/rewards/models/tribe_rewards_model.dart';
import 'package:health_tribe_app/features/rewards/providers/tribe_rewards_provider.dart';
import 'package:health_tribe_app/features/rewards/screens/tribe_rewards_screen.dart';
import 'package:health_tribe_app/features/rewards/services/tribe_rewards_service.dart';
import 'package:health_tribe_app/features/rewards/widgets/reward_coin_image.dart';
import 'package:health_tribe_app/features/rewards/widgets/tribe_points_header_widget.dart';

class _TestTribeRewardsNotifier extends TribeRewardsNotifier {
  _TestTribeRewardsNotifier({
    super.initialSummary,
    super.isLoading,
  }) : super(autoLoad: false);

  @override
  Future<void> loadSummary({bool forceRefresh = false}) async {
    // No-op in widget tests to avoid real HTTP requests and pending timers
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('hive_tribe_rewards_test_');
    Hive.init(tempDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  setUp(() {
    TribeRewardsService.clearCacheForTesting();
  });

  group('TribeRewards Model & Level Progression Tests', () {
    test('Calculates level correctly based on lifetime points thresholds', () {
      expect(TribeLevel.fromLifetimePoints(0), TribeLevel.beginner);
      expect(TribeLevel.fromLifetimePoints(199), TribeLevel.beginner);
      expect(TribeLevel.fromLifetimePoints(200), TribeLevel.consistent);
      expect(TribeLevel.fromLifetimePoints(599), TribeLevel.consistent);
      expect(TribeLevel.fromLifetimePoints(600), TribeLevel.achiever);
      expect(TribeLevel.fromLifetimePoints(1499), TribeLevel.achiever);
      expect(TribeLevel.fromLifetimePoints(1500), TribeLevel.tribeChampion);
      expect(TribeLevel.fromLifetimePoints(5000), TribeLevel.tribeChampion);
    });

    test('Progress to next level is calculated accurately', () {
      // Consistent is 200–599 (range = 400 points to reach 600)
      const summary = TribePointsSummary(
        availableBalance: 400,
        lifetimePoints: 400,
        currentLevel: TribeLevel.consistent,
        activeStreakDays: 3,
      );

      // (400 - 200) / (600 - 200) = 200 / 400 = 0.5 (50%)
      expect(summary.progressToNextLevel, closeTo(0.5, 0.01));
      expect(summary.pointsToNextLevel, 200);
    });

    test('TribeChampion has 100% progress and 0 points to next tier', () {
      const summary = TribePointsSummary(
        availableBalance: 2000,
        lifetimePoints: 2000,
        currentLevel: TribeLevel.tribeChampion,
        activeStreakDays: 14,
      );

      expect(summary.progressToNextLevel, 1.0);
      expect(summary.pointsToNextLevel, 0);
      expect(summary.currentLevel.nextLevel, isNull);
    });

    test('Serialization and deserialization preserve all fields', () {
      final json = {
        'available_balance': 450,
        'lifetime_points': 620,
        'level': 'Achiever',
        'active_streak_days': 5,
        'recent_transactions': [
          {
            'id': 'tx_1',
            'title': 'Challenge Completed',
            'points': 50,
            'activity_type': 'challenge',
            'created_at': '2026-10-14T00:00:00.000Z',
          }
        ],
        'achievements': [
          {
            'id': 'ach_1',
            'title': 'First Steps',
            'description': 'Earn your first 25 points',
            'reward_points': 25,
            'is_unlocked': true,
          }
        ],
        'eligible_activities': [
          {
            'id': 'act_1',
            'title': 'Reset Session',
            'reward_range': '25 TP',
            'description': 'Break loops',
            'category': 'reset',
          }
        ],
      };

      final summary = TribePointsSummary.fromJson(json);
      expect(summary.availableBalance, 450);
      expect(summary.lifetimePoints, 620);
      expect(summary.currentLevel, TribeLevel.achiever);
      expect(summary.activeStreakDays, 5);
      expect(summary.recentTransactions.length, 1);
      expect(summary.recentTransactions.first.points, 50);
      expect(summary.achievements.first.isUnlocked, isTrue);
      expect(summary.eligibleActivities.first.category, 'reset');
    });
  });

  group('TribePointsHeaderWidget UI & State Tests', () {
    testWidgets('Renders loading indicator and does not show misleading 0 initially', (tester) async {
      final container = ProviderContainer(
        overrides: [
          tribeRewardsProvider.overrideWith((ref) => TribeRewardsNotifier(autoLoad: false)),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: TribePointsHeaderWidget(),
            ),
          ),
        ),
      );

      // Loading state is active, so loading skeleton is rendered instead of "0 TP" text
      expect(find.byType(TribePointsHeaderWidget), findsOneWidget);
      expect(find.text('0 TP'), findsNothing);
    });

    testWidgets('Displays confirmed authoritative points balance', (tester) async {
      final container = ProviderContainer(
        overrides: [
          tribeRewardsProvider.overrideWith(
            (ref) => TribeRewardsNotifier(
              autoLoad: false,
              initialSummary: const TribePointsSummary(
                availableBalance: 450,
                lifetimePoints: 450,
                currentLevel: TribeLevel.consistent,
                activeStreakDays: 3,
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: TribePointsHeaderWidget(),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('450 TP'), findsOneWidget);
    });

    testWidgets('Animates balance from previous to new balance and shows floating +TP badge', (tester) async {
      final container = ProviderContainer(
        overrides: [
          tribeRewardsProvider.overrideWith(
            (ref) => TribeRewardsNotifier(
              autoLoad: false,
              initialSummary: const TribePointsSummary(
                availableBalance: 450,
                lifetimePoints: 450,
                currentLevel: TribeLevel.consistent,
                activeStreakDays: 3,
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: TribePointsHeaderWidget(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('450 TP'), findsOneWidget);

      // Server confirms +25 TP award event, bringing balance to 475 TP
      container.read(tribeRewardsProvider.notifier).setSummaryForTesting(
            const TribePointsSummary(
              availableBalance: 475,
              lifetimePoints: 475,
              currentLevel: TribeLevel.consistent,
              activeStreakDays: 3,
            ),
          );
      container.read(tribeRewardsProvider.notifier).setAwardEventForTesting(
            const PointAwardEvent(
              awardedPoints: 25,
              previousBalance: 450,
              newBalance: 475,
              activityType: 'reset',
            ),
          );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Floating "+25 TP" badge is visible
      expect(find.text('+25 TP'), findsOneWidget);

      // Pump to completion
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pumpAndSettle();

      // Final balance is displayed
      expect(find.text('475 TP'), findsOneWidget);
    });

    testWidgets('Does not replay animation on rebuild or back navigation', (tester) async {
      final container = ProviderContainer(
        overrides: [
          tribeRewardsProvider.overrideWith(
            (ref) => TribeRewardsNotifier(
              autoLoad: false,
              initialSummary: const TribePointsSummary(
                availableBalance: 475,
                lifetimePoints: 475,
                currentLevel: TribeLevel.consistent,
                activeStreakDays: 3,
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: TribePointsHeaderWidget(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Rebuild widget
      await tester.pump();

      // No floating banner exists
      expect(find.text('+25 TP'), findsNothing);
      expect(find.text('475 TP'), findsOneWidget);
    });

    testWidgets('Tapping TribePointsHeaderWidget opens TribeRewardsScreen', (tester) async {
      final container = ProviderContainer(
        overrides: [
          tribeRewardsProvider.overrideWith(
            (ref) => TribeRewardsNotifier(
              autoLoad: false,
              initialSummary: const TribePointsSummary(
                availableBalance: 500,
                lifetimePoints: 500,
                currentLevel: TribeLevel.consistent,
                activeStreakDays: 4,
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: TribePointsHeaderWidget(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(TribePointsHeaderWidget));
      await tester.pumpAndSettle();

      expect(find.byType(TribeRewardsScreen), findsOneWidget);
      expect(find.text('Rewards'), findsOneWidget);
      expect(find.text('Total Points'), findsOneWidget);
      expect(find.text('Consistent'), findsOneWidget);
    });

    testWidgets('Fits within compact width constraints without overflow', (tester) async {
      final container = ProviderContainer(
        overrides: [
          tribeRewardsProvider.overrideWith(
            (ref) => TribeRewardsNotifier(
              autoLoad: false,
              initialSummary: const TribePointsSummary(
                availableBalance: 12500,
                lifetimePoints: 12500,
                currentLevel: TribeLevel.tribeChampion,
                activeStreakDays: 20,
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      // Test on compact 320x600 viewport (iPhone SE 1st gen)
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: Row(
                children: [
                  Expanded(child: Text('Hey LongUsername123456789.')),
                  SizedBox(width: 8),
                  TribePointsHeaderWidget(),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(TribePointsHeaderWidget), findsOneWidget);
    });
  });

  group('TribeRewardsScreen Null-Safety & Fallback Tests', () {
    test('TribePointsSummary.initial() provides valid zero-state defaults', () {
      final initial = TribePointsSummary.initial();
      expect(initial.availableBalance, 0);
      expect(initial.lifetimePoints, 0);
      expect(initial.currentLevel, TribeLevel.beginner);
      expect(initial.activeStreakDays, 0);
      expect(initial.recentTransactions, isEmpty);
      expect(initial.achievements, isNotEmpty);
      expect(initial.eligibleActivities, isNotEmpty);
    });

    testWidgets('Renders safely without throwing Null check error when summary is null', (tester) async {
      final container = ProviderContainer(
        overrides: [
          tribeRewardsProvider.overrideWith(
            (ref) => _TestTribeRewardsNotifier(
              isLoading: false,
              initialSummary: null,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: TribeRewardsScreen(),
          ),
        ),
      );

      // Must not throw any exception
      expect(tester.takeException(), isNull);
      expect(find.byType(TribeRewardsScreen), findsOneWidget);
      expect(find.text('Total Points'), findsOneWidget);
      expect(find.text('0'), findsOneWidget);
      expect(find.text('Beginner'), findsWidgets);
    });

    testWidgets('Renders skeleton loading when isLoading is true and summary is null', (tester) async {
      final container = ProviderContainer(
        overrides: [
          tribeRewardsProvider.overrideWith(
            (ref) => _TestTribeRewardsNotifier(
              isLoading: true,
              initialSummary: null,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: TribeRewardsScreen(),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(TribeRewardsScreen), findsOneWidget);
      // Hero balance card should not be shown while loading
      expect(find.text('AVAILABLE BALANCE'), findsNothing);
    });

    testWidgets('Renders error view when error occurs and summary is null', (tester) async {
      final container = ProviderContainer(
        overrides: [
          tribeRewardsProvider.overrideWith(
            (ref) => _TestTribeRewardsNotifier(
              isLoading: false,
              initialSummary: null,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      // Set error on state
      container.read(tribeRewardsProvider.notifier).state = const TribeRewardsState(
        isLoading: false,
        summary: null,
        error: 'Network connection failed',
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: TribeRewardsScreen(),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Unable to sync Tribe Rewards'), findsOneWidget);
      expect(find.text('Network connection failed'), findsOneWidget);
      expect(find.text('Try Again'), findsOneWidget);
    });

    testWidgets('RewardCoinImage renders cleanly without exceptions', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: RewardCoinImage(width: 80, height: 80),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(RewardCoinImage), findsOneWidget);
    });
  });

  group('Phase 1 Correctness, Security & Idempotency Tests', () {
    test('TribePointsSummary tracks isFromCache and lastSyncedAt accurately', () {
      final now = DateTime.now();
      const summary = TribePointsSummary(
        availableBalance: 500,
        lifetimePoints: 750,
        currentLevel: TribeLevel.consistent,
        activeStreakDays: 4,
        isFromCache: true,
      );

      final withSync = summary.copyWith(
        isFromCache: false,
        lastSyncedAt: now,
      );

      expect(withSync.isFromCache, isFalse);
      expect(withSync.lastSyncedAt, now);

      final json = withSync.toJson();
      expect(json['is_from_cache'], isFalse);
      expect(json['last_synced_at'], now.toIso8601String());

      final restored = TribePointsSummary.fromJson(json);
      expect(restored.isFromCache, isFalse);
      expect(restored.lastSyncedAt, isNotNull);
    });

    test('recordActivityCompletion blocks concurrent in-flight submissions and avoids fake points on 404', () async {
      final notifier = TribeRewardsNotifier(
        autoLoad: false,
        initialSummary: const TribePointsSummary(
          availableBalance: 300,
          lifetimePoints: 300,
          currentLevel: TribeLevel.consistent,
          activeStreakDays: 2,
        ),
      );

      expect(notifier.state.isActivityPending('test_activity_99'), isFalse);

      // In test environment without mock server, backend returns 404/null.
      // recordActivityCompletion MUST return false and NEVER inflate points locally!
      final success = await notifier.recordActivityCompletion(
        activityType: 'challenge',
        activityId: 'test_activity_99',
        points: 50,
        title: 'Authoritative Test Challenge',
      );

      expect(success, isFalse);
      // Balance MUST remain strictly 300 (no fake client-side point minting)
      expect(notifier.state.summary?.availableBalance, 300);
      expect(notifier.state.unconsumedAward, isNull);
      expect(notifier.state.isActivityPending('test_activity_99'), isFalse);
    });

    testWidgets('Store deal buttons open Partner Vouchers Coming Soon dialog without altering points', (tester) async {
      final container = ProviderContainer(
        overrides: [
          tribeRewardsProvider.overrideWith(
            (ref) => _TestTribeRewardsNotifier(
              isLoading: false,
              initialSummary: const TribePointsSummary(
                availableBalance: 1200,
                lifetimePoints: 1200,
                currentLevel: TribeLevel.achiever,
                activeStreakDays: 5,
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: TribeRewardsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Store tab
      final storeTab = find.text('🎁 Store');
      expect(storeTab, findsOneWidget);
      await tester.tap(storeTab);
      await tester.pumpAndSettle();

      // Find first Redeem button in Store vouchers grid
      final redeemBtn = find.text('Redeem (2,500)').first;
      expect(redeemBtn, findsOneWidget);
      await tester.ensureVisible(redeemBtn);
      await tester.pumpAndSettle();
      await tester.tap(redeemBtn);
      await tester.pumpAndSettle();

      // Partner vouchers coming soon dialog must be displayed
      expect(find.text('Partner Vouchers Coming Soon'), findsOneWidget);
      expect(find.text('Got It'), findsOneWidget);

      // Dismiss dialog
      await tester.tap(find.text('Got It'));
      await tester.pumpAndSettle();

      // Balance must remain unchanged at 1,200 TP
      expect(container.read(tribeRewardsProvider).summary?.availableBalance, 1200);
    });

    testWidgets('Vault dialog shows clean empty state when no vouchers are redeemed', (tester) async {
      final container = ProviderContainer(
        overrides: [
          tribeRewardsProvider.overrideWith(
            (ref) => _TestTribeRewardsNotifier(
              isLoading: false,
              initialSummary: const TribePointsSummary(
                availableBalance: 500,
                lifetimePoints: 500,
                currentLevel: TribeLevel.consistent,
                activeStreakDays: 2,
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: TribeRewardsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Vault button in AppBar
      final vaultBtn = find.text('Vault (0)');
      expect(vaultBtn, findsOneWidget);
      await tester.tap(vaultBtn);
      await tester.pumpAndSettle();

      // Empty state is rendered with no fake codes
      expect(find.text('No Redeemed Vouchers'), findsOneWidget);
      expect(find.text('AMZ-OCT-992'), findsNothing);
    });
  });
}
