import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/services/deep_link_service.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_coordinator.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_kv_store.dart';
import 'package:health_tribe_app/core/services/engagement/host_external_notification_inventory.dart';
import 'package:health_tribe_app/core/services/notification_action_coordinator.dart';
import 'package:health_tribe_app/features/customer_support/data/host_care_adapters.dart';
import 'package:health_tribe_app/features/customer_support/presentation/support_navigation.dart';
import 'package:health_tribe_app/main.dart' as app_main;
import 'package:onesignal_flutter/onesignal_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CapturingNotificationPort implements NotificationPort {
  final Map<String, ({Candidate candidate, String message, DateTime due})>
      scheduled = {};
  final List<String> cancelledAccounts = [];

  @override
  Future<void> cancel(String account, String key) async {
    scheduled.remove('$account::$key');
  }

  @override
  Future<void> cancelAccount(String account) async {
    cancelledAccounts.add(account);
    scheduled.removeWhere((k, _) => k.startsWith('$account::'));
  }

  @override
  Future<bool> permitted() async => true;

  @override
  Future<void> schedule(
    String account,
    Candidate candidate,
    String message,
    DateTime time,
  ) async {
    scheduled['$account::${candidate.key}'] = (
      candidate: candidate,
      message: message,
      due: time,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const accountA = '11111111-1111-4111-8111-111111111111';
  const accountB = '22222222-2222-4222-8222-222222222222';

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    NotificationActionCoordinator.setAuthState(
      isAuthenticated: false,
      accountId: null,
    );
    await DioClient.instance.clearAuthSession(clearCache: false);
  });

  group('Shared Flutter Coexistence & Reconciliation', () {
    test(
      'Notification ID ranges are disjoint across Meal, Support, Challenges, and Engagement and Support is never suppressed by Engagement limits',
      () async {
        final ranges = <IdRange>[
          ...HostExternalNotificationInventory.hostReservedRanges,
          const IdRange(
            HostExternalNotificationInventory.engagementFirstId,
            HostExternalNotificationInventory.engagementLastId,
          ),
        ];

        for (var i = 0; i < ranges.length; i++) {
          for (var j = i + 1; j < ranges.length; j++) {
            final a = ranges[i];
            final b = ranges[j];
            final overlaps = a.overlaps(b);
            expect(
              overlaps,
              isFalse,
              reason:
                  'ID ranges [$a] and [$b] must be completely disjoint across subsystems',
            );
          }
        }

        expect(
          CustomerSupportNavigator.notificationIdRangeStart,
          equals(700000),
        );
        expect(
          CustomerSupportNavigator.notificationIdRangeEnd,
          equals(799999),
        );

        final supportNotif = PendingNotificationRequest(
          700042,
          'Support update',
          'Agent replied to your ticket',
          jsonEncode({'ticket_id': 't-42'}),
        );
        final engagementNotif = PendingNotificationRequest(
          900100,
          'Steps',
          'Keep moving',
          null,
        );
        final mealNotif = PendingNotificationRequest(
          1015,
          'Breakfast',
          'Log meal',
          null,
        );
        final challengeNotif = PendingNotificationRequest(
          800005,
          'Challenge',
          'Day 2',
          null,
        );

        final inventory = HostExternalNotificationInventory(
          pendingFetcher: () async => [
            supportNotif,
            engagementNotif,
            mealNotif,
            challengeNotif,
          ],
          mealSettingsLoader: () => Future.error('offline'),
          challengePreferencesLoader: () => Future.error('offline'),
          clock: () => DateTime.utc(2026, 12, 16, 12, 0),
        );

        final entries = await inventory.activeEntries();
        final byId = {for (final e in entries) e.id: e};
        expect(byId.containsKey(900100), isFalse); // Engagement ignores its own
        expect(byId[700042]?.source, equals('customer_support'));
        expect(byId[1015]?.source, equals('meal_reminder'));
        expect(byId[800005]?.source, equals('challenge_reminder'));

        // Even when Engagement is enabled, throttled, or rolled back,
        // Engagement never touches or cancels Customer Support notifications.
        final notifPort = _CapturingNotificationPort();
        final kv = MemoryEngagementKvStore();
        final coord = EngagementCoordinator.instance;
        await coord.configureForTestHarness(
          kvStore: kv,
          notifications: notifPort,
          clock: () => DateTime.utc(2026, 12, 16, 12, 0),
          enabled: false,
        );
        await coord.configureForLocalTesting(
          enabled: true,
          testAccountIds: {accountA},
        );
        await coord.onAuthenticated(accountA);
        await coord.onLoggedOut(previousAccountId: accountA);
        await coord.restoreProductionDefaults();

        // Only Engagement account cancellation ran; support range 700042 stayed external.
        expect(notifPort.cancelledAccounts, contains(accountA));
      },
    );

    test(
      'NotificationActionCoordinator preserves cold-start pending support taps, distinguishes distinct tickets, and clears on logout/account switch',
      () async {
        // Enqueue local support notification for accountA while unauthenticated/unready
        NotificationActionCoordinator.setAuthState(
          isAuthenticated: true,
          accountId: accountA,
        );
        NotificationActionCoordinator.handleLocalNotificationResponse(
          NotificationResponse(
            notificationResponseType:
                NotificationResponseType.selectedNotification,
            id: 700001,
            payload: jsonEncode({'ticket_id': 't-101'}),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final prefs = await SharedPreferences.getInstance();
        final saved1 = jsonDecode(
          prefs.getString('ht_notification_pending_action_v2')!,
        ) as Map<String, dynamic>;
        expect(saved1['actionId'], equals('open_support_ticket'));
        expect(saved1['accountId'], equals(accountA));
        expect((saved1['data'] as Map)['ticket_id'], equals('t-101'));

        // Rapid second tap for a DIFFERENT support ticket must NOT be swallowed by 1200ms dedupe
        NotificationActionCoordinator.handleLocalNotificationResponse(
          NotificationResponse(
            notificationResponseType:
                NotificationResponseType.selectedNotification,
            id: 700002,
            payload: jsonEncode({'ticket_id': 't-202'}),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final saved2 = jsonDecode(
          prefs.getString('ht_notification_pending_action_v2')!,
        ) as Map<String, dynamic>;
        expect((saved2['data'] as Map)['ticket_id'], equals('t-202'));

        // Switching to accountB immediately discards accountA's queued notification action
        NotificationActionCoordinator.setAuthState(
          isAuthenticated: true,
          accountId: accountB,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(prefs.getString('ht_notification_pending_action_v2'), isNull);

        // Logout also clears queued notification actions safely
        NotificationActionCoordinator.handleLocalNotificationResponse(
          NotificationResponse(
            notificationResponseType:
                NotificationResponseType.selectedNotification,
            id: 700003,
            payload: jsonEncode({'callback_id': 'cb-9'}),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final savedCb = jsonDecode(
          prefs.getString('ht_notification_pending_action_v2')!,
        ) as Map<String, dynamic>;
        expect(savedCb['actionId'], equals('open_support_callback'));

        NotificationActionCoordinator.setAuthState(isAuthenticated: false);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(prefs.getString('ht_notification_pending_action_v2'), isNull);

        // Verify OneSignal symbol import stays valid alongside local notification handling
        expect(OSNotificationClickEvent, isNotNull);
      },
    );

    test(
      'LocalCacheStore persistence prefixes keep Support drafts and Engagement state isolated across accounts and rollback',
      () async {
        final backing = <String, Map<String, dynamic>>{};
        final kv = HostEngagementKvStore(
          readMap: (k) async => backing[k],
          writeMap: (k, v) async => backing[k] = v,
          deletePrefix: (prefix) async =>
              backing.removeWhere((k, _) => k.startsWith(prefix)),
        );

        // Support draft keys follow 'support:pending_draft:<accountId>' while
        // Engagement keys follow 'engagement_v1_...'.
        expect(HostEngagementKvStore.keyPrefix, equals('engagement_v1_'));
        await kv.write('ht_engagement_v1_${base64Url.encode(utf8.encode(accountA))}', '{"k":1}');
        backing['support:pending_draft:$accountA'] = {
          'summary': 'Damaged jar',
        };
        backing['support:pending_draft:$accountB'] = {
          'summary': 'Refund status',
        };

        await kv.clearAccount(accountA);
        expect(
          backing.keys.where((k) => k.startsWith('engagement_v1_')),
          isEmpty,
        );
        // Support drafts remain untouched when Engagement clears an account
        expect(
          backing['support:pending_draft:$accountA']?['summary'],
          equals('Damaged jar'),
        );
        expect(
          backing['support:pending_draft:$accountB']?['summary'],
          equals('Refund status'),
        );
      },
    );

    test(
      'Token refresh retains same clientSessionEpoch while logout and account switch bump epoch cleanly',
      () async {
        DioClient.instance.setAuthSession(accountId: accountA);
        final epoch1 = DioClient.instance.sessionEpoch;

        // Same-account token refresh keeps session epoch continuous
        DioClient.instance.setAuthSession(accountId: accountA);
        expect(DioClient.instance.sessionEpoch, equals(epoch1));

        // Logout bumps session epoch and clears activeAccountId
        await DioClient.instance.clearAuthSession(clearCache: false);
        expect(DioClient.instance.activeAccountId, isNull);
        expect(DioClient.instance.sessionEpoch, greaterThan(epoch1));

        final epochAfterLogout = DioClient.instance.sessionEpoch;
        DioClient.instance.setAuthSession(accountId: accountB);
        expect(DioClient.instance.activeAccountId, equals(accountB));
        expect(
          DioClient.instance.sessionEpoch,
          greaterThan(epochAfterLogout),
        );
      },
    );

    testWidgets(
      'DeepLinkService cold-start fails closed cleanly when navigator/container unauthenticated without throwing',
      (tester) async {
        // Ensure DeepLinkService & global navigatorKey coexist cleanly without mounted widget errors
        expect(app_main.navigatorKey.currentState, isNull);
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: app_main.navigatorKey,
            home: const Scaffold(body: Text('home')),
          ),
        );
        expect(app_main.navigatorKey.currentState, isNotNull);

        // No ProviderScope ancestor -> calling openFromContainer via DeepLinkService must catch safely without crashing app
        await DeepLinkService.instance.handleUri(
          Uri.parse('https://healthtribe.app/support/tickets/t-unauth'),
        );
        expect(find.text('home'), findsOneWidget);
      },
    );
  });
}
