import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/commerce_repository.dart';

void main() {
  test('PRD-046: parses optional Silver & Gold purchase rewards on product & cart and hides when NONE', () async {
    var rewardsEnabled = true;

    final repo = ApiCommerceRepository((method, path, {body, headers}) async {
      if (method == 'GET' && path == '/api/commerce/products/prod-rwd') {
        return CommerceResponse(200, {
          'product': {
            'id': 'prod-rwd',
            'name': 'PureLeaf Infusion',
            'brand_name': 'Sipwise',
            'coin_redemption_enabled': false,
            'low_stock_threshold': 5,
            'configured_sections': <Map<String, dynamic>>[],
            'purchase_reward': rewardsEnabled
                ? {
                    'reward_type': 'SILVER',
                    'reward_mode': 'PERCENT',
                    'max_estimated_coins': 1500,
                  }
                : null,
          },
          'media': <Map<String, dynamic>>[],
          'skus': [
            {
              'listing_id': 'listing-1',
              'sku_id': 'sku-1',
              'variant_name': '100 g',
              'selling_price_paise': 30000,
              'mrp_paise': 35000,
              'available_stock': 10,
              'stock_display_status': 'IN_STOCK',
              'configured_sku_attributes': <Map<String, dynamic>>[],
              'purchase_reward': rewardsEnabled
                  ? {
                      'reward_type': 'SILVER',
                      'reward_mode': 'PERCENT',
                      'estimated_coins': 1500,
                      'summary_label': 'Earn 1500 Silver Coins',
                    }
                  : null,
            },
          ],
        });
      }

      if (method == 'GET' && path == '/api/wallet/balance') {
        return const CommerceResponse(200, {
          'gold_balance': 22,
          'silver_balance': 0,
          'wallet_storage_version': 'DENOMINATION_SPLIT',
          'silver_per_gold': 1000,
          'paise_per_gold': 100,
        });
      }

      if (method == 'GET' && path == '/api/commerce/cart') {
        return CommerceResponse(200, {
          'items': [
            {
              'id': 'item-1',
              'listing_id': 'listing-1',
              'sku_id': 'sku-1',
              'product_name': 'PureLeaf Infusion',
              'variant_name': '100 g',
              'mrp_paise': 35000,
              'selling_price_paise': 30000,
              'quantity': 1,
              'available_stock': 10,
              'is_eligible': true,
              'use_gold_coins': false,
              'redeemable_gc': 0,
              'redeemed_gc': 0,
              'gc_applied_paise': 0,
              'purchase_reward': rewardsEnabled
                  ? {
                      'reward_type': 'SILVER',
                      'estimated_coins': 1500,
                    }
                  : null,
            },
          ],
          'subtotal_paise': 30000,
          'mrp_savings_paise': 5000,
          'payable_paise': 30000,
          'estimated_rewards': rewardsEnabled
              ? {
                  'silver_coins': 1500,
                  'gold_coins': 8,
                  'has_rewards': true,
                }
              : {
                  'silver_coins': 0,
                  'gold_coins': 0,
                  'has_rewards': false,
                },
          'bill': [
            {'label': 'Item total', 'paise': 30000},
          ],
          'savings': [
            {'label': 'Saving on MRP', 'paise': 5000},
          ],
        });
      }

      return const CommerceResponse(404, {});
    });

    final pEnabled = await repo.product('prod-rwd');
    expect(pEnabled.listings.single.purchaseReward, isNotNull);
    expect(pEnabled.listings.single.purchaseReward!.isSilver, true);
    expect(pEnabled.listings.single.purchaseReward!.estimatedCoins, 1500);

    final cEnabled = await repo.cart();
    expect(cEnabled.estimatedSilverReward, 1500);
    expect(cEnabled.estimatedGoldReward, 8);
    expect(cEnabled.lines.single.rewardType, 'SILVER');
    expect(cEnabled.lines.single.rewardCoins, 1500);

    rewardsEnabled = false;
    final pDisabled = await repo.product('prod-rwd');
    expect(pDisabled.listings.single.purchaseReward, isNull);

    final cDisabled = await repo.cart();
    expect(cDisabled.estimatedSilverReward, 0);
    expect(cDisabled.estimatedGoldReward, 0);
    expect(cDisabled.lines.single.rewardCoins, 0);
  });
}
