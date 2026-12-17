import 'dart:async';

import 'package:flutter/material.dart';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_hooks.dart';
import 'package:health_tribe_app/features/offers/data/models/offer_product_model.dart';

import '../data/models/cart_quote.dart';
import '../data/models/commerce_models.dart';
import '../data/models/delivery_address.dart';
import '../data/repositories/commerce_repository.dart';

class _CatalogRequestSignature {
  const _CatalogRequestSignature({
    this.query,
    this.brandId,
    this.categoryId,
  });

  final String? query;
  final String? brandId;
  final String? categoryId;

  bool get isUnfiltered =>
      query == null && brandId == null && categoryId == null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _CatalogRequestSignature &&
          query == other.query &&
          brandId == other.brandId &&
          categoryId == other.categoryId;

  @override
  int get hashCode => Object.hash(query, brandId, categoryId);
}

/// One controller per signed-in commerce session.
class CommerceController extends ChangeNotifier {
  CommerceController(this.repository, this.launchPayment);
  final CommerceRepository repository;
  final PaymentLauncher launchPayment;

  final _favorites = <String>{};
  CartQuote? _quote;
  CheckoutSession? _session;
  List<Product>? _products;
  List<Product>? _unfilteredProducts;
  List<CatalogCategory> _facetCategories = const [];
  List<CatalogBrand> _facetBrands = const [];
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
  int _sessionEpoch = 0;
  int _catalogRequestRevision = 0;
  Future<void>? _facetLoadFuture;
  _CatalogRequestSignature? _inFlightCatalogRequest;
  _CatalogRequestSignature? _completedCatalogRequest;
  String? _activeCatalogQuery;
  String? _activeCatalogBrandId;
  String? _activeCatalogCategoryId;

  CartQuote? get quote => _quote;
  CheckoutSession? get session => _session;
  List<Product>? get products => _products;
  List<Product> get unfilteredProducts =>
      _unfilteredProducts ?? _products ?? const <Product>[];
  List<CatalogCategory> get facetCategories => _facetCategories.isNotEmpty
      ? _facetCategories
      : CatalogFacetHelper.deriveCategories(_products ?? const <Product>[]);
  List<CatalogBrand> get facetBrands => _facetBrands.isNotEmpty
      ? _facetBrands
      : CatalogFacetHelper.deriveBrands(_products ?? const <Product>[]);
  bool get hasPartialCatalogScope =>
      _activeCatalogQuery != null ||
      _activeCatalogBrandId != null ||
      _activeCatalogCategoryId != null;
  String? get activeCatalogQuery => _activeCatalogQuery;
  String? get activeCatalogBrandId => _activeCatalogBrandId;
  String? get activeCatalogCategoryId => _activeCatalogCategoryId;
  String? get catalogQuery => _activeCatalogQuery;
  String? get catalogBrandId => _activeCatalogBrandId;
  String? get catalogCategoryId => _activeCatalogCategoryId;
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

  /// Session-only heart toggle; no persistent wishlist service exists yet.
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

  /// Clears all user-specific state and invalidates in-flight catalogue calls
  /// when switching or signing out accounts.
  void resetForAccountSwitch({bool notify = true}) {
    _sessionEpoch++;
    _catalogRequestRevision++;
    _facetLoadFuture = null;
    _inFlightCatalogRequest = null;
    _completedCatalogRequest = null;
    _activeCatalogQuery = null;
    _activeCatalogBrandId = null;
    _activeCatalogCategoryId = null;
    _products = null;
    _unfilteredProducts = null;
    _facetCategories = const [];
    _facetBrands = const [];
    _favorites.clear();
    _quote = null;
    _session = null;
    _deliveryAddress = null;
    _verifiedOrder = null;
    _catalogError = null;
    _error = null;
    _catalogBusy = false;
    if (notify) {
      _notify();
    }
  }

  Future<void> initialize() async =>
      Future.wait([loadCatalog(), refreshCart()]);

