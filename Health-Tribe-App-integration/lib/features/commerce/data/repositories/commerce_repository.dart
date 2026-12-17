import 'package:dio/dio.dart';
import 'package:health_tribe_app/core/config/env.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';

import '../models/cart_quote.dart';
import '../models/commerce_models.dart';
import '../models/delivery_address.dart';

final RegExp _apiBulletPrefixRe = RegExp(r'^[\s•\-–—*·]+');

String _stripApiBulletPrefix(String raw) =>
    raw.replaceFirst(_apiBulletPrefixRe, '').trim();

String _resolveApiMediaUrl(String raw, {String? baseUrl}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty ||
      trimmed.startsWith('http://') ||
      trimmed.startsWith('https://') ||
      trimmed.startsWith('asset:') ||
      trimmed.startsWith('assets/')) {
    return trimmed;
  }
  String rawBase = (baseUrl ?? '').trim();
  if (rawBase.isEmpty) {
    try {
      rawBase = Env.apiBaseUrl;
    } catch (_) {
      rawBase = '';
    }
  }
  final path = trimmed.startsWith('/') ? trimmed : '/$trimmed';
  if (rawBase.isEmpty) return path;
  final base = rawBase.replaceAll(RegExp(r'/+$'), '');
  return '$base$path';
}

/// Explicit QA catalogue mode distinguishing live local backend UAT from
/// isolated offline widget/golden fixtures. Production builds always use
/// authoritative backend calls via [ApiCommerceRepository].
enum QaCatalogMode {
  liveLocalBackend,
  offlineFixtures,
}

abstract final class QaCatalogConfig {
  static const String _rawMode = String.fromEnvironment(
    'QA_CATALOG_MODE',
    defaultValue: 'live_local_backend',
  );

  static QaCatalogMode resolve() {
    if (Env.isProd) return QaCatalogMode.liveLocalBackend;
    if (_rawMode.trim().toLowerCase() == 'offline_fixtures') {
      return QaCatalogMode.offlineFixtures;
    }
    return QaCatalogMode.liveLocalBackend;
  }
}

abstract interface class CommerceRepository {
  Future<List<Product>> catalog({
    String? query,
    String? brandId,
    String? categoryId,
  });
  Future<Product> product(String id);
  Future<CartQuote> cart();
  Future<CartQuote> updateCart(String quoteId, CartAction action);
  Future<CheckoutSession> startCheckout(
    CartQuote quote, {
    DeliveryAddress? deliveryAddress,
    String? idempotencyKey,
  });
  Future<CheckoutSession?> activeCheckout();
  Future<CheckoutSession> checkoutStatus(String sessionId);
  Future<CheckoutSession> cancelCheckout(String sessionId, {String? reason});
  Future<PaymentInitiationResult> initiatePayment(
    String sessionId, {
    String? idempotencyKey,
  });
  Future<CheckoutSession> markPaymentProcessing(
    String sessionId, {
    String? paymentId,
  });
  Future<PaymentVerificationResult> verifyPayment(
    String sessionId, {
    required String orderId,
    required String paymentId,
    required String signature,
  });
  Future<PaymentRecoveryResult> reportPaymentFailed(
    String sessionId, {
    String? reason,
    String? errorCode,
    String? paymentId,
    bool cancelled = false,
  });
  Future<PaymentRecoveryResult> recoverPayment(String sessionId);
  Future<OrderPage> orders(OrderFilter filter, {String? cursor});
  Future<OrderDetails> order(String id);
  Future<List<ReturnOption>> returnOptions(String orderId);
  Future<ReturnReceipt> submitReturn(
    String orderId,
    ReturnDraft draft,
    String requestKey,
  );
}

typedef CommerceRequest =
    Future<CommerceResponse> Function(
      String method,
      String path, {
      CartJson? body,
      Map<String, String>? headers,
    });

typedef PaymentLauncher =
    Future<RazorpayCheckoutOutcome> Function(
      CheckoutSession session,
      CartJson paymentOrder,
    );

class CommerceResponse {
  const CommerceResponse(this.status, this.body);
  final int status;
  final CartJson body;
}

class CommerceError implements Exception {
  const CommerceError(this.message, {this.statusCode, this.code});
  final String message;
  final int? statusCode;
  final String? code;
}

class CartChanged extends CommerceError {
  const CartChanged(
    this.quote,
    super.message, {
    super.statusCode,
    super.code,
  });
  final CartQuote quote;
}

class ActiveCheckoutConflict extends CommerceError {
  const ActiveCheckoutConflict(
    this.session,
    super.message, {
    super.statusCode,
    super.code,
  });
  final CheckoutSession session;
}

/// Bridges [DioClient] into [CommerceRequest] for backend-driven commerce APIs.
CommerceRequest dioCommerceRequest([Dio? dio]) {
  final client = dio ?? DioClient.instance.dio;
  return (method, path, {body, headers}) async {
    try {
      final response = await client.request<dynamic>(
        path,
        data: body,
        options: Options(
          method: method,
          headers: headers,
          validateStatus: (_) => true,
        ),
      );
      final raw = response.data;
      final map = raw is Map<String, dynamic>
          ? raw
          : raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{};
      return CommerceResponse(response.statusCode ?? 500, map);
    } on DioException catch (e) {
      throw CommerceError(
        e.message ?? 'Network error. Please check your connection.',
      );
    }
  };
}

