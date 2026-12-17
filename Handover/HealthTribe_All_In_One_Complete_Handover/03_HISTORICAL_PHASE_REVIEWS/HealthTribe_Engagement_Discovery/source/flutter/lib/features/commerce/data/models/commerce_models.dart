import 'cart_quote.dart';

List<T> readList<T>(CartJson json, String key, T Function(CartJson) parse) =>
    (json[key] as List? ?? const [])
        .map((row) => parse(row as CartJson))
        .toList(growable: false);

DateTime? dateValue(CartJson json, String key) =>
    DateTime.tryParse(json[key] as String? ?? '');

class PurchaseRewardInfo {
  const PurchaseRewardInfo({
    required this.rewardType,
    required this.estimatedCoins,
    required this.summaryLabel,
  });

  factory PurchaseRewardInfo.fromJson(CartJson row) => PurchaseRewardInfo(
    rewardType: (row['reward_type'] ?? 'NONE').toString(),
    estimatedCoins: (row['estimated_coins'] as num?)?.toInt() ?? 0,
    summaryLabel: (row['summary_label'] ?? '').toString(),
  );

  final String rewardType, summaryLabel;
  final int estimatedCoins;
  bool get isGold => rewardType == 'GOLD';
  bool get isSilver => rewardType == 'SILVER';
}

class Listing {
  const Listing(
    this.id,
    this.variant,
    this.price,
    this.mrp,
    this.stock,
    this.gold, {
    this.skuId,
    this.stockDisplayStatus,
    this.skuDetails = const {},
    this.coinBenefitPaise,
    this.effectivePricePaise,
    this.purchaseReward,
  });
  factory Listing.fromJson(CartJson row) => Listing(
    row['id'] as String,
    row['variant'] as String,
    row['unit_price_paise'] as int,
    row['unit_mrp_paise'] as int,
    row['max_quantity'] as int,
    row['redeemable_gc_per_unit'] as int? ?? 0,
    skuId: row['sku_id'] as String?,
    stockDisplayStatus: row['stock_display_status'] as String?,
    coinBenefitPaise: (row['coin_benefit_paise'] as num?)?.toInt(),
    effectivePricePaise: (row['effective_price_paise'] as num?)?.toInt(),
    purchaseReward: row['purchase_reward'] is Map
        ? PurchaseRewardInfo.fromJson(
            Map<String, dynamic>.from(row['purchase_reward'] as Map),
          )
        : null,
  );
  final String id, variant;
  final int price, mrp, stock, gold;
  final String? skuId;
  final String? stockDisplayStatus;
  final Map<String, String> skuDetails;
  final int? coinBenefitPaise, effectivePricePaise;
  final PurchaseRewardInfo? purchaseReward;
}

class ApplicableOffer {
  const ApplicableOffer({
    required this.id,
    required this.code,
    required this.title,
    required this.subtitle,
    required this.applicationMode,
    required this.summaryLabel,
    this.stackableWithCoins = true,
    this.fundingSource = 'HEALTH_TRIBE',
  });

  factory ApplicableOffer.fromJson(CartJson row) => ApplicableOffer(
    id: (row['id'] ?? '').toString(),
    code: (row['code'] ?? '').toString(),
    title: (row['title'] ?? '').toString(),
    subtitle: (row['subtitle'] ?? '').toString(),
    applicationMode: (row['application_mode'] ?? 'COUPON').toString(),
    summaryLabel: (row['summary_label'] ?? '').toString(),
    stackableWithCoins: row['stackable_with_coins'] as bool? ?? true,
    fundingSource: (row['funding_source'] ?? 'HEALTH_TRIBE').toString(),
  );

  final String id, code, title, subtitle, applicationMode, summaryLabel, fundingSource;
  final bool stackableWithCoins;
  bool get isAutomatic => applicationMode == 'AUTOMATIC';
}

