import 'package:flutter/material.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_balance.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_conversion.dart';
import 'package:health_tribe_app/features/rewards/widgets/club_wallet_ui.dart';
import 'package:health_tribe_app/features/rewards/widgets/reward_coin_image.dart';

/// Displays the hero card for either Silver or Gold coin balances.
class WalletBalanceHero extends StatelessWidget {
  const WalletBalanceHero({
    super.key,
    required this.coin,
    required this.balance,
    this.receipt,
  });

  final WalletCoin coin;
  final WalletBalance? balance;
  final WalletConversionReceipt? receipt;

  @override
  Widget build(BuildContext context) {
    final silver = coin == WalletCoin.silver;
    final value = silver ? balance?.silver : balance?.gold;
    final rate = balance?.silverPerGold;
    final fg = silver ? clubWalletInk : const Color(0xFF451A03);
    final detail = !silver && receipt != null
        ? 'You converted ${coinNumber(receipt!.silver)} Silver Coins into ${coinNumber(receipt!.gold)} Gold Coins.'
        : balance?.hasSeparateBalances == false
        ? 'Combined wallet breakdown'
        : silver && value != null && rate != null && rate > 0
        ? '≈ ${coinNumber(value ~/ rate)} Gold Coins (Rate: $rate:1)'
        : null;

    return ClubWalletPanel(
      gradient: silver ? null : clubGoldGradient,
      child: Row(
        children: [
          if (silver)
            const RewardCoinImage.silver(width: 58, height: 58)
          else
            const RewardCoinImage.gold(width: 58, height: 58),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClubWalletLabel(
                  silver ? 'SILVER COINS BALANCE' : 'GOLD COINS BALANCE',
                  color: fg,
                ),
                const SizedBox(height: 5),
                Text(
                  value == null ? '—' : coinNumber(value),
                  style: TextStyle(
                    color: fg,
                    fontSize: 39,
                    height: 1.1,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                if (detail != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Text(
                      detail,
                      style: clubWalletBody.copyWith(
                        color: silver ? clubWalletMuted : fg,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
