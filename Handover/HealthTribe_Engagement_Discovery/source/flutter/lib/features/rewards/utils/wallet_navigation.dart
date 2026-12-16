import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_balance.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_conversion.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:health_tribe_app/features/rewards/screens/silver_conversion_screen.dart';
import 'package:health_tribe_app/features/rewards/screens/wallet_activity_screen.dart';

/// Runs the Silver -> Gold conversion flow and opens the Gold wallet receipt
/// screen on completion.
///
/// When [popOriginOnBackToProfile] is true (e.g. when launched from the Silver
/// wallet activity screen), tapping "Back to Profile" on the Gold wallet screen
/// pops both the Gold screen and the originating Silver screen to return directly
/// to the profile/club screen.
Future<void> openSilverConversionFlow({
  required BuildContext context,
  required WidgetRef ref,
  required String account,
  required int silverBalance,
  bool popOriginOnBackToProfile = false,
}) async {
  final navigator = Navigator.of(context);
  final originRoute = ModalRoute.of(context);

  final receipt = await navigator.push<WalletConversionReceipt>(
    MaterialPageRoute<WalletConversionReceipt>(
      builder: (_) => SilverConversionScreen(
        account: account,
        silverBalance: silverBalance,
      ),
    ),
  );
  if (!context.mounted ||
      receipt == null ||
      ref.read(walletAccountProvider) != account) {
    return;
  }

  await navigator.push<void>(
    MaterialPageRoute<void>(
      builder: (_) => WalletActivityScreen(
        coin: WalletCoin.gold,
        receipt: receipt,
        receiptAccount: account,
        onBackToProfile: () {
          if (originRoute == null || !originRoute.isActive) {
            navigator.maybePop();
            return;
          }
          navigator.popUntil((route) => identical(route, originRoute));
          if (popOriginOnBackToProfile) {
            navigator.maybePop();
          }
        },
      ),
    ),
  );
}
