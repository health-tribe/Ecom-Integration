import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/commerce/data/models/cart_quote.dart';
import 'package:health_tribe_app/features/commerce/data/models/commerce_models.dart';
import 'package:health_tribe_app/features/commerce/data/models/delivery_address.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/commerce_repository.dart';

void main() {
  const testAddress = DeliveryAddress(
    id: 'addr-1',
    fullName: 'Asha Rao',
    mobile: '9876543210',
    house: '101',
    street: 'Wellness Way',
    pinCode: '560001',
    city: 'Bengaluru',
    state: 'Karnataka',
  );

  Map<String, dynamic> backendCartJson({
    required int payablePaise,
    required String quoteHash,
    bool allEligible = true,
    int availableStock = 5,
    String? ineligibleReason,
  }) => {
    'items': [
      {
        'id': 'ci-1',
        'listing_id': 'lst-1',
        'sku_id': 'sku-1',
        'product_name': 'Herbal Tea',
        'variant_name': '100 g',
        'mrp_paise': 50000,
        'selling_price_paise': 40000,
        'quantity': 1,
        'available_stock': availableStock,
        'is_eligible': allEligible,
        'ineligible_reason': ineligibleReason,
        'use_gold_coins': true,
        'redeemable_gc': 20,
        'redeemed_gc': 20,
        'gc_applied_paise': 2000,
        'purchase_reward': {
          'reward_type': 'SILVER',
          'estimated_coins': 380,
        },
      },
    ],
    'item_count': 1,
    'total_quantity': 1,
    'all_eligible': allEligible,
    'can_checkout': allEligible,
    'quote_hash': quoteHash,
    'subtotal_paise': 40000,
    'mrp_total_paise': 50000,
    'mrp_savings_paise': 10000,
    'coupon_discount_paise': 5000,
    'automatic_discount_paise': 0,
    'delivery_fee_paise': 4900,
    'delivery_original_fee_paise': 4900,
    'delivery_saving_paise': 0,
    'platform_fee_paise': 500,
    'gross_savings_paise': 17000,
    'payable_paise': payablePaise,
    'wallet_gold_balance': 50,
    'wallet_coin_eligible': true,
    'gc_redeemed': 20,
    'gc_discount_paise': 2000,
    'paise_per_gold': 100,
    'silver_per_gold': 1000,
    'currency_config_version': 8,
    'estimated_rewards': {
      'silver_coins': 380,
      'gold_coins': 0,
      'has_rewards': true,
    },
    'bill': [
      {'label': 'Item total', 'paise': 40000},
      {'label': 'Coupon (SAVE50)', 'paise': -5000},
      {'label': 'Gold Coins (20 GC)', 'paise': -2000},
      {'label': 'Delivery fee', 'paise': 4900},
      {'label': 'Platform fee', 'paise': 500},
    ],
    'savings': [
      {'label': 'Saving on MRP', 'paise': 10000},
      {'label': 'Coupon (SAVE50)', 'paise': 5000},
      {'label': 'Gold Coin redemption', 'paise': 2000},
    ],
  };

  Map<String, dynamic> backendCheckoutJson({
    String status = 'PENDING_PAYMENT',
    int remainingSeconds = 598,
    int payablePaise = 38400,
  }) => {
    'id': 'chk-1',
    'status': status,
    'payable_paise': payablePaise,
    'subtotal_paise': 40000,
    'mrp_savings_paise': 10000,
    'gross_savings_paise': 17000,
    'remaining_seconds': remainingSeconds,
    'expires_at': DateTime.now().add(Duration(seconds: remainingSeconds)).toUtc().toIso8601String(),
    'quote_hash': 'hash-v2',
    'payment_ref': null,
    'payment_order': null,
    'delivery_address_snapshot': {
      'full_name': 'Asha Rao',
      'mobile': '9876543210',
      'formatted_display': '101, Wellness Way, Bengaluru, Karnataka - 560001',
    },
    'bill': [
      {'label': 'Item total', 'paise': 40000},
      {'label': 'Coupon (SAVE50)', 'paise': -5000},
      {'label': 'Gold Coins (20 GC)', 'paise': -2000},
      {'label': 'Delivery fee', 'paise': 4900},
      {'label': 'Platform fee', 'paise': 500},
    ],
    'savings': [
      {'label': 'Saving on MRP', 'paise': 10000},
      {'label': 'Coupon (SAVE50)', 'paise': 5000},
      {'label': 'Gold Coin redemption', 'paise': 2000},
    ],
    'estimated_rewards': {
      'silver_coins': 380,
      'gold_coins': 0,
      'has_rewards': true,
    },
  };

  test('PRD-047: checkout validation, changed pricing CartChanged, reservation snapshot, active & cancel', () async {
    var activeOnServer = false;
    var statusOnServer = 'PENDING_PAYMENT';

    final repo = ApiCommerceRepository((method, path, {body, headers}) async {
      if (method == 'GET' && path == '/api/wallet/balance') {
        return const CommerceResponse(200, {
          'gold_balance': 50,
          'silver_balance': 0,
          'wallet_storage_version': 'DENOMINATION_SPLIT',
          'silver_per_gold': 1000,
          'paise_per_gold': 100,
        });
      }
      if (method == 'GET' && path == '/api/commerce/cart') {
        return CommerceResponse(
          200,
          backendCartJson(payablePaise: 38400, quoteHash: 'hash-v1'),
        );
      }
      if (method == 'GET' && path == '/api/commerce/checkouts/active') {
        return CommerceResponse(200, {
          'active': activeOnServer,
          'checkout': activeOnServer ? backendCheckoutJson(status: statusOnServer, payablePaise: 39400) : null,
        });
      }
      if (method == 'POST' && path == '/api/commerce/checkout') {
        expect(body?['delivery_address_id'], 'addr-1');
        if (body?['accepted_quote_hash'] == 'hash-v1') {
          return CommerceResponse(409, {
            'error': {
              'code': 'COMMERCE_CHECKOUT_PRICE_CHANGED',
              'message': 'Pricing or benefits changed. Review updated bill.',
              'details': {
                'quote': backendCartJson(payablePaise: 39400, quoteHash: 'hash-v2'),
              },
            },
          });
        }
        activeOnServer = true;
        statusOnServer = 'PENDING_PAYMENT';
        return CommerceResponse(201, backendCheckoutJson(payablePaise: 39400));
      }
      if (method == 'GET' && path == '/api/commerce/checkouts/chk-1') {
        return CommerceResponse(200, backendCheckoutJson(status: statusOnServer, payablePaise: 39400));
      }
      if (method == 'POST' && path == '/api/commerce/checkouts/chk-1/cancel') {
        activeOnServer = false;
        statusOnServer = 'CANCELLED';
        return CommerceResponse(200, backendCheckoutJson(status: 'CANCELLED', remainingSeconds: 0, payablePaise: 39400));
      }
      return const CommerceResponse(404, {});
    });

    final initialQuote = await repo.cart();
    expect(initialQuote.canCheckout, isTrue);
    expect(initialQuote.quoteHash, 'hash-v1');
    expect(initialQuote.payablePaise, 38400);

    // 1. Stale quote triggers CartChanged with converted updated CartQuote
    CartQuote? updatedQuote;
    try {
      await repo.startCheckout(
        initialQuote,
        deliveryAddress: testAddress,
        idempotencyKey: 'idem-1',
      );
      fail('Expected CartChanged');
    } on CartChanged catch (changed) {
      updatedQuote = changed.quote;
      expect(changed.code, 'COMMERCE_CHECKOUT_PRICE_CHANGED');
    }
    expect(updatedQuote.payablePaise, 39400);
    expect(updatedQuote.quoteHash, 'hash-v2');

    // 2. Confirming updated bill creates PENDING_PAYMENT reservation snapshot without payment payload
    final session = await repo.startCheckout(
      updatedQuote,
      deliveryAddress: testAddress,
      idempotencyKey: 'idem-2',
    );
    expect(session.id, 'chk-1');
    expect(session.status, CheckoutStatus.pending);
    expect(session.isOpen, isTrue);
    expect(session.payablePaise, 39400);
    expect(session.paymentPayload, isNull);
    expect(session.deliveryAddressDisplay, contains('560001'));
    expect(session.estimatedSilverReward, 380);
    expect(session.expiresAt, isNotNull);

    // 3. Active checkout & cancel
    final active = await repo.activeCheckout();
    expect(active, isNotNull);
    expect(active!.id, 'chk-1');

    final cancelled = await repo.cancelCheckout('chk-1', reason: 'Changed mind');
    expect(cancelled.status, CheckoutStatus.cancelled);
    expect(cancelled.isOpen, isFalse);
    expect(await repo.activeCheckout(), isNull);
  });

  test('PRD-047: handles insufficient stock, active checkout conflict, and expired status', () async {
    final repo = ApiCommerceRepository((method, path, {body, headers}) async {
      if (method == 'POST' && path == '/api/commerce/checkout') {
        if (body?['idempotency_key'] == 'k-stock') {
          return CommerceResponse(409, {
            'error': {
              'code': 'COMMERCE_INSUFFICIENT_STOCK',
              'message': 'Insufficient stock',
              'details': {
                'quote': backendCartJson(
                  payablePaise: 38400,
                  quoteHash: 'hash-oos',
                  allEligible: false,
                  availableStock: 0,
                  ineligibleReason: 'Out of stock',
                ),
              },
            },
          });
        }
        return CommerceResponse(409, {
          'error': {
            'code': 'COMMERCE_ACTIVE_CHECKOUT_EXISTS',
            'message': 'An active checkout session already exists',
            'details': {
              'checkout': {
                'id': 'chk-existing',
                'status': 'PENDING_PAYMENT',
                'payable_paise': 25000,
                'remaining_seconds': 400,
                'bill': [
                  {'label': 'Item total', 'paise': 25000},
                ],
                'savings': <Map<String, dynamic>>[],
              },
            },
          },
        });
      }
      if (method == 'GET' && path == '/api/commerce/checkouts/chk-existing') {
        return const CommerceResponse(200, {
          'id': 'chk-existing',
          'status': 'EXPIRED',
          'payable_paise': 25000,
          'remaining_seconds': 0,
        });
      }
      return const CommerceResponse(404, {});
    });

    final quote = CartQuote.fromJson({
      'id': 'q1',
      'quote_hash': 'h1',
      'member_label': '',
      'available_gc': 0,
      'gc_in_cart': 0,
      'base_points': 0,
      'bonus_points': 0,
      'payable_paise': 25000,
      'gross_savings_paise': 0,
      'lines': <Map<String, dynamic>>[],
      'coupons': <Map<String, dynamic>>[],
      'extras': <Map<String, dynamic>>[],
      'bill': <Map<String, dynamic>>[],
      'savings': <Map<String, dynamic>>[],
      'payment_methods': <Map<String, dynamic>>[],
      'payment_method_id': null,
      'notices': <String>[],
      'can_checkout': true,
    });

    await expectLater(
      repo.startCheckout(quote, deliveryAddress: testAddress, idempotencyKey: 'k-stock'),
      throwsA(
        isA<CartChanged>().having(
          (e) => e.quote.canCheckout,
          'quote.canCheckout',
          isFalse,
        ),
      ),
    );

    await expectLater(
      repo.startCheckout(quote, deliveryAddress: testAddress, idempotencyKey: 'k-active'),
      throwsA(
        isA<ActiveCheckoutConflict>().having(
          (e) => e.session.id,
          'session.id',
          'chk-existing',
        ),
      ),
    );

    final expired = await repo.checkoutStatus('chk-existing');
    expect(expired.status, CheckoutStatus.expired);
    expect(expired.isOpen, isFalse);
  });
}
