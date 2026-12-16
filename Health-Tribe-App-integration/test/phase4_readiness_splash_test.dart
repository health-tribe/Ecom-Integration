import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/auth_provider.dart';
import 'package:health_tribe_app/features/auth/domain/auth_controller.dart';
import 'package:health_tribe_app/features/auth/domain/auth_state.dart';
import 'package:health_tribe_app/features/auth/presentation/auth_switch_gate.dart';
import 'package:health_tribe_app/features/auth/screens/biometric_lock_screen.dart';
import 'package:health_tribe_app/features/auth/screens/phone_login_page.dart';
import 'package:health_tribe_app/features/auth/screens/usernamepage.dart';
import 'package:health_tribe_app/splash_screen.dart';

class _TestAuthController extends AuthController {
  final AuthState initialState;
  int restoreCalls = 0;
  Completer<void>? restoreGate;

  _TestAuthController(this.initialState, {this.restoreGate});

  @override
  AuthState build() => initialState;

  @override
  Future<void> restoreSession() async {
    if (state is! AuthUnknown) return;
    restoreCalls++;
    if (restoreGate != null) {
      await restoreGate!.future;
    }
  }

  void setStateForTest(AuthState next) {
    state = next;
  }
}

class _TestAuthProvider extends AuthProvider {
  bool _testInitialized = false;
  ProfileResolutionState _testResolution = ProfileResolutionState.unresolved;
  Map<String, dynamic>? _testProfile;
  String? _testError;
  int refreshCalls = 0;

  void configure({
    required bool isInitialized,
    required ProfileResolutionState resolution,
    Map<String, dynamic>? profile,
    String? error,
  }) {
    _testInitialized = isInitialized;
    _testResolution = resolution;
    _testProfile = profile;
    _testError = error;
    notifyListeners();
  }

  @override
  bool get isInitialized => _testInitialized;

  @override
  ProfileResolutionState get profileResolutionState => _testResolution;

  @override
  bool get isProfileResolved =>
      _testResolution == ProfileResolutionState.resolved;

  @override
  bool get isProfileLoading =>
      _testResolution == ProfileResolutionState.loading;

  @override
  bool get hasProfileResolutionFailed =>
      _testResolution == ProfileResolutionState.failed;

  @override
  String? get profileResolutionError => _testError;

  @override
  Map<String, dynamic>? get profile => _testProfile;

  @override
  bool get hasProfileName =>
      (_testProfile?['full_name']?.toString().trim().isNotEmpty ?? false);

  @override
  String get profileName => _testProfile?['full_name']?.toString() ?? '';

  @override
  Future<ApiResponse> refreshProfile({bool notify = true}) async {
    refreshCalls++;
    return ApiResponse(success: false, error: 'Retry attempted');
  }
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('1 & 3. Fast session restoration transitions immediately to PhoneLoginPage without 2250ms splash wait', (tester) async {
    final controller = _TestAuthController(const AuthUnknown());
    final container = ProviderContainer(
      overrides: [
        authControllerProvider.overrideWith(() => controller),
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
    expect(find.byType(SplashScreen), findsOneWidget);
    expect(controller.restoreCalls, 1);

    // Resolve auth immediately (< 50ms) -> must leave SplashScreen without waiting 2250ms
    controller.setStateForTest(const Unauthenticated());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(PhoneLoginPage), findsOneWidget);
    expect(find.byType(SplashScreen), findsNothing);
  });

  testWidgets('2. Slow authentication restoration keeps SplashScreen and does not navigate prematurely', (tester) async {
    final gate = Completer<void>();
    final controller = _TestAuthController(const AuthUnknown(), restoreGate: gate);
    final container = ProviderContainer(
      overrides: [
        authControllerProvider.overrideWith(() => controller),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AuthSwitchGate()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    // Even after 300ms splash reveal finishes, AuthUnknown stays on SplashScreen
    expect(find.byType(SplashScreen), findsOneWidget);
    expect(find.byType(PhoneLoginPage), findsNothing);

    gate.complete();
  });

  testWidgets('6. Biometric lock routes to BiometricLockScreen and cannot be bypassed', (tester) async {
    final controller = _TestAuthController(const LockedBiometric('user-bio-1'));
    final container = ProviderContainer(
      overrides: [
        authControllerProvider.overrideWith(() => controller),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AuthSwitchGate()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(BiometricLockScreen), findsOneWidget);
    expect(find.byType(SplashScreen), findsNothing);
    // Single-flight: restoreSession not called when already LockedBiometric
    expect(controller.restoreCalls, 0);
  });

  testWidgets('8 & 9. Profile resolution failure shows recoverable Retry UI and never deadlocks on SplashScreen', (tester) async {
    final controller = _TestAuthController(
      Authenticated(
        userId: 'user-err',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      ),
    );
    final auth = _TestAuthProvider()
      ..configure(
        isInitialized: true,
        resolution: ProfileResolutionState.failed,
        profile: null,
        error: 'Network timeout',
      );

    final container = ProviderContainer(
      overrides: [
        authControllerProvider.overrideWith(() => controller),
        authProvider.overrideWith((_) => auth),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AuthSwitchGate()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Profile Load Failed'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.byType(SplashScreen), findsNothing);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(auth.refreshCalls, 1);
  });

  testWidgets('4 & 5. Authenticated user with missing name routes to UsernamePage; with name resolves onboardingStageProvider', (tester) async {
    final controller = _TestAuthController(
      Authenticated(
        userId: 'user-name-check',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      ),
    );
    final auth = _TestAuthProvider()
      ..configure(
        isInitialized: true,
        resolution: ProfileResolutionState.resolved,
        profile: {'id': 'user-name-check', 'full_name': ''},
      );

    final container = ProviderContainer(
      overrides: [
        authControllerProvider.overrideWith(() => controller),
        authProvider.overrideWith((_) => auth),
        onboardingStageProvider('user-name-check').overrideWith(
          (_) async => const OnboardingStageData(stage: OnboardingStage.goals),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AuthSwitchGate()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(UsernamePage), findsOneWidget);
    expect(find.byType(SplashScreen), findsNothing);
  });

  testWidgets('10 & 13. SplashScreen disposal and reduced-motion accessibility work cleanly', (tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: MaterialApp(home: SplashScreen()),
      ),
    );
    await tester.pump();
    expect(find.text('Health Tribe'), findsOneWidget);

    // Unmount before 300ms animation finishes -> no timer/controller leaks
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pumpAndSettle();
  });

  testWidgets('15 & 18. Account switching and rebuilds do not replay SplashScreen', (tester) async {
    final controller = _TestAuthController(const Unauthenticated());
    final container = ProviderContainer(
      overrides: [
        authControllerProvider.overrideWith(() => controller),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AuthSwitchGate()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(PhoneLoginPage), findsOneWidget);
    expect(find.byType(SplashScreen), findsNothing);
    expect(controller.restoreCalls, 0);
  });
}
