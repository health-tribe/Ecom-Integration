import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/features/offers/data/models/offer_product_model.dart';
import 'package:health_tribe_app/features/offers/presentation/screens/offer_detail_page.dart';

import '../../data/models/commerce_models.dart';
import '../../providers/commerce_controller.dart';
import '../commerce_routes.dart';
import '../theme/product_discover_theme.dart';

/// Shared filtering, sorting, cart mutation, and campaign navigation helpers
/// for the Discover Product journey.
class ProductDiscoverHelpers {
  ProductDiscoverHelpers._();

  static bool matchesCategory(Product product, String categoryIdOrName) {
    final target = categoryIdOrName.trim().toLowerCase();
    if (target.isEmpty || target == 'all' || target == 'top picks') {
      return true;
    }
    return (product.categoryCode ?? '').trim().toLowerCase() == target ||
        (product.categoryName ?? '').trim().toLowerCase() == target ||
        (product.subcategory ?? '').trim().toLowerCase() == target;
  }

  static bool matchesBrand(Product product, String brandIdOrName) {
    final target = brandIdOrName.trim().toLowerCase();
    if (target.isEmpty || target == 'all brands') return true;
    return (product.brandId ?? '').trim().toLowerCase() == target ||
        product.brand.trim().toLowerCase() == target;
  }