class Product {
  const Product({
    required this.id,
    required this.title,
    required this.brand,
    required this.images,
    required this.listings,
    required this.sections,
    this.challenges = const [],
    this.offers = const [],
    this.rating,
    this.ratingCount,
    this.memberBadge,
    this.lowStockThreshold = 5,
  });
  factory Product.fromJson(CartJson row) => Product(
    id: row['id'] as String,
    title: row['title'] as String,
    brand: row['brand'] as String,
    images: List<String>.from(row['images'] as List? ?? []),
    listings: readList(row, 'listings', Listing.fromJson),
    sections: Map<String, String>.from(row['sections'] as Map? ?? {}),
    challenges: readList(row, 'challenges', ChallengeLink.fromJson),
    offers: readList(row, 'applicable_offers', ApplicableOffer.fromJson),
    rating: (row['rating'] as num?)?.toDouble(),
    ratingCount: row['rating_count'] as int?,
    memberBadge: row['member_badge'] as String?,
    lowStockThreshold: (row['low_stock_threshold'] as num?)?.toInt() ?? 5,
  );
  final String id, title, brand;
  final List<String> images;
  final List<Listing> listings;
  final Map<String, String> sections;
  final List<ChallengeLink> challenges;
  final List<ApplicableOffer> offers;
  final double? rating;
  final int? ratingCount;
  final String? memberBadge;
  final int lowStockThreshold;
}

class ChallengeLink {
  const ChallengeLink(this.id, this.title, this.description);
  factory ChallengeLink.fromJson(CartJson row) => ChallengeLink(
    row['id'] as String,
    row['title'] as String,
    row['description'] as String,
  );
  final String id, title, description;
}

enum OrderFilter { all, inProgress, delivered }

class OrderPage {
  const OrderPage(this.orders, this.nextCursor);
  factory OrderPage.fromJson(CartJson row) => OrderPage(
    readList(row, 'orders', OrderSummary.fromJson),
    row['next_cursor'] as String?,
  );
  final List<OrderSummary> orders;
  final String? nextCursor;
}

class OrderSummary {
  const OrderSummary({
    required this.id,
    required this.number,
    required this.status,
    required this.label,
    required this.items,
    required this.paid,
    required this.savings,
    required this.placedAt,
    this.returns = const [],
  });
  factory OrderSummary.fromJson(CartJson row) => OrderSummary(
    id: row['id'] as String,
    number: row['number'] as String,
    status: row['status'] as String,
    label: row['status_label'] as String,
    items: readList(row, 'items', OrderLine.fromJson),
    paid: row['paid_paise'] as int,
    savings: row['gross_savings_paise'] as int,
    placedAt: DateTime.parse(row['placed_at'] as String),
    returns: readList(row, 'return_requests', ReturnReceipt.fromJson),
  );
  final String id, number, status, label;
  final List<OrderLine> items;
  final int paid, savings;
  final DateTime placedAt;
  final List<ReturnReceipt> returns;
  int get quantity => items.fold(0, (sum, line) => sum + line.quantity);
  bool get isDelivered => status == 'DELIVERED';
  bool get active => const {
    'PAID',
    'PACKED',
    'PLACED',
    'CONFIRMED',
    'PROCESSING',
    'SHIPPED',
    'OUT_FOR_DELIVERY',
    'PARTIALLY_DELIVERED',
    'DELIVERY_EXCEPTION',
  }.contains(status);
  bool get canRequestReturn => items.any((line) => line.returnable);
}

class OrderLine {
  const OrderLine({
    required this.id,
    required this.title,
    required this.variant,
    required this.quantity,
    required this.unitPrice,
    this.image,
    this.returnable = false,
  });
  factory OrderLine.fromJson(CartJson row) => OrderLine(
    id: row['id'] as String,
    title: row['title'] as String,
    variant: row['variant'] as String,
    quantity: row['quantity'] as int,
    unitPrice: row['unit_price_paise'] as int,
    image: row['image_url'] as String?,
    returnable: row['can_request_return'] as bool? ?? false,
  );
  final String id, title, variant;
  final int quantity, unitPrice;
  final String? image;
  final bool returnable;
}

