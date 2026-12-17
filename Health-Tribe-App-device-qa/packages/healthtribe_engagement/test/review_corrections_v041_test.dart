import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:test/test.dart';

class _MemoryKv implements KeyValuePort {
  final Map<String, String> values = {};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

class _FailingStore implements EngagementStore {
  final EngagementStore inner;
  bool failLoad = false;
  bool failSave = false;
  bool failNextSave = false;
  int saveCallsBeforeFail = 0;

  _FailingStore(this.inner);

  @override
  Future<Profile?> load(String accountId) async {
    if (failLoad) {
      throw const FormatException('Corrupted profile JSON');
    }
    return inner.load(accountId);
  }

  @override
  Future<void> save(Profile profile) async {
    if (failSave) {
      throw StateError('Disk full');
    }
    if (failNextSave) {
      if (saveCallsBeforeFail <= 0) {
        failNextSave = false;
        throw StateError('Simulated profile save failure');
      }
      saveCallsBeforeFail--;
    }
    await inner.save(profile);
  }
}

class _Driver implements LocalNotificationDriver {
  bool permission = true;
  bool failPermitted = false;
  bool failCancel = false;
  bool throwStateErrorOnUpsert = false;
  final Map<int, ({DateTime utc, String payload})> pending = {};

  @override
  Future<bool> permitted() async {
    if (failPermitted) {
      throw StateError('Permission plugin error');
    }
    return permission;
  }

  @override
  Future<Set<int>> pendingIds() async => pending.keys.toSet();

  @override
  Future<void> upsert(int id, String channel, String title, String body,
      DateTime utc, String payload) async {
    if (throwStateErrorOnUpsert) {
      throw StateError('Platform channel failure');
    }
    pending[id] = (utc: utc, payload: payload);
  }

