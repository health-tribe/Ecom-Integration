import 'dart:math' as math;

import '../../presentation/widgets/commerce_format.dart';
import '../models/cart_quote.dart';
import 'commerce_repository.dart';

class DemoQuoteBook {
  DemoQuoteBook({
    this.extrasEnabled = true,
    this.stackExtrasWithCoupon = true,
    this.stackExtrasWithItemGc = true,
    this.showIneligibleExtras = true,
    this.extraDiscountPaise = 5000,
    this.extraPoints = 60,
    bool reproduceReference = true,
    bool seed750 = false,
  }) : _quantities = {'sipper-750': seed750 ? 1 : 0, 'sipper-500': 1},
       _extra =
           extrasEnabled &&
               reproduceReference &&
               stackExtrasWithCoupon &&
               stackExtrasWithItemGc &&
               extraDiscountPaise > 0
           ? 'ht-cash'
           : null;

  final bool extrasEnabled,
      stackExtrasWithCoupon,
      stackExtrasWithItemGc,
      showIneligibleExtras;
  final int extraDiscountPaise, extraPoints;
  static const units = [
    (
      id: 'sipper-750',
      variant: '750 ml · Forest green',
      price: 79900,
      mrp: 99900,
      gc: 100,
    ),
    (
      id: 'sipper-500',
      variant: '500 ml · Forest green',
      price: 59900,
      mrp: 79900,
      gc: 50,
    ),
  ];
  static const _methods = [
    {'id': 'upi', 'label': 'UPI'},
    {'id': 'card', 'label': 'Card'},
  ];
  int _gcBalance = 2450;
  static const _gcRatePaise = 100;
  static const _offerMinimumPaise = 99900;
  final Map<String, int> _quantities;
  final Map<String, ({String title, String variant, String imageUrl, int price, int mrp, int gc, int maxQty})> _dynamicUnits = {};
  final _redeemed = {'sipper-500'};

  /// Registers an offer or live catalog SKU so it can be added/updated in the cart.
  void registerDynamicItem({
    required String id,
    required String title,
    required String variant,
    required String imageUrl,
    required int pricePaise,
    required int mrpPaise,
    int gc = 50,
    int maxQty = 5,
  }) {
    _dynamicUnits[id] = (
      title: title,
      variant: variant,
      imageUrl: imageUrl,
      price: pricePaise,
      mrp: mrpPaise,
      gc: gc,
      maxQty: maxQty < 1 ? 1 : maxQty,
    );
    _quantities.putIfAbsent(id, () => 0);
  }
  bool _useCoupon = true;
  String? _extra;
  String _payment = 'upi';
  int _revision = 1;

  Future<CartQuote> load() async => _quote();

  Future<CartQuote> update(String quoteId, CartAction action) async {
    final current = _quote();
    if (quoteId != current.id) {
      throw CartChanged(
        current,
        'Your cart changed. Review the updated total.',
      );
    }
    final id = action.id;
    switch (action.kind) {
      case 'add_listing':
      case 'set_quantity':
        final quantity = action.quantity;
        final cap = _dynamicUnits[id]?.maxQty ?? 5;
        if (!_quantities.containsKey(id) ||
            quantity == null ||
            quantity < 0 ||
            quantity > cap) {
          throw ArgumentError('Invalid cart quantity.');
        }
        _quantities[id!] = quantity;
        if (quantity == 0) _redeemed.remove(id);
        break;
      case 'set_gc':
        final line = current.lines.firstWhere((line) => line.id == id);
        if (action.selected == true) {
          if (line.gcReason != null || line.redeemableGc == 0) {
            throw CartChanged(
              current,
              'Gold Coins are unavailable for that item.',
            );
          }
          _redeemed.add(line.id);
        } else {
          _redeemed.remove(line.id);
        }
        break;
      case 'set_coupon':
        _checkOffer(current, current.coupons, action);
        if (action.selected == true) {
          // Preserve an explicitly chosen member benefit if admin disallows stacking.
          if (!stackExtrasWithCoupon && _extra != null) {
            throw CartChanged(
              current,
              'Remove your Health Tribe extra to apply this coupon.',
            );
          }
          _useCoupon = true;
        } else {
          _useCoupon = false;
        }
        break;
      case 'set_extra':
        _checkOffer(current, current.extras, action);
        _extra = action.selected == true ? id : null;
        break;
      case 'set_payment':
        if (!_methods.any((method) => method['id'] == id)) {
          throw ArgumentError('Unknown payment method.');
        }
        _payment = id!;
        break;
      default:
        throw ArgumentError('Unknown cart action.');
    }
    _revision++;
    final next = _quote();
    if (!next.coupons.any((offer) => offer.selected)) _useCoupon = false;
    if (!next.extras.any((offer) => offer.selected)) _extra = null;
    return next;
  }

