import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/features/auth/domain/auth_controller.dart';
import 'package:health_tribe_app/features/auth/domain/auth_state.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_balance.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_transaction.dart';
import 'package:health_tribe_app/features/rewards/services/wallet_service.dart';

final walletAccountProvider = Provider<String?>((ref) {
  return ref.watch(
    authControllerProvider.select(
      (auth) => switch (auth) {
        Authenticated(:final userId) || Refreshing(:final userId) => userId,
        _ => null,
      },
    ),
  );
});

final _walletServiceProvider = Provider<WalletService>((ref) {
  return WalletService(ref.watch(apiClientProvider));
});

final walletBalanceProvider = FutureProvider.autoDispose<WalletBalance?>((ref) {
  if (ref.watch(walletAccountProvider) == null) return null;
  return ref.watch(_walletServiceProvider).getBalance();
});

final walletActivityProvider = FutureProvider.autoDispose
    .family<WalletActivityPage?, int>((ref, offset) {
      if (ref.watch(walletAccountProvider) == null) return null;
      return ref.watch(_walletServiceProvider).getActivity(offset: offset);
    });

final walletCoinActivityProvider = FutureProvider.autoDispose
    .family<WalletActivityPage?, ({int offset, WalletCoin coin})>((ref, page) {
      if (ref.watch(walletAccountProvider) == null) return null;
      return ref
          .watch(_walletServiceProvider)
          .getActivity(offset: page.offset, coin: page.coin);
    });

final silverClubMilestonesProvider =
    FutureProvider.autoDispose<SilverClubMilestones?>((ref) {
      if (ref.watch(walletAccountProvider) == null) return null;
      return ref.watch(_walletServiceProvider).getSilverClubMilestones();
    });

final walletFilteredActivityProvider = FutureProvider.autoDispose
    .family<
      WalletActivityPage?,
      ({int offset, WalletCoin? coin, WalletActivityFilter filter})
    >((ref, page) {
      if (ref.watch(walletAccountProvider) == null) return null;
      return ref
          .watch(_walletServiceProvider)
          .getActivity(
            offset: page.offset,
            coin: page.coin,
            filter: page.filter,
          );
    });

void invalidateWalletAfterConversion(WidgetRef ref) {
  ref.invalidate(walletBalanceProvider);
  ref.invalidate(walletActivityProvider);
  ref.invalidate(walletCoinActivityProvider);
  ref.invalidate(walletFilteredActivityProvider);
}
