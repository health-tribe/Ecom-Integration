import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../data/models/commerce_models.dart';
import '../theme/product_discover_theme.dart';
import 'commerce_format.dart';
import 'commerce_ui.dart';

/// Renders a verified SVG vector icon from the Discover Product asset bundle,
/// falling back gracefully if an asset isn't found in a scoped test runner.
class DiscoverProductSvg extends StatelessWidget {
  const DiscoverProductSvg(
    this.assetPath, {
    super.key,
    required this.size,
    this.color,
    this.fallbackIcon,
  });

  final String assetPath;
  final double size;
  final Color? color;
  final IconData? fallbackIcon;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      assetPath,
      width: size,
      height: size,
      colorFilter: color == null
          ? null
          : ColorFilter.mode(color!, BlendMode.srcIn),
      placeholderBuilder: (_) => Icon(
        fallbackIcon ?? Icons.circle_outlined,
        size: size,
        color: color ?? ProductDiscoverTheme.inkBlack,
      ),
    );
  }
}

/// Renders a product image dynamically via [ShopImage] (cached + authenticated)
/// or falls back cleanly on missing/broken images.
class ProductDiscoverImage extends StatelessWidget {
  const ProductDiscoverImage({
    super.key,
    required this.imageUrl,
    this.fallbackAsset,
    this.fit = BoxFit.cover,
    this.borderRadius = BorderRadius.zero,
  });

  final String? imageUrl;
  final String? fallbackAsset;
  final BoxFit fit;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) {
    final trimmed = imageUrl?.trim() ?? '';
    Widget child;
    if (trimmed.isNotEmpty) {
      child = ShopImage(trimmed, fit: fit);
    } else if (fallbackAsset != null && fallbackAsset!.isNotEmpty) {
      child = Image.asset(
        fallbackAsset!,
        fit: fit,
        errorBuilder: (_, __, ___) => _brokenPlaceholder(),
      );
    } else {
      child = _brokenPlaceholder();
    }

    if (borderRadius == BorderRadius.zero) return child;
    return ClipRRect(borderRadius: borderRadius, child: child);
  }

  Widget _brokenPlaceholder() {
    return Container(
      color: const Color(0xFFF3F6F4),
      alignment: Alignment.center,
      child: const Icon(
        Icons.inventory_2_outlined,
        color: ProductDiscoverTheme.neutral800,
        size: 28,
      ),
    );
  }
}

/// Compact vertical card matching Figma `12257:5655` (`147px` width) used in
/// `Curated Picks` carousel on [ProductCatalogueHubScreen].
class ProductHubCarouselCard extends StatelessWidget {
  const ProductHubCarouselCard({
    super.key,
    required this.product,
    required this.cartQuantity,
    required this.onTap,
    required this.onQuickAdd,
    required this.onDecrement,
    this.busy = false,
  });

  final Product product;
  final int cartQuantity;
  final VoidCallback onTap;
  final VoidCallback onQuickAdd;
  final VoidCallback onDecrement;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final inStock = product.isInStock;
    final price = product.minPricePaise;
    final mrp = product.minMrpPaise;
    final discount = product.maxDiscountPercent;
    final reward = product.primaryListing?.purchaseReward;