  void _checkOffer(CartQuote quote, List<CartOffer> offers, CartAction action) {
    final hasOffer = offers.any(
      (offer) =>
          offer.id == action.id &&
          (offer.eligible || (offer.selected && action.selected == false)),
    );
    if (!hasOffer) {
      throw CartChanged(quote, 'That offer is no longer available.');
    }
  }

  Future<void> checkout(CartQuote quote) async {
    final current = _quote();
    if (quote.id != current.id || !current.canCheckout) {
      throw CartChanged(current, 'Review your cart before paying.');
    }
  }

  void releasePayment() => _revision++;

  void confirmPayment(CartQuote paid) {
    _gcBalance -= paid.walletReservedGc;
    _quantities.updateAll((_, _) => 0);
    _redeemed.clear();
    _useCoupon = true;
    _extra = null;
    _revision++;
  }

  CartQuote _quote() {
    var subtotal = 0;
    var mrp = 0;
    var gcUsed = 0;
    final lines = <CartJson>[];
    for (final unit in units) {
      final quantity = _quantities[unit.id]!;
      if (quantity == 0) continue;
      subtotal += unit.price * quantity;
      mrp += unit.mrp * quantity;
      final requested = unit.gc * quantity;
      final active = _redeemed.contains(unit.id);
      final withinBalance = gcUsed + requested <= _gcBalance;
      final applied = active && withinBalance ? requested : 0;
      gcUsed += applied;
      lines.add({
        'id': unit.id,
        'listing_id': unit.id,
        'title': 'Everyday sipper',
        'variant': unit.variant,
        'image_url': 'asset:assets/images/commerce/bottle_thumb.jpg',
        'quantity': quantity,
        'max_quantity': 5,
        'unit_price_paise': unit.price,
        'unit_mrp_paise': unit.mrp,
        'redeemable_gc': requested,
        'redeemed_gc': applied,
        'gc_value_paise': requested * _gcRatePaise,
        'gc_applied_paise': applied * _gcRatePaise,
      });
    }
    for (final entry in _dynamicUnits.entries) {
      final quantity = _quantities[entry.key] ?? 0;
      if (quantity == 0) continue;
      final item = entry.value;
      subtotal += item.price * quantity;
      mrp += item.mrp * quantity;
      final requested = item.gc * quantity;
      final active = _redeemed.contains(entry.key);
      final withinBalance = gcUsed + requested <= _gcBalance;
      final applied = active && withinBalance ? requested : 0;
      gcUsed += applied;
      lines.add({
        'id': entry.key,
        'listing_id': entry.key,
        'title': item.title,
        'variant': item.variant,
        'image_url': item.imageUrl,
        'quantity': quantity,
        'max_quantity': item.maxQty,
        'unit_price_paise': item.price,
        'unit_mrp_paise': item.mrp,
        'redeemable_gc': requested,
        'redeemed_gc': applied,
        'gc_value_paise': requested * _gcRatePaise,
        'gc_applied_paise': applied * _gcRatePaise,
      });
    }
    for (final line in lines) {
      final requested = line['redeemable_gc'] as int;
      final applied = line['redeemed_gc'] as int;
      if (applied == 0 && gcUsed + requested > _gcBalance) {
        line['gc_reason'] = 'Insufficient Gold Coins';
      } else if (applied == 0 && _extra != null && !stackExtrasWithItemGc) {
        line['gc_reason'] = 'Remove your Health Tribe extra to use coins';
      }
    }

    final nonEmpty = lines.isNotEmpty;
    final gcDiscount = gcUsed * _gcRatePaise;
    final minimumMet = subtotal >= _offerMinimumPaise;
    final couponConflicts =
        !stackExtrasWithCoupon && _extra != null && minimumMet;
    final couponDiscount = _useCoupon && minimumMet
        ? math.min(10000, subtotal - gcDiscount)
        : 0;
    final afterCoupon = subtotal - gcDiscount - couponDiscount;
    final extraReason = !minimumMet
        ? 'Available on item totals of ${money(_offerMinimumPaise)} or more'
        : !stackExtrasWithCoupon && couponDiscount > 0
        ? 'Remove SIP100 to use this benefit'
        : !stackExtrasWithItemGc && gcUsed > 0
        ? 'Remove item Gold Coin redemption to use this benefit'
        : null;
    final extraEligible = extrasEnabled && extraReason == null && nonEmpty;
    final cashValue = math.max(0, math.min(extraDiscountPaise, afterCoupon));
    final cashSelected = extraEligible && _extra == 'ht-cash' && cashValue > 0;
    final pointsSelected =
        extraEligible && _extra == 'ht-points' && extraPoints > 0;
    final htDiscount = cashSelected ? cashValue : 0;
    final deliveryList = nonEmpty ? 4900 : 0;
    final delivery = minimumMet ? 0 : deliveryList;
    final fee = nonEmpty ? 500 : 0;
    final payable = afterCoupon - htDiscount + delivery + fee;

    CartJson amount(String label, int paise, [int? originalPaise]) => {
      'label': label,
      'paise': paise,
      if (originalPaise != null) 'original_paise': originalPaise,
    };

    return CartQuote.fromJson({
      'id': 'demo-$_revision',
      'member_label': 'BLACK PREMIUM MEMBER',
      'available_gc': _gcBalance,
      'gc_in_cart': gcUsed,
      'base_points': (afterCoupon ~/ 10000) * 2,
      'bonus_points': pointsSelected ? extraPoints : 0,
      'payable_paise': payable,
      'gross_savings_paise':
          mrp -
          subtotal +
          gcDiscount +
          couponDiscount +
          htDiscount +
          deliveryList -
          delivery,
      'lines': lines,
      'coupons': [
        if (nonEmpty)
          {
            'id': 'sip100',
            'title': 'SIP100',
            'subtitle': couponDiscount > 0
                ? '${money(couponDiscount)} brand discount applied'
                : 'Partner offer · ₹100 off eligible sippers',
            'kind': 'COUPON',
            'eligible': minimumMet && (!couponConflicts || couponDiscount > 0),
            'selected': couponDiscount > 0,
            if (!minimumMet)
              'reason':
                  'Add eligible items to reach ${money(_offerMinimumPaise)}',
            if (couponConflicts && couponDiscount == 0)
              'reason': 'Remove your Health Tribe extra to use SIP100',
          },
      ],
      'extras': [
        if (extrasEnabled &&
            (extraEligible || showIneligibleExtras) &&
            nonEmpty) ...[
          if (extraDiscountPaise > 0)
            {
              'id': 'ht-cash',
              'title':
                  'Extra ${money(cashValue > 0 ? cashValue : extraDiscountPaise)} discount',
              if (cashSelected)
                'subtitle': '${money(htDiscount)} extra discount claimed',
              'kind': 'CASH_DISCOUNT',
              'eligible': extraEligible && cashValue > 0,
              'selected': cashSelected,
              if (extraReason != null) 'reason': extraReason,
              if (extraEligible && cashValue == 0)
                'reason': 'No eligible amount left to discount',
            },
          if (extraPoints > 0)
            {
              'id': 'ht-points',
              'title': 'Earn ${indianDigits(extraPoints)} extra Gold Points',
              if (pointsSelected)
                'subtitle':
                    '${indianDigits(extraPoints)} bonus Gold Points claimed',
              'kind': 'BONUS_POINTS',
              'eligible': extraEligible,
              'selected': pointsSelected,
              if (extraReason != null) 'reason': extraReason,
            },
        ],
      ],
      'bill': [
        amount('Item total', subtotal),
        if (gcDiscount > 0) amount('GC redeemed', -gcDiscount),
        if (couponDiscount > 0) amount('Partner coupon', -couponDiscount),
        if (htDiscount > 0) amount('Health Tribe extra', -htDiscount),
        amount('Delivery fee', delivery, deliveryList),
        if (fee > 0) amount('Platform fee', fee),
      ],
      'savings': [
        if (mrp > subtotal) amount('Saving on MRP', mrp - subtotal),
        if (gcDiscount > 0) amount('GC savings on items', gcDiscount),
        if (couponDiscount > 0) amount('Extra brand discounts', couponDiscount),
        if (htDiscount > 0) amount('Extra HT saving', htDiscount),
        if (deliveryList > delivery)
          amount('Free delivery saving', deliveryList - delivery),
      ],
      'payment_methods': _methods,
      'payment_method_id': _payment,
      'can_checkout': nonEmpty,
    });
  }
}
