import '../models/models.dart';
import '../rules/context.dart';

/// Status-only intervention. Pending never implies failure. Route by checkout
/// identity; payment attempt identity is solely for deduplication.
class PaymentRecoveryRule implements EngagementRule {
  @override
  List<Candidate> evaluate(RuleContext c) {
    final s = c.fresh(c.snapshots.commerce);
    if (s == null ||
        s.orderConfirmed != false ||
        s.paymentAttemptId == null ||
        !(s.payment == PaymentState.pending ||
            s.payment == PaymentState.failed)) {
      return [];
    }
    final observed = c.snapshots.commerce!.observedAt;
    final rule =
        s.payment == PaymentState.failed ? 'payment_failed' : 'payment_pending';
    return [
      c.candidate(rule, s.paymentAttemptId!, Domain.commerce, 100, observed,
          observed.add(c.config.freshness), RouteTarget.paymentStatus,
          entityId: s.checkoutId ?? s.paymentAttemptId)
    ];
  }
}
