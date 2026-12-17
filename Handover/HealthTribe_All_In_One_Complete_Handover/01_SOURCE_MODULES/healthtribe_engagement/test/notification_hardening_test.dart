import 'dart:convert';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:test/test.dart';

class InMemoryKv implements KeyValuePort {
  final Map<String, String> data = {};
  bool failNextWrite = false;
  String? failKeyPrefix;

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async {
    if (failNextWrite &&
        (failKeyPrefix == null || key.startsWith(failKeyPrefix!))) {
      failNextWrite = false;
      throw StateError('Simulated persistence write failure');
    }
    data[key] = value;
  }
}

class RecordingDriver implements LocalNotificationDriver {
  bool isPermitted = true;
  bool failNextUpsert = false;
  bool failNextCancel = false;
  final Map<
      int,
      ({
        String channel,
        String title,
        String body,
        DateTime utc,
        String payload
      })> pending = {};
  final List<int> upsertHistory = [];
  final List<int> cancelHistory = [];

  @override
  Future<bool> permitted() async => isPermitted;

  @override
  Future<Set<int>> pendingIds() async => pending.keys.toSet();

  @override
  Future<void> upsert(int id, String channel, String title, String body,
      DateTime utc, String payload) async {
    upsertHistory.add(id);
    if (failNextUpsert) {
      failNextUpsert = false;
      throw Exception('Transient native upsert failure');
    }
    pending[id] = (
      channel: channel,
      title: title,
      body: body,
      utc: utc,
      payload: payload,
    );
  }

  @override
  Future<void> cancel(int id) async {
    cancelHistory.add(id);
    if (failNextCancel) {
      failNextCancel = false;
      throw Exception('Transient native cancel failure');
    }
    pending.remove(id);
  }
}

class StubExternalInventory implements ExternalNotificationInventory {
  final List<ExternalNotificationEntry> entries;
  @override
  final List<IdRange> reservedIdRanges;
  StubExternalInventory(this.entries, {this.reservedIdRanges = const []});

  @override
  Future<List<ExternalNotificationEntry>> activeEntries() async => entries;
}

