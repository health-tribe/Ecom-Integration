import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/features/offers/data/models/offer_product_model.dart';
import 'package:health_tribe_app/features/offers/presentation/screens/offer_detail_page.dart';
import 'package:health_tribe_app/features/offers/providers/offer_provider.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:health_tribe_app/features/rewards/widgets/club_wallet_ui.dart';

final walletGoldOffersProvider = FutureProvider.autoDispose<List<OfferProduct>>(
  (ref) {
    if (ref.watch(walletAccountProvider) == null) return const <OfferProduct>[];
    return ref
        .watch(offerRepositoryProvider)
        .fetchActiveOffers(forceRefresh: true);
  },
);

/// Displays Gold-coin redeemable offers on the Gold wallet screen.
class WalletRecommendedRewards extends ConsumerWidget {
  const WalletRecommendedRewards({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active =
        ref.watch(walletGoldOffersProvider).asData?.value ??
        const <OfferProduct>[];
    OfferProduct? find(bool Function(String) matches) {
      for (final item in active) {
        if (item.isActive &&
            item.isCoinRedeemable &&
            item.goldCoins > 0 &&
            (item.allowedCoinType == 'GOLD' ||
                item.allowedCoinType == 'BOTH') &&
            item.actionType == 'detail_page' &&
            matches(item.title.toLowerCase())) {
          return item;
        }
      }
      return null;
    }

    final whey = find(
      (title) => title.contains('whey') && title.contains('free'),
    );
    final tracking = find(
      (title) =>
          title.contains('meal tracking') &&
          RegExp(r'\b3\s*[- ]?\s*months?\b').hasMatch(title),
    );

    return ClubWalletPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Recommended rewards', style: clubWalletTitle),
          const SizedBox(height: 8),
          _RewardRow(
            icon: Icons.local_drink_outlined,
            title: 'Free Whey Protein',
            offer: whey,
          ),
          const Divider(height: 1, color: clubWalletBorder),
          _RewardRow(
            icon: Icons.document_scanner_outlined,
            title: '3 Months AI Meal Tracking',
            offer: tracking,
          ),
        ],
      ),
    );
  }
}

class _RewardRow extends ConsumerWidget {
  const _RewardRow({
    required this.icon,
    required this.title,
    required this.offer,
  });

  final IconData icon;
  final String title;
  final OfferProduct? offer;

  Future<void> _openOffer(BuildContext context, WidgetRef ref) async {
    final item = offer;
    if (item == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => OfferDetailPage(offer: item)),
    );
    if (context.mounted) {
      invalidateWalletAfterConversion(ref);
      ref.invalidate(walletGoldOffersProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon, color: clubWalletGold),
    title: Text(
      title,
      style: const TextStyle(
        color: clubWalletInk,
        fontSize: 14,
        fontWeight: FontWeight.w700,
      ),
    ),
    subtitle: Text(
      offer == null
          ? 'Offer unavailable'
          : '${coinNumber(offer!.goldCoins)} Gold Coins',
      style: clubWalletBody,
    ),
    trailing: TextButton(
      onPressed: offer == null ? null : () => _openOffer(context, ref),
      child: const Text('Redeem'),
    ),
  );
}
