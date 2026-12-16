import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/features/offers/data/models/offer_product_model.dart';

/// Admin-driven Offer Product card displayed on the Discover screen.
/// Renders the uploaded offer image filling the full card box.
class DiscoverOfferCard extends StatelessWidget {
  final OfferProduct offer;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry? margin;
  final double? height;

  const DiscoverOfferCard({
    super.key,
    required this.offer,
    this.onTap,
    this.margin,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height ?? 344,
      width: double.infinity,
      margin: margin ?? const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: const Color(0xFFDCDCDC),
          width: 4,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Stack(
          fit: StackFit.expand,
          children: [
            _buildProductImage(),
            Material(
              color: Colors.transparent,
              child: InkWell(onTap: onTap),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProductImage() {
    final imagePath = offer.productImageUrl.trim();
    if (imagePath.isEmpty) {
      return const Center(
        child: Icon(
          Icons.local_offer_outlined,
          size: 36,
          color: Color(0xFF858585),
        ),
      );
    }

    if (imagePath.startsWith('assets/')) {
      if (imagePath.toLowerCase().endsWith('.svg')) {
        return SvgPicture.asset(
          imagePath,
          width: double.infinity,
          height: double.infinity,
          fit: BoxFit.cover,
        );
      }
      return Image.asset(
        imagePath,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        errorBuilder: (_, error, __) {
          debugPrint('[DiscoverOfferCard] Failed to load asset $imagePath: $error');
          return const Center(
            child: Icon(
              Icons.image_not_supported_outlined,
              size: 32,
              color: Color(0xFF858585),
            ),
          );
        },
      );
    }

    return AuthenticatedCachedImage(
      imageUrl: imagePath,
      width: double.infinity,
      height: double.infinity,
      fit: BoxFit.cover,
      placeholder: (_, __) => const Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: Color(0xFF14AE5C),
          ),
        ),
      ),
      errorWidget: (_, __, ___) => const Center(
        child: Icon(
          Icons.image_not_supported_outlined,
          size: 32,
          color: Color(0xFF858585),
        ),
      ),
    );
  }
}

/// Horizontal carousel of [DiscoverOfferCard] items with peeking neighbors
/// and pagination dots below, matching the 323x344 Figma spec.
class DiscoverOfferCarousel extends StatefulWidget {
  final List<OfferProduct> offers;
  final ValueChanged<OfferProduct> onOfferTap;

  const DiscoverOfferCarousel({
    super.key,
    required this.offers,
    required this.onOfferTap,
  });

  @override
  State<DiscoverOfferCarousel> createState() => _DiscoverOfferCarouselState();
}

class _DiscoverOfferCarouselState extends State<DiscoverOfferCarousel> {
  late final PageController _pageController;
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(viewportFraction: 0.89);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.offers.isEmpty) {
      return const SizedBox.shrink();
    }

    final itemCount = widget.offers.length;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 352,
          child: PageView.builder(
            controller: _pageController,
            itemCount: itemCount,
            onPageChanged: (index) {
              if (mounted) {
                setState(() => _currentIndex = index);
              }
            },
            itemBuilder: (context, index) {
              final offer = widget.offers[index];
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: DiscoverOfferCard(
                    offer: offer,
                    onTap: () => widget.onOfferTap(offer),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(itemCount, (index) {
            final isActive = index == _currentIndex;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              margin: const EdgeInsets.symmetric(horizontal: 5),
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isActive
                    ? const Color(0xFF14AE5C)
                    : const Color(0xFFE5E7EB),
              ),
            );
          }),
        ),
      ],
    );
  }
}
