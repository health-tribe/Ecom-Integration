import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:health_tribe_app/core/config/env.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';

import '../models/cart_quote.dart';
import '../models/commerce_models.dart';
import '../models/delivery_address.dart';
import 'commerce_repository.dart';
import 'demo_quote.dart';

final RegExp _bulletPrefixRe = RegExp(r'^[\s•\-–—*·]+');

String _stripBulletPrefix(String raw) => raw.replaceFirst(_bulletPrefixRe, '').trim();

String _resolveCatalogMediaUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty ||
      trimmed.startsWith('http://') ||
      trimmed.startsWith('https://') ||
      trimmed.startsWith('asset:') ||
      trimmed.startsWith('assets/')) {
    return trimmed;
  }
  final base = Env.apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
  final path = trimmed.startsWith('/') ? trimmed : '/$trimmed';
  return '$base$path';
}

const bottleThumb = 'asset:assets/images/commerce/bottle_thumb.jpg';
const demoChallenge = ChallengeLink(
  'klik-3-day',
  '3-Day Meal Tracking Challenge',
  'Log meals on three days to work toward the trial pack offer. The published challenge sets the qualification and claim rules.',
);

class DemoCommerceRepository implements CommerceRepository {
  DemoCommerceRepository({
    bool seedFullCart = false,
    bool extrasEnabled = true,
    this.qaCatalogFixtures,
    QaCatalogMode? qaCatalogMode,
    CommerceRequest? liveRequest,
  }) : qaCatalogMode = qaCatalogMode ?? QaCatalogConfig.resolve(),
       _liveRequest = liveRequest,
       _book = DemoQuoteBook(
         seed750: seedFullCart,
         extrasEnabled: extrasEnabled,
       );
  final DemoQuoteBook _book;
  final List<Product>? qaCatalogFixtures;
  final QaCatalogMode qaCatalogMode;
  final CommerceRequest? _liveRequest;
  final _sessions = <String, CheckoutSession>{};
  final _checkoutQuotes = <String, CartQuote>{};
  final _checkoutAddresses = <String, String>{};
  final _orders = <String, OrderDetails>{};
  final _requests = <String, ReturnReceipt>{};
  final _returnsByOrder = <String, List<ReturnReceipt>>{};
  final _requestedQuantity = <String, int>{};
  final _liveSkuByListing = <String, String>{};
  int _lastOrderNumber = 10247;
  final _priorOrderTime = DateTime.now().subtract(const Duration(days: 5));

  static final sipper = Product(
    id: 'everyday-sipper',
    brand: 'Sipwise',
    title: 'Everyday sipper',
    images: const [
      'asset:assets/images/commerce/bottle_hero.jpg',
      'asset:assets/images/commerce/bottle_cap.jpg',
    ],
    listings: DemoQuoteBook.units
        .map(
          (item) =>
              Listing(item.id, item.variant, item.price, item.mrp, 5, item.gc),
        )
        .toList(),
    sections: const {
      'Highlights':
          'A forest-green everyday bottle with a carry loop and wide opening.',
      'Description':
          'Choose a 500 ml or 750 ml sipper for work, workouts and travel.',
      'Key details': 'Forest green · 500 or 750 ml · Carry loop',
      'Other info':
          'See the seller’s product packaging for cleaning and care instructions.',
    },
    challenges: const [
      ChallengeLink(
        'hydration',
        'Hydration streak',
        'Build a daily habit of logging your water.',
      ),
      ChallengeLink(
        'steps',
        '10K Steps',
        'Track your daily steps and work toward your goal.',
      ),
      demoChallenge,
    ],
    rating: 3.5,
    ratingCount: 2300,
    memberBadge: 'Fit+',
  );

  OrderDetails get _previous {
    final placed = _priorOrderTime;
    return OrderDetails(
      OrderSummary(
        id: 'previous-sipper',
        number: 'HT10186',
        status: 'DELIVERED',
        label: 'Delivered',
        paid: 79900,
        savings: 20000,
        placedAt: placed,
        items: const [
          OrderLine(
            id: 'previous-line',
            title: 'Everyday sipper',
            variant: '750 ml · Forest green',
            quantity: 1,
            unitPrice: 79900,
            image: bottleThumb,
            returnable: true,
          ),
        ],
      ),
      _timeline(placed, current: 4),
      [
        Shipment(
          id: 'previous-shipment',
          label: 'Package 1',
          itemSummary: '1 item',
          carrier: 'Demo delivery partner',
          trackingNumber: 'HT-PREVIEW-10186',
          timeline: _timeline(placed, current: 4),
        ),
      ],
      placed.add(const Duration(days: 3)),
      paymentLabel: 'UPI',
    );
  }

