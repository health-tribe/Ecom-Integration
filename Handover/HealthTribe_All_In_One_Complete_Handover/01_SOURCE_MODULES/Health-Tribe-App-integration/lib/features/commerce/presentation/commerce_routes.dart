import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/commerce_models.dart';
import '../providers/commerce_provider.dart';
import 'screens/cart_screen.dart';
import 'screens/order_screens.dart';
import 'screens/product_screen.dart';
import 'screens/shop_screen.dart';
import 'widgets/commerce_ui.dart';

/// Opens the full Health Tribe Cart screen, wired end-to-end to Delivery Address,
/// Checkout, Order History, and Order Tracking.
void openCommerceCart(BuildContext context, WidgetRef ref) {
  final repo = ref.read(commerceRepositoryProvider);
  shopPush(
    context,
    HealthTribeCart(
      onContinueShopping: () => openCommerceShop(context, replace: true),
      onCheckoutSession: (session) {
        shopPush(
          context,
          CheckoutScreen(
            initial: session,
            openHistory: () {
              Navigator.of(context).pushReplacement(
                MaterialPageRoute(
                  builder: (_) => OrderHistoryScreen(
                    repository: repo,
                    shop: () => openCommerceShop(context, replace: true),
                  ),
                ),
              );
            },
            openOrder: (order) => shopPush(
              context,
              OrderDetailScreen(
                repository: repo,
                id: order.id,
                seed: order,
              ),
            ),
            shop: () => Navigator.of(context).popUntil((r) => r.isFirst),
          ),
        );
      },
    ),
  );
}

/// Opens the Health Tribe Shop catalog screen (optionally scoped to a collection or search filters).
void openCommerceShop(
  BuildContext context, {
  bool replace = false,
  String? title,
  List<String>? productIds,
  String? initialQuery,
  String? initialBrand,
  String? initialCategory,
  VoidCallback? onReturnToSupport,
}) {
  final route = MaterialPageRoute<void>(
    builder: (_) => CommerceShopScreen(
      title: title,
      productIds: productIds,
      initialQuery: initialQuery,
      initialBrand: initialBrand,
      initialCategory: initialCategory,
      onReturnToSupport: onReturnToSupport,
    ),
  );
  if (replace) {
    Navigator.of(context).pushReplacement(route);
  } else {
    Navigator.of(context).push(route);
  }
}

/// Opens the existing Health Tribe Product detail screen directly for a LIVE catalog product.
void openCommerceProduct(BuildContext context, WidgetRef ref, String productId) {
  shopPush(
    context,
    ProductScreen(
      id: productId,
      openCart: () => openCommerceCart(context, ref),
      openShop: () => openCommerceShop(context),
      openChallenge: (challenge) {
        showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
            title: Text(challenge.title),
            content: Text(challenge.description),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// Opens the Order History & Tracking screen.
void openCommerceOrders(BuildContext context, WidgetRef ref) {
  final repo = ref.read(commerceRepositoryProvider);
  shopPush(
    context,
    OrderHistoryScreen(
      repository: repo,
      shop: () => openCommerceShop(context, replace: true),
    ),
  );
}
