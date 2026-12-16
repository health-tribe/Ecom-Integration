import 'dart:convert';
import 'dart:io';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:test/test.dart';

class MemoryKv implements KeyValuePort {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

class Driver implements LocalNotificationDriver {
  final pending = <int, String>{};
  @override
  Future<bool> permitted() async => true;
  @override
  Future<Set<int>> pendingIds() async => pending.keys.toSet();
  @override
  Future<void> cancel(int id) async {
    pending.remove(id);
  }

  @override
  Future<void> upsert(int id, String channel, String title, String body,
      DateTime utc, String payload) async {
    pending[id] = payload;
  }
}

Map<String, dynamic> fixture(String path) =>
    jsonDecode(File('fixtures/$path').readAsStringSync())
        as Map<String, dynamic>;

class Transport implements ReadTransport {
  final paths = <String>[];
  @override
  Future<Object?> get(String accountId, String path,
      {Map<String, String> query = const {}}) async {
    paths.add(path);
    return null;
  }
}

void main() {
  final now = DateTime.utc(2026, 12, 16, 7);
  const account = 'fixture-a';
  CartWire cart({int qty = 1, String hash = 'a', String listing = 'l'}) =>
      CartWire.parse({
        'quote_hash': hash,
        'lines': [
          {'listing_id': listing, 'quantity': qty}
        ]
      });
  test('actual cart line quantities and quote hash', () {
    final row = fixture('commerce/cart_quote.synthetic.json')['quote']
        as Map<String, dynamic>;
    final c = CartWire.parse(row);
    expect(c.count, 1);
    expect(c.quoteHash, 'qh_synthetic_abc');
  });
  test('missing lines are unknown not empty', () {
    expect(() => CartWire.parse({}), throwsFormatException);
  });
  test('cart observation without interaction does not invent abandonment',
      () async {
    final o = CartObserver(MemoryKv());
    final s = await o.observe(
        account: account,
        now: now,
        cart: cart(),
        userInteraction: false,
        checkoutLookupSucceeded: true);
    expect(s.lastCartInteraction, isNull);
  });
  test('quote repricing does not reset interaction across restart', () async {
    final kv = MemoryKv();
    await CartObserver(kv).observe(
        account: account,
        now: now,
        cart: cart(),
        userInteraction: true,
        checkoutLookupSucceeded: true);
    final s = await CartObserver(kv).observe(
        account: account,
        now: now.add(const Duration(hours: 1)),
        cart: cart(hash: 'b'),
        userInteraction: false,
        checkoutLookupSucceeded: true);
    expect(s.lastCartInteraction, now);
    expect(s.cartRevision, '1');
  });
  test('remote same-count replacement invalidates local anchor', () async {
    final o = CartObserver(MemoryKv());
    await o.observe(
        account: account,
        now: now,
        cart: cart(),
        userInteraction: true,
        checkoutLookupSucceeded: true);
    final s = await o.observe(
        account: account,
        now: now.add(const Duration(hours: 1)),
        cart: cart(listing: 'other'),
        userInteraction: false,
        checkoutLookupSucceeded: true);
    expect(s.lastCartInteraction, isNull);
  });
  test('checkout lookup failure is unknown', () async {
    final s = await CartObserver(MemoryKv()).observe(
        account: account,
        now: now,
        cart: cart(),
        userInteraction: true,
        checkoutLookupSucceeded: false);
    expect(s.payment, PaymentState.unknown);
  });
  test('payment processing remains pending', () {
    final c = CheckoutWire.parse({
      'id': 'c',
      'status': 'PENDING_PAYMENT',
      'payment_status': 'PAYMENT_PROCESSING',
      'remaining_seconds': 900
    }, now);
    expect(c.payment, PaymentState.pending);
    expect(c.active, isTrue);
  });
  test('confirmed checkout requires order identity', () {
    final c = CheckoutWire.parse({'id': 'c', 'status': 'CONFIRMED'}, now);
    expect(c.payment, PaymentState.unknown);
  });
  test('known order confirmation cancels cart anchor', () async {
    final s = await CartObserver(MemoryKv()).observe(
        account: account,
        now: now,
        cart: cart(),
        userInteraction: true,
        checkoutLookupSucceeded: true,
        orderConfirmed: true);
    expect(s.payment, PaymentState.succeeded);
    expect(s.lastCartInteraction, isNull);
  });
  test('wallet balances do not imply claimability', () {
    expect(
        walletFromWire({'silver_balance': 1000, 'gold_balance': 1}).redeemable,
        isNull);
  });
  test('UCGE missing deadline and repair remain unknown', () {
    final c = challengeFromWire({
      'challenge_id': 'c',
      'status': 'ONGOING',
      'enrollment_status': 'ACTIVE',
      'completed_days': 2
    });
    expect(c.completed, isFalse);
    expect(c.deadline, isNull);
    expect(c.repairEligible, isNull);
  });
  test('step sync only emits a confirmed goal event', () {
    final row =
        fixture('health/step_sync_request_response.synthetic.json')['response']
            as Map<String, dynamic>;
    final a = ActivityEvents();
    expect(
        a.stepGoal(account: account, row: row, observedAt: now, target: 10000),
        isNull);
    expect(
        a
            .stepGoal(account: account, row: row, observedAt: now, target: 8000)
            ?.activityDay,
        '2026-12-16');
  });
  test('unacknowledged run is not meaningful', () {
    expect(
        ActivityEvents().confirmed(
            account: account,
            type: EventType.runCompleted,
            entityId: 'run',
            occurredAt: now,
            observedAt: now,
            acknowledged: false),
        isNull);
  });
  test(
      'notification IDs stable across adapter recreation and accounts isolated',
      () async {
    final d = Driver();
    final kv = MemoryKv();
    final c = Candidate(
        key: 'cart:1',
        messageId: 'cart_first',
        domain: Domain.commerce,
        priority: 70,
        due: now,
        expires: now.add(const Duration(hours: 1)),
        route: RouteTarget.cart);
    await HealthTribeNotificationBridge(d, kv)
        .schedule(account, c, 'Review cart', now);
    final first = d.pending.keys.single;
    await HealthTribeNotificationBridge(d, kv)
        .schedule(account, c, 'Review cart', now);
    expect(d.pending.keys.single, first);
    final b = HealthTribeNotificationBridge(d, kv);
    await b.schedule('b', c, 'Review cart', now);
    expect(d.pending.length, 2);
    await b.cancelAccount(account);
    expect(d.pending.length, 1);
  });
  test('read API uses actual paths and encodes entity identifiers', () async {
    final t = Transport();
    final api = HealthTribeReadApi(t);
    await api.cart(account);
    await api.activeCheckout(account);
    await api.progress(account, 'a/b');
    expect(t.paths, [
      '/api/commerce/cart',
      '/api/commerce/checkouts/active',
      '/api/challenges-v2/official/a%2Fb/progress'
    ]);
  });
  test('config fixture retains all comeback thresholds and feature default off',
      () {
    final c = EngagementConfig.fromJson(
        jsonDecode(File('config/engagement_rules.json').readAsStringSync())
            as Map<String, dynamic>);
    expect(c.enabled, isFalse);
    expect(c.comebackDays, [2, 4, 7, 14, 30]);
  });
  test('day 30 comeback can be scheduled on initial open', () async {
    final n = FakeNotificationPort();
    final s = EngagementService(
        store: MemoryStore(),
        notifications: n,
        clock: () => now,
        config: const EngagementConfig(enabled: true));
    await s.activate(account);
    await s.record(EngagementEvent(
        id: 'open',
        accountId: account,
        type: EventType.appOpened,
        occurredAt: now));
    expect(
        n.pending.values.any((v) =>
            v.candidate.key.startsWith('app_comeback:') &&
            v.candidate.key.endsWith(':30')),
        isTrue);
  });
  test('short-lived checkout reminder occurs before expiration', () async {
    final n = FakeNotificationPort();
    final s = EngagementService(
        store: MemoryStore(),
        notifications: n,
        clock: () => now,
        config: const EngagementConfig(enabled: true));
    await s.activate(account);
    final expires = now.add(const Duration(minutes: 15));
    await s.refresh(DomainSnapshots(
        commerce: Snapshot(
            account,
            now,
            CommerceSnapshot(
                checkoutId: 'c',
                checkoutStartedAt: now,
                checkoutExpiresAt: expires,
                payment: PaymentState.none,
                orderConfirmed: false,
                unresolvedSupport: false))));
    expect(n.pending.values.single.time.isBefore(expires), isTrue);
  });
  test('daily mission uses verified onboarding and meal status', () async {
    final s = EngagementService(
        store: MemoryStore(),
        notifications: FakeNotificationPort(),
        clock: () => now,
        config: const EngagementConfig(enabled: true));
    await s.activate(account);
    await s.refresh(DomainSnapshots(
        health: Snapshot(account, now,
            const HealthSnapshot(onboardingComplete: true, mealDue: true))));
    expect(((await s.inspect())['dailyMission'] as Map)['route'], 'nutrition');
  });
  test('post-open attribution is idempotent and observational', () {
    final p = Profile(account);
    final c = Candidate(
        key: 'm',
        messageId: 'meal_due',
        domain: Domain.health,
        priority: 60,
        due: now,
        expires: now.add(const Duration(hours: 1)),
        route: RouteTarget.nutrition);
    p.elapsed[c.key] = c;
    p.opened[c.key] = now;
    final e = EngagementEvent(
        id: 'meal',
        accountId: account,
        type: EventType.mealLogged,
        occurredAt: now.add(const Duration(minutes: 5)));
    observePostOpenAction(p, e);
    observePostOpenAction(p, e);
    expect(p.counters['intervention.observed_target_action'], 1);
  });
  test('verification response confirms only an identified order', () {
    final row = fixture('payments/checkout_and_payment_verify.synthetic.json')[
        'verify_payment_response'] as Map<String, dynamic>;
    expect(
        PaymentObservation.fromVerification(row).state, PaymentState.succeeded);
    expect(
        PaymentObservation.fromVerification(
            {'verified': false, 'payment_pending': false}).state,
        PaymentState.unknown);
  });
  test('navigation rejects cross-account and missing payment entity', () async {
    var called = 0;
    final a = HealthTribeNavigationAdapter(
        currentAccount: () => account,
        openVerified: (d, a, e) async {
          called++;
          return d == HostDestination.paymentStatusReview;
        });
    expect(await a.open('other', RouteTarget.cart), isFalse);
    expect(await a.open(account, RouteTarget.paymentStatus), isFalse);
    expect(
        await a.open(account, RouteTarget.paymentStatus, entityId: 'checkout'),
        isTrue);
    expect(called, 1);
  });
  test('normal meal activity after app open uses personalised health comeback',
      () async {
    var clock = now;
    final n = FakeNotificationPort();
    final s = EngagementService(
        store: MemoryStore(),
        notifications: n,
        clock: () => clock,
        config: const EngagementConfig(enabled: true));
    await s.activate(account);
    await s.record(EngagementEvent(
        id: 'open',
        accountId: account,
        type: EventType.appOpened,
        occurredAt: clock));
    clock = clock.add(const Duration(minutes: 10));
    await s.record(EngagementEvent(
        id: 'meal',
        accountId: account,
        type: EventType.mealLogged,
        occurredAt: clock));
    expect(
        n.pending.values.any((v) =>
            v.candidate.key.startsWith('comeback:') &&
            v.candidate.route == RouteTarget.nutrition),
        isTrue);
    expect(
        n.pending.values
            .any((v) => v.candidate.key.startsWith('app_comeback:')),
        isFalse);
  });
}
