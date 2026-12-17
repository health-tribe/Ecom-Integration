typedef CartJson = Map<String, dynamic>;

class CartLine {
  CartLine.fromJson(CartJson json)
    : id = json['id'] as String,
      listingId = json['listing_id'] as String? ?? json['id'] as String,
      title = json['title'] as String,
      variant = json['variant'] as String,
      imageUrl = json['image_url'] as String?,
      quantity = json['quantity'] as int,
      maxQuantity = json['max_quantity'] as int,
      mrpPaise = json['unit_mrp_paise'] as int,
      pricePaise = json['unit_price_paise'] as int,
      redeemableGc = json['redeemable_gc'] as int,
      redeemedGc = json['redeemed_gc'] as int,
      gcValuePaise = json['gc_value_paise'] as int,
      gcAppliedPaise = json['gc_applied_paise'] as int,
      gcReason = json['gc_reason'] as String?,
      rewardType = json['reward_type'] as String?,
      rewardCoins = (json['reward_coins'] as num?)?.toInt() ?? 0;

  final String id, listingId, title, variant;
  final String? imageUrl, gcReason, rewardType;
  final int quantity, maxQuantity, mrpPaise, pricePaise;
  final int redeemableGc, redeemedGc, gcValuePaise, gcAppliedPaise, rewardCoins;
}

class CartOffer {
  CartOffer.fromJson(CartJson json)
    : id = json['id'] as String,
      title = json['title'] as String,
      subtitle = json['subtitle'] as String?,
      kind = json['kind'] as String,
      eligible = json['eligible'] as bool,
      selected = json['selected'] as bool,
      reason = json['reason'] as String?;

  final String id, title, kind;
  final String? subtitle, reason;
  final bool eligible, selected;
}

class CartAmount {
  CartAmount.fromJson(CartJson json)
    : label = json['label'] as String,
      paise = json['paise'] as int,
      originalPaise = json['original_paise'] as int?;

  final String label;
  final int paise;
  final int? originalPaise;
}

class CartPaymentMethod {
  CartPaymentMethod.fromJson(CartJson json)
    : id = json['id'] as String,
      label = json['label'] as String;

  final String id, label;
}

class CartQuote {
  CartQuote.fromJson(CartJson json)
    : id = json['id'] as String,
      quoteHash = json['quote_hash'] as String?,
      expiresAt = DateTime.tryParse(json['expires_at'] as String? ?? ''),
      member = json['member_label'] as String,
      walletGc = json['available_gc'] as int,
      walletReservedGc = json['gc_in_cart'] as int,
      basePoints = json['base_points'] as int,
      bonusPoints = json['bonus_points'] as int,
      payablePaise = json['payable_paise'] as int,
      grossSavingsPaise = json['gross_savings_paise'] as int,
      lines = _list(json, 'lines', CartLine.fromJson),
      coupons = _list(json, 'coupons', CartOffer.fromJson),
      extras = _list(json, 'extras', CartOffer.fromJson),
      bill = _list(json, 'bill', CartAmount.fromJson),
      savings = _list(json, 'savings', CartAmount.fromJson),
      methods = _list(json, 'payment_methods', CartPaymentMethod.fromJson),
      paymentMethodId = json['payment_method_id'] as String?,
      notices = (json['notices'] as List? ?? []).cast<String>(),
      canCheckout = json['can_checkout'] as bool,
      canEnterCoupon = json['can_enter_coupon'] as bool? ?? false,
      walletCoinEligible = json['wallet_coin_eligible'] as bool? ?? false,
      coinDisabledReason = json['coin_redemption_disabled_reason'] as String?,
      paisePerGold = (json['paise_per_gold'] as num?)?.toInt() ?? 100,
      estimatedSilverReward = (json['estimated_silver_reward'] as num?)?.toInt() ?? 0,
      estimatedGoldReward = (json['estimated_gold_reward'] as num?)?.toInt() ?? 0;

  final String id, member;
  final String? quoteHash;
  final DateTime? expiresAt;
  final String? paymentMethodId, coinDisabledReason;
  final int walletGc, walletReservedGc, basePoints, bonusPoints, payablePaise;
  final int grossSavingsPaise, paisePerGold, estimatedSilverReward, estimatedGoldReward;
  final List<CartLine> lines;
  final List<CartOffer> coupons, extras;
  final List<CartAmount> bill, savings;
  final List<CartPaymentMethod> methods;
  final List<String> notices;
  final bool canCheckout, canEnterCoupon, walletCoinEligible;

  int get itemCount => lines.fold(0, (count, line) => count + line.quantity);

  String get paymentLabel {
    for (final method in methods) {
      if (method.id == paymentMethodId) return method.label;
    }
    return 'Select a method';
  }

  static List<T> _list<T>(
    CartJson json,
    String key,
    T Function(CartJson) parse,
  ) => (json[key] as List)
      .map((row) => parse(row as CartJson))
      .toList(growable: false);
}

class CartAction {
  const CartAction(
    this.kind, {
    this.id,
    this.skuId,
    this.quantity,
    this.selected,
  });

  final String kind;
  final String? id;
  final String? skuId;
  final int? quantity;
  final bool? selected;

  CartJson toJson() => {
    'kind': kind,
    if (id != null) 'id': id,
    if (skuId != null) 'sku_id': skuId,
    if (quantity != null) 'quantity': quantity,
    if (selected != null) 'selected': selected,
  };
}
