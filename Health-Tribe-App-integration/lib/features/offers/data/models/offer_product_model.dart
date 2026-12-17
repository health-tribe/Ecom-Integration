import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/config/env.dart';

String _resolveOfferMediaUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty ||
      trimmed.startsWith('http://') ||
      trimmed.startsWith('https://') ||
      trimmed.startsWith('assets/') ||
      trimmed.startsWith('asset:')) {
    return trimmed;
  }
  final base = Env.apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
  final path = trimmed.startsWith('/') ? trimmed : '/$trimmed';
  return '$base$path';
}

/// Summary of an eligible LIVE catalog product linked to an Offer Card.
class OfferLinkedProduct {
  final String id;
  final String slug;
  final String name;
  final String? subtitle;
  final String? brandName;
  final String? categoryName;
  final int minSellingPricePaise;
  final int minMrpPaise;
  final int totalAvailableStock;
  final String? primaryMediaUrl;
  final bool isCoinRedeemable;
  final int maxCoinDiscountBps;

  const OfferLinkedProduct({
    required this.id,
    required this.slug,
    required this.name,
    this.subtitle,
    this.brandName,
    this.categoryName,
    required this.minSellingPricePaise,
    required this.minMrpPaise,
    required this.totalAvailableStock,
    this.primaryMediaUrl,
    this.isCoinRedeemable = false,
    this.maxCoinDiscountBps = 0,
  });