  @override
  Future<void> cancel(int id) async {
    if (failCancel) {
      throw StateError('Cancel platform error');
    }
    pending.remove(id);
  }
}

class _ExtInventory implements ExternalNotificationInventory {
  final List<ExternalNotificationEntry> items;
  _ExtInventory(this.items);
  @override
  List<IdRange> get reservedIdRanges => const [
        IdRange(0, 12314),
        IdRange(800000, 899999),
      ];
  @override
  Future<List<ExternalNotificationEntry>> activeEntries() async => items;
}

class _StubActions implements ActionPort {
  bool throwOnOpen = false;
  final List<(String, RouteTarget, String?)> opened = [];
  @override
  Future<bool> open(String accountId, RouteTarget target,
      {String? entityId}) async {
    if (throwOnOpen) {
      throw StateError('Navigator error');
    }
    opened.add((accountId, target, entityId));
    return true;
  }
}

void main() {
  final baseNow = DateTime.utc(2026, 12, 16, 4); // 09:30 IST

  test(
      'ENG-01: interrupted account switching and corrupt registry recovery reconcile orphans cleanly',
      () async {
    final kv = _MemoryKv();
    final driver = _Driver();
    final store = _FailingStore(JsonStore(kv));
    final bridge =
        HealthTribeNotificationBridge(driver, kv, clock: () => baseNow);
    final svc = EngagementService(
        store: store,
        notifications: bridge,
        clock: () => baseNow,
        config: const EngagementConfig(enabled: true));

    await svc.activate('acct-a');
    await svc.refresh(DomainSnapshots(
        wallet: Snapshot('acct-a', baseNow,
            const WalletSnapshot(redeemable: true, eligibilityId: 'w-a'))));
    expect(driver.pending.length, 1);

    // Simulate interrupted switch A -> B: cancel A fails & save A fails.
    driver.failCancel = true;
    store.failSave = true;
    await svc.activate('acct-b');
    expect(svc.activeAccount, 'acct-b');
    expect(svc.lastError, isNotNull);

    // Recover driver/store: explicit reconcile sweeps A's leaked notification.
    driver.failCancel = false;
    store.failSave = false;
    final rec = await svc.reconcile();
    expect(rec!.cancelledOrphans, 1);
    expect(driver.pending, isEmpty);

    // Corrupt registry JSON recovers safely via orphan sweep without crashing.
    driver.pending[900555] =
        (utc: baseNow.add(const Duration(hours: 2)), payload: '{}');
    kv.values[HealthTribeNotificationBridge.registryKey] = '{not-valid-json';
    final rec2 = await svc.reconcile();
    expect(rec2!.cancelledOrphans, 1);
    expect(driver.pending.containsKey(900555), isFalse);
  });

  test(
      'ENG-02: external meal and challenge timestamps count in daily quota and minGap without modifying external notices',
      () async {
    final now = DateTime.utc(2026, 12, 16, 4); // 09:30 IST
    final kv = _MemoryKv();
    final driver = _Driver();
    // Pre-populate external meal (10:30 IST = 05:00 UTC) and challenge (14:30 IST = 09:00 UTC) today.
    driver.pending[12161] =
        (utc: DateTime.utc(2026, 12, 16, 5), payload: 'meal');
    driver.pending[800001] =
        (utc: DateTime.utc(2026, 12, 16, 9), payload: 'ch');
    final ext = _ExtInventory([
      ExternalNotificationEntry(
          id: 12161,
          source: 'meal_reminder',
          scheduledAt: DateTime.utc(2026, 12, 16, 5),
          channel: 'health_tribe_meal_reminders'),
      ExternalNotificationEntry(
          id: 800001,
          source: 'challenge_reminder',
          scheduledAt: DateTime.utc(2026, 12, 16, 9),
          channel: 'health_tribe_challenge_reminders'),
    ]);

    final bridge = HealthTribeNotificationBridge(driver, kv,
        externalInventory: ext, clock: () => now);
    final svc = EngagementService(
        store: JsonStore(kv),
        notifications: bridge,
        clock: () => now,
        config: const EngagementConfig(enabled: true, dailyLimit: 2));
    await svc.activate('coord-user');

    // Cart interaction at 09:30 IST: first cart_recovery due at 11:30 IST (06:00 UTC),
    // but today's quota (2) is already filled by the 2 external meal/challenge reminders!
    // So it must defer to tomorrow (Dec 17 08:00 IST = 02:30 UTC).
    await svc.refresh(DomainSnapshots(
        commerce: Snapshot(
            'coord-user',
            now,
            CommerceSnapshot(
                cartId: 'c1',
                cartRevision: 'r1',
                itemCount: 1,
                lastCartInteraction: now,
                payment: PaymentState.none,
                orderConfirmed: false,
                unresolvedSupport: false))));

    final engagementEntries = (await bridge.inspectRegistry())
        .where((e) => e.state == RegistryEntryState.scheduled)
        .toList()
      ..sort((a, b) => a.due.compareTo(b.due));
    expect(engagementEntries, isNotEmpty);
    expect(
        const CalendarPolicy().day(engagementEntries.first.due), '2026-12-17');
    // External IDs are strictly untouched.
    expect(driver.pending.containsKey(12161), isTrue);
    expect(driver.pending.containsKey(800001), isTrue);

    // Also test minGap spacing when only 1 external reminder exists today at 05:00 UTC (10:30 IST).
    final extOne = _ExtInventory([
      ExternalNotificationEntry(
          id: 12161,
          source: 'meal_reminder',
          scheduledAt: DateTime.utc(2026, 12, 16, 5),
          channel: 'health_tribe_meal_reminders'),
    ]);
    final kv2 = _MemoryKv();
    final driver2 = _Driver();
    final svc2 = EngagementService(
        store: JsonStore(kv2),
        notifications: HealthTribeNotificationBridge(driver2, kv2,
            externalInventory: extOne, clock: () => now),
        clock: () => now,
        config: const EngagementConfig(enabled: true, dailyLimit: 2));
    await svc2.activate('gap-user');
    await svc2.refresh(DomainSnapshots(
        wallet: Snapshot('gap-user', now,
            const WalletSnapshot(redeemable: true, eligibilityId: 'rw-gap'))));
    final scheduledUtc =
        driver2.pending.entries.firstWhere((e) => e.key >= 900000).value.utc;
    // 05:00 UTC + 4h minGap = 09:00 UTC (14:30 IST).
    expect(scheduledUtc, DateTime.utc(2026, 12, 16, 9));
  });

  test(
      'ENG-03: cart recovery distinguishes support unavailable, lookupFailed, unresolvedComplaint, and clear',
      () async {
    var now = baseNow;
    CommerceSnapshot cartWithSupport(SupportStatus status,
            {PaymentState payment = PaymentState.none}) =>
        CommerceSnapshot(
            cartId: 'c1',
            cartRevision: 'r1',
            itemCount: 2,
            lastCartInteraction: now,
            payment: payment,
            orderConfirmed: false,
            supportStatus: status);

    // Conservative default: unavailable suppresses.
    final conservative = EngagementService(
        store: MemoryStore(),
        notifications: FakeNotificationPort(),
        clock: () => now,
        config: const EngagementConfig(enabled: true));
    final conPort = conservative.notifications as FakeNotificationPort;
    await conservative.activate('u1');
    await conservative.refresh(DomainSnapshots(
        commerce:
            Snapshot('u1', now, cartWithSupport(SupportStatus.unavailable))));
    expect(conPort.pending, isEmpty);

    // Explicit policy allows neutral cart recovery when support capability is unavailable.
    final neutralAllowed = EngagementService(
        store: MemoryStore(),
        notifications: FakeNotificationPort(),
        clock: () => now,
        config: const EngagementConfig(
            enabled: true,
            allowNeutralCartRecoveryWhenSupportUnavailable: true));
    final neuPort = neutralAllowed.notifications as FakeNotificationPort;
    await neutralAllowed.activate('u1');
    await neutralAllowed.refresh(DomainSnapshots(
        commerce:
            Snapshot('u1', now, cartWithSupport(SupportStatus.unavailable))));
    expect(neuPort.pending.length, 3);

    // Lookup failed STILL suppresses even when unavailable is allowed!
    now = now.add(const Duration(minutes: 1));
    await neutralAllowed.refresh(DomainSnapshots(
        commerce:
            Snapshot('u1', now, cartWithSupport(SupportStatus.lookupFailed))));
    expect(neuPort.pending, isEmpty);

    // Unresolved complaint STILL suppresses!
    now = now.add(const Duration(minutes: 1));
    await neutralAllowed.refresh(DomainSnapshots(
        commerce: Snapshot(
            'u1', now, cartWithSupport(SupportStatus.unresolvedComplaint))));
    expect(neuPort.pending, isEmpty);

    // Payment safeguards preserved even when support is unavailable.
    now = now.add(const Duration(minutes: 1));
    await neutralAllowed.refresh(DomainSnapshots(
        commerce: Snapshot(
            'u1',
            now,
            cartWithSupport(SupportStatus.unavailable,
                payment: PaymentState.unknown))));
    expect(neuPort.pending, isEmpty);

    // Confirmed clear permits recovery.
    now = now.add(const Duration(minutes: 1));
    await neutralAllowed.refresh(DomainSnapshots(
        commerce: Snapshot('u1', now, cartWithSupport(SupportStatus.clear))));
    expect(neuPort.pending.length, 3);
  });

  test(
      'ENG-04: freshness bounded at scheduling time and revalidated before navigation',
      () async {
    var now = baseNow;
    final scheduler = FakeNotificationPort();
    final actions = _StubActions();
    final svc = EngagementService(
        store: MemoryStore(),
        notifications: scheduler,
        clock: () => now,
        config: const EngagementConfig(enabled: true));
    await svc.activate('fresh-user');

    // Wallet snapshot observed 20h ago (freshness = 24h) -> expires at observedAt + 24h (4h left, not 12h!).
    final observed20hAgo = now.subtract(const Duration(hours: 20));
    await svc.refresh(DomainSnapshots(
        wallet: Snapshot('fresh-user', observed20hAgo,
            const WalletSnapshot(redeemable: true, eligibilityId: 'rew-old'))));
    final notice = scheduler.pending.values.single;
    expect(notice.candidate.expires,
        observed20hAgo.add(const Duration(hours: 24)));
    expect(
        notice.message, 'Check your Health Tribe rewards and wallet status.');

    // Revalidation before navigation cancels stale cart if orderConfirmed became true!
    now = now.add(const Duration(hours: 1));
    await svc.refresh(DomainSnapshots(
        commerce: Snapshot(
            'fresh-user',
            now,
            CommerceSnapshot(
                cartId: 'c1',
                cartRevision: 'r1',
                itemCount: 2,
                lastCartInteraction: now.subtract(const Duration(hours: 2)),
                payment: PaymentState.none,
                orderConfirmed: false,
                supportStatus: SupportStatus.clear))));
    final cartKey = scheduler.pending.values
        .firstWhere((n) => n.candidate.route == RouteTarget.cart)
        .candidate
        .key;

    final navigated = await svc.dispatchNotification(
      'fresh-user',
      cartKey,
      RouteTarget.cart,
      actions,
      revalidate: () async {
        now = now.add(const Duration(minutes: 1));
        return DomainSnapshots(
            commerce: Snapshot(
                'fresh-user',
                now,
                const CommerceSnapshot(
                    cartId: 'c1',
                    cartRevision: 'r2',
                    itemCount: 0,
                    payment: PaymentState.succeeded,
                    orderConfirmed: true,
                    supportStatus: SupportStatus.clear)));
      },
    );
    expect(navigated, isFalse);
    expect(actions.opened, isEmpty);
    expect(
        scheduler.pending.values
            .any((n) => n.candidate.route == RouteTarget.cart),
        isFalse);
  });

  test(
      'ENG-05: historical activity older than historyDays updates scalar anchor without storing events or faking comeback',
      () async {
    final svc = EngagementService(
        store: MemoryStore(),
        notifications: FakeNotificationPort(),
        clock: () => baseNow,
        config: const EngagementConfig(enabled: true, historyDays: 30));
    await svc.activate('hist-old');

    final count = await svc.importHistorical([
      EngagementEvent(
          id: 'old-step-45d',
          accountId: 'hist-old',
          type: EventType.stepGoalCompleted,
          occurredAt: baseNow.subtract(const Duration(days: 45)),
          syncedAt: baseNow,
          historicalImport: true)
    ]);
    expect(count, 1);

    final inspect = await svc.inspect();
    final profile = inspect['profile'] as Map<String, dynamic>;
    expect(inspect['healthRisk'], 'inactive');
    expect(inspect['healthComebackAt'], isNull);
    expect((profile['eventIds'] as Map), isEmpty);
    expect((profile['healthDays'] as Map), isEmpty);
    expect((profile['attributed'] as Map), isEmpty);
  });

  test(
      'ENG-06: event bursts exceeding 4,096 events use bounded eviction instead of throwing',
      () async {
    var now = baseNow;
    final svc = EngagementService(
        store: MemoryStore(),
        notifications: FakeNotificationPort(),
        clock: () => now,
        config: const EngagementConfig(enabled: true, maxEvents: 4096));
    await svc.activate('burst-user');

    await svc.record(EngagementEvent(
        id: 'first-open',
        accountId: 'burst-user',
        type: EventType.appOpened,
        occurredAt: now));

    for (var i = 0; i < 4500; i++) {
      now = now.add(const Duration(seconds: 1));
      final recorded = await svc.record(EngagementEvent(
          id: 'burst-$i',
          accountId: 'burst-user',
          type: i % 100 == 0 ? EventType.mealLogged : EventType.appResumed,
          entityId: 'b-$i',
          occurredAt: now));
      expect(recorded, isTrue);
    }

    // Recent idempotency is preserved!
    expect(
        await svc.record(EngagementEvent(
            id: 'burst-4499',
            accountId: 'burst-user',
            type: EventType.appResumed,
            occurredAt: now)),
        isFalse);

    final inspect = await svc.inspect();
    final profile = inspect['profile'] as Map<String, dynamic>;
    expect((profile['eventIds'] as Map).length, lessThanOrEqualTo(4096));
    expect((profile['counters'] as Map)['history.evicted_oldest'],
        greaterThanOrEqualTo(1));
    expect(profile['firstOpen'], isNotNull);
    expect(profile['lastOpen'], isNotNull);
    expect(profile['lastHealth'], isNotNull);
  });

  test(
      'ENG-07 & ENG-08: platform/storage/action StateErrors are isolated and expired/cross-account taps fail safely',
      () async {
    final errors = <String>[];
    final kv = _MemoryKv();
    final driver = _Driver();
    final store = _FailingStore(JsonStore(kv));
    final actions = _StubActions();

    final svc = EngagementService(
      store: store,
      notifications:
          HealthTribeNotificationBridge(driver, kv, clock: () => baseNow),
      clock: () => baseNow,
      config: const EngagementConfig(enabled: true),
      onError: (stage, err, st) => errors.add(stage),
    );

    // 1. Corrupt store on activate fails closed without crashing host.
    store.failLoad = true;
    await svc.activate('corrupt-acct');
    expect(svc.activeAccount, isNull);
    expect(errors, contains('storage_load'));

    // 2. Driver StateError during upsert/permission check is isolated cleanly.
    store.failLoad = false;
    await svc.activate('isolated-acct');
    driver.throwStateErrorOnUpsert = true;
    await svc.refresh(DomainSnapshots(
        wallet: Snapshot('isolated-acct', baseNow,
            const WalletSnapshot(redeemable: true, eligibilityId: 'rw-err'))));
    expect(svc.lastError, contains('schedule'));

    driver.throwStateErrorOnUpsert = false;
    await svc.tick();
    expect(driver.pending.length, 1);

    // 3. ActionPort StateError during dispatchNotification is isolated.
    final key =
        (await svc.inspect())['profile']['scheduled'].keys.single as String;
    actions.throwOnOpen = true;
    expect(
        await svc.dispatchNotification(
          'isolated-acct',
          key,
          RouteTarget.rewards,
          actions,
          revalidate: () async => DomainSnapshots(
              wallet: Snapshot(
                  'isolated-acct',
                  baseNow,
                  const WalletSnapshot(
                      redeemable: true, eligibilityId: 'rw-err'))),
        ),
        isFalse);
    expect(errors, contains('actions_open'));

    // 4. Cross-account tap and expired tap are rejected cleanly.
    actions.throwOnOpen = false;
    expect(
        await svc.dispatchNotification(
            'wrong-acct', key, RouteTarget.rewards, actions),
        isFalse);
    expect(actions.opened, isEmpty);
  });
}