    return Semantics(
      button: true,
      label: '${product.title}, ${product.displaySubtitle}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: 147,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 147,
                height: 147,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: ProductDiscoverTheme.neutral200,
                          ),
                          color: ProductDiscoverTheme.neutral100,
                        ),
                        child: ProductDiscoverImage(
                          imageUrl: product.images.isNotEmpty
                              ? product.images.first
                              : null,
                          fallbackAsset: ProductDiscoverTheme.categoryFallbackAsset(
                            product.displayCategory,
                          ),
                          borderRadius: BorderRadius.circular(11),
                        ),
                      ),
                    ),
                    if (!inStock)
                      Positioned(
                        left: 6,
                        top: 6,
                        child: _OutOfStockBadge(),
                      )
                    else if (discount > 0)
                      Positioned(
                        left: 6,
                        top: 6,
                        child: _DiscountBadge(percent: discount),
                      ),
                    Positioned(
                      right: 5,
                      bottom: 5,
                      child: _QuickCartActionButton(
                        inStock: inStock,
                        quantity: cartQuantity,
                        busy: busy,
                        borderColor: ProductDiscoverTheme.primary400,
                        onAdd: onQuickAdd,
                        onDecrement: onDecrement,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 7),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ProductDiscoverTheme.productTitle(),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      product.displaySubtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: ProductDiscoverTheme.body1(),
                    ),
                    const SizedBox(height: 4),
                    _CompactPriceRow(
                      pricePaise: price,
                      mrpPaise: mrp,
                      reward: reward,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 2-column grid product card matching Figma `12180:4388` & `12216:5489`.
class ProductGridCard extends StatelessWidget {
  const ProductGridCard({
    super.key,
    required this.product,
    required this.isFavorite,
    required this.cartQuantity,
    required this.onTap,
    required this.onToggleFavorite,
    required this.onQuickAdd,
    required this.onDecrement,
    this.busy = false,
  });

  final Product product;
  final bool isFavorite;
  final int cartQuantity;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;
  final VoidCallback onQuickAdd;
  final VoidCallback onDecrement;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final inStock = product.isInStock;
    final price = product.minPricePaise;
    final mrp = product.minMrpPaise;
    final discount = product.maxDiscountPercent;
    final reward = product.primaryListing?.purchaseReward;

    return Semantics(
      button: true,
      label: '${product.title}, ${product.brand}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1.0,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: ProductDiscoverTheme.neutral200,
                        ),
                        color: ProductDiscoverTheme.neutral100,
                      ),
                      child: ProductDiscoverImage(
                        imageUrl: product.images.isNotEmpty
                            ? product.images.first
                            : null,
                        fallbackAsset: ProductDiscoverTheme.categoryFallbackAsset(
                          product.displayCategory,
                        ),
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                  ),
                  if (!inStock)
                    const Positioned(
                      left: 7,
                      top: 7,
                      child: _OutOfStockBadge(),
                    )
                  else if (discount > 0)
                    Positioned(
                      left: 7,
                      top: 7,
                      child: _DiscountBadge(percent: discount),
                    ),
                  Positioned(
                    right: 7,
                    top: 7,
                    child: Material(
                      color: ProductDiscoverTheme.neutral100,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: onToggleFavorite,
                        child: Container(
                          width: 28,
                          height: 28,
                          alignment: Alignment.center,
                          child: isFavorite
                              ? const Icon(
                                  Icons.favorite_rounded,
                                  size: 16,
                                  color: Color(0xFFE53935),
                                )
                              : const DiscoverProductSvg(
                                  ProductDiscoverTheme.svgHeartSmall,
                                  size: 15,
                                  fallbackIcon: Icons.favorite_border_rounded,
                                ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 7,
                    bottom: 7,
                    child: _QuickCartActionButton(
                      inStock: inStock,
                      quantity: cartQuantity,
                      busy: busy,
                      borderColor: ProductDiscoverTheme.primary500,
                      onAdd: onQuickAdd,
                      onDecrement: onDecrement,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    product.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ProductDiscoverTheme.body1Bold(),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    product.displaySubtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: ProductDiscoverTheme.body2(),
                  ),
                  const SizedBox(height: 4),
                  _CompactPriceRow(
                    pricePaise: price,
                    mrpPaise: mrp,
                    reward: reward,
                  ),
                  const SizedBox(height: 5),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: ProductDiscoverTheme.primaryAlpha10,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      product.displayCategory,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ProductDiscoverTheme.captionChip(),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickCartActionButton extends StatelessWidget {
  const _QuickCartActionButton({
    required this.inStock,
    required this.quantity,
    required this.busy,
    required this.borderColor,
    required this.onAdd,
    required this.onDecrement,
  });

  final bool inStock;
  final int quantity;
  final bool busy;
  final Color borderColor;
  final VoidCallback onAdd;
  final VoidCallback onDecrement;

  @override
  Widget build(BuildContext context) {
    if (!inStock) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: ProductDiscoverTheme.neutral100.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: ProductDiscoverTheme.lineGrey100),
        ),
        child: Text(
          'Unavailable',
          style: ProductDiscoverTheme.captionChip(
            color: ProductDiscoverTheme.neutral800,
          ),
        ),
      );
    }

    if (quantity > 0) {
      return Container(
        height: 34,
        decoration: BoxDecoration(
          color: ProductDiscoverTheme.primary500,
          borderRadius: BorderRadius.circular(8),
          boxShadow: const [
            BoxShadow(
              color: Color(0x1F0D1A14),
              blurRadius: 6,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              onTap: busy ? null : onDecrement,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                child: Icon(Icons.remove, size: 15, color: Colors.white),
              ),
            ),
            Text(
              '$quantity',
              style: ProductDiscoverTheme.body2(color: Colors.white).copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            InkWell(
              onTap: busy ? null : onAdd,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                child: Icon(Icons.add, size: 15, color: Colors.white),
              ),
            ),
          ],
        ),
      );
    }

    return Material(
      color: ProductDiscoverTheme.neutral100,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: busy ? null : onAdd,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: borderColor),
          ),
          alignment: Alignment.center,
          child: const DiscoverProductSvg(
            ProductDiscoverTheme.svgPlusGreen,
            size: 20,
            fallbackIcon: Icons.add,
          ),
        ),
      ),
    );
  }
}

