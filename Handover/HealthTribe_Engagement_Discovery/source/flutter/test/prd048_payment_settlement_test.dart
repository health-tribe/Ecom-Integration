import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/commerce/data/models/cart_quote.dart';
import 'package:health_tribe_app/features/commerce/data/models/commerce_models.dart';
import 'package:health_tribe_app/features/commerce/data/models/delivery_address.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/commerce_repository.dart';
import 'package:health_tribe_app/features/commerce/providers/commerce_controller.dart';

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

  Map<String, dynamic> backendCartJson({int payablePaise = 38400}) => {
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
        'available_stock': 5,
        'is_eligible': true,
        'use_gold_coins': true,
        'redeemable_gc': 20,
        'redeemed_gc': 20,
        'gc_applied_paise': 2000,
      },
    ],
    'item_count': 1,
    'total_quantity': 1,
    'all_eligible': true,
    'can_checkout': payablePaise >= 0,
    'quote_hash': 'hash-v1',
    'subtotal_paise': 40000,
    'mrp_total_paise': 50000,
    'mrp_savings_paise': 10000,
    'gross_savings_paise': 17000,
    'payable_paise': payablePaise,
    'wallet_gold_balance': 50,
    'wallet_coin_eligible': true,
    'gc_redeemed': 20,
    'gc_discount_paise': 2000,
    'paise_per_gold': 100,
    'silver_per_gold': 1000,
    'currency_config_version': 8,
    'bill': [
      {'label': 'Item total', 'paise': 40000},
    ],
    'savings': [],
  };

  Map<String, dynamic> backendCheckoutJson({
    String status = 'PENDING_PAYMENT',
    String paymentStatus = 'NOT_STARTED',
    int payablePaise = 38400,
    String? orderId,
    String? failureReason,
  }) => {
    'id': 'chk-1',
    'status': status,
    'payment_status': paymentStatus,
    'payment_order_id': paymentStatus == 'NOT_STARTED' ? null : 'order_rzp_1',
    'payment_failure_reason': failureReason,
    'order_id': orderId,
    'payable_paise': payablePaise,
    'subtotal_paise': 40000,
    'mrp_savings_paise': 10000,
    'gross_savings_paise': 17000,
    'remaining_seconds': status == 'PENDING_PAYMENT' ? 580 : 0,
    'expires_at': DateTime.now().add(const Duration(minutes: 9)).toUtc().toIso8601String(),
    'quote_hash': 'hash-v1',
    'payment_order': paymentStatus == 'NOT_STARTED'
        ? null
        : {
            'provider': 'razorpay',
            'order_id': 'order_rzp_1',
            'amount': payablePaise,
            'currency': 'INR',
            'key_id': 'rzp_test_local',
          },
    'delivery_address_snapshot': {
      'full_name': 'Asha Rao',
      'mobile': '9876543210',
      'formatted_display': '101, Wellness Way, Bengaluru, Karnataka - 560001',
    },
    'bill': [
      {'label': 'Item total', 'paise': 40000},
    ],
    'savings': [],
  };

  Map<String, dynamic> backendOrderJson({int payablePaise = 38400}) => {
    'id': 'ord-1',
    'order_number': 'HT-20261211-ABC123',
    'status': 'PAID',
    'subtotal_paise': 40000,
    'payable_paise': payablePaise,
    'gross_savings_paise': 17000,
    'payment_provider': payablePaise == 0 ? 'ZERO_PAYABLE' : 'razorpay',
    'created_at': DateTime.now().toUtc().toIso8601String(),
    'updated_at': DateTime.now().toUtc().toIso8601String(),
    'items': [
      {
        'id': 'oi-1',
        'quantity': 1,
        'unit_price_paise': 40000,
        'item_snapshot_json': {
          'product_name': 'Herbal Tea',
          'variant_name': '100 g',
        },
      },
    ],
    'status_history': [
      {
        'to_status': 'PAID',
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'reason': 'Checkout confirmed',
      },
    ],
    'shipments': [
      {
        'id': 'ship-1',
        'status': 'PAID',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
    ],
    'delivery_address_snapshot': {
      'formatted_display': '101, Wellness Way, Bengaluru, Karnataka - 560001',
    },
  };

  test('PRD-048: paid Razorpay verification, duplicate prevention, and order normalization', () async {
    var status = 'PENDING_PAYMENT';
    var paymentStatus = 'NOT_STARTED';
    String? orderId;
    var initiateCalls = 0;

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
        return CommerceResponse(200, backendCartJson());
      }
      if (method == 'GET' && path == '/api/commerce/checkouts/active') {
        return CommerceResponse(200, {
          'active': status == 'PENDING_PAYMENT',
          'checkout': status == 'PENDING_PAYMENT'
              ? backendCheckoutJson(status: status, paymentStatus: paymentStatus)
              : null,
        });
      }
      if (method == 'POST' && path == '/api/commerce/checkout') {
        return CommerceResponse(201, backendCheckoutJson());
      }
      if (method == 'POST' && path == '/api/commerce/checkouts/chk-1/initiate-payment') {
        initiateCalls++;
        paymentStatus = 'PAYMENT_INITIATED';
        return CommerceResponse(200, {
          'payment_required': true,
          'duplicate': false,
          'checkout': backendCheckoutJson(status: status, paymentStatus: paymentStatus),
          'payment_order': {
            'provider': 'razorpay',
            'order_id': 'order_rzp_1',
            'amount': 38400,
            'currency': 'INR',
            'key_id': 'rzp_test_local',
          },
          'order': null,
        });
      }
      if (method == 'POST' && path == '/api/commerce/checkouts/chk-1/payment-processing') {
        paymentStatus = 'PAYMENT_PROCESSING';
        return CommerceResponse(
          200,
          backendCheckoutJson(status: status, paymentStatus: paymentStatus),
        );
      }
      if (method == 'POST' && path == '/api/commerce/checkouts/chk-1/verify-payment') {
        expect(body?['razorpay_order_id'], 'order_rzp_1');
        expect(body?['razorpay_payment_id'], 'pay_rzp_1');
        expect(body?['razorpay_signature'], 'sig_rzp_1');
        status = 'COMPLETED';
        paymentStatus = 'PAYMENT_CAPTURED';
        orderId = 'ord-1';
        return CommerceResponse(200, {
          ...backendOrderJson(),
          'verified': true,
          'payment_pending': false,
          'order': backendOrderJson(),
          'checkout_status': 'COMPLETED',
        });
      }
      if (method == 'GET' && path == '/api/commerce/checkouts/chk-1') {
        return CommerceResponse(
          200,
          backendCheckoutJson(status: status, paymentStatus: paymentStatus, orderId: orderId),
        );
      }
      if (method == 'GET' && path == '/api/commerce/orders/ord-1') {
        return CommerceResponse(200, backendOrderJson());
      }
      return const CommerceResponse(404, {});
    });

    final launcherCompleter = Completer<RazorpayCheckoutOutcome>();
    final controller = CommerceController(repo, (session, payOrder) async {
      expect(payOrder['key_id'], 'rzp_test_local');
      expect(session.isPaymentProcessing, isTrue);
      return launcherCompleter.future;
    });
    controller.setDeliveryAddress(testAddress);
    await controller.refreshCart();

    final created = await controller.pay();
    expect(created, isNotNull);

    // Triggering payment twice concurrently must only initiate once
    final future1 = controller.startOrResumePayment(created!.id);
    final future2 = controller.startOrResumePayment(created.id);
    expect(controller.paymentInFlight, isTrue);

    launcherCompleter.complete(
      const RazorpayCheckoutOutcome.success(
        orderId: 'order_rzp_1',
        paymentId: 'pay_rzp_1',
        signature: 'sig_rzp_1',
      ),
    );
    final res1 = await future1;
    final res2 = await future2;
    expect(initiateCalls, 1);
    expect(res1, isNotNull);
    expect(res1!.order.number, 'HT-20261211-ABC123');
    expect(res1.order.status, 'PAID');
    expect(res1.order.paid, 38400);
    expect(res2, isNull);
    expect(controller.session?.status, CheckoutStatus.confirmed);
    expect(controller.session?.orderId, 'ord-1');
    controller.dispose();
  });

  test('PRD-048: zero-payable settles without Razorpay; pending/failed/recovery states behave safely', () async {
    var status = 'PENDING_PAYMENT';
    var paymentStatus = 'NOT_STARTED';
    var launcherCalled = false;
    var payable = 0;

    final repo = ApiCommerceRepository((method, path, {body, headers}) async {
      if (method == 'GET' && path == '/api/commerce/cart') {
        return CommerceResponse(200, backendCartJson(payablePaise: payable));
      }
      if (method == 'GET' && path == '/api/commerce/checkouts/active') {
        return CommerceResponse(200, {
          'active': status == 'PENDING_PAYMENT',
          'checkout': status == 'PENDING_PAYMENT'
              ? backendCheckoutJson(status: status, paymentStatus: paymentStatus, payablePaise: payable)
              : null,
        });
      }
      if (method == 'POST' && path == '/api/commerce/checkout') {
        return CommerceResponse(
          201,
          backendCheckoutJson(status: status, paymentStatus: paymentStatus, payablePaise: payable),
        );
      }
      if (method == 'POST' && path == '/api/commerce/checkouts/chk-1/initiate-payment') {
        if (payable == 0) {
          status = 'COMPLETED';
          paymentStatus = 'PAYMENT_CAPTURED';
          return CommerceResponse(200, {
            'payment_required': false,
            'duplicate': false,
            'checkout': backendCheckoutJson(
              status: status,
              paymentStatus: paymentStatus,
              payablePaise: 0,
              orderId: 'ord-1',
            ),
            'payment_order': null,
            'order': backendOrderJson(payablePaise: 0),
          });
        }
        paymentStatus = 'PAYMENT_INITIATED';
        return CommerceResponse(200, {
          'payment_required': true,
          'duplicate': false,
          'checkout': backendCheckoutJson(status: status, paymentStatus: paymentStatus, payablePaise: payable),
          'payment_order': {
            'provider': 'razorpay',
            'order_id': 'order_rzp_1',
            'amount': payable,
            'currency': 'INR',
            'key_id': 'rzp_test_local',
          },
        });
      }
      if (method == 'POST' && path == '/api/commerce/checkouts/chk-1/payment-processing') {
        paymentStatus = 'PAYMENT_PROCESSING';
        return CommerceResponse(
          200,
          backendCheckoutJson(status: status, paymentStatus: paymentStatus, payablePaise: payable),
        );
      }
      if (method == 'POST' && path == '/api/commerce/checkouts/chk-1/payment-failed') {
        status = (body?['cancelled'] == true) ? 'CANCELLED' : 'FAILED';
        paymentStatus = (body?['cancelled'] == true) ? 'PAYMENT_CANCELLED' : 'PAYMENT_FAILED';
        return CommerceResponse(200, {
          'released': true,
          'payment_pending': false,
          'checkout': backendCheckoutJson(
            status: status,
            paymentStatus: paymentStatus,
            payablePaise: payable,
            failureReason: body?['reason']?.toString(),
          ),
          'order': null,
        });
      }
      if (method == 'POST' && path == '/api/commerce/checkouts/chk-1/recover-payment') {
        status = 'COMPLETED';
        paymentStatus = 'PAYMENT_CAPTURED';
        return CommerceResponse(200, {
          'recovered': true,
          'payment_pending': false,
          'checkout': backendCheckoutJson(
            status: status,
            paymentStatus: paymentStatus,
            payablePaise: payable,
            orderId: 'ord-1',
          ),
          'order': backendOrderJson(payablePaise: payable),
        });
      }
      return const CommerceResponse(404, {});
    });

    // 1. Zero-payable settles without launching Razorpay
    final zeroController = CommerceController(repo, (_, __) async {
      launcherCalled = true;
      return const RazorpayCheckoutOutcome.cancelled();
    });
    zeroController.setDeliveryAddress(testAddress);
    await zeroController.refreshCart();
    final chkZero = await zeroController.pay();
    final zeroOrder = await zeroController.startOrResumePayment(chkZero!.id);
    expect(launcherCalled, isFalse);
    expect(zeroOrder, isNotNull);
    expect(zeroOrder!.order.paid, 0);
    expect(zeroController.session?.status, CheckoutStatus.confirmed);
    zeroController.dispose();

    // 2. Payment failed releases holds & shows failed state
    payable = 38400;
    status = 'PENDING_PAYMENT';
    paymentStatus = 'NOT_STARTED';
    final failController = CommerceController(repo, (_, __) async {
      return const RazorpayCheckoutOutcome.failed(
        errorCode: 'BAD_REQUEST_ERROR',
        errorMessage: 'Bank declined',
      );
    });
    failController.setDeliveryAddress(testAddress);
    await failController.refreshCart();
    final chkFail = await failController.pay();
    final failOrder = await failController.startOrResumePayment(chkFail!.id);
    expect(failOrder, isNull);
    expect(failController.session?.status, CheckoutStatus.failed);
    expect(failController.session?.paymentFailureReason, 'Bank declined');
    failController.dispose();

    // 3. Interrupted payment recovers confirmed order after app restart
    status = 'PENDING_PAYMENT';
    paymentStatus = 'PAYMENT_PROCESSING';
    final recController = CommerceController(repo, (_, __) async {
      return const RazorpayCheckoutOutcome.pending();
    });
    await recController.refreshCart();
    expect(recController.session?.status, CheckoutStatus.requiresPayment);
    final recOrder = await recController.recoverActivePayment('chk-1');
    expect(recOrder, isNotNull);
    expect(recController.session?.status, CheckoutStatus.confirmed);
    recController.dispose();
  });
}
