import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_balance.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:health_tribe_app/features/rewards/widgets/reward_coin_image.dart';
import 'package:intl/intl.dart';

const _clubWalletMuted = Color(0xFFB5B7C1);

/// Wallet summary card shown on the pre-claim Health Tribe Club screen.
class ClubWalletCard extends ConsumerWidget {
  const ClubWalletCard({super.key, required this.onActivityTap});

  final ValueChanged<WalletCoin> onActivityTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wallet = ref.watch(walletBalanceProvider);
    final formatter = NumberFormat.decimalPattern(
      Localizations.localeOf(context).toString(),
    );
    return Card(
      color: const Color(0xFF1B1E25),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Color(0xFF444850)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Text(
              'Wallet',
              style: TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          wallet.when(
            skipLoadingOnRefresh: false,
            loading: () => const Padding(
              padding: EdgeInsets.all(20),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (_, _) => Column(
              children: [
                const Text(
                  'Could not load wallet balances.',
                  style: TextStyle(color: _clubWalletMuted),
                ),
                TextButton(
                  onPressed: () => ref.invalidate(walletBalanceProvider),
                  child: const Text('Retry'),
                ),
              ],
            ),
            data: (balance) {
              if (balance == null) {
                return const Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: Text(
                    'Sign in to view your wallet.',
                    style: TextStyle(color: _clubWalletMuted),
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!balance.hasSeparateBalances)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        'Combined wallet breakdown',
                        style: TextStyle(color: _clubWalletMuted),
                      ),
                    ),
                  _WalletBalanceRow(
                    label: balance.hasSeparateBalances
                        ? 'Silver Coins balance'
                        : 'Silver Coins',
                    amount: formatter.format(balance.silver),
                    coin: const RewardCoinImage.silver(width: 32, height: 32),
                    onTap: () => onActivityTap(WalletCoin.silver),
                  ),
                  _WalletBalanceRow(
                    label: balance.hasSeparateBalances
                        ? 'Gold Coins balance'
                        : 'Gold Coins',
                    amount: formatter.format(balance.gold),
                    coin: const RewardCoinImage.gold(width: 32, height: 32),
                    onTap: () => onActivityTap(WalletCoin.gold),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _WalletBalanceRow extends StatelessWidget {
  const _WalletBalanceRow({
    required this.label,
    required this.amount,
    required this.coin,
    required this.onTap,
  });

  final String label;
  final String amount;
  final RewardCoinImage coin;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: coin,
      title: Text(label, style: const TextStyle(color: _clubWalletMuted)),
      subtitle: Text(
        amount,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 24,
          fontWeight: FontWeight.w800,
        ),
      ),
      trailing: const Icon(Icons.chevron_right, color: Colors.white),
      onTap: onTap,
    );
  }
}
