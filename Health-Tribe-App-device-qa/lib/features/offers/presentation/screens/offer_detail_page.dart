import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/features/commerce/presentation/commerce_routes.dart';
import 'package:health_tribe_app/features/commerce/presentation/widgets/commerce_ui.dart';
import 'package:health_tribe_app/features/commerce/providers/commerce_provider.dart';
import 'package:health_tribe_app/features/offers/data/models/offer_product_model.dart';
import 'package:health_tribe_app/features/offers/providers/offer_provider.dart';
import 'package:health_tribe_app/features/rewards/widgets/reward_coin_image.dart';
import 'package:url_launcher/url_launcher.dart';

/// Product / Offer Detail screen matching the HealthTribe Commerce Product UI
/// with Wishlist, Fit+ badge, Gold Coins pill, Related challenges, tabbed
/// details, and Add-to-cart / Go-to-cart bar.
class OfferDetailPage extends ConsumerStatefulWidget {
  final OfferProduct offer;

  const OfferDetailPage({super.key, required this.offer});

  @override
  ConsumerState<OfferDetailPage> createState() => _OfferDetailPageState();
}

class _OfferDetailPageState extends ConsumerState<OfferDetailPage> {
  final PageController _gallery = PageController();
  int _image = 0;
  int _section = 0;
  int _selectedQtyTier = 0;

  @override
  void dispose() {
    _gallery.dispose();
    super.dispose();
  }

  Future<void> _share(OfferProduct activeOffer) async {
    await Clipboard.setData(
      ClipboardData(text: '${activeOffer.title} · ${activeOffer.subtitle}'),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Product details copied to clipboard')),
    );
  }

  List<String> _galleryImages(OfferProduct activeOffer) {
    final result = <String>[];
    final main = activeOffer.productImageUrl.trim();
    if (main.isNotEmpty) result.add(main);
    for (final extra in activeOffer.galleryImages) {
      final trimmed = extra.trim();
      if (trimmed.isNotEmpty && !result.contains(trimmed)) {
        result.add(trimmed);
      }
    }
    return result;
  }

  Widget _buildOfferImage(String path, {BoxFit fit = BoxFit.contain}) {
    if (path.isEmpty) {
      return const Center(
        child: Icon(Icons.shopping_bag_outlined, color: green, size: 42),
      );
    }
    if (path.startsWith('assets/')) {
      if (path.toLowerCase().endsWith('.svg')) {
        return SvgPicture.asset(path, fit: fit);
      }
      return Image.asset(path, fit: fit);
    }
    if (path.startsWith('asset:')) {
      return Image.asset(path.substring(6), fit: fit);
    }
    return AuthenticatedCachedImage(imageUrl: path, fit: fit);
  }

