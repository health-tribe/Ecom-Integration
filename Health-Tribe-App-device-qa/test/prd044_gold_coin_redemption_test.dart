import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/commerce/data/models/cart_quote.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/commerce_repository.dart';

void main() {
  test('PRD-044: product coin benefit, wallet balance API, cart Gold Coin toggle, and safeguards', () async {
    final calls = <String>[];
    var useCoinsA = false;
    var walletStorageVersion = 'DENOMINATION_SPLIT';
    var paisePerGold = 100;
    var silverPerGold = 1000;

    final repo = ApiCommerceRepository((method, path, {body, headers}) async {
      calls.add('$method $path');

      if (method == 'GET' && path == '/api/commerce/products/prod-gc') {
        return const CommerceResponse(200, {
          'product': {
            'id': 'prod-gc',
            'name': 'Creatine Monohydrate',
            'brand_name': 'PeakLabs',
            'coin_redemption_enabled': true,
            'low_stock_threshold': 5,
            'configured_sections': <Map<String, dynamic>>[],
          },
          'media': <Map<String, dynamic>>[],
          'skus': [
            {
              'listing_id': 'listing-a',
              'sku_id': 'sku-a',
              'variant_name': '250 g',
              'selling_price_paise': 49900,
              'mrp_paise': 59900,
              'available_stock': 12,
              'stock_display_status': 'IN_STOCK',
              'max_redeemable_gold_coins': 25,
              'coin_benefit_paise': 2500,
              'effective_price_paise': 47400,
              'configured_sku_attributes': <Map<String, dynamic>>[],
            },
          ],
        });
      }

      if (method == 'GET' && path == '/api/wallet/balance') {
        return CommerceResponse(200, {
          'gold_balance': 22,
          'silver_balance': 0,
          'wallet_storage_version': walletStorageVersion,
          'silver_per_gold': silverPerGold,
          'paise_per_gold': paisePerGold,
        });
      }

      if (method == 'GET' && path == '/api/commerce/cart') {
        final eligible =
            walletStorageVersion == 'DENOMINATION_SPLIT' &&
            silverPerGold == 1000 &&
            paisePerGold == 100;
        final redeemedA = eligible && useCoinsA ? 22 : 0;
        final appliedPaiseA = redeemedA * 100;
        final payable = 69900 - appliedPaiseA;
        return CommerceResponse(200, {
          'items': [
            {
              'id': 'item-a',
              'listing_id': 'listing-a',
              'sku_id': 'sku-a',
              'product_name': 'Creatine Monohydrate',
              'variant_name': '250 g',
              'mrp_paise': 59900,
              'selling_price_paise': 49900,
              'quantity': 1,
              'available_stock': 12,
              'is_eligible': true,
              'use_gold_coins': eligible && useCoinsA,
              'redeemable_gc': eligible ? 22 : 0,
              'redeemed_gc': redeemedA,
              'gc_applied_paise': appliedPaiseA,
              'gc_reason': eligible ? null : 'Gold Coin redemption unavailable',
            },
            {
              'id': 'item-b',
              'listing_id': 'listing-b',
              'sku_id': 'sku-b',
              'product_name': 'Shaker Bottle',
              'variant_name': '700 ml',
              'mrp_paise': 25000,
              'selling_price_paise': 20000,
              'quantity': 1,
              'available_stock': 10,
              'is_eligible': true,
              'use_gold_coins': false,
              'redeemable_gc': 0,
              'redeemed_gc': 0,
              'gc_applied_paise': 0,
              'gc_reason': null,
            },
          ],
          'item_count': 2,
          'total_quantity': 2,
          'all_eligible': true,
          'subtotal_paise': 69900,
          'mrp_total_paise': 84900,
          'mrp_savings_paise': 15000,
          'delivery_fee_paise': 0,
          'platform_fee_paise': 0,
          'gross_savings_paise': 15000 + appliedPaiseA,
          'payable_paise': payable,
          'wallet_gold_balance': eligible ? 22 : 0,
          'wallet_coin_eligible': eligible,
          'gc_redeemed': redeemedA,
          'gc_discount_paise': appliedPaiseA,
          'silver_per_gold': silverPerGold,
          'paise_per_gold': paisePerGold,
          'bill': [
            {'label': 'Item total', 'paise': 69900},
            if (appliedPaiseA > 0) {'label': 'Gold Coins (22 GC)', 'paise': -appliedPaiseA},
          ],
          'savings': [
            {'label': 'Saving on MRP', 'paise': 15000},
            if (appliedPaiseA > 0) {'label': 'Gold Coin redemption', 'paise': appliedPaiseA},
          ],
          'currency_config_version': 8,
        });
      }

      if (method == 'PATCH' && path == '/api/commerce/cart/items/item-a') {
        useCoinsA = body?['use_gold_coins'] as bool? ?? false;
        return const CommerceResponse(200, {'id': 'item-a'});
      }

      return const CommerceResponse(404, {'detail': 'Not found'});
    });

    // 1. Product detail exposes max Gold Coins & effective price
    final prod = await repo.product('prod-gc');
    expect(prod.listings.single.gold, 25);
    expect(prod.listings.single.coinBenefitPaise, 2500);
    expect(prod.listings.single.effectivePricePaise, 47400);

    // 2. Cart reads wallet balance and supports applying + removing Gold Coins
    final cart0 = await repo.cart();
    expect(cart0.walletGc, 22);
    expect(cart0.walletCoinEligible, isTrue);
    expect(cart0.walletReservedGc, 0);
    expect(cart0.payablePaise, 69900);
    expect(cart0.lines[0].redeemableGc, 22);
    expect(cart0.lines[1].redeemableGc, 0);
    expect(calls, contains('GET /api/wallet/balance'));

    final cartApplied = await repo.updateCart(
      cart0.id,
      const CartAction('set_gc', id: 'item-a', selected: true),
    );
    expect(calls, contains('PATCH /api/commerce/cart/items/item-a'));
    expect(cartApplied.walletReservedGc, 22);
    expect(cartApplied.payablePaise, 67700);
    expect(cartApplied.lines[0].redeemedGc, 22);
    expect(cartApplied.lines[0].gcAppliedPaise, 2200);

    final cartRemoved = await repo.updateCart(
      cartApplied.id,
      const CartAction('set_gc', id: 'item-a', selected: false),
    );
    expect(cartRemoved.walletReservedGc, 0);
    expect(cartRemoved.payablePaise, 69900);

    // 3. Safeguard: currency mismatch disables wallet redemption
    paisePerGold = 1;
    final cartInvalidCurr = await repo.cart();
    expect(cartInvalidCurr.walletCoinEligible, isFalse);
    expect(cartInvalidCurr.walletGc, 0);
    expect(cartInvalidCurr.coinDisabledReason, isNotNull);

    // 4. Safeguard: LEGACY_COMBINED wallet disables wallet redemption
    paisePerGold = 100;
    walletStorageVersion = 'LEGACY_COMBINED';
    final cartLegacy = await repo.cart();
    expect(cartLegacy.walletCoinEligible, isFalse);
    expect(cartLegacy.walletGc, 0);
  });
}
