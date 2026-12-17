import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_coordinator.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_hooks.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_kv_store.dart';
import 'package:health_tribe_app/core/services/engagement/host_support_suppression_adapter.dart';
import 'package:health_tribe_app/features/commerce/data/models/cart_quote.dart';
import 'package:health_tribe_app/features/commerce/data/models/commerce_models.dart';

class _SinkNotificationPort implements NotificationPort {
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
  Future<bool> permitted() async => true;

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

CartQuote _quoteWithCart() => CartQuote.fromJson({
      'id': 'cart-forme-1',
      'quote_hash': 'qh-forme-1',
      'member_label': 'Standard',
      'available_gc': 50,
      'gc_in_cart': 0,
      'base_points': 0,
      'bonus_points': 0,
      'payable_paise': 119900,
      'gross_savings_paise': 30000,
      'lines': [
        {
          'id': 'line-bcaa-1',
          'listing_id': 'DEMO_FORME_BCAA_CL_300G',
          'title': 'FORME Nutrition BCAA – Citrus Lime',
          'variant': 'Citrus Lime · 300 g (30 Servings)',
          'quantity': 1,
          'max_quantity': 10,
          'unit_mrp_paise': 149900,
          'unit_price_paise': 119900,
          'redeemable_gc': 50,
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
      'can_checkout': true,
    });

void main() {
  const accountA = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const accountB = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

  test(
    'Host EngagementCoordinator full event-to-decision journey: clear eligibility -> active support suppression -> resolution recovery -> safety suppression -> dedup & account switch',
    () async {
      final kv = MemoryEngagementKvStore();
      final notif = _SinkNotificationPort();
      var now = DateTime.utc(2026, 12, 16, 10, 0);
      final signalsByAccount = <String, List<SupportSignalSummary>>{
        accountA: const [],
        accountB: const [],
      };
      String? activeAcc = accountA;

      final suppressionAdapter = HostSupportSuppressionAdapter(
        signalFetcher: (acc) async => signalsByAccount[acc] ?? const [],
        currentAccountProvider: () => activeAcc,
        clock: () => now,
      );

      final coord = EngagementCoordinator.instance;
      expect(coord.isMasterEnabled, isFalse);

      await coord.configureForTestHarness(
        kvStore: kv,
        notifications: notif,
        clock: () => now,
        enabled: true,
        supportSuppressionAdapter: suppressionAdapter,
      );
      await coord.onAuthenticated(accountA);

      // 1. Eligible cart opportunity schedules promo nudge when support is clear
      await EngagementHooks.onCommerceObserved(
        quote: _quoteWithCart(),
        userInteraction: true,
        checkoutLookupSucceeded: true,
        eventType: EventType.cartUpdated,
      );
      now = now.add(const Duration(hours: 2, minutes: 5));
      await coord.tick();
      expect(
        notif.scheduled.keys.any(
          (k) => k.startsWith('$accountA::') && k.contains('cart_recovery'),
        ),
        isTrue,
      );

      // 2. Active support complaint suppresses promotional nudges immediately
      signalsByAccount[accountA] = [
        SupportSignalSummary(
          id: 'tkt-open-1',
          status: 'IN_PROGRESS',
          domain: 'COMMERCE',
          priority: 'P2',
          updatedAt: now,
        ),
      ];
      final openSnap = await coord.refreshSupportSuppression(
        expectedAccountId: accountA,
      );
      expect(openSnap?.status, SupportStatus.unresolvedComplaint);
      expect(
        notif.scheduled.keys.any(
          (k) => k.startsWith('$accountA::') && k.contains('cart_recovery'),
        ),
        isFalse,
      );

      // 3. Safety-critical ticket remains strictly suppressed
      signalsByAccount[accountA] = [
        SupportSignalSummary(
          id: 'tkt-safety-1',
          status: 'OPEN',
          domain: 'FOOD_SAFETY',
          priority: 'P0',
          updatedAt: now,
        ),
      ];
      final safetySnap = await coord.refreshSupportSuppression(
        expectedAccountId: accountA,
      );
      expect(safetySnap?.status, SupportStatus.unresolvedComplaint);
      expect(
        notif.scheduled.keys.any((k) => k.contains('cart_recovery')),
        isFalse,
      );

      // 4. Closing support tickets restores clean status without stale leaks
      signalsByAccount[accountA] = const [];
      final clearSnap = await coord.refreshSupportSuppression(
        expectedAccountId: accountA,
      );
      expect(clearSnap?.status, SupportStatus.clear);

      // 5. Event deduplication & account switching isolate state
      final d1 = await coord.recordDomainEvent(
        id: 'dedup-ev-1',
        type: EventType.mealLogged,
        occurredAt: now,
      );
      final d2 = await coord.recordDomainEvent(
        id: 'dedup-ev-1',
        type: EventType.mealLogged,
        occurredAt: now,
      );
      expect(d1, isTrue);
      expect(d2, isFalse);

      await coord.onLoggedOut(previousAccountId: accountA);
      activeAcc = accountB;
      await coord.onAuthenticated(accountB);
      final snapB = await coord.refreshSupportSuppression(
        expectedAccountId: accountB,
      );
      expect(snapB?.status, SupportStatus.clear);
      expect(
        notif.scheduled.keys.any((k) => k.startsWith('$accountA::')),
        isFalse,
      );

      // Restore master switch default off
      await coord.configureForTestHarness(
        kvStore: MemoryEngagementKvStore(),
        notifications: _SinkNotificationPort(),
        clock: () => now,
        enabled: false,
      );
      expect(coord.isMasterEnabled, isFalse);
    },
  );
}
