import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:test/test.dart';

void main() {
  late DateTime now;
  late MemoryStore store;
  late FakeNotificationPort scheduler;
  late EngagementService service;
  const account = 'fixture-a';
  setUp(() async {
    now = DateTime.utc(2026, 12, 16, 4);
    store = MemoryStore();
    scheduler = FakeNotificationPort();
    service = EngagementService(
        store: store,
        notifications: scheduler,
        clock: () => now,
        config: const EngagementConfig(enabled: true));
    await service.activate(account);
  });
  Future<void> event(EventType type, String id, {String? day}) => service
      .record(EngagementEvent(
          id: id,
          accountId: account,
          type: type,
          occurredAt: now,
          activityDay: day))
      .then((_) {});
  Future<void> commerce(
          {PaymentState payment = PaymentState.none,
          int count = 2,
          bool support = false,
          bool order = false,
          String? checkout}) =>
      service.refresh(DomainSnapshots(
          commerce: Snapshot(
              account,
              now,
              CommerceSnapshot(
                  cartId: 'cart1',
                  cartRevision: 'r1',
                  itemCount: count,
                  lastCartInteraction: now,
                  payment: payment,
                  orderConfirmed: order,
                  unresolvedSupport: support,
                  checkoutId: checkout,
                  checkoutStartedAt: now,
                  paymentAttemptId:
                      payment == PaymentState.none ? null : 'p1'))));
  test('cart schedules independent recovery sequence', () async {
    await commerce();
    expect(
        scheduler.pending.values
            .where((n) => n.candidate.key.startsWith('cart_recovery:'))
            .length,
        3);
  });
  test('cart emptied event cancels recovery', () async {
    await commerce();
    await event(EventType.cartEmptied, 'empty');
    expect(scheduler.pending, isEmpty);
  });
  test('order confirmation cancels recovery', () async {
    await commerce();
    await event(EventType.orderConfirmed, 'order');
    expect(scheduler.pending, isEmpty);
  });
  test('support case suppresses cart', () async {
    await commerce(support: true);
    expect(scheduler.pending, isEmpty);
  });
  test('pending payment routes to status, not checkout', () async {
    await commerce(payment: PaymentState.pending, checkout: 'c1');
    expect(scheduler.pending.values.single.candidate.route,
        RouteTarget.paymentStatus);
  });
  test('unknown payment suppresses cart', () async {
    await commerce(payment: PaymentState.unknown);
    expect(scheduler.pending, isEmpty);
  });
  test('verified failed payment routes to status', () async {
    await commerce(payment: PaymentState.failed);
    expect(
        scheduler.pending.values.single.candidate.messageId, 'payment_failed');
  });
  test('checkout interrupts cart sequence', () async {
    await commerce(checkout: 'c1');
    expect(
        scheduler.pending.values
            .every((n) => n.candidate.key.startsWith('checkout_recovery:')),
        isTrue);
    expect(scheduler.pending, isNotEmpty);
  });
  test('comeback sequence exists and resets after new activity', () async {
    await event(EventType.appOpened, 'open');
    await event(EventType.mealLogged, 'meal');
    final old = scheduler.pending.values.map((n) => n.candidate.key).toSet();
    expect(old.any((k) => k.startsWith('comeback:')), isTrue);
    now = now.add(const Duration(days: 1));
    await event(EventType.mealLogged, 'meal2');
    expect(scheduler.pending.values.where((n) => old.contains(n.candidate.key)),
        isEmpty);
  });
  test('historical step data not counted as today', () async {
    await event(EventType.stepGoalCompleted, 'historical', day: '2026-12-01');
    expect((await service.inspect())['healthRisk'], 'unknown');
  });
  test('deduplication', () async {
    final e = EngagementEvent(
        id: 'x',
        accountId: account,
        type: EventType.mealLogged,
        occurredAt: now);
    expect(await service.record(e), isTrue);
    expect(await service.record(e), isFalse);
  });
  test('account switching cancels old notices', () async {
    await commerce();
    await service.activate('fixture-b');
    expect(scheduler.pending, isEmpty);
    expect((await service.inspect())['healthRisk'], 'unknown');
  });
  test('cross-account snapshot rejected', () async {
    await expectLater(
        service.refresh(DomainSnapshots(
            health: Snapshot('other', now, const HealthSnapshot()))),
        throwsStateError);
  });
  test('pause cancels all', () async {
    await commerce();
    await service.setPreferences(
        Preferences(pausedUntil: now.add(const Duration(days: 3))));
    expect(scheduler.pending, isEmpty);
  });
  test('permission denial', () async {
    scheduler.permission = false;
    await commerce();
    expect(scheduler.pending, isEmpty);
  });
  test('stale wallet snapshot fails closed', () async {
    await service.refresh(DomainSnapshots(
        wallet: Snapshot(account, now.subtract(const Duration(days: 2)),
            const WalletSnapshot(redeemable: true, eligibilityId: 'r'))));
    expect(scheduler.pending, isEmpty);
  });
  test('wallet eligibility needs explicit true', () async {
    await service.refresh(DomainSnapshots(
        wallet: Snapshot(account, now, const WalletSnapshot(gold: 10000))));
    expect(scheduler.pending, isEmpty);
  });
  test('quiet hours are respected', () async {
    now = DateTime.utc(2026, 12, 16, 16);
    await commerce();
    const cal = CalendarPolicy();
    for (final n in scheduler.pending.values) {
      expect(cal.local(n.time).hour, inInclusiveRange(8, 20));
    }
  });
  test('no app open is not health activity', () async {
    await event(EventType.appOpened, 'open');
    expect((await service.inspect())['healthRisk'], 'unknown');
  });
  test('resurrection after 30 days', () async {
    await event(EventType.appOpened, 'open');
    now = now.add(const Duration(days: 31));
    await event(EventType.appOpened, 'return');
    expect(((await service.inspect())['profile'] as Map)['lifecycle'],
        'resurrected');
  });
  test('persistent round trip via memory serialization', () async {
    await event(EventType.mealLogged, 'meal');
    await service.logout();
    await service.activate(account);
    expect((await service.inspect())['healthRisk'], 'active');
  });
  test('365 day compact history', () async {
    for (var i = 0; i < 365; i++) {
      await event(EventType.mealLogged, 'm$i');
      now = now.add(const Duration(days: 1));
    }
    final p = (await service.inspect())['profile'] as Map;
    expect((p['eventIds'] as Map).length, lessThanOrEqualTo(31));
  });
  test('disabled feature schedules nothing', () async {
    final s = EngagementService(
        store: MemoryStore(), notifications: scheduler, clock: () => now);
    await s.activate(account);
    await s.refresh(DomainSnapshots(
        wallet: Snapshot(account, now,
            const WalletSnapshot(redeemable: true, eligibilityId: 'r'))));
    expect(scheduler.pending, isEmpty);
  });
}
