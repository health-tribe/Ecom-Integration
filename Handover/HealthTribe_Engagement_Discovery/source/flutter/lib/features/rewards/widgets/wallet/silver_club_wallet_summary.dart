import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_balance.dart';
import 'package:health_tribe_app/features/rewards/providers/silver_club_rewards_provider.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:health_tribe_app/features/rewards/utils/wallet_navigation.dart';
import 'package:health_tribe_app/features/rewards/widgets/club_wallet_ui.dart';
import 'package:health_tribe_app/features/rewards/widgets/reward_coin_image.dart';
import 'package:health_tribe_app/features/rewards/widgets/silver_coins_claim_dialog.dart';
import 'package:intl/intl.dart';

/// Wallet summary panel shown on the Silver Club profile screen.
class SilverClubWalletSummary extends ConsumerWidget {
  const SilverClubWalletSummary({
    super.key,
    required this.onOpen,
    required this.onSync,
  });

  final ValueChanged<WalletCoin> onOpen;
  final FutureOr<void> Function() onSync;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wallet = ref.watch(walletBalanceProvider);
    final rewards = ref.watch(silverClubRewardsProvider);
    final balance = wallet.isLoading ? null : wallet.asData?.value;
    final price = balance?.lifetimeEarnedInr ?? 0;
    final amounts = NumberFormat.decimalPattern('en_IN');

    return ClubWalletPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Tooltip(
                  message:
                      'Lifetime coins earned valued at the current conversion rate.',
                  child: ClubWalletLabel(
                    'LIFETIME EARNINGS',
                    color: clubWalletInk,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  NumberFormat.currency(
                    locale: 'en_IN',
                    symbol: '₹',
                    decimalDigits: price % 1 == 0 ? 0 : 2,
                  ).format(price),
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                    color: clubWalletInk,
                    fontSize: 31,
                    height: 1.05,
                    fontWeight: FontWeight.w900,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, color: clubWalletBorder),
          ),
          for (final coin in WalletCoin.values)
            _CoinRow(
              coin: coin,
              amount: balance == null
                  ? '—'
                  : amounts.format(coin == WalletCoin.silver ? balance.silver : balance.gold),
              onTap: () => onOpen(coin),
            ),
          if (balance != null && !balance.hasSeparateBalances)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Combined wallet breakdown', style: clubWalletBody),
            ),
          if (wallet.isLoading && balance == null)
            const LinearProgressIndicator(minHeight: 2)
          else if (wallet.hasError)
            TextButton(
              onPressed: () => ref.invalidate(walletBalanceProvider),
              child: const Text('Retry balances'),
            ),
          if (rewards.pendingCoins > 0 || rewards.hasSyncError)
            Row(
              children: [
                Expanded(
                  child: Text(
                    rewards.pendingCoins > 0
                        ? '+${amounts.format(rewards.pendingCoins)} Silver Coins pending'
                        : 'Rewards sync unavailable',
                    style: clubWalletBody,
                  ),
                ),
                TextButton(
                  onPressed: rewards.isSyncing
                      ? null
                      : rewards.pendingCoins > 0
                      ? () {
                          final account = ref.read(walletAccountProvider);
                          if (account == null) return;
                          final pendingTasks = rewards.pending;
                          final pendingCoins = rewards.pendingCoins;
                          showSilverCoinsClaimPopup(
                            context,
                            coinsToClaim: pendingCoins,
                            currentSilverBalance: balance?.silver,
                            rewardSourceTitle:
                                'Completed Silver Club onboarding tasks.',
                            onCoinsClaimed: () async {
                              if (!context.mounted ||
                                  ref.read(walletAccountProvider) != account) return false;
                              await onSync();
                              return context.mounted &&
                                  ref.read(walletAccountProvider) == account &&
                                  ref.read(silverClubRewardsProvider).credited
                                      .containsAll(pendingTasks);
                            },
                            onConvertToGold: balance?.hasSeparateBalances != true
                                ? null
                                : () {
                                    if (!context.mounted ||
                                        ref.read(walletAccountProvider) != account) return;
                                    final confirmedBalance = ref.read(walletBalanceProvider).asData?.value;
                                    if (confirmedBalance == null) return;
                                    unawaited(
                                      openSilverConversionFlow(
                                        context: context,
                                        ref: ref,
                                        account: account,
                                        silverBalance: confirmedBalance.silver,
                                      ),
                                    );
                                  },
                          );
                        }
                      : () => onSync(),
                  child: Text(rewards.pendingCoins > 0 ? 'Claim' : 'Sync'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _CoinRow extends StatelessWidget {
  const _CoinRow({
    required this.coin,
    required this.amount,
    required this.onTap,
  });

  final WalletCoin coin;
  final String amount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isSilver = coin == WalletCoin.silver;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            if (isSilver)
              const RewardCoinImage.silver(width: 34, height: 34)
            else
              const RewardCoinImage.gold(width: 34, height: 34),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClubWalletLabel(
                    isSilver ? 'SILVER COINS BALANCE' : 'GOLD COINS BALANCE',
                  ),
                  const SizedBox(height: 3),
                  Text(
                    amount,
                    style: const TextStyle(
                      color: clubWalletInk,
                      fontSize: 26,
                      height: 1,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: clubWalletInk,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}
