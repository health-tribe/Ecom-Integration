import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/models/tribe_match_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/auth_provider.dart';
import 'package:health_tribe_app/core/services/onboarding_service.dart';
import '../../../splash_screen.dart';
import 'package:health_tribe_app/features/auth/screens/phone_login_page.dart';
import 'package:health_tribe_app/features/auth/screens/usernamepage.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/utils/perf_probe.dart';
import 'package:health_tribe_app/features/discover/providers/discovery_provider.dart';
import '../screens/biometric_lock_screen.dart';
import '../domain/auth_controller.dart';
import '../domain/auth_state.dart';
import '../domain/onboarding_routing_snapshot.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/goals_onboarding_page.dart';
import '../../matching/screens/tribe_selection_screen.dart';

final splashCompletedProvider = StateProvider<bool>((ref) => true);
final goalsOnboardingCompletedProvider = StateProvider<bool>((ref) => false);

enum OnboardingStage {
  goals,
  tribeSelection,
  home,
}

class OnboardingStageData {
  final OnboardingStage stage;
  final List<TribeMatch> tribeMatches;

  const OnboardingStageData({
    required this.stage,
    this.tribeMatches = const [],
  });
}

/// Single-flight, epoch-guarded coordinator for authoritative onboarding
/// resolution and background revalidation.
class OnboardingRevalidationCoordinator {
  OnboardingRevalidationCoordinator._();
  static final OnboardingRevalidationCoordinator instance =
      OnboardingRevalidationCoordinator._();

  int _epoch = 0;
  final Map<String, Future<OnboardingStageData>> _inFlightByUser = {};
  final Map<String, Future<void>> _bgRevalidationByUser = {};

  Future<OnboardingResult> Function()? _getOnboardingOverride;
  Future<String?> Function(List<TribeMatch>)? _checkMembershipOverride;
  Future<List<TribeMatch>> Function()? _getMatchesOverride;
  Future<String?> Function()? _getCurrentUserIdOverride;

  int get epoch => _epoch;

  @visibleForTesting
  void configureForTesting({
    Future<OnboardingResult> Function()? getOnboarding,
    Future<String?> Function(List<TribeMatch>)? checkMembership,
    Future<List<TribeMatch>> Function()? getMatches,
    Future<String?> Function()? getCurrentUserId,
  }) {
    _getOnboardingOverride = getOnboarding;
    _checkMembershipOverride = checkMembership;
    _getMatchesOverride = getMatches;
    _getCurrentUserIdOverride = getCurrentUserId;
  }

  @visibleForTesting
  void resetForTesting() {
    _epoch++;
    _inFlightByUser.clear();
    _bgRevalidationByUser.clear();
    _getOnboardingOverride = null;
    _checkMembershipOverride = null;
    _getMatchesOverride = null;
    _getCurrentUserIdOverride = null;
  }

  /// Called on logout, forced logout, or account switch so stale requests
  /// cannot update snapshots or state.
  void invalidateSession() {
    _epoch++;
    _inFlightByUser.clear();
    _bgRevalidationByUser.clear();
  }

  Future<String?> _currentUserId() async {
    if (_getCurrentUserIdOverride != null) {
      return _getCurrentUserIdOverride!();
    }
    return ApiService.userId;
  }

  Future<OnboardingStageData> resolveAuthoritative(String userId) {
    final existing = _inFlightByUser[userId];
    if (existing != null) return existing;

    final int requestEpoch = _epoch;
    final future = _performAuthoritativeResolution(
      userId,
      requestEpoch: requestEpoch,
    ).whenComplete(() {
      if (_epoch == requestEpoch) {
        _inFlightByUser.remove(userId);
      }
    });
    _inFlightByUser[userId] = future;
    return future;
  }

  Future<void> revalidateInBackground(
    String userId, {
    VoidCallback? onInvalidated,
  }) {
    final existing = _bgRevalidationByUser[userId];
    if (existing != null) return existing;

    final int requestEpoch = _epoch;
    final future = _performBackgroundRevalidation(
      userId,
      requestEpoch: requestEpoch,
      onInvalidated: onInvalidated,
    ).whenComplete(() {
      if (_epoch == requestEpoch) {
        _bgRevalidationByUser.remove(userId);
      }
    });
    _bgRevalidationByUser[userId] = future;
    return future;
  }

  Future<void> _performBackgroundRevalidation(
    String userId, {
    required int requestEpoch,
    VoidCallback? onInvalidated,
  }) async {
    try {
      final result = await _performAuthoritativeResolution(
        userId,
        requestEpoch: requestEpoch,
        allowOfflineFallback: false,
      );
      if (requestEpoch != _epoch) return;
      final uid = await _currentUserId();
      if (requestEpoch != _epoch || uid != userId) return;

      if (result.stage != OnboardingStage.home) {
        await OnboardingSnapshotStore.instance.clearForAccount(userId);
        if (requestEpoch == _epoch) {
          onInvalidated?.call();
        }
      }
    } catch (_) {
      // Transient network failure must not redirect an eligible returning user
      // or erase a valid snapshot.
    }
  }