  static String? _normalizeFilterParam(String? value, {bool isCategory = false}) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    final lower = trimmed.toLowerCase();
    if (lower == 'all' || lower == 'all brands') return null;
    if (isCategory && (lower == 'top picks' || lower == 'all categories')) {
      return null;
    }
    return trimmed;
  }

  Future<void> loadCatalog({
    String? query,
    String? brandId,
    String? categoryId,
    bool forceRefresh = false,
  }) async {
    if (_disposed) return;
    final normQuery = _normalizeFilterParam(query);
    final normBrandId = _normalizeFilterParam(brandId);
    final normCategoryId = _normalizeFilterParam(categoryId, isCategory: true);
    final sig = _CatalogRequestSignature(
      query: normQuery,
      brandId: normBrandId,
      categoryId: normCategoryId,
    );

    if (!forceRefresh) {
      if (_catalogBusy && _inFlightCatalogRequest == sig) return;
      if (!_catalogBusy &&
          _catalogError == null &&
          _products != null &&
          _completedCatalogRequest == sig) {
        return;
      }
    }

    final revision = ++_catalogRequestRevision;
    _inFlightCatalogRequest = sig;
    _catalogBusy = true;
    _catalogError = null;
    notifyListeners();
    try {
      final fetched = List<Product>.unmodifiable(
        await repository.catalog(
          query: normQuery,
          brandId: normBrandId,
          categoryId: normCategoryId,
        ),
      );
      if (_disposed || revision != _catalogRequestRevision) return;
      _products = fetched;
      _activeCatalogQuery = normQuery;
      _activeCatalogBrandId = normBrandId;
      _activeCatalogCategoryId = normCategoryId;
      _completedCatalogRequest = sig;
      if (sig.isUnfiltered) {
        _unfilteredProducts = fetched;
        _facetCategories = CatalogFacetHelper.deriveCategories(fetched);
        _facetBrands = CatalogFacetHelper.deriveBrands(fetched);
      } else {
        if (_facetCategories.isEmpty) {
          _facetCategories = CatalogFacetHelper.deriveCategories(fetched);
        }
        if (_facetBrands.isEmpty) {
          _facetBrands = CatalogFacetHelper.deriveBrands(fetched);
        }
        if (_unfilteredProducts == null) {
          unawaited(ensureFacetsLoaded());
        }
      }
    } catch (error) {
      if (_disposed || revision != _catalogRequestRevision) return;
      _catalogError = messageFor(error, 'Couldn’t load the shop.');
    } finally {
      if (!_disposed && revision == _catalogRequestRevision) {
        _catalogBusy = false;
        _inFlightCatalogRequest = null;
        _notify();
      }
    }
  }

  /// Hydrates stable category & brand facets from the full catalogue when a
  /// filtered deep link opens before an unfiltered load has completed.
  Future<void> ensureFacetsLoaded() {
    if (_disposed || _unfilteredProducts != null) return Future.value();
    if (_facetLoadFuture != null) return _facetLoadFuture!;
    final epoch = _sessionEpoch;
    final future = () async {
      try {
        final full = List<Product>.unmodifiable(await repository.catalog());
        if (_disposed || epoch != _sessionEpoch) return;
        _unfilteredProducts = full;
        _facetCategories = CatalogFacetHelper.deriveCategories(full);
        _facetBrands = CatalogFacetHelper.deriveBrands(full);
        _notify();
      } catch (_) {
        // Non-fatal: partial facets remain available when backend search runs.
      } finally {
        _facetLoadFuture = null;
      }
    }();
    _facetLoadFuture = future;
    return future;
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
    if (locked) return;
    _pendingCheckoutKey = null;
    _pendingCheckoutSignature = null;
    _priceChangedRequiresConfirm = false;
    await _run(
      () async {
        final epoch = _sessionEpoch;
        final current = _quote ?? await repository.cart();
        if (_disposed || epoch != _sessionEpoch) return;
        final updated = await repository.updateCart(current.id, action);
        if (_disposed || epoch != _sessionEpoch) return;
        _quote = updated;
        unawaited(
          EngagementHooks.onCommerceObserved(
            quote: updated,
            userInteraction: true,
            checkoutLookupSucceeded: true,
            session: _session,
            eventType: updated.itemCount == 0
                ? EventType.cartEmptied
                : EventType.cartUpdated,
          ),
        );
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
    final epoch = _sessionEpoch;
    _paymentInFlight = true;
    _paymentContext = context;
    _error = null;
    _verifiedOrder = null;
    _notify();

    try {
      final initRes = await repository.initiatePayment(sessionId);
      if (_disposed || epoch != _sessionEpoch) return null;
      _session = initRes.checkout;

      if (!initRes.paymentRequired) {
        _verifiedOrder = initRes.order;
        _pendingCheckoutKey = null;
        _pendingCheckoutSignature = null;
        final nextQuote = await repository.cart();
        if (!_disposed && epoch == _sessionEpoch) {
          _quote = nextQuote;
        }
        return initRes.order;
      }

      final payOrder = initRes.paymentOrder ?? initRes.checkout.paymentPayload;
      if (payOrder == null || (payOrder['order_id']?.toString().isEmpty ?? true)) {
        _error = 'Payment order could not be initialized. Please try again.';
        return null;
      }

      final processing = await repository.markPaymentProcessing(sessionId);
      if (_disposed || epoch != _sessionEpoch) return null;
      _session = processing;
      _notify();

      RazorpayCheckoutOutcome outcome;
      try {
        outcome = await launchPayment(_session!, payOrder);
      } catch (err) {
        outcome = RazorpayCheckoutOutcome.pending(
          message: messageFor(err, 'Payment interrupted. Checking status...'),
        );
      }
      if (_disposed || epoch != _sessionEpoch) return null;

      switch (outcome.kind) {
        case RazorpayOutcomeKind.success:
          try {
            final verified = await repository.verifyPayment(
              sessionId,
              orderId: outcome.orderId ?? payOrder['order_id'].toString(),
              paymentId: outcome.paymentId ?? '',
              signature: outcome.signature ?? '',
            );
            if (_disposed || epoch != _sessionEpoch) return null;
            if (verified.checkout != null) {
              _session = verified.checkout;
            }
            if (verified.verified && verified.order != null) {
              _verifiedOrder = verified.order;
              final refreshedSession = await repository.checkoutStatus(sessionId);
              if (_disposed || epoch != _sessionEpoch) return null;
              _session = refreshedSession;
              _pendingCheckoutKey = null;
              _pendingCheckoutSignature = null;
              final refreshedCart = await repository.cart();
              if (_disposed || epoch != _sessionEpoch) return null;
              _quote = refreshedCart;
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
            if (_disposed || epoch != _sessionEpoch) return null;
            // Network interruption during verify -> recover from server/Razorpay before giving up
            try {
              final rec = await repository.recoverPayment(sessionId);
              if (_disposed || epoch != _sessionEpoch) return null;
              _session = rec.checkout;
              if (rec.recovered && rec.order != null) {
                _verifiedOrder = rec.order;
                _pendingCheckoutKey = null;
                _pendingCheckoutSignature = null;
                _quote = await repository.cart();
                return rec.order;
              }
            } catch (_) {}
            if (_disposed || epoch != _sessionEpoch) return null;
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
          if (_disposed || epoch != _sessionEpoch) return null;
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
          if (_disposed || epoch != _sessionEpoch) return null;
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
          if (_disposed || epoch != _sessionEpoch) return null;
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
          if (_disposed || epoch != _sessionEpoch) return null;
          _error = 'Payment cancelled.';
          break;

        case RazorpayOutcomeKind.pending:
          final rec = await repository.recoverPayment(sessionId);
          if (_disposed || epoch != _sessionEpoch) return null;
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
      if (_disposed || epoch != _sessionEpoch) return null;
      _error = messageFor(
        err,
        'Unable to process payment right now. Please try again.',
      );
      try {
        await _reloadCheckout(sessionId);
      } catch (_) {}
      return null;
    } finally {
      if (!_disposed && epoch == _sessionEpoch) {
        _paymentInFlight = false;
        _paymentContext = null;
        _notify();
      }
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
    final epoch = _sessionEpoch;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      await operation();
    } on CartChanged catch (error) {
      if (_disposed || epoch != _sessionEpoch) return;
      _quote = error.quote;
      _pendingCheckoutKey = null;
      _pendingCheckoutSignature = null;
      _priceChangedRequiresConfirm = true;
      _error = error.message;
    } catch (error) {
      if (_disposed || epoch != _sessionEpoch) return;
      _error = messageFor(
        error,
        'Couldn’t complete that action. Please try again.',
      );
    } finally {
      if (!_disposed && epoch == _sessionEpoch) {
        _busy = false;
        _notify();
      }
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