class _CompactPriceRow extends StatelessWidget {
  const _CompactPriceRow({
    required this.pricePaise,
    required this.mrpPaise,
    this.reward,
  });

  final int pricePaise;
  final int mrpPaise;
  final PurchaseRewardInfo? reward;

  @override
  Widget build(BuildContext context) {
    if (pricePaise <= 0) return const SizedBox.shrink();
    return Wrap(
      spacing: 5,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          money(pricePaise),
          style: ProductDiscoverTheme.body1Bold(),
        ),
        if (mrpPaise > pricePaise)
          Text(
            money(mrpPaise),
            style: ProductDiscoverTheme.body2().copyWith(
              fontSize: 11,
              decoration: TextDecoration.lineThrough,
            ),
          ),
        if (reward != null && reward!.estimatedCoins > 0)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF8E1),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              '+${reward!.estimatedCoins} ${reward!.isGold ? 'GC' : 'Silver'}',
              style: ProductDiscoverTheme.captionChip(
                color: const Color(0xFF8A6100),
              ).copyWith(fontSize: 10),
            ),
          ),
      ],
    );
  }
}

class _DiscountBadge extends StatelessWidget {
  const _DiscountBadge({required this.percent});
  final int percent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: ProductDiscoverTheme.primary500,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        '$percent% OFF',
        style: ProductDiscoverTheme.captionChip(color: Colors.white).copyWith(
          fontSize: 10,
        ),
      ),
    );
  }
}

class _OutOfStockBadge extends StatelessWidget {
  const _OutOfStockBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xFFE7ECF2),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        'Out of stock',
        style: ProductDiscoverTheme.captionChip(
          color: ProductDiscoverTheme.neutral800,
        ).copyWith(fontSize: 10),
      ),
    );
  }
}

/// Approved Figma empty state (`12186:4742`):
/// Soft green panel, category thumbnail, "No products listed yet", "No items in the current catalogue."
class ProductDiscoveryEmptyState extends StatelessWidget {
  const ProductDiscoveryEmptyState({
    super.key,
    this.title = 'No products listed yet',
    this.subtitle = 'No items in the current catalogue.',
    this.categoryImageUrl,
    this.categoryFallbackAsset,
    this.onReset,
    this.resetLabel = 'Show all products',
  });

