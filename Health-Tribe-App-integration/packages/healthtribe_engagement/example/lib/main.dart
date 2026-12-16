// Developer-only standalone testing harness for `healthtribe_engagement`.
// NEVER integrate this application or any UI widgets from `example/` into
// the production Health Tribe Flutter application.
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:healthtribe_engagement_flutter/healthtribe_engagement_flutter.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

void main() => runApp(const MaterialApp(home: Console()));

class SandboxKvPort implements KeyValuePort {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async {
    data[key] = value;
  }
}

class SandboxNoticeRecord {
  final int id;
  final String channel;
  final String title;
  final String body;
  final DateTime utc;
  final String payload;
  const SandboxNoticeRecord({
    required this.id,
    required this.channel,
    required this.title,
    required this.body,
    required this.utc,
    required this.payload,
  });
}

class SandboxNotificationDriver implements LocalNotificationDriver {
  bool isPermitted = true;
  final Map<int, SandboxNoticeRecord> pending = {};
  final List<String> cancelledLog = [];

  @override
  Future<bool> permitted() async => isPermitted;

  @override
  Future<Set<int>> pendingIds() async => pending.keys.toSet();

  @override
  Future<void> upsert(
    int id,
    String channel,
    String title,
    String body,
    DateTime utc,
    String payload,
  ) async {
    if (!isPermitted) {
      throw StateError('Simulated permission denied');
    }
    pending[id] = SandboxNoticeRecord(
      id: id,
      channel: channel,
      title: title,
      body: body,
      utc: utc,
      payload: payload,
    );
  }

  @override
  Future<void> cancel(int id) async {
    final removed = pending.remove(id);
    if (removed != null) {
      cancelledLog.add('id=$id ${removed.payload}');
      if (cancelledLog.length > 50) {
        cancelledLog.removeAt(0);
      }
    }
  }
}

class SandboxExternalInventory implements ExternalNotificationInventory {
  @override
  List<IdRange> get reservedIdRanges => const [
    IdRange(0, 12314),
    IdRange(800000, 899999),
  ];

  @override
  Future<List<ExternalNotificationEntry>> activeEntries() async => const [
    ExternalNotificationEntry(
      id: 12161,
      source: 'meal_reminder',
      channel: 'health_tribe_meal_reminders',
    ),
    ExternalNotificationEntry(
      id: 800001,
      source: 'challenge_reminder',
      channel: 'health_tribe_challenge_reminders',
    ),
  ];
}

class SandboxActionPort implements ActionPort {
  final String? Function() currentAccount;
  final List<String> log = [];
  SandboxActionPort(this.currentAccount);

  @override
  Future<bool> open(
    String accountId,
    RouteTarget target, {
    String? entityId,
  }) async {
    if (currentAccount() != accountId) {
      return false;
    }
    log.add('opened:$accountId:${target.name}:${entityId ?? '-'}');
    return true;
  }
}

class Console extends StatefulWidget {
  const Console({super.key});
  @override
  State<Console> createState() => _ConsoleState();
}

class _ConsoleState extends State<Console> {
  DateTime now = DateTime.utc(2026, 12, 16, 4);
  String account = 'fixture-a';
  int sequence = 0;
  bool busy = true;
  bool suppressUnknownSupport = true;
  bool openSupportCase = false;
  bool nativeSmokeMode = false;
  String nativeStatus =
      'Fake scheduling active (default). Native OS delivery disabled.';
  String statusBanner = 'Ready';
  Map<String, dynamic> latestInspect = const {};
  DomainSnapshots latestSimulatedSnapshots = const DomainSnapshots();

  final kvPort = SandboxKvPort();
  final fakeDriver = SandboxNotificationDriver();
  final externalInventory = SandboxExternalInventory();
  late final SandboxActionPort actions = SandboxActionPort(() => account);
  late HealthTribeNotificationBridge bridge;
  late EngagementService engine;

  @override
  void initState() {
    super.initState();
    _initEngine();
    run(() => engine.activate(account), note: 'Activated $account');
  }

  void _initEngine() {
    bridge = HealthTribeNotificationBridge(
      fakeDriver,
      kvPort,
      externalInventory: externalInventory,
      clock: () => now,
    );
    engine = EngagementService(
      store: JsonStore(kvPort),
      notifications: bridge,
      clock: () => now,
      config: EngagementConfig(
        enabled: true,
        suppressCommerceOnUnknownSupport: suppressUnknownSupport,
      ),
    );
  }

