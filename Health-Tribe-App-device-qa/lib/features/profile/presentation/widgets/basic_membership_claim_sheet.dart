import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/whey_reward_details_page.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/silver_activation_sheet.dart';
import 'package:health_tribe_app/features/profile/providers/membership_provider.dart';
import 'package:health_tribe_app/features/rewards/providers/silver_club_rewards_provider.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';

const Color _sheetMutedColor = Color(0xFFB5B7C1);

/// Shows the Basic Membership claim bottom-sheet drawer.
///
/// Returns `true` when the user taps `Claim Basic Membership for free`.
Future<bool> showBasicMembershipClaimSheet(BuildContext context) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF1B1E25),
    builder: (sheetContext) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Unlock Basic Membership for free',
              style: TextStyle(
                color: Colors.white,
                fontSize: 24,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Claim your free Basic Membership to unlock four steps that '
              'earn Silver Coins in your wallet.',
              style: TextStyle(color: _sheetMutedColor),
            ),
            const SizedBox(height: 20),
            ClubPrimaryButton(
              label: 'Claim Basic Membership for free',
              metallic: true,
              onPressed: () => Navigator.of(sheetContext).pop(true),
            ),
            TextButton(
              onPressed: () => Navigator.of(sheetContext).pop(false),
              child: const Text(
                'Maybe later',
                style: TextStyle(color: _sheetMutedColor),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  return result ?? false;
}

/// Runs the Basic Membership claim flow and shows the activation celebration.
Future<bool> claimBasicMembership({
  required BuildContext context,
  required WidgetRef ref,
  FutureOr<void> Function()? onClaimed,
}) async {
  final account = ref.read(walletAccountProvider);
  if (account == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Sign in to claim your Basic Membership.'),
      ),
    );
    return false;
  }

  final confirmed = await ref
      .read(silverClubRewardsProvider.notifier)
      .sync(claimBadge: true);
  if (!context.mounted || ref.read(walletAccountProvider) != account) {
    return false;
  }

  if (!confirmed) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Could not confirm your Basic Membership. Try again.'),
      ),
    );
    return false;
  }

  final saved = ref.read(profileMembershipProvider).isClaimed ||
      await ref.read(profileMembershipProvider.notifier).claimSilverBadge();
  if (!context.mounted || ref.read(walletAccountProvider) != account) {
    return false;
  }

  if (!saved) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Could not save your Basic Membership. Try again.'),
      ),
    );
    return false;
  }

  if (onClaimed != null) {
    unawaited(Future.sync(onClaimed));
  }
  await showSilverActivationSuccess(context);
  return true;
}