  Future<OnboardingStageData> _performAuthoritativeResolution(
    String userId, {
    required int requestEpoch,
    bool allowOfflineFallback = true,
  }) async {
    final snapshotEpoch = OnboardingSnapshotStore.instance.captureMutationEpoch(userId);
    final onboardingRes = await (_getOnboardingOverride != null
        ? _getOnboardingOverride!()
        : OnboardingService.getOnboarding());

    if (requestEpoch != _epoch) {
      throw 'Account session changed.';
    }

    if (!onboardingRes.success) {
      if (allowOfflineFallback) {
        // Check local preferences fallback for offline resilience
        try {
          final prefs = await SharedPreferences.getInstance();
          final localGoalsCompleted =
              prefs.getBool('has_completed_goals_onboarding') ?? false;
          final localTribeId = prefs.getString('user_tribe_id');
          if (localGoalsCompleted &&
              localTribeId != null &&
              localTribeId.isNotEmpty) {
            return const OnboardingStageData(stage: OnboardingStage.home);
          }
        } catch (_) {}
      }
      throw onboardingRes.error ?? 'Failed to retrieve onboarding progress.';
    }

    final currentUid1 = await _currentUserId();
    if (requestEpoch != _epoch || currentUid1 != userId) {
      throw 'Account session changed.';
    }

    if (onboardingRes.progress?.completed != true) {
      await OnboardingSnapshotStore.instance.clearForAccount(userId);
      return const OnboardingStageData(stage: OnboardingStage.goals);
    }

    String? officialTribeId;
    try {
      officialTribeId = await (_checkMembershipOverride != null
          ? _checkMembershipOverride!(onboardingRes.tribeMatches)
          : OnboardingService.checkOfficialTribeMembership(
              preloadedMatches: onboardingRes.tribeMatches,
            ));
      final currentUid2 = await _currentUserId();
      if (requestEpoch != _epoch || currentUid2 != userId) {
        throw 'Account session changed.';
      }

      if (officialTribeId != null && officialTribeId.isNotEmpty) {
        await OnboardingSnapshotStore.instance.saveVerifiedHomeSnapshot(
          accountId: userId,
          expectedMutationEpoch: snapshotEpoch,
        );
        return const OnboardingStageData(stage: OnboardingStage.home);
      }
    } catch (e) {
      if (allowOfflineFallback) {
        try {
          final prefs = await SharedPreferences.getInstance();
          final localTribeId = prefs.getString('user_tribe_id');
          if (localTribeId != null && localTribeId.isNotEmpty) {
            return const OnboardingStageData(stage: OnboardingStage.home);
          }
        } catch (_) {}
      }
      rethrow;
    }

    await OnboardingSnapshotStore.instance.clearForAccount(userId);
    List<TribeMatch> matches = onboardingRes.tribeMatches;
    if (matches.isEmpty) {
      matches = await (_getMatchesOverride != null
          ? _getMatchesOverride!()
          : OnboardingService.getTribeMatches());
      if (requestEpoch != _epoch) {
        throw 'Account session changed.';
      }
    }

    return OnboardingStageData(
      stage: OnboardingStage.tribeSelection,
      tribeMatches: matches,
    );
  }
}

/// User-scoped provider ensuring each authenticated user maintains their own independent state.
final FutureProviderFamily<OnboardingStageData, String> onboardingStageProvider =
    FutureProvider.family<OnboardingStageData, String>((ref, userId) async {
  if (userId.isEmpty) {
    throw 'No authenticated user session.';
  }

  final snapshot = await OnboardingSnapshotStore.instance
      .readTrustworthyHomeSnapshot(userId);
  if (snapshot != null) {
    unawaited(
      OnboardingRevalidationCoordinator.instance.revalidateInBackground(
        userId,
        onInvalidated: () => ref.invalidate(onboardingStageProvider(userId)),
      ),
    );
    return const OnboardingStageData(stage: OnboardingStage.home);
  }

  return OnboardingRevalidationCoordinator.instance.resolveAuthoritative(
    userId,
  );
});

class AuthSwitchGate extends ConsumerStatefulWidget {
  const AuthSwitchGate({super.key});

  @override
  ConsumerState<AuthSwitchGate> createState() => _AuthSwitchGateState();
}

