import 'dart:convert';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/models/meal_reminder_settings.dart';
import 'package:health_tribe_app/core/models/reminder_preferences.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_coordinator.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_kv_store.dart';
import 'package:health_tribe_app/core/services/engagement/host_external_notification_inventory.dart';
import 'package:health_tribe_app/core/services/engagement/host_read_adapters.dart';
import 'package:health_tribe_app/core/services/engagement/host_reward_context.dart';
import 'package:health_tribe_app/core/services/notification_action_coordinator.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

class _FakeDriver implements LocalNotificationDriver {
  bool permission = true;
  final Map<int, ({String title, String body, DateTime utc, String payload})>
      scheduled = {};
  final List<int> cancelledIds = [];

  @override
  Future<void> cancel(int id) async {
    cancelledIds.add(id);
    scheduled.remove(id);
  }

  @override
  Future<Set<int>> pendingIds() async => scheduled.keys.toSet();

  @override
  Future<bool> permitted() async => permission;

  @override
  Future<void> upsert(
    int id,
    String channel,
    String title,
    String body,
    DateTime utc,
    String payload,
  ) async {
    if (!permission) throw StateError('Permission revoked');
    scheduled[id] = (title: title, body: body, utc: utc, payload: payload);
  }
}

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    tz.initializeTimeZones();
  });

  const userA = '11111111-1111-4111-8111-111111111111';
  const userB = '22222222-2222-4222-8222-222222222222';

  group('I5 & I7 Notification Hardening, Coexistence & Revalidation', () {
    test('Disjoint ID ranges protect meal [0..20000] + 999999 and challenge [800000..899999] reminders', () async {
      final driver = _FakeDriver();
      final kv = MemoryEngagementKvStore();
      var now = DateTime.utc(2026, 12, 16, 9, 0);

      // External pending meal & challenge notifications already scheduled by host services
      final externalPending = [
        const PendingNotificationRequest(
          12161,
          'Snap your breakfast',
          'Breakfast',
          '{"action":"open_meal_logger","mealType":"breakfast","date":"2026-12-16"}',
        ),
        const PendingNotificationRequest(
          800101,
          'Step Challenge',
          'Keep going',
          '{"action":"open_challenge","challengeId":"c1"}',
        ),
      ];

      final inventory = HostExternalNotificationInventory(
        pendingFetcher: () async => externalPending,
        mealSettingsLoader: () async => const MealReminderSettings(
          masterEnabled: true,
          breakfastEnabled: true,
          breakfastHour: 10,
          breakfastMinute: 0,
          lunchEnabled: true,
          lunchHour: 14,
          lunchMinute: 0,
          dinnerEnabled: true,
          dinnerHour: 20,
          dinnerMinute: 0,
          timezone: 'UTC',
        ),
        challengePreferencesLoader: () async => const ReminderPreferences(
          dailyReminderEnabled: true,
          dailyReminderTime: '11:30',
          inactivityNudgeEnabled: true,
          inactivityNudgeDays: 3,
          milestoneReminderEnabled: true,
          deadlineReminderEnabled: true,
          timezone: 'UTC',
        ),
        clock: () => now,
      );

      final bridge = HealthTribeNotificationBridge(
        driver,
        kv,
        firstId: HostExternalNotificationInventory.engagementFirstId,
        lastId: HostExternalNotificationInventory.engagementLastId,
        maxPending: 60,
        externalInventory: inventory,
        clock: () => now,
      );

      final extEntries = await inventory.activeEntries();
      expect(extEntries.length, 2);
      expect(extEntries.first.scheduledAt, isNotNull);

      final coord = EngagementCoordinator.instance;
      await coord.configureForTestHarness(
        kvStore: kv,
        notifications: bridge,
        externalInventory: inventory,
        clock: () => now,
        enabled: true,
        liveBackendVerified: false,
      );
      await coord.onAuthenticated(userA);
      await coord.recordDomainEvent(
        id: 'onb-start',
        type: EventType.onboardingStarted,
        occurredAt: now,
      );
      now = now.add(const Duration(hours: 1));
      await coord.refreshSnapshots(
        (acc, t) => DomainSnapshots(
          health: Snapshot<HealthSnapshot>(
            acc,
            t,
            const HealthSnapshot(onboardingComplete: false),
          ),
        ),
      );
      await coord.tick();

      // Any scheduled notification IDs MUST remain strictly inside [900000..999000],
      // never cancelling or overwriting 12161 or 800101.
      for (final id in driver.scheduled.keys) {
        expect(id, greaterThanOrEqualTo(900000));
        expect(id, lessThanOrEqualTo(999000));
      }
      expect(driver.cancelledIds.contains(12161), isFalse);
      expect(driver.cancelledIds.contains(800101), isFalse);
    });

    test('Mandatory commerce/reward notification revalidation fails closed on missing, stale, or mismatched snapshots', () async {
      final driver = _FakeDriver();
      final kv = MemoryEngagementKvStore();
      var now = DateTime.utc(2026, 12, 16, 10, 0);
      final openedRoutes = <String>[];

      final bridge = HealthTribeNotificationBridge(
        driver,
        kv,
        firstId: 900000,
        lastId: 999000,
        clock: () => now,
      );

      final coord = EngagementCoordinator.instance;
      await coord.configureForTestHarness(
        kvStore: kv,
        notifications: bridge,
        clock: () => now,
        enabled: true,
        liveBackendVerified: true,
        navigationAdapter: HealthTribeNavigationAdapter(
          currentAccount: () => coord.activeAccountId,
          openVerified: (dest, acc, entity) async {
            openedRoutes.add('${dest.name}:$acc:$entity');
            return true;
          },
        ),
      );

      await coord.onAuthenticated(userA);
      await coord.observeCommerceState(
        cart: const CartWire(2, 'q1', 'sku1:2'),
        userInteraction: true,
        checkoutLookupSucceeded: true,
        supportStatus: SupportStatus.unavailable,
        triggerEvent: EventType.cartUpdated,
      );
      now = now.add(const Duration(hours: 2, minutes: 5));
      await coord.tick();

      expect(driver.scheduled, isNotEmpty);
      final firstPayload =
          jsonDecode(driver.scheduled.values.first.payload) as Map<String, dynamic>;
      final scheduledKey = firstPayload['key'] as String;

      // 1. Missing revalidation -> FAIL CLOSED
      final failedNull = await coord.handleNotificationTap(
        accountId: userA,
        key: scheduledKey,
        routeName: RouteTarget.cart.name,
        revalidateOverride: () async => null,
      );
      expect(failedNull, isFalse);
      expect(openedRoutes, isEmpty);

      // 2. Stale snapshot (>24h old) -> FAIL CLOSED
      final failedStale = await coord.handleNotificationTap(
        accountId: userA,
        key: scheduledKey,
        routeName: RouteTarget.cart.name,
        revalidateOverride: () async => DomainSnapshots(
          commerce: Snapshot<CommerceSnapshot>(
            userA,
            now.subtract(const Duration(hours: 30)),
            const CommerceSnapshot(
              itemCount: 2,
              payment: PaymentState.none,
              supportStatus: SupportStatus.unavailable,
            ),
          ),
        ),
      );
      expect(failedStale, isFalse);
      expect(openedRoutes, isEmpty);

      // 3. Cross-account mismatch -> FAIL CLOSED
      final failedCrossAccount = await coord.handleNotificationTap(
        accountId: userB,
        key: scheduledKey,
        routeName: RouteTarget.cart.name,
        revalidateOverride: () async => DomainSnapshots(
          commerce: Snapshot<CommerceSnapshot>(
            userB,
            now,
            const CommerceSnapshot(
              itemCount: 2,
              payment: PaymentState.none,
              supportStatus: SupportStatus.clear,
            ),
          ),
        ),
      );
      expect(failedCrossAccount, isFalse);
      expect(openedRoutes, isEmpty);

      // 4. Fresh snapshot with SupportStatus.unavailable -> ALLOWED under neutral policy!
      final openedNeutral = await coord.handleNotificationTap(
        accountId: userA,
        key: scheduledKey,
        routeName: RouteTarget.cart.name,
        revalidateOverride: () async => DomainSnapshots(
          commerce: Snapshot<CommerceSnapshot>(
            userA,
            now,
            CommerceSnapshot(
              cartId: 'local-cart',
              cartRevision: '1',
              itemCount: 2,
              lastCartInteraction: now.subtract(const Duration(hours: 2, minutes: 5)),
              payment: PaymentState.none,
              orderConfirmed: false,
              supportStatus: SupportStatus.unavailable,
            ),
          ),
        ),
      );
      expect(openedNeutral, isTrue);
      expect(openedRoutes.single, startsWith('commerceCart:$userA'));
    });

    test('Account logout & permission revocation cancel engagement notifications cleanly', () async {
      final driver = _FakeDriver();
      final kv = MemoryEngagementKvStore();
      var now = DateTime.utc(2026, 12, 16, 10, 0);

      final bridge = HealthTribeNotificationBridge(
        driver,
        kv,
        firstId: 900000,
        lastId: 999000,
        clock: () => now,
      );

      final coord = EngagementCoordinator.instance;
      await coord.configureForTestHarness(
        kvStore: kv,
        notifications: bridge,
        clock: () => now,
        enabled: true,
      );
      await coord.onAuthenticated(userA);
      await coord.observeCommerceState(
        cart: const CartWire(1, 'q1', 'sku1:1'),
        userInteraction: true,
        checkoutLookupSucceeded: true,
        triggerEvent: EventType.cartUpdated,
      );
      now = now.add(const Duration(hours: 2, minutes: 5));
      await coord.tick();
      expect(driver.scheduled, isNotEmpty);

      // Logout cancels engagement-owned notifications
      await coord.onLoggedOut(previousAccountId: userA);
      expect(driver.scheduled, isEmpty);

      // Engagement local tap during unauthenticated state is cleanly rejected
      NotificationActionCoordinator.setAuthState(isAuthenticated: false);
      final denied = await coord.handleNotificationTap(
        accountId: userA,
        key: 'cart_abandoned_2',
        routeName: RouteTarget.cart.name,
      );
      expect(denied, isFalse);
    });

    test('INT-05: Category-specific notification preferences mute disabled domains cleanly', () async {
      final driver = _FakeDriver();
      final kv = MemoryEngagementKvStore();
      final now = DateTime.utc(2026, 12, 16, 10, 0);

      final bridge = HealthTribeNotificationBridge(
        driver,
        kv,
        firstId: 900000,
        lastId: 999000,
        clock: () => now,
      );

      final coord = EngagementCoordinator.instance;
      await coord.configureForTestHarness(
        kvStore: kv,
        notifications: bridge,
        clock: () => now,
        enabled: true,
        prefsLoader: () async => const ReminderPreferences(
          dailyReminderEnabled: false,
          dailyReminderTime: '09:00',
          inactivityNudgeEnabled: false,
          inactivityNudgeDays: 3,
          milestoneReminderEnabled: true,
          deadlineReminderEnabled: false,
          timezone: 'UTC',
        ),
        mealSettingsLoader: () async => const MealReminderSettings(
          masterEnabled: false,
          breakfastEnabled: false,
          breakfastHour: 8,
          breakfastMinute: 30,
          lunchEnabled: false,
          lunchHour: 13,
          lunchMinute: 30,
          dinnerEnabled: false,
          dinnerHour: 20,
          dinnerMinute: 30,
          timezone: 'UTC',
        ),
      );
      await coord.onAuthenticated(userA);
      final inspected = await coord.inspect();
      final prefsJson =
          (inspected?['profile'] as Map<String, dynamic>)['preferences']
              as Map<String, dynamic>;
      final muted = Set<String>.from(prefsJson['muted'] as List);
      expect(prefsJson['enabled'], isTrue);
      expect(muted, containsAll(['comeback', 'challenge', 'health']));
      expect(muted, isNot(contains('wallet')));

      // Turning off all preferences disables engagement scheduling completely.
      await coord.syncPreferences(
        const ReminderPreferences(
          dailyReminderEnabled: false,
          dailyReminderTime: '09:00',
          inactivityNudgeEnabled: false,
          inactivityNudgeDays: 3,
          milestoneReminderEnabled: false,
          deadlineReminderEnabled: false,
          timezone: 'UTC',
        ),
        mealSettings: const MealReminderSettings(
          masterEnabled: false,
          breakfastEnabled: false,
          breakfastHour: 8,
          breakfastMinute: 30,
          lunchEnabled: false,
          lunchHour: 13,
          lunchMinute: 30,
          dinnerEnabled: false,
          dinnerHour: 20,
          dinnerMinute: 30,
          timezone: 'UTC',
        ),
      );
      final afterDisable = await coord.inspect();
      final afterPrefs =
          (afterDisable?['profile'] as Map<String, dynamic>)['preferences']
              as Map<String, dynamic>;
      expect(afterPrefs['enabled'], isFalse);
    });

    test('INT-08: Distinct challengeId and reward eligibilityId persist across scheduling, restart, dispatch and revalidation', () async {
      final driver = _FakeDriver();
      final kv = MemoryEngagementKvStore();
      var now = DateTime.utc(2026, 12, 16, 10, 0);
      const challengeUuid = '33333333-3333-4333-8333-333333333333';
      const rewardClaimUuid = '44444444-4444-4444-8444-444444444444';
      final calledPaths = <String>[];
      final openedRoutes = <String>[];

      final contextStore = HostRewardContextStore(kv);
      final bridge = HealthTribeNotificationBridge(
        HostPayloadEnrichingDriver(driver, contextStore),
        kv,
        firstId: 900000,
        lastId: 999000,
        clock: () => now,
      );

      final transport = HostDioReadTransport(
        currentAccountProvider: () => EngagementCoordinator.instance.activeAccountId,
        overrideFetcher: (accountId, path, query) async {
          calledPaths.add(path);
          if (path == '/api/wallet/balance') {
            return {
              'denomination_balances_initialized': true,
              'silver_balance': 500,
              'gold_balance': 1,
            };
          }
          if (path == '/api/challenges-v2/official/$challengeUuid/rewards') {
            return {
              'challenge_id': challengeUuid,
              'is_reward_enabled': true,
              'claimable_rewards': [
                {
                  'claim_id': rewardClaimUuid,
                  'reward_id': 'rule-10',
                  'eligibility_id': rewardClaimUuid,
                  'status': 'CLAIMABLE',
                },
              ],
            };
          }
          throw StateError('Unexpected path: $path');
        },
      );

      final coord = EngagementCoordinator.instance;
      await coord.configureForTestHarness(
        kvStore: kv,
        notifications: bridge,
        readTransport: transport,
        clock: () => now,
        enabled: true,
        liveBackendVerified: true,
        navigationAdapter: HealthTribeNavigationAdapter(
          currentAccount: () => coord.activeAccountId,
          openVerified: (dest, acc, entity) async {
            openedRoutes.add('${dest.name}:$acc:$entity');
            return true;
          },
        ),
      );
      await coord.onAuthenticated(userA);

      // Authoritative identity unavailable -> reward intervention disabled (false)
      final invalidOk = await coord.observeRewardEligibility(
        challengeId: rewardClaimUuid,
        eligibility: const HostRewardEligibility(
          challengeId: rewardClaimUuid,
          eligibilityId: rewardClaimUuid, // Identical ID must be rejected!
          claimable: true,
        ),
      );
      expect(invalidOk, isFalse);
      expect(driver.scheduled, isEmpty);

      // Distinct challengeUuid and rewardClaimUuid schedules with enriched payload
      final validOk = await coord.observeRewardEligibility(
        challengeId: challengeUuid,
        eligibility: const HostRewardEligibility(
          challengeId: challengeUuid,
          rewardRuleId: 'rule-10',
          rewardClaimId: rewardClaimUuid,
          eligibilityId: rewardClaimUuid,
          claimable: true,
        ),
        silver: 500,
        gold: 1,
      );
      expect(validOk, isTrue);
      expect(driver.scheduled, isNotEmpty);

      final payload = jsonDecode(driver.scheduled.values.first.payload)
          as Map<String, dynamic>;
      expect(payload['route'], 'rewards');
      expect(payload['challengeId'], challengeUuid);
      expect(payload['entityId'], rewardClaimUuid);
      expect(payload['rewardRuleId'], 'rule-10');

      // Simulate restart with fresh coordinator & same durable KV store
      final restartedBridge = HealthTribeNotificationBridge(
        HostPayloadEnrichingDriver(driver, HostRewardContextStore(kv)),
        kv,
        firstId: 900000,
        lastId: 999000,
        clock: () => now,
      );
      await coord.configureForTestHarness(
        kvStore: kv,
        notifications: restartedBridge,
        readTransport: HostDioReadTransport(
          currentAccountProvider: () => coord.activeAccountId,
          overrideFetcher: (accountId, path, query) async {
            calledPaths.add(path);
            if (path == '/api/wallet/balance') {
              return {
                'denomination_balances_initialized': true,
                'silver_balance': 500,
                'gold_balance': 1,
              };
            }
            if (path == '/api/challenges-v2/official/$challengeUuid/rewards') {
              return {
                'challenge_id': challengeUuid,
                'is_reward_enabled': true,
                'claimable_rewards': [
                  {
                    'claim_id': rewardClaimUuid,
                    'reward_id': 'rule-10',
                    'eligibility_id': rewardClaimUuid,
                    'status': 'CLAIMABLE',
                  },
                ],
              };
            }
            throw StateError('Unexpected path: $path');
          },
        ),
        clock: () => now,
        enabled: true,
        liveBackendVerified: true,
        navigationAdapter: HealthTribeNavigationAdapter(
          currentAccount: () => coord.activeAccountId,
          openVerified: (dest, acc, entity) async {
            openedRoutes.add('${dest.name}:$acc:$entity');
            return true;
          },
        ),
      );
      await coord.onAuthenticated(userA);

      calledPaths.clear();
      final dispatched = await coord.handleNotificationTap(
        accountId: userA,
        key: payload['key'] as String,
        routeName: payload['route'] as String,
        entityId: payload['entityId'] as String,
        challengeId: payload['challengeId'] as String,
      );
      expect(dispatched, isTrue);
      expect(
        calledPaths,
        contains('/api/challenges-v2/official/$challengeUuid/rewards'),
      );
      expect(calledPaths.any((p) => p.contains(rewardClaimUuid)), isFalse);
      expect(openedRoutes.single, 'tribeRewards:$userA:$rewardClaimUuid');
    });
  });
}
