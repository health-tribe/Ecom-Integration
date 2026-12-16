import 'dart:convert';
import 'dart:io';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:test/test.dart';

class _ActionSpy implements ActionPort {
  final List<(String, RouteTarget, String?)> calls = [];
  @override
  Future<bool> open(String accountId, RouteTarget target,
      {String? entityId}) async {
    calls.add((accountId, target, entityId));
    return true;
  }
}

void main() {
  final baseNow = DateTime.utc(2026, 12, 16, 4); // 09:30 IST

  test(
      'proposed host config enables neutral cart recovery when support unavailable while suppressing complaints, lookup failures, and unsafe payments',
      () async {
    final jsonMap =
        jsonDecode(File('config/engagement_rules.json').readAsStringSync())
            as Map<String, dynamic>;
    final parsed = EngagementConfig.fromJson(jsonMap);
    expect(parsed.enabled, isFalse);
    expect(parsed.allowNeutralCartRecoveryWhenSupportUnavailable, isTrue);

    final hostCfg = EngagementConfig.fromJson({...jsonMap, 'enabled': true});
    var now = baseNow;
    final scheduler = FakeNotificationPort();
    final svc = EngagementService(
        store: MemoryStore(),
        notifications: scheduler,
        clock: () => now,
        config: hostCfg);
    await svc.activate('host-acct');

    CommerceSnapshot cart(SupportStatus support,
            {PaymentState payment = PaymentState.none,
            bool orderConfirmed = false}) =>
        CommerceSnapshot(
            cartId: 'c-host',
            cartRevision: 'r1',
            itemCount: 2,
            lastCartInteraction: now,
            payment: payment,
            orderConfirmed: orderConfirmed,
            supportStatus: support);

    // Support capability unavailable -> neutral cart recovery permitted.
    await svc.refresh(DomainSnapshots(
        commerce: Snapshot('host-acct', now, cart(SupportStatus.unavailable))));
    expect(scheduler.pending.length, 3);

    // Confirmed unresolved complaint -> suppressed.
    now = now.add(const Duration(minutes: 1));
    await svc.refresh(DomainSnapshots(
        commerce: Snapshot(
            'host-acct', now, cart(SupportStatus.unresolvedComplaint))));
    expect(scheduler.pending, isEmpty);

    // Support lookup failed -> suppressed.
    now = now.add(const Duration(minutes: 1));
    await svc.refresh(DomainSnapshots(
        commerce:
            Snapshot('host-acct', now, cart(SupportStatus.lookupFailed))));
    expect(scheduler.pending, isEmpty);

    // Unsafe payment states -> suppressed even when support unavailable.
    for (final unsafePayment in const [
      PaymentState.unknown,
      PaymentState.pending,
      PaymentState.failed,
      PaymentState.succeeded,
    ]) {
      now = now.add(const Duration(minutes: 1));
      await svc.refresh(DomainSnapshots(
          commerce: Snapshot('host-acct', now,
              cart(SupportStatus.unavailable, payment: unsafePayment))));
      expect(scheduler.pending, isEmpty);
    }
  });

  test(
      'mandatory commerce revalidation in dispatchNotification fails closed on missing, failed, stale, mismatched, or unsafe states without cached fallback',
      () async {
    var now = baseNow;
    final scheduler = FakeNotificationPort();
    final actions = _ActionSpy();
    final svc = EngagementService(
        store: MemoryStore(),
        notifications: scheduler,
        clock: () => now,
        config: const EngagementConfig(
            enabled: true,
            allowNeutralCartRecoveryWhenSupportUnavailable: true));
    await svc.activate('acct-1');

    CommerceSnapshot validCart(
            {String id = 'cart-1', PaymentState payment = PaymentState.none}) =>
        CommerceSnapshot(
            cartId: id,
            cartRevision: 'r1',
            itemCount: 2,
            lastCartInteraction: now,
            payment: payment,
            orderConfirmed: false,
            supportStatus: SupportStatus.unavailable);

    await svc.refresh(
        DomainSnapshots(commerce: Snapshot('acct-1', now, validCart())));
    final cartKey = scheduler.pending.values
        .firstWhere((n) => n.candidate.route == RouteTarget.cart)
        .candidate
        .key;

    // 1. Missing revalidate callback fails closed (no cached fallback!).
    expect(
        await svc.dispatchNotification(
            'acct-1', cartKey, RouteTarget.cart, actions),
        isFalse);
    expect(actions.calls, isEmpty);

    // 2. Revalidation throwing error fails closed (no cached fallback!).
    expect(
        await svc.dispatchNotification(
            'acct-1', cartKey, RouteTarget.cart, actions,
            revalidate: () async => throw StateError('Network timeout')),
        isFalse);
    expect(actions.calls, isEmpty);

    // 3. Revalidation returning null or missing commerce snapshot fails closed.
    expect(
        await svc.dispatchNotification(
            'acct-1', cartKey, RouteTarget.cart, actions,
            revalidate: () async => null),
        isFalse);
    expect(
        await svc.dispatchNotification(
            'acct-1', cartKey, RouteTarget.cart, actions,
            revalidate: () async => const DomainSnapshots()),
        isFalse);
    expect(actions.calls, isEmpty);

    // 4. Stale revalidation snapshot fails closed.
    expect(
        await svc.dispatchNotification(
            'acct-1', cartKey, RouteTarget.cart, actions,
            revalidate: () async => DomainSnapshots(
                commerce: Snapshot('acct-1',
                    now.subtract(const Duration(hours: 25)), validCart()))),
        isFalse);

    // 5. Account mismatch in revalidated snapshot fails closed.
    expect(
        await svc.dispatchNotification(
            'acct-1', cartKey, RouteTarget.cart, actions,
            revalidate: () async => DomainSnapshots(
                commerce: Snapshot('acct-other', now, validCart()))),
        isFalse);

    // 6. Entity mismatch in revalidated snapshot fails closed.
    expect(
        await svc.dispatchNotification(
            'acct-1', cartKey, RouteTarget.cart, actions,
            revalidate: () async => DomainSnapshots(
                commerce:
                    Snapshot('acct-1', now, validCart(id: 'other-cart')))),
        isFalse);

    // 7. Unsafe payment state in revalidated snapshot fails closed.
    expect(
        await svc.dispatchNotification(
            'acct-1', cartKey, RouteTarget.cart, actions,
            revalidate: () async => DomainSnapshots(
                commerce: Snapshot(
                    'acct-1', now, validCart(payment: PaymentState.pending)))),
        isFalse);
    expect(actions.calls, isEmpty);

    // 8. Valid fresh revalidation passes and opens destination!
    now = now.add(const Duration(minutes: 5));
    await svc.refresh(
        DomainSnapshots(commerce: Snapshot('acct-1', now, validCart())));
    final validCartKey = scheduler.pending.values
        .firstWhere((n) => n.candidate.route == RouteTarget.cart)
        .candidate
        .key;
    expect(
        await svc.dispatchNotification(
            'acct-1', validCartKey, RouteTarget.cart, actions,
            revalidate: () async => DomainSnapshots(
                commerce: Snapshot('acct-1', now, validCart()))),
        isTrue);
    expect(actions.calls, [('acct-1', RouteTarget.cart, 'cart-1')]);
  });

  test(
      'mandatory reward revalidation in dispatchNotification fails closed on missing, failed, stale, mismatched, or ineligible reward state',
      () async {
    var now = baseNow;
    final scheduler = FakeNotificationPort();
    final actions = _ActionSpy();
    final svc = EngagementService(
        store: MemoryStore(),
        notifications: scheduler,
        clock: () => now,
        config: const EngagementConfig(enabled: true));
    await svc.activate('rew-acct');

    await svc.refresh(DomainSnapshots(
        wallet: Snapshot('rew-acct', now,
            const WalletSnapshot(redeemable: true, eligibilityId: 'elig-1'))));
    final rewKey = scheduler.pending.values.single.candidate.key;

    // Missing revalidate -> fails closed.
    expect(
        await svc.dispatchNotification(
            'rew-acct', rewKey, RouteTarget.rewards, actions),
        isFalse);

    // Failed revalidate -> fails closed without cached fallback.
    expect(
        await svc.dispatchNotification(
            'rew-acct', rewKey, RouteTarget.rewards, actions,
            revalidate: () async => throw Exception('Wallet endpoint down')),
        isFalse);

    // Missing wallet in revalidated snapshot -> fails closed.
    expect(
        await svc.dispatchNotification(
            'rew-acct', rewKey, RouteTarget.rewards, actions,
            revalidate: () async => const DomainSnapshots()),
        isFalse);

    // Stale wallet snapshot -> fails closed.
    expect(
        await svc.dispatchNotification(
            'rew-acct', rewKey, RouteTarget.rewards, actions,
            revalidate: () async => DomainSnapshots(
                wallet: Snapshot(
                    'rew-acct',
                    now.subtract(const Duration(hours: 25)),
                    const WalletSnapshot(
                        redeemable: true, eligibilityId: 'elig-1')))),
        isFalse);

    // Account mismatch -> fails closed.
    expect(
        await svc.dispatchNotification(
            'rew-acct', rewKey, RouteTarget.rewards, actions,
            revalidate: () async => DomainSnapshots(
                wallet: Snapshot(
                    'other-acct',
                    now,
                    const WalletSnapshot(
                        redeemable: true, eligibilityId: 'elig-1')))),
        isFalse);

    // Entity mismatch -> fails closed.
    expect(
        await svc.dispatchNotification(
            'rew-acct', rewKey, RouteTarget.rewards, actions,
            revalidate: () async => DomainSnapshots(
                wallet: Snapshot(
                    'rew-acct',
                    now,
                    const WalletSnapshot(
                        redeemable: true, eligibilityId: 'elig-other')))),
        isFalse);

    // Ineligible reward -> fails closed.
    expect(
        await svc.dispatchNotification(
            'rew-acct', rewKey, RouteTarget.rewards, actions,
            revalidate: () async => DomainSnapshots(
                wallet: Snapshot(
                    'rew-acct',
                    now,
                    const WalletSnapshot(
                        redeemable: false, eligibilityId: 'elig-1')))),
        isFalse);
    expect(actions.calls, isEmpty);

    // Re-seed valid fresh reward and confirm valid revalidation succeeds.
    now = now.add(const Duration(minutes: 5));
    await svc.refresh(DomainSnapshots(
        wallet: Snapshot('rew-acct', now,
            const WalletSnapshot(redeemable: true, eligibilityId: 'elig-2'))));
    final rewKey2 = scheduler.pending.values.single.candidate.key;
    expect(
        await svc.dispatchNotification(
            'rew-acct', rewKey2, RouteTarget.rewards, actions,
            revalidate: () async => DomainSnapshots(
                wallet: Snapshot(
                    'rew-acct',
                    now,
                    const WalletSnapshot(
                        redeemable: true, eligibilityId: 'elig-2')))),
        isTrue);
    expect(actions.calls, [('rew-acct', RouteTarget.rewards, 'elig-2')]);
  });
}
