import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_balance.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_transaction.dart';

class WalletService {
  const WalletService(this._client);

  final ApiClient _client;

  Future<WalletBalance> getBalance() async {
    final json = await _client.get<Map<String, dynamic>>('/api/wallet/balance');
    return WalletBalance.fromJson(json);
  }

  Future<WalletActivityPage> getActivity({
    required int offset,
    WalletCoin? coin,
    WalletActivityFilter filter = WalletActivityFilter.all,
  }) async {
    final json = await _client.get<Map<String, dynamic>>(
      '/api/wallet/transactions',
      query: {
        'offset': offset,
        if (coin != null) 'denomination': coin.name.toUpperCase(),
        if (filter.apiValue != null) 'flow': filter.apiValue,
      },
    );
    if (coin != null && json['denomination'] != coin.name.toUpperCase()) {
      throw const FormatException('Coin-specific activity is unavailable.');
    }
    if (filter.apiValue != null && json['flow'] != filter.apiValue) {
      throw const FormatException('Activity filter is unavailable.');
    }
    return WalletActivityPage.fromJson(json);
  }

  Future<SilverClubMilestones> getSilverClubMilestones() async {
    final json = await _client.get<Map<String, dynamic>>(
      '/api/wallet/silver-club/progress',
    );
    return SilverClubMilestones.fromJson(json);
  }
}
