import 'package:health_tribe_app/core/services/meal_reminder_service.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_coordinator.dart';
import 'package:health_tribe_app/core/services/notification_action_coordinator.dart';
import 'package:health_tribe_app/core/services/push_notification_service.dart';
import 'package:health_tribe_app/core/services/widget_navigation_coordinator.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:health_tribe_app/core/demo/partner_demo_seeder.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/storage/secure_store.dart';
import 'package:health_tribe_app/core/utils/perf_probe.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/customer_support/providers/customer_support_providers.dart';
import 'package:health_tribe_app/core/database/nutrition_local_store.dart';
import 'package:health_tribe_app/core/database/nutrition_chat_local_store.dart';
import 'package:health_tribe_app/core/services/buddy_service.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import '../../rewards/services/tribe_rewards_service.dart';
import '../../challenges/presentation/widgets/try_klik_reward_sheet.dart';
import '../../challenges/providers/challenges_provider.dart';
import '../../challenges/providers/discover_challenges_provider.dart';
import '../../challenges/providers/official_challenges_provider.dart';
import '../../challenges/providers/running_sync_coordinator.dart';
import '../../discover/providers/discovery_provider.dart';
import '../../challenges/services/challenge_mock_service.dart';
import '../../challenges/services/challenge_video_mock_service.dart';
import '../../challenges/services/official_challenges_service.dart';
import '../../series/services/series_service.dart';
import '../data/auth_api.dart';
import '../presentation/auth_switch_gate.dart';
import 'auth_state.dart';
import 'onboarding_routing_snapshot.dart';

class AuthController extends Notifier<AuthState> with WidgetsBindingObserver {
  Timer? _refreshTimer;
  Future<void>? _inFlightRestore;
  int _restoreEpoch = 0;
  int _biometricFailures = 0;
  bool _mounted = true;

  @visibleForTesting
  static Duration restoreTimeout = const Duration(seconds: 8);

  @override
  AuthState build() {
    WidgetsBinding.instance.addObserver(this);
    OfficialChallengesService.instance.setAuthState(isAuthenticated: false);
    ref.onDispose(() {
      _mounted = false;
      _refreshTimer?.cancel();
      WidgetsBinding.instance.removeObserver(this);
    });
    return const AuthUnknown();
  }

  TokenVault get _vault => ref.read(tokenVaultProvider);
  AuthApi get _api => ref.read(authApiProvider);

  // ── Called once from AuthSwitchGate after Flutter binding is ready ───────────
  Future<void> restoreSession() {
    if (state is! AuthUnknown) {
      return Future<void>.value();
    }
    final existing = _inFlightRestore;
    if (existing != null) {
      return existing;
    }

    final int epoch = ++_restoreEpoch;
    final future = _performRestoreSession(epoch)
        .timeout(
          restoreTimeout,
          onTimeout: () {
            if (_mounted && _restoreEpoch == epoch && state is AuthUnknown) {
              _restoreEpoch++;
              _vault.invalidateSessionEpoch();
              state = const Unauthenticated(reason: 'RESTORE_SESSION_TIMEOUT');
              ref
                  .read(challengesCoordinatorProvider)
                  .setAuthState(isAuthenticated: false);
              ref.read(officialChallengesProvider.notifier).setAuthState(isAuthenticated: false);
              ref.read(discoverChallengesProvider.notifier).setAuthState(isAuthenticated: false);
              ref.read(runningSyncCoordinatorProvider).setAuthState(isAuthenticated: false);
            }
          },
        )
        .whenComplete(() {
          if (_restoreEpoch == epoch) {
            _inFlightRestore = null;
          }
        });
    _inFlightRestore = future;
    return future;
  }

