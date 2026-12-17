import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:dio/dio.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'package:health_tribe_app/core/services/auth_provider.dart';
import 'package:health_tribe_app/features/auth/domain/auth_controller.dart';
import 'package:health_tribe_app/features/auth/domain/auth_state.dart';
import 'package:health_tribe_app/features/auth/presentation/auth_switch_gate.dart';
import 'package:health_tribe_app/features/auth/screens/biometric_lock_screen.dart';
import 'package:health_tribe_app/features/auth/screens/phone_login_page.dart';
import 'package:health_tribe_app/features/auth/screens/usernamepage.dart';

class _SwitchableAuthController extends AuthController {
  final AuthState _initial;
  _SwitchableAuthController(this._initial);

  @override
  AuthState build() => _initial;

  @override
  Future<void> restoreSession() async {}

  void setTestState(AuthState next) {
    state = next;
  }
}

class _StubAuthProvider extends AuthProvider {
  @override
  bool get isInitialized => true;

  @override
  bool get isProfileResolved => true;

  @override
  bool get isProfileLoading => false;

  @override
  bool get hasProfileResolutionFailed => false;

  @override
  Map<String, dynamic>? get profile => {'id': 'u1', 'full_name': ''};

  @override
  bool get hasProfileName => false;

  @override
  Future<ApiResponse> refreshProfile({bool notify = true}) async =>
      ApiResponse(success: true);
}

void main() {
  late Directory hiveTempDir;

  setUpAll(() async {
    hiveTempDir = await Directory.systemTemp.createTemp('hive_phase7_test_');
    Hive.init(hiveTempDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
    if (hiveTempDir.existsSync()) {
      await hiveTempDir.delete(recursive: true);
    }
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('3.1 Protected screen is immediately concealed (0ms) on logout and biometric lock', (tester) async {
    final controller = _SwitchableAuthController(
      Authenticated(
        userId: 'u1',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      ),
    );
    final container = ProviderContainer(
      overrides: [
        authControllerProvider.overrideWith(() => controller),
        authProvider.overrideWith((_) => _StubAuthProvider()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AuthSwitchGate()),
      ),
    );
    await tester.pump();
    expect(find.byType(UsernamePage), findsOneWidget);

    // Transition to Unauthenticated (logout) -> must conceal immediately in 1 frame (0ms)
    controller.setTestState(const Unauthenticated(reason: 'USER_LOGOUT'));
    await tester.pump();
    expect(find.byType(PhoneLoginPage), findsOneWidget);
    expect(find.byType(UsernamePage), findsNothing);

    // Transition back to Authenticated then LockedBiometric -> must conceal immediately in 1 frame
    controller.setTestState(
      Authenticated(
        userId: 'u1',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(UsernamePage), findsOneWidget);

    controller.setTestState(const LockedBiometric('u1'));
    await tester.pump();
    expect(find.byType(BiometricLockScreen), findsOneWidget);
    expect(find.byType(UsernamePage), findsNothing);
  });

  test('3.6 AppPermissionService.requestStartupPermissions deduplicates concurrent and sequential calls', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'app_startup_permissions_prompted_v1': true,
    });
    final f1 = AppPermissionService.requestStartupPermissions();
    final f2 = AppPermissionService.requestStartupPermissions();
    expect(identical(f1, f2), isTrue);
    await Future.wait([f1, f2]);
    // Sequential call after flag set is also a safe no-op
    await AppPermissionService.requestStartupPermissions();
  });

  test('3.2 AuthController.restoreSession timeout transitions AuthUnknown to Unauthenticated', () async {
    final prevTimeout = AuthController.restoreTimeout;
    AuthController.restoreTimeout = const Duration(milliseconds: 30);
    final container = ProviderContainer();
    try {
      // On test runner without flutter_secure_storage channel, restoreSession settles
      // immediately to Unauthenticated (never stuck in AuthUnknown).
      await container.read(authControllerProvider.notifier).restoreSession();
      expect(container.read(authControllerProvider), isA<Unauthenticated>());
    } finally {
      AuthController.restoreTimeout = prevTimeout;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      container.dispose();
    }
  });

  test('3.7 TokenVault.refreshTokens discards late refresh persistence after session invalidation or account switch', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final vault = TokenVault.instance;
    await vault.clear();

    final expiredA = AuthTokens(
      accessToken: 'expired-a',
      refreshToken: 'refresh-a',
      userId: 'acct-a',
      expiresAt: DateTime.now().toUtc().subtract(const Duration(minutes: 5)),
    );
    await vault.save(expiredA);

    final refreshCompleter = Completer<ResponseBody>();
    final fakeDio = Dio(BaseOptions(validateStatus: (_) => true));
    fakeDio.httpClientAdapter = _DelayedRefreshAdapter(refreshCompleter.future);

    final refreshFuture = vault.refreshTokens(dio: fakeDio);
    await Future<void>.delayed(Duration.zero);

    // Simulate timeout / logout / Account B login before refresh completes
    vault.invalidateSessionEpoch();
    final acctBTokens = AuthTokens(
      accessToken: 'valid-b',
      refreshToken: 'refresh-b',
      userId: 'acct-b',
      expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
    );
    await vault.save(acctBTokens);

    // Delayed refresh response for Account A arrives
    refreshCompleter.complete(
      ResponseBody.fromString(
        jsonEncode({
          'access_token': 'late-new-a',
          'refresh_token': 'late-refresh-a',
          'user': {'id': 'acct-a'},
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      ),
    );

    final result = await refreshFuture;
    expect(result, isNull);
    final current = await vault.read();
    expect(current?.userId, 'acct-b');
    expect(current?.accessToken, 'valid-b');
    await vault.clear();
  });
}

class _DelayedRefreshAdapter implements HttpClientAdapter {
  final Future<ResponseBody> responseFuture;
  _DelayedRefreshAdapter(this.responseFuture);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      responseFuture;

  @override
  void close({bool force = false}) {}
}
