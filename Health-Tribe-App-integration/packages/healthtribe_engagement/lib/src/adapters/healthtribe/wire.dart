import '../../models/models.dart';
import '../../models/snapshots.dart';

/// Strict projections of exported Flutter wire models. Missing fields stay unknown.
DateTime? wireTime(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toUtc() : null;
String? wireString(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;
int? wireInt(Object? value) => value is int ? value : null;

class CartWire {
  final int count;
  final String? quoteHash;
  final String fingerprint;
  const CartWire(this.count, this.quoteHash, this.fingerprint);
  factory CartWire.parse(Map<String, dynamic> row) {
    final lines = row['lines'];
    if (lines is! List) throw const FormatException('Cart lines unavailable');
    final parts = <String>[];
    var count = 0;
    for (final line in lines) {
      if (line is! Map) throw const FormatException('Invalid cart line');
      final id = wireString(line['listing_id']) ?? wireString(line['id']);
      final qty = wireInt(line['quantity']);
      if (id == null || qty == null || qty <= 0) {
        throw const FormatException('Invalid cart line identity');
      }
      count += qty;
      parts.add('${Uri.encodeComponent(id)}:$qty');
    }
    parts.sort();
    return CartWire(count, wireString(row['quote_hash']), parts.join('|'));
  }
}

class CheckoutWire {
  final String id;
  final String? orderId, paymentOrderId;
  final DateTime? expiresAt;
  final PaymentState payment;
  final bool active;
  const CheckoutWire(
      this.id, this.orderId, this.expiresAt, this.payment, this.active,
      {this.paymentOrderId});
  factory CheckoutWire.parse(Map<String, dynamic> row, DateTime observedAt) {
    final id = wireString(row['id']);
    if (id == null) throw const FormatException('Checkout identity missing');
    final status = row['status'];
    final order = wireString(row['order_id']);
    final payment = switch (row['payment_status']) {
      'NOT_STARTED' => PaymentState.none,
      'PAYMENT_INITIATED' || 'PAYMENT_PROCESSING' => PaymentState.pending,
      _ => PaymentState.unknown,
    };
    final remaining = wireInt(row['remaining_seconds']);
    final expiry = remaining == null
        ? wireTime(row['expires_at'])
        : observedAt.add(Duration(seconds: remaining));
    final active =
        (status == 'PENDING_PAYMENT' || status == 'REQUIRES_PAYMENT') &&
            expiry != null &&
            expiry.isAfter(observedAt);
    final confirmed =
        (status == 'CONFIRMED' || status == 'COMPLETED') && order != null;
    return CheckoutWire(
        id,
        order,
        expiry,
        confirmed
            ? PaymentState.succeeded
            : status == 'FAILED'
                ? PaymentState.failed
                : !active && payment == PaymentState.none
                    ? PaymentState.unknown
                    : payment,
        active,
        paymentOrderId: wireString(row['payment_order_id']));
  }
}

HealthSnapshot stepsFromWire(Map<String, dynamic> row, {int? target}) =>
    HealthSnapshot(
        steps: wireInt(row['steps']),
        stepDay: wireString(row['date']),
        stepTarget: target);
WalletSnapshot walletFromWire(Map<String, dynamic> row,
        {String? claimableId, bool? claimable}) =>
    WalletSnapshot(
        silver: wireInt(row[row['denomination_balances_initialized'] == true
            ? 'silver_balance'
            : 'silver']),
        gold: wireInt(row[row['denomination_balances_initialized'] == true
            ? 'gold_balance'
            : 'gold']),
        eligibilityId: claimableId,
        redeemable: claimable);

/// No fabricated dates or freeze/repair eligibility. Host may supply verified deadlines.
ChallengeSnapshot challengeFromWire(Map<String, dynamic> row,
    {DateTime? joinedAt,
    DateTime? deadline,
    DateTime? verifiedStreakDeadline}) {
  final id = wireString(row['challenge_id']);
  if (id == null) throw const FormatException('Challenge identity missing');
  final status = row['status'];
  final ongoing = status == 'ONGOING' && row['enrollment_status'] == 'ACTIVE';
  return ChallengeSnapshot(
      id: id,
      joinedAt: joinedAt,
      deadline: ongoing ? deadline : null,
      streakDeadline: ongoing ? verifiedStreakDeadline : null,
      completed: ongoing
          ? false
          : status == 'COMPLETED'
              ? true
              : null,
      started: (wireInt(row['completed_days']) ?? 0) > 0 ? true : null);
}

/// Project only explicit completion from the actual verification/recovery
/// response. A false verification result by itself is not a payment failure.
class PaymentObservation {
  final PaymentState state;
  final String? orderId;
  const PaymentObservation(this.state, {this.orderId});
  factory PaymentObservation.fromVerification(Map<String, dynamic> row) {
    final order = row['order'];
    final orderId = order is Map ? wireString(order['id']) : null;
    if (row['payment_pending'] == true) {
      return const PaymentObservation(PaymentState.pending);
    }
    if ((row['verified'] == true || row['recovered'] == true) &&
        orderId != null) {
      return PaymentObservation(PaymentState.succeeded, orderId: orderId);
    }
    return const PaymentObservation(PaymentState.unknown);
  }
}
