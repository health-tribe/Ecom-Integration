import 'dart:async';

import 'package:flutter/material.dart';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_hooks.dart';
import 'package:health_tribe_app/features/offers/data/models/offer_product_model.dart';

import '../data/models/cart_quote.dart';
import '../data/models/commerce_models.dart';
import '../data/models/delivery_address.dart';
import '../data/repositories/commerce_repository.dart';

/// One controller per signed-in commerce session.
class CommerceController extends ChangeNotifier {
  CommerceController(this.repository, this.launchPayment);
  final CommerceRepository repository;
  final PaymentLauncher launchPayment;

  final _favorites = <String>{};
  CartQuote? _quote;
  CheckoutSession? _session;
  List<Product>? _products;
  DeliveryAddress? _deliveryAddress;
  BuildContext? _paymentContext;
  bool _busy = false;
  bool _paymentInFlight = false;
  bool _catalogBusy = false;
  bool _disposed = false;
  bool _priceChangedRequiresConfirm = false;
  String? _pendingCheckoutKey;
  String? _pendingCheckoutSignature;
  String? _error;
  String? _catalogError;
  OrderDetails? _verifiedOrder;

  CartQuote? get quote => _quote;
  CheckoutSession? get session => _session;
  List<Product>? get products => _products;
  DeliveryAddress? get deliveryAddress => _deliveryAddress;
  BuildContext? get paymentContext => _paymentContext;
  bool get busy => _busy || _paymentInFlight;
  bool get paymentInFlight => _paymentInFlight;
  bool get catalogBusy => _catalogBusy;
  bool get priceChangedRequiresConfirm => _priceChangedRequiresConfirm;
  String? get error => _error;
  String? get catalogError => _catalogError;
  OrderDetails? get verifiedOrder => _verifiedOrder;
  bool get locked => busy || (_session?.isOpen ?? false);

  void acknowledgePriceChange() {
    _priceChangedRequiresConfirm = false;
    _error = null;
    _notify();
  }

  bool isFavorite(String productId) => _favorites.contains(productId);

  void toggleFavorite(String productId) {
    if (_disposed) return;
    if (!_favorites.remove(productId)) _favorites.add(productId);
    notifyListeners();
  }

  void setDeliveryAddress(DeliveryAddress? address) {
    if (_disposed) return;
    _deliveryAddress = address;
    notifyListeners();
  }

  Future<void> initialize() async =>
      Future.wait([loadCatalog(), refreshCart()]);

  String? _catalogQuery;
  String? _catalogBrandId;
  String? _catalogCategoryId;
  String? get catalogQuery => _catalogQuery;
  String? get catalogBrandId => _catalogBrandId;
  String? get catalogCategoryId => _catalogCategoryId;

  Future<void> loadCatalog({
    String? query,
    String? brandId,
    String? categoryId,
  }) async {
    if (_disposed || _catalogBusy) return;
    _catalogBusy = true;
    _catalogError = null;
    _catalogQuery = query?.trim().isEmpty == true ? null : query?.trim();
    _catalogBrandId = brandId?.trim().isEmpty == true ? null : brandId?.trim();
    _catalogCategoryId =
        categoryId?.trim().isEmpty == true ? null : categoryId?.trim();
    notifyListeners();
    try {
      _products = List.unmodifiable(
        await repository.catalog(
          query: _catalogQuery,
          brandId: _catalogBrandId,
          categoryId: _catalogCategoryId,
        ),
      );
    } catch (error) {
      _catalogError = messageFor(error, 'Couldn’t load the shop.');
    } finally {
      _catalogBusy = false;
      _notify();
    }
  }

  Future<void> refreshCart() => _run(() async {
    _session = await repository.activeCheckout();
    try {
      _quote = await repository.cart();
      _priceChangedRequiresConfirm = false;
      if (_quote != null) {
        unawaited(
          EngagementHooks.onCommerceObserved(
            quote: _quote!,
            userInteraction: false, // Background refresh must not reset abandonment timer.
            checkoutLookupSucceeded: true,
            session: _session,
            eventType: EventType.cartUpdated,
          ),
        );
      }
    } on CommerceError catch (error) {
      if (error.statusCode == 401 || error.statusCode == 403) {
        _quote = _emptyQuote();
        _error = 'Sign in to view and manage your cart.';
      } else {
        rethrow;
      }
    }
  });