class ApiCommerceRepository implements CommerceRepository {
  ApiCommerceRepository(this.request, {this.mediaBaseUrl});
  final CommerceRequest request;
  final String? mediaBaseUrl;
  final Map<String, String> _skuByListing = {};
  static const _base = '/api/commerce';
  static const _cart = '$_base/cart';
  static const _cartItems = '$_base/cart/items';

  String _order(String id) => '$_base/orders/${Uri.encodeComponent(id)}';

  String? _extractErrorMessage(CartJson body) {
    final err = body['error'];
    if (err is Map && err['message'] is String && (err['message'] as String).trim().isNotEmpty) {
      return (err['message'] as String).trim();
    }
    if (body['detail'] is String && (body['detail'] as String).trim().isNotEmpty) {
      return (body['detail'] as String).trim();
    }
    if (body['message'] is String && (body['message'] as String).trim().isNotEmpty) {
      return (body['message'] as String).trim();
    }
    return null;
  }

  String? _extractErrorCode(CartJson body) {
    final err = body['error'];
    if (err is Map && err['code'] is String && (err['code'] as String).trim().isNotEmpty) {
      return (err['code'] as String).trim();
    }
    return null;
  }

  CartJson? _extractErrorDetails(CartJson body) {
    final err = body['error'];
    if (err is Map && err['details'] is Map) {
      return Map<String, dynamic>.from(err['details'] as Map);
    }
    if (body['details'] is Map) {
      return Map<String, dynamic>.from(body['details'] as Map);
    }
    return null;
  }

  Future<CartJson> _call(
    String method,
    String path, {
    CartJson? body,
    String? key,
  }) async {
    final response = await request(
      method,
      path,
      body: body,
      headers: key == null ? null : {'Idempotency-Key': key},
    );
    if (response.status >= 200 && response.status < 300) return response.body;
    final code = _extractErrorCode(response.body);
    final message = _extractErrorMessage(response.body);
    final details = _extractErrorDetails(response.body);
    final rawQuote = details?['quote'] ?? response.body['quote'];
    if (response.status == 409 && rawQuote is Map) {
      final quoteMap = Map<String, dynamic>.from(rawQuote);
      final parsedQuote = quoteMap.containsKey('lines')
          ? CartQuote.fromJson(quoteMap)
          : _cartQuoteFromBackend(quoteMap);
      throw CartChanged(
        parsedQuote,
        message ?? 'Your cart changed. Review the updated total.',
        statusCode: response.status,
        code: code,
      );
    }
    if (response.status == 409 &&
        code == 'COMMERCE_ACTIVE_CHECKOUT_EXISTS' &&
        details?['checkout'] is Map) {
      throw ActiveCheckoutConflict(
        CheckoutSession.fromJson(
          Map<String, dynamic>.from(details!['checkout'] as Map),
        ),
        message ?? 'An active checkout session already exists.',
        statusCode: response.status,
        code: code,
      );
    }
    throw CommerceError(
      message ?? 'That action couldn’t be completed. Please try again.',
      statusCode: response.status,
      code: code,
    );
  }

  @override
  Future<List<Product>> catalog({
    String? query,
    String? brandId,
    String? categoryId,
  }) async {
    final qp = <String, String>{
      if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
      if (brandId != null && brandId.trim().isNotEmpty)
        'brand_id': brandId.trim(),
      if (categoryId != null && categoryId.trim().isNotEmpty)
        'category_id': categoryId.trim(),
    };
    final path = qp.isEmpty
        ? '$_base/products'
        : '$_base/products?${Uri(queryParameters: qp).query}';
    final data = await _call('GET', path);
    final rawItems = data['items'];
    if (rawItems is! List) return const [];
    final products = <Product>[];
    for (final raw in rawItems) {
      if (raw is! Map) continue;
      final m = Map<String, dynamic>.from(raw);
      final id = (m['id'] ?? '').toString();
      if (id.isEmpty) continue;
      products.add(
        Product.fromBackendCatalogJson(
          m,
          resolveMediaUrl: (u) => _resolveApiMediaUrl(u, baseUrl: mediaBaseUrl),
        ),
      );
    }
    return products;
  }

