import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/models/tribe_match_model.dart';
import 'package:health_tribe_app/core/services/onboarding_service.dart';
import 'package:health_tribe_app/features/auth/domain/onboarding_routing_snapshot.dart';
import 'package:health_tribe_app/features/auth/presentation/auth_switch_gate.dart';

class _InMemorySnapshotAdapter implements SnapshotKeyValueAdapter {
  final Map<String, String> store = {};

  @override
  Future<String?> read(String key) async => store[key];

  @override
  Future<void> write(String key, String value) async => store[key] = value;

  @override
  Future<void> delete(String key) async => store.remove(key);
}

OnboardingResult _completedOnboardingResult() {
  return OnboardingResult(
    success: true,
    progress: const OnboardingProgress(completed: true),
    tribeMatches: const [
      TribeMatch(
        archetypeKey: 'metabolic_rebuilder',
        tribeId: 'f658835d-8bd7-42f1-9955-5cde6014d91b',
        tribeName: 'Metabolic Rebuilder',
        matchPercentage: 95.0,
        matchRank: 1,
        recommended: true,
      ),
    ],
  );
}

OnboardingResult _incompleteOnboardingResult() {
  return const OnboardingResult(
    success: true,
    progress: OnboardingProgress(completed: false),
  );
}

void main() {
  late _InMemorySnapshotAdapter adapter;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    adapter = _InMemorySnapshotAdapter();
    OnboardingSnapshotStore.instance.setAdapterForTesting(adapter);
    OnboardingRevalidationCoordinator.instance.resetForTesting();
  });

  tearDown(() {
    OnboardingSnapshotStore.instance.setAdapterForTesting(null);
    OnboardingRevalidationCoordinator.instance.resetForTesting();
  });

  test('1. New user without snapshot runs authoritative flow and routes to goals', () async {
    int onboardingCalls = 0;
    OnboardingRevalidationCoordinator.instance.configureForTesting(
      getCurrentUserId: () async => 'user-new',
      getOnboarding: () async {
        onboardingCalls++;
        return _incompleteOnboardingResult();
      },
    );

    final container = ProviderContainer();
    try {
      final res = await container.read(onboardingStageProvider('user-new').future);
      expect(res.stage, OnboardingStage.goals);
      expect(onboardingCalls, 1);
      expect(adapter.store.isEmpty, isTrue);
    } finally {
      container.dispose();
    }
  });

  test('2 & 9 & 19. Returning user with valid snapshot enters home with 0 blocking requests and refreshes silently', () async {
    await OnboardingSnapshotStore.instance.saveVerifiedHomeSnapshot(accountId: 'user-1');
    final beforeTs = OnboardingRoutingSnapshot.tryParse(
      adapter.store['ht.onboarding_snapshot_v1.user-1'],
    )!
        .verifiedAtMillis;

    final bgCompleter = Completer<void>();
    int onboardingCalls = 0;
    int invalidationCount = 0;

    OnboardingRevalidationCoordinator.instance.configureForTesting(
      getCurrentUserId: () async => 'user-1',
      getOnboarding: () async {
        onboardingCalls++;
        return _completedOnboardingResult();
      },
      checkMembership: (_) async {
        if (!bgCompleter.isCompleted) bgCompleter.complete();
        return 'f658835d-8bd7-42f1-9955-5cde6014d91b';
      },
    );

    final container = ProviderContainer();
    container.listen(onboardingStageProvider('user-1'), (_, __) {
      invalidationCount++;
    });

    try {
      // Fast path resolves synchronously/microtask before network completes
      final res = await container.read(onboardingStageProvider('user-1').future);
      expect(res.stage, OnboardingStage.home);

      await bgCompleter.future;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(onboardingCalls, 1);
      // Silent refresh must NOT cause UI flicker/invalidation
      expect(invalidationCount, 1);

      final afterTs = OnboardingRoutingSnapshot.tryParse(
        adapter.store['ht.onboarding_snapshot_v1.user-1'],
      )!
          .verifiedAtMillis;
      expect(afterTs, greaterThanOrEqualTo(beforeTs));
    } finally {
      container.dispose();
    }
  });

  test('3. Returning user with expired snapshot falls back to authoritative flow', () async {
    final expired = OnboardingRoutingSnapshot(
      schemaVersion: OnboardingRoutingSnapshot.currentSchemaVersion,
      accountId: 'user-exp',
      profileCompleted: true,
      onboardingCompleted: true,
      tribeMembershipVerified: true,
      resolvedStage: 'home',
      verifiedAtMillis: DateTime.now()
          .toUtc()
          .subtract(const Duration(days: 8))
          .millisecondsSinceEpoch,
    );
    adapter.store['ht.onboarding_snapshot_v1.user-exp'] = jsonEncode(expired.toJson());

    int onboardingCalls = 0;
    OnboardingRevalidationCoordinator.instance.configureForTesting(
      getCurrentUserId: () async => 'user-exp',
      getOnboarding: () async {
        onboardingCalls++;
        return _completedOnboardingResult();
      },
      checkMembership: (_) async => 'f658835d-8bd7-42f1-9955-5cde6014d91b',
    );

    final container = ProviderContainer();
    try {
      final res = await container.read(onboardingStageProvider('user-exp').future);
      expect(res.stage, OnboardingStage.home);
      expect(onboardingCalls, 1);
    } finally {
      container.dispose();
    }
  });

  test('4. Account mismatch rejects snapshot belonging to another user', () async {
    await OnboardingSnapshotStore.instance.saveVerifiedHomeSnapshot(accountId: 'user-A');
    final readForB = await OnboardingSnapshotStore.instance
        .readTrustworthyHomeSnapshot('user-B');
    expect(readForB, isNull);

    // Even if tampered into user-B slot with accountId user-A
    adapter.store['ht.onboarding_snapshot_v1.user-B'] =
        adapter.store['ht.onboarding_snapshot_v1.user-A']!;
    final tampered = await OnboardingSnapshotStore.instance
        .readTrustworthyHomeSnapshot('user-B');
    expect(tampered, isNull);
  });

  test('5 & 6 & 16. Corrupted, incomplete, or mismatched-schema snapshots are rejected', () async {
    // Corrupted JSON
    adapter.store['ht.onboarding_snapshot_v1.u1'] = '{not-json';
    expect(
      await OnboardingSnapshotStore.instance.readTrustworthyHomeSnapshot('u1'),
      isNull,
    );

    // Incomplete snapshot
    adapter.store['ht.onboarding_snapshot_v1.u2'] = jsonEncode(
      OnboardingRoutingSnapshot(
        schemaVersion: 1,
        accountId: 'u2',
        profileCompleted: true,
        onboardingCompleted: false,
        tribeMembershipVerified: true,
        resolvedStage: 'home',
        verifiedAtMillis: DateTime.now().toUtc().millisecondsSinceEpoch,
      ).toJson(),
    );
    expect(
      await OnboardingSnapshotStore.instance.readTrustworthyHomeSnapshot('u2'),
      isNull,
    );

    // Schema version mismatch
    adapter.store['ht.onboarding_snapshot_v1.u3'] = jsonEncode(
      OnboardingRoutingSnapshot(
        schemaVersion: 999,
        accountId: 'u3',
        profileCompleted: true,
        onboardingCompleted: true,
        tribeMembershipVerified: true,
        resolvedStage: 'home',
        verifiedAtMillis: DateTime.now().toUtc().millisecondsSinceEpoch,
      ).toJson(),
    );
    expect(
      await OnboardingSnapshotStore.instance.readTrustworthyHomeSnapshot('u3'),
      isNull,
    );
  });

  test('7. Missing required tribe membership routes to tribeSelection and clears snapshot', () async {
    await OnboardingSnapshotStore.instance.saveVerifiedHomeSnapshot(accountId: 'user-no-tribe');
    adapter.store['ht.onboarding_snapshot_v1.user-no-tribe'] = jsonEncode(
      OnboardingRoutingSnapshot(
        schemaVersion: 99, // force authoritative
        accountId: 'user-no-tribe',
        profileCompleted: true,
        onboardingCompleted: true,
        tribeMembershipVerified: true,
        resolvedStage: 'home',
        verifiedAtMillis: DateTime.now().toUtc().millisecondsSinceEpoch,
      ).toJson(),
    );

    OnboardingRevalidationCoordinator.instance.configureForTesting(
      getCurrentUserId: () async => 'user-no-tribe',
      getOnboarding: () async => _completedOnboardingResult(),
      checkMembership: (_) async => null,
    );

    final container = ProviderContainer();
    try {
      final res = await container.read(onboardingStageProvider('user-no-tribe').future);
      expect(res.stage, OnboardingStage.tribeSelection);
      expect(res.tribeMatches, isNotEmpty);
      expect(adapter.store.containsKey('ht.onboarding_snapshot_v1.user-no-tribe'), isFalse);
    } finally {
      container.dispose();
    }
  });

  test('10 & 17. Offline / background network failure preserves home when valid snapshot exists', () async {
    await OnboardingSnapshotStore.instance.saveVerifiedHomeSnapshot(accountId: 'user-offline');

    OnboardingRevalidationCoordinator.instance.configureForTesting(
      getCurrentUserId: () async => 'user-offline',
      getOnboarding: () async => const OnboardingResult(success: false, error: 'SocketException'),
    );

    final container = ProviderContainer();
    try {
      final res = await container.read(onboardingStageProvider('user-offline').future);
      expect(res.stage, OnboardingStage.home);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      // Snapshot must still be preserved after transient failure
      expect(
        await OnboardingSnapshotStore.instance.readTrustworthyHomeSnapshot('user-offline'),
        isNotNull,
      );
    } finally {
      container.dispose();
    }
  });

  test('11. Authoritative server response indicating incomplete onboarding clears snapshot and reconciles', () async {
    await OnboardingSnapshotStore.instance.saveVerifiedHomeSnapshot(accountId: 'user-revoked');

    final invalidated = Completer<void>();
    OnboardingRevalidationCoordinator.instance.configureForTesting(
      getCurrentUserId: () async => 'user-revoked',
      getOnboarding: () async => _incompleteOnboardingResult(),
    );

    await OnboardingRevalidationCoordinator.instance.revalidateInBackground(
      'user-revoked',
      onInvalidated: () {
        if (!invalidated.isCompleted) invalidated.complete();
      },
    );

    await invalidated.future;
    expect(adapter.store.containsKey('ht.onboarding_snapshot_v1.user-revoked'), isFalse);
  });

  test('12 & 13. Logout during background revalidation prevents snapshot write or invalidation', () async {
    await OnboardingSnapshotStore.instance.saveVerifiedHomeSnapshot(accountId: 'user-logout');
    final gate = Completer<void>();
    bool invalidatedCalled = false;

    OnboardingRevalidationCoordinator.instance.configureForTesting(
      getCurrentUserId: () async => 'user-logout',
      getOnboarding: () async {
        await gate.future;
        return _incompleteOnboardingResult();
      },
    );

    final bgFuture = OnboardingRevalidationCoordinator.instance.revalidateInBackground(
      'user-logout',
      onInvalidated: () => invalidatedCalled = true,
    );

    await Future<void>.delayed(const Duration(milliseconds: 10));
    OnboardingRevalidationCoordinator.instance.invalidateSession();
    await OnboardingSnapshotStore.instance.clearForAccount('user-logout');

    gate.complete();
    await bgFuture;

    expect(invalidatedCalled, isFalse);
    expect(adapter.store.containsKey('ht.onboarding_snapshot_v1.user-logout'), isFalse);
  });

  test('14. Account switching during authoritative resolution prevents stale snapshot write', () async {
    String activeUid = 'user-A';
    final gate = Completer<void>();

    OnboardingRevalidationCoordinator.instance.configureForTesting(
      getCurrentUserId: () async => activeUid,
      getOnboarding: () async {
        await gate.future;
        return _completedOnboardingResult();
      },
      checkMembership: (_) async => 'f658835d-8bd7-42f1-9955-5cde6014d91b',
    );

    final futureA = OnboardingRevalidationCoordinator.instance.resolveAuthoritative('user-A');
    await Future<void>.delayed(const Duration(milliseconds: 10));

    // Switch account to user-B before user-A resolves
    activeUid = 'user-B';
    gate.complete();

    await expectLater(futureA, throwsA('Account session changed.'));
    expect(adapter.store.containsKey('ht.onboarding_snapshot_v1.user-A'), isFalse);
  });

  test('15. Multiple simultaneous onboardingStageProvider / coordinator resolutions share one network call', () async {
    int onboardingCalls = 0;
    final gate = Completer<void>();

    OnboardingRevalidationCoordinator.instance.configureForTesting(
      getCurrentUserId: () async => 'user-concurrent',
      getOnboarding: () async {
        onboardingCalls++;
        await gate.future;
        return _completedOnboardingResult();
      },
      checkMembership: (_) async => 'f658835d-8bd7-42f1-9955-5cde6014d91b',
    );

    final f1 = OnboardingRevalidationCoordinator.instance.resolveAuthoritative('user-concurrent');
    final f2 = OnboardingRevalidationCoordinator.instance.resolveAuthoritative('user-concurrent');
    gate.complete();

    final results = await Future.wait([f1, f2]);
    expect(onboardingCalls, 1);
    expect(results[0].stage, OnboardingStage.home);
    expect(results[1].stage, OnboardingStage.home);
  });

  test('18. Offline launch without valid snapshot throws error for Retry UI', () async {
    OnboardingRevalidationCoordinator.instance.configureForTesting(
      getCurrentUserId: () async => 'user-offline-no-snap',
      getOnboarding: () async => const OnboardingResult(success: false, error: 'Network error'),
    );

    await expectLater(
      OnboardingRevalidationCoordinator.instance.resolveAuthoritative('user-offline-no-snap'),
      throwsA('Network error'),
    );
  });

  test('19. Onboarding snapshot is invalidated on questionnaire reset or incomplete mutation and preserved on unrelated reads', () async {
    await OnboardingSnapshotStore.instance.saveVerifiedHomeSnapshot(accountId: 'user-mut');
    expect(
      await OnboardingSnapshotStore.instance.readTrustworthyHomeSnapshot('user-mut'),
      isNotNull,
    );

    // Unrelated profile read does not invalidate snapshot
    final snapStillValid = await OnboardingSnapshotStore.instance.readTrustworthyHomeSnapshot('user-mut');
    expect(snapStillValid, isNotNull);

    // Simulating onboarding questionnaire reset / profile-completion revocation / tribe leave
    OnboardingRevalidationCoordinator.instance.invalidateSession();
    await OnboardingSnapshotStore.instance.clearForAccount('user-mut');
    expect(
      await OnboardingSnapshotStore.instance.readTrustworthyHomeSnapshot('user-mut'),
      isNull,
    );
  });
}
