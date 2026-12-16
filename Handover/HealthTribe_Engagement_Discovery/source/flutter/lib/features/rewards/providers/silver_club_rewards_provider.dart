import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const silverClubTaskCoins = <String, int>{
  'complete_profile': 100,
  'log_first_meal': 500,
  'connect_health': 500,
  'meal_challenge': 100,
};

typedef SyncSilverClub = Future<Map<String, dynamic>> Function(
  String account,
  bool claimBadge,
);

final syncSilverClubProvider = Provider<SyncSilverClub>((ref) {
  final api = ref.watch(apiClientProvider);
  return (account, claimBadge) =>
      api.post<Map<String, dynamic>>(
        '/api/wallet/silver-club/sync',
        body: {
          'expected_account': account,
          'claim_badge': claimBadge,
        },
      );
});

class SilverClubRewardsState {
  const SilverClubRewardsState({
    this.pending = const {},
    this.credited = const {},
    this.isSyncing = false,
    this.hasSyncError = false,
  });

  final Set<String> pending;
  final Set<String> credited;
  final bool isSyncing;
  final bool hasSyncError;

  int get pendingCoins => pending.fold(
    0,
    (total, task) => total + (silverClubTaskCoins[task] ?? 0),
  );
}

final silverClubRewardsProvider =
    StateNotifierProvider<SilverClubRewards, SilverClubRewardsState>((ref) {
      final account = ref.watch(walletAccountProvider);
      return SilverClubRewards(
        account: account,
        syncClub: ref.watch(syncSilverClubProvider),
        refreshWallet: () async {
          ref.invalidate(walletActivityProvider);
          ref.invalidate(walletCoinActivityProvider);
          ref.invalidate(walletFilteredActivityProvider);
          final balance = await ref.refresh(walletBalanceProvider.future);
          return balance != null && ref.read(walletAccountProvider) == account;
        },
      );
    });

class SilverClubRewards extends StateNotifier<SilverClubRewardsState> {
  SilverClubRewards({
    required String? account,
    required SyncSilverClub syncClub,
    required Future<bool> Function() refreshWallet,
  }) : _account = account,
       _syncClub = syncClub,
       _refreshWallet = refreshWallet,
       super(const SilverClubRewardsState());

  final String? _account;
  final SyncSilverClub _syncClub;
  final Future<bool> Function() _refreshWallet;
  Future<void> _previous = Future<void>.value();

  Future<bool> sync({
    required bool claimBadge,
    Set<String> completed = const {},
  }) {
    final operation = _previous.then((_) => _sync(claimBadge, completed));
    _previous = operation.then<void>((_) {});
    return operation;
  }

  Future<bool> _sync(bool claimBadge, Set<String> completed) async {
    final account = _account;
    if (account == null || !mounted) return false;
    final key = 'silver_club_pending_v1_$account';
    var pending = state.pending;
    var badgeClaimed = false;
    var credited = state.credited;
    final retryWallet = state.hasSyncError;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return false;
      final migratedKey = '${key}_manual_v2';
      if (prefs.getBool(migratedKey) != true) {
        if (completed.isEmpty) {
          await prefs.remove(key);
        }
        await prefs.setBool(migratedKey, true);
      }
      pending =
          {
                ...pending,
                ...?prefs.getStringList(key),
                if (claimBadge) ...completed,
              }
              .intersection(silverClubTaskCoins.keys.toSet());
      state = SilverClubRewardsState(
        pending: pending.difference(credited),
        credited: credited,
        isSyncing: true,
      );
      if (pending.isNotEmpty &&
          !await prefs.setStringList(key, pending.toList())) {
        throw StateError('Could not save pending Silver Club rewards');
      }
      if (!mounted) return false;
      final response = await _syncClub(account, claimBadge);
      if (!mounted) return false;
      badgeClaimed = response['badge_claimed'] == true;
      final confirmed = (response['credited_tasks'] as List)
          .whereType<String>()
          .toSet()
          .intersection(silverClubTaskCoins.keys.toSet());
      final hasNewCredit = confirmed.difference(credited).isNotEmpty;
      credited = confirmed;
      if (hasNewCredit || confirmed.intersection(pending).isNotEmpty ||
          retryWallet) {
        if (!await _refreshWallet() || !mounted) {
          throw StateError('Could not refresh the confirmed wallet');
        }
      }

      final remaining = pending.difference(confirmed);
      if (remaining.isEmpty && pending.isNotEmpty) {
        if (!await prefs.remove(key))
          throw StateError('Could not clear pending rewards');
      } else if (remaining.length != pending.length) {
        if (!await prefs.setStringList(key, remaining.toList())) {
          throw StateError('Could not update pending rewards');
        }
      }
      if (mounted) {
        state = SilverClubRewardsState(pending: remaining, credited: confirmed);
      }
      return badgeClaimed;
    } catch (_) {
      if (mounted) {
        state = SilverClubRewardsState(
          pending: pending.difference(credited),
          credited: credited,
          hasSyncError: true,
        );
      }
      return badgeClaimed;
    }
  }
}
