import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:test/test.dart';

void main() {
  const account = 'journey-user';
  late DateTime now;
  late MemoryStore store;
  late FakeNotificationPort scheduler;
  late EngagementService service;

  setUp(() async {
    now = DateTime.utc(2026, 1, 1, 4); // 09:30 IST
    store = MemoryStore();
    scheduler = FakeNotificationPort();
    service = EngagementService(
        store: store,
        notifications: scheduler,
        clock: () => now,
        config: const EngagementConfig(enabled: true));
    await service.activate(account);
  });

  test(
      'app comeback thresholds 2, 4, 7, 14, 30 days and mutual exclusion with health comeback',
      () async {
    await service.record(EngagementEvent(
        id: 'open-0',
        accountId: account,
        type: EventType.appOpened,
        occurredAt: now));

    final appKeys = scheduler.pending.values
        .where((n) => n.candidate.key.startsWith('app_comeback:'))
        .map((n) => n.candidate.key.split(':').last)
        .toList();
    expect(appKeys, containsAll(['2', '4', '7', '14', '30']));
    expect(
        scheduler.pending.values
            .any((n) => n.candidate.key.startsWith('comeback:')),
        isFalse);

    // Health activity switches ownership to health comeback and cancels app_comeback.
    now = now.add(const Duration(minutes: 15));
    await service.record(EngagementEvent(
        id: 'run-0',
        accountId: account,
        type: EventType.runCompleted,
        entityId: 'run-0',
        occurredAt: now));
    expect(
        scheduler.pending.values
            .any((n) => n.candidate.key.startsWith('app_comeback:')),
        isFalse);
    final healthNotice = scheduler.pending.values
        .where((n) => n.candidate.key.startsWith('comeback:'))
        .toList();
    expect(healthNotice.map((n) => n.candidate.key.split(':').last),
        containsAll(['2', '4', '7', '14', '30']));
    // Personalised return destination favors running.
    expect(healthNotice.first.candidate.route, RouteTarget.running);
  });

  test(
      'app return, welcome-back, health return, first confirmed activity, and 3-day consistency reinforcement',
      () async {
    await service.record(EngagementEvent(
        id: 'open-d0',
        accountId: account,
        type: EventType.appOpened,
        occurredAt: now));
    now = now.add(const Duration(minutes: 5));
    await service.record(EngagementEvent(
        id: 'meal-d0',
        accountId: account,
        type: EventType.mealLogged,
        entityId: 'm0',
        occurredAt: now));

    // User goes inactive for 10 days, then opens app on Day 10.
    now = now.add(const Duration(days: 10));
    await service.record(EngagementEvent(
        id: 'open-d10',
        accountId: account,
        type: EventType.appOpened,
        occurredAt: now));

    var state = await service.inspect();
    expect(state['appComebackAt'], now.toIso8601String());
    expect((state['profile'] as Map)['lifecycle'], 'reactivated');
    expect(
        scheduler.pending.values
            .any((n) => n.candidate.key.startsWith('welcome_back:')),
        isTrue);
    final welcomeNotice = scheduler.pending.values
        .firstWhere((n) => n.candidate.key.startsWith('welcome_back:'));
    expect(welcomeNotice.candidate.route, RouteTarget.nutrition);

    // User completes first confirmed health activity after inactivity ->
    // welcome_back is cancelled, healthComebackAt & firstActivityAfterInactivityAt set,
    // and consistency Day 2 nudge is scheduled.
    now = now.add(const Duration(minutes: 30));
    await service.record(EngagementEvent(
        id: 'meal-d10',
        accountId: account,
        type: EventType.mealLogged,
        entityId: 'm10',
        occurredAt: now));

    state = await service.inspect();
    expect(state['healthComebackAt'], now.toIso8601String());
    expect(state['firstActivityAfterInactivityAt'], now.toIso8601String());
    expect(
        scheduler.pending.values
            .any((n) => n.candidate.key.startsWith('welcome_back:')),
        isFalse);
    expect(
        scheduler.pending.values
            .any((n) => n.candidate.key.startsWith('comeback_consistency:')),
        isTrue);

    // Day 11: second active day.
    now = now.add(const Duration(days: 1));
    await service.record(EngagementEvent(
        id: 'meal-d11',
        accountId: account,
        type: EventType.mealLogged,
        entityId: 'm11',
        occurredAt: now));
    expect((await service.inspect())['consistencyCompletedAt'], isNull);

    // Day 12: third active day -> 3-day consistency reinforcement completed!
    now = now.add(const Duration(days: 1));
    await service.record(EngagementEvent(
        id: 'meal-d12',
        accountId: account,
        type: EventType.mealLogged,
        entityId: 'm12',
        occurredAt: now));
    state = await service.inspect();
    expect(state['consistencyCompletedAt'], now.toIso8601String());
    expect(
        scheduler.pending.values
            .any((n) => n.candidate.key.startsWith('comeback_reinforced:')),
        isTrue);
  });

  test(
      'historical activity import separates activity time from sync time, prevents resetting inactivity, and handles missing data',
      () async {
    final adapter = ActivityEvents();
    // Missing/malformed rows safely ignored.
    final imported = adapter.stepGoalHistory(
      account: account,
      syncedAt: now,
      target: 8000,
      rows: [
        {
          'date': '2025-12-20',
          'steps': 9000,
          'recorded_at': '2025-12-20T10:00:00Z'
        },
        {
          'date': '2025-12-21',
          'steps': null,
          'recorded_at': '2025-12-21T10:00:00Z'
        },
        {'date': null, 'steps': 10000, 'recorded_at': '2025-12-22T10:00:00Z'},
        {
          'date': '2025-12-22',
          'steps': 5000,
          'recorded_at': '2025-12-22T10:00:00Z'
        },
        {
          'date': '2025-12-23',
          'steps': 10000,
          'recorded_at': '2025-12-23T10:00:00Z',
          'sync_status': 'FAILED'
        },
        {
          'date': '2025-12-24',
          'steps': 12000,
          'recorded_at': '2026-02-01T10:00:00Z' // future relative to syncedAt!
        },
      ],
    );
    expect(imported.length, 1);
    expect(imported.single.occurredAt, DateTime.utc(2025, 12, 20, 10));
    expect(imported.single.syncedAt, now);
    expect(imported.single.historicalImport, isTrue);

    // Also test confirmedHistory missing-data handling.
    final histMeals = adapter.confirmedHistory(
      account: account,
      syncedAt: now,
      rows: [
        {
          'type': 'mealLogged',
          'entity_id': 'hm-1',
          'occurred_at': '2025-12-22T07:00:00Z',
          'acknowledged': true
        },
        {
          'type': 'mealLogged',
          'entity_id': 'hm-unack',
          'occurred_at': '2025-12-29T07:00:00Z',
          'acknowledged': false
        },
        {'type': 'unknown', 'entity_id': 'x', 'acknowledged': true},
      ],
    );
    expect(histMeals.length, 1);

    // Current live activity on Dec 31 (1 day ago).
    now = DateTime.utc(2026, 1, 1, 4);
    await service.record(EngagementEvent(
        id: 'live-d0',
        accountId: account,
        type: EventType.mealLogged,
        entityId: 'live-0',
        occurredAt: DateTime.utc(2025, 12, 31, 10)));
    // Import older historical events from Dec 20 & Dec 22 on Jan 1:
    // Must NOT reset lastHealth backward or trigger healthReturnAt!
    final count = await service.importHistorical([...imported, ...histMeals]);
    expect(count, 2);
    final state = await service.inspect();
    expect((state['profile'] as Map)['lastHealth'], '2025-12-31T10:00:00.000Z');
    expect(state['healthComebackAt'], isNull);

    // On a fresh profile with no live health yet, importing 12-day-old activity
    // sets lastHealth to 12 days ago (not syncedAt = now!), preserving dormancy.
    final freshSvc = EngagementService(
        store: MemoryStore(),
        notifications: FakeNotificationPort(),
        clock: () => now,
        config: const EngagementConfig(enabled: true));
    await freshSvc.activate('fresh-import');
    await freshSvc.importHistorical([
      EngagementEvent(
          id: 'old-1',
          accountId: 'fresh-import',
          type: EventType.stepGoalCompleted,
          occurredAt: now.subtract(const Duration(days: 12)),
          syncedAt: now,
          activityDay: '2025-12-20',
          historicalImport: true)
    ]);
    final freshState = await freshSvc.inspect();
    expect(freshState['healthRisk'], 'dormant');
    expect(freshState['healthComebackAt'], isNull);
  });

  test(
      '30-day, 90-day, and 365-day user journeys maintain bounded storage and accurate lifecycles',
      () async {
    // Day 0 open + meal.
    await service.record(EngagementEvent(
        id: 'd0-open',
        accountId: account,
        type: EventType.appOpened,
        occurredAt: now));
    now = now.add(const Duration(minutes: 5));
    await service.record(EngagementEvent(
        id: 'd0-meal',
        accountId: account,
        type: EventType.mealLogged,
        entityId: 'd0',
        occurredAt: now));

    // 30-day journey: 10 days active, 20 days dormant -> atRiskMonthly / dormant.
    for (var d = 1; d < 10; d++) {
      now = now.add(const Duration(days: 1));
      await service.record(EngagementEvent(
          id: 'd$d-open',
          accountId: account,
          type: EventType.appOpened,
          occurredAt: now));
      now = now.add(const Duration(minutes: 5));
      await service.record(EngagementEvent(
          id: 'd$d-meal',
          accountId: account,
          type: EventType.mealLogged,
          entityId: 'd$d',
          occurredAt: now));
    }
    now = now.add(const Duration(days: 20)); // Day 29 (20d inactive)
    await service.tick();
    var state = await service.inspect();
    expect((state['profile'] as Map)['lifecycle'], 'atRiskMonthly');
    expect(state['healthRisk'], 'dormant');

    // 90-day journey: advance to Day 60 (51d inactive -> dormant), return -> resurrected.
    now = now.add(const Duration(days: 31)); // Day 60
    await service.tick();
    state = await service.inspect();
    expect((state['profile'] as Map)['lifecycle'], 'dormant');
    expect(state['healthRisk'], 'inactive');

    await service.record(EngagementEvent(
        id: 'd60-return',
        accountId: account,
        type: EventType.appOpened,
        occurredAt: now));
    expect(((await service.inspect())['profile'] as Map)['lifecycle'],
        'resurrected');

    // Continue through Day 365 with alternating active days.
    for (var d = 61; d <= 365; d++) {
      now = now.add(const Duration(days: 1));
      if (d % 2 == 0) {
        await service.record(EngagementEvent(
            id: 'd$d-open',
            accountId: account,
            type: EventType.appOpened,
            occurredAt: now));
        now = now.add(const Duration(minutes: 5));
        await service.record(EngagementEvent(
            id: 'd$d-meal',
            accountId: account,
            type: EventType.mealLogged,
            entityId: 'd$d',
            occurredAt: now));
      } else {
        await service.tick();
      }
    }
    final finalProfile = (await service.inspect())['profile'] as Map;
    expect((finalProfile['eventIds'] as Map).length, lessThanOrEqualTo(62));
    expect((finalProfile['healthDays'] as Map).length, lessThanOrEqualTo(32));
    expect((finalProfile['elapsed'] as Map).length, lessThanOrEqualTo(100));
  });

  test(
      'notification fatigue reduces frequency after repeated unsuccessful attribution windows and respects quotas/cooldowns/preferences',
      () async {
    final fatiguedSvc = EngagementService(
        store: MemoryStore(),
        notifications: scheduler,
        clock: () => now,
        config: const EngagementConfig(
          enabled: true,
          dailyLimit: 2,
          fatigueAdaptationEnabled: true,
          fatigueUnattributedThreshold: 3,
          fatigueDailyLimit: 1,
          fatigueCooldown: Duration(days: 3),
          attributionWindow: Duration(hours: 12),
        ));
    await fatiguedSvc.activate(account);

    // Trigger 3 consecutive unattributed wallet reward notices across days.
    for (var i = 0; i < 3; i++) {
      await fatiguedSvc.refresh(DomainSnapshots(
          wallet: Snapshot(account, now,
              WalletSnapshot(redeemable: true, eligibilityId: 'rew-$i'))));
      expect(scheduler.pending.length, 1);
      // Advance 13 hours -> due elapsed and attribution window expired!
      now = now.add(const Duration(hours: 13));
      await fatiguedSvc.tick();
      now = now.add(const Duration(hours: 12));
    }

    final report = await fatiguedSvc.analyticsReport();
    expect(
        (report['notificationResponse']
            as Map)['unsuccessfulAttributionWindows'],
        3);
    expect(
        ((report['fatigue'] as Map)['consecutiveUnattributedByDomain']
            as Map)['wallet'],
        3);
    // Notice we never emit "delivered" or "ignored" counters.
    final counters =
        ((await fatiguedSvc.inspect())['profile'] as Map)['counters'] as Map;
    expect(
        counters.keys.any((k) => k.toString().contains('delivered')), isFalse);
    expect(counters.keys.any((k) => k.toString().contains('ignored')), isFalse);

    // Next wallet candidate during 3-day fatigue cooldown is suppressed!
    await fatiguedSvc.refresh(DomainSnapshots(
        wallet: Snapshot(
            account,
            now,
            const WalletSnapshot(
                redeemable: true, eligibilityId: 'rew-blocked'))));
    expect(scheduler.pending, isEmpty);
    expect((await fatiguedSvc.inspect())['suppressed'],
        containsPair('reward_available:rew-blocked', 'fatigue_cooldown'));

    // User maxDailyNotifications preference respected.
    now = now.add(const Duration(days: 4));
    await fatiguedSvc.setPreferences(
        const Preferences(enabled: true, maxDailyNotifications: 1));
    await fatiguedSvc.refresh(DomainSnapshots(
        health: Snapshot(
            account,
            now,
            const HealthSnapshot(
                mealDue: true,
                steps: 9000,
                stepTarget: 10000,
                stepDay: '2026-01-08'))));
    expect(scheduler.pending.length, lessThanOrEqualTo(1));
  });

  test(
      'observational attribution tracks all conversion domains and prevents double attribution',
      () async {
    // 1. Challenge engagement + Reward engagement + Cart/Checkout recovery.
    await service.refresh(DomainSnapshots(
        challenges: Snapshot(account, now, [
          ChallengeSnapshot(
              id: 'ch-1',
              joinedAt: now.subtract(const Duration(days: 1)),
              started: false,
              completed: false,
              deadline: now.add(const Duration(days: 5)))
        ]),
        wallet: Snapshot(account, now,
            const WalletSnapshot(redeemable: true, eligibilityId: 'rew-1'))));

    final chKey = scheduler.pending.values
        .firstWhere((n) => n.candidate.route == RouteTarget.challenge)
        .candidate
        .key;
    final rwKey = scheduler.pending.values
        .firstWhere((n) => n.candidate.route == RouteTarget.rewards)
        .candidate
        .key;

    await service.notificationOpened(account, chKey, RouteTarget.challenge);
    await service.notificationOpened(account, rwKey, RouteTarget.rewards);

    now = now.add(const Duration(minutes: 10));
    await service.record(EngagementEvent(
        id: 'ch-comp',
        accountId: account,
        type: EventType.challengeCompleted,
        entityId: 'ch-1',
        occurredAt: now));
    await service.record(EngagementEvent(
        id: 'rw-red',
        accountId: account,
        type: EventType.rewardRedeemed,
        entityId: 'rew-1',
        occurredAt: now));

    // Double attribution prevention across two opened cart interventions for same cart!
    now = now.add(const Duration(days: 1));
    await service.refresh(DomainSnapshots(
        commerce: Snapshot(
            account,
            now,
            CommerceSnapshot(
                cartId: 'cart-dup',
                cartRevision: 'r1',
                itemCount: 1,
                lastCartInteraction: now.subtract(const Duration(hours: 3)),
                payment: PaymentState.none,
                orderConfirmed: false,
                unresolvedSupport: false))));
    final cartKeys = scheduler.pending.values
        .where((n) => n.candidate.key.startsWith('cart_recovery:'))
        .map((n) => n.candidate.key)
        .toList();
    expect(cartKeys.length, greaterThanOrEqualTo(2));
    await service.notificationOpened(account, cartKeys[0], RouteTarget.cart);
    await service.notificationOpened(account, cartKeys[1], RouteTarget.cart);

    now = now.add(const Duration(minutes: 5));
    await service.record(EngagementEvent(
        id: 'order-once',
        accountId: account,
        type: EventType.orderConfirmed,
        entityId: 'cart-dup',
        occurredAt: now));

    final report = await service.analyticsReport();
    expect(report['attributionModel'],
        'observational_temporal_attribution_not_causal_impact');
    final conversions = report['conversions'] as Map<String, dynamic>;
    expect(conversions['challengeEngagements'], 1);
    expect(conversions['rewardEngagements'], 1);
    expect(conversions['confirmedOrdersAfterIntervention'], 1);
    expect(conversions['recoveredCarts'], 1);
  });
}