class _AuthSwitchGateState extends ConsumerState<AuthSwitchGate> {
  bool _restoreScheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _restoreScheduled) return;
      _restoreScheduled = true;
      if (ref.read(authControllerProvider) is AuthUnknown) {
        unawaited(ref.read(authControllerProvider.notifier).restoreSession());
      }
    });
  }

  Widget _buildProfileErrorScreen(AuthProvider auth) {
    return Scaffold(
      key: const ValueKey('gate_profile_error'),
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.cloud_off_rounded,
                  size: 56,
                  color: Color(0xFF64748B),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Profile Load Failed',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  auth.profileResolutionError ??
                      'Unable to verify profile details.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 14,
                    color: Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF14AE5C),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 32,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                  onPressed: () => auth.refreshProfile(),
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _resolveDestination(BuildContext context, AuthState state) {
    final splashCompleted = ref.watch(splashCompletedProvider);
    if (!splashCompleted || state is AuthUnknown) {
      return const SplashScreen(key: ValueKey('gate_splash'));
    }

    if (state is Unauthenticated) {
      return const PhoneLoginPage(key: ValueKey('gate_login'));
    }

    if (state is LockedBiometric) {
      return BiometricLockScreen(
        key: const ValueKey('gate_biometric'),
        onUnlocked: () {
          ref.read(authControllerProvider.notifier).markAuthenticated();
        },
      );
    }

    if (state is Authenticated || state is Refreshing) {
      final auth = ref.watch(authProvider);

      // If auth is not yet initialized or profile resolution is unresolved or loading
      if (!auth.isInitialized ||
          auth.isProfileLoading ||
          !auth.isProfileResolved) {
        final hasEmptyProfile = auth.profile == null || auth.profile!.isEmpty;
        if (hasEmptyProfile &&
            (auth.hasProfileResolutionFailed ||
                (auth.isInitialized && !auth.isProfileLoading))) {
          return _buildProfileErrorScreen(auth);
        }
        // If cached profile exists, allow proceeding so the user is not deadlocked on splash
        if (hasEmptyProfile) {
          return const SplashScreen(key: ValueKey('gate_splash_profile'));
        }
      }

      // If the user lacks a genuine name (profile incomplete), route to UsernamePage
      if (!auth.hasProfileName) {
        return UsernamePage(
          key: const ValueKey('gate_username'),
          initialName: auth.hasProfileName ? auth.profileName : '',
          onConfirm: (name) async {
            final trimmedName = name.trim();
            final res = await auth.updateProfileDetails(fullName: trimmedName);
            if (!context.mounted) return;
            if (!res.success) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(res.error ?? 'Failed to update name.')),
              );
              return;
            }
            final currentUserId = state is Authenticated
                ? state.userId
                : (state as Refreshing).userId;
            ref.invalidate(onboardingStageProvider(currentUserId));
          },
        );
      }

      PerfProbe.markOnce('profile_ready');

      final userId = state is Authenticated
          ? state.userId
          : (state as Refreshing).userId;

      final stageAsync = ref.watch(onboardingStageProvider(userId));

      return stageAsync.when(
        loading: () => const Scaffold(
          key: ValueKey('gate_onboarding_loading'),
          backgroundColor: Colors.white,
          body: Center(
            child: CircularProgressIndicator(
              valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF14AE5C)),
            ),
          ),
        ),
        error: (error, _) => Scaffold(
          key: const ValueKey('gate_onboarding_error'),
          backgroundColor: Colors.white,
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.cloud_off_rounded,
                      size: 56,
                      color: Color(0xFF64748B),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Connection Issue',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Failed to load onboarding status: $error',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 14,
                        color: Color(0xFF64748B),
                      ),
                    ),
                    const SizedBox(height: 24),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF14AE5C),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 32,
                          vertical: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                      onPressed: () =>
                          ref.invalidate(onboardingStageProvider(userId)),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        data: (stageData) {
          PerfProbe.markOnce('onboarding_snapshot_resolved', 'stage=${stageData.stage.name}');
          switch (stageData.stage) {
            case OnboardingStage.goals:
              return const GoalsOnboardingPage(key: ValueKey('gate_goals'));
            case OnboardingStage.tribeSelection:
              return TribeSelectionScreen(
                key: const ValueKey('gate_tribe_selection'),
                tribeMatches: stageData.tribeMatches,
                onExplore: () => ref.invalidate(onboardingStageProvider(userId)),
              );
            case OnboardingStage.home:
              Future(() {
                if (!mounted) return;
                unawaited(ref.read(discoveryProvider.notifier).initIfNeeded());
                unawaited(ref.read(storyProvider.notifier).initIfNeeded());
              });
              return const BottomNavShell(key: ValueKey('gate_home'));
          }
        },
      );
    }

    return const SplashScreen(key: ValueKey('gate_splash_fallback'));
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(authControllerProvider);
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final destination = _resolveDestination(context, state);
    final hideImmediately =
        reduceMotion || state is Unauthenticated || state is LockedBiometric;

    if (hideImmediately) {
      return destination;
    }

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) {
        return IgnorePointer(
          ignoring: child.key != destination.key,
          child: FadeTransition(opacity: animation, child: child),
        );
      },
      child: destination,
    );
  }
}
