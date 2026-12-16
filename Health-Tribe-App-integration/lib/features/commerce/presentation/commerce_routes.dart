import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/commerce_models.dart';
import '../providers/commerce_provider.dart';
import 'screens/cart_screen.dart';
import 'screens/curated_picks_screen.dart';
import 'screens/order_screens.dart';
import 'screens/product_catalogue_hub_screen.dart';
import 'screens/product_category_listing_screen.dart';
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

/// Opens the approved Figma Discover Product Catalogue Hub (`12257:5433`).
void openProductCatalogueHub(
  BuildContext context,
  WidgetRef ref, {
  bool replace = false,
  String? title,
  List<String>? productIds,
  String? initialQuery,
  String? initialBrand,
  String? initialCategory,
  VoidCallback? onReturnToSupport,
}) {
  final route = MaterialPageRoute<void>(
    builder: (_) => ProductCatalogueHubScreen(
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

/// Opens the approved Figma Curated Picks listing (`12180:4294`).
void openCuratedPicks(
  BuildContext context,
  WidgetRef ref, {
  String? initialCategory,
  bool initialFavoritesOnly = false,
  VoidCallback? onReturnToSupport,
}) {
  shopPush(
    context,
    CuratedPicksScreen(
      initialCategory: initialCategory,
      initialFavoritesOnly: initialFavoritesOnly,
      onReturnToSupport: onReturnToSupport,
    ),
  );
}

/// Opens the approved Figma Category / Collection listing (`12190:4294`, `12186:*`, `12216:*`).
void openProductCategory(
  BuildContext context,
  WidgetRef ref, {
  String? initialCategory,
  String? initialBrand,
  String? initialQuery,
  String? collectionKey,
  List<String>? productIds,
  String? title,
  VoidCallback? onReturnToSupport,
}) {
  shopPush(
    context,
    ProductCategoryListingScreen(
      initialCategory: initialCategory,
      initialBrand: initialBrand,
      initialQuery: initialQuery,
      collectionKey: collectionKey,
      productIds: productIds,
      title: title,
      onReturnToSupport: onReturnToSupport,
    ),
  );
}

/// Opens the Health Tribe Product Discovery journey with full Customer Care and
/// campaign routing parameters (`initialQuery`, `initialBrand`, `initialCategory`,
/// `initialProductId`, `initialSkuId`, `onReturnToSupport`).
void openCommerceShop(
  BuildContext context, {
  bool replace = false,
  String? title,
  List<String>? productIds,
  String? initialQuery,
  String? initialBrand,
  String? initialCategory,
  String? initialProductId,
  String? initialSkuId,
  VoidCallback? onReturnToSupport,
}) {
  final route = MaterialPageRoute<void>(
    builder: (_) => CommerceShopScreen(
      title: title,
      productIds: productIds,
      initialQuery: initialQuery,
      initialBrand: initialBrand,
      initialCategory: initialCategory,
      initialProductId: initialProductId,
      initialSkuId: initialSkuId,
      onReturnToSupport: onReturnToSupport,
    ),
  );
  if (replace) {
    Navigator.of(context).pushReplacement(route);
  } else {
    Navigator.of(context).push(route);
  }
}

/// Opens the Health Tribe Product detail screen directly for a catalogue product,
/// optionally preselecting [initialSkuId] and preserving [onReturnToSupport].
void openCommerceProduct(
  BuildContext context,
  WidgetRef ref,
  String productId, {
  String? initialSkuId,
  VoidCallback? onReturnToSupport,
}) {
  shopPush(
    context,
    ProductScreen(
      id: productId,
      initialSkuId: initialSkuId,
      onReturnToSupport: onReturnToSupport,
      openCart: () => openCommerceCart(context, ref),
      openShop: () => openCommerceShop(
        context,
        onReturnToSupport: onReturnToSupport,
      ),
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
