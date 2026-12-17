import 'package:flutter/material.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_conversion.dart';
import 'package:health_tribe_app/features/rewards/widgets/club_wallet_ui.dart';

/// Confirmation banner shown after a Silver -> Gold coin conversion completes.
class WalletConversionSuccessBanner extends StatelessWidget {
  const WalletConversionSuccessBanner({super.key, required this.receipt});

  final WalletConversionReceipt receipt;

  @override
  Widget build(BuildContext context) => ClubWalletPanel(
    color: const Color(0xFF064E3B).withValues(alpha: .35),
    child: Row(
      children: [
        const Icon(
          Icons.check_circle_rounded,
          color: clubWalletEmerald,
          size: 28,
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Conversion Successful!', style: clubWalletTitle),
              Text(
                '+${coinNumber(receipt.gold)} Gold Coins Added',
                style: const TextStyle(
                  color: Color(0xFF76DFB9),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