  factory OfferLinkedProduct.fromJson(Map<String, dynamic> json) {
    final rawImg = (json['primary_media_url'] ?? '').toString().trim();
    return OfferLinkedProduct(
      id: (json['id'] ?? '').toString(),
      slug: (json['slug'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      subtitle: json['subtitle']?.toString(),
      brandName: json['brand_name']?.toString(),
      categoryName: json['category_name']?.toString(),
      minSellingPricePaise: _parseInt(json['min_selling_price_paise'], fallback: 0),
      minMrpPaise: _parseInt(json['min_mrp_paise'], fallback: 0),
      totalAvailableStock: _parseInt(json['total_available_stock'], fallback: 0),
      primaryMediaUrl: rawImg.isEmpty ? null : _resolveOfferMediaUrl(rawImg),
      isCoinRedeemable: _parseBool(json['is_coin_redeemable'], fallback: false),
      maxCoinDiscountBps: _parseInt(json['max_coin_discount_bps'], fallback: 0),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'slug': slug,
        'name': name,
        'subtitle': subtitle,
        'brand_name': brandName,
        'category_name': categoryName,
        'min_selling_price_paise': minSellingPricePaise,
        'min_mrp_paise': minMrpPaise,
        'total_available_stock': totalAvailableStock,
        'primary_media_url': primaryMediaUrl,
        'is_coin_redeemable': isCoinRedeemable,
        'max_coin_discount_bps': maxCoinDiscountBps,
      };
}

/// Per-quantity pricing tier configured from the admin backend.
class OfferQtyOption {
  final int qty;
  final num offerPrice;
  final num originalPrice;
  final String discountLabel;

  const OfferQtyOption({
    required this.qty,
    required this.offerPrice,
    required this.originalPrice,
    required this.discountLabel,
  });

  factory OfferQtyOption.fromJson(Map<String, dynamic> json) {
    return OfferQtyOption(
      qty: _parseInt(json['qty'], fallback: 1),
      offerPrice: _parseNum(json['offer_price'] ?? json['offerPrice'], fallback: 0),
      originalPrice: _parseNum(json['original_price'] ?? json['originalPrice'], fallback: 0),
      discountLabel: (json['discount_label'] ?? json['discountLabel'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'qty': qty,
        'offer_price': offerPrice,
        'original_price': originalPrice,
        'discount_label': discountLabel,
      };
}

/// Dynamic key-value specification row configured by admin (e.g., Validity, Delivery).
class OfferDetailSpec {
  final String label;
  final String value;

  const OfferDetailSpec({
    required this.label,
    required this.value,
  });

  factory OfferDetailSpec.fromJson(Map<String, dynamic> json) {
    return OfferDetailSpec(
      label: (json['label'] ?? json['key'] ?? '').toString(),
      value: (json['value'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'label': label,
        'value': value,
      };
}

/// Admin-driven offer product model rendered in Discover and OfferDetailPage.
class OfferProduct {
  final String id;
  final bool isActive;
  final String title;
  final String subtitle;
  final String brand;
  final String productImageUrl;
  final List<String> galleryImages;
  final String currencySymbol;
  final num offerPrice;
  final num originalPrice;
  final String discountLabel;
  final String backgroundColorHex;
  final int goldCoins;
  final int silverCoins;
  final bool isCoinRedeemable;
  final String allowedCoinType; // 'GOLD' | 'SILVER' | 'BOTH'
  final int maxCoinDiscountBps;
  final String memberBadge;
  final double rating;
  final int ratingCount;
  final int defaultQty;
  final int maxQty;
  final List<OfferQtyOption> qtyOptions;
  final String actionType; // 'detail_page' | 'external_url'
  final String actionUrl;
  final String ctaText;
  final String headerTitle;
  final String detailsSectionTitle;
  final String qtyLabel;
  final String totalLabel;
  final String savingsPrefix;
  final String description;
  final List<String> highlights;
  final List<OfferDetailSpec> specs;
  final String terms;
  final List<String> relatedChallenges;
  final List<String> linkedProductIds;
  final List<OfferLinkedProduct> eligibleProducts;
  final String targetType; // 'product' | 'collection' | 'offer'
  final String? targetProductId;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final bool isPubliclyVisible;

  const OfferProduct({
    required this.id,
    required this.isActive,
    required this.title,
    required this.subtitle,
    this.brand = 'HealthTribe',
    required this.productImageUrl,
    this.galleryImages = const [],
    this.currencySymbol = '₹',
    required this.offerPrice,
    required this.originalPrice,
    required this.discountLabel,
    this.backgroundColorHex = '#FEF3B0',
    this.goldCoins = 200,
    this.silverCoins = 0,
    this.isCoinRedeemable = true,
    this.allowedCoinType = 'BOTH',
    this.maxCoinDiscountBps = 2000,
    this.memberBadge = 'Fit+',
    this.rating = 3.5,
    this.ratingCount = 2300,
    this.defaultQty = 1,
    this.maxQty = 5,
    this.qtyOptions = const [],
    this.actionType = 'detail_page',
    this.actionUrl = '',
    this.ctaText = 'Buy Now',
    this.headerTitle = '',
    this.detailsSectionTitle = 'Offer Details',
    this.qtyLabel = 'Select Quantity',
    this.totalLabel = 'Total',
    this.savingsPrefix = 'Save',
    this.description = '',
    this.highlights = const [],
    this.specs = const [],
    this.terms = '',
    this.relatedChallenges = const [],
    this.linkedProductIds = const [],
    this.eligibleProducts = const [],
    this.targetType = 'offer',
    this.targetProductId,
    this.startsAt,
    this.endsAt,
    this.isPubliclyVisible = true,
  });

  bool get isCurrentlyEligible {
    if (!isActive || !isPubliclyVisible) return false;
    final now = DateTime.now().toUtc();
    if (startsAt != null && now.isBefore(startsAt!.toUtc())) return false;
    if (endsAt != null && !now.isBefore(endsAt!.toUtc())) return false;
    if (linkedProductIds.isNotEmpty && eligibleProducts.isEmpty) return false;
    return true;
  }

  factory OfferProduct.fromJson(Map<String, dynamic> json) {
    final details = json['details'] is Map
        ? Map<String, dynamic>.from(json['details'] as Map)
        : const <String, dynamic>{};

    final rawOptions = json['qty_options'] ?? json['qtyOptions'];
    final parsedOptions = <OfferQtyOption>[];
    if (rawOptions is List) {
      for (final item in rawOptions) {
        if (item is Map) {
          parsedOptions.add(
            OfferQtyOption.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }

    final rawHighlights = details['highlights'] ?? json['highlights'];
    final parsedHighlights = <String>[];
    if (rawHighlights is List) {
      for (final h in rawHighlights) {
        final text = h.toString().trim();
        if (text.isNotEmpty) parsedHighlights.add(text);
      }
    }

    final rawSpecs = details['specs'] ?? json['specs'];
    final parsedSpecs = <OfferDetailSpec>[];
    if (rawSpecs is List) {
      for (final s in rawSpecs) {
        if (s is Map) {
          final spec = OfferDetailSpec.fromJson(Map<String, dynamic>.from(s));
          if (spec.label.isNotEmpty && spec.value.isNotEmpty) {
            parsedSpecs.add(spec);
          }
        }
      }
    }

    final rawGallery = json['gallery_images'] ?? json['galleryImages'];
    final parsedGallery = <String>[];
    if (rawGallery is List) {
      for (final g in rawGallery) {
        final url = g.toString().trim();
        if (url.isNotEmpty) parsedGallery.add(url);
      }
    }

    final rawChallenges =
        details['related_challenges'] ?? json['related_challenges'] ?? json['relatedChallenges'];
    final parsedChallenges = <String>[];
    if (rawChallenges is List) {
      for (final c in rawChallenges) {
        final text = c.toString().trim();
        if (text.isNotEmpty) parsedChallenges.add(text);
      }
    }

    final rawLinkedIds = json['linked_product_ids'];
    final parsedLinkedIds = rawLinkedIds is List
        ? rawLinkedIds.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList()
        : const <String>[];

    final rawEligible = json['eligible_products'];
    final parsedEligible = <OfferLinkedProduct>[];
    if (rawEligible is List) {
      for (final item in rawEligible) {
        if (item is Map) {
          parsedEligible.add(OfferLinkedProduct.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }

    final rawTargetType = (json['target_type'] ?? '').toString().trim();
    final resolvedTargetType = rawTargetType.isNotEmpty
        ? rawTargetType
        : (parsedEligible.length > 1
            ? 'collection'
            : (parsedEligible.length == 1 ? 'product' : 'offer'));
    final resolvedTargetProductId = json['target_product_id']?.toString() ??
        (parsedEligible.isNotEmpty ? parsedEligible.first.id : null);

    return OfferProduct(
      id: (json['id'] ?? '').toString(),
      isActive: _parseBool(json['is_active'] ?? json['isActive'], fallback: true),
      title: (json['title'] ?? 'Offer Product').toString(),
      subtitle: (json['subtitle'] ?? '').toString(),
      brand: (json['brand'] ?? 'HealthTribe').toString(),
      productImageUrl: _resolveOfferMediaUrl(
        (json['product_image_url'] ?? json['productImageUrl'] ?? '').toString(),
      ),
      galleryImages: parsedGallery.map(_resolveOfferMediaUrl).toList(),
      currencySymbol:
          (json['currency_symbol'] ?? json['currencySymbol'] ?? '₹').toString(),
      offerPrice: _parseNum(json['offer_price'] ?? json['offerPrice'], fallback: 0),
      originalPrice:
          _parseNum(json['original_price'] ?? json['originalPrice'], fallback: 0),
      discountLabel:
          (json['discount_label'] ?? json['discountLabel'] ?? '').toString(),
      backgroundColorHex:
          (json['background_color'] ?? json['backgroundColor'] ?? '#FEF3B0')
              .toString(),
      goldCoins: _parseInt(json['gold_coins'] ?? json['goldCoins'], fallback: 200),
      silverCoins: _parseInt(json['silver_coins'] ?? json['silverCoins'], fallback: 0),
      isCoinRedeemable: _parseBool(
        json['is_coin_redeemable'] ?? json['isCoinRedeemable'],
        fallback: true,
      ),
      allowedCoinType: (json['allowed_coin_type'] ?? json['allowedCoinType'] ?? 'BOTH')
          .toString()
          .toUpperCase(),
      maxCoinDiscountBps: _parseInt(
        json['max_coin_discount_bps'] ?? json['maxCoinDiscountBps'],
        fallback: 2000,
      ),
      memberBadge: (json['member_badge'] ?? json['memberBadge'] ?? 'Fit+').toString(),
      rating: _parseNum(json['rating'], fallback: 3.5).toDouble(),
      ratingCount: _parseInt(json['rating_count'] ?? json['ratingCount'], fallback: 2300),
      defaultQty: _parseInt(json['default_qty'] ?? json['defaultQty'], fallback: 1),
      maxQty: _parseInt(json['max_qty'] ?? json['maxQty'], fallback: 5),
      qtyOptions: parsedOptions,
      actionType:
          (json['action_type'] ?? json['actionType'] ?? 'detail_page').toString(),
      actionUrl: (json['action_url'] ?? json['actionUrl'] ?? '').toString(),
      ctaText: (json['cta_text'] ?? json['ctaText'] ?? 'Buy Now').toString(),
      headerTitle:
          (details['header_title'] ?? json['header_title'] ?? '').toString(),
      detailsSectionTitle:
          (details['section_title'] ?? json['details_section_title'] ?? 'Offer Details')
              .toString(),
      qtyLabel:
          (details['qty_label'] ?? json['qty_label'] ?? 'Select Quantity')
              .toString(),
      totalLabel:
          (details['total_label'] ?? json['total_label'] ?? 'Total')
              .toString(),
      savingsPrefix:
          (details['savings_prefix'] ?? json['savings_prefix'] ?? 'Save')
              .toString(),
      description:
          (details['description'] ?? json['description'] ?? '').toString(),
      highlights: parsedHighlights,
      specs: parsedSpecs,
      terms: (details['terms'] ?? json['terms'] ?? '').toString(),
      relatedChallenges: parsedChallenges,
      linkedProductIds: parsedLinkedIds,
      eligibleProducts: parsedEligible,
      targetType: resolvedTargetType,
      targetProductId: resolvedTargetProductId,
      startsAt: json['starts_at'] != null ? DateTime.tryParse(json['starts_at'].toString()) : null,
      endsAt: json['ends_at'] != null ? DateTime.tryParse(json['ends_at'].toString()) : null,
      isPubliclyVisible: _parseBool(json['is_publicly_visible'], fallback: true),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'is_active': isActive,
        'title': title,
        'subtitle': subtitle,
        'brand': brand,
        'product_image_url': productImageUrl,
        'gallery_images': galleryImages,
        'currency_symbol': currencySymbol,
        'offer_price': offerPrice,
        'original_price': originalPrice,
        'discount_label': discountLabel,
        'background_color': backgroundColorHex,
        'gold_coins': goldCoins,
        'silver_coins': silverCoins,
        'is_coin_redeemable': isCoinRedeemable,
        'allowed_coin_type': allowedCoinType,
        'max_coin_discount_bps': maxCoinDiscountBps,
        'member_badge': memberBadge,
        'rating': rating,
        'rating_count': ratingCount,
        'default_qty': defaultQty,
        'max_qty': maxQty,
        'qty_options': qtyOptions.map((o) => o.toJson()).toList(),
        'action_type': actionType,
        'action_url': actionUrl,
        'cta_text': ctaText,
        'linked_product_ids': linkedProductIds,
        'eligible_products': eligibleProducts.map((p) => p.toJson()).toList(),
        'target_type': targetType,
        'target_product_id': targetProductId,
        'starts_at': startsAt?.toIso8601String(),
        'ends_at': endsAt?.toIso8601String(),
        'is_publicly_visible': isPubliclyVisible,
        'details': {
          'header_title': headerTitle,
          'section_title': detailsSectionTitle,
          'qty_label': qtyLabel,
          'total_label': totalLabel,
          'savings_prefix': savingsPrefix,
          'description': description,
          'highlights': highlights,
          'specs': specs.map((s) => s.toJson()).toList(),
          'terms': terms,
          'related_challenges': relatedChallenges,
        },
      };

  /// Resolves the pricing tier for [qty], falling back to base price * qty.
  OfferQtyOption pricingForQty(int qty) {
    for (final opt in qtyOptions) {
      if (opt.qty == qty) return opt;
    }
    final safeQty = qty < 1 ? 1 : qty;
    return OfferQtyOption(
      qty: safeQty,
      offerPrice: offerPrice * safeQty,
      originalPrice: originalPrice * safeQty,
      discountLabel: discountLabel,
    );
  }

  /// Available quantity choices for the dropdown selector.
  List<int> get availableQuantities {
    if (qtyOptions.isNotEmpty) {
      return qtyOptions.map((e) => e.qty).toList();
    }
    final upper = maxQty < 1 ? 1 : maxQty;
    return List<int>.generate(upper, (i) => i + 1);
  }

  /// Parses [backgroundColorHex] into a Flutter [Color], defaulting to soft yellow.
  Color get resolvedBackgroundColor {
    final cleaned = backgroundColorHex.replaceFirst('#', '').trim();
    if (cleaned.length == 6) {
      final parsed = int.tryParse('FF$cleaned', radix: 16);
      if (parsed != null) return Color(parsed);
    } else if (cleaned.length == 8) {
      final parsed = int.tryParse(cleaned, radix: 16);
      if (parsed != null) return Color(parsed);
    }
    return const Color(0xFFFEF3B0);
  }

  /// Formats a numeric price with Indian/standard comma grouping (e.g. 2500 -> 2,500).
  String formatPrice(num value) {
    final intVal = value.round();
    final str = intVal.toString();
    if (str.length <= 3) return '$currencySymbol $str';
    final lastThree = str.substring(str.length - 3);
    final rest = str.substring(0, str.length - 3);
    final formattedRest = rest.replaceAllMapped(
      RegExp(r'\B(?=(\d{2})+(?!\d))'),
      (_) => ',',
    );
    return '$currencySymbol $formattedRest,$lastThree';
  }

  /// Temporary sample used only when [ApiConstants.activeOffer] is not yet configured.
  factory OfferProduct.previewSample() {
    return const OfferProduct(
      id: 'offer-preview-01',
      isActive: true,
      title: 'Clean Nutrition',
      subtitle: 'Save up to Rs. 500 on every purchase',
      productImageUrl: 'assets/images/commerce/discover/cat_protein.webp',
      currencySymbol: '₹',
      offerPrice: 2500,
      originalPrice: 3000,
      discountLabel: 'upto 23% Off',
      backgroundColorHex: '#FEF3B0',
      defaultQty: 1,
      maxQty: 5,
      ctaText: 'Claim Offer',
      description:
          'Clean nutrition essentials curated by HealthTribe experts. Admin-configured details, images, and pricing will appear here automatically.',
      highlights: [
        'Save up to Rs. 500 on every purchase',
        'Admin-controlled pricing & quantity tiers',
        'Instant order or external checkout support',
      ],
    );
  }

  /// Temporary list of 3 preview offers when [ApiConstants.activeOffer] is not configured.
  static List<OfferProduct> previewSamples() {
    return [
      OfferProduct.previewSample(),
      const OfferProduct(
        id: 'offer-preview-02',
        isActive: true,
        title: 'Smart Hydration',
        subtitle: 'Stay hydrated and track your daily electrolyte balance',
        productImageUrl: 'assets/images/commerce/discover/cat_hydration_thumb.webp',
        currencySymbol: '₹',
        offerPrice: 1799,
        originalPrice: 2499,
        discountLabel: 'upto 28% Off',
        backgroundColorHex: '#FEF3B0',
        defaultQty: 1,
        maxQty: 5,
        ctaText: 'Claim Offer',
        description:
            'Smart hydration formula designed for daily recovery and optimal performance.',
      ),
      const OfferProduct(
        id: 'offer-preview-03',
        isActive: true,
        title: 'Whey Trial Challenge',
        subtitle: 'Kickstart your protein goals with our trial pack',
        productImageUrl: 'assets/images/commerce/discover/cat_supplements.webp',
        currencySymbol: '₹',
        offerPrice: 999,
        originalPrice: 1499,
        discountLabel: 'upto 33% Off',
        backgroundColorHex: '#FEF3B0',
        defaultQty: 1,
        maxQty: 5,
        ctaText: 'Claim Offer',
        description:
            'Complete whey protein trial challenge starter bundle.',
      ),
    ];
  }
}

int _parseInt(dynamic val, {required int fallback}) {
  if (val is int) return val;
  if (val is num) return val.toInt();
  if (val is String) return int.tryParse(val.trim()) ?? fallback;
  return fallback;
}

num _parseNum(dynamic val, {required num fallback}) {
  if (val is num) return val;
  if (val is String) return num.tryParse(val.trim()) ?? fallback;
  return fallback;
}

bool _parseBool(dynamic val, {required bool fallback}) {
  if (val is bool) return val;
  if (val is String) {
    final lower = val.trim().toLowerCase();
    if (lower == 'true' || lower == '1') return true;
    if (lower == 'false' || lower == '0') return false;
  }
  if (val is num) return val != 0;
  return fallback;
}