  @override
  Future<Product> product(String id) async {
    final raw = await _call('GET', '$_base/products/${Uri.encodeComponent(id)}');
    if (raw['product'] is! Map) {
      throw const CommerceError('This product is unavailable.');
    }
    final prod = Map<String, dynamic>.from(raw['product'] as Map);
    final rawMedia = (raw['media'] as List?) ?? const [];
    final mediaSorted = rawMedia
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList()
      ..sort(
        (a, b) => ((a['display_order'] as num?)?.toInt() ?? 0).compareTo(
          (b['display_order'] as num?)?.toInt() ?? 0,
        ),
      );
    final images = mediaSorted
        .map((m) => _resolveApiMediaUrl((m['url'] ?? '').toString(), baseUrl: mediaBaseUrl))
        .where((u) => u.isNotEmpty)
        .toList();

    final lowStockThreshold = (prod['low_stock_threshold'] as num?)?.toInt() ?? 5;
    final productName = (prod['name'] ?? 'Product').toString();

    final listings = <Listing>[];
    final rawSkus = (raw['skus'] as List?) ?? const [];
    for (final sRaw in rawSkus) {
      if (sRaw is! Map) continue;
      final s = Map<String, dynamic>.from(sRaw);
      final listingId = (s['listing_id'] ?? '').toString();
      final skuId = (s['sku_id'] ?? '').toString();
      if (listingId.isEmpty) continue;
      final variantLabel = (s['variant_name'] ?? '').toString().trim();
      final pricePaise = (s['selling_price_paise'] as num?)?.toInt() ?? 0;
      final mrpPaise = (s['mrp_paise'] as num?)?.toInt() ?? pricePaise;
      final availStock = (s['available_stock'] as num?)?.toInt() ?? 0;
      final stockStatus = s['stock_display_status']?.toString();
      final coinEnabled = prod['coin_redemption_enabled'] != false;
      final maxGold = coinEnabled
          ? ((s['max_redeemable_gold_coins'] as num?)?.toInt() ?? 0)
          : 0;
      final coinBenefitPaise = coinEnabled
          ? (s['coin_benefit_paise'] as num?)?.toInt()
          : null;
      final effectivePricePaise = coinEnabled
          ? (s['effective_price_paise'] as num?)?.toInt()
          : null;
      final rawReward = s['purchase_reward'];
      final purchaseReward = rawReward is Map
          ? PurchaseRewardInfo.fromJson(Map<String, dynamic>.from(rawReward))
          : null;

      final skuDetails = <String, String>{};
      final rawSkuAttrs = (s['configured_sku_attributes'] as List?) ?? const [];
      for (final aRaw in rawSkuAttrs) {
        if (aRaw is! Map) continue;
        final a = Map<String, dynamic>.from(aRaw);
        if (a['is_variant_axis'] == true) continue;
        final label = (a['label'] ?? '').toString().trim();
        final val = a['value'];
        if (label.isEmpty || val == null || val.toString().trim().isEmpty) {
          continue;
        }
        final unit = (a['unit'] ?? '').toString().trim();
        final formatted = val is List
            ? val
                  .map((e) => _stripApiBulletPrefix(e.toString()))
                  .where((x) => x.isNotEmpty)
                  .join(', ')
            : '$val${unit.isNotEmpty ? ' $unit' : ''}';
        if (formatted.isNotEmpty) skuDetails[label] = formatted;
      }

      listings.add(
        Listing(
          listingId,
          variantLabel.isNotEmpty ? variantLabel : 'Standard',
          pricePaise,
          mrpPaise,
          availStock,
          maxGold,
          skuId: skuId.isNotEmpty ? skuId : null,
          stockDisplayStatus: stockStatus,
          skuDetails: skuDetails,
          coinBenefitPaise: coinBenefitPaise,
          effectivePricePaise: effectivePricePaise,
          purchaseReward: purchaseReward,
        ),
      );
      if (skuId.isNotEmpty) {
        _skuByListing[listingId] = skuId;
      }
    }

    final sections = <String, String>{};
    final desc = (prod['description'] ?? '').toString().trim();
    if (desc.isNotEmpty) {
      sections['Description'] = desc;
    }
    final rawSections = (prod['configured_sections'] as List?) ?? const [];
    for (final secRaw in rawSections) {
      if (secRaw is! Map) continue;
      final sec = Map<String, dynamic>.from(secRaw);
      final secLabel = (sec['section_label'] ?? '').toString().trim();
      final rawItems = (sec['items'] as List?) ?? const [];
      final lines = <String>[];
      for (final itRaw in rawItems) {
        if (itRaw is! Map) continue;
        final it = Map<String, dynamic>.from(itRaw);
        final label = (it['label'] ?? '').toString().trim();
        final unit = (it['unit'] ?? '').toString().trim();
        final isCustom = it['is_custom'] == true;
        final dataType = (it['data_type'] ?? 'TEXT').toString();
        final val = it['value'];
        if (val == null) continue;
        if (dataType == 'LIST' && val is List) {
          final cleaned = val
              .map((e) => _stripApiBulletPrefix(e.toString()))
              .where((s) => s.isNotEmpty)
              .toList();
          if (cleaned.isEmpty) continue;
          if (isCustom && (cleaned.length == 1 || unit.isNotEmpty)) {
            lines.add(
              '$label: ${cleaned.join(', ')}${unit.isNotEmpty ? ' $unit' : ''}',
            );
          } else {
            if (isCustom &&
                !{'key highlights', 'highlights'}.contains(label.toLowerCase())) {
              lines.add('$label:');
            }
            for (final entry in cleaned) {
              lines.add('• $entry');
            }
          }
        } else {
          final strVal = val is bool
              ? (val ? 'Yes' : 'No')
              : val.toString().trim();
          if (strVal.isEmpty) continue;
          final fullVal = '$strVal${unit.isNotEmpty ? ' $unit' : ''}';
          if (dataType == 'TEXTAREA' ||
              fullVal.contains('\n') ||
              fullVal.length > 60) {
            lines.add('$label:\n$fullVal');
          } else {
            lines.add('$label: $fullVal');
          }
        }
      }
      if (secLabel.isNotEmpty && lines.isNotEmpty) {
        sections[secLabel] = lines.join('\n\n');
      }
    }

    final rawOffers = (prod['applicable_offers'] as List?) ?? const [];
    final offers = rawOffers
        .whereType<Map>()
        .map((m) => ApplicableOffer.fromJson(Map<String, dynamic>.from(m)))
        .toList(growable: false);

    return Product(
      id: (prod['id'] ?? id).toString(),
      brand: (prod['brand_name'] ?? 'HealthTribe').toString(),
      title: productName,
      images: images,
      listings: listings,
      sections: sections,
      offers: offers,
      lowStockThreshold: lowStockThreshold,
      productCode: prod['product_code']?.toString(),
      subtitle: prod['subtitle']?.toString(),
      brandId: prod['brand_id']?.toString(),
      categoryCode: prod['category_code']?.toString(),
      categoryName: prod['category_name']?.toString(),
      subcategory: prod['subcategory']?.toString(),
      tags: List<String>.from(prod['tags'] as List? ?? const []),
    );
  }

