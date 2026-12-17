import '../../models/models.dart';
import '../../models/snapshots.dart';
import '../../storage/store.dart';
import 'dart:convert';
import 'wire.dart';

/// Persist only local sequence and timestamps, never prices or cart line identities.
/// Host must serialize calls for each account and provide confirmed observations.
class CartObserver {
  final KeyValuePort port;
  CartObserver(this.port);
  String _key(String account) =>
      'ht_engagement_cart_${base64Url.encode(utf8.encode(account))}';
  // Non-cryptographic change detector; not used as identity or authorization.
  String _fingerprint(String value) {
    var hash = 2166136261;
    for (final unit in value.codeUnits) {
      hash = ((hash ^ unit) * 16777619) & 0xffffffff;
    }
    return hash.toRadixString(16);
  }

  Future<CommerceSnapshot> observe(
      {required String account,
      required DateTime now,
      required CartWire cart,
      required bool userInteraction,
      required bool checkoutLookupSucceeded,
      CheckoutWire? checkout,
      bool? unresolvedSupport,
      SupportStatus? supportStatus,
      bool orderConfirmed = false,
      bool verifiedFailed = false}) async {
    final key = _key(account);
    final raw = await port.read(key);
    final old = raw == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(jsonDecode(raw) as Map);
    final previous = wireTime(old['observed']);
    if (previous != null && now.isBefore(previous)) {
      throw StateError('Out of order cart observation');
    }
    var revision = wireInt(old['revision']) ?? 0;
    var anchor = wireTime(old['anchor']);
    final count = wireInt(old['count']);
    final fingerprint = _fingerprint(cart.fingerprint);
    if (cart.count == 0 || orderConfirmed) {
      anchor = null;
    } else if (userInteraction) {
      revision++;
      anchor = now;
    } else if (count != cart.count || old['fingerprint'] != fingerprint) {
      revision++;
      anchor = null;
    } // Unknown remote change: do not invent interaction.
    final oldCheckout = wireString(old['checkout']);
    final checkoutAnchor = checkout == null
        ? null
        : oldCheckout == checkout.id
            ? wireTime(old['checkoutAnchor']) ?? now
            : now;
    await port.write(
        key,
        jsonEncode({
          'revision': revision,
          'anchor': anchor?.toIso8601String(),
          'observed': now.toIso8601String(),
          'count': cart.count,
          'fingerprint': fingerprint,
          'checkout': checkout?.id,
          'checkoutAnchor': checkoutAnchor?.toIso8601String()
        }));
    final payment = orderConfirmed
        ? PaymentState.succeeded
        : verifiedFailed
            ? PaymentState.failed
            : !checkoutLookupSucceeded
                ? PaymentState.unknown
                : checkout == null
                    ? PaymentState.none
                    : checkout.payment;
    return CommerceSnapshot(
        cartId: 'local-cart',
        cartRevision: '$revision',
        itemCount: cart.count,
        lastCartInteraction: anchor,
        checkoutId: checkout?.id,
        checkoutStartedAt: checkoutAnchor,
        checkoutExpiresAt: checkout?.expiresAt,
        paymentAttemptId: checkout?.paymentOrderId ?? checkout?.id,
        payment: payment,
        orderConfirmed: orderConfirmed ||
            (payment == PaymentState.succeeded && checkout?.orderId != null),
        unresolvedSupport: unresolvedSupport,
        supportStatus: supportStatus);
  }
}