void main() {
  final baseNow = DateTime.utc(2026, 12, 16, 4);

  Candidate makeCandidate(String key, DateTime due, DateTime expires,
          {Domain domain = Domain.commerce,
          int priority = 70,
          RouteTarget route = RouteTarget.cart}) =>
      Candidate(
          key: key,
          messageId: 'cart_first',
          domain: domain,
          priority: priority,
          due: due,
          expires: expires,
          route: route);

  test('persistent registry survives restart and migrates v2 format', () async {
    final kv = InMemoryKv();
    final driver = RecordingDriver();
    final c = makeCandidate('cart:1', baseNow.add(const Duration(hours: 2)),
        baseNow.add(const Duration(hours: 24)));

    final b1 = HealthTribeNotificationBridge(driver, kv, clock: () => baseNow);
    await b1.schedule('acct-1', c, 'Msg', c.due);
    final firstId = driver.pending.keys.single;

    // Recreate bridge (process restart) and re-schedule same key -> exact same ID.
    final b2 = HealthTribeNotificationBridge(driver, kv, clock: () => baseNow);
    await b2.schedule('acct-1', c, 'Msg updated', c.due);
    expect(driver.pending.keys.single, firstId);
    final entries = await b2.inspectRegistry();
    expect(entries.single.state, RegistryEntryState.scheduled);

    // Legacy v2 migration test.
    final legacyKv = InMemoryKv();
    final encodedAcct = base64Url.encode(utf8.encode('acct-legacy'));
    legacyKv.data[HealthTribeNotificationBridge.legacyRegistryKey] =
        jsonEncode({'$encodedAcct:k1': 900042});
    final legacyDriver = RecordingDriver()
      ..pending[900042] = (
        channel: HealthTribeNotificationBridge.channel,
        title: 'Health Tribe',
        body: 'Legacy',
        utc: baseNow.add(const Duration(hours: 1)),
        payload: '{}'
      );
    final bLegacy = HealthTribeNotificationBridge(legacyDriver, legacyKv,
        clock: () => baseNow);
    final rec = await bLegacy.reconcile(
        activeAccount: 'acct-legacy', validKeys: {'k1'}, now: baseNow);
    expect(rec.activeKeys, {'k1'});
    expect(legacyDriver.pending.containsKey(900042), isTrue);
  });

  test('crash recovery when native scheduling succeeds but persistence fails',
      () async {
    final kv = InMemoryKv();
    final driver = RecordingDriver();
    final bridge =
        HealthTribeNotificationBridge(driver, kv, clock: () => baseNow);
    final c = makeCandidate('cart:crash', baseNow.add(const Duration(hours: 2)),
        baseNow.add(const Duration(hours: 10)));

    // Fail the second registry write (post-upsert state='scheduled').
    // Phase 1 write succeeds ('allocating'), driver.upsert succeeds, Phase 2 fails.
    final origWrite = kv;
    var writeCount = 0;
    final flakyKv = _FlakyWriteKv(origWrite, failOnCall: 2);
    final flakyBridge =
        HealthTribeNotificationBridge(driver, flakyKv, clock: () => baseNow);

    await expectLater(
        flakyBridge.schedule('acct-1', c, 'Msg', c.due), throwsStateError);
    expect(driver.pending.length, 1);

    // Reconcile as valid key -> promotes allocating -> scheduled without duplicate.
    final rec = await bridge.reconcile(
        activeAccount: 'acct-1', validKeys: {'cart:crash'}, now: baseNow);
    expect(rec.recoveredSchedules, 1);
    expect(rec.activeKeys, {'cart:crash'});
    expect(driver.pending.length, 1);

    // Also verify service-level crash when store.save fails after native schedule.
    final storeKv = _FlakyWriteKv(InMemoryKv(), failOnCall: 3);
    final store = JsonStore(storeKv);
    final svcDriver = RecordingDriver();
    final svcBridge =
        HealthTribeNotificationBridge(svcDriver, kv, clock: () => baseNow);
    final svc = EngagementService(
        store: store,
        notifications: svcBridge,
        clock: () => baseNow,
        config: const EngagementConfig(enabled: true));
    await svc.activate('acct-save-fail');
    // Fail next profile write during refresh -> failure is isolated cleanly
    // without crashing the host, while native driver has the scheduled notice.
    await svc.refresh(DomainSnapshots(
        wallet: Snapshot('acct-save-fail', baseNow,
            const WalletSnapshot(redeemable: true, eligibilityId: 'w1'))));
    expect(svc.lastError, contains('storage_save'));
    expect(svcDriver.pending, isNotEmpty);

    // Restart service with clean store; reconcile clears/reschedules cleanly.
    final svc2 = EngagementService(
        store: JsonStore(storeKv.inner),
        notifications:
            HealthTribeNotificationBridge(svcDriver, kv, clock: () => baseNow),
        clock: () => baseNow,
        config: const EngagementConfig(enabled: true));
    await svc2.activate('acct-save-fail');
    expect(svcDriver.pending, isEmpty);
    expect(writeCount, 0);
  });

  test('recovery when cancellation succeeds but persistence fails', () async {
    final kv = InMemoryKv();
    final driver = RecordingDriver();
    final c = makeCandidate(
        'cart:cancel',
        baseNow.add(const Duration(hours: 2)),
        baseNow.add(const Duration(hours: 10)));
    final bridge =
        HealthTribeNotificationBridge(driver, kv, clock: () => baseNow);
    await bridge.schedule('acct-1', c, 'Msg', c.due);
    expect(driver.pending.length, 1);

    // Fail the second registry write in cancel() (after driver.cancel succeeded).
    final flakyKv = _FlakyWriteKv(kv, failOnCall: 2);
    final flakyBridge =
        HealthTribeNotificationBridge(driver, flakyKv, clock: () => baseNow);
    await expectLater(
        flakyBridge.cancel('acct-1', 'cart:cancel'), throwsStateError);
    expect(driver.pending, isEmpty);

    // Reconcile completes the interrupted cancellation cleanly.
    final rec = await bridge.reconcile(
        activeAccount: 'acct-1', validKeys: {'cart:cancel'}, now: baseNow);
    expect(rec.recoveredCancels, 1);
    expect(rec.activeKeys, isEmpty);
    final entries = await bridge.inspectRegistry();
    expect(entries.single.state, RegistryEntryState.released);
  });

  test(
      'reconciliation removes orphans inside reserved range but preserves external IDs',
      () async {
    final kv = InMemoryKv();
    final driver = RecordingDriver();
    // External meal reminder (12161) and challenge reminder (800123).
    driver.pending[12161] = (
      channel: 'health_tribe_meal_reminders',
      title: 'Meal',
      body: 'Log meal',
      utc: baseNow.add(const Duration(hours: 3)),
      payload: '{}'
    );
    driver.pending[800123] = (
      channel: 'health_tribe_challenge_reminders',
      title: 'Challenge',
      body: 'Keep going',
      utc: baseNow.add(const Duration(hours: 4)),
      payload: '{}'
    );
    // Orphan inside engagement range 900000..999999.
    driver.pending[900777] = (
      channel: HealthTribeNotificationBridge.channel,
      title: 'Orphan',
      body: 'Stale',
      utc: baseNow.add(const Duration(hours: 5)),
      payload: '{}'
    );

    final ext = StubExternalInventory([
      const ExternalNotificationEntry(id: 12161, source: 'meal_reminder'),
      const ExternalNotificationEntry(id: 800123, source: 'challenge_reminder'),
    ], reservedIdRanges: const [
      IdRange(0, 12314),
      IdRange(800000, 899999),
    ]);

    final bridge = HealthTribeNotificationBridge(driver, kv,
        externalInventory: ext, clock: () => baseNow);
    final rec = await bridge.reconcile(
        activeAccount: 'acct-1', validKeys: const {}, now: baseNow);
    expect(rec.cancelledOrphans, 1);
    expect(rec.externalOccupied, 2);
    expect(driver.pending.containsKey(900777), isFalse);
    expect(driver.pending.containsKey(12161), isTrue);
    expect(driver.pending.containsKey(800123), isTrue);
  });

  test('ID collision prevention against overlapping ranges and across accounts',
      () async {
    final kv = InMemoryKv();
    final driver = RecordingDriver();
    final overlappingExt = StubExternalInventory(const [],
        reservedIdRanges: const [IdRange(850000, 900010)]);
    expect(
        () => HealthTribeNotificationBridge(driver, kv,
            externalInventory: overlappingExt),
        throwsArgumentError);

    // Pre-occupy 900000 externally inside driver pendingIds.
    driver.pending[900000] = (
      channel: 'external',
      title: 'Ext',
      body: 'Ext',
      utc: baseNow.add(const Duration(hours: 1)),
      payload: '{}'
    );
    final ext = StubExternalInventory([
      const ExternalNotificationEntry(id: 900000, source: 'external'),
    ]);
    final bridge = HealthTribeNotificationBridge(driver, kv,
        externalInventory: ext, clock: () => baseNow);
    final c = makeCandidate('k1', baseNow.add(const Duration(hours: 2)),
        baseNow.add(const Duration(hours: 10)));
    await bridge.schedule('acct_a', c, 'Msg A', c.due);
    await bridge.schedule('acct:a', c, 'Msg B', c.due);
    expect(driver.pending.keys, containsAll([900000, 900001, 900002]));
  });

  test(
      'platform capacity limit respects external inventory and prioritizes high priority',
      () async {
    final kv = InMemoryKv();
    final driver = RecordingDriver();
    final ext = StubExternalInventory([
      for (var i = 0; i < 58; i++)
        ExternalNotificationEntry(id: 800000 + i, source: 'challenge_reminder'),
    ], reservedIdRanges: const [
      IdRange(0, 12314),
      IdRange(800000, 899999),
    ]);
    final bridge = HealthTribeNotificationBridge(driver, kv,
        maxPending: 60, externalInventory: ext, clock: () => baseNow);
    expect(await bridge.availableCapacity(), 2);

    var now = baseNow;
    final svc = EngagementService(
        store: JsonStore(kv),
        notifications: bridge,
        clock: () => now,
        config: const EngagementConfig(enabled: true, dailyLimit: 5));
    await svc.activate('acct-cap');
    // Refresh commerce with 3 cart recovery candidates + 1 high-priority reward.
    await svc.refresh(DomainSnapshots(
        wallet: Snapshot('acct-cap', now,
            const WalletSnapshot(redeemable: true, eligibilityId: 'rew-1')),
        commerce: Snapshot(
            'acct-cap',
            now,
            CommerceSnapshot(
                cartId: 'c1',
                cartRevision: 'r1',
                itemCount: 2,
                lastCartInteraction: now,
                payment: PaymentState.none,
                orderConfirmed: false,
                unresolvedSupport: false))));

    // Only 2 engagement slots available (60 - 58 external).
    expect(driver.pending.length, 2);
    final inspect = await svc.inspect();
    final suppressed = inspect['suppressed'] as Map;
    expect(suppressed.values, contains('capacity_exceeded'));
  });

  test('scheduling failure retries without duplicate notifications', () async {
    final kv = InMemoryKv();
    final driver = RecordingDriver()..failNextUpsert = true;
    final bridge =
        HealthTribeNotificationBridge(driver, kv, clock: () => baseNow);
    var now = baseNow;
    final svc = EngagementService(
        store: JsonStore(kv),
        notifications: bridge,
        clock: () => now,
        config: const EngagementConfig(enabled: true));
    await svc.activate('acct-retry');
    await svc.refresh(DomainSnapshots(
        wallet: Snapshot('acct-retry', now,
            const WalletSnapshot(redeemable: true, eligibilityId: 'rew-1'))));
    expect(driver.pending, isEmpty);
    final failedEntries = await bridge.inspectRegistry();
    expect(failedEntries.single.state, RegistryEntryState.allocating);
    final allocatedId = failedEntries.single.id;

    // Retry on tick() -> uses the exact same allocated ID, no duplicate!
    await svc.tick();
    expect(driver.pending.keys.single, allocatedId);
    final recoveredEntries = await bridge.inspectRegistry();
    expect(recoveredEntries.single.state, RegistryEntryState.scheduled);
  });

  test(
      'feature flag disablement and permission revocation cancel pending notices',
      () async {
    final kv = InMemoryKv();
    final driver = RecordingDriver();
    var now = baseNow;
    final svc = EngagementService(
        store: JsonStore(kv),
        notifications:
            HealthTribeNotificationBridge(driver, kv, clock: () => now),
        clock: () => now,
        config: const EngagementConfig(enabled: true));
    await svc.activate('acct-perm');
    await svc.refresh(DomainSnapshots(
        wallet: Snapshot('acct-perm', now,
            const WalletSnapshot(redeemable: true, eligibilityId: 'rew-1'))));
    expect(driver.pending.length, 1);

    // Permission revoked.
    driver.isPermitted = false;
    await svc.tick();
    expect(driver.pending, isEmpty);

    // Permission restored.
    driver.isPermitted = true;
    await svc.tick();
    expect(driver.pending.length, 1);

    // Feature flag disabled across restart.
    final disabledSvc = EngagementService(
        store: JsonStore(kv),
        notifications:
            HealthTribeNotificationBridge(driver, kv, clock: () => now),
        clock: () => now,
        config: const EngagementConfig(enabled: false));
    await disabledSvc.activate('acct-perm');
    expect(driver.pending, isEmpty);
  });

  test('quiet hour boundary and expired notification suppression', () async {
    const cal = CalendarPolicy();
    const cfg = EngagementConfig(enabled: true, quietStart: 21, quietEnd: 8);
    // 20:59 IST (15:29 UTC) is allowed; 21:00 IST (15:30 UTC) defers to 08:00 next day.
    final t2059 = DateTime.utc(2026, 12, 16, 15, 29);
    final t2100 = DateTime.utc(2026, 12, 16, 15, 30);
    final t0759 = DateTime.utc(2026, 12, 17, 2, 29);
    final t0800 = DateTime.utc(2026, 12, 17, 2, 30);

    expect(cal.outsideQuiet(t2059, cfg), t2059);
    expect(cal.local(cal.outsideQuiet(t2100, cfg)).hour, 8);
    expect(cal.local(cal.outsideQuiet(t0759, cfg)).hour, 8);
    expect(cal.outsideQuiet(t0800, cfg), t0800);

    // Daytime quiet hours (13:00-15:00) and disabled quiet hours (start == end).
    const dayCfg =
        EngagementConfig(enabled: true, quietStart: 13, quietEnd: 15);
    final t1330 = cal.atHour(baseNow, 13).add(const Duration(minutes: 30));
    expect(cal.local(cal.outsideQuiet(t1330, dayCfg)).hour, 15);
    const noQuiet = EngagementConfig(enabled: true, quietStart: 0, quietEnd: 0);
    expect(cal.outsideQuiet(t2100, noQuiet), t2100);

    // Expired notification suppression.
    final kv = InMemoryKv();
    final driver = RecordingDriver();
    final bridge =
        HealthTribeNotificationBridge(driver, kv, clock: () => t0800);
    final expiredCandidate = makeCandidate(
        'expired:1', baseNow, baseNow.add(const Duration(hours: 1)));
    await bridge.schedule('acct-1', expiredCandidate, 'Expired', baseNow);
    expect(driver.pending, isEmpty);
  });

  test('timezone change updates scheduled UTC times to new local window',
      () async {
    final kv = InMemoryKv();
    final driver = RecordingDriver();
    final now = DateTime.utc(2026, 12, 16, 4); // 09:30 IST, 23:00 EST-prev day

    final svcIst = EngagementService(
        store: JsonStore(kv),
        notifications:
            HealthTribeNotificationBridge(driver, kv, clock: () => now),
        clock: () => now,
        calendar: const CalendarPolicy(offset: Duration(hours: 5, minutes: 30)),
        config: const EngagementConfig(enabled: true));
    await svcIst.activate('acct-tz');
    await svcIst.record(EngagementEvent(
        id: 'open-1',
        accountId: 'acct-tz',
        type: EventType.appOpened,
        occurredAt: now));
    final istUtcTimes = driver.pending.values.map((e) => e.utc).toSet();

    // User travels to UTC-5 (e.g. New York winter): 18:00 local is 23:00 UTC instead of 12:30 UTC.
    final svcNy = EngagementService(
        store: JsonStore(kv),
        notifications:
            HealthTribeNotificationBridge(driver, kv, clock: () => now),
        clock: () => now,
        calendar: const CalendarPolicy(offset: Duration(hours: -5)),
        config: const EngagementConfig(enabled: true));
    await svcNy.activate('acct-tz');
    final nyUtcTimes = driver.pending.values.map((e) => e.utc).toSet();
    expect(nyUtcTimes, isNot(istUtcTimes));
    for (final utc in nyUtcTimes) {
      final nyLocal = utc.add(const Duration(hours: -5));
      expect(nyLocal.hour, inInclusiveRange(8, 20));
    }
  });

  test(
      'unavailable destinations either disable intervention or use approved existing fallback route',
      () async {
    final kv = InMemoryKv();
    final driver = RecordingDriver();
    final now = DateTime.utc(2026, 12, 16, 4);

    // 1. Unavailable route without fallback suppresses the intervention.
    final svcSuppress = EngagementService(
        store: JsonStore(kv),
        notifications:
            HealthTribeNotificationBridge(driver, kv, clock: () => now),
        clock: () => now,
        config: const EngagementConfig(
            enabled: true, unavailableRoutes: {RouteTarget.rewards}));
    await svcSuppress.activate('acct-nav-1');
    await svcSuppress.refresh(DomainSnapshots(
        wallet: Snapshot('acct-nav-1', now,
            const WalletSnapshot(redeemable: true, eligibilityId: 'rew-1'))));
    expect(driver.pending, isEmpty);
    expect((await svcSuppress.inspect())['suppressed'],
        containsPair('reward_available:rew-1', 'destination_unavailable'));

    // 2. Unavailable route with approved fallback remaps to existing destination.
    final svcFallback = EngagementService(
        store: MemoryStore(),
        notifications: FakeNotificationPort(),
        clock: () => now,
        config: const EngagementConfig(
            enabled: true,
            unavailableRoutes: {RouteTarget.rewards},
            routeFallbacks: {RouteTarget.rewards: RouteTarget.wallet}));
    await svcFallback.activate('acct-nav-2');
    await svcFallback.refresh(DomainSnapshots(
        wallet: Snapshot('acct-nav-2', now,
            const WalletSnapshot(redeemable: true, eligibilityId: 'rew-2'))));
    final fakePort = svcFallback.notifications as FakeNotificationPort;
    expect(fakePort.pending.values.single.candidate.route, RouteTarget.wallet);

    // 3. Navigation adapter disables or falls back without inventing screens.
    HostDestination? openedDest;
    final adapter = HealthTribeNavigationAdapter(
      currentAccount: () => 'acct-nav-2',
      unavailableDestinations: const {
        HostDestination.tribeRewards,
        HostDestination.running
      },
      fallbackDestinations: const {
        HostDestination.tribeRewards: HostDestination.walletActivity
      },
      openVerified: (dest, account, entityId) async {
        openedDest = dest;
        return true;
      },
    );
    expect(await adapter.open('acct-nav-2', RouteTarget.running), isFalse);
    expect(await adapter.open('acct-nav-2', RouteTarget.rewards), isTrue);
    expect(openedDest, HostDestination.walletActivity);
  });

  test(
      'unavailable destinations either disable intervention or use approved existing fallback route',
      () async {
    final kv = InMemoryKv();
    final driver = RecordingDriver();
    final now = DateTime.utc(2026, 12, 16, 4);

    // 1. Unavailable route without fallback suppresses the intervention.
    final svcSuppress = EngagementService(
        store: JsonStore(kv),
        notifications:
            HealthTribeNotificationBridge(driver, kv, clock: () => now),
        clock: () => now,
        config: const EngagementConfig(
            enabled: true, unavailableRoutes: {RouteTarget.rewards}));
    await svcSuppress.activate('acct-nav-1');
    await svcSuppress.refresh(DomainSnapshots(
        wallet: Snapshot('acct-nav-1', now,
            const WalletSnapshot(redeemable: true, eligibilityId: 'rew-1'))));
    expect(driver.pending, isEmpty);
    expect((await svcSuppress.inspect())['suppressed'],
        containsPair('reward_available:rew-1', 'destination_unavailable'));

    // 2. Unavailable route with approved fallback remaps to existing destination.
    final svcFallback = EngagementService(
        store: MemoryStore(),
        notifications: FakeNotificationPort(),
        clock: () => now,
        config: const EngagementConfig(
            enabled: true,
            unavailableRoutes: {RouteTarget.rewards},
            routeFallbacks: {RouteTarget.rewards: RouteTarget.wallet}));
    await svcFallback.activate('acct-nav-2');
    await svcFallback.refresh(DomainSnapshots(
        wallet: Snapshot('acct-nav-2', now,
            const WalletSnapshot(redeemable: true, eligibilityId: 'rew-2'))));
    final fakePort = svcFallback.notifications as FakeNotificationPort;
    expect(fakePort.pending.values.single.candidate.route, RouteTarget.wallet);

    // 3. Navigation adapter disables or falls back without inventing screens.
    HostDestination? openedDest;
    final adapter = HealthTribeNavigationAdapter(
      currentAccount: () => 'acct-nav-2',
      unavailableDestinations: const {
        HostDestination.tribeRewards,
        HostDestination.running
      },
      fallbackDestinations: const {
        HostDestination.tribeRewards: HostDestination.walletActivity
      },
      openVerified: (dest, account, entityId) async {
        openedDest = dest;
        return true;
      },
    );
    expect(await adapter.open('acct-nav-2', RouteTarget.running), isFalse);
    expect(await adapter.open('acct-nav-2', RouteTarget.rewards), isTrue);
    expect(openedDest, HostDestination.walletActivity);
  });
}

class _FlakyWriteKv implements KeyValuePort {
  final KeyValuePort inner;
  final int failOnCall;
  int _calls = 0;
  _FlakyWriteKv(this.inner, {required this.failOnCall});

  @override
  Future<String?> read(String key) => inner.read(key);

  @override
  Future<void> write(String key, String value) async {
    _calls++;
    if (_calls == failOnCall) {
      throw StateError('Simulated crash before completing persistence write');
    }
    await inner.write(key, value);
  }
}