  @override
  Widget build(BuildContext context) {
    final offerState = ref.watch(offerProvider);
    final activeOffer = offerState.offers.firstWhere(
      (o) => o.id == widget.offer.id,
      orElse: () => widget.offer,
    );
    final controller = ref.watch(commerceControllerProvider);
    final cartLine = controller.lineFor(activeOffer.id);
    final cartQty = cartLine?.quantity ?? 0;
    final images = _galleryImages(activeOffer);

    final tiers = activeOffer.qtyOptions;
    final selectedQty = tiers.isNotEmpty
        ? tiers[_selectedQtyTier.clamp(0, tiers.length - 1)].qty
        : 1;
    final pricing = activeOffer.pricingForQty(selectedQty);

    return Scaffold(
      backgroundColor: const Color(0xffecedeb),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.zero,
                    children: [
                      _buildHeroGallery(context, controller, activeOffer, images),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 19, 14),
                        child: Column(
                          children: [
                            _buildProductInfo(activeOffer, pricing),
                            const SizedBox(height: 10),
                            _buildRelatedChallenges(activeOffer),
                            const SizedBox(height: 10),
                            _buildSections(activeOffer),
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
                _buildBottomBar(controller, activeOffer, cartQty),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeroGallery(
    BuildContext context,
    CommerceController controller,
    OfferProduct activeOffer,
    List<String> images,
  ) {
    final isFav = controller.isFavorite(activeOffer.id);
    return Stack(
      children: [
        Container(
          height: 354,
          color: const Color(0xffe1e9c7),
          child: images.isEmpty
              ? _buildOfferImage('')
              : PageView.builder(
                  controller: _gallery,
                  itemCount: images.length,
                  onPageChanged: (index) => setState(() => _image = index),
                  itemBuilder: (_, index) => Padding(
                    padding: const EdgeInsets.fromLTRB(32, 52, 32, 27),
                    child: _buildOfferImage(images[index], fit: BoxFit.contain),
                  ),
                ),
        ),
        Positioned(
          top: 10,
          left: 10,
          right: 13,
          child: Row(
            children: [
              IconButton.filledTonal(
                tooltip: 'Back',
                onPressed: () => Navigator.maybePop(context),
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: ink,
                ),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              const Spacer(),
              IconButton.filledTonal(
                tooltip: 'Search shop',
                onPressed: () => openCommerceShop(context),
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: ink,
                ),
                icon: const Icon(Icons.search_rounded),
              ),
              const SizedBox(width: 6),
              IconButton.filledTonal(
                tooltip: 'Share product',
                onPressed: () => _share(activeOffer),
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
                isFavorite: isFav,
                onPressed: () => controller.toggleFavorite(activeOffer.id),
              ),
              if (images.isNotEmpty) ...[
                const SizedBox(height: 6),
                GestureDetector(
                  onTap: () => _gallery.animateToPage(
                    0,
                    duration: const Duration(milliseconds: 220),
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
                      child: Container(
                        color: Colors.white,
                        child: _buildOfferImage(images.first, fit: BoxFit.cover),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < (images.isEmpty ? 1 : images.length); i++)
                  Container(
                    width: 8,
                    height: 8,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      color: i == _image ? brightGreen : lineColor,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildProductInfo(OfferProduct activeOffer, OfferQtyOption pricing) {
    return Panel(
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
                    Row(
                      children: [
                        for (var i = 0; i < 5; i++)
                          Icon(
                            i + 1 <= activeOffer.rating
                                ? Icons.star_rounded
                                : (i < activeOffer.rating
                                      ? Icons.star_half_rounded
                                      : Icons.star_border_rounded),
                            size: 16,
                            color: ink,
                          ),
                        Flexible(
                          child: Label(
                            '  ${activeOffer.ratingCount}',
                            color: muted,
                            size: 12,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Label(
                          activeOffer.brand.isNotEmpty
                              ? activeOffer.brand
                              : 'HealthTribe',
                          size: 15,
                          color: muted,
                        ),
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: muted,
                        ),
                      ],
                    ),
                    Label(activeOffer.title, size: 23, weight: FontWeight.w800),
                  ],
                ),
              ),
              activeOffer.memberBadge.isEmpty ||
                      activeOffer.memberBadge.toLowerCase() == 'fit+'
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
                        activeOffer.memberBadge,
                        color: Colors.white,
                        size: 16,
                      ),
                    ),
            ],
          ),
          const SizedBox(height: 6),
          Label(
            activeOffer.subtitle.isNotEmpty
                ? activeOffer.subtitle
                : 'Pack Size',
            color: muted,
            size: 13,
          ),
          if (activeOffer.qtyOptions.length > 1) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 7,
              children: [
                for (var i = 0; i < activeOffer.qtyOptions.length; i++)
                  ChoiceChip(
                    label: Text('Pack of ${activeOffer.qtyOptions[i].qty}'),
                    selected: i == _selectedQtyTier,
                    showCheckmark: false,
                    selectedColor: mint,
                    side: const BorderSide(color: lineColor),
                    onSelected: (_) => setState(() => _selectedQtyTier = i),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Label(
            activeOffer.formatPrice(pricing.offerPrice),
            size: 25,
            weight: FontWeight.w800,
          ),
          if (pricing.originalPrice > pricing.offerPrice)
            Wrap(
              spacing: 6,
              children: [
                Text(
                  activeOffer.formatPrice(pricing.originalPrice),
                  style: const TextStyle(
                    color: muted,
                    decoration: TextDecoration.lineThrough,
                  ),
                ),
                const Label('MRP (incl. of all taxes)', color: muted, size: 12),
              ],
            ),
          if (activeOffer.isCoinRedeemable) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: brightGreen,
                borderRadius: BorderRadius.circular(32),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ..._coinPillIcons(activeOffer),
                  const SizedBox(width: 6),
                  Label(
                    _coinPillLabel(activeOffer),
                    size: 12,
                    color: Colors.white,
                    weight: FontWeight.w700,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _coinPillIcons(OfferProduct offer) {
    final type = offer.allowedCoinType.toUpperCase();
    if (type == 'SILVER') {
      return const [RewardCoinImage.silver(width: 16, height: 16)];
    }
    if (type == 'BOTH' && offer.silverCoins > 0 && offer.goldCoins > 0) {
      return const [
        RewardCoinImage.gold(width: 16, height: 16),
        SizedBox(width: 3),
        RewardCoinImage.silver(width: 16, height: 16),
      ];
    }
    return const [RewardCoinImage.gold(width: 16, height: 16)];
  }

  String _coinPillLabel(OfferProduct offer) {
    final type = offer.allowedCoinType.toUpperCase();
    if (type == 'SILVER') {
      final count = offer.silverCoins > 0 ? offer.silverCoins : 100;
      return 'Use $count Silver Coins';
    }
    if (type == 'BOTH' && offer.silverCoins > 0 && offer.goldCoins > 0) {
      return 'Use ${offer.goldCoins} Gold or ${offer.silverCoins} Silver Coins';
    }
    return 'Use ${offer.goldCoins} Gold Coins';
  }

  Widget _buildRelatedChallenges(OfferProduct activeOffer) {
    final challenges = activeOffer.relatedChallenges.isNotEmpty
        ? activeOffer.relatedChallenges
        : const [
            '3-Day Challenge',
            'Hydration Streak',
            '10K Steps',
          ];
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Label('Related challenges', size: 16, weight: FontWeight.w800),
          const SizedBox(height: 10),
          SizedBox(
            height: 92,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: challenges.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (_, index) {
                return SizedBox(
                  width: 130,
                  child: Material(
                    color: const Color(0xff5d5d5d),
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => Navigator.maybePop(context),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Label(
                            challenges[index],
                            color: Colors.white,
                            weight: FontWeight.w600,
                          ),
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
  }

  Widget _buildSections(OfferProduct activeOffer) {
    final highlightsText = activeOffer.highlights.isNotEmpty
        ? activeOffer.highlights.map((h) => '• $h').join('\n')
        : 'Curated wellness essentials from HealthTribe partners.';
    final descriptionText = activeOffer.description.isNotEmpty
        ? activeOffer.description
        : activeOffer.subtitle;
    final specsText = activeOffer.specs.isNotEmpty
        ? activeOffer.specs.map((s) => '${s.label}: ${s.value}').join('\n')
        : 'Brand: HealthTribe\nOffer Discount: ${activeOffer.discountLabel}';
    final otherText = activeOffer.terms.isNotEmpty
        ? activeOffer.terms
        : 'Standard HealthTribe return & delivery policies apply.';

    final tabs = [
      ('Highlights', highlightsText),
      ('Description', descriptionText),
      ('Key details', specsText),
      ('Other info', otherText),
    ];

    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < tabs.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      selected: i == _section,
                      showCheckmark: false,
                      selectedColor: brightGreen,
                      backgroundColor: const Color(0xffededed),
                      labelStyle: TextStyle(
                        color: i == _section ? Colors.white : ink,
                        fontWeight: FontWeight.w600,
                      ),
                      side: BorderSide.none,
                      shape: const StadiumBorder(),
                      label: Text(tabs[i].$1),
                      onSelected: (_) => setState(() => _section = i),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Label(tabs[_section].$2, size: 13, color: muted),
        ],
      ),
    );
  }

  Widget _buildBottomBar(
    CommerceController controller,
    OfferProduct activeOffer,
    int quantity,
  ) {
    final inCart = quantity > 0;
    final limit = activeOffer.maxQty < 1 ? 5 : activeOffer.maxQty;

    return Container(
      padding: const EdgeInsets.fromLTRB(15, 12, 15, 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(19)),
        boxShadow: [BoxShadow(blurRadius: 18, color: Color(0x14000000))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (inCart) ...[
            Row(
              children: [
                SizedBox(
                  width: 28,
                  height: 37,
                  child: _buildOfferImage(
                    activeOffer.productImageUrl.trim(),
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
                        '${activeOffer.title} · Qty $quantity',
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
              if (inCart) ...[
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
                            : () => controller.setOfferQuantity(
                                activeOffer,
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
                            : () => controller.setOfferQuantity(
                                activeOffer,
                                quantity + 1,
                              ),
                        icon: const Icon(Icons.add, size: 18, color: green),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: brightGreen,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(15),
                    ),
                  ),
                  onPressed: controller.locked
                      ? null
                      : () async {
                          final rawUrl = activeOffer.actionUrl.trim();
                          if (!inCart && rawUrl.isNotEmpty) {
                            final uri = Uri.tryParse(rawUrl);
                            if (uri != null && await canLaunchUrl(uri)) {
                              await launchUrl(
                                uri,
                                mode: LaunchMode.externalApplication,
                              );
                              return;
                            }
                          }
                          if (inCart || controller.session?.isOpen == true) {
                            if (context.mounted) openCommerceCart(context, ref);
                          } else {
                            await controller.setOfferQuantity(activeOffer, 1);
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
                      : const Text('Add to cart'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
