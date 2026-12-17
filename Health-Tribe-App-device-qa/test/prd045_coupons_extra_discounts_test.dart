import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/commerce/data/models/cart_quote.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/commerce_repository.dart';

void main() {
  test('PRD-045: product offers, coupon apply/remove, automatic discounts, and Gold Coin ordering', () async {
    final calls = <String>[];
    String? appliedCode;

    final repo = ApiCommerceRepository((method, path, {body, headers}) async {
      calls.add('$method $path');

      if (method == 'GET' && path == '/api/commerce/products/prod-offer') {
        return const CommerceResponse(200, {
          'product': {
            'id': 'prod-offer',
            'name': 'Sipwise Smart Bottle',
            'brand_name': 'Sipwise',
            'coin_redemption_enabled': true,
            'low_stock_threshold': 5,
            'configured_sections': <Map<String, dynamic>>[],
            'applicable_offers': [
              {
                'id': 'cpn-1',
                'code': 'SIP100',
                'title': 'Flat ₹100 Off',
                'subtitle': 'Brand promo',
                'application_mode': 'COUPON',
                'summary_label': 'Flat ₹100 off (min ₹999)',
                'stackable_with_coins': true,
                'funding_source': 'BRAND',
              },
              {
                'id': 'auto-1',
                'code': 'AUTO-HT20',
                'title': 'Extra ₹20 Off',
                'subtitle': 'Auto discount',
                'application_mode': 'AUTOMATIC',
                'summary_label': 'Flat ₹20 off',
                'stackable_with_coins': true,
                'funding_source': 'HEALTH_TRIBE',
              },
            ],
          },
          'media': <Map<String, dynamic>>[],
          'skus': [
            {
              'listing_id': 'listing-1',
              'sku_id': 'sku-1',
              'variant_name': '500 ml',
              'selling_price_paise': 100000,
              'mrp_paise': 120000,
              'available_stock': 5,
              'stock_display_status': 'IN_STOCK',
              'max_redeemable_gold_coins': 50,
              'coin_benefit_paise': 5000,
              'effective_price_paise': 95000,
              'configured_sku_attributes': <Map<String, dynamic>>[],
            },
          ],
        });
      }

      if (method == 'POST' && path == '/api/commerce/cart/coupon') {
        appliedCode = (body?['code'] ?? '').toString().toUpperCase();
        return const CommerceResponse(200, {'ok': true});
      }

      if (method == 'DELETE' && path == '/api/commerce/cart/coupon') {
        appliedCode = null;
        return const CommerceResponse(200, {'ok': true});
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
        final couponDisc = appliedCode == 'SIP100' ? 10000 : 0;
        const autoDisc = 2000;
        const gcDisc = 2200;
        final payable = 100000 - couponDisc - autoDisc - gcDisc;
        return CommerceResponse(200, {
          'items': [
            {
              'id': 'item-1',
              'listing_id': 'listing-1',
              'sku_id': 'sku-1',
              'product_name': 'Sipwise Smart Bottle',
              'variant_name': '500 ml',
              'mrp_paise': 120000,
              'selling_price_paise': 100000,
              'quantity': 1,
              'available_stock': 5,
              'is_eligible': true,
              'use_gold_coins': true,
              'redeemable_gc': 22,
              'redeemed_gc': 22,
              'gc_applied_paise': gcDisc,
            },
          ],
          'subtotal_paise': 100000,
          'mrp_savings_paise': 20000,
          'coupon_discount_paise': couponDisc,
          'automatic_discount_paise': autoDisc,
          'total_discount_paise': couponDisc + autoDisc,
          'gross_savings_paise': 20000 + couponDisc + autoDisc + gcDisc,
          'payable_paise': payable,
          'can_enter_coupon': true,
          'wallet_gold_balance': 22,
          'wallet_coin_eligible': true,
          'gc_redeemed': 22,
          'gc_discount_paise': gcDisc,
          'silver_per_gold': 1000,
          'paise_per_gold': 100,
          'available_coupons': [
            {
              'id': 'cpn-1',
              'title': 'SIP100',
              'subtitle': couponDisc > 0 ? '₹100 discount applied' : 'Flat ₹100 off',
              'kind': 'COUPON',
              'eligible': true,
              'selected': couponDisc > 0,
            },
          ],
          'automatic_offers': [
            {
              'id': 'auto-1',
              'title': 'Extra ₹20 Off',
              'subtitle': 'Auto-applied · ₹20 off',
              'kind': 'CASH_DISCOUNT',
              'eligible': true,
              'selected': true,
            },
          ],
          'bill': [
            {'label': 'Item total', 'paise': 100000},
            if (couponDisc > 0) {'label': 'Coupon (SIP100)', 'paise': -couponDisc},
            {'label': 'Extra discount (Extra ₹20 Off)', 'paise': -autoDisc},
            {'label': 'Gold Coins (22 GC)', 'paise': -gcDisc},
          ],
          'savings': [
            {'label': 'Saving on MRP', 'paise': 20000},
            if (couponDisc > 0) {'label': 'Coupon (SIP100)', 'paise': couponDisc},
            {'label': 'Extra automatic discount', 'paise': autoDisc},
            {'label': 'Gold Coin redemption', 'paise': gcDisc},
          ],
          'notices': <String>[],
        });
      }

      return const CommerceResponse(404, {});
    });

    final product = await repo.product('prod-offer');
    expect(product.offers.length, 2);
    expect(product.offers.first.code, 'SIP100');
    expect(product.offers.first.isAutomatic, false);
    expect(product.offers.last.isAutomatic, true);

    final initialCart = await repo.cart();
    expect(initialCart.canEnterCoupon, true);
    expect(initialCart.coupons.single.selected, false);
    expect(initialCart.extras.single.selected, true);
    expect(initialCart.payablePaise, 95800);

    final withCoupon = await repo.updateCart(
      initialCart.id,
      const CartAction('apply_coupon_code', id: 'sip100'),
    );
    expect(withCoupon.coupons.single.selected, true);
    expect(withCoupon.payablePaise, 85800);
    expect(withCoupon.grossSavingsPaise, 34200);

    final afterRemove = await repo.updateCart(
      withCoupon.id,
      const CartAction('set_coupon', id: 'cpn-1', selected: false),
    );
    expect(afterRemove.coupons.single.selected, false);
    expect(afterRemove.payablePaise, 95800);

    expect(calls, contains('POST /api/commerce/cart/coupon'));
    expect(calls, contains('DELETE /api/commerce/cart/coupon'));
  });
}