  static CartQuote _emptyQuote() => CartQuote.fromJson(const {
    'id': 'cart-empty',
    'member_label': '',
    'available_gc': 0,
    'gc_in_cart': 0,
    'base_points': 0,
    'bonus_points': 0,
    'payable_paise': 0,
    'gross_savings_paise': 0,
    'lines': <CartJson>[],
    'coupons': <CartJson>[],
    'extras': <CartJson>[],
    'bill': <CartJson>[],
    'savings': <CartJson>[],
    'payment_methods': <CartJson>[],
    'payment_method_id': null,
    'notices': <String>[],
    'can_checkout': false,
    'can_enter_coupon': false,
  });

  CartLine? lineFor(String listingId) {
    for (final line in _quote?.lines ?? const <CartLine>[]) {
      if (line.listingId == listingId) return line;
    }
    return null;
  }

  Future<void> setListingQuantity(Listing listing, int quantity) async {
    final current = lineFor(listing.id);
    final limit = current?.maxQuantity ?? listing.stock;
    if (locked || quantity < 0) return;
    if (quantity > 0 && quantity > limit) return;
    if (current?.quantity == quantity || (current == null && quantity == 0)) {
      return;
    }
    await updateCart(
      current == null
          ? CartAction(
              'add_listing',
              id: listing.id,
              skuId: listing.skuId,
              quantity: quantity,
            )
          : CartAction('set_quantity', id: current.id, quantity: quantity),
    );
  }

  Future<void> setOfferQuantity(OfferProduct offer, int quantity) async {
    if (locked || quantity < 0 || quantity > offer.maxQty) return;
    final linkedProductId = offer.targetProductId;
    if (linkedProductId != null && linkedProductId.isNotEmpty) {
      await _run(() async {
        final product = await repository.product(linkedProductId);
        final primary =
            product.listings.where((l) => l.stock > 0).firstOrNull ??
            product.listings.firstOrNull;
        if (primary == null) {
          throw const CommerceError('This offer item is currently out of stock.');
        }
        final current = lineFor(primary.id);
        if (current?.quantity == quantity ||
            (current == null && quantity == 0)) {
          return;
        }
        final activeQuote = _quote ?? await repository.cart();
        _quote = await repository.updateCart(
          activeQuote.id,
          current == null
              ? CartAction(
                  'add_listing',
                  id: primary.id,
                  skuId: primary.skuId,
                  quantity: quantity,
                )
              : CartAction('set_quantity', id: current.id, quantity: quantity),
        );
        if (_quote != null) {
          unawaited(
            EngagementHooks.onCommerceObserved(
              quote: _quote!,
              userInteraction: true,
              checkoutLookupSucceeded: true,
              session: _session,
              eventType: _quote!.itemCount == 0
                  ? EventType.cartEmptied
                  : EventType.cartUpdated,
            ),
          );
        }
      });
      return;
    }
    if (_disposed) return;
    _error = 'Open a product from the catalog to add it to your cart.';
    notifyListeners();
  }

  Future<void> updateCart(CartAction action) async {
    final current = _quote;
    if (locked || current == null) return;
    _pendingCheckoutKey = null;
    _pendingCheckoutSignature = null;
    _priceChangedRequiresConfirm = false;
    await _run(
      () async {
        _quote = await repository.updateCart(current.id, action);
        if (_quote != null) {
          unawaited(
            EngagementHooks.onCommerceObserved(
              quote: _quote!,
              userInteraction: true,
              checkoutLookupSucceeded: true,
              session: _session,
              eventType: _quote!.itemCount == 0
                  ? EventType.cartEmptied
                  : EventType.cartUpdated,
            ),
          );
        }
      },
    );
  }

  Future<CheckoutSession?> pay({BuildContext? context}) async {
    if (_disposed || _busy) return null;
    final open = _session;
    if (open != null && open.isOpen) return open;
    final current = _quote;
    if (current == null || !current.canCheckout) return null;
    if (_deliveryAddress == null) {
      _error = 'Please select a delivery address before checkout.';
      _notify();
      return null;
    }

    final signature =
        '${current.quoteHash ?? current.id}:${current.payablePaise}:${_deliveryAddress?.id ?? ''}';
    if (_pendingCheckoutSignature != signature || _pendingCheckoutKey == null) {
      _pendingCheckoutSignature = signature;
      _pendingCheckoutKey =
          'chk-${DateTime.now().microsecondsSinceEpoch}-${current.payablePaise}';
    }

    CheckoutSession? created;
    await _run(() async {
      _priceChangedRequiresConfirm = false;
      try {
        created = await repository.startCheckout(
          current,
          deliveryAddress: _deliveryAddress,
          idempotencyKey: _pendingCheckoutKey,
        );
        _session = created;
        unawaited(
          EngagementHooks.onCommerceObserved(
            quote: current,
            userInteraction: false,
            checkoutLookupSucceeded: true,
            session: _session,
            eventType: EventType.checkoutStarted,
          ),
        );
      } on ActiveCheckoutConflict catch (conflict) {
        _session = conflict.session;
        created = conflict.session;
        _error = null;
      }
    });
    return created;
  }

