import 'dart:convert';
import 'dart:io';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:healthtribe_engagement/src/storage/file_port.dart';

class _BenchStats {
  final int count;
  final int totalUs;
  final double meanUs;
  final int p50Us;
  final int p95Us;
  final int p99Us;
  final int maxUs;
  const _BenchStats({
    required this.count,
    required this.totalUs,
    required this.meanUs,
    required this.p50Us,
    required this.p95Us,
    required this.p99Us,
    required this.maxUs,
  });

  Map<String, dynamic> toJson() => {
        'count': count,
        'total_ms': (totalUs / 1000).toStringAsFixed(2),
        'mean_us': double.parse(meanUs.toStringAsFixed(2)),
        'p50_us': p50Us,
        'p95_us': p95Us,
        'p99_us': p99Us,
        'max_us': maxUs,
      };
}

_BenchStats _summarize(List<int> samples) {
  final sorted = samples.toList()..sort();
  final total = sorted.fold<int>(0, (a, b) => a + b);
  int pct(double p) {
    final idx = ((sorted.length - 1) * p).round().clamp(0, sorted.length - 1);
    return sorted[idx];
  }

  return _BenchStats(
    count: sorted.length,
    totalUs: total,
    meanUs: total / sorted.length,
    p50Us: pct(0.50),
    p95Us: pct(0.95),
    p99Us: pct(0.99),
    maxUs: sorted.last,
  );
}

class _BenchDriver implements LocalNotificationDriver {
  final Set<int> pending = {};
  @override
  Future<bool> permitted() async => true;
  @override
  Future<Set<int>> pendingIds() async => Set<int>.from(pending);
  @override
  Future<void> upsert(int id, String channel, String title, String body,
      DateTime utc, String payload) async {
    pending.add(id);
  }

  @override
  Future<void> cancel(int id) async {
    pending.remove(id);
  }
}

class _BenchExternalInventory implements ExternalNotificationInventory {
  @override
  List<IdRange> get reservedIdRanges =>
      const [IdRange(0, 12314), IdRange(800000, 899999)];

  @override
  Future<List<ExternalNotificationEntry>> activeEntries() async => [
        for (var i = 0; i < 10; i++)
          ExternalNotificationEntry(id: 800000 + i, source: 'challenge'),
      ];
}

class _BenchKv implements KeyValuePort {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async {
    data[key] = value;
  }
}

