import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:health_tribe_app/features/customer_support/presentation/support_navigation.dart';
import 'package:health_tribe_app/features/rewards/widgets/reward_coin_image.dart';

import '../../data/models/commerce_models.dart';
import '../../providers/commerce_provider.dart';
import '../commerce_routes.dart';
import '../widgets/commerce_format.dart';
import '../widgets/commerce_ui.dart';
import '../widgets/product_discover_cards.dart';
import '../widgets/product_discover_helpers.dart';

class ProductScreen extends ConsumerStatefulWidget {
  const ProductScreen({
    super.key,
    required this.id,
    required this.openCart,
    required this.openChallenge,
    required this.openShop,
    this.onShare,
    this.initialSkuId,
    this.onReturnToSupport,
  });
  final String id;
  final VoidCallback openCart, openShop;
  final void Function(ChallengeLink) openChallenge;
  final Future<void> Function(Product product)? onShare;
  final String? initialSkuId;
  final VoidCallback? onReturnToSupport;

  @override
  ConsumerState<ProductScreen> createState() => _ProductScreenState();
}

class _ProductScreenState extends ConsumerState<ProductScreen> {
  final _gallery = PageController();
  Product? _product;
  bool _loading = false;
  String? _error;
  int _variant = 0, _image = 0, _section = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _gallery.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final product = await ref
          .read(commerceControllerProvider)
          .repository
          .product(widget.id);
      if (mounted) {
        var initialVariantIndex = 0;
        final skuTarget = widget.initialSkuId?.trim();
        if (skuTarget != null && skuTarget.isNotEmpty) {
          final idx = product.listings.indexWhere(
            (l) =>
                l.skuId == skuTarget ||
                l.skuCode == skuTarget ||
                l.id == skuTarget,
          );
          if (idx >= 0) initialVariantIndex = idx;
        }
        setState(() {
          _product = product;
          _variant = initialVariantIndex;
          _image = 0;
          _section = 0;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = messageFor(error, 'Couldn’t load this product.'),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _share(Product product) async {
    try {
      if (widget.onShare != null) {
        await widget.onShare!(product);
      } else {
        await Clipboard.setData(
          ClipboardData(text: '${product.brand} · ${product.title}'),
        );
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Product name copied')));
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Couldn’t share this product.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final product = _product;
    if (product == null) {
      return ShopPage(
        title: 'Product details',
        busy: _loading,
        body: shopList([if (_error != null) Failure(_error!, _load)]),
      );
    }
    final listing = product.listings.isEmpty
        ? null
        : product.listings[_variant];
    final controller = ref.watch(commerceControllerProvider);
    final line = listing == null ? null : controller.lineFor(listing.id);
    final limit = line?.maxQuantity ?? listing?.stock ?? 0;

    final topPad = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: const Color(0xffecedeb),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                Stack(
                  children: [
                    Container(
                      width: double.infinity,
                      height: 344 + topPad,
                      color: const Color(0xffe1e9c7),
                      child: product.images.isEmpty
                          ? const ShopImage(null)
                          : PageView.builder(
                              controller: _gallery,
                              itemCount: product.images.length,
                              onPageChanged: (index) =>
                                  setState(() => _image = index),
                              itemBuilder: (_, index) => Padding(
                                padding: EdgeInsets.fromLTRB(
                                  24,
                                  topPad + 52,
                                  24,
                                  28,
                                ),
                                child: ShopImage(
                                  product.images[index],
                                  fit: BoxFit.contain,
                                ),
                              ),
                            ),
                    ),
                    Positioned(
                      top: topPad + 10,
                      left: 12,
                      right: 12,
                            child: Row(
                              children: [
                                IconButton.filledTonal(
                                  tooltip: 'Back',
                                  onPressed: () => Navigator.canPop(context)
                                      ? Navigator.maybePop(context)
                                      : widget.openShop(),
                                  style: IconButton.styleFrom(
                                    backgroundColor: Colors.white,
                                    foregroundColor: ink,
                                  ),
                                  icon: const Icon(Icons.chevron_left_rounded),
                                ),
                                const Spacer(),
                                IconButton.filledTonal(
                                  tooltip: 'Search shop',
                                  onPressed: widget.openShop,
                                  style: IconButton.styleFrom(
                                    backgroundColor: Colors.white,
                                    foregroundColor: ink,
                                  ),
                                  icon: const Icon(Icons.search_rounded),
                                ),
                                const SizedBox(width: 6),
                                IconButton.filledTonal(
                                  tooltip: 'Share product',
                                  onPressed: () => _share(product),
                                  style: IconButton.styleFrom(
                                    backgroundColor: Colors.white,
                                    foregroundColor: ink,
                                  ),
                                  icon: const Icon(Icons.ios_share_outlined),
                                ),
                              ],
                            ),
                          ),
                          Positioned(
                            bottom: 35,
                            right: 14,
                            child: Column(
                              children: [
                                WishlistHeartButton(
                                  isFavorite: controller.isFavorite(product.id),
                                  tooltip: controller.isFavorite(product.id)
                                      ? 'Remove favorite'
                                      : 'Add favorite',
                                  onPressed: () =>
                                      controller.toggleFavorite(product.id),
                                ),
                                if (product.images.length > 1) ...[
                                  const SizedBox(height: 6),
                                  GestureDetector(
                                    onTap: () => _gallery.animateToPage(
                                      0,
                                      duration: const Duration(
                                        milliseconds: 220,
                                      ),
                                      curve: Curves.easeOut,
                                    ),
                                    child: Container(
                                      width: 42,
                                      height: 42,
                                      padding: const EdgeInsets.all(2),
                                      decoration: const BoxDecoration(
                                        shape: BoxShape.circle,
                                        gradient: SweepGradient(
                                          colors: [
                                            Color(0xfff6903b),
                                            Color(0xffdb22ba),
                                            Color(0xff523aef),
                                            Color(0xff35dcaf),
                                            Color(0xfff3ea45),
                                            Color(0xfff6903b),
                                          ],
                                        ),
                                      ),
                                      child: ClipOval(
                                        child: ShopImage(product.images.first),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (product.images.length > 1)
                            Positioned(
                              bottom: 0,
                              left: 0,
                              right: 0,
                              child: _dots(product.images.length, _image),
                            ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
                        child: Column(
                          children: [
                            if (widget.onReturnToSupport != null)
                              ReturnToCareBanner(
                                onReturn: widget.onReturnToSupport!,
                              ),
                            _productInfo(product, listing),
                            if (product.challenges.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              _related(product),
                            ],
                            if (product.sections.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              _sections(product),
                            ],
                            _relatedCatalogProducts(controller, product),
                            const SizedBox(height: 10),
                            _supportEntryPanel(product, listing),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (controller.error != null)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Label(controller.error!, color: gold, size: 12),
                  ),
                _productActions(
                  controller,
                  line?.quantity ?? 0,
                  limit,
                  listing,
                  product,
                ),
              ],
            ),
    );
  }

  Widget _dots(int count, int selected) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 9),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < count; i++)
          Container(
            width: 8,
            height: 8,
            margin: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              color: i == selected ? brightGreen : lineColor,
              shape: BoxShape.circle,
            ),
          ),
      ],
    ),
  );

  Widget _productInfo(Product product, Listing? listing) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (product.rating != null)
                    Row(
                      children: [
                        for (var i = 0; i < 5; i++)
                          Icon(
                            i + 1 <= product.rating!
                                ? Icons.star_rounded
                                : (i < product.rating!
                                      ? Icons.star_half_rounded
                                      : Icons.star_border_rounded),
                            size: 16,
                          ),
                        if (product.ratingCount != null)
                          Flexible(
                            child: Label(
                              '  ${indianDigits(product.ratingCount!)}',
                              color: muted,
                              size: 12,
                            ),
                          ),
                      ],
                    ),
                  const SizedBox(height: 6),
                  Label(product.brand, size: 15, color: muted),
                  Label(product.title, size: 23, weight: FontWeight.w800),
                ],
              ),
            ),
            if (product.memberBadge != null)
              product.memberBadge!.toLowerCase() == 'fit+'
                  ? SvgPicture.asset(
                      'assets/images/Fit+ gold badge.svg',
                      width: 57,
                      height: 57,
                    )
                  : Container(
                      width: 57,
                      height: 57,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: const Color(0xffa67437),
                          width: 2,
                        ),
                        gradient: const LinearGradient(
                          colors: [
                            Color(0xff7c441c),
                            Color(0xffe6bb75),
                            Color(0xffa36a30),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                      ),
                      child: Label(
                        product.memberBadge!,
                        color: Colors.white,
                        size: 16,
                      ),
                    ),
          ],
        ),
        if (listing != null) ...[
          const SizedBox(height: 8),
          Label(listing.variant, color: muted, size: 13),
          const SizedBox(height: 5),
          if (product.listings.length > 1)
            Wrap(
              spacing: 7,
              runSpacing: 6,
              children: [
                for (var i = 0; i < product.listings.length; i++)
                  ChoiceChip(
                    label: Text(product.listings[i].variant),
                    selected: i == _variant,
                    showCheckmark: false,
                    selectedColor: mint,
                    side: const BorderSide(color: lineColor),
                    onSelected: (_) => setState(() => _variant = i),
                  ),
              ],
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Label(money(listing.price), size: 25, weight: FontWeight.w800),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: listing.stock <= 0 || listing.stockDisplayStatus == 'OUT_OF_STOCK'
                      ? const Color(0xFFFDE8E8)
                      : (listing.stock <= product.lowStockThreshold ||
                              listing.stockDisplayStatus == 'LOW_STOCK')
                          ? const Color(0xFFFEF3C7)
                          : mint,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  listing.stock <= 0 || listing.stockDisplayStatus == 'OUT_OF_STOCK'
                      ? 'Out of Stock'
                      : (listing.stock <= product.lowStockThreshold ||
                              listing.stockDisplayStatus == 'LOW_STOCK')
                          ? 'Only ${listing.stock} Left'
                          : 'In Stock',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: listing.stock <= 0 || listing.stockDisplayStatus == 'OUT_OF_STOCK'
                        ? const Color(0xFFB91C1C)
                        : (listing.stock <= product.lowStockThreshold ||
                                listing.stockDisplayStatus == 'LOW_STOCK')
                            ? const Color(0xFF92400E)
                            : green,
                  ),
                ),
              ),
            ],
          ),
          if (listing.mrp > listing.price)
            Wrap(
              spacing: 6,
              children: [
                Text(
                  money(listing.mrp),
                  style: const TextStyle(
                    color: muted,
                    decoration: TextDecoration.lineThrough,
                  ),
                ),
                const Label('MRP (incl. of all taxes)', color: muted, size: 12),
              ],
            ),
          if (listing.skuDetails.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: lineColor),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final entry in listing.skuDetails.entries)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: (entry.value.contains('\n') || entry.value.length > 60)
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Label(entry.key, color: muted, size: 12, weight: FontWeight.w600),
                                const SizedBox(height: 2),
                                Label(entry.value, size: 13),
                              ],
                            )
                          : Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(child: Label(entry.key, color: muted, size: 12)),
                                Expanded(
                                  child: Text(
                                    entry.value,
                                    textAlign: TextAlign.end,
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ],
                            ),
                    ),
                ],
              ),
            ),
          ],
          if (listing.gold > 0) ...[
            const SizedBox(height: 12),
            StatusPill(
              listing.effectivePricePaise != null &&
                      listing.coinBenefitPaise != null &&
                      listing.coinBenefitPaise! > 0
                  ? 'Use up to ${listing.gold} Gold Coins (${money(listing.effectivePricePaise!)} after GC)'
                  : 'Use up to ${listing.gold} Gold Coins in cart',
              leading: const RewardCoinImage.gold(width: 15, height: 15),
            ),
          ],
          if (listing.purchaseReward != null &&
              listing.purchaseReward!.estimatedCoins > 0) ...[
            const SizedBox(height: 8),
            StatusPill(
              listing.purchaseReward!.summaryLabel.isNotEmpty
                  ? '${listing.purchaseReward!.summaryLabel} on purchase'
                  : 'Earn ${indianDigits(listing.purchaseReward!.estimatedCoins)} ${listing.purchaseReward!.isGold ? 'Gold' : 'Silver'} Coins on purchase',
              leading: listing.purchaseReward!.isGold
                  ? const RewardCoinImage.gold(width: 15, height: 15)
                  : const RewardCoinImage.silver(width: 15, height: 15),
            ),
          ],
          if (product.offers.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: lineColor),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Label('Available offers', size: 13, weight: FontWeight.w800),
                  const SizedBox(height: 6),
                  for (final offer in product.offers)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: offer.isAutomatic
                            ? null
                            : () async {
                                await Clipboard.setData(ClipboardData(text: offer.code));
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Coupon ${offer.code} copied')),
                                  );
                                }
                              },
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              offer.isAutomatic
                                  ? Icons.auto_awesome_rounded
                                  : Icons.local_offer_outlined,
                              size: 16,
                              color: green,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Label(
                                    offer.isAutomatic
                                        ? '${offer.title} · Auto-applied in cart'
                                        : 'Use code ${offer.code} · ${offer.title}',
                                    size: 12,
                                    weight: FontWeight.w700,
                                  ),
                                  if (offer.summaryLabel.isNotEmpty)
                                    Label(offer.summaryLabel, size: 11, color: muted),
                                ],
                              ),
                            ),
                            if (!offer.isAutomatic)
                              const Icon(Icons.copy_rounded, size: 14, color: muted),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ],
    ),
  );

  Widget _related(Product product) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Label('Related challenges', size: 16, weight: FontWeight.w800),
        const SizedBox(height: 10),
        SizedBox(
          height: 92,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: product.challenges.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (_, index) {
              final challenge = product.challenges[index];
              return SizedBox(
                width: 130,
                child: Material(
                  color: const Color(0xff5d5d5d),
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => widget.openChallenge(challenge),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Label(challenge.title, color: Colors.white),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    ),
  );

  Widget _sections(Product product) {
    final sections = product.sections.entries.toList();
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < sections.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      selected: i == _section,
                      showCheckmark: false,
                      selectedColor: brightGreen,
                      backgroundColor: const Color(0xffededed),
                      labelStyle: TextStyle(
                        color: i == _section ? Colors.white : ink,
                      ),
                      side: BorderSide.none,
                      shape: const StadiumBorder(),
                      label: Text(sections[i].key),
                      onSelected: (_) => setState(() => _section = i),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Label(sections[_section].value, size: 13, color: muted),
        ],
      ),
    );
  }

  Widget _relatedCatalogProducts(
    CommerceController controller,
    Product product,
  ) {
    final all = controller.products ?? const <Product>[];
    final related = all
        .where(
          (p) =>
              p.id != product.id &&
              ((product.categoryName != null &&
                      p.categoryName?.toLowerCase() ==
                          product.categoryName!.toLowerCase()) ||
                  p.brand.toLowerCase() == product.brand.toLowerCase()),
        )
        .take(6)
        .toList(growable: false);
    if (related.isEmpty) return const SizedBox.shrink();

    return Column(
      children: [
        const SizedBox(height: 10),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Label('Related products', weight: FontWeight.w800),
              const SizedBox(height: 10),
              SizedBox(
                height: 262,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: related.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (_, index) {
                    final item = related[index];
                    return ProductHubCarouselCard(
                      product: item,
                      cartQuantity: ProductDiscoverHelpers.cartQuantityForProduct(
                        controller,
                        item,
                      ),
                      busy: controller.busy,
                      onTap: () => openCommerceProduct(
                        context,
                        ref,
                        item.id,
                        onReturnToSupport: widget.onReturnToSupport,
                      ),
                      onQuickAdd: () => ProductDiscoverHelpers.adjustCartQuantity(
                        context,
                        controller,
                        item,
                        delta: 1,
                      ),
                      onDecrement: () =>
                          ProductDiscoverHelpers.adjustCartQuantity(
                        context,
                        controller,
                        item,
                        delta: -1,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _supportEntryPanel(Product product, Listing? listing) => Panel(
    child: Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: () => CustomerSupportNavigator.openFromProduct(
              context,
              ref,
              productId: product.id,
              title: product.title,
              skuId: listing?.skuId ?? product.primaryListing?.skuId,
              brandId: product.brandId,
              brandName: product.brand,
              partnerId: product.partnerId,
            ),
            borderRadius: BorderRadius.circular(10),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: brightGreen.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    Icons.support_agent_rounded,
                    size: 18,
                    color: green,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Label(
                        'Need help with this product?',
                        size: 13,
                        weight: FontWeight.w700,
                      ),
                      Label(
                        'Ask Customer Care about variants or delivery',
                        size: 11.5,
                        color: muted,
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: muted),
              ],
            ),
          ),
        ),
        IconButton(
          tooltip: 'Report safety or damaged product',
          onPressed: () =>
              CustomerSupportNavigator.openProductSafetyOrDamageHelp(
                context,
                ref,
                productId: product.id,
                title: product.title,
                skuId: listing?.skuId ?? product.primaryListing?.skuId,
                brandId: product.brandId,
                brandName: product.brand,
                partnerId: product.partnerId,
                safetyUrgent: true,
              ),
          icon: const Icon(
            Icons.report_problem_outlined,
            size: 20,
            color: Color(0xffb42318),
          ),
        ),
      ],
    ),
  );

  Widget _productActions(
    CommerceController controller,
    int quantity,
    int limit,
    Listing? listing,
    Product product,
  ) {
    final selection = listing;
    final inCart = quantity > 0;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(19)),
          boxShadow: [BoxShadow(blurRadius: 18, color: Color(0x14000000))],
        ),
        child: Column(
          children: [
            if (inCart) ...[
              Row(
                children: [
                  SizedBox(
                    width: 28,
                    height: 37,
                    child: ShopImage(
                      product.images.firstOrNull,
                      fit: BoxFit.contain,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Label(
                          'Added to your cart',
                          color: green,
                          size: 15,
                          weight: FontWeight.w800,
                        ),
                        Label(
                          '${product.title} · Qty $quantity',
                          color: muted,
                          size: 12,
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.check_circle_outline_rounded, color: green),
                ],
              ),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                if (inCart && selection != null) ...[
                  Container(
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: lineColor),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Decrease item quantity',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 38,
                            minHeight: 44,
                          ),
                          onPressed: controller.locked
                              ? null
                              : () => controller.setListingQuantity(
                                  selection,
                                  quantity - 1,
                                ),
                          icon: const Icon(Icons.remove, size: 18, color: green),
                        ),
                        Label('$quantity', weight: FontWeight.w800),
                        IconButton(
                          tooltip: 'Increase item quantity',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 38,
                            minHeight: 44,
                          ),
                          onPressed: controller.locked || quantity >= limit
                              ? null
                              : () => controller.setListingQuantity(
                                  selection,
                                  quantity + 1,
                                ),
                          icon: const Icon(Icons.add, size: 18, color: green),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                if (!inCart &&
                    controller.session?.isOpen != true &&
                    selection != null &&
                    limit > 0) ...[
                  Expanded(
                    flex: 2,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: brightGreen,
                        side: const BorderSide(color: brightGreen),
                        minimumSize: const Size(0, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(15),
                        ),
                      ),
                      onPressed: controller.locked
                          ? null
                          : () async {
                              await controller.setListingQuantity(selection, 1);
                              if (!mounted) return;
                              if (controller.error != null) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(controller.error!)),
                                );
                                return;
                              }
                              widget.openCart();
                            },
                      child: const Text(
                        'Buy now',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  flex: 3,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: brightGreen,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(15),
                      ),
                    ),
                    onPressed: inCart || controller.session?.isOpen == true
                        ? widget.openCart
                        : (controller.locked || selection == null || limit == 0)
                        ? null
                        : () async {
                            await controller.setListingQuantity(selection, 1);
                            if (mounted && controller.error != null) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(controller.error!)),
                              );
                            }
                          },
                    child: inCart || controller.session?.isOpen == true
                        ? const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Flexible(child: Text('Go to cart')),
                              SizedBox(width: 8),
                              Icon(Icons.arrow_forward_rounded, size: 18),
                            ],
                          )
                        : Text(limit == 0 ? 'Unavailable' : 'Add to cart'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