  Future<void> _performRestoreSession(int epoch) async {
    PerfProbe.markOnce('session_restore_start');
    try {
      String? expiresAtStr;
      AuthTokens? tokens;
      var bioEnabled = false;
      await Future.wait([
        SecureStore.instance
            .read('auth_login_expires_at')
            .then((v) => expiresAtStr = v),
        _vault.read().then((v) => tokens = v),
        _vault.biometricEnabled.then((v) => bioEnabled = v),
      ]);
      PerfProbe.markOnce('secure_storage_ready');
      if (!_mounted || _restoreEpoch != epoch) return;
      if (expiresAtStr != null && expiresAtStr!.trim().isNotEmpty) {
        final expiresAt = DateTime.tryParse(expiresAtStr!);
        if (expiresAt != null) {
          final adjustedNow = DateTime.now().toUtc().add(TokenVault.drift);
          if (adjustedNow.isAfter(expiresAt.toUtc())) {
            await logout();
            return;
          }
        }
      }

      if (tokens == null) {
        state = const Unauthenticated();
        ref.read(challengesCoordinatorProvider).setAuthState(isAuthenticated: false);
        ref.read(officialChallengesProvider.notifier).setAuthState(isAuthenticated: false);
        ref.read(discoverChallengesProvider.notifier).setAuthState(isAuthenticated: false);
        PerfProbe.markOnce('session_restore_done', 'result=unauthenticated');
        return;
      }

      if (tokens!.isExpired) {
        PerfProbe.mark('token_refresh_start');
        await _refreshNow(expectedEpoch: epoch);
        PerfProbe.mark('token_refresh_done');
        if (!_mounted || _restoreEpoch != epoch) return;
        final currentTokens = await _vault.read();
        if (!_mounted || _restoreEpoch != epoch) return;
        if (currentTokens == null) {
          state = const Unauthenticated(reason: 'SESSION_EXPIRED');
          PerfProbe.markOnce('session_restore_done', 'result=expired');
          return;
        }
      }

      if (bioEnabled) {
        state = LockedBiometric(tokens!.userId);
        PerfProbe.markOnce('session_restore_done', 'result=locked_biometric');
      } else {
        _markAuthenticated();
        PerfProbe.markOnce('session_restore_done', 'result=authenticated');
      }
    } catch (e, stack) {
      if (!_mounted || _restoreEpoch != epoch) return;
      debugPrint('[AuthController] restoreSession failed: $e\n$stack');
      state = const Unauthenticated(reason: 'RESTORE_SESSION_ERROR');
      ref.read(challengesCoordinatorProvider).setAuthState(isAuthenticated: false);
      ref.read(officialChallengesProvider.notifier).setAuthState(isAuthenticated: false);
      ref.read(discoverChallengesProvider.notifier).setAuthState(isAuthenticated: false);
    }
  }

