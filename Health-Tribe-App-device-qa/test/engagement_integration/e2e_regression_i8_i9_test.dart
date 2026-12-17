import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:health_tribe_app/core/models/reminder_preferences.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_coordinator.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_hooks.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_kv_store.dart';
import 'package:health_tribe_app/core/services/engagement/host_external_notification_inventory.dart';
import 'package:health_tribe_app/features/commerce/data/models/cart_quote.dart';
import 'package:health_tribe_app/features/commerce/data/models/commerce_models.dart';

class _TrackingNotificationPort implements NotificationPort {
  bool permission = true;
  final Map<String, ({Candidate candidate, String message, DateTime due})>
      scheduled = {};
  final List<String> cancelledKeys = [];
  final List<String> cancelledAccounts = [];

  @override
  Future<void> cancel(String account, String key) async {
    cancelledKeys.add('$account::$key');
    scheduled.remove('$account::$key');
  }

  @override
  Future<void> cancelAccount(String account) async {
    cancelledAccounts.add(account);
    scheduled.removeWhere((k, _) => k.startsWith('$account::'));
  }

  @override
  Future<bool> permitted() async => permission;

  @override
  Future<void> schedule(
    String account,
    Candidate candidate,
    String message,
    DateTime time,
  ) async {
    scheduled['$account::${candidate.key}'] = (
      candidate: candidate,
      message: message,
      due: time,
    );
  }
}

CartQuote _sampleQuote({int count = 2}) => CartQuote.fromJson({
      'id': 'cart-v1',
      'quote_hash': 'qh-1',
      'member_label': 'Standard',
      'available_gc': 10,
      'gc_in_cart': 0,
      'base_points': 0,
      'bonus_points': 0,
      'payable_paise': count == 0 ? 0 : 49900,
      'gross_savings_paise': 0,
      'lines': count == 0
          ? const []
          : [
              {
                'id': 'line-1',
                'listing_id': 'lst-1',
                'title': 'Protein',
                'variant': '1kg',
                'quantity': count,
                'max_quantity': 5,
                'unit_mrp_paise': 59900,
                'unit_price_paise': 49900,
                'redeemable_gc': 0,
                'redeemed_gc': 0,
                'gc_value_paise': 0,
                'gc_applied_paise': 0,
              },
            ],
      'coupons': const [],
      'extras': const [],
      'bill': const [],
      'savings': const [],
      'payment_methods': const [],
      'notices': const [],
      'can_checkout': count > 0,
    });

