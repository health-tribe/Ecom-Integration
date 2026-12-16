import '../cart_recovery/cart_recovery.dart';
import '../models/models.dart';
import '../rules/context.dart';

DateTime _earlier(DateTime a, DateTime? b) =>
    b != null && b.isBefore(a) ? b : a;

/// Recovery cannot initiate payment. Short-lived checkout sessions need an
/// earlier reminder than the nominal one-hour cadence, or no reminder at all.
class CheckoutRecoveryRule implements EngagementRule {
  @override
  List<Candidate> evaluate(RuleContext c) {
    final s = c.fresh(c.snapshots.commerce);
    if (s == null ||
        s.orderConfirmed != false ||
        s.payment != PaymentState.none ||
        !supportPermitsRecovery(s, c.config) ||
        s.checkoutId == null ||
        s.checkoutStartedAt == null ||
        s.checkoutStartedAt!.isAfter(c.now)) {
      return [];
    }
    final start = s.checkoutStartedAt!;
    final expiry = s.checkoutExpiresAt;
    if (expiry != null &&
        !expiry.isAfter(c.now.add(const Duration(minutes: 5)))) {
      return [];
    }
    final out = <Candidate>[];
    final first = _earlier(start.add(const Duration(hours: 1)),
        expiry?.subtract(const Duration(minutes: 5)));
    final second = start.add(const Duration(hours: 24));
    final firstEnd = _earlier(second, expiry);
    if (first.isBefore(firstEnd)) {
      out.add(c.candidate('checkout_recovery', '${s.checkoutId}:1',
          Domain.commerce, 80, first, firstEnd, RouteTarget.checkout,
          entityId: s.checkoutId));
    }
    final secondEnd = _earlier(start.add(const Duration(hours: 48)), expiry);
    if (second.isBefore(secondEnd)) {
      out.add(c.candidate('checkout_recovery', '${s.checkoutId}:24',
          Domain.commerce, 80, second, secondEnd, RouteTarget.checkout,
          entityId: s.checkoutId));
    }
    return out;
  }
}