  Future<bool> cancelCheckout(String sessionId, {String? reason}) async {
    if (_disposed || _busy) return false;
    var cancelled = false;
    await _run(() async {
      try {
        _session = await repository.cancelCheckout(sessionId, reason: reason);
        cancelled = true;
      } on CommerceError catch (err) {
        if (err.code == 'COMMERCE_CHECKOUT_EXPIRED' ||
            err.code == 'COMMERCE_CHECKOUT_CONFLICT') {
          _session = await repository.checkoutStatus(sessionId);
          cancelled = true;
        } else {
          rethrow;
        }
      } finally {
        _pendingCheckoutKey = null;
        _pendingCheckoutSignature = null;
        _quote = await repository.cart();
      }
    });
    return cancelled;
  }

  Future<void> refreshCheckout(String sessionId) =>
      _run(() => _reloadCheckout(sessionId));

  Future<OrderDetails?> startOrResumePayment(
    String sessionId, {
    BuildContext? context,
  }) async {
    if (_disposed || _busy || _paymentInFlight) return null;
    _paymentInFlight = true;
    _paymentContext = context;
    _error = null;
    _verifiedOrder = null;
    _notify();

    try {
      final initRes = await repository.initiatePayment(sessionId);
      _session = initRes.checkout;

      if (!initRes.paymentRequired) {
        _verifiedOrder = initRes.order;
        _pendingCheckoutKey = null;
        _pendingCheckoutSignature = null;
        _quote = await repository.cart();
        return initRes.order;
      }

      final payOrder = initRes.paymentOrder ?? initRes.checkout.paymentPayload;
      if (payOrder == null || (payOrder['order_id']?.toString().isEmpty ?? true)) {
        _error = 'Payment order could not be initialized. Please try again.';
        return null;
      }

      _session = await repository.markPaymentProcessing(sessionId);
      _notify();

      RazorpayCheckoutOutcome outcome;
      try {
        outcome = await launchPayment(_session!, payOrder);
      } catch (err) {
        outcome = RazorpayCheckoutOutcome.pending(
          message: messageFor(err, 'Payment interrupted. Checking status...'),
        );
      }

      switch (outcome.kind) {
        case RazorpayOutcomeKind.success:
          try {
            final verified = await repository.verifyPayment(
              sessionId,
              orderId: outcome.orderId ?? payOrder['order_id'].toString(),
              paymentId: outcome.paymentId ?? '',
              signature: outcome.signature ?? '',
            );
            if (verified.checkout != null) {
              _session = verified.checkout;
            }
            if (verified.verified && verified.order != null) {
              _verifiedOrder = verified.order;
              _session = await repository.checkoutStatus(sessionId);
              _pendingCheckoutKey = null;
              _pendingCheckoutSignature = null;
              _quote = await repository.cart();
              if (_quote != null) {
                unawaited(
                  EngagementHooks.onCommerceObserved(
                    quote: _quote!,
                    userInteraction: false,
                    checkoutLookupSucceeded: true,
                    session: _session,
                    orderConfirmed: true,
                    eventType: EventType.orderConfirmed,
                  ),
                );
              }
              return verified.order;
            }
            if (verified.paymentPending) {
              _error =
                  'Payment is awaiting confirmation. Your items remain reserved.';
            }
          } catch (err) {
            // Network interruption during verify -> recover from server/Razorpay before giving up
            try {
              final rec = await repository.recoverPayment(sessionId);
              _session = rec.checkout;
              if (rec.recovered && rec.order != null) {
                _verifiedOrder = rec.order;
                _pendingCheckoutKey = null;
                _pendingCheckoutSignature = null;
                _quote = await repository.cart();
                return rec.order;
              }
            } catch (_) {}
            _error = messageFor(
              err,
              'Could not verify payment right now. Refresh status to check.',
            );
          }
          break;

        case RazorpayOutcomeKind.failed:
          final rec = await repository.reportPaymentFailed(
            sessionId,
            reason: outcome.errorMessage ?? 'Payment failed',
            errorCode: outcome.errorCode,
            cancelled: false,
          );
          _session = rec.checkout;
          if (rec.recovered && rec.order != null) {
            _verifiedOrder = rec.order;
            _pendingCheckoutKey = null;
            _pendingCheckoutSignature = null;
            _quote = await repository.cart();
            return rec.order;
          }
          _pendingCheckoutKey = null;
          _pendingCheckoutSignature = null;
          _quote = await repository.cart();
          _error = outcome.errorMessage ?? 'Payment failed. Your holds were released.';
          if (_quote != null) {
            unawaited(
              EngagementHooks.onCommerceObserved(
                quote: _quote!,
                userInteraction: false,
                checkoutLookupSucceeded: true,
                session: _session,
                verifiedFailed: true,
                eventType: EventType.paymentFailed,
              ),
            );
          }
          break;

        case RazorpayOutcomeKind.cancelled:
          final rec = await repository.reportPaymentFailed(
            sessionId,
            reason: 'Payment cancelled by user',
            cancelled: true,
          );
          _session = rec.checkout;
          if (rec.recovered && rec.order != null) {
            _verifiedOrder = rec.order;
            _pendingCheckoutKey = null;
            _pendingCheckoutSignature = null;
            _quote = await repository.cart();
            return rec.order;
          }
          _pendingCheckoutKey = null;
          _pendingCheckoutSignature = null;
          _quote = await repository.cart();
          _error = 'Payment cancelled.';
          break;

        case RazorpayOutcomeKind.pending:
          final rec = await repository.recoverPayment(sessionId);
          _session = rec.checkout;
          if (rec.recovered && rec.order != null) {
            _verifiedOrder = rec.order;
            _pendingCheckoutKey = null;
            _pendingCheckoutSignature = null;
            _quote = await repository.cart();
            return rec.order;
          }
          _error = outcome.errorMessage ??
              'Payment status is pending. Tap refresh to check confirmation.';
          if (_quote != null) {
            unawaited(
              EngagementHooks.onCommerceObserved(
                quote: _quote!,
                userInteraction: false,
                checkoutLookupSucceeded: true,
                session: _session,
                eventType: EventType.paymentPending,
              ),
            );
          }
          break;
      }
      return null;
    } catch (err) {
      _error = messageFor(
        err,
        'Unable to process payment right now. Please try again.',
      );
      try {
        await _reloadCheckout(sessionId);
      } catch (_) {}
      return null;
    } finally {
      _paymentInFlight = false;
      _paymentContext = null;
      _notify();
    }
  }

