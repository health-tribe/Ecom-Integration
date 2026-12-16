import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/rewards/club_dynamic_system.dart';

void main() {
  group('ClubProgressController & ClubLifecycleSnapshot', () {
    test('incomplete profile stays inProgress with 0 verifiedPendingSilver and counter parity', () {
      final controller = ClubProgressController();
      controller.syncWithTelemetry(
        catalog: defaultClubChallengeCatalog,
        telemetry: const UserClubTelemetry(
          completedProfileFields: 3,
          totalProfileFields: 5,
        ),
      );

      final snap = controller.snapshot;
      expect(snap.verifiedPendingSilver, 0);
      expect(snap.available.length, 6);
      expect(snap.completed.length, 0);
      expect(snap.locked.length, 2);
      expect(
        snap.available.length + snap.completed.length + snap.locked.length,
        defaultClubChallengeCatalog.length,
      );

      final allSet = snap.all.firstWhere((c) => c.id == 'all_set');
      expect(allSet.state, ChallengeLifecycleState.inProgress);
      expect(allSet.formattedProgress, '3 of 5 fields');
    });

    test('completed profile becomes claimable and credits wallet idempotently', () async {
      final controller = ClubProgressController(initialSilver: 700);
      controller.syncWithTelemetry(
        catalog: defaultClubChallengeCatalog,
        telemetry: const UserClubTelemetry(
          completedProfileFields: 5,
          totalProfileFields: 5,
        ),
      );

      var snap = controller.snapshot;
      expect(snap.verifiedPendingSilver, 50);
      expect(snap.claimableOnly.map((c) => c.id), ['all_set']);

      final claimed = await controller.claimChallenge(
        challengeId: 'all_set',
        onServerClaim: (id, key) async {
          expect(id, 'all_set');
          expect(key, startsWith('all_set_'));
          return true;
        },
      );
      expect(claimed, isTrue);
      expect(controller.silverBalance, 750);

      snap = controller.snapshot;
      expect(snap.verifiedPendingSilver, 0);
      expect(snap.available.length, 5);
      expect(snap.completed.length, 1);
      expect(snap.locked.length, 2);
      expect(snap.earnedBadges, 1);
      expect(snap.totalBadges, 8);

      // Re-claiming is a no-op
      final reclaimed = await controller.claimChallenge(
        challengeId: 'all_set',
        onServerClaim: (_, _) async => true,
      );
      expect(reclaimed, isFalse);
      expect(controller.silverBalance, 750);
    });

    test('unlocks 14-day streak when consistency_starter completes', () {
      final controller = ClubProgressController();
      controller.syncWithTelemetry(
        catalog: defaultClubChallengeCatalog,
        telemetry: const UserClubTelemetry(
          activeDaysInLast28: 8,
          currentStreakDays: 8,
        ),
      );

      final snap = controller.snapshot;
      final streak14 = snap.all.firstWhere((c) => c.id == 'streak_14_day');
      final streak30 = snap.all.firstWhere((c) => c.id == 'streak_30_day');
      expect(streak14.state, ChallengeLifecycleState.inProgress);
      expect(streak30.state, ChallengeLifecycleState.locked);
    });
  });

  group('DynamicClubProfileScreen widget lifecycle', () {
    testWidgets('hides pending banner when incomplete, shows on complete, claims via modal', (
      tester,
    ) async {
      final controller = ClubProgressController(initialSilver: 700);
      controller.syncWithTelemetry(
        catalog: defaultClubChallengeCatalog,
        telemetry: const UserClubTelemetry(completedProfileFields: 3),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: DynamicClubProfileScreen(
            controller: controller,
            onRetryFetch: () {},
            onNavigateToAction: (_) {},
            onOpenSilverWallet: () {},
            onOpenGoldWallet: () {},
            onServerClaim: (_, _) async => true,
          ),
        ),
      );

      // State 01: Incomplete profile -> no pending banner, All set shows Complete
      expect(find.textContaining('ready to claim'), findsNothing);
      expect(find.text('Complete'), findsOneWidget);
      expect(find.text('0 of 8 badges earned'), findsOneWidget);

      // State 02: Profile verified complete -> pending banner appears
      controller.syncWithTelemetry(
        catalog: defaultClubChallengeCatalog,
        telemetry: const UserClubTelemetry(completedProfileFields: 5),
      );
      await tester.pumpAndSettle();

      expect(find.text('+50 Silver Coins ready to claim'), findsOneWidget);
      expect(find.text('Claim +50'), findsOneWidget);

      // Tap Claim -> UniversalRewardClaimDialog opens -> Claim +50 Silver Coins
      await tester.tap(find.text('Claim'));
      await tester.pumpAndSettle();

      expect(find.text('SILVER BADGE & REWARD UNLOCKED'), findsOneWidget);
      await tester.tap(find.text('Claim +50 Silver Coins'));
      await tester.pump(const Duration(milliseconds: 650));
      await tester.pumpAndSettle();

      // State 03: Claimed -> silver updated, banner gone, 1 of 8 badges earned
      expect(find.text('750'), findsOneWidget);
      expect(find.textContaining('ready to claim'), findsNothing);
      expect(find.text('1 of 8 badges earned'), findsOneWidget);
      expect(find.text('Claimed'), findsOneWidget);
    });

    testWidgets('error state hides stale completed pills and shows Retry progress', (
      tester,
    ) async {
      final controller = ClubProgressController();
      controller.setLoadError('Network timeout');
      var retried = false;

      await tester.pumpWidget(
        MaterialApp(
          home: DynamicClubProfileScreen(
            controller: controller,
            onRetryFetch: () => retried = true,
            onNavigateToAction: (_) {},
            onOpenSilverWallet: () {},
            onOpenGoldWallet: () {},
            onServerClaim: (_, _) async => true,
          ),
        ),
      );

      expect(find.text('Unable to verify challenge progress'), findsOneWidget);
      expect(find.text('Challenges & badges'), findsNothing);

      await tester.tap(find.text('Retry progress'));
      expect(retried, isTrue);
    });
  });
}