  ///Helper for cache clearing
  Future<void> _clearUserLocalData() async {
    await DioClient.instance.clearAuthSession(clearCache: true);
    await HealthProvider.clearCache();
    ref.read(healthProvider).clearLocalState();
    await TribeRewardsService.clearCache();
    await NutritionLocalStore.clearAll();
    await NutritionChatLocalStore.clearAll();
    NutritionService.resetSessionState();
    await SeriesService.clearCache();
    await BuddyService.clearChallengeCaches();
    await OfficialChallengesService.instance.clearCache();
    await TryKlikRewardSheet.resetDailyPrompt();
    ChallengeMockService.resetSession();
    ChallengeVideoMockService.clearSubmittedStories();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('has_completed_goals_onboarding');
      await prefs.remove('has_seen_goals_form');
      await prefs.remove('has_prompted_initial_nutrition_goals');
      await prefs.remove('user_tribe_id');
      await prefs.remove('user_tribe');
      await prefs.remove('user_tribe_tier');
      await prefs.remove('user_custom_workout_form');
    } catch (e) {
      debugPrint('AuthController: failed to clear local onboarding prefs: $e');
    }
  }

  Future<void> loginWithPassword(String email, String password) async {
    final deviceId = await _deviceId();
    final tokens = await _api.signInWithPassword(
      email: email,
      password: password,
      deviceId: deviceId,
    );
    await _vault.save(tokens);
    _markAuthenticated();
  }

  Future<void> completeAppleSignIn(AuthTokens tokens) async {
    await _vault.save(tokens);
    _markAuthenticated();
  }

  Future<void> logout() async {
    _refreshTimer?.cancel();
    _restoreEpoch++;
    _inFlightRestore = null;
    OnboardingRevalidationCoordinator.instance.invalidateSession();
    final t = await _vault.read();
    await OnboardingSnapshotStore.instance.clearForAccount(t?.userId);
    if (t != null) {
      try {
        await _api.logout(t.refreshToken);
      } catch (_) {
        /* fire and forget */
      }
    }

    await _clearUserLocalData();

    await _vault.clear();
    await SecureStore.instance.delete('auth_login_expires_at');

    state = const Unauthenticated(reason: 'USER_LOGOUT');
    ref.read(challengesCoordinatorProvider).setAuthState(isAuthenticated: false);
    ref.read(officialChallengesProvider.notifier).setAuthState(isAuthenticated: false);
    ref.read(discoverChallengesProvider.notifier).setAuthState(isAuthenticated: false);
    ref.read(runningSyncCoordinatorProvider).setAuthState(isAuthenticated: false);
    unawaited(ref.read(discoverChallengesProvider.notifier).clearCache());
    ref.read(discoveryProvider.notifier).reset();
    WidgetNavigationCoordinator.setAuthState(isAuthenticated: false);
    NotificationActionCoordinator.setAuthState(isAuthenticated: false);
    unawaited(EngagementCoordinator.instance.onLoggedOut(previousAccountId: t?.userId));
    unawaited(ref.read(sharedMlServiceProvider).clearAuthenticatedSession(accountId: t?.userId));
    ref.invalidate(careIntelligenceCoordinatorProvider);
    unawaited(PushNotificationService.resetRegistrationCache());
    unawaited(MealReminderService.instance.cancelAllLocalReminders());

    // Reset onboarding providers so next account starts with a fresh state
    ref.read(goalsOnboardingCompletedProvider.notifier).state = false;
    ref.invalidate(onboardingStageProvider);
  }

  /// Called by AuthInterceptor when the refresh token is rejected.
  Future<void> forceLogout(String reason) async {
    _refreshTimer?.cancel();
    _restoreEpoch++;
    _inFlightRestore = null;
    OnboardingRevalidationCoordinator.instance.invalidateSession();
    final t = await _vault.read();
    await OnboardingSnapshotStore.instance.clearForAccount(t?.userId);

    await _clearUserLocalData();

    await _vault.clear();
    await SecureStore.instance.delete('auth_login_expires_at');

    state = Unauthenticated(reason: reason);
    ref.read(challengesCoordinatorProvider).setAuthState(isAuthenticated: false);
    ref.read(officialChallengesProvider.notifier).setAuthState(isAuthenticated: false);
    ref.read(discoverChallengesProvider.notifier).setAuthState(isAuthenticated: false);
    ref.read(runningSyncCoordinatorProvider).setAuthState(isAuthenticated: false);
    unawaited(ref.read(discoverChallengesProvider.notifier).clearCache());
    ref.read(discoveryProvider.notifier).reset();
    WidgetNavigationCoordinator.setAuthState(isAuthenticated: false);
    NotificationActionCoordinator.setAuthState(isAuthenticated: false);
    unawaited(EngagementCoordinator.instance.onLoggedOut(previousAccountId: t?.userId));
    unawaited(ref.read(sharedMlServiceProvider).clearAuthenticatedSession(accountId: t?.userId));
    ref.invalidate(careIntelligenceCoordinatorProvider);
    unawaited(PushNotificationService.resetRegistrationCache());
    unawaited(MealReminderService.instance.cancelAllLocalReminders());

    // Reset onboarding providers so next account starts with a fresh state
    ref.read(goalsOnboardingCompletedProvider.notifier).state = false;
    ref.invalidate(onboardingStageProvider);
  }

  void markAuthenticated() {
    _markAuthenticated();
  }

  // ── internals ───────────────────────────────────────────────────────
  void _markAuthenticated() {
    _vault.read().then((t) {
      if (t == null) {
        state = const Unauthenticated();
        return;
      }
      state = Authenticated(userId: t.userId, expiresAt: t.expiresAt);
      DioClient.instance.setAuthSession(accountId: t.userId);
      if (!kReleaseMode && t.userId == PartnerDemoSeeder.partnerDemoUserId) {
        unawaited(PartnerDemoSeeder.ensureSeeded(t.userId));
      }
      _scheduleRefresh(t);

      WidgetNavigationCoordinator.setAuthState(isAuthenticated: true);
      NotificationActionCoordinator.setAuthState(isAuthenticated: true, accountId: t.userId);
      unawaited(EngagementCoordinator.instance.onAuthenticated(t.userId));
      ref.read(challengesCoordinatorProvider).setAuthState(isAuthenticated: true, accountId: t.userId);
      ref.read(officialChallengesProvider.notifier).setAuthState(isAuthenticated: true, accountId: t.userId);
      ref.read(discoverChallengesProvider.notifier).setAuthState(isAuthenticated: true, accountId: t.userId);
      ref.read(runningSyncCoordinatorProvider).setAuthState(isAuthenticated: true, accountId: t.userId);
      unawaited(PushNotificationService.syncTokenIfPossible());
      unawaited(MealReminderService.instance.replenishRollingWindow());
      unawaited(AppPermissionService.requestStartupPermissions());
    });
  }

  /// Refresh two minutes before expiry so the user never sees a stall.
  void _scheduleRefresh(AuthTokens t) {
    _refreshTimer?.cancel();
    final lead = t.timeToExpiry - const Duration(minutes: 2);
    final delay = lead.isNegative ? const Duration(seconds: 30) : lead;
    _refreshTimer = Timer(delay, () async => _refreshNow());
  }

  Future<bool> _refreshNow({int? expectedEpoch}) async {
    final activeEpoch = expectedEpoch ?? _restoreEpoch;
    final expiresAtStr = await SecureStore.instance.read(
      'auth_login_expires_at',
    );
    if (!_mounted || _restoreEpoch != activeEpoch) return false;
    if (expiresAtStr != null && expiresAtStr.trim().isNotEmpty) {
      final expiresAt = DateTime.tryParse(expiresAtStr);
      if (expiresAt != null) {
        final adjustedNow = DateTime.now().toUtc().add(TokenVault.drift);
        if (adjustedNow.isAfter(expiresAt.toUtc())) {
          await forceLogout('SESSION_EXPIRED');
          return false;
        }
      }
    }

    final current = await _vault.read();
    if (!_mounted || _restoreEpoch != activeEpoch) return false;
    if (current != null) {
      state = Refreshing(userId: current.userId, expiresAt: current.expiresAt);
    }
    try {
      final t = await _vault.refreshTokens();
      if (!_mounted || _restoreEpoch != activeEpoch) return false;
      if (t == null) {
        final tokens = await _vault.read();
        if (!_mounted || _restoreEpoch != activeEpoch) return false;
        if (tokens != null && tokens.refreshToken.isNotEmpty) {
          // Network failure: Retain active state and retry scheduled refresh soon
          state = Authenticated(
            userId: tokens.userId,
            expiresAt: tokens.expiresAt,
          );
          _scheduleRefresh(tokens);
          return false;
        }
        state = const Unauthenticated(reason: 'SESSION_EXPIRED');
        return false;
      }
      state = Authenticated(userId: t.userId, expiresAt: t.expiresAt);
      DioClient.instance.setAuthSession(accountId: t.userId);
      if (!kReleaseMode && t.userId == PartnerDemoSeeder.partnerDemoUserId) {
        unawaited(PartnerDemoSeeder.ensureSeeded(t.userId));
      }
      _scheduleRefresh(t);
      return true;
    } catch (_) {
      if (!_mounted || _restoreEpoch != activeEpoch) return false;
      if (current != null) {
        final tokens = await _vault.read();
        if (!_mounted || _restoreEpoch != activeEpoch) return false;
        if (tokens == null) {
          state = const Unauthenticated(reason: 'SESSION_EXPIRED');
          return false;
        }
        state = Authenticated(
          userId: tokens.userId,
          expiresAt: tokens.expiresAt,
        );
        _scheduleRefresh(tokens);
        return true;
      }
      state = const Unauthenticated(reason: 'SESSION_EXPIRED');
      return false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_mounted) return;
    if (state == AppLifecycleState.resumed) {
      handleAppResumed();
    }
  }

  Future<void> handleAppResumed() async {
    unawaited(MealReminderService.instance.replenishRollingWindow());
    Future.microtask(() async {
      if (!_mounted) return;
      try {
        await SecureStore.instance.write(
          'auth_login_expires_at',
          DateTime.now()
              .add(const Duration(days: 30))
              .toUtc()
              .toIso8601String(),
        );

        if (!_mounted) return;
        final tokens = await _vault.read();
        if (tokens != null) {
          if (tokens.isExpired) {
            await _refreshNow();
          } else {
            _scheduleRefresh(tokens);
          }
        }
      } catch (e) {
        debugPrint('handleAppResumed error: $e');
      }
    });
  }

  Future<String> _deviceId() => _vault.deviceId;
}

final authControllerProvider = NotifierProvider<AuthController, AuthState>(
  AuthController.new,
);