Future<void> main() async {
  final rssStart = ProcessInfo.currentRss;

  // 1. In-memory event processing (1,000 events)
  var now = DateTime.utc(2026, 12, 16, 4);
  final scheduler = FakeNotificationPort();
  final service = EngagementService(
      store: MemoryStore(),
      notifications: scheduler,
      clock: () => now,
      config: const EngagementConfig(enabled: true));
  await service.activate('benchmark');

  final eventSamples = <int>[];
  final sw = Stopwatch();
  for (var i = 0; i < 1000; i++) {
    sw
      ..reset()
      ..start();
    await service.record(EngagementEvent(
        id: 'synthetic:$i',
        accountId: 'benchmark',
        type: i % 5 == 0 ? EventType.mealLogged : EventType.appResumed,
        entityId: 'e$i',
        occurredAt: now));
    sw.stop();
    eventSamples.add(sw.elapsedMicroseconds);
    now = now.add(const Duration(seconds: 1));
  }
  final eventStats = _summarize(eventSamples);

  // 2. Rule evaluation + candidate selection (1,000 iterations)
  final rules = <EngagementRule>[
    HealthRule(),
    ChallengeRule(),
    WalletRule(),
    CartRecoveryRule(),
    CheckoutRecoveryRule(),
    PaymentRecoveryRule(),
    ComebackRule(),
    AppComebackRule(),
    MilestoneRule(),
  ];
  final ruleProfile = Profile('rule-bench')
    ..firstOpen = now.subtract(const Duration(days: 10))
    ..lastOpen = now.subtract(const Duration(days: 3))
    ..lastHealth = now.subtract(const Duration(days: 3));
  final snapshots = DomainSnapshots(
    health: Snapshot(
        'rule-bench',
        now,
        const HealthSnapshot(
            onboardingComplete: true,
            mealDue: true,
            steps: 9000,
            stepTarget: 10000)),
    challenges: Snapshot('rule-bench', now, [
      ChallengeSnapshot(
          id: 'ch-1',
          joinedAt: now.subtract(const Duration(days: 2)),
          started: false,
          completed: false,
          deadline: now.add(const Duration(days: 5)),
          streakDeadline: now.add(const Duration(hours: 6)))
    ]),
    wallet: Snapshot('rule-bench', now,
        const WalletSnapshot(redeemable: true, eligibilityId: 'rew-1')),
    commerce: Snapshot(
        'rule-bench',
        now,
        CommerceSnapshot(
            cartId: 'c1',
            cartRevision: 'r1',
            itemCount: 2,
            lastCartInteraction: now.subtract(const Duration(hours: 3)),
            payment: PaymentState.none,
            orderConfirmed: false,
            unresolvedSupport: false)),
  );
  const cfg = EngagementConfig(enabled: true);
  const cal = CalendarPolicy();
  final ruleSamples = <int>[];
  for (var i = 0; i < 1000; i++) {
    sw
      ..reset()
      ..start();
    final ctx = RuleContext(ruleProfile, now, cfg, cal, snapshots);
    final candidates = rules.expand((r) => r.evaluate(ctx)).toList();
    selectCandidates(candidates, ruleProfile, now, cfg, cal);
    sw.stop();
    ruleSamples.add(sw.elapsedMicroseconds);
  }
  final ruleStats = _summarize(ruleSamples);

  // 3 & 8. 365-day journey & persistent reads/writes via FilePort
  final tempDir = await Directory.systemTemp.createTemp('ht_bench_');
  try {
    final filePort = FilePort(tempDir);
    final fileStore = JsonStore(filePort);
    var journeyClock = DateTime.utc(2026, 1, 1, 4);
    final driver365 = _BenchDriver();
    final bridge365 = HealthTribeNotificationBridge(
      driver365,
      filePort,
      externalInventory: _BenchExternalInventory(),
      clock: () => journeyClock,
    );
    final svc365 = EngagementService(
        store: fileStore,
        notifications: bridge365,
        clock: () => journeyClock,
        config: const EngagementConfig(enabled: true));
    await svc365.activate('acct-365');

    for (var d = 0; d < 365; d++) {
      await svc365.record(EngagementEvent(
          id: 'open-$d',
          accountId: 'acct-365',
          type: EventType.appOpened,
          occurredAt: journeyClock));
      journeyClock = journeyClock.add(const Duration(minutes: 10));
      if (d % 2 == 0) {
        await svc365.record(EngagementEvent(
            id: 'meal-$d',
            accountId: 'acct-365',
            type: EventType.mealLogged,
            entityId: 'm-$d',
            occurredAt: journeyClock));
      }
      if (d % 10 == 0) {
        await svc365.refresh(DomainSnapshots(
            commerce: Snapshot(
                'acct-365',
                journeyClock,
                CommerceSnapshot(
                    cartId: 'c-$d',
                    cartRevision: 'r1',
                    itemCount: 1,
                    lastCartInteraction: journeyClock,
                    payment: PaymentState.none,
                    orderConfirmed: false,
                    unresolvedSupport: false))));
      }
      journeyClock = journeyClock.add(const Duration(days: 1));
    }

    final profileFileKey = fileStore.key('acct-365');
    final profileRaw = await filePort.read(profileFileKey);
    final profileBytes =
        profileRaw == null ? 0 : utf8.encode(profileRaw).length;
    final registryRaw =
        await filePort.read(HealthTribeNotificationBridge.registryKey);
    final registryBytes =
        registryRaw == null ? 0 : utf8.encode(registryRaw).length;

    final loadedProfile = (await fileStore.load('acct-365'))!;
    final writeSamples = <int>[];
    final readSamples = <int>[];
    for (var i = 0; i < 100; i++) {
      sw
        ..reset()
        ..start();
      await fileStore.save(loadedProfile);
      sw.stop();
      writeSamples.add(sw.elapsedMicroseconds);

      sw
        ..reset()
        ..start();
      await fileStore.load('acct-365');
      sw.stop();
      readSamples.add(sw.elapsedMicroseconds);
    }
    final writeStats = _summarize(writeSamples);
    final readStats = _summarize(readSamples);

    // 4. Cold profile restoration (100 activations from disk)
    final coldSamples = <int>[];
    for (var i = 0; i < 100; i++) {
      sw
        ..reset()
        ..start();
      final coldBridge = HealthTribeNotificationBridge(
        driver365,
        filePort,
        externalInventory: _BenchExternalInventory(),
        clock: () => journeyClock,
      );
      final coldSvc = EngagementService(
          store: JsonStore(filePort),
          notifications: coldBridge,
          clock: () => journeyClock,
          config: const EngagementConfig(enabled: true));
      await coldSvc.activate('acct-365');
      sw.stop();
      coldSamples.add(sw.elapsedMicroseconds);
    }
    final coldStats = _summarize(coldSamples);

    // 5. Notification reconciliation (100 runs with 10 valid + 10 orphans + 10 external)
    final recKv = _BenchKv();
    final recDriver = _BenchDriver();
    final recBridge = HealthTribeNotificationBridge(
      recDriver,
      recKv,
      externalInventory: _BenchExternalInventory(),
      clock: () => now,
    );
    final validKeys = <String>{};
    for (var i = 0; i < 10; i++) {
      final k = 'k:$i';
      validKeys.add(k);
      await recBridge.schedule(
          'rec-acct',
          Candidate(
              key: k,
              messageId: 'meal_due',
              domain: Domain.health,
              priority: 60,
              due: now.add(Duration(hours: i + 1)),
              expires: now.add(const Duration(days: 2)),
              route: RouteTarget.nutrition),
          'Meal',
          now.add(Duration(hours: i + 1)));
    }
    final recSamples = <int>[];
    for (var i = 0; i < 100; i++) {
      for (var o = 0; o < 10; o++) {
        recDriver.pending.add(905000 + o); // orphans
      }
      sw
        ..reset()
        ..start();
      await recBridge.reconcile(
          activeAccount: 'rec-acct', validKeys: validKeys, now: now);
      sw.stop();
      recSamples.add(sw.elapsedMicroseconds);
    }
    final recStats = _summarize(recSamples);

    // 6. Large event burst (4,000 events)
    var burstClock = DateTime.utc(2026, 12, 16, 4);
    final burstSvc = EngagementService(
        store: MemoryStore(),
        notifications: FakeNotificationPort(),
        clock: () => burstClock,
        config: const EngagementConfig(enabled: true));
    await burstSvc.activate('burst-acct');
    final burstSamples = <int>[];
    for (var i = 0; i < 4000; i++) {
      sw
        ..reset()
        ..start();
      await burstSvc.record(EngagementEvent(
          id: 'burst:$i',
          accountId: 'burst-acct',
          type: i % 10 == 0 ? EventType.mealLogged : EventType.appResumed,
          entityId: 'b$i',
          occurredAt: burstClock));
      sw.stop();
      burstSamples.add(sw.elapsedMicroseconds);
      burstClock = burstClock.add(const Duration(seconds: 5));
    }
    final burstStats = _summarize(burstSamples);

    // 7. Multiple account profiles (10 accounts, 50 events each + switch)
    final multiKv = _BenchKv();
    final multiSvc = EngagementService(
        store: JsonStore(multiKv),
        notifications: FakeNotificationPort(),
        clock: () => now,
        config: const EngagementConfig(enabled: true));
    final multiSamples = <int>[];
    for (var a = 0; a < 10; a++) {
      sw
        ..reset()
        ..start();
      await multiSvc.activate('multi-$a');
      for (var e = 0; e < 50; e++) {
        await multiSvc.record(EngagementEvent(
            id: 'm-$a-$e',
            accountId: 'multi-$a',
            type: EventType.appOpened,
            occurredAt: now));
      }
      sw.stop();
      multiSamples.add(sw.elapsedMicroseconds);
    }
    final multiStats = _summarize(multiSamples);

    final rssEnd = ProcessInfo.currentRss;
    final report = {
      'event_processing_1000_in_memory': eventStats.toJson(),
      'rule_evaluation_1000': ruleStats.toJson(),
      'file_store_write_100': writeStats.toJson(),
      'file_store_read_100': readStats.toJson(),
      'cold_profile_restoration_100': coldStats.toJson(),
      'notification_reconciliation_100': recStats.toJson(),
      'large_event_burst_4000': burstStats.toJson(),
      'multi_account_10x50': multiStats.toJson(),
      'storage_footprint_365_days_bytes': {
        'profile_json_bytes': profileBytes,
        'notification_registry_json_bytes': registryBytes,
        'total_bytes': profileBytes + registryBytes,
      },
      'memory_rss_bytes': {
        'start': rssStart,
        'end': rssEnd,
        'delta': rssEnd - rssStart,
      },
    };
    print(const JsonEncoder.withIndent('  ').convert(report));
  } finally {
    await tempDir.delete(recursive: true);
  }
}