  final String title;
  final String subtitle;
  final String? categoryImageUrl;
  final String? categoryFallbackAsset;
  final VoidCallback? onReset;
  final String resetLabel;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      decoration: BoxDecoration(
        color: ProductDiscoverTheme.primaryAlpha10,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 112,
            height: 100,
            child: ProductDiscoverImage(
              imageUrl: categoryImageUrl,
              fallbackAsset: categoryFallbackAsset ??
                  ProductDiscoverTheme.imgWellnessPackages,
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: ProductDiscoverTheme.title2Bold().copyWith(height: 22 / 16),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: ProductDiscoverTheme.body1(),
          ),
          if (onReset != null) ...[
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: onReset,
              style: OutlinedButton.styleFrom(
                foregroundColor: ProductDiscoverTheme.primary500,
                side: const BorderSide(color: ProductDiscoverTheme.primary400),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Text(resetLabel),
            ),
          ],
        ],
      ),
    );
  }
}

/// API failure state with accessible retry button.
class ProductDiscoveryErrorState extends StatelessWidget {
  const ProductDiscoveryErrorState({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: ProductDiscoverTheme.neutral100,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: ProductDiscoverTheme.neutral200),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.wifi_off_rounded,
            size: 32,
            color: ProductDiscoverTheme.neutral800,
          ),
          const SizedBox(height: 10),
          Text(
            'Unable to load products',
            style: ProductDiscoverTheme.title2Bold(),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            message,
            style: ProductDiscoverTheme.body1(),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: onRetry,
            style: FilledButton.styleFrom(
              backgroundColor: ProductDiscoverTheme.primary500,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}

/// Floating bottom Cart tray matching Figma `12216:5844`.
class FloatingCartDockBar extends StatelessWidget {
  const FloatingCartDockBar({
    super.key,
    required this.itemCount,
    required this.payablePaise,
    required this.onOpenCart,
  });

  final int itemCount;
  final int payablePaise;
  final VoidCallback onOpenCart;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: ProductDiscoverTheme.neutral100,
      padding: EdgeInsets.fromLTRB(
        10,
        6,
        10,
        6 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Container(
        height: 56,
        padding: const EdgeInsets.fromLTRB(10, 5, 5, 5),
        decoration: BoxDecoration(
          color: ProductDiscoverTheme.neutral100,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: ProductDiscoverTheme.neutral200),
          boxShadow: const [
            BoxShadow(
              color: Color(0x1F0D1A14),
              blurRadius: 10,
              offset: Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: ProductDiscoverTheme.primaryAlpha10,
                borderRadius: BorderRadius.circular(15),
              ),
              alignment: Alignment.center,
              child: const DiscoverProductSvg(
                ProductDiscoverTheme.svgBagGreen,
                size: 16,
                fallbackIcon: Icons.shopping_bag_outlined,
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    itemCount > 0
                        ? '$itemCount ${itemCount == 1 ? 'item' : 'items'} in cart'
                        : 'Build your cart',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ProductDiscoverTheme.body1Bold().copyWith(
                      height: 17 / 13,
                    ),
                  ),
                  Text(
                    itemCount > 0 && payablePaise > 0
                        ? 'Subtotal ${money(payablePaise)}'
                        : 'Add products as you browse',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ProductDiscoverTheme.body2().copyWith(
                      fontSize: 11,
                      height: 15 / 11,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            InkWell(
              onTap: onOpenCart,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                height: 42,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: ProductDiscoverTheme.primary500,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const DiscoverProductSvg(
                      ProductDiscoverTheme.svgCartLight,
                      size: 17,
                      fallbackIcon: Icons.shopping_cart_outlined,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      'Cart $itemCount',
                      style: ProductDiscoverTheme.body1Bold(
                        color: Colors.white,
                      ).copyWith(fontSize: 14),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asymmetric 3-column category bento stack matching Figma `12257:5469` & `12184:4294`.
class CategoryBentoGrid extends StatelessWidget {
  const CategoryBentoGrid({
    super.key,
    required this.categories,
    required this.onSelectCategory,
  });

  final List<CatalogCategory> categories;
  final ValueChanged<CatalogCategory> onSelectCategory;

  @override
  Widget build(BuildContext context) {
    if (categories.isEmpty) return const SizedBox.shrink();

    // When 6 categories are present, reproduce the exact Figma asymmetric column cadence:
    // Col 1: [168, 108], Col 2: [138, 138], Col 3: [108, 168]
    if (categories.length >= 6) {
      final top6 = categories.take(6).toList(growable: false);
      return Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  children: [
                    _bentoTile(top6[0], 0, 168),
                    const SizedBox(height: 8),
                    _bentoTile(top6[3], 3, 108),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  children: [
                    _bentoTile(top6[1], 1, 138),
                    const SizedBox(height: 8),
                    _bentoTile(top6[4], 4, 138),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  children: [
                    _bentoTile(top6[2], 2, 108),
                    const SizedBox(height: 8),
                    _bentoTile(top6[5], 5, 168),
                  ],
                ),
              ),
            ],
          ),
          if (categories.length > 6) ...[
            const SizedBox(height: 8),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                mainAxisExtent: 120,
              ),
              itemCount: categories.length - 6,
              itemBuilder: (_, i) => _bentoTile(categories[6 + i], 6 + i, 120),
            ),
          ],
        ],
      );
    }

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
        mainAxisExtent: 132,
      ),
      itemCount: categories.length,
      itemBuilder: (_, i) => _bentoTile(categories[i], i, 132),
    );
  }

  Widget _bentoTile(CatalogCategory category, int index, double height) {
    final bgColor = ProductDiscoverTheme.categoryPastelColor(
      category.code ?? category.name,
      index,
    );
    return InkWell(
      onTap: () => onSelectCategory(category),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(12),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ProductDiscoverImage(
                imageUrl: category.imageUrl,
                fallbackAsset: ProductDiscoverTheme.categoryFallbackAsset(
                  category.code ?? category.name,
                ),
                fit: BoxFit.cover,
              ),
            ),
            SizedBox(
              height: 44,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    category.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: ProductDiscoverTheme.body1Bold(),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 2x2 or 2x3 compact showcase block matching Figma `12257:5498`, `12257:5528`, `12257:5554`.
class CatalogueGroupShowcaseCard extends StatelessWidget {
  const CatalogueGroupShowcaseCard({
    super.key,
    required this.title,
    required this.products,
    required this.onHeaderTap,
    required this.onProductTap,
    this.isFeatured2By3 = false,
    this.isLarge = false,
  });

  final String title;
  final List<Product> products;
  final VoidCallback onHeaderTap;
  final ValueChanged<Product> onProductTap;
  final bool isFeatured2By3;
  final bool isLarge;

  @override
  Widget build(BuildContext context) {
    if (products.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: onHeaderTap,
          borderRadius: BorderRadius.circular(8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ProductDiscoverTheme.title2Bold(),
                ),
              ),
              const SizedBox(width: 4),
              const Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: ProductDiscoverTheme.primary500,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: EdgeInsets.all(isLarge ? 14 : 8),
          decoration: BoxDecoration(
            color: ProductDiscoverTheme.primaryAlpha10,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: ProductDiscoverTheme.lineGrey200),
          ),
          child: isFeatured2By3 && products.length >= 3
              ? Column(
                  children: [
                    _miniTile(products[0], height: 151, isHero: true),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(child: _miniTile(products[1], height: 84)),
                        const SizedBox(width: 4),
                        Expanded(child: _miniTile(products[2], height: 84)),
                      ],
                    ),
                  ],
                )
              : GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: isLarge ? 8 : 4,
                    mainAxisSpacing: isLarge ? 8 : 4,
                    childAspectRatio: 1.0,
                  ),
                  itemCount: products.take(4).length,
                  itemBuilder: (_, i) => _miniTile(
                    products[i],
                    height: isLarge ? 147 : 84,
                    isHero: isLarge,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _miniTile(Product product, {required double height, bool isHero = false}) {
    return InkWell(
      onTap: () => onProductTap(product),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        height: height,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: ProductDiscoverTheme.neutral100,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: ProductDiscoverTheme.lineGrey100),
        ),
        child: Column(
          children: [
            Expanded(
              child: ProductDiscoverImage(
                imageUrl:
                    product.images.isNotEmpty ? product.images.first : null,
                fallbackAsset: ProductDiscoverTheme.categoryFallbackAsset(
                  product.displayCategory,
                ),
                borderRadius: BorderRadius.circular(6),
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              product.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: (isHero
                      ? ProductDiscoverTheme.body1Bold()
                      : ProductDiscoverTheme.captionChip(
                          color: ProductDiscoverTheme.inkBlack,
                        ).copyWith(fontSize: 10)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Approved Figma horizontal category tab strip (`12257:5619` in Hub and
/// `12180:4324` in Curated Picks) with a continuous smooth bottom hairline and
/// animated `#0B6234` active indicator bar.
class CuratedCategoryTabStrip extends StatelessWidget {
  const CuratedCategoryTabStrip({
    super.key,
    required this.categories,
    required this.selectedCategory,
    required this.onSelect,
    this.useLavenderSurface = true,
  });

  final List<CatalogCategory> categories;
  final String selectedCategory;
  final ValueChanged<CatalogCategory> onSelect;
  final bool useLavenderSurface;

  @override
  Widget build(BuildContext context) {
    final tabs = <CatalogCategory>[
      const CatalogCategory(id: 'Top picks', name: 'Top picks'),
      ...categories,
    ];

    final stripContent = Container(
      height: 106,
      color: useLavenderSurface
          ? ProductDiscoverTheme.curatedStripBg
          : ProductDiscoverTheme.neutral100,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: useLavenderSurface
                    ? ProductDiscoverTheme.neutral200.withValues(alpha: 0.9)
                    : ProductDiscoverTheme.neutral200,
              ),
            ),
          ),
          ListView.builder(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            itemCount: tabs.length,
            itemBuilder: (_, index) {
              final cat = tabs[index];
              final selectedLower = selectedCategory.trim().toLowerCase();
              final active = selectedLower == cat.name.trim().toLowerCase() ||
                  selectedLower == cat.id.trim().toLowerCase() ||
                  (cat.code != null &&
                      selectedLower == cat.code!.trim().toLowerCase());
              final isTopPicks = cat.id.toLowerCase() == 'top picks';

              return InkWell(
                onTap: () => onSelect(cat),
                child: SizedBox(
                  width: 78,
                  height: 106,
                  child: Column(
                    children: [
                      const SizedBox(height: 13),
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: isTopPicks
                              ? const Color(0xFFEEF0FA)
                              : const Color(0xFFF3FBF6),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: ProductDiscoverImage(
                          imageUrl: cat.imageUrl,
                          fallbackAsset: ProductDiscoverTheme.categoryFallbackAsset(
                            cat.code ?? cat.name,
                            smallThumb: true,
                          ),
                          fit: isTopPicks ? BoxFit.contain : BoxFit.cover,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      const SizedBox(height: 7),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 1),
                          child: Text(
                            cat.name,
                            maxLines: 2,
                            textAlign: TextAlign.center,
                            overflow: TextOverflow.ellipsis,
                            style: active
                                ? ProductDiscoverTheme.body2(
                                    color: ProductDiscoverTheme.inkBlack,
                                  ).copyWith(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    height: 15.5 / 11.5,
                                  )
                                : ProductDiscoverTheme.body2(
                                    color: ProductDiscoverTheme.neutral800,
                                  ).copyWith(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w400,
                                    height: 15.5 / 11.5,
                                  ),
                          ),
                        ),
                      ),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        height: 4,
                        width: active ? 65 : 0,
                        decoration: BoxDecoration(
                          color: active
                              ? ProductDiscoverTheme.primary500
                              : Colors.transparent,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(4),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );

    if (!useLavenderSurface) return stripContent;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: stripContent,
    );
  }
}
