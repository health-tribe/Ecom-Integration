import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive/hive.dart';
import 'package:health_tribe_app/features/commerce/data/models/cart_quote.dart';
import 'package:health_tribe_app/features/commerce/data/models/commerce_models.dart';
import 'package:health_tribe_app/features/commerce/data/models/delivery_address.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/commerce_repository.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/cart_screen.dart';
import 'package:health_tribe_app/features/commerce/providers/commerce_provider.dart';

void main() {
  late Directory hiveDir;

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    hiveDir = Directory.systemTemp.createTempSync('ht_phase1_cart_test_');
    Hive.init(hiveDir.path);
    await Hive.openBox<dynamic>('commerce_address_v1');
  });

  tearDownAll(() async {
    try {
      await Hive.close();
      if (hiveDir.existsSync()) {
        hiveDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  test('ApiCommerceRepository maps backend cart, updates qty, removes on 0, surfaces stock error, and blocks checkout', () async {
    final calls = <String>[];
    var backendQty = 1;
    var deleted = false;

    final repo = ApiCommerceRepository((method, path, {body, headers}) async {
      calls.add('$method $path');
      if (method == 'GET' && path == '/api/commerce/cart') {
        if (deleted) {
          return const CommerceResponse(200, {
            'items': <Map<String, dynamic>>[],
            'item_count': 0,
            'total_quantity': 0,
            'all_eligible': true,
            'subtotal_paise': 0,
            'mrp_total_paise': 0,
            'mrp_savings_paise': 0,
            'payable_paise': 0,
            'bill': <Map<String, dynamic>>[],
            'savings': <Map<String, dynamic>>[],
            'currency': 'INR',
            'currency_config_version': 7,
          });
        }
        return CommerceResponse(200, {
          'items': [
            {
              'id': 'cart-item-1',
              'listing_id': 'listing-1',
              'sku_id': 'sku-1',
              'product_name': 'Herbal Tea',
              'variant_name': '100 g',
              'primary_media_url': 'https://cdn.example.com/tea.png',
              'mrp_paise': 49900,
              'selling_price_paise': 39900,
              'quantity': backendQty,
              'available_stock': 4,
              'is_eligible': true,
              'ineligible_reason': null,
            },
          ],
          'item_count': 1,
          'total_quantity': backendQty,
          'all_eligible': true,
          'subtotal_paise': 39900 * backendQty,
          'mrp_total_paise': 49900 * backendQty,
          'mrp_savings_paise': 10000 * backendQty,
          'payable_paise': 39900 * backendQty,
          'bill': [
            {'label': 'Item total', 'paise': 39900 * backendQty},
          ],
          'savings': [
            {'label': 'Saving on MRP', 'paise': 10000 * backendQty},
          ],
          'currency': 'INR',
          'currency_config_version': 7,
        });
      }

      if (method == 'POST' && path == '/api/commerce/cart/items') {
        if ((body?['quantity'] as int? ?? 0) > 4) {
          return const CommerceResponse(409, {
            'error': {'code': 'COMMERCE_INSUFFICIENT_STOCK', 'message': 'Only 4 unit(s) available in stock'},
          });
        }
        deleted = false;
        backendQty = body?['quantity'] as int? ?? 1;
        return const CommerceResponse(200, {'id': 'cart-item-1'});
      }

      if (method == 'PATCH' && path == '/api/commerce/cart/items/cart-item-1') {
        backendQty = body?['quantity'] as int;
        return const CommerceResponse(200, {'id': 'cart-item-1'});
      }

      if (method == 'DELETE' && path == '/api/commerce/cart/items/cart-item-1') {
        deleted = true;
        backendQty = 0;
        return const CommerceResponse(200, {'id': 'cart-item-1'});
      }

      return const CommerceResponse(404, {'detail': 'Not found'});
    });

    // Add item with skuId
    final afterAdd = await repo.updateCart(
      'cart-v7-0',
      const CartAction('add_listing', id: 'listing-1', skuId: 'sku-1', quantity: 2),
    );
    expect(afterAdd.lines, hasLength(1));
    expect(afterAdd.payablePaise, 79800);
    expect(afterAdd.grossSavingsPaise, 20000);
    expect(afterAdd.member, '');
    expect(afterAdd.walletGc, 0);
    expect(afterAdd.coupons, isEmpty);
    expect(afterAdd.extras, isEmpty);
    expect(afterAdd.canCheckout, isTrue);

    // Over-stock surfaces backend message
    await expectLater(
      repo.updateCart(
        afterAdd.id,
        const CartAction('add_listing', id: 'listing-1', skuId: 'sku-1', quantity: 9),
      ),
      throwsA(
        isA<CommerceError>().having(
          (e) => e.message,
          'message',
          'Only 4 unit(s) available in stock',
        ),
      ),
    );

    // Update quantity via PATCH
    final afterPatch = await repo.updateCart(
      afterAdd.id,
      const CartAction('set_quantity', id: 'cart-item-1', quantity: 3),
    );
    expect(afterPatch.lines.single.quantity, 3);
    expect(afterPatch.payablePaise, 119700);
    expect(calls, contains('PATCH /api/commerce/cart/items/cart-item-1'));

    // Remove item on quantity = 0 via DELETE
    final afterDelete = await repo.updateCart(
      afterPatch.id,
      const CartAction('set_quantity', id: 'cart-item-1', quantity: 0),
    );
    expect(afterDelete.lines, isEmpty);
    expect(afterDelete.payablePaise, 0);
    expect(calls, contains('DELETE /api/commerce/cart/items/cart-item-1'));

    // Active checkout returns null when none exists; startCheckout calls POST /api/commerce/checkout in PRD-047
    expect(await repo.activeCheckout(), isNull);
    await expectLater(
      repo.startCheckout(afterAdd),
      throwsA(isA<CommerceError>()),
    );
  });

  test('HiveDeliveryAddressRepository isolates addresses per accountId', () async {
    final notifierA = DeliveryAddressNotifier('user-a-uuid');
    final repoA = HiveDeliveryAddressRepository(notifierA, 'user-a-uuid');
    const addrA = DeliveryAddress(
      house: '101 Alpha Towers',
      street: 'MG Road',
      pinCode: '560001',
      city: 'Bengaluru',
      state: 'Karnataka',
    );
    await repoA.save(addrA);
    expect((await repoA.load()).addresses, hasLength(1));

    // User B on same device must start with an empty isolated address book
    final notifierB = DeliveryAddressNotifier('user-b-uuid');
    final repoB = HiveDeliveryAddressRepository(notifierB, 'user-b-uuid');
    expect((await repoB.load()).addresses, isEmpty);
    expect(notifierB.state, isNull);
  });

  testWidgets('cart UI hides mock member/offers/wallet and enables checkout button for ApiCommerceRepository', (tester) async {
    final repo = ApiCommerceRepository((method, path, {body, headers}) async {
      if (path == '/api/commerce/products') {
        return const CommerceResponse(200, {'items': <Map<String, dynamic>>[]});
      }
      if (path == '/api/commerce/cart') {
        return const CommerceResponse(200, {
          'items': [
            {
              'id': 'cart-item-1',
              'listing_id': 'listing-1',
              'sku_id': 'sku-1',
              'product_name': 'Tulsi Drops',
              'variant_name': '30 ml',
              'mrp_paise': 30000,
              'selling_price_paise': 25000,
              'quantity': 1,
              'available_stock': 5,
              'is_eligible': true,
              'ineligible_reason': null,
            },
          ],
          'subtotal_paise': 25000,
          'mrp_total_paise': 30000,
          'mrp_savings_paise': 5000,
          'payable_paise': 25000,
          'bill': [
            {'label': 'Item total', 'paise': 25000},
          ],
          'savings': [
            {'label': 'Saving on MRP', 'paise': 5000},
          ],
          'currency_config_version': 7,
        });
      }
      return const CommerceResponse(404, {});
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [commerceRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp(
          home: HealthTribeCart(
            onContinueShopping: () {},
            onCheckoutSession: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tulsi Drops'), findsOneWidget);
    expect(find.text('30 ml'), findsOneWidget);
    expect(find.text('Checkout'), findsOneWidget);
    // Mock cards and offers must be hidden
    expect(find.text('BLACK'), findsNothing);
    expect(find.text('PREMIUM MEMBER'), findsNothing);
    expect(find.text('Partner brand coupons'), findsNothing);
    expect(find.text('Health Tribe extras'), findsNothing);
  });
}