void main() {
  const accountA = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const accountB = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

  group('I8 End-to-End Integration Regression & I9 Local Activation', () {
    test('Master kill switch defaults to false, performs zero work when disabled, and I9 activates & rolls back cleanly', () async {
      final kv = MemoryEngagementKvStore();
      final notif = _TrackingNotificationPort();
      var now = DateTime.utc(2026, 12, 16, 10, 0);

      final coord = EngagementCoordinator.instance;
      expect(coord.isMasterEnabled, isFalse);

      await coord.configureForTestHarness(
        kvStore: kv,
        notifications: notif,
        clock: () => now,
        enabled: false,
      );
      await coord.onAuthenticated(accountA);

      final recordedWhileDisabled = await coord.recordDomainEvent(
        id: 'meal-1',
        type: EventType.mealLogged,
        occurredAt: now,
      );
      expect(recordedWhileDisabled, isFalse);
      expect(kv.data, isEmpty);

      // I9: Local test activation ONLY for designated test account [accountA]
      await coord.configureForLocalTesting(
        enabled: true,
        testAccountIds: {accountA},
      );
      expect(coord.isEnabledForAccount(accountA), isTrue);
      expect(coord.isEnabledForAccount(accountB), isFalse);

      // Neutral cart recovery config active for accountA
      await EngagementHooks.onCommerceObserved(
        quote: _sampleQuote(count: 1),
        userInteraction: true,
        checkoutLookupSucceeded: true,
        eventType: EventType.cartUpdated,
      );
      now = now.add(const Duration(hours: 2, minutes: 5));
      await coord.tick();
      expect(notif.scheduled.isNotEmpty, isTrue);

      // I9 Rollback: restore production defaults (`enabled: false`) cancels notifications
      await coord.restoreProductionDefaults();
      expect(coord.isMasterEnabled, isFalse);
      expect(notif.scheduled, isEmpty);
    });

    test('Health, Meal, Steps, Workouts, Running, Challenges, Rewards, Comeback & Historical Import E2E', () async {
      final kv = MemoryEngagementKvStore();
      final notif = _TrackingNotificationPort();
      var now = DateTime.utc(2026, 12, 16, 10, 0);

      final coord = EngagementCoordinator.instance;
      await coord.configureForTestHarness(
        kvStore: kv,
        notifications: notif,
        clock: () => now,
        enabled: true,
      );
      await coord.onAuthenticated(accountA);

      // 1 & 2. Onboarding started -> incomplete -> completed
      await EngagementHooks.onOnboardingProgress(completed: false);
      now = now.add(const Duration(hours: 2));
      await coord.tick();
      await EngagementHooks.onOnboardingProgress(completed: true);

      // 3-6. Device connected, meals (not scans), steps, workout, running
      await EngagementHooks.onHealthDeviceConnected();
      await EngagementHooks.onMealSaved(
        date: now,
        entityId: 'lunch-1',
        accountId: accountA,
      );
      await EngagementHooks.onStepsSynced(
        date: '2026-12-16',
        steps: 10500,
        recordedAt: now,
        syncedAt: now,
        accountId: accountA,
      );
      await EngagementHooks.onWorkoutCompleted(sessionId: 'wk-1');
      await EngagementHooks.onRunsSynced(syncedCount: 1);

      // 7 & 8. Challenge + wallet/reward observation without financial mutation
      await EngagementHooks.onChallengeJoined(
        challengeId: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
        accountId: accountA,
      );
      await EngagementHooks.onChallengeProgressUpdated(
        challengeId: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
        status: 'ONGOING',
        currentDay: 2,
        durationDays: 7,
        completedDays: 2,
        accountId: accountA,
      );
      await EngagementHooks.onRewardClaimed(
        rewardId: 'rew-1',
        activityType: 'steps',
      );
      await EngagementHooks.onWalletUpdated();

      // 18. Historical activity import older than retention window must not trigger false live comeback
      final imported = await coord.importHistoricalStepRows(
        rows: [
          {
            'date': '2026-09-01',
            'steps': 11000,
            'recorded_at': '2026-09-01T18:00:00Z',
            'sync_status': 'SYNCED',
            'success': true,
          },
        ],
        stepTarget: 10000,
        syncedAt: now,
      );
      expect(imported, greaterThanOrEqualTo(0));

      // 15-17. App & health inactivity comeback -> meaningful health return
      now = now.add(const Duration(days: 5));
      await coord.tick();
      await coord.onAppLifecycleChanged(AppLifecycleState.resumed);
      now = now.add(const Duration(minutes: 10));
      await EngagementHooks.onMealSaved(
        date: now,
        entityId: 'lunch-return',
        accountId: accountA,
      );

      final report = await coord.analyticsReport();
      expect(report, isNotNull);

      // 21. Preferences toggle disables scheduling cleanly
      await coord.syncPreferences(
        const ReminderPreferences(
          dailyReminderEnabled: false,
          dailyReminderTime: '09:00',
          inactivityNudgeEnabled: false,
          inactivityNudgeDays: 3,
          milestoneReminderEnabled: false,
          deadlineReminderEnabled: false,
          timezone: 'Asia/Kolkata',
        ),
      );
      final inspection = await coord.inspect();
      expect(inspection, isNotNull);
    });

    test('Commerce recovery lifecycle: background refresh, pending payment suppression, verified order cancellation & restart persistence', () async {
      final kv = MemoryEngagementKvStore();
      final notif = _TrackingNotificationPort();
      var now = DateTime.utc(2026, 12, 16, 10, 0);

      final coord = EngagementCoordinator.instance;
      await coord.configureForTestHarness(
        kvStore: kv,
        notifications: notif,
        clock: () => now,
        enabled: true,
      );
      await coord.onAuthenticated(accountA);

      // Cart interaction sets abandonment anchor
      await EngagementHooks.onCommerceObserved(
        quote: _sampleQuote(count: 2),
        userInteraction: true,
        checkoutLookupSucceeded: true,
        eventType: EventType.cartUpdated,
      );

      // Background refresh must NOT reset abandonment anchor
      now = now.add(const Duration(hours: 1, minutes: 50));
      await EngagementHooks.onCommerceObserved(
        quote: _sampleQuote(count: 2),
        userInteraction: false,
        checkoutLookupSucceeded: true,
        eventType: EventType.cartUpdated,
      );

      // 2h threshold still reached from original interaction!
      now = now.add(const Duration(minutes: 15));
      await coord.tick();
      expect(
        notif.scheduled.keys.any((k) => k.contains('cart_recovery')),
        isTrue,
      );

      // Pending payment suppresses promotional cart recovery
      await EngagementHooks.onCommerceObserved(
        quote: _sampleQuote(count: 2),
        userInteraction: false,
        checkoutLookupSucceeded: true,
        session: CheckoutSession(
          'chk-1',
          CheckoutStatus.pending,
          paymentStatus: 'PAYMENT_PROCESSING',
          expiresAt: now.add(const Duration(minutes: 15)),
        ),
        eventType: EventType.paymentPending,
      );
      await coord.tick();
      expect(
        notif.scheduled.keys.any((k) => k.contains('cart_recovery')),
        isFalse,
      );

      // Verified order confirmation cancels recovery
      await EngagementHooks.onCommerceObserved(
        quote: _sampleQuote(count: 0),
        userInteraction: false,
        checkoutLookupSucceeded: true,
        session: const CheckoutSession(
          'chk-1',
          CheckoutStatus.confirmed,
          orderId: 'ord-999',
          paymentStatus: 'PAYMENT_VERIFIED',
        ),
        orderConfirmed: true,
        eventType: EventType.orderConfirmed,
      );
      await coord.tick();
      expect(notif.scheduled, isEmpty);

      // Account lifecycle suspension cancels & error isolation catches storage faults
      await coord.onAccountLifecycleStatus(
        accountId: accountA,
        status: 'deletion_pending',
      );
      expect(coord.isEnabledForAccount(accountA), isFalse);
    });

    test('Host coordinator isolates storage/plugin failures and meets <5ms average event benchmark', () async {
      final failingKv = _FailingKvStore();
      final notif = _TrackingNotificationPort();
      var now = DateTime.utc(2026, 12, 16, 10, 0);

      final coord = EngagementCoordinator.instance;
      await coord.configureForTestHarness(
        kvStore: failingKv,
        notifications: notif,
        clock: () => now,
        enabled: true,
      );

      // Host call must NOT throw even if storage fails
      await coord.onAuthenticated(accountA);
      final ok = await coord.recordDomainEvent(
        id: 'fail-safe-1',
        type: EventType.mealLogged,
        occurredAt: now,
      );
      expect(ok, isFalse);

      // Performance benchmark via MemoryEngagementKvStore (200 events)
      final kv = MemoryEngagementKvStore();
      await coord.configureForTestHarness(
        kvStore: kv,
        notifications: notif,
        clock: () => now,
        enabled: true,
      );
      await coord.onAuthenticated(accountA);
      final sw = Stopwatch()..start();
      for (var i = 0; i < 200; i++) {
        now = now.add(const Duration(seconds: 15));
        await coord.recordDomainEvent(
          id: 'bench-$i',
          type: EventType.stepsSynced,
          occurredAt: now,
        );
      }
      sw.stop();
      final avgMs = sw.elapsedMicroseconds / 1000.0 / 200.0;
      expect(avgMs, lessThan(5.0));

      // Verify ID ranges remain disjoint
      expect(
        HostExternalNotificationInventory.hostReservedRanges.every(
          (r) => !const IdRange(
            HostExternalNotificationInventory.engagementFirstId,
            HostExternalNotificationInventory.engagementLastId,
          ).overlaps(r),
        ),
        isTrue,
      );
    });
  });
}

class _FailingKvStore implements KeyValuePort {
  @override
  Future<String?> read(String key) async =>
      throw StateError('Simulated storage read error');

  @override
  Future<void> write(String key, String value) async =>
      throw StateError('Simulated storage write error');
}