  @override
  Future<CartQuote> cart() async {
    final data = await _call('GET', _cart);
    CartJson? walletData;
    try {
      final walletRes = await request('GET', '/api/wallet/balance');
      if (walletRes.status >= 200 && walletRes.status < 300) {
        walletData = walletRes.body;
      }
    } catch (_) {
      // Wallet endpoint may be omitted in unit tests; server cart carries authoritative fallback.
    }
    return _cartQuoteFromBackend(data, walletData: walletData);
  }

  CartQuote _cartQuoteFromBackend(CartJson data, {CartJson? walletData}) {
    final rawItems = (data['items'] as List?) ?? const [];
    final lines = <CartJson>[];
    final notices = <String>[];
    var computedMrpTotal = 0;

    final cartWalletGold = (data['wallet_gold_balance'] as num?)?.toInt() ?? 0;
    var availableGc = cartWalletGold;
    var walletCoinEligible = data['wallet_coin_eligible'] as bool? ?? false;
    var coinDisabledReason = data['coin_redemption_disabled_reason']?.toString();
    final cartSpg = (data['silver_per_gold'] as num?)?.toInt() ?? 1000;
    final cartPpg = (data['paise_per_gold'] as num?)?.toInt() ?? 100;

    if (walletData != null) {
      final storageVer = (walletData['wallet_storage_version'] ?? '').toString();
      final spg = (walletData['silver_per_gold'] as num?)?.toInt() ?? cartSpg;
      final ppg = (walletData['paise_per_gold'] as num?)?.toInt() ?? cartPpg;
      final rawGold = (walletData['gold_balance'] as num?)?.toInt();
      if (spg != 1000 || ppg != 100) {
        walletCoinEligible = false;
        availableGc = 0;
        coinDisabledReason ??=
            'Gold Coin redemption is temporarily unavailable due to currency configuration.';
      } else if (storageVer != 'DENOMINATION_SPLIT' || rawGold == null) {
        walletCoinEligible = false;
        availableGc = 0;
        coinDisabledReason ??= 'Upgrade wallet to use Gold Coins';
      } else {
        availableGc = rawGold < 0 ? 0 : rawGold;
      }
    }

    for (final raw in rawItems) {
      if (raw is! Map) continue;
      final item = Map<String, dynamic>.from(raw);
      final id = (item['id'] ?? '').toString();
      final listingId = (item['listing_id'] ?? '').toString();
      final skuId = (item['sku_id'] ?? '').toString();
      if (id.isEmpty || listingId.isEmpty) continue;
      if (skuId.isNotEmpty) {
        _skuByListing[listingId] = skuId;
      }

      final title = (item['product_name'] ?? 'Product').toString();
      final rawVariant = (item['variant_name'] ?? '').toString().trim();
      final skuCode = (item['sku_code'] ?? '').toString().trim();
      final variant = rawVariant.isNotEmpty
          ? rawVariant
          : (skuCode.isNotEmpty ? skuCode : 'Standard');
      final rawMediaUrl = (item['primary_media_url'] ?? '').toString().trim();
      final imageUrl =
          rawMediaUrl.isNotEmpty
              ? _resolveApiMediaUrl(rawMediaUrl, baseUrl: mediaBaseUrl)
              : null;
      final quantity = (item['quantity'] as num?)?.toInt() ?? 1;
      final availableStock = (item['available_stock'] as num?)?.toInt() ?? 0;
      final unitPrice = (item['selling_price_paise'] as num?)?.toInt() ?? 0;
      final unitMrp = (item['mrp_paise'] as num?)?.toInt() ?? unitPrice;
      final ineligibleReason = (item['ineligible_reason'] ?? '').toString().trim();

      computedMrpTotal += unitMrp * quantity;
      if (ineligibleReason.isNotEmpty) {
        notices.add('$title ($variant): $ineligibleReason');
      }

      final redeemableGc = (item['redeemable_gc'] as num?)?.toInt() ?? 0;
      final redeemedGc = (item['redeemed_gc'] as num?)?.toInt() ?? 0;
      final gcAppliedPaise = (item['gc_applied_paise'] as num?)?.toInt() ?? 0;
      final gcReason = item['gc_reason']?.toString();
      final gcValuePaise = gcAppliedPaise > 0
          ? gcAppliedPaise
          : redeemableGc * cartPpg;
      final rawItemReward = item['purchase_reward'];
      String? itemRewardType;
      var itemRewardCoins = 0;
      if (rawItemReward is Map) {
        itemRewardType = rawItemReward['reward_type']?.toString();
        itemRewardCoins = (rawItemReward['estimated_coins'] as num?)?.toInt() ?? 0;
      }

      lines.add({
        'id': id,
        'listing_id': listingId,
        'title': title,
        'variant': variant,
        'image_url': imageUrl,
        'quantity': quantity,
        'max_quantity': availableStock > 0 ? availableStock : 0,
        'unit_price_paise': unitPrice,
        'unit_mrp_paise': unitMrp,
        'redeemable_gc': redeemableGc,
        'redeemed_gc': redeemedGc,
        'gc_value_paise': gcValuePaise,
        'gc_applied_paise': gcAppliedPaise,
        'gc_reason': gcReason,
        'reward_type': itemRewardType,
        'reward_coins': itemRewardCoins,
      });
    }

    final subtotalPaise = (data['subtotal_paise'] as num?)?.toInt() ?? 0;
    final payablePaise = (data['payable_paise'] as num?)?.toInt() ?? subtotalPaise;
    final mrpSavingsPaise =
        (data['mrp_savings_paise'] as num?)?.toInt() ??
        (computedMrpTotal > subtotalPaise ? computedMrpTotal - subtotalPaise : 0);
    final grossSavingsPaise =
        (data['gross_savings_paise'] as num?)?.toInt() ?? mrpSavingsPaise;

    final rawBill = data['bill'];
    final bill = rawBill is List
        ? rawBill
              .whereType<Map>()
              .map((r) => Map<String, dynamic>.from(r))
              .toList()
        : lines.isNotEmpty
        ? <CartJson>[
            {'label': 'Item total', 'paise': subtotalPaise},
          ]
        : <CartJson>[];

    final rawSavings = data['savings'];
    final savings = rawSavings is List
        ? rawSavings
              .whereType<Map>()
              .map((r) => Map<String, dynamic>.from(r))
              .toList()
        : mrpSavingsPaise > 0
        ? <CartJson>[
            {'label': 'Saving on MRP', 'paise': mrpSavingsPaise},
          ]
        : <CartJson>[];

    final rawCoupons = data['available_coupons'];
    final coupons = rawCoupons is List
        ? rawCoupons
              .whereType<Map>()
              .map((r) => Map<String, dynamic>.from(r))
              .toList()
        : <CartJson>[];

    final rawExtras = data['automatic_offers'];
    final extras = rawExtras is List
        ? rawExtras
              .whereType<Map>()
              .map((r) => Map<String, dynamic>.from(r))
              .toList()
        : <CartJson>[];

    final rawNotices = data['notices'];
    if (rawNotices is List) {
      for (final n in rawNotices) {
        final s = n?.toString().trim() ?? '';
        if (s.isNotEmpty && !notices.contains(s)) {
          notices.add(s);
        }
      }
    }

    final canEnterCoupon =
        (data['can_enter_coupon'] as bool?) ?? coupons.isNotEmpty;

    final rawEstRewards = data['estimated_rewards'];
    var estSilverReward = 0;
    var estGoldReward = 0;
    if (rawEstRewards is Map) {
      estSilverReward = (rawEstRewards['silver_coins'] as num?)?.toInt() ?? 0;
      estGoldReward = (rawEstRewards['gold_coins'] as num?)?.toInt() ?? 0;
    }

    final allEligible = data['all_eligible'] as bool? ?? true;
    final canCheckout =
        lines.isNotEmpty &&
        allEligible &&
        ((data['can_checkout'] as bool?) ?? true);

    return CartQuote.fromJson({
      'id': 'cart-v${data['currency_config_version'] ?? 1}-${lines.length}',
      'quote_hash': data['quote_hash'],
      'member_label': '',
      'available_gc': availableGc,
      'gc_in_cart': (data['gc_redeemed'] as num?)?.toInt() ?? 0,
      'base_points': 0,
      'bonus_points': 0,
      'payable_paise': payablePaise,
      'gross_savings_paise': grossSavingsPaise,
      'lines': lines,
      'coupons': coupons,
      'extras': extras,
      'bill': bill,
      'savings': savings,
      'payment_methods': data['payment_methods'] is List
          ? (data['payment_methods'] as List)
                .whereType<Map>()
                .map((m) => Map<String, dynamic>.from(m))
                .toList()
          : const <CartJson>[],
      'payment_method_id': data['payment_method_id']?.toString(),
      'notices': notices,
      'can_checkout': canCheckout,
      'can_enter_coupon': canEnterCoupon,
      'wallet_coin_eligible': walletCoinEligible,
      'coin_redemption_disabled_reason': coinDisabledReason,
      'paise_per_gold': cartPpg,
      'estimated_silver_reward': estSilverReward,
      'estimated_gold_reward': estGoldReward,
    });
  }