  Future<OrderDetails?> recoverActivePayment(String sessionId) async {
    if (_disposed || _busy || _paymentInFlight) return null;
    OrderDetails? recoveredOrder;
    await _run(() async {
      final rec = await repository.recoverPayment(sessionId);
      _session = rec.checkout;
      if (rec.recovered && rec.order != null) {
        _verifiedOrder = rec.order;
        recoveredOrder = rec.order;
      }
      if (!_disposed && !_session!.isOpen) {
        _pendingCheckoutKey = null;
        _pendingCheckoutSignature = null;
        _quote = await repository.cart();
      }
    });
    return recoveredOrder;
  }

  Future<void> resumePayment({BuildContext? context}) async {
    final current = _session;
    if (current == null || !current.isOpen) {
      return;
    }
    await startOrResumePayment(current.id, context: context);
  }

  Future<void> _reloadCheckout(String id) async {
    _session = await repository.checkoutStatus(id);
    if (!_disposed && !_session!.isOpen) {
      _pendingCheckoutKey = null;
      _pendingCheckoutSignature = null;
      _quote = await repository.cart();
    }
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_disposed || _busy) return;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      await operation();
    } on CartChanged catch (error) {
      _quote = error.quote;
      _pendingCheckoutKey = null;
      _pendingCheckoutSignature = null;
      _priceChangedRequiresConfirm = true;
      _error = error.message;
    } catch (error) {
      _error = messageFor(
        error,
        'Couldn’t complete that action. Please try again.',
      );
    } finally {
      _busy = false;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

String messageFor(Object error, String fallback) =>
    error is CommerceError ? error.message : fallback;