class OrderDetails {
  const OrderDetails(
    this.order,
    this.timeline,
    this.shipments,
    this.updatedAt, {
    this.deliveryAddress,
    this.paymentLabel,
  });
  factory OrderDetails.fromJson(CartJson row) => OrderDetails(
    OrderSummary.fromJson(row),
    readList(row, 'timeline', OrderStep.fromJson),
    readList(row, 'shipments', Shipment.fromJson),
    DateTime.parse(row['updated_at'] as String),
    deliveryAddress: row['delivery_address_display'] as String?,
    paymentLabel: row['payment_label'] as String?,
  );
  final OrderSummary order;
  final List<OrderStep> timeline;
  final List<Shipment> shipments;
  final DateTime updatedAt;
  final String? deliveryAddress, paymentLabel;
}

class Shipment {
  const Shipment({
    required this.id,
    required this.label,
    required this.itemSummary,
    required this.timeline,
    this.carrier,
    this.trackingNumber,
    this.eta,
    this.exception,
  });
  factory Shipment.fromJson(CartJson row) => Shipment(
    id: row['id'] as String,
    label: row['label'] as String,
    itemSummary: row['item_summary'] as String,
    timeline: readList(row, 'timeline', OrderStep.fromJson),
    carrier: row['carrier'] as String?,
    trackingNumber: row['tracking_number'] as String?,
    eta: row['eta_display'] as String?,
    exception: row['exception_message'] as String?,
  );
  final String id, label, itemSummary;
  final List<OrderStep> timeline;
  final String? carrier, trackingNumber, eta, exception;
}

enum TrackingStepState {
  completed,
  current,
  upcoming,
  exception;

  static TrackingStepState fromWire(String wire) => switch (wire) {
    'COMPLETED' => completed,
    'CURRENT' => current,
    'EXCEPTION' => exception,
    _ => upcoming,
  };
}

class OrderStep {
  const OrderStep(this.code, this.title, this.state, {this.at, this.subtitle});
  factory OrderStep.fromJson(CartJson row) => OrderStep(
    row['code'] as String,
    row['title'] as String,
    TrackingStepState.fromWire(row['state'] as String),
    at: dateValue(row, 'at'),
    subtitle: row['subtitle'] as String?,
  );
  final String code, title;
  final TrackingStepState state;
  final DateTime? at;
  final String? subtitle;
}

enum CheckoutStatus {
  requiresPayment,
  pending,
  confirmed,
  failed,
  cancelled,
  expired;

  static CheckoutStatus fromWire(String wire, {String? paymentStatus}) {
    if (wire == 'PENDING_PAYMENT' && paymentStatus == 'PAYMENT_PROCESSING') {
      return requiresPayment;
    }
    return switch (wire) {
      'REQUIRES_PAYMENT' => requiresPayment,
      'CONFIRMED' || 'COMPLETED' => confirmed,
      'FAILED' => failed,
      'CANCELLED' => cancelled,
      'EXPIRED' => expired,
      _ => pending,
    };
  }
}

class CheckoutSession {
  const CheckoutSession(
    this.id,
    this.status, {
    this.orderId,
    this.paymentPayload,
    this.expiresAt,
    this.remainingSeconds,
    this.payablePaise = 0,
    this.subtotalPaise = 0,
    this.mrpSavingsPaise = 0,
    this.grossSavingsPaise = 0,
    this.bill = const [],
    this.savings = const [],
    this.deliveryAddressDisplay,
    this.deliveryAddressName,
    this.deliveryAddressMobile,
    this.estimatedSilverReward = 0,
    this.estimatedGoldReward = 0,
    this.quoteHash,
    this.items = const [],
    this.paymentStatus = 'NOT_STARTED',
    this.paymentOrderId,
    this.paymentProvider,
    this.paymentFailureReason,
  });