  @override
  Future<CartQuote> updateCart(String quoteId, CartAction action) async {
    switch (action.kind) {
      case 'add_listing':
        final listingId = action.id;
        if (listingId == null || listingId.isEmpty) {
          throw const CommerceError('Missing product listing identifier.');
        }
        final skuId = action.skuId ?? _skuByListing[listingId];
        if (skuId == null || skuId.isEmpty) {
          throw const CommerceError(
            'Unable to add this item right now. Please reopen the product.',
          );
        }
        await _call(
          'POST',
          _cartItems,
          body: {
            'listing_id': listingId,
            'sku_id': skuId,
            'quantity': action.quantity ?? 1,
          },
        );
        return cart();
      case 'set_quantity':
        final itemId = action.id;
        final qty = action.quantity ?? 0;
        if (itemId == null || itemId.isEmpty) {
          throw const CommerceError('Missing cart item identifier.');
        }
        if (qty <= 0) {
          await _call('DELETE', '$_cartItems/${Uri.encodeComponent(itemId)}');
        } else {
          await _call(
            'PATCH',
            '$_cartItems/${Uri.encodeComponent(itemId)}',
            body: {'quantity': qty},
          );
        }
        return cart();
      case 'set_gc':
        final itemId = action.id;
        if (itemId == null || itemId.isEmpty) {
          throw const CommerceError('Missing cart item identifier.');
        }
        await _call(
          'PATCH',
          '$_cartItems/${Uri.encodeComponent(itemId)}',
          body: {'use_gold_coins': action.selected ?? false},
        );
        return cart();
      case 'set_coupon':
        if (action.selected == true) {
          final codeOrId = action.id?.trim();
          if (codeOrId == null || codeOrId.isEmpty) {
            throw const CommerceError('Missing coupon identifier.');
          }
          await _call('POST', '$_cart/coupon', body: {'code': codeOrId});
        } else {
          await _call('DELETE', '$_cart/coupon');
        }
        return cart();
      case 'apply_coupon_code':
        final code = action.id?.trim();
        if (code == null || code.isEmpty) {
          throw const CommerceError('Enter a valid coupon code.');
        }
        await _call('POST', '$_cart/coupon', body: {'code': code});
        return cart();
      case 'set_extra':
        return cart();
      case 'set_payment':
        final methodId = action.id?.trim();
        if (methodId == null || methodId.isEmpty) {
          return cart();
        }
        try {
          await _call(
            'POST',
            '$_cart/payment-method',
            body: {'payment_method_id': methodId},
          );
        } on CommerceError catch (e) {
          if (e.statusCode != 404 && e.statusCode != 405) rethrow;
        }
        return cart();
      default:
        return cart();
    }
  }

