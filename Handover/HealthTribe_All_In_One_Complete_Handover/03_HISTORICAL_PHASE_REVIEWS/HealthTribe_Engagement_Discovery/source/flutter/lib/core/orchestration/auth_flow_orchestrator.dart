import 'package:health_tribe_app/core/orchestration/app_entry_route.dart';
import 'package:health_tribe_app/core/services/auth_provider.dart';

class AuthFlowResult {
  const AuthFlowResult({
    required this.success,
    this.errorMessage,
    this.nextRoute,
  });

  final bool success;
  final String? errorMessage;
  final AppEntryRoute? nextRoute;
}

class AuthFlowOrchestrator {
  const AuthFlowOrchestrator();

  Future<AppEntryRoute> resolveStartupRoute(AuthProvider auth) async {
    if (!auth.isInitialized) {
      await auth.validateSession();
    }

    if (!auth.isLoggedIn) {
      return AppEntryRoute.phoneLogin;
    }

    if (auth.hasProfileName) {
      return AppEntryRoute.home;
    }

    await auth.refreshProfile(notify: false);
    return _resolveAuthenticatedRoute(auth);
  }

  Future<AuthFlowResult> loginWithEmail(
    AuthProvider auth, {
    required String email,
    required String password,
  }) async {
    final normalizedEmail = email.trim();
    final normalizedPassword = password.trim();

    if (!_isValidEmail(normalizedEmail) || normalizedPassword.isEmpty) {
      return const AuthFlowResult(
        success: false,
        errorMessage: 'Enter a valid email and password.',
      );
    }

    final response = await auth.login(normalizedEmail, normalizedPassword);
    if (!response.success) {
      return AuthFlowResult(
        success: false,
        errorMessage: response.error ?? 'Login failed.',
      );
    }

    return AuthFlowResult(
      success: true,
      nextRoute: _resolveAuthenticatedRoute(auth),
    );
  }

  AppEntryRoute _resolveAuthenticatedRoute(AuthProvider auth) {
    return auth.hasProfileName ? AppEntryRoute.home : AppEntryRoute.username;
  }

  bool _isValidEmail(String email) {
    return email.contains('@') && email.contains('.');
  }
}