  factory CheckoutSession.fromJson(CartJson row) {
    final snap = row['items_snapshot_json'] is Map
        ? Map<String, dynamic>.from(row['items_snapshot_json'] as Map)
        : const <String, dynamic>{};
    final addr = row['delivery_address_snapshot'] is Map
        ? Map<String, dynamic>.from(row['delivery_address_snapshot'] as Map)
        : row['delivery_address_snapshot_json'] is Map
        ? Map<String, dynamic>.from(row['delivery_address_snapshot_json'] as Map)
        : const <String, dynamic>{};
    final rewards = row['estimated_rewards'] is Map
        ? Map<String, dynamic>.from(row['estimated_rewards'] as Map)
        : snap['purchase_reward_summary'] is Map
        ? Map<String, dynamic>.from(snap['purchase_reward_summary'] as Map)
        : const <String, dynamic>{};

    final rawBill = row['bill'] ?? snap['bill'];
    final billList = rawBill is List
        ? rawBill
              .whereType<Map>()
              .map((m) => CartAmount.fromJson(Map<String, dynamic>.from(m)))
              .toList(growable: false)
        : const <CartAmount>[];

    final rawSavings = row['savings'] ?? snap['savings'];
    final savingsList = rawSavings is List
        ? rawSavings
              .whereType<Map>()
              .map((m) => CartAmount.fromJson(Map<String, dynamic>.from(m)))
              .toList(growable: false)
        : const <CartAmount>[];

    final rawItems = row['items'] ?? snap['items'];
    final itemsList = rawItems is List
        ? rawItems
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList(growable: false)
        : const <CartJson>[];

    final remSecs = (row['remaining_seconds'] as num?)?.toInt();
    final parsedExpires = DateTime.tryParse(row['expires_at'] as String? ?? '');
    final effectiveExpiry = remSecs != null
        ? DateTime.now().add(Duration(seconds: remSecs))
        : parsedExpires;
    final paymentStatus = (row['payment_status'] ?? 'NOT_STARTED').toString();
    final rawPaymentOrder = row['payment_payload'] ?? row['payment_order'] ?? snap['payment_order'];
    final paymentPayload = rawPaymentOrder is Map
        ? Map<String, dynamic>.from(rawPaymentOrder)
        : null;

    return CheckoutSession(
      row['id'] as String,
      CheckoutStatus.fromWire(
        (row['status'] ?? 'PENDING_PAYMENT').toString(),
        paymentStatus: paymentStatus,
      ),
      orderId: row['order_id'] as String?,
      paymentPayload: paymentPayload,
      expiresAt: effectiveExpiry,
      remainingSeconds: remSecs,
      payablePaise: (row['payable_paise'] as num?)?.toInt() ?? 0,
      subtotalPaise: (row['subtotal_paise'] as num?)?.toInt() ?? 0,
      mrpSavingsPaise: (row['mrp_savings_paise'] as num?)?.toInt() ?? 0,
      grossSavingsPaise:
          (row['gross_savings_paise'] as num?)?.toInt() ??
          (snap['gross_savings_paise'] as num?)?.toInt() ??
          0,
      bill: billList,
      savings: savingsList,
      deliveryAddressDisplay: addr['formatted_display']?.toString(),
      deliveryAddressName: addr['full_name']?.toString(),
      deliveryAddressMobile: addr['mobile']?.toString(),
      estimatedSilverReward: (rewards['silver_coins'] as num?)?.toInt() ?? 0,
      estimatedGoldReward: (rewards['gold_coins'] as num?)?.toInt() ?? 0,
      quoteHash: (row['quote_hash'] ?? snap['quote_hash'])?.toString(),
      items: itemsList,
      paymentStatus: paymentStatus,
      paymentOrderId:
          row['payment_order_id']?.toString() ??
          paymentPayload?['order_id']?.toString(),
      paymentProvider: row['payment_provider']?.toString(),
      paymentFailureReason: row['payment_failure_reason']?.toString(),
    );
  }

  final String id, paymentStatus;
  final CheckoutStatus status;
  final String? orderId,
      deliveryAddressDisplay,
      deliveryAddressName,
      deliveryAddressMobile,
      quoteHash,
      paymentOrderId,
      paymentProvider,
      paymentFailureReason;
  final CartJson? paymentPayload;
  final DateTime? expiresAt;
  final int? remainingSeconds;
  final int payablePaise, subtotalPaise, mrpSavingsPaise, grossSavingsPaise;
  final int estimatedSilverReward, estimatedGoldReward;
  final List<CartAmount> bill, savings;
  final List<CartJson> items;

  bool get isOpen =>
      status == CheckoutStatus.pending ||
      status == CheckoutStatus.requiresPayment;
  bool get isPaymentProcessing => paymentStatus == 'PAYMENT_PROCESSING';
  bool get isPaymentInitiated => paymentStatus == 'PAYMENT_INITIATED';
  bool get isZeroPayable => payablePaise == 0;
}

