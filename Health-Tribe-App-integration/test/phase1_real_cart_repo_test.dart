import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/commerce/data/models/cart_quote.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/commerce_repository.dart';

void main() {
  test('ApiCommerceRepository maps catalog, product, real backend cart, stock errors, delete on 0, and checkout reservation', () async {
    final calls = <String>[];
    var backendQty = 1;
    var deleted = false;

    final repo = ApiCommerceRepository((method, path, {body, headers}) async {
      calls.add('$method $path');

      if (method == 'GET' && path == '/api/commerce/products') {
        return const CommerceResponse(200, {
          'items': [
            {
              'id': 'prod-1',
              'name': 'Herbal Tea',
              'brand_name': 'PureLeaf',
              'min_selling_price_paise': 39900,
              'min_mrp_paise': 49900,
              'total_available_stock': 4,
              'primary_media_url': '/api/commerce/media/file/tea.png',
              'gallery_images': ['/api/commerce/media/file/tea.png'],
            },
          ],
        });
      }

      if (method == 'GET' && path == '/api/commerce/products/prod-1') {
        return const CommerceResponse(200, {
          'product': {
            'id': 'prod-1',
            'name': 'Herbal Tea',
            'brand_name': 'PureLeaf',
            'description': 'Organic blend',
            'low_stock_threshold': 5,
            'configured_sections': <Map<String, dynamic>>[],
          },
          'media': [
            {'url': '/api/commerce/media/file/tea.png', 'display_order': 0},
          ],
          'skus': [
            {
              'listing_id': 'listing-1',
              'sku_id': 'sku-1',
              'variant_name': '100 g',
              'selling_price_paise': 39900,
              'mrp_paise': 49900,
              'available_stock': 4,
              'stock_display_status': 'LOW_STOCK',
              'configured_sku_attributes': <Map<String, dynamic>>[],
            },
          ],
        });
      }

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
              'primary_media_url': '/api/commerce/media/file/tea.png',
              'mrp_paise': 49900,
              'selling_price_paise': 39900,
              'quantity': backendQty,
              'available_stock': 4,
              'is_eligible': true,
              'ineligible_reason': backendQty > 4 ? 'Only 4 left in stock' : null,
            },
          ],
          'item_count': 1,
          'total_quantity': backendQty,
          'all_eligible': backendQty <= 4,
          'subtotal_paise': 39900 * backendQty,
          'mrp_total_paise': 49900 * backendQty,
          'mrp_savings_paise': 10000 * backendQty,
          'delivery_fee_paise': backendQty >= 3 ? 0 : 4900,
          'delivery_original_fee_paise': 4900,
          'delivery_saving_paise': backendQty >= 3 ? 4900 : 0,
          'platform_fee_paise': 0,
          'gross_savings_paise': 10000 * backendQty + (backendQty >= 3 ? 4900 : 0),
          'payable_paise': 39900 * backendQty + (backendQty >= 3 ? 0 : 4900),
          'bill': [
            {'label': 'Item total', 'paise': 39900 * backendQty},
            {
              'label': 'Delivery fee',
              'paise': backendQty >= 3 ? 0 : 4900,
              if (backendQty >= 3) 'original_paise': 4900,
            },
          ],
          'savings': [
            {'label': 'Saving on MRP', 'paise': 10000 * backendQty},
            if (backendQty >= 3) {'label': 'Free delivery saving', 'paise': 4900},
          ],
          'currency': 'INR',
          'currency_config_version': 7,
        });
      }

      if (method == 'POST' && path == '/api/commerce/cart/items') {
        if ((body?['quantity'] as int? ?? 0) > 4) {
          return const CommerceResponse(409, {
            'error': {
              'code': 'COMMERCE_INSUFFICIENT_STOCK',
              'message': 'Only 4 unit(s) available in stock',
            },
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

    final catalog = await repo.catalog();
    expect(catalog, hasLength(1));
    expect(catalog.single.title, 'Herbal Tea');

    // Loads product & populates listing -> skuId mapping
    final prod = await repo.product('prod-1');
    expect(prod.listings.single.skuId, 'sku-1');
    expect(prod.listings.single.stock, 4);

    // Add via listingId (resolved skuId automatically; delivery ₹49 below threshold)
    final afterAdd = await repo.updateCart(
      'cart-v7-0',
      const CartAction('add_listing', id: 'listing-1', quantity: 2),
    );
    expect(afterAdd.lines, hasLength(1));
    expect(afterAdd.payablePaise, 79800 + 4900);
    expect(afterAdd.grossSavingsPaise, 20000);
    expect(afterAdd.bill[0].label, 'Item total');
    expect(afterAdd.bill[1].label, 'Delivery fee');
    expect(afterAdd.bill[1].paise, 4900);
    expect(afterAdd.savings.single.paise, 20000);
    expect(afterAdd.member, '');
    expect(afterAdd.walletGc, 0);
    expect(afterAdd.coupons, isEmpty);
    expect(afterAdd.extras, isEmpty);
    expect(afterAdd.canCheckout, isTrue);

    // Over-stock surfaces backend error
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

    // Update quantity via PATCH to 3 -> threshold met -> free delivery & combined savings
    final afterPatch = await repo.updateCart(
      afterAdd.id,
      const CartAction('set_quantity', id: 'cart-item-1', quantity: 3),
    );
    expect(afterPatch.lines.single.quantity, 3);
    expect(afterPatch.payablePaise, 119700);
    expect(afterPatch.grossSavingsPaise, 34900);
    expect(afterPatch.bill[1].paise, 0);
    expect(afterPatch.bill[1].originalPaise, 4900);
    expect(calls, contains('PATCH /api/commerce/cart/items/cart-item-1'));

    // Remove item on quantity = 0 via DELETE
    final afterDelete = await repo.updateCart(
      afterPatch.id,
      const CartAction('set_quantity', id: 'cart-item-1', quantity: 0),
    );
    expect(afterDelete.lines, isEmpty);
    expect(afterDelete.payablePaise, 0);
    expect(calls, contains('DELETE /api/commerce/cart/items/cart-item-1'));

    // Active checkout returns null when none exists; startCheckout sends POST /api/commerce/checkout in PRD-047
    expect(await repo.activeCheckout(), isNull);
    await expectLater(
      repo.startCheckout(afterAdd),
      throwsA(isA<CommerceError>()),
    );
  });
}