  @override
  Future<CheckoutSession> startCheckout(
    CartQuote quote, {
    DeliveryAddress? deliveryAddress,
    String? idempotencyKey,
  }) async {
    final key = (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
        ? idempotencyKey.trim()
        : 'chk-${DateTime.now().microsecondsSinceEpoch}-${quote.id}';
    final body = <String, dynamic>{
      'idempotency_key': key,
      if (deliveryAddress?.id != null && deliveryAddress!.id!.trim().isNotEmpty)
        'delivery_address_id': deliveryAddress.id!.trim(),
      'accepted_payable_paise': quote.payablePaise,
      if (quote.quoteHash != null && quote.quoteHash!.trim().isNotEmpty)
        'accepted_quote_hash': quote.quoteHash!.trim(),
    };
    final data = await _call('POST', '$_base/checkout', body: body);
    return CheckoutSession.fromJson(data);
  }

  @override
  Future<CheckoutSession?> activeCheckout() async {
    final response = await request('GET', '$_base/checkouts/active');
    if (response.status == 401 || response.status == 403) {
      return null;
    }
    if (response.status < 200 || response.status >= 300) {
      return null;
    }
    if (response.body['active'] != true || response.body['checkout'] is! Map) {
      return null;
    }
    return CheckoutSession.fromJson(
      Map<String, dynamic>.from(response.body['checkout'] as Map),
    );
  }

  @override
  Future<CheckoutSession> checkoutStatus(String sessionId) async =>
      CheckoutSession.fromJson(
        await _call('GET', '$_base/checkouts/${Uri.encodeComponent(sessionId)}'),
      );

  @override
  Future<CheckoutSession> cancelCheckout(
    String sessionId, {
    String? reason,
  }) async => CheckoutSession.fromJson(
    await _call(
      'POST',
      '$_base/checkouts/${Uri.encodeComponent(sessionId)}/cancel',
      body: {
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      },
    ),
  );

  @override
  Future<PaymentInitiationResult> initiatePayment(
    String sessionId, {
    String? idempotencyKey,
  }) async {
    final data = await _call(
      'POST',
      '$_base/checkouts/${Uri.encodeComponent(sessionId)}/initiate-payment',
      body: {
        if (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
          'idempotency_key': idempotencyKey.trim(),
      },
    );
    final rawCheckout = data['checkout'] is Map
        ? Map<String, dynamic>.from(data['checkout'] as Map)
        : data;
    final rawOrder = data['order'] is Map
        ? Map<String, dynamic>.from(data['order'] as Map)
        : null;
    final rawPayOrder = data['payment_order'] is Map
        ? Map<String, dynamic>.from(data['payment_order'] as Map)
        : null;
    return PaymentInitiationResult(
      paymentRequired: data['payment_required'] as bool? ?? (rawPayOrder != null),
      duplicate: data['duplicate'] as bool? ?? false,
      checkout: CheckoutSession.fromJson(rawCheckout),
      paymentOrder: rawPayOrder,
      order: rawOrder != null ? _orderDetailsFromBackend(rawOrder) : null,
    );
  }

  @override
  Future<CheckoutSession> markPaymentProcessing(
    String sessionId, {
    String? paymentId,
  }) async => CheckoutSession.fromJson(
    await _call(
      'POST',
      '$_base/checkouts/${Uri.encodeComponent(sessionId)}/payment-processing',
      body: {
        if (paymentId != null && paymentId.trim().isNotEmpty)
          'razorpay_payment_id': paymentId.trim(),
      },
    ),
  );

  @override
  Future<PaymentVerificationResult> verifyPayment(
    String sessionId, {
    required String orderId,
    required String paymentId,
    required String signature,
  }) async {
    final data = await _call(
      'POST',
      '$_base/checkouts/${Uri.encodeComponent(sessionId)}/verify-payment',
      body: {
        'razorpay_order_id': orderId,
        'razorpay_payment_id': paymentId,
        'payment_ref': paymentId,
        'razorpay_signature': signature,
      },
    );
    final paymentPending = data['payment_pending'] as bool? ?? false;
    final rawChk = data['checkout'] is Map
        ? Map<String, dynamic>.from(data['checkout'] as Map)
        : null;
    final rawOrd = data['order'] is Map
        ? Map<String, dynamic>.from(data['order'] as Map)
        : (!paymentPending && data['order_number'] != null ? data : null);
    return PaymentVerificationResult(
      verified: data['verified'] as bool? ?? (!paymentPending && rawOrd != null),
      paymentPending: paymentPending,
      checkout: rawChk != null ? CheckoutSession.fromJson(rawChk) : null,
      order: rawOrd != null ? _orderDetailsFromBackend(rawOrd) : null,
    );
  }

  @override
  Future<PaymentRecoveryResult> reportPaymentFailed(
    String sessionId, {
    String? reason,
    String? errorCode,
    String? paymentId,
    bool cancelled = false,
  }) async {
    final data = await _call(
      'POST',
      '$_base/checkouts/${Uri.encodeComponent(sessionId)}/payment-failed',
      body: {
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
        if (errorCode != null && errorCode.trim().isNotEmpty)
          'error_code': errorCode.trim(),
        if (paymentId != null && paymentId.trim().isNotEmpty)
          'razorpay_payment_id': paymentId.trim(),
        'cancelled': cancelled,
      },
    );
    final rawChk = data['checkout'] is Map
        ? Map<String, dynamic>.from(data['checkout'] as Map)
        : data;
    final rawOrd = data['order'] is Map
        ? Map<String, dynamic>.from(data['order'] as Map)
        : null;
    return PaymentRecoveryResult(
      recovered: data['recovered'] as bool? ?? (data['already_completed'] as bool? ?? false),
      paymentPending: data['payment_pending'] as bool? ?? false,
      checkout: CheckoutSession.fromJson(rawChk),
      order: rawOrd != null ? _orderDetailsFromBackend(rawOrd) : null,
    );
  }

  @override
  Future<PaymentRecoveryResult> recoverPayment(String sessionId) async {
    final data = await _call(
      'POST',
      '$_base/checkouts/${Uri.encodeComponent(sessionId)}/recover-payment',
    );
    final rawChk = data['checkout'] is Map
        ? Map<String, dynamic>.from(data['checkout'] as Map)
        : data;
    final rawOrd = data['order'] is Map
        ? Map<String, dynamic>.from(data['order'] as Map)
        : null;
    return PaymentRecoveryResult(
      recovered: data['recovered'] as bool? ?? false,
      paymentPending: data['payment_pending'] as bool? ?? false,
      checkout: CheckoutSession.fromJson(rawChk),
      order: rawOrd != null ? _orderDetailsFromBackend(rawOrd) : null,
    );
  }

  String _statusLabelForOrder(String status) => switch (status.toUpperCase()) {
    'PAID' => 'Order confirmed',
    'PACKED' => 'Packed',
    'SHIPPED' => 'Shipped',
    'DELIVERED' => 'Delivered',
    'CANCELLED' => 'Cancelled',
    _ => status,
  };

  CartJson _normalizeOrderSummaryMap(CartJson row) {
    if (row.containsKey('number') && row.containsKey('paid_paise')) {
      return row;
    }
    final rawItems = (row['items'] as List?) ?? const [];
    final normItems = <CartJson>[];
    for (final itRaw in rawItems) {
      if (itRaw is! Map) continue;
      final it = Map<String, dynamic>.from(itRaw);
      final snap = it['item_snapshot_json'] is Map
          ? Map<String, dynamic>.from(it['item_snapshot_json'] as Map)
          : const <String, dynamic>{};
      final rawImg = (it['image_url'] ?? snap['primary_media_url'] ?? '').toString().trim();
      normItems.add({
        'id': (it['id'] ?? '').toString(),
        'title': (it['title'] ?? snap['product_name'] ?? 'Product').toString(),
        'variant': (it['variant'] ?? snap['variant_name'] ?? snap['sku_code'] ?? 'Standard')
            .toString(),
        'quantity': (it['quantity'] as num?)?.toInt() ?? 1,
        'unit_price_paise': (it['unit_price_paise'] as num?)?.toInt() ?? 0,
        'image_url': rawImg.isNotEmpty
            ? _resolveApiMediaUrl(rawImg, baseUrl: mediaBaseUrl)
            : null,
        'can_request_return':
            it['can_request_return'] as bool? ??
            (row['status']?.toString().toUpperCase() == 'DELIVERED'),
      });
    }
    final status = (row['status'] ?? 'PAID').toString();
    final snap = row['checkout_snapshot_json'] is Map
        ? Map<String, dynamic>.from(row['checkout_snapshot_json'] as Map)
        : const <String, dynamic>{};
    final grossSavings =
        (row['gross_savings_paise'] as num?)?.toInt() ??
        (snap['gross_savings_paise'] as num?)?.toInt() ??
        ((row['mrp_savings_paise'] as num?)?.toInt() ?? 0) +
            ((row['coin_discount_paise'] as num?)?.toInt() ?? 0) +
            ((row['coupon_discount_paise'] as num?)?.toInt() ?? 0);

    return {
      'id': (row['id'] ?? '').toString(),
      'number': (row['number'] ?? row['order_number'] ?? '').toString(),
      'status': status,
      'status_label': (row['status_label'] ?? _statusLabelForOrder(status)).toString(),
      'items': normItems,
      'paid_paise': (row['paid_paise'] ?? row['payable_paise'] as num?)?.toInt() ?? 0,
      'gross_savings_paise': grossSavings,
      'placed_at': (row['placed_at'] ?? row['created_at'] ?? DateTime.now().toIso8601String())
          .toString(),
      'return_requests': (row['return_requests'] as List?) ?? const [],
    };
  }

  OrderDetails _orderDetailsFromBackend(CartJson row) {
    if (row.containsKey('timeline') && row.containsKey('number')) {
      return OrderDetails.fromJson(row);
    }
    final summary = OrderSummary.fromJson(_normalizeOrderSummaryMap(row));
    final rawHist = (row['status_history'] as List?) ?? const [];
    final timeline = <OrderStep>[];
    for (var i = 0; i < rawHist.length; i++) {
      final h = rawHist[i];
      if (h is! Map) continue;
      final hm = Map<String, dynamic>.from(h);
      final toSt = (hm['to_status'] ?? '').toString();
      final isLast = i == rawHist.length - 1;
      timeline.add(
        OrderStep(
          toSt,
          _statusLabelForOrder(toSt),
          isLast ? TrackingStepState.current : TrackingStepState.completed,
          at: DateTime.tryParse((hm['created_at'] ?? '').toString()),
          subtitle: hm['reason']?.toString(),
        ),
      );
    }
    final rawShips = (row['shipments'] as List?) ?? const [];
    final shipments = <Shipment>[];
    for (var i = 0; i < rawShips.length; i++) {
      final s = rawShips[i];
      if (s is! Map) continue;
      final sm = Map<String, dynamic>.from(s);
      if (sm.containsKey('label') && sm.containsKey('timeline')) {
        shipments.add(Shipment.fromJson(sm));
      } else {
        final st = (sm['status'] ?? summary.status).toString();
        shipments.add(
          Shipment(
            id: (sm['id'] ?? 'ship-$i').toString(),
            label: 'Package ${i + 1}',
            itemSummary: '${summary.quantity} ${summary.quantity == 1 ? 'item' : 'items'}',
            carrier: sm['courier_name']?.toString(),
            trackingNumber: sm['awb_number']?.toString(),
            timeline: [
              OrderStep(
                st,
                _statusLabelForOrder(st),
                TrackingStepState.current,
                at: DateTime.tryParse((sm['updated_at'] ?? '').toString()),
              ),
            ],
          ),
        );
      }
    }
    final addr = row['delivery_address_snapshot'] is Map
        ? Map<String, dynamic>.from(row['delivery_address_snapshot'] as Map)
        : row['delivery_address_snapshot_json'] is Map
        ? Map<String, dynamic>.from(row['delivery_address_snapshot_json'] as Map)
        : null;
    final payProvider = (row['payment_provider'] ?? '').toString();
    final payLabel = payProvider == 'ZERO_PAYABLE'
        ? 'Gold Coins & Offers'
        : ((row['payable_paise'] as num?)?.toInt() == 0
              ? 'Gold Coins & Offers'
              : 'Razorpay');

    return OrderDetails(
      summary,
      timeline,
      shipments,
      DateTime.tryParse((row['updated_at'] ?? row['created_at'] ?? '').toString()) ??
          DateTime.now(),
      deliveryAddress: addr?['formatted_display']?.toString(),
      paymentLabel: payLabel,
    );
  }

  @override
  Future<OrderPage> orders(OrderFilter filter, {String? cursor}) async {
    final offset = int.tryParse(cursor ?? '') ?? 0;
    final query = Uri(
      queryParameters: {
        'limit': '20',
        'offset': '$offset',
      },
    ).query;
    final body = await _call('GET', '$_base/orders?$query');
    if (body['orders'] is List) {
      return OrderPage.fromJson(body);
    }
    final rawItems = (body['items'] as List?) ?? const [];
    final all = rawItems
        .whereType<Map>()
        .map((r) => OrderSummary.fromJson(_normalizeOrderSummaryMap(Map<String, dynamic>.from(r))))
        .where(
          (o) => switch (filter) {
            OrderFilter.all => true,
            OrderFilter.inProgress => o.active,
            OrderFilter.delivered => o.isDelivered,
          },
        )
        .toList(growable: false);
    final total = (body['total'] as num?)?.toInt() ?? all.length;
    final nextOffset = offset + rawItems.length;
    return OrderPage(all, nextOffset < total ? '$nextOffset' : null);
  }

  @override
  Future<OrderDetails> order(String id) async =>
      _orderDetailsFromBackend(await _call('GET', _order(id)));

  @override
  Future<List<ReturnOption>> returnOptions(String orderId) async => readList(
    await _call('GET', '${_order(orderId)}/return-options'),
    'items',
    ReturnOption.fromJson,
  );

  @override
  Future<ReturnReceipt> submitReturn(
    String orderId,
    ReturnDraft draft,
    String requestKey,
  ) async => ReturnReceipt.fromJson(
    await _call(
      'POST',
      '${_order(orderId)}/returns',
      body: draft.toJson(),
      key: requestKey,
    ),
  );
}