enum RazorpayOutcomeKind { success, failed, cancelled, pending }

class RazorpayCheckoutOutcome {
  const RazorpayCheckoutOutcome._({
    required this.kind,
    this.orderId,
    this.paymentId,
    this.signature,
    this.errorCode,
    this.errorMessage,
  });

  const RazorpayCheckoutOutcome.success({
    required String orderId,
    required String paymentId,
    required String signature,
  }) : this._(
         kind: RazorpayOutcomeKind.success,
         orderId: orderId,
         paymentId: paymentId,
         signature: signature,
       );

  const RazorpayCheckoutOutcome.failed({String? errorCode, String? errorMessage})
    : this._(
        kind: RazorpayOutcomeKind.failed,
        errorCode: errorCode,
        errorMessage: errorMessage,
      );

  const RazorpayCheckoutOutcome.cancelled()
    : this._(kind: RazorpayOutcomeKind.cancelled);

  const RazorpayCheckoutOutcome.pending({String? message})
    : this._(kind: RazorpayOutcomeKind.pending, errorMessage: message);

  final RazorpayOutcomeKind kind;
  final String? orderId, paymentId, signature, errorCode, errorMessage;
}

class PaymentInitiationResult {
  const PaymentInitiationResult({
    required this.paymentRequired,
    required this.checkout,
    this.paymentOrder,
    this.order,
    this.duplicate = false,
  });

  final bool paymentRequired, duplicate;
  final CheckoutSession checkout;
  final CartJson? paymentOrder;
  final OrderDetails? order;
}

class PaymentVerificationResult {
  const PaymentVerificationResult({
    required this.verified,
    required this.paymentPending,
    this.checkout,
    this.order,
  });

  final bool verified, paymentPending;
  final CheckoutSession? checkout;
  final OrderDetails? order;
}

class PaymentRecoveryResult {
  const PaymentRecoveryResult({
    required this.recovered,
    required this.paymentPending,
    required this.checkout,
    this.order,
  });

  final bool recovered, paymentPending;
  final CheckoutSession checkout;
  final OrderDetails? order;
}

enum ReturnKind {
  refund('RETURN', 'Return'),
  exchange('EXCHANGE', 'Exchange');

  const ReturnKind(this.code, this.label);
  final String code, label;
}

class Reason {
  const Reason(this.id, this.label);
  factory Reason.fromJson(CartJson row) =>
      Reason(row['id'] as String, row['label'] as String);
  final String id, label;
}

class ReturnOption {
  const ReturnOption({
    required this.lineId,
    required this.maxQuantity,
    required this.reasons,
    required this.kinds,
    this.message,
  });
  factory ReturnOption.fromJson(CartJson row) => ReturnOption(
    lineId: row['order_line_id'] as String,
    maxQuantity: row['max_quantity'] as int,
    reasons: readList(row, 'reasons', Reason.fromJson),
    kinds: ReturnKind.values
        .where((kind) => (row['kinds'] as List).contains(kind.code))
        .toList(),
    message: row['message'] as String?,
  );
  final String lineId;
  final int maxQuantity;
  final List<Reason> reasons;
  final List<ReturnKind> kinds;
  final String? message;
  bool get available =>
      maxQuantity > 0 && reasons.isNotEmpty && kinds.isNotEmpty;
}

class ReturnDraft {
  const ReturnDraft(
    this.lineId,
    this.quantity,
    this.kind,
    this.reason,
    this.details,
  );
  final String lineId, details;
  final int quantity;
  final ReturnKind kind;
  final Reason reason;
  CartJson toJson() => {
    'order_line_id': lineId,
    'quantity': quantity,
    'kind': kind.code,
    'reason_id': reason.id,
    'details': details,
  };
}

class ReturnReceipt {
  const ReturnReceipt(this.id, this.reference, this.label, {this.message});
  factory ReturnReceipt.fromJson(CartJson row) => ReturnReceipt(
    row['id'] as String,
    row['reference'] as String,
    row['status_label'] as String,
    message: row['message'] as String?,
  );
  final String id, reference, label;
  final String? message;
}
