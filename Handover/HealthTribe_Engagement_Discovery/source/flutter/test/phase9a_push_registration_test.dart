import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/services/push_notification_service.dart';

void main() {
  setUp(() {
    PushNotificationService.resetForTesting();
  });

  tearDown(() {
    PushNotificationService.resetForTesting();
  });

  test('concurrent startup callers coalesce into a single registration', () async {
    var calls = 0;
    final gate = Completer<void>();
    PushNotificationService.userIdProviderOverride = () async => 'user-1';
    PushNotificationService.oneSignalIdProviderOverride = () async => 'os-1';
    PushNotificationService.oneSignalLoginOverride = (_) async {};
    PushNotificationService.registerOverride = (_, __) async {
      calls++;
      await gate.future;
    };

    final f1 = PushNotificationService.syncTokenForTesting();
    final f2 = PushNotificationService.syncTokenForTesting();
    final f3 = PushNotificationService.syncTokenForTesting();
    gate.complete();
    await Future.wait([f1, f2, f3]);

    expect(calls, 1);

    // Subsequent unchanged sync is suppressed
    await PushNotificationService.syncTokenForTesting();
    expect(calls, 1);
  });

  test('re-registers when subscription changes or account switches', () async {
    var calls = 0;
    var currentUser = 'user-1';
    var currentOsId = 'os-1';
    PushNotificationService.userIdProviderOverride = () async => currentUser;
    PushNotificationService.oneSignalIdProviderOverride = () async => currentOsId;
    PushNotificationService.oneSignalLoginOverride = (_) async {};
    PushNotificationService.oneSignalLogoutOverride = () async {};
    PushNotificationService.registerOverride = (_, __) async {
      calls++;
    };

    await PushNotificationService.syncTokenForTesting();
    expect(calls, 1);

    // Subscription change -> registers
    currentOsId = 'os-2';
    await PushNotificationService.syncTokenForTesting();
    expect(calls, 2);

    // Account switch -> registers
    currentUser = 'user-2';
    await PushNotificationService.syncTokenForTesting();
    expect(calls, 3);
  });

  test('retries after failure and cancels obsolete session on logout', () async {
    var calls = 0;
    var shouldFail = true;
    PushNotificationService.userIdProviderOverride = () async => 'user-1';
    PushNotificationService.oneSignalIdProviderOverride = () async => 'os-1';
    PushNotificationService.oneSignalLoginOverride = (_) async {};
    PushNotificationService.oneSignalLogoutOverride = () async {};
    PushNotificationService.registerOverride = (_, __) async {
      calls++;
      if (shouldFail) throw Exception('network error');
    };

    // First attempt fails -> does not cache success
    await PushNotificationService.syncTokenForTesting();
    expect(calls, 1);

    // Retry succeeds
    shouldFail = false;
    await PushNotificationService.syncTokenForTesting();
    expect(calls, 2);

    // Logout clears cache and increments epoch
    await PushNotificationService.resetRegistrationCache();
    await PushNotificationService.syncTokenForTesting();
    expect(calls, 3);
  });
}