  Future<void> run(Future<void> Function() f, {String? note}) async {
    if (mounted) {
      setState(() => busy = true);
    }
    try {
      await f();
      latestInspect = await engine.inspect();
      if (note != null) {
        statusBanner = note;
      }
    } catch (e) {
      statusBanner = 'Error: $e';
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> simulateProcessRestart() => run(() async {
    _initEngine();
    await engine.activate(account);
  }, note: 'Simulated process restart & reconciled persisted registry');

  Future<void> recordEvent(EventType type, {String? entityId}) => engine.record(
    EngagementEvent(
      id: 'fixture-${sequence++}',
      accountId: account,
      type: type,
      entityId: entityId,
      occurredAt: now,
    ),
  );

  Future<void> advanceClock(Duration delta) async {
    now = now.add(delta);
    await engine.tick();
  }

  Future<void> observeCart({
    required bool userInteraction,
    String hash = 'q-1',
    List<Map<String, dynamic>>? lines,
    CheckoutWire? checkout,
    bool checkoutLookupSucceeded = true,
    bool verifiedFailed = false,
    bool orderConfirmed = false,
  }) async {
    final wire = CartWire.parse({
      'quote_hash': hash,
      'lines':
          lines ??
          [
            {'listing_id': 'sku-protein', 'quantity': 2},
          ],
    });
    final snap = await CartObserver(kvPort).observe(
      account: account,
      now: now,
      cart: wire,
      userInteraction: userInteraction,
      checkoutLookupSucceeded: checkoutLookupSucceeded,
      checkout: checkout,
      unresolvedSupport: openSupportCase,
      verifiedFailed: verifiedFailed,
      orderConfirmed: orderConfirmed,
    );
    final commerceSnap = Snapshot(account, now, snap);
    latestSimulatedSnapshots = DomainSnapshots(
      health: latestSimulatedSnapshots.health,
      challenges: latestSimulatedSnapshots.challenges,
      wallet: latestSimulatedSnapshots.wallet,
      commerce: commerceSnap,
    );
    await engine.refresh(DomainSnapshots(commerce: commerceSnap));
  }

  Future<void> runNativeSmokeTest() async {
    if (!nativeSmokeMode) {
      setState(() {
        nativeStatus =
            'Enable Native Smoke-Test Mode first to run an explicit OS check.';
      });
      return;
    }
    try {
      tzdata.initializeTimeZones();
      final plugin = FlutterLocalNotificationsPlugin();
      final driver = FlutterLocalNotificationDriver(
        plugin: plugin,
        location: tz.UTC,
        permissionCheck: () async => true,
      );
      if (!driver.supported) {
        setState(() {
          nativeStatus =
              'Native delivery NOT executed: current target ($defaultTargetPlatform, kIsWeb=$kIsWeb) is not a supported Android/iOS device or simulator.';
        });
        return;
      }
      final nativeBridge = HealthTribeNotificationBridge(
        driver,
        kvPort,
        externalInventory: externalInventory,
      );
      final candidate = Candidate(
        key: 'native_smoke:${DateTime.now().millisecondsSinceEpoch}',
        messageId: 'meal_due',
        domain: Domain.health,
        priority: 60,
        due: DateTime.now().toUtc().add(const Duration(seconds: 5)),
        expires: DateTime.now().toUtc().add(const Duration(minutes: 5)),
        route: RouteTarget.nutrition,
      );
      await nativeBridge.schedule(
        account,
        candidate,
        messageFor(candidate.messageId),
        candidate.due,
      );
      setState(() {
        nativeStatus =
            'Native smoke test scheduled via plugin (${candidate.key}). Verify visual delivery on device.';
      });
    } catch (e) {
      setState(() {
        nativeStatus =
            'Native smoke test could not run (plugin uninitialized or platform unsupported): $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile =
        (latestInspect['profile'] as Map<String, dynamic>?) ?? const {};
    final scheduledMap =
        (profile['scheduled'] as Map<String, dynamic>?) ?? const {};
    final suppressedMap =
        (latestInspect['suppressed'] as Map<String, dynamic>?) ?? const {};
    final cancellationHistory =
        (latestInspect['cancellationHistory'] as List?) ?? const [];
    final analytics =
        (latestInspect['analytics'] as Map<String, dynamic>?) ?? const {};

    return Scaffold(
      appBar: AppBar(title: const Text('Health Tribe Engagement Sandbox v0.4')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Account: $account  |  Fake Clock: ${now.toIso8601String()}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Lifecycle: ${profile['lifecycle'] ?? 'unknown'}  •  App Risk: ${latestInspect['appRisk'] ?? 'unknown'}  •  Health Risk: ${latestInspect['healthRisk'] ?? 'unknown'}  •  Cart: ${latestInspect['cartState'] ?? 'unknown'}',
                    ),
                    const SizedBox(height: 4),
                    Text('Status: $statusBanner'),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _sectionTitle('1. Accounts & Persistence Restart'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final id in ['fixture-a', 'fixture-b', 'fixture-c'])
                      ChoiceChip(
                        label: Text(id),
                        selected: account == id,
                        onSelected: busy
                            ? null
                            : (_) => run(() async {
                                account = id;
                                await engine.activate(account);
                              }, note: 'Switched to $id'),
                      ),
                    ElevatedButton(
                      onPressed: busy ? null : simulateProcessRestart,
                      child: const Text('Simulate Process Restart'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(() async {
                              await engine.reconcile();
                            }, note: 'Reconciled notification registry'),
                      child: const Text('Reconcile Registry'),
                    ),
                  ],
                ),
                _sectionTitle('2. Fake Clock Advancement & Inactivity'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final step in const [
                      ('Tick', Duration.zero),
                      ('+1h', Duration(hours: 1)),
                      ('+2h', Duration(hours: 2)),
                      ('+1d', Duration(days: 1)),
                      ('+2d', Duration(days: 2)),
                      ('+4d', Duration(days: 4)),
                      ('+7d', Duration(days: 7)),
                      ('+14d', Duration(days: 14)),
                      ('+30d', Duration(days: 30)),
                    ])
                      OutlinedButton(
                        onPressed: busy
                            ? null
                            : () => run(
                                () => advanceClock(step.$2),
                                note: 'Advanced clock ${step.$1}',
                              ),
                        child: Text(step.$1),
                      ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => advanceClock(const Duration(days: 3)),
                              note: 'Simulated 3d app & health inactivity',
                            ),
                      child: const Text('Simulate 3d Inactivity'),
                    ),
                  ],
                ),
                _sectionTitle('3. Health Activities, Comeback & Challenges'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => recordEvent(EventType.appOpened),
                              note: 'Recorded appOpened',
                            ),
                      child: const Text('App Opened'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => recordEvent(
                                EventType.mealLogged,
                                entityId: 'meal-$sequence',
                              ),
                              note: 'Logged meal',
                            ),
                      child: const Text('Meal Logged'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => recordEvent(
                                EventType.stepGoalCompleted,
                                entityId: 'steps-$sequence',
                              ),
                              note: 'Completed step goal',
                            ),
                      child: const Text('Step Goal'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => recordEvent(
                                EventType.runCompleted,
                                entityId: 'run-$sequence',
                              ),
                              note: 'Completed run',
                            ),
                      child: const Text('Run Completed'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => recordEvent(
                                EventType.workoutCompleted,
                                entityId: 'wo-$sequence',
                              ),
                              note: 'Completed workout',
                            ),
                      child: const Text('Workout'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(() async {
                              final past = now.subtract(
                                const Duration(days: 10),
                              );
                              final dayStr = const CalendarPolicy().day(past);
                              final rows = [
                                {
                                  'date': dayStr,
                                  'steps': 9500,
                                  'recorded_at': past.toIso8601String(),
                                  'success': true,
                                  'sync_status': 'SYNCED',
                                },
                              ];
                              final events = ActivityEvents().stepGoalHistory(
                                account: account,
                                rows: rows,
                                syncedAt: now,
                                target: 8000,
                              );
                              await engine.importHistorical(events);
                            }, note: 'Imported -10d historical step goal'),
                      child: const Text('Import -10d History'),
                    ),
                    ElevatedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () async {
                                final profile =
                                    (latestInspect['profile']
                                        as Map<String, dynamic>?) ??
                                    const {};
                                if (profile['lastHealth'] == null) {
                                  await recordEvent(EventType.appOpened);
                                  await recordEvent(
                                    EventType.mealLogged,
                                    entityId: 'cb-base',
                                  );
                                }
                                await advanceClock(const Duration(days: 10));
                                await recordEvent(EventType.appOpened);
                                await recordEvent(
                                  EventType.mealLogged,
                                  entityId: 'cb-1',
                                );
                                await advanceClock(const Duration(days: 1));
                                await recordEvent(
                                  EventType.mealLogged,
                                  entityId: 'cb-2',
                                );
                                await advanceClock(const Duration(days: 1));
                                await recordEvent(
                                  EventType.mealLogged,
                                  entityId: 'cb-3',
                                );
                              },
                              note:
                                  'Simulated 10d gap -> 3-day comeback success',
                            ),
                      child: const Text('Simulate Comeback Success (3d)'),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => engine.refresh(
                                DomainSnapshots(
                                  challenges: Snapshot(account, now, [
                                    ChallengeSnapshot(
                                      id: 'ch-official',
                                      joinedAt: now.subtract(
                                        const Duration(days: 1),
                                      ),
                                      started: false,
                                      completed: false,
                                      deadline: now.add(
                                        const Duration(days: 4),
                                      ),
                                      streakDeadline: now.add(
                                        const Duration(hours: 6),
                                      ),
                                    ),
                                  ]),
                                ),
                              ),
                              note: 'Refreshed active challenge + streak risk',
                            ),
                      child: const Text('Challenge + Streak Risk'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => recordEvent(
                                EventType.challengeCompleted,
                                entityId: 'ch-official',
                              ),
                              note: 'Completed challenge',
                            ),
                      child: const Text('Challenge Completed'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(() {
                              final walletSnap = Snapshot(
                                account,
                                now,
                                const WalletSnapshot(
                                  redeemable: true,
                                  eligibilityId: 'reward-1',
                                ),
                              );
                              latestSimulatedSnapshots = DomainSnapshots(
                                health: latestSimulatedSnapshots.health,
                                challenges: latestSimulatedSnapshots.challenges,
                                wallet: walletSnap,
                                commerce: latestSimulatedSnapshots.commerce,
                              );
                              return engine.refresh(
                                DomainSnapshots(wallet: walletSnap),
                              );
                            }, note: 'Refreshed reward eligibility'),
                      child: const Text('Reward Available'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => recordEvent(
                                EventType.rewardRedeemed,
                                entityId: 'reward-1',
                              ),
                              note: 'Redeemed reward',
                            ),
                      child: const Text('Reward Redeemed'),
                    ),
                  ],
                ),
                _sectionTitle('4. Cart, Checkout, Payment & Support States'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => observeCart(
                                userInteraction: true,
                                hash: 'q-user',
                              ),
                              note: 'Cart user interaction',
                            ),
                      child: const Text('Cart Interaction'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => observeCart(
                                userInteraction: false,
                                hash: 'q-repriced',
                              ),
                              note: 'Cart repriced (background)',
                            ),
                      child: const Text('Cart Reprice (Bg)'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => observeCart(
                                userInteraction: true,
                                lines: const [],
                              ),
                              note: 'Emptied cart',
                            ),
                      child: const Text('Empty Cart'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => observeCart(
                                userInteraction: true,
                                checkout: CheckoutWire(
                                  'chk-1',
                                  null,
                                  now.add(const Duration(hours: 1)),
                                  PaymentState.none,
                                  true,
                                ),
                              ),
                              note: 'Checkout started (1h expiry)',
                            ),
                      child: const Text('Checkout (1h)'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => observeCart(
                                userInteraction: true,
                                checkout: CheckoutWire(
                                  'chk-1',
                                  null,
                                  now.add(const Duration(hours: 1)),
                                  PaymentState.pending,
                                  true,
                                  paymentOrderId: 'pay-1',
                                ),
                              ),
                              note: 'Payment pending',
                            ),
                      child: const Text('Payment Pending'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => observeCart(
                                userInteraction: false,
                                verifiedFailed: true,
                                checkout: CheckoutWire(
                                  'chk-1',
                                  null,
                                  now.add(const Duration(hours: 1)),
                                  PaymentState.failed,
                                  true,
                                  paymentOrderId: 'pay-1',
                                ),
                              ),
                              note: 'Payment failed',
                            ),
                      child: const Text('Payment Failed'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => observeCart(
                                userInteraction: false,
                                checkoutLookupSucceeded: false,
                              ),
                              note: 'Payment unknown / offline',
                            ),
                      child: const Text('Payment Unknown'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => recordEvent(
                                EventType.orderConfirmed,
                                entityId: 'chk-1',
                              ),
                              note: 'Order confirmed',
                            ),
                      child: const Text('Order Confirmed'),
                    ),
                    FilterChip(
                      label: const Text('Unresolved Support Case'),
                      selected: openSupportCase,
                      onSelected: busy
                          ? null
                          : (v) => setState(() => openSupportCase = v),
                    ),
                  ],
                ),
                _sectionTitle('5. Notification Preferences & Permissions'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => engine.setPreferences(
                                const Preferences(enabled: false),
                              ),
                              note: 'Opted out globally',
                            ),
                      child: const Text('Opt Out'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => engine.setPreferences(const Preferences()),
                              note: 'Opted in',
                            ),
                      child: const Text('Opt In'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => engine.setPreferences(
                                Preferences(
                                  pausedUntil: now.add(const Duration(days: 3)),
                                ),
                              ),
                              note: 'Paused 3 days',
                            ),
                      child: const Text('Pause 3d'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () => engine.setPreferences(
                                const Preferences(muted: {Domain.commerce}),
                              ),
                              note: 'Muted commerce',
                            ),
                      child: const Text('Mute Commerce'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(
                              () async {
                                fakeDriver.isPermitted =
                                    !fakeDriver.isPermitted;
                                await engine.tick();
                              },
                              note:
                                  'Permission toggled to ${!fakeDriver.isPermitted}',
                            ),
                      child: Text(
                        fakeDriver.isPermitted
                            ? 'Revoke Permission'
                            : 'Grant Permission',
                      ),
                    ),
                  ],
                ),
                _sectionTitle(
                  '6. Native Notification Smoke-Test Mode (Opt-In Only)',
                ),
                SwitchListTile(
                  title: const Text(
                    'Enable Native Notification Smoke-Test Mode',
                  ),
                  subtitle: Text(nativeStatus),
                  value: nativeSmokeMode,
                  onChanged: (v) => setState(() {
                    nativeSmokeMode = v;
                    nativeStatus = v
                        ? 'Native smoke-test mode armed. Fake scheduling still powers sandbox rules.'
                        : 'Fake scheduling active (default). Native OS delivery disabled.';
                  }),
                ),
                if (nativeSmokeMode)
                  ElevatedButton(
                    onPressed: runNativeSmokeTest,
                    child: const Text('Run Native Smoke Test (+5s)'),
                  ),
                _sectionTitle(
                  '7. Scheduled & Cancelled Notifications Inspector',
                ),
                Text(
                  'Fake Driver Pending (${fakeDriver.pending.length}) • Scheduled in Profile (${scheduledMap.length}) • External Reserved IDs: 12161 (meal), 800001 (challenge)',
                ),
                for (final entry in scheduledMap.entries)
                  Builder(
                    builder: (_) {
                      final item = Map<String, dynamic>.from(
                        entry.value as Map,
                      );
                      return ListTile(
                        dense: true,
                        title: Text('${entry.key} (${item['route']})'),
                        subtitle: Text(
                          'Due: ${item['due']}  •  Msg: ${messageFor(item['messageId'] as String)}',
                        ),
                        trailing: TextButton(
                          onPressed: busy
                              ? null
                              : () => run(() async {
                                  final route = RouteTarget.values.byName(
                                    item['route'] as String,
                                  );
                                  final ok = await engine.dispatchNotification(
                                    account,
                                    entry.key,
                                    route,
                                    actions,
                                    revalidate: () async =>
                                        latestSimulatedSnapshots,
                                  );
                                  if (!ok) {
                                    throw StateError(
                                      'Revalidation blocked navigation for ${entry.key}',
                                    );
                                  }
                                }, note: 'Opened & dispatched ${entry.key}'),
                          child: const Text('Open'),
                        ),
                      );
                    },
                  ),
                const SizedBox(height: 8),
                Text('Suppressed: ${jsonEncode(suppressedMap)}'),
                Text(
                  'Cancelled / Expired Log (${fakeDriver.cancelledLog.length} driver, ${cancellationHistory.length} service):',
                ),
                SelectableText(
                  const JsonEncoder.withIndent('  ').convert({
                    'driverCancelled': fakeDriver.cancelledLog,
                    'serviceCancelled': cancellationHistory,
                    'analytics': analytics,
                    'actionLog': actions.log,
                  }),
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String title) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 6),
    child: Text(
      title,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
    ),
  );
}
