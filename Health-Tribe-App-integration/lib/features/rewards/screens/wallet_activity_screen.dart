import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/features/customer_support/presentation/support_navigation.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_balance.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_conversion.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_transaction.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:health_tribe_app/features/rewards/utils/wallet_navigation.dart';
import 'package:health_tribe_app/features/rewards/widgets/club_wallet_ui.dart';
import 'package:health_tribe_app/features/rewards/widgets/wallet/wallet_activity_ledger.dart';
import 'package:health_tribe_app/features/rewards/widgets/wallet/wallet_balance_hero.dart';
import 'package:health_tribe_app/features/rewards/widgets/wallet/wallet_conversion_success_banner.dart';
import 'package:health_tribe_app/features/rewards/widgets/wallet/wallet_recommended_rewards.dart';

export 'package:health_tribe_app/features/rewards/widgets/wallet/wallet_recommended_rewards.dart'
    show walletGoldOffersProvider;

class WalletActivityScreen extends ConsumerWidget {
  const WalletActivityScreen({
    super.key,
    this.coin,
    this.receipt,
    this.receiptAccount,
    this.onBackToProfile,
  });

  final WalletCoin? coin;
  final WalletConversionReceipt? receipt;
  final String? receiptAccount;
  final VoidCallback? onBackToProfile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(walletAccountProvider);
    final title = switch (coin) {
      WalletCoin.silver => 'Silver Coins',
      WalletCoin.gold => 'Gold Coins Balance',
      null => 'Wallet activity',
    };
    final profile = onBackToProfile;
    return ClubWalletFrame(
      title: title,
      actions: [
        IconButton(
          tooltip: 'Wallet & rewards support',
          onPressed: () => CustomerSupportNavigator.openFromWallet(
            context,
            ref,
            walletAccountId: account ?? '',
          ),
          icon: const Icon(Icons.help_outline_rounded, size: 20),
        ),
      ],
      bottom: coin != WalletCoin.gold
          ? null
          : ClubMetalButton(
              'Back to Profile',
              onTap: profile ?? () => Navigator.maybePop(context),
            ),
      body: account == null
          ? const Center(
              child: Text(
                'Sign in to view your wallet.',
                style: clubWalletBody,
              ),
            )
          : _WalletPage(
              key: ValueKey(account),
              account: account,
              coin: coin,
              receipt: receiptAccount == account ? receipt : null,
            ),
    );
  }
}

class _WalletPage extends ConsumerStatefulWidget {
  const _WalletPage({
    super.key,
    required this.account,
    required this.coin,
    this.receipt,
  });

  final String account;
  final WalletCoin? coin;
  final WalletConversionReceipt? receipt;

  @override
  ConsumerState<_WalletPage> createState() => _WalletPageState();
}

class _WalletPageState extends ConsumerState<_WalletPage> {
  int _offset = 0;
  WalletActivityFilter _filter = WalletActivityFilter.all;
  bool _opening = false;

  Future<void> _openConversion(int balance) async {
    if (_opening) return;
    _opening = true;
    try {
      await openSilverConversionFlow(
        context: context,
        ref: ref,
        account: widget.account,
        silverBalance: balance,
        popOriginOnBackToProfile: true,
      );
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final coin = widget.coin;
    final isSilver = coin == WalletCoin.silver;
    final balanceAsync = coin == null ? null : ref.watch(walletBalanceProvider);
    final balance =
        (balanceAsync?.isLoading == false ? balanceAsync?.asData?.value : null) ??
        widget.receipt?.balance;
    final receipt = widget.receipt;
    final activityProvider = switch (coin) {
      null when _filter == WalletActivityFilter.all => walletActivityProvider(
        _offset,
      ),
      null => walletFilteredActivityProvider((
        offset: _offset,
        coin: null,
        filter: _filter,
      )),
      _ when _filter == WalletActivityFilter.all => walletCoinActivityProvider((
        offset: _offset,
        coin: coin,
      )),
      _ => walletFilteredActivityProvider((
        offset: _offset,
        coin: coin,
        filter: _filter,
      )),
    };
    final activity = ref.watch(activityProvider);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: RefreshIndicator(
          onRefresh: () async {
            if (coin != null) ref.invalidate(walletBalanceProvider);
            if (coin == WalletCoin.gold) {
              ref.invalidate(walletGoldOffersProvider);
            }
            try {
              await ref.refresh(activityProvider.future).then<void>((_) {});
            } catch (_) {
              // The ledger shows its own retry state.
            }
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              if (receipt != null) ...[
                WalletConversionSuccessBanner(receipt: receipt),
                const SizedBox(height: 14),
              ],
              if (coin != null) ...[
                WalletBalanceHero(
                  coin: coin,
                  balance: balance,
                  receipt: receipt,
                ),
                if (balanceAsync?.hasError == true)
                  TextButton(
                    onPressed: () => ref.invalidate(walletBalanceProvider),
                    child: const Text('Retry balance'),
                  ),
                const SizedBox(height: 16),
              ],
              if (isSilver) ...[
                ClubWalletPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const ClubWalletLabel('CONVERSION QUICK ACTION'),
                      const SizedBox(height: 8),
                      const Text(
                        'Convert Silver to Gold Coins',
                        style: clubWalletTitle,
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Exchange Silver Coins for Gold Coins to use on eligible rewards.',
                        style: clubWalletBody,
                      ),
                      const SizedBox(height: 14),
                      ClubMetalButton(
                        'Convert to Gold Coins',
                        arrow: true,
                        onTap: () => _openConversion(balance?.silver ?? 0),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
              ],
              if (coin == WalletCoin.gold) ...[
                const WalletRecommendedRewards(),
                const SizedBox(height: 16),
              ],
              if (isSilver || coin == null) ...[
                const Text('Earnings & usage history', style: clubWalletTitle),
                const SizedBox(height: 9),
                Wrap(
                  spacing: 7,
                  children: [
                    for (final filter in WalletActivityFilter.values)
                      ChoiceChip(
                        label: Text(filter.label),
                        selected: filter == _filter,
                        onSelected: (_) => setState(() {
                          _filter = filter;
                          _offset = 0;
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 9),
              ],
              ClubWalletPanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (coin == WalletCoin.gold)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: Text(
                          'Transaction history',
                          style: clubWalletTitle,
                        ),
                      ),
                    activity.when(
                      skipLoadingOnRefresh: false,
                      loading: () => const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                      error: (_, _) => Column(
                        children: [
                          const Text(
                            'Could not load wallet activity.',
                            style: clubWalletBody,
                          ),
                          TextButton(
                            onPressed: () => ref.invalidate(activityProvider),
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                      data: (page) => WalletActivityLedger(
                        page: page,
                        onPage: (offset) => setState(() => _offset = offset),
                      ),
                    ),
                  ],
                ),
              ),
              if (coin != null)
                TextButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => const WalletActivityScreen(),
                    ),
                  ),
                  child: const Text('View all activity'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
