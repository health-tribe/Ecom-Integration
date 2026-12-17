import '../core/config.dart';
import '../models/models.dart';
import '../models/snapshots.dart';
import '../rules/context.dart';

bool supportPermitsRecovery(CommerceSnapshot s, EngagementConfig config) {
  switch (s.effectiveSupportStatus) {
    case SupportStatus.clear:
      return true;
    case SupportStatus.unresolvedComplaint:
    case SupportStatus.lookupFailed:
      return false;
    case SupportStatus.unavailable:
      return config.allowNeutralCartRecoveryWhenSupportUnavailable;
    case SupportStatus.unknown:
      return !config.suppressCommerceOnUnknownSupport;
  }
}

CartState classifyCart(CommerceSnapshot? s, DateTime now) {
  if (s == null || s.itemCount == null) {
    return CartState.unknown;
  }
  if (s.orderConfirmed == true) {
    return CartState.recovered;
  }
  if (s.payment == PaymentState.succeeded) {
    // Payment success without confirmed order remains unconfirmed/unknown.
    return CartState.unknown;
  }
  if (s.itemCount == 0) {
    return CartState.empty;
  }
  final t = s.lastCartInteraction;
  if (t == null || t.isAfter(now)) {
    return CartState.unknown;
  }
  final age = now.difference(t);
  return age >= const Duration(hours: 96)
      ? CartState.expired
      : age >= const Duration(hours: 2)
          ? CartState.abandoned
          : CartState.active;
}

class CartRecoveryRule implements EngagementRule {
  @override
  List<Candidate> evaluate(RuleContext c) {
    final s = c.fresh(c.snapshots.commerce);
    if (s == null ||
        s.itemCount == null ||
        s.itemCount! <= 0 ||
        s.cartId == null ||
        s.cartRevision == null ||
        s.lastCartInteraction == null ||
        s.lastCartInteraction!.isAfter(c.now) ||
        s.orderConfirmed != false ||
        !supportPermitsRecovery(s, c.config) ||
        s.payment != PaymentState.none ||
        s.checkoutId != null) {
      return [];
    }
    final anchor = s.lastCartInteraction!;
    final id = '${s.cartId}:${s.cartRevision}:${anchor.millisecondsSinceEpoch}';
    final out = <Candidate>[];
    final hours = c.config.cartHours.toList()..sort();
    for (var i = 0; i < hours.length; i++) {
      final h = hours[i];
      final due = anchor.add(Duration(hours: h));
      final expiry = anchor
          .add(Duration(hours: i + 1 < hours.length ? hours[i + 1] : h + 24));
      out.add(c.candidate('cart_recovery', '$id:$h', Domain.commerce, 70, due,
          expiry, RouteTarget.cart,
          entityId: s.cartId,
          messageId: i == 0
              ? 'cart_first'
              : i == hours.length - 1
                  ? 'cart_final'
                  : 'cart_followup'));
    }
    return out;
  }
}
