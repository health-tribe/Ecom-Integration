import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:test/test.dart';

class KvPort implements KeyValuePort {
  final Map<String, String> values = {};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

void main() {
  const account = 'commerce-user';
  late DateTime now;
  late KvPort kv;
  late FakeNotificationPort scheduler;
  late EngagementService service;

  CartWire makeCart({String hash = 'q1', List<Map<String, dynamic>>? lines}) =>
      CartWire.parse({
        'quote_hash': hash,
        'lines': lines ??
            [
              {'listing_id': 'sku-1', 'quantity': 2}
            ]
      });

  setUp(() async {
    now = DateTime.utc(2026, 12, 16, 4); // 09:30 IST
    kv = KvPort();
    scheduler = FakeNotificationPort();
    service = EngagementService(
        store: JsonStore(kv),
        notifications: scheduler,
        clock: () => now,
        config: const EngagementConfig(enabled: true));
    await service.activate(account);
  });

  test(
      'cart abandonment schedules at 2, 24 and 72 hours and restores after restart',
      () async {
    final observer = CartObserver(kv);
    final snap = await observer.observe(
        account: account,
        now: now,
        cart: makeCart(),
        userInteraction: true,
        checkoutLookupSucceeded: true,
        unresolvedSupport: false);
    await service
        .refresh(DomainSnapshots(commerce: Snapshot(account, now, snap)));

    final notices = scheduler.pending.values
        .where((n) => n.candidate.key.startsWith('cart_recovery:'))
        .toList()
      ..sort((a, b) => a.time.compareTo(b.time));
    expect(notices.length, 3);
    expect(notices[0].candidate.key.endsWith(':2'), isTrue);
    expect(notices[0].time, now.add(const Duration(hours: 2)));
    expect(notices[1].candidate.key.endsWith(':24'), isTrue);
    expect(notices[2].candidate.key.endsWith(':72'), isTrue);

    // Verify cart classification across 2h, 24h, 72h, 96h.
    expect(classifyCart(snap, now.add(const Duration(hours: 1))),
        CartState.active);
    expect(classifyCart(snap, now.add(const Duration(hours: 2))),
        CartState.abandoned);
    expect(classifyCart(snap, now.add(const Duration(hours: 24))),
        CartState.abandoned);
    expect(classifyCart(snap, now.add(const Duration(hours: 72))),
        CartState.abandoned);
    expect(classifyCart(snap, now.add(const Duration(hours: 96))),
        CartState.expired);

    // Simulate process restart 3 hours later: anchor is restored from KV.
    now = now.add(const Duration(hours: 3));
    final restarted = EngagementService(
        store: JsonStore(kv),
        notifications: scheduler,
        clock: () => now,
        config: const EngagementConfig(enabled: true));
    await restarted.activate(account);
    final restoredSnap = await CartObserver(kv).observe(
        account: account,
        now: now,
        cart: makeCart(),
        userInteraction: false,
        checkoutLookupSucceeded: true,
        unresolvedSupport: false);
    expect(restoredSnap.lastCartInteraction, DateTime.utc(2026, 12, 16, 4));
    await restarted.refresh(
        DomainSnapshots(commerce: Snapshot(account, now, restoredSnap)));
    expect(
        scheduler.pending.values
            .where((n) => n.candidate.key.startsWith('cart_recovery:'))
            .length,
        2); // 2h elapsed, 24h & 72h remain
  });

  test(
      'background refresh vs meaningful interaction, repricing, same-count replacement, quantity change, multiple revisions, empty cart',
      () async {
    final observer = CartObserver(kv);
    // Initial background refresh without interaction -> no anchor, no recovery.
    final bgOnly = await observer.observe(
        account: account,
        now: now,
        cart: makeCart(),
        userInteraction: false,
        checkoutLookupSucceeded: true,
        unresolvedSupport: false);
    expect(bgOnly.lastCartInteraction, isNull);
    await service
        .refresh(DomainSnapshots(commerce: Snapshot(account, now, bgOnly)));
    expect(scheduler.pending, isEmpty);

    // Meaningful user interaction sets anchor rev 2 (after bgOnly bumped 0 -> 1).
    final interactionTime = now.add(const Duration(minutes: 10));
    now = interactionTime;
    final r1 = await observer.observe(
        account: account,
        now: now,
        cart: makeCart(hash: 'q1'),
        userInteraction: true,
        checkoutLookupSucceeded: true,
        unresolvedSupport: false);
    expect(r1.cartRevision, '2');
    expect(r1.lastCartInteraction, interactionTime);

    // Repricing on background refresh preserves anchor and revision.
    now = now.add(const Duration(minutes: 20));
    final repriced = await observer.observe(
        account: account,
        now: now,
        cart: makeCart(hash: 'q2-repriced'),
        userInteraction: false,
        checkoutLookupSucceeded: true,
        unresolvedSupport: false);
    expect(repriced.cartRevision, '2');
    expect(repriced.lastCartInteraction, interactionTime);

    // Quantity change with user interaction bumps revision and resets anchor.
    now = now.add(const Duration(minutes: 15));
    final qtyUpdated = await observer.observe(
        account: account,
        now: now,
        cart: makeCart(lines: [
          {'listing_id': 'sku-1', 'quantity': 3}
        ]),
        userInteraction: true,
        checkoutLookupSucceeded: true,
        unresolvedSupport: false);
    expect(qtyUpdated.cartRevision, '3');
    expect(qtyUpdated.lastCartInteraction, now);
    await service
        .refresh(DomainSnapshots(commerce: Snapshot(account, now, qtyUpdated)));
    expect(
        scheduler.pending.values.every((n) => n.candidate.key.contains(':3:')),
        isTrue);

    // Multiple revisions: revision 4 replaces revision 3 notices cleanly.
    now = now.add(const Duration(minutes: 15));
    final r3 = await observer.observe(
        account: account,
        now: now,
        cart: makeCart(lines: [
          {'listing_id': 'sku-1', 'quantity': 3},
          {'listing_id': 'sku-2', 'quantity': 1}
        ]),
        userInteraction: true,
        checkoutLookupSucceeded: true,
        unresolvedSupport: false);
    expect(r3.cartRevision, '4');
    await service
        .refresh(DomainSnapshots(commerce: Snapshot(account, now, r3)));
    expect(
        scheduler.pending.values.every((n) => n.candidate.key.contains(':4:')),
        isTrue);

    // Background same-count product replacement invalidates anchor & cancels notices.
    now = now.add(const Duration(minutes: 15));
    final replacedBg = await observer.observe(
        account: account,
        now: now,
        cart: makeCart(lines: [
          {'listing_id': 'sku-99', 'quantity': 4}
        ]),
        userInteraction: false,
        checkoutLookupSucceeded: true,
        unresolvedSupport: false);
    expect(replacedBg.lastCartInteraction, isNull);
    await service
        .refresh(DomainSnapshots(commerce: Snapshot(account, now, replacedBg)));
    expect(scheduler.pending, isEmpty);

    // Re-add and empty cart cancels recovery.
    now = now.add(const Duration(minutes: 5));
    final activeAgain = await observer.observe(
        account: account,
        now: now,
        cart: makeCart(lines: [
          {'listing_id': 'sku-99', 'quantity': 1}
        ]),
        userInteraction: true,
        checkoutLookupSucceeded: true,
        unresolvedSupport: false);
    await service.refresh(
        DomainSnapshots(commerce: Snapshot(account, now, activeAgain)));
    expect(scheduler.pending.length, 3);

    now = now.add(const Duration(minutes: 5));
    final emptied = await observer.observe(
        account: account,
        now: now,
        cart: const CartWire(0, null, ''),
        userInteraction: true,
        checkoutLookupSucceeded: true,
        unresolvedSupport: false);
    expect(classifyCart(emptied, now), CartState.empty);
    await service
        .refresh(DomainSnapshots(commerce: Snapshot(account, now, emptied)));
    expect(scheduler.pending, isEmpty);
  });

  test(
      'checkout initiation, short expiry before reminder, and expired suppression',
      () async {
    final observer = CartObserver(kv);
    // Checkout expires in 4 minutes -> suppressed completely (no reminder after expiry).
    final tooShort = CheckoutWire.parse({
      'id': 'chk-short',
      'status': 'PENDING_PAYMENT',
      'payment_status': 'NOT_STARTED',
      'remaining_seconds': 240,
    }, now);
    final sShort = await observer.observe(
        account: account,
        now: now,
        cart: makeCart(),
        userInteraction: true,
        checkoutLookupSucceeded: true,
        checkout: tooShort,
        unresolvedSupport: false);
    await service
        .refresh(DomainSnapshots(commerce: Snapshot(account, now, sShort)));
    expect(scheduler.pending, isEmpty);

    // Checkout expires in 20 minutes -> single reminder before expiry (now + 15m).
    final shortValid = CheckoutWire.parse({
      'id': 'chk-20m',
      'status': 'PENDING_PAYMENT',
      'payment_status': 'NOT_STARTED',
      'remaining_seconds': 1200,
    }, now);
    final s20m = await observer.observe(
        account: account,
        now: now,
        cart: makeCart(),
        userInteraction: true,
        checkoutLookupSucceeded: true,
        checkout: shortValid,
        unresolvedSupport: false);
    await service
        .refresh(DomainSnapshots(commerce: Snapshot(account, now, s20m)));
    expect(scheduler.pending.length, 1);
    final reminder = scheduler.pending.values.single;
    expect(reminder.candidate.route, RouteTarget.checkout);
    expect(reminder.time.isBefore(shortValid.expiresAt!), isTrue);

    // Advance past checkout expiry -> expired notification cancelled/suppressed.
    now = now.add(const Duration(minutes: 25));
    await service.tick();
    expect(scheduler.pending, isEmpty);
  });

  test(
      'pending, failed, unknown payment, payment success without order, verified & duplicate order confirmation',
      () async {
    final observer = CartObserver(kv);
    // Pending payment.
    final pendingChk = CheckoutWire.parse({
      'id': 'chk-pend',
      'payment_order_id': 'pay-1',
      'status': 'PENDING_PAYMENT',
      'payment_status': 'PAYMENT_PROCESSING',
      'remaining_seconds': 900,
    }, now);
    final sPend = await observer.observe(
        account: account,
        now: now,
        cart: makeCart(),
        userInteraction: true,
        checkoutLookupSucceeded: true,
        checkout: pendingChk,
        unresolvedSupport: false);
    await service
        .refresh(DomainSnapshots(commerce: Snapshot(account, now, sPend)));
    expect(scheduler.pending.values.single.candidate.route,
        RouteTarget.paymentStatus);
    expect(
        scheduler.pending.values.single.candidate.messageId, 'payment_pending');

    // Failed payment.
    now = now.add(const Duration(minutes: 5));
    final sFail = await observer.observe(
        account: account,
        now: now,
        cart: makeCart(),
        userInteraction: false,
        checkoutLookupSucceeded: true,
        checkout: pendingChk,
        verifiedFailed: true,
        unresolvedSupport: false);
    await service
        .refresh(DomainSnapshots(commerce: Snapshot(account, now, sFail)));
    expect(
        scheduler.pending.values.single.candidate.messageId, 'payment_failed');

    // Open payment status notification before order confirmation.
    final key = scheduler.pending.values.single.candidate.key;
    await service.notificationOpened(account, key, RouteTarget.paymentStatus);

    // Unknown payment state suppresses cart/checkout recovery.
    now = now.add(const Duration(minutes: 5));
    await service.refresh(DomainSnapshots(
        commerce: Snapshot(
            account,
            now,
            CommerceSnapshot(
                cartId: 'local-cart',
                cartRevision: '1',
                itemCount: 1,
                lastCartInteraction: now,
                payment: PaymentState.unknown,
                orderConfirmed: false,
                unresolvedSupport: false))));
    expect(scheduler.pending, isEmpty);

    // Payment success without confirmed order ID stays unknown/unconfirmed.
    final noOrderWire =
        CheckoutWire.parse({'id': 'chk-no-order', 'status': 'CONFIRMED'}, now);
    expect(noOrderWire.payment, PaymentState.unknown);
    expect(noOrderWire.orderId, isNull);
    final unconfirmedSnap = CommerceSnapshot(
        cartId: 'local-cart',
        cartRevision: '1',
        itemCount: 1,
        lastCartInteraction: now,
        checkoutId: 'chk-no-order',
        payment: PaymentState.succeeded,
        orderConfirmed: false,
        unresolvedSupport: false);
    expect(classifyCart(unconfirmedSnap, now), CartState.unknown);
    await service.refresh(
        DomainSnapshots(commerce: Snapshot(account, now, unconfirmedSnap)));
    expect(scheduler.pending, isEmpty);

    // Verified order confirmation cancels recovery and attributes once.
    now = now.add(const Duration(minutes: 5));
    await service.record(EngagementEvent(
        id: 'order-evt-1',
        accountId: account,
        type: EventType.orderConfirmed,
        entityId: 'chk-pend',
        occurredAt: now));
    // Duplicate order confirmation with a different event id must not double-attribute.
    now = now.add(const Duration(minutes: 1));
    await service.record(EngagementEvent(
        id: 'order-evt-2-dup',
        accountId: account,
        type: EventType.orderConfirmed,
        entityId: 'chk-pend',
        occurredAt: now));
    final report = await service.analyticsReport();
    final conversions = report['conversions'] as Map<String, dynamic>;
    expect(conversions['confirmedOrdersAfterIntervention'], 1);
    expect(scheduler.pending, isEmpty);
  });

  test('unresolved support and configurable unknown support status handling',
      () async {
    // Unknown support suppresses by default.
    await service.refresh(DomainSnapshots(
        commerce: Snapshot(
            account,
            now,
            CommerceSnapshot(
                cartId: 'c1',
                cartRevision: 'r1',
                itemCount: 2,
                lastCartInteraction: now,
                payment: PaymentState.none,
                orderConfirmed: false,
                unresolvedSupport: null))));
    expect(scheduler.pending, isEmpty);

    // Configurable opt-in allows unknown support while still suppressing true.
    final permissive = EngagementService(
        store: MemoryStore(),
        notifications: FakeNotificationPort(),
        clock: () => now,
        config: const EngagementConfig(
            enabled: true, suppressCommerceOnUnknownSupport: false));
    final permScheduler = permissive.notifications as FakeNotificationPort;
    await permissive.activate(account);
    await permissive.refresh(DomainSnapshots(
        commerce: Snapshot(
            account,
            now,
            CommerceSnapshot(
                cartId: 'c1',
                cartRevision: 'r1',
                itemCount: 2,
                lastCartInteraction: now,
                payment: PaymentState.none,
                orderConfirmed: false,
                unresolvedSupport: null))));
    expect(permScheduler.pending.length, 3);

    // Known unresolved support ALWAYS suppresses even when unknown is allowed.
    now = now.add(const Duration(minutes: 5));
    await permissive.refresh(DomainSnapshots(
        commerce: Snapshot(
            account,
            now,
            CommerceSnapshot(
                cartId: 'c1',
                cartRevision: 'r2',
                itemCount: 2,
                lastCartInteraction: now,
                payment: PaymentState.none,
                orderConfirmed: false,
                unresolvedSupport: true))));
    expect(permScheduler.pending, isEmpty);
  });

  test(
      'stale and offline commerce snapshots plus account switching during payment recovery',
      () async {
    // Stale snapshot (> 24h old) schedules nothing.
    await service.refresh(DomainSnapshots(
        commerce: Snapshot(
            account,
            now.subtract(const Duration(hours: 25)),
            CommerceSnapshot(
                cartId: 'c1',
                cartRevision: 'r1',
                itemCount: 2,
                lastCartInteraction: now.subtract(const Duration(hours: 25)),
                payment: PaymentState.none,
                orderConfirmed: false,
                unresolvedSupport: false))));
    expect(scheduler.pending, isEmpty);

    // Offline checkout lookup failure produces unknown payment -> no recovery.
    final offlineSnap = await CartObserver(kv).observe(
        account: account,
        now: now,
        cart: makeCart(),
        userInteraction: true,
        checkoutLookupSucceeded: false,
        unresolvedSupport: false);
    expect(offlineSnap.payment, PaymentState.unknown);
    await service.refresh(
        DomainSnapshots(commerce: Snapshot(account, now, offlineSnap)));
    expect(scheduler.pending, isEmpty);

    // Pending payment on account A -> switch to account B cancels A's payment notice.
    await service.refresh(DomainSnapshots(
        commerce: Snapshot(
            account,
            now,
            CommerceSnapshot(
                cartId: 'c1',
                cartRevision: 'r1',
                itemCount: 1,
                lastCartInteraction: now,
                checkoutId: 'chk-a',
                checkoutStartedAt: now,
                paymentAttemptId: 'pay-a',
                payment: PaymentState.pending,
                orderConfirmed: false,
                unresolvedSupport: false))));
    expect(scheduler.pending.length, 1);

    await service.activate('other-account');
    expect(scheduler.pending, isEmpty);
  });
}