  static List<Product> filterAndSortProducts(
    List<Product> source, {
    String? query,
    String? category,
    String? brand,
    String? typeFilter,
    String? tagOrFormat,
    bool favoritesOnly = false,
    bool Function(String productId)? isFavorite,
    ProductSortOption sortOption = ProductSortOption.recommended,
  }) {
    final q = (query ?? '').trim().toLowerCase();
    final filtered = source.where((p) {
      if (favoritesOnly && isFavorite != null && !isFavorite(p.id)) {
        return false;
      }
      if (category != null &&
          category.isNotEmpty &&
          !matchesCategory(p, category)) {
        return false;
      }
      if (brand != null && brand.isNotEmpty && !matchesBrand(p, brand)) {
        return false;
      }
      if (typeFilter != null &&
          typeFilter.isNotEmpty &&
          typeFilter.toLowerCase() != 'all types') {
        final targetType = typeFilter.trim().toLowerCase();
        final subMatch =
            (p.subcategory ?? '').trim().toLowerCase() == targetType;
        final catMatch =
            (p.categoryName ?? '').trim().toLowerCase() == targetType;
        if (!subMatch && !catMatch) return false;
      }
      if (tagOrFormat != null &&
          tagOrFormat.isNotEmpty &&
          tagOrFormat.toLowerCase() != 'all tags' &&
          tagOrFormat.toLowerCase() != 'all formats') {
        final targetTag = tagOrFormat.trim().toLowerCase();
        final tagMatch = p.tags.any((t) => t.trim().toLowerCase() == targetTag);
        final subMatch =
            (p.subtitle ?? '').trim().toLowerCase().contains(targetTag);
        final varMatch = p.listings.any(
          (l) => l.variant.trim().toLowerCase().contains(targetTag),
        );
        if (!tagMatch && !subMatch && !varMatch) return false;
      }
      if (q.isNotEmpty) {
        final hay = [
          p.title,
          p.brand,
          p.subtitle ?? '',
          p.categoryName ?? '',
          p.subcategory ?? '',
          p.productCode ?? '',
          ...p.tags,
        ].join(' ').toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    switch (sortOption) {
      case ProductSortOption.recommended:
        filtered.sort((a, b) {
          final pCmp = b.sortPriority.compareTo(a.sortPriority);
          if (pCmp != 0) return pCmp;
          final stockCmp = (b.isInStock ? 1 : 0).compareTo(a.isInStock ? 1 : 0);
          if (stockCmp != 0) return stockCmp;
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        });
      case ProductSortOption.priceLowToHigh:
        filtered.sort((a, b) => a.minPricePaise.compareTo(b.minPricePaise));
      case ProductSortOption.priceHighToLow:
        filtered.sort((a, b) => b.minPricePaise.compareTo(a.minPricePaise));
      case ProductSortOption.discountHighToLow:
        filtered.sort(
          (a, b) => b.maxDiscountPercent.compareTo(a.maxDiscountPercent),
        );
      case ProductSortOption.nameAZ:
        filtered.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
    }

    return List<Product>.unmodifiable(filtered);
  }

  static List<String> distinctTypes(List<Product> products) {
    final values = <String>{};
    for (final p in products) {
      final sub = (p.subcategory ?? '').trim();
      final cat = (p.categoryName ?? '').trim();
      if (sub.isNotEmpty) {
        values.add(sub);
      } else if (cat.isNotEmpty) {
        values.add(cat);
      }
    }
    final list = values.toList()..sort();
    return List<String>.unmodifiable(list);
  }

  static List<String> distinctTags(List<Product> products) {
    final values = <String>{};
    for (final p in products) {
      for (final tag in p.tags) {
        if (tag.trim().isNotEmpty) values.add(tag.trim());
      }
    }
    final list = values.toList()..sort();
    return List<String>.unmodifiable(list);
  }

  /// Current cart quantity summed across all listings belonging to [product].
  static int cartQuantityForProduct(
    CommerceController controller,
    Product product,
  ) {
    var total = 0;
    for (final listing in product.listings) {
      final line = controller.lineFor(listing.id);
      if (line != null) total += line.quantity;
    }
    return total;
  }

  /// Finds the primary listing to add/decrement quickly from catalogue cards.
  static Listing? actionListingForProduct(
    CommerceController controller,
    Product product,
  ) {
    for (final listing in product.listings) {
      final line = controller.lineFor(listing.id);
      if (line != null && line.quantity > 0) return listing;
    }
    for (final listing in product.listings) {
      if (listing.stock > 0) return listing;
    }
    return product.primaryListing;
  }

  /// Mutates cart quantity (`+1` or `-1`) with clear feedback if cart isn't ready,
  /// active checkout locks edits, or item reached max available stock.
  static Future<void> adjustCartQuantity(
    BuildContext context,
    CommerceController controller,
    Product product, {
    required int delta,
  }) async {
    if (controller.locked) {
      if (controller.session?.isOpen == true) {
        _showSnack(context, 'Finish checking your active checkout to edit cart.');
      }
      return;
    }
    if (controller.quote == null) {
      await controller.refreshCart();
    }
    if (!context.mounted) return;
    if (controller.quote == null) {
      _showSnack(
        context,
        controller.error ?? 'Sign in to add products to your cart.',
      );
      return;
    }

    var targetListing = actionListingForProduct(controller, product);
    if (targetListing != null &&
        (targetListing.skuId == null || targetListing.skuId!.isEmpty) &&
        product.id.isNotEmpty) {
      try {
        final detailed = await controller.repository.product(product.id);
        targetListing = actionListingForProduct(controller, detailed) ?? targetListing;
      } catch (_) {}
    }
    if (!context.mounted) return;
    if (targetListing == null || targetListing.stock <= 0) {
      _showSnack(context, '${product.title} is currently out of stock.');
      return;
    }

    final currentLine = controller.lineFor(targetListing.id);
    final currentQty = currentLine?.quantity ?? 0;
    final nextQty = (currentQty + delta).clamp(0, targetListing.stock);
    if (nextQty == currentQty) {
      if (delta > 0 && currentQty >= targetListing.stock) {
        _showSnack(context, 'Maximum available stock reached for ${product.title}.');
      }
      return;
    }

    await controller.setListingQuantity(targetListing, nextQty);
    if (!context.mounted) return;
    if (controller.error != null) {
      _showSnack(context, controller.error!);
    }
  }

  /// Opens the campaign banner destination dynamically using backend identifiers.
  static void openCampaignDestination(
    BuildContext context,
    WidgetRef ref,
    OfferProduct offer, {
    VoidCallback? onReturnToSupport,
  }) {
    final targetType = offer.targetType.trim().toLowerCase();
    if (targetType == 'product' &&
        offer.targetProductId != null &&
        offer.targetProductId!.trim().isNotEmpty) {
      openCommerceProduct(
        context,
        ref,
        offer.targetProductId!.trim(),
        onReturnToSupport: onReturnToSupport,
      );
      return;
    }

    if (targetType == 'brand') {
      final firstBrand = offer.eligibleProducts
          .map((p) => p.brandName)
          .whereType<String>()
          .firstWhere((b) => b.trim().isNotEmpty, orElse: () => '');
      if (firstBrand.isNotEmpty) {
        openCommerceShop(
          context,
          initialBrand: firstBrand.trim(),
          title: firstBrand.trim(),
          onReturnToSupport: onReturnToSupport,
        );
        return;
      }
    }

    if (targetType == 'category') {
      final firstCat = offer.eligibleProducts
          .map((p) => p.categoryName)
          .whereType<String>()
          .firstWhere((c) => c.trim().isNotEmpty, orElse: () => '');
      if (firstCat.isNotEmpty) {
        openProductCategory(
          context,
          ref,
          initialCategory: firstCat,
          title: firstCat,
          onReturnToSupport: onReturnToSupport,
        );
        return;
      }
    }

    if (targetType == 'collection' && offer.eligibleProducts.isNotEmpty) {
      openCommerceShop(
        context,
        title: offer.title,
        productIds: offer.eligibleProducts.map((p) => p.id).toList(),
        onReturnToSupport: onReturnToSupport,
      );
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => OfferDetailPage(offer: offer)),
    );
  }

  /// Opens a reusable option picker modal bottom sheet for Type / Brand / Tags / Sort filters.
  static Future<T?> showFilterOptionSheet<T>(
    BuildContext context, {
    required String title,
    required List<({String label, T value})> options,
    required T selectedValue,
  }) {
    return showModalBottomSheet<T>(
      context: context,
      backgroundColor: ProductDiscoverTheme.neutral100,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: ProductDiscoverTheme.lineGrey100,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(title, style: ProductDiscoverTheme.title2Bold()),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(ctx).height * 0.45,
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: options.length,
                    separatorBuilder: (_, __) => const Divider(
                      height: 1,
                      color: ProductDiscoverTheme.neutral200,
                    ),
                    itemBuilder: (_, i) {
                      final opt = options[i];
                      final isSelected = opt.value == selectedValue;
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4,
                        ),
                        title: Text(
                          opt.label,
                          style: isSelected
                              ? ProductDiscoverTheme.body1Bold(
                                  color: ProductDiscoverTheme.primary500,
                                )
                              : ProductDiscoverTheme.body1(
                                  color: ProductDiscoverTheme.inkBlack,
                                ),
                        ),
                        trailing: isSelected
                            ? const Icon(
                                Icons.check_circle_rounded,
                                color: ProductDiscoverTheme.primary500,
                                size: 20,
                              )
                            : null,
                        onTap: () => Navigator.of(ctx).pop(opt.value),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static void _showSnack(BuildContext context, String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }
}

/// Optional pill shown when the Product Journey was opened from Customer Care.
class ReturnToCareBanner extends StatelessWidget {
  const ReturnToCareBanner({super.key, required this.onReturn});

  final VoidCallback onReturn;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: ProductDiscoverTheme.primaryAlpha10,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: ProductDiscoverTheme.primary400.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.support_agent_rounded,
            size: 18,
            color: ProductDiscoverTheme.primary500,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Browsing from Customer Care',
              style: ProductDiscoverTheme.body1Bold(
                color: ProductDiscoverTheme.primary500,
              ),
            ),
          ),
          TextButton(
            onPressed: onReturn,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              'Return to chat',
              style: ProductDiscoverTheme.body1Bold(
                color: ProductDiscoverTheme.primary500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