  void registerOfferItem({
    required String id,
    required String title,
    required String variant,
    required String imageUrl,
    required int pricePaise,
    required int mrpPaise,
    int gc = 50,
    int maxQty = 5,
  }) {
    _book.registerDynamicItem(
      id: id,
      title: title,
      variant: variant,
      imageUrl: imageUrl,
      pricePaise: pricePaise,
      mrpPaise: mrpPaise,
      gc: gc,
      maxQty: maxQty,
    );
  }

  QaCatalogMode get effectiveQaMode {
    if (Env.isProd) return QaCatalogMode.liveLocalBackend;
    return qaCatalogMode;
  }

  @override
  Future<List<Product>> catalog({
    String? query,
    String? brandId,
    String? categoryId,
  }) async {
    if (Env.isProd && qaCatalogMode == QaCatalogMode.offlineFixtures) {
      throw const CommerceError(
        'Offline QA fixtures are forbidden in production builds.',
        code: 'QA_FIXTURES_FORBIDDEN',
      );
    }

    if (effectiveQaMode == QaCatalogMode.offlineFixtures) {
      final pool = qaCatalogFixtures ?? [sipper];
      return pool.where((p) {
        if (categoryId != null && categoryId.trim().isNotEmpty) {
          final target = categoryId.trim().toLowerCase();
          final matchCat =
              (p.categoryCode ?? '').trim().toLowerCase() == target ||
              (p.categoryName ?? '').trim().toLowerCase() == target;
          if (!matchCat) return false;
        }
        if (brandId != null && brandId.trim().isNotEmpty) {
          final target = brandId.trim().toLowerCase();
          final matchBrand =
              (p.brandId ?? '').trim().toLowerCase() == target ||
              p.brand.trim().toLowerCase() == target;
          if (!matchBrand) return false;
        }
        if (query != null && query.trim().isNotEmpty) {
          final q = query.trim().toLowerCase();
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
      }).toList(growable: false);
    }

    final qp = <String, String>{
      if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
      if (brandId != null && brandId.trim().isNotEmpty)
        'brand_id': brandId.trim(),
      if (categoryId != null && categoryId.trim().isNotEmpty)
        'category_id': categoryId.trim(),
    };
    final path = qp.isEmpty
        ? '/api/commerce/products'
        : '/api/commerce/products?${Uri(queryParameters: qp).query}';
    try {
      final dynamic data;
      if (_liveRequest != null) {
        final res = await _liveRequest('GET', path);
        if (res.status < 200 || res.status >= 300) {
          throw CommerceError(
            'Live QA catalogue request failed (HTTP ${res.status}).',
            statusCode: res.status,
            code: 'LIVE_QA_BACKEND_ERROR',
          );
        }
        data = res.body;
      } else {
        final response = await DioClient.instance.dio.get<dynamic>(
          '/api/commerce/products',
          queryParameters: qp.isEmpty ? null : qp,
        );
        data = response.data;
      }
      if (data is! Map || data['items'] is! List) {
        throw const CommerceError(
          'Invalid catalogue payload received from local QA backend.',
          code: 'LIVE_QA_BACKEND_INVALID_PAYLOAD',
        );
      }
      final live = <Product>[];
      for (final raw in data['items'] as List) {
        if (raw is! Map) continue;
        final m = Map<String, dynamic>.from(raw);
        final id = (m['id'] ?? '').toString();
        if (id.isEmpty) continue;
        live.add(
          Product.fromBackendCatalogJson(
            m,
            resolveMediaUrl: _resolveCatalogMediaUrl,
          ),
        );
      }
      return live;
    } on CommerceError {
      rethrow;
    } catch (e) {
      debugPrint('[DemoCommerceRepository] Live QA backend failure: $e');
      throw const CommerceError(
        'Live local QA backend unreachable. Check the server connection and retry.',
        code: 'LIVE_QA_BACKEND_UNAVAILABLE',
      );
    }

  }

  @override
  Future<Product> product(String id) async {
    if (effectiveQaMode == QaCatalogMode.offlineFixtures) {
      for (final fixture in qaCatalogFixtures ?? const <Product>[]) {
        if (fixture.id == id) return fixture;
      }
      if (id == sipper.id) return sipper;
      throw const CommerceError('This product is unavailable.');
    }
    if (id == sipper.id) return sipper;
    try {
      final path = '/api/commerce/products/${Uri.encodeComponent(id)}';
      final dynamic raw;
      if (_liveRequest != null) {
        final res = await _liveRequest('GET', path);
        if (res.status < 200 || res.status >= 300) {
          throw CommerceError(
            'Unable to load product details (HTTP ${res.status}).',
            statusCode: res.status,
            code: 'LIVE_QA_BACKEND_ERROR',
          );
        }
        raw = res.body;
      } else {
        final response = await DioClient.instance.dio.get<dynamic>(path);
        raw = response.data;
      }
      if (raw is! Map || raw['product'] is! Map) {
        throw const CommerceError('This product is unavailable.');
      }
      final prod = Map<String, dynamic>.from(raw['product'] as Map);
      final rawMedia = (raw['media'] as List?) ?? const [];
      final mediaSorted = rawMedia
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList()
        ..sort((a, b) => ((a['display_order'] as num?)?.toInt() ?? 0)
            .compareTo((b['display_order'] as num?)?.toInt() ?? 0));
      final images = mediaSorted
          .map((m) => _resolveCatalogMediaUrl((m['url'] ?? '').toString()))
          .where((u) => u.isNotEmpty)
          .toList();

      final isCoinRedeemable = prod['is_coin_redeemable'] == true;
      final maxCoinBps = (prod['max_coin_discount_bps'] as num?)?.toInt() ?? 0;
      final lowStockThreshold = (prod['low_stock_threshold'] as num?)?.toInt() ?? 5;
      final productName = (prod['name'] ?? 'Product').toString();
      final primaryImg = images.isNotEmpty ? images.first : '';

      final listings = <Listing>[];
      final rawSkus = (raw['skus'] as List?) ?? const [];
      for (final sRaw in rawSkus) {
        if (sRaw is! Map) continue;
        final s = Map<String, dynamic>.from(sRaw);
        final listingId = (s['listing_id'] ?? s['sku_id'] ?? '').toString();
        final skuId = (s['sku_id'] ?? '').toString();
        if (listingId.isEmpty) continue;
        final variantLabel = (s['variant_name'] ?? '').toString().trim();
        final pricePaise = (s['selling_price_paise'] as num?)?.toInt() ?? 0;
        final mrpPaise = (s['mrp_paise'] as num?)?.toInt() ?? pricePaise;
        final availStock = (s['available_stock'] as num?)?.toInt() ?? 0;
        final stockStatus = s['stock_display_status']?.toString();
        final goldCoins = (isCoinRedeemable && maxCoinBps > 0 && pricePaise > 0)
            ? ((pricePaise * maxCoinBps) ~/ 1000000)
            : 0;

        final skuDetails = <String, String>{};
        final rawSkuAttrs = (s['configured_sku_attributes'] as List?) ?? const [];
        for (final aRaw in rawSkuAttrs) {
          if (aRaw is! Map) continue;
          final a = Map<String, dynamic>.from(aRaw);
          if (a['is_variant_axis'] == true) continue;
          final label = (a['label'] ?? '').toString().trim();
          final val = a['value'];
          if (label.isEmpty || val == null || val.toString().trim().isEmpty) continue;
          final unit = (a['unit'] ?? '').toString().trim();
          final formatted = val is List
              ? val.map((e) => _stripBulletPrefix(e.toString())).where((x) => x.isNotEmpty).join(', ')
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
            goldCoins,
            skuId: skuId.isNotEmpty ? skuId : null,
            stockDisplayStatus: stockStatus,
            skuDetails: skuDetails,
          ),
        );
        if (skuId.isNotEmpty) {
          _liveSkuByListing[listingId] = skuId;
        }
        if (availStock > 0) {
          _book.registerDynamicItem(
            id: listingId,
            title: productName,
            variant: variantLabel.isNotEmpty ? variantLabel : 'Standard',
            imageUrl: primaryImg,
            pricePaise: pricePaise,
            mrpPaise: mrpPaise,
            gc: goldCoins,
            maxQty: math.min(availStock, 20),
          );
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
                .map((e) => _stripBulletPrefix(e.toString()))
                .where((s) => s.isNotEmpty)
                .toList();
            if (cleaned.isEmpty) continue;
            if (isCustom && (cleaned.length == 1 || unit.isNotEmpty)) {
              lines.add('$label: ${cleaned.join(', ')}${unit.isNotEmpty ? ' $unit' : ''}');
            } else {
              if (isCustom && !{'key highlights', 'highlights'}.contains(label.toLowerCase())) {
                lines.add('$label:');
              }
              for (final entry in cleaned) {
                lines.add('• $entry');
              }
            }
          } else {
            final strVal = val is bool ? (val ? 'Yes' : 'No') : val.toString().trim();
            if (strVal.isEmpty) continue;
            final fullVal = '$strVal${unit.isNotEmpty ? ' $unit' : ''}';
            if (dataType == 'TEXTAREA' || fullVal.contains('\n') || fullVal.length > 60) {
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

      return Product(
        id: (prod['id'] ?? id).toString(),
        brand: (prod['brand_name'] ?? 'HealthTribe').toString(),
        title: productName,
        images: images,
        listings: listings,
        sections: sections,
        lowStockThreshold: lowStockThreshold,
        productCode: prod['product_code']?.toString(),
        subtitle: prod['subtitle']?.toString(),
        brandId: prod['brand_id']?.toString(),
        categoryCode: prod['category_code']?.toString(),
        categoryName: prod['category_name']?.toString(),
        subcategory: prod['subcategory']?.toString(),
        tags: List<String>.from(prod['tags'] as List? ?? const []),
      );
    } catch (e) {
      debugPrint('[DemoCommerceRepository] Failed to load product $id: $e');
      throw const CommerceError('This product is unavailable.');
    }
  }

  @override
  Future<CartQuote> cart() => _book.load();

  @override
  Future<CartQuote> updateCart(String quoteId, CartAction action) async {
    if (await activeCheckout() != null) {
      throw const CommerceError(
        'Finish checking the active payment to edit the cart.',
      );
    }
    final quote = await _book.update(quoteId, action);
    // Sync live catalog SKU quantities to backend /api/commerce/cart/items when available
    if ((action.kind == 'add_listing' || action.kind == 'set_quantity') &&
        action.id != null &&
        _liveSkuByListing.containsKey(action.id) &&
        (action.quantity ?? 0) > 0) {
      final listingId = action.id!;
      final skuId = _liveSkuByListing[listingId]!;
      try {
        await DioClient.instance.dio.post<dynamic>(
          '/api/commerce/cart/items',
          data: {
            'listing_id': listingId,
            'sku_id': skuId,
            'quantity': action.quantity,
          },
        );
      } catch (e) {
        debugPrint('[DemoCommerceRepository] Backend cart sync skipped: $e');
      }
    }
    return quote;
  }

  @override
  Future<CheckoutSession> startCheckout(
    CartQuote quote, {
    DeliveryAddress? deliveryAddress,
    String? idempotencyKey,
  }) async {
    final sessionId = 'payment-${quote.id}';
    final existing = _sessions[sessionId];
    if (existing != null) return existing;
    final active = await activeCheckout();
    if (active != null) return active;
    await _book.checkout(quote);
    final session = CheckoutSession(sessionId, CheckoutStatus.requiresPayment);
    _checkoutQuotes[sessionId] = quote;
    if (deliveryAddress != null && deliveryAddress.formattedDisplay.isNotEmpty) {
      _checkoutAddresses[sessionId] = deliveryAddress.formattedDisplay;
    }
    return _sessions[sessionId] = session;
  }

  @override
  Future<CheckoutSession?> activeCheckout() async {
    for (final session in _sessions.values) {
      if (session.isOpen) return session;
    }
    return null;
  }

  @override
  Future<CheckoutSession> checkoutStatus(String sessionId) async =>
      _sessions[sessionId] ??
      (throw const CommerceError('Payment session unavailable.'));

  @override
  Future<CheckoutSession> cancelCheckout(
    String sessionId, {
    String? reason,
  }) async {
    final existing = _sessions[sessionId];
    if (existing == null) {
      throw const CommerceError('Payment session unavailable.');
    }
    _book.releasePayment();
    return _sessions[sessionId] = CheckoutSession(
      sessionId,
      CheckoutStatus.cancelled,
    );
  }

  @override
  Future<PaymentInitiationResult> initiatePayment(
    String sessionId, {
    String? idempotencyKey,
  }) async {
    final session = await checkoutStatus(sessionId);
    if (session.payablePaise == 0) {
      finishDemoPayment(sessionId, CheckoutStatus.confirmed);
      final updated = await checkoutStatus(sessionId);
      final details = updated.orderId != null ? await order(updated.orderId!) : null;
      return PaymentInitiationResult(
        paymentRequired: false,
        checkout: updated,
        order: details,
      );
    }
    return PaymentInitiationResult(
      paymentRequired: true,
      checkout: session,
      paymentOrder: session.paymentPayload ??
          {
            'provider': 'razorpay',
            'order_id': 'order_demo_$sessionId',
            'amount': session.payablePaise,
            'currency': 'INR',
            'key_id': 'rzp_test_demo',
          },
    );
  }

  @override
  Future<CheckoutSession> markPaymentProcessing(
    String sessionId, {
    String? paymentId,
  }) async => checkoutStatus(sessionId);

  @override
  Future<PaymentVerificationResult> verifyPayment(
    String sessionId, {
    required String orderId,
    required String paymentId,
    required String signature,
  }) async {
    finishDemoPayment(sessionId, CheckoutStatus.confirmed);
    final updated = await checkoutStatus(sessionId);
    final details = updated.orderId != null ? await order(updated.orderId!) : null;
    return PaymentVerificationResult(
      verified: true,
      paymentPending: false,
      checkout: updated,
      order: details,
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
    finishDemoPayment(
      sessionId,
      cancelled ? CheckoutStatus.cancelled : CheckoutStatus.failed,
    );
    return PaymentRecoveryResult(
      recovered: false,
      paymentPending: false,
      checkout: await checkoutStatus(sessionId),
    );
  }

  @override
  Future<PaymentRecoveryResult> recoverPayment(String sessionId) async {
    final updated = await checkoutStatus(sessionId);
    final details = updated.orderId != null ? await order(updated.orderId!) : null;
    return PaymentRecoveryResult(
      recovered: updated.status == CheckoutStatus.confirmed,
      paymentPending: updated.status == CheckoutStatus.requiresPayment,
      checkout: updated,
      order: details,
    );
  }

  /// Called only by the demo payment sheet. Production awaits server confirmation.
  void finishDemoPayment(String sessionId, CheckoutStatus result) {
    final session = _sessions[sessionId];
    final quote = _checkoutQuotes[sessionId];
    if (session == null || !session.isOpen || quote == null) return;
    if (result != CheckoutStatus.confirmed) {
      _sessions[sessionId] = CheckoutSession(sessionId, result);
      if (!resultIsOpen(result)) _book.releasePayment();
      return;
    }

    final number = 'HT${++_lastOrderNumber}';
    final id = 'demo-order-$number';
    final now = DateTime.now();
    final order = OrderSummary(
      id: id,
      number: number,
      status: 'PLACED',
      label: 'Order placed',
      paid: quote.payablePaise,
      savings: quote.grossSavingsPaise,
      placedAt: now,
      items: quote.lines
          .map(
            (line) => OrderLine(
              id: '$id-${line.id}',
              title: line.title,
              variant: line.variant,
              quantity: line.quantity,
              unitPrice: line.pricePaise,
              image: line.imageUrl,
            ),
          )
          .toList(),
    );
    _orders[id] = OrderDetails(
      order,
      _timeline(now, current: 0),
      const [],
      now,
      deliveryAddress: _checkoutAddresses[sessionId],
      paymentLabel: quote.paymentLabel,
    );
    _book.confirmPayment(quote);
    _sessions[sessionId] = CheckoutSession(sessionId, result, orderId: id);
  }

  bool resultIsOpen(CheckoutStatus status) =>
      status == CheckoutStatus.pending ||
      status == CheckoutStatus.requiresPayment;

  @override
  Future<OrderPage> orders(OrderFilter filter, {String? cursor}) async {
    final all = [
      ..._orders.values.toList().reversed,
      _previous,
    ].map((detail) => _withReturns(detail.order));
    return OrderPage(
      all
          .where(
            (order) => switch (filter) {
              OrderFilter.all => true,
              OrderFilter.inProgress => order.active,
              OrderFilter.delivered => order.isDelivered,
            },
          )
          .toList(),
      null,
    );
  }

  @override
  Future<OrderDetails> order(String id) async {
    final detail = id == 'previous-sipper' ? _previous : _orders[id];
    if (detail == null) throw const CommerceError('Order unavailable.');
    return OrderDetails(
      _withReturns(detail.order),
      detail.timeline,
      detail.shipments,
      detail.updatedAt,
      deliveryAddress: detail.deliveryAddress,
      paymentLabel: detail.paymentLabel,
    );
  }

  OrderSummary _withReturns(OrderSummary original) => OrderSummary(
    id: original.id,
    number: original.number,
    status: original.status,
    label: original.label,
    paid: original.paid,
    savings: original.savings,
    placedAt: original.placedAt,
    returns: _returnsByOrder[original.id]?.toList(growable: false) ?? const [],
    items: original.items
        .map(
          (line) => OrderLine(
            id: line.id,
            title: line.title,
            variant: line.variant,
            quantity: line.quantity,
            unitPrice: line.unitPrice,
            image: line.image,
            returnable:
                line.returnable &&
                (_requestedQuantity[line.id] ?? 0) < line.quantity,
          ),
        )
        .toList(),
  );

  @override
  Future<List<ReturnOption>> returnOptions(String orderId) async {
    final details = await order(orderId);
    return details.order.items
        .map(
          (line) => ReturnOption(
            lineId: line.id,
            maxQuantity: line.returnable
                ? line.quantity - (_requestedQuantity[line.id] ?? 0)
                : 0,
            kinds: const [ReturnKind.refund, ReturnKind.exchange],
            reasons: const [
              Reason('damaged', 'Item is damaged or defective'),
              Reason('wrong', 'Received the wrong item'),
              Reason('size', 'Size or capacity isn’t right'),
              Reason('quality', 'Quality didn’t meet expectations'),
              Reason('changed_mind', 'Changed my mind'),
              Reason('other', 'Other'),
            ],
            message: line.returnable
                ? null
                : 'This item is currently ineligible.',
          ),
        )
        .toList();
  }

  @override
  Future<ReturnReceipt> submitReturn(
    String orderId,
    ReturnDraft draft,
    String requestKey,
  ) async {
    final previous = _requests[requestKey];
    if (previous != null) return previous;
    final options = await returnOptions(orderId);
    // Recheck after the read in case another request committed in the same turn.
    if (_requests.containsKey(requestKey)) return _requests[requestKey]!;
    final matching = options
        .where((option) => option.lineId == draft.lineId)
        .firstOrNull;
    final detail = orderId == 'previous-sipper' ? _previous : _orders[orderId];
    final line = detail?.order.items
        .where((line) => line.id == draft.lineId)
        .firstOrNull;
    if (matching == null ||
        line == null ||
        !matching.available ||
        draft.quantity < 1 ||
        draft.quantity > matching.maxQuantity ||
        draft.quantity + (_requestedQuantity[draft.lineId] ?? 0) >
            line.quantity ||
        !matching.kinds.contains(draft.kind) ||
        !matching.reasons.any((reason) => reason.id == draft.reason.id) ||
        draft.details.runes.length > 500) {
      throw const CommerceError(
        'Return eligibility changed. Please check your order.',
      );
    }
    final id = 'RMA-${1001 + _requests.length}';
    final receipt = ReturnReceipt(
      id,
      id,
      'Request submitted',
      message: 'We’ll review your ${draft.kind.label.toLowerCase()} request.',
    );
    _requests[requestKey] = receipt;
    _requestedQuantity.update(
      draft.lineId,
      (count) => count + draft.quantity,
      ifAbsent: () => draft.quantity,
    );
    (_returnsByOrder[orderId] ??= []).add(receipt);
    return receipt;
  }

  static List<OrderStep> _timeline(DateTime placed, {required int current}) {
    const stages = [
      ('PLACED', 'Order placed', 'We received your order.'),
      (
        'PROCESSING',
        'Preparing your order',
        'The seller is getting your items ready.',
      ),
      ('SHIPPED', 'Shipped', 'Your package is with the delivery partner.'),
      (
        'OUT_FOR_DELIVERY',
        'Out for delivery',
        'Your package is on its way to you.',
      ),
      ('DELIVERED', 'Delivered', 'Your package was delivered.'),
    ];
    return [
      for (var i = 0; i < stages.length; i++)
        OrderStep(
          stages[i].$1,
          stages[i].$2,
          i < current || current == 4
              ? TrackingStepState.completed
              : (i == current
                    ? TrackingStepState.current
                    : TrackingStepState.upcoming),
          at: i <= current ? placed.add(Duration(hours: i * 18)) : null,
          subtitle: i <= current ? stages[i].$3 : null,
        ),
    ];
  }
}
