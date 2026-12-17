import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:health_tribe_app/features/rewards/widgets/reward_coin_image.dart';

import '../../../customer_support/domain/models/care_models.dart';
import '../../../customer_support/presentation/care_controller.dart';
import '../../../customer_support/presentation/support_navigation.dart';
import '../../data/models/commerce_models.dart';
import '../../data/repositories/commerce_repository.dart';
import '../../providers/commerce_provider.dart';
import '../widgets/commerce_format.dart';
import '../widgets/commerce_ui.dart';
import 'return_screen.dart';

class CheckoutScreen extends ConsumerStatefulWidget {
  const CheckoutScreen({
    super.key,
    required this.initial,
    required this.openHistory,
    required this.openOrder,
    required this.shop,
  });
  final CheckoutSession initial;
  final VoidCallback openHistory, shop;
  final void Function(OrderSummary order) openOrder;

  @override
  ConsumerState<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends ConsumerState<CheckoutScreen>
    with WidgetsBindingObserver {
  OrderSummary? _order;
  bool _loading = false;
  bool _expiryRefreshSent = false;
  String? _error;
  Timer? _countdownTimer;
  Duration _remaining = Duration.zero;

  CommerceController get controller => ref.read(commerceControllerProvider);

  CheckoutSession get _session => controller.session?.id == widget.initial.id
      ? controller.session!
      : widget.initial;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncCountdown();
    if (_session.status == CheckoutStatus.confirmed) {
      _loadOrder();
    } else if (_session.isPaymentProcessing || _session.isPaymentInitiated) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_recover());
      });
    }
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _syncCountdown() {
    _countdownTimer?.cancel();
    final expiresAt = _session.expiresAt;
    if (_session.status != CheckoutStatus.pending || expiresAt == null) {
      _remaining = Duration.zero;
      return;
    }
    void tick() {
      if (!mounted) return;
      final diff = expiresAt.difference(DateTime.now());
      if (diff <= Duration.zero) {
        setState(() => _remaining = Duration.zero);
        _countdownTimer?.cancel();
        if (!_expiryRefreshSent) {
          _expiryRefreshSent = true;
          unawaited(_refresh());
        }
      } else {
        setState(() => _remaining = diff);
      }
    }

    final initialDiff = expiresAt.difference(DateTime.now());
    _remaining = initialDiff.isNegative ? Duration.zero : initialDiff;
    if (initialDiff > Duration.zero) {
      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
    } else if (!_expiryRefreshSent) {
      _expiryRefreshSent = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_refresh());
      });
    }
  }

  String _formatCountdown(Duration d) {
    final totalSecs = d.inSeconds < 0 ? 0 : d.inSeconds;
    final mins = (totalSecs ~/ 60).toString().padLeft(2, '0');
    final secs = (totalSecs % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (_session.isPaymentProcessing || _session.isPaymentInitiated) {
      unawaited(_recover());
    } else if (_session.isOpen) {
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    await controller.refreshCheckout(_session.id);
    if (mounted) {
      _syncCountdown();
      await _loadOrder();
    }
  }

  Future<void> _recover() async {
    final recovered = await controller.recoverActivePayment(_session.id);
    if (!mounted) return;
    _syncCountdown();
    if (recovered != null) {
      setState(() => _order = recovered.order);
      return;
    }
    await _loadOrder();
  }

  Future<void> _payNow() async {
    if (_loading || controller.busy) return;
    final confirmedOrder = await controller.startOrResumePayment(
      _session.id,
      context: context,
    );
    if (!mounted) return;
    _syncCountdown();
    if (confirmedOrder != null) {
      setState(() => _order = confirmedOrder.order);
      return;
    }
    await _loadOrder();
  }

  Future<void> _cancelAndReturn() async {
    final ok = await controller.cancelCheckout(
      _session.id,
      reason: 'Customer cancelled checkout',
    );
    if (mounted && ok) {
      Navigator.pop(context);
    }
  }

  Future<void> _backToCart() async {
    await controller.refreshCart();
    if (mounted) Navigator.pop(context);
  }

  Future<void> _loadOrder() async {
    final id = _session.orderId;
    if (_loading || _session.status != CheckoutStatus.confirmed) return;
    if (id == null) {
      setState(
        () => _error = 'Your payment is confirmed. Refresh to load the order.',
      );
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final details = await controller.repository.order(id);
      if (mounted) setState(() => _order = details.order);
    } catch (error) {
      if (mounted) {
        setState(() => _error = messageFor(error, 'Couldn’t load the order.'));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final watchedController = ref.watch(commerceControllerProvider);
    final order = _order;
    if (order != null) {
      return ShopPage(
        title: 'Order confirmation',
        actions: [
          IconButton(
            tooltip: 'Order support',
            onPressed: () => CustomerSupportNavigator.openFromOrderDetails(
              context,
              ref,
              orderId: order.id,
              orderNumber: order.number,
              status: order.status,
              partnerId: order.isMultiPartner
                  ? null
                  : (order.partnerId ?? order.items.firstOrNull?.partnerId),
              lineId: order.items.length == 1 ? order.items.first.id : null,
              productId:
                  order.items.length == 1 ? order.items.first.productId : null,
              skuId: order.items.length == 1 ? order.items.first.skuId : null,
              brandId:
                  order.items.length == 1 ? order.items.first.brandId : null,
              brandName:
                  order.items.length == 1 ? order.items.first.brandName : null,
              paymentId: order.paymentId,
            ),
            icon: const Icon(Icons.help_outline_rounded, color: green),
          ),
        ],
        body: shopList([
          const Panel(
            color: mint,
            border: false,
            padding: EdgeInsets.symmetric(vertical: 26, horizontal: 16),
            child: Column(
              children: [
                Icon(
                  Icons.check_circle_outline_rounded,
                  color: green,
                  size: 50,
                ),
                SizedBox(height: 14),
                Label(
                  'Order placed\nsuccessfully!',
                  size: 26,
                  color: green,
                  weight: FontWeight.w800,
                  align: TextAlign.center,
                ),
                SizedBox(height: 10),
                Label(
                  'A little everyday joy is on its way.',
                  size: 13,
                  color: muted,
                  align: TextAlign.center,
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          OrderItems(order),
          if (order.savings > 0) ...[
            const SizedBox(height: 24),
            Panel(
              color: paleGold,
              border: false,
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SvgPicture.asset(
                    'assets/images/saved_coins.svg',
                    width: 26,
                    height: 26,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Label(
                          'You saved ${money(order.savings)}',
                          size: 16,
                          weight: FontWeight.w800,
                          color: const Color(0xff553406),
                        ),
                        const SizedBox(height: 2),
                        const Label(
                          'More value in every sip.',
                          size: 13,
                          color: Color(0xff553406),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () => widget.openOrder(order),
            icon: const Icon(Icons.local_shipping_outlined),
            label: const Text('Track order'),
          ),
        ]),
        footer: Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              wideButton('View order history', widget.openHistory),
              const SizedBox(height: 12),
              wideButton('Continue shopping', widget.shop, secondary: true),
            ],
          ),
        ),
      );
    }

    final paymentInFlight = watchedController.paymentInFlight;
    final (title, subtitle) = paymentInFlight
        ? (
            'Processing payment…',
            'Please wait while we confirm your payment with Razorpay.',
          )
        : switch (_session.status) {
            CheckoutStatus.confirmed => (
              'Order confirmed',
              'We’re loading your order details.',
            ),
            CheckoutStatus.requiresPayment => (
              'Payment pending',
              'Your payment is awaiting confirmation. Your stock and Gold Coins remain safely reserved.',
            ),
            CheckoutStatus.pending => (
              'Checkout reserved',
              _session.isZeroPayable
                  ? 'Your order total is ₹0 after Gold Coins and discounts. Confirm to place your order.'
                  : 'Your items are reserved for 10 minutes. Complete payment using Razorpay test mode to confirm your order.',
            ),
            CheckoutStatus.expired => (
              'Checkout session expired',
              'Your 10-minute stock reservation expired and reserved stock, Gold Coins, and coupons have been released. Return to the cart to review a fresh quote.',
            ),
            CheckoutStatus.failed => (
              'Payment failed',
              _session.paymentFailureReason?.isNotEmpty == true
                  ? '${_session.paymentFailureReason!} Reserved stock, Gold Coins, and coupons have been released.'
                  : 'Payment could not be completed. Reserved stock, Gold Coins, and coupons have been released.',
            ),
            CheckoutStatus.cancelled => (
              'Payment cancelled',
              'Reserved stock, Gold Coins, and coupons have been released. Return to the cart whenever you’re ready.',
            ),
          };
    final isReservedCheckout = _session.status == CheckoutStatus.pending;
    final isPendingPayment = _session.status == CheckoutStatus.requiresPayment;
    final canRefresh =
        isPendingPayment || _session.status == CheckoutStatus.confirmed;
    final busy = _loading || watchedController.busy;
    return ShopPage(
      title: isReservedCheckout
          ? 'Checkout summary'
          : isPendingPayment
          ? 'Payment pending'
          : 'Payment status',
      busy: busy,
      actions: [
        IconButton(
          tooltip: 'Checkout & payment support',
          onPressed: () {
            if (_session.status == CheckoutStatus.failed || isPendingPayment) {
              CustomerSupportNavigator.openFromPaymentFailure(
                context,
                ref,
                paymentId: _session.paymentOrderId,
                orderId: _session.orderId,
                checkoutSessionId: _session.id,
                failureReason:
                    _session.paymentFailureReason ?? _session.paymentStatus,
              );
            } else {
              CustomerSupportNavigator.openFromCheckout(
                context,
                ref,
                checkoutSessionId: _session.id,
                orderId: _session.orderId,
                paymentId: _session.paymentOrderId,
                status: _session.status.name,
              );
            }
          },
          icon: const Icon(Icons.help_outline_rounded, color: green),
        ),
      ],
      refresh: isReservedCheckout
          ? _refresh
          : (canRefresh ? _recover : null),
      body: shopList([
        Panel(
          color: isReservedCheckout ? mint : paleGold,
          border: false,
          child: Column(
            children: [
              Icon(
                paymentInFlight
                    ? Icons.hourglass_top_rounded
                    : isReservedCheckout
                    ? Icons.lock_clock_outlined
                    : _session.status == CheckoutStatus.expired
                    ? Icons.timer_off_outlined
                    : _session.status == CheckoutStatus.failed
                    ? Icons.error_outline_rounded
                    : Icons.receipt_long_outlined,
                size: 40,
                color: isReservedCheckout
                    ? green
                    : (_session.status == CheckoutStatus.failed
                          ? const Color(0xffb42318)
                          : gold),
              ),
              const SizedBox(height: 12),
              Label(
                title,
                size: 22,
                weight: FontWeight.w800,
                color: isReservedCheckout ? green : ink,
                align: TextAlign.center,
              ),
              if (isReservedCheckout && _session.expiresAt != null) ...[
                const SizedBox(height: 8),
                StatusPill(
                  'Reservation expires in ${_formatCountdown(_remaining)}',
                  warning: _remaining.inSeconds <= 120,
                ),
              ],
              if (isPendingPayment) ...[
                const SizedBox(height: 8),
                const StatusPill('Holds secured · Verification pending', warning: true),
              ],
              const SizedBox(height: 8),
              Label(subtitle, color: muted, align: TextAlign.center),
            ],
          ),
        ),
        if (_error != null || watchedController.error != null) ...[
          const SizedBox(height: 12),
          Failure(_error ?? watchedController.error!, canRefresh ? _recover : _refresh),
        ],
        if (_session.deliveryAddressDisplay != null) ...[
          const SizedBox(height: 16),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Label('Delivery address', size: 16, weight: FontWeight.w800),
                const SizedBox(height: 8),
                if (_session.deliveryAddressName != null &&
                    _session.deliveryAddressName!.isNotEmpty)
                  Label(
                    '${_session.deliveryAddressName!}${_session.deliveryAddressMobile != null && _session.deliveryAddressMobile!.isNotEmpty ? ' · ${_session.deliveryAddressMobile!}' : ''}',
                    weight: FontWeight.w700,
                  ),
                const SizedBox(height: 4),
                Label(_session.deliveryAddressDisplay!, color: muted),
              ],
            ),
          ),
        ],
        if (_session.bill.isNotEmpty) ...[
          const SizedBox(height: 16),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Label('Final bill', size: 16, weight: FontWeight.w800),
                const SizedBox(height: 12),
                for (var i = 0; i < _session.bill.length; i++) ...[
                  if (i > 0) const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Label(
                          _session.bill[i].label,
                          color: _session.bill[i].paise < 0 ? green : ink,
                        ),
                      ),
                      if (_session.bill[i].originalPaise != null &&
                          _session.bill[i].originalPaise! > _session.bill[i].paise) ...[
                        Label(
                          money(_session.bill[i].originalPaise!),
                          color: muted,
                          size: 12,
                        ),
                        const SizedBox(width: 8),
                      ],
                      Label(
                        _session.bill[i].paise == 0 &&
                                (_session.bill[i].originalPaise ?? 0) > 0
                            ? 'FREE'
                            : money(_session.bill[i].paise),
                        color: _session.bill[i].paise < 0 ? green : ink,
                        weight: FontWeight.w600,
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                const Divider(height: 1, color: lineColor),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Expanded(
                      child: Label('To pay', size: 15, weight: FontWeight.w800),
                    ),
                    Label(
                      money(_session.payablePaise),
                      size: 18,
                      weight: FontWeight.w800,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        if (_session.grossSavingsPaise > 0) ...[
          const SizedBox(height: 12),
          Panel(
            color: mint,
            border: false,
            child: Row(
              children: [
                const Icon(Icons.savings_outlined, color: green, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Label(
                    'Total savings: ${money(_session.grossSavingsPaise)}',
                    color: green,
                    weight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ],
        if (_session.estimatedSilverReward > 0 ||
            _session.estimatedGoldReward > 0) ...[
          const SizedBox(height: 12),
          Panel(
            color: mint,
            border: false,
            child: Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                if (_session.estimatedSilverReward > 0)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const RewardCoinImage.silver(width: 18, height: 18),
                      const SizedBox(width: 6),
                      Label(
                        'Earn ${indianDigits(_session.estimatedSilverReward)} Silver Coins',
                        color: green,
                        weight: FontWeight.w700,
                      ),
                    ],
                  ),
                if (_session.estimatedGoldReward > 0)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const RewardCoinImage.gold(width: 18, height: 18),
                      const SizedBox(width: 6),
                      Label(
                        'Earn ${indianDigits(_session.estimatedGoldReward)} Gold Coins',
                        color: green,
                        weight: FontWeight.w700,
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
        if (isPendingPayment) ...[
          const SizedBox(height: 12),
          wideButton('Check payment status', busy ? null : _recover),
        ],
        if (_session.status == CheckoutStatus.failed || isPendingPayment) ...[
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () => CustomerSupportNavigator.openPaymentDisputeHelp(
              context,
              ref,
              paymentId: _session.paymentOrderId,
              orderId: _session.orderId,
              checkoutSessionId: _session.id,
              reason: _session.paymentFailureReason ?? _session.paymentStatus,
            ),
            icon: const Icon(Icons.support_agent_rounded, color: green),
            label: const Text('Payment help & dispute'),
          ),
        ],
      ]),
      footer: isReservedCheckout
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                wideButton(
                  busy
                      ? 'Processing…'
                      : (_session.isZeroPayable
                            ? 'Complete order (${money(0)})'
                            : 'Pay ${money(_session.payablePaise)}'),
                  busy ? null : _payNow,
                ),
                const SizedBox(height: 10),
                wideButton(
                  'Cancel checkout & return to cart',
                  busy ? null : _cancelAndReturn,
                  secondary: true,
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: busy ? null : _backToCart,
                  child: const Text('Back to cart'),
                ),
              ],
            )
          : canRefresh
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                wideButton(
                  'Refresh payment status',
                  busy ? null : _recover,
                ),
                if (isPendingPayment && _session.paymentPayload != null) ...[
                  const SizedBox(height: 10),
                  wideButton(
                    'Continue payment',
                    busy ? null : _payNow,
                    secondary: true,
                  ),
                ],
              ],
            )
          : wideButton(
              'Back to cart',
              busy ? null : _backToCart,
            ),
    );
  }
}

class OrderItems extends StatelessWidget {
  const OrderItems(this.order, {super.key});
  final OrderSummary order;
  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Label(
                'Order #${order.number}',
                size: 12,
                weight: FontWeight.w800,
              ),
            ),
            Label(
              '${order.quantity} ${order.quantity == 1 ? 'item' : 'items'}',
              weight: FontWeight.w700,
            ),
          ],
        ),
        for (final item in order.items) ...[
          const SizedBox(height: 15),
          const Divider(height: 1, color: lineColor),
          const SizedBox(height: 15),
          ItemRow(item),
        ],
        const SizedBox(height: 16),
        const Divider(height: 1, color: lineColor),
        const SizedBox(height: 16),
        Row(
          children: [
            const Expanded(
              child: Label('Total paid', size: 12, weight: FontWeight.w800),
            ),
            Label(money(order.paid), weight: FontWeight.w800),
          ],
        ),
      ],
    ),
  );
}

class OrderHistoryScreen extends StatefulWidget {
  const OrderHistoryScreen({
    super.key,
    required this.repository,
    required this.shop,
  });
  final CommerceRepository repository;
  final VoidCallback shop;
  @override
  State<OrderHistoryScreen> createState() => _OrderHistoryScreenState();
}

class _OrderHistoryScreenState extends State<OrderHistoryScreen> {
  final _items = <OrderSummary>[];
  var _filter = OrderFilter.all;
  int _generation = 0;
  String? _cursor, _error;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false, OrderFilter? filter}) async {
    if (more && (_cursor == null || _busy)) return;
    final generation = ++_generation;
    final requested = filter ?? _filter;
    final cursor = more ? _cursor : null;
    setState(() {
      if (requested != _filter) {
        _items.clear();
        _cursor = null;
      }
      _filter = requested;
      _busy = true;
      _error = null;
    });
    try {
      final page = await widget.repository.orders(requested, cursor: cursor);
      if (!mounted || generation != _generation) return;
      setState(() {
        if (!more) _items.clear();
        final ids = _items.map((order) => order.id).toSet();
        _items.addAll(page.orders.where((order) => ids.add(order.id)));
        _cursor = page.nextCursor;
      });
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _error = messageFor(error, 'Couldn’t load orders.'));
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Future<void> _open(OrderSummary order, {bool returnFlow = false}) async {
    await shopPush(
      context,
      returnFlow
          ? ReturnScreen(repository: widget.repository, order: order)
          : OrderDetailScreen(
              repository: widget.repository,
              id: order.id,
              seed: order,
            ),
    );
    if (mounted) await _load();
  }

  CareContext _buildOrderSupportContext(
    OrderSummary order, {
    OrderLine? selectedLine,
  }) {
    final singleLine =
        selectedLine ?? (order.items.length == 1 ? order.items.first : null);
    final safePartner = selectedLine != null
        ? (selectedLine.partnerId ??
            (order.isMultiPartner ? null : order.partnerId))
        : (order.isMultiPartner
            ? null
            : (order.partnerId ?? singleLine?.partnerId));
    return CareContext(
      entityType: 'ORDER',
      entityId: order.id,
      label: selectedLine != null
          ? 'Order #${order.number} · ${selectedLine.title}'
          : 'Order #${order.number}',
      status: order.status,
      partnerId: safePartner,
      lineId: singleLine?.id,
      metadata: {
        'order_id': order.id,
        if (singleLine != null) 'order_line_id': singleLine.id,
        if (singleLine?.productId != null) 'product_id': singleLine!.productId,
        if (singleLine?.skuId != null) 'sku_id': singleLine!.skuId,
        if (singleLine?.brandId != null) 'brand_id': singleLine!.brandId,
        if (singleLine?.brandName != null) 'brand_name': singleLine!.brandName,
        if (safePartner != null) 'partner_id': safePartner,
        if (order.paymentId != null) 'payment_id': order.paymentId,
      },
    );
  }

  Future<void> _openOrderHistorySupport(BuildContext context) async {
    if (_items.isEmpty) {
      await CustomerSupportNavigator.openWithContext(
        context,
        surface: SupportEntrySurface.orderHistory,
        initialScreen: CareScreen.orderHelp,
        entryContext: null,
      );
      return;
    }

    OrderSummary? chosen;
    if (_items.length == 1) {
      chosen = _items.single;
    } else {
      final selection = await showModalBottomSheet<({bool confirmed, OrderSummary? order})>(
        context: context,
        builder: (sheetCtx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Label('Select an order for support', size: 17, weight: FontWeight.w800),
                const SizedBox(height: 6),
                const Label(
                  'Choose the order you need help with, or continue without selecting one.',
                  color: muted,
                  size: 12,
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final order in _items)
                        ListTile(
                          key: ValueKey('order-support-pick-${order.id}'),
                          contentPadding: EdgeInsets.zero,
                          title: Text('#${order.number} · ${order.status}'),
                          subtitle: Text(
                            order.isMultiPartner
                                ? '${order.quantity} ${order.quantity == 1 ? 'item' : 'items'} · Multiple partners · ${money(order.paid)}'
                                : '${order.quantity} ${order.quantity == 1 ? 'item' : 'items'} · ${money(order.paid)}',
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => Navigator.of(sheetCtx).pop((confirmed: true, order: order)),
                        ),
                      ListTile(
                        key: const ValueKey('order-support-pick-general'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('General or unlisted order help'),
                        trailing: const Icon(Icons.help_outline_rounded),
                        onTap: () => Navigator.of(sheetCtx).pop((confirmed: true, order: null)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (!context.mounted || selection == null || !selection.confirmed) return;
      chosen = selection.order;
      if (chosen == null) {
        await CustomerSupportNavigator.openWithContext(
          context,
          surface: SupportEntrySurface.orderHistory,
          initialScreen: CareScreen.orderHelp,
          entryContext: null,
        );
        return;
      }
    }

    OrderLine? chosenLine;
    if (chosen.items.length > 1) {
      final lineSel = await showModalBottomSheet<({bool confirmed, OrderLine? line})>(
        context: context,
        builder: (sheetCtx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Label('Select item in #${chosen!.number}', size: 17, weight: FontWeight.w800),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final line in chosen.items)
                        ListTile(
                          key: ValueKey('order-line-pick-${line.id}'),
                          contentPadding: EdgeInsets.zero,
                          title: Text(line.title),
                          subtitle: Text(
                            line.brandName ?? (line.partnerId ?? 'Order item'),
                          ),
                          onTap: () => Navigator.of(sheetCtx).pop((confirmed: true, line: line)),
                        ),
                      ListTile(
                        key: const ValueKey('order-line-pick-entire-order'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Entire order'),
                        onTap: () => Navigator.of(sheetCtx).pop((confirmed: true, line: null)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (!context.mounted || lineSel == null || !lineSel.confirmed) return;
      chosenLine = lineSel.line;
    }

    await CustomerSupportNavigator.openWithContext(
      context,
      surface: SupportEntrySurface.orderHistory,
      initialScreen: CareScreen.orderHelp,
      entryContext: _buildOrderSupportContext(chosen, selectedLine: chosenLine),
    );
  }

  @override
  Widget build(BuildContext context) {
    final active = _items.where((order) => order.active);
    final previous = _items.where((order) => !order.active);
    return ShopPage(
      title: 'Order history',
      busy: _busy,
      actions: [
        IconButton(
          tooltip: 'Order support',
          onPressed: () => _openOrderHistorySupport(context),
          icon: const Icon(Icons.help_outline_rounded, color: green),
        ),
      ],
      refresh: _load,
      body: shopList([
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (filter, label) in [
              (OrderFilter.all, 'All orders'),
              (OrderFilter.inProgress, 'In progress'),
              (OrderFilter.delivered, 'Delivered'),
            ])
              ChoiceChip(
                label: Text(label),
                labelStyle: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                  color: filter == _filter ? Colors.white : muted,
                ),
                selectedColor: green,
                backgroundColor: surface,
                side: BorderSide(
                  color: filter == _filter ? green : lineColor,
                ),
                shape: const StadiumBorder(),
                showCheckmark: false,
                selected: filter == _filter,
                onSelected: (_) => _load(filter: filter),
              ),
          ],
        ),
        const SizedBox(height: 24),
        if (_error != null) Failure(_error!, _load),
        if (!_busy && _error == null && _items.isEmpty)
          const Panel(color: surface, child: Label('No orders in this view.')),
        for (final order in active) _card(order),
        if (_filter == OrderFilter.all &&
            active.isNotEmpty &&
            previous.isNotEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 8, bottom: 24),
            child: Label('Previous orders', size: 16, weight: FontWeight.w800),
          ),
        for (final order in previous) _card(order),
        if (_cursor != null)
          TextButton(
            onPressed: _busy ? null : () => _load(more: true),
            child: const Text('Load more orders'),
          ),
      ]),
      footer: wideButton('Continue shopping', widget.shop),
    );
  }

  Widget _card(OrderSummary order) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: StatusPill(
                  order.label,
                  warning: _exception(order.status),
                ),
              ),
              const Spacer(),
              Label(money(order.paid), weight: FontWeight.w800),
            ],
          ),
          const SizedBox(height: 16),
          Label(
            'Order #${order.number} · ${order.quantity} ${order.quantity == 1 ? 'item' : 'items'}',
            size: 12,
            color: muted,
          ),
          if (order.items.isNotEmpty) ...[
            const SizedBox(height: 16),
            ItemRow(order.items.first),
          ],
          if (order.items.length > 1) ...[
            const SizedBox(height: 16),
            Label(
              '+ ${order.items.length - 1} more ${order.items.length == 2 ? 'item' : 'items'}',
              size: 12,
              color: muted,
            ),
          ],
          if (order.returns.isNotEmpty) ...[
            const SizedBox(height: 12),
            StatusPill(order.returns.last.label),
          ],
          const SizedBox(height: 16),
          const Divider(height: 1, color: lineColor),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => _open(order),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 8),
              minimumSize: const Size(0, 44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Label(
                    order.isDelivered ? 'View details' : 'View order',
                    color: green,
                    weight: FontWeight.w800,
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: muted),
              ],
            ),
          ),
          if (order.canRequestReturn) ...[
            const SizedBox(height: 6),
            wideButton(
              'Return or exchange',
              () => _open(order, returnFlow: true),
              secondary: true,
            ),
          ],
        ],
      ),
    ),
  );
}

bool _exception(String status) => const {
  'CANCELLED',
  'DELIVERY_EXCEPTION',
  'RETURNED',
  'FAILED',
}.contains(status);

class OrderDetailScreen extends StatefulWidget {
  const OrderDetailScreen({
    super.key,
    required this.repository,
    required this.id,
    this.seed,
  });
  final CommerceRepository repository;
  final String id;
  final OrderSummary? seed;
  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen>
    with WidgetsBindingObserver {
  final _scroll = ScrollController();
  OrderDetails? _data;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        (ModalRoute.of(context)?.isCurrent ?? false)) {
      _load();
    }
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = await widget.repository.order(widget.id);
      if (mounted) setState(() => _data = data);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = messageFor(
            error,
            'Couldn’t refresh the tracking details.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final order = data?.order ?? widget.seed;
    return ShopPage(
      title: 'Order details',
      busy: _busy,
      refresh: _load,
      actions: [
        IconButton(
          tooltip: 'Order support',
          onPressed: () {
            final singleLine =
                order != null && order.items.length == 1
                    ? order.items.first
                    : null;
            final safePartner = order == null || order.isMultiPartner
                ? null
                : (order.partnerId ?? singleLine?.partnerId);
            CustomerSupportNavigator.openWithContext(
              context,
              surface: SupportEntrySurface.orderDetails,
              initialScreen: CareScreen.orderHelp,
              entryContext: CareContext(
                entityType: 'ORDER',
                entityId: order?.id ?? widget.id,
                label: order != null
                    ? 'Order #${order.number}'
                    : 'Order ${widget.id}',
                status: order?.status,
                partnerId: safePartner,
                lineId: singleLine?.id,
                metadata: {
                  'order_id': order?.id ?? widget.id,
                  if (singleLine != null) 'order_line_id': singleLine.id,
                  if (singleLine?.productId != null)
                    'product_id': singleLine!.productId,
                  if (singleLine?.skuId != null) 'sku_id': singleLine!.skuId,
                  if (singleLine?.brandId != null)
                    'brand_id': singleLine!.brandId,
                  if (singleLine?.brandName != null)
                    'brand_name': singleLine!.brandName,
                  if (safePartner != null) 'partner_id': safePartner,
                  if (order?.paymentId != null) 'payment_id': order!.paymentId,
                },
              ),
            );
          },
          icon: const Icon(Icons.help_outline_rounded, color: green),
        ),
        IconButton(
          tooltip: 'Refresh tracking',
          onPressed: _busy ? null : _load,
          icon: const Icon(Icons.refresh_rounded, color: green),
        ),
      ],
      body: ListView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          if (order != null)
            Panel(
              color: mint,
              border: false,
              child: Row(
                children: [
                  const Icon(
                    Icons.local_shipping_outlined,
                    size: 30,
                    color: green,
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Label(
                          order.label,
                          color: green,
                          size: 19,
                          weight: FontWeight.w800,
                        ),
                        const SizedBox(height: 4),
                        Label(
                          'Order #${order.number} · ${displayTime(order.placedAt)}',
                          color: muted,
                          size: 12,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Failure(_error!, _load),
          ],
          const SizedBox(height: 18),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Label('Track order', size: 17, weight: FontWeight.w800),
                const SizedBox(height: 14),
                if (data == null || data.timeline.isEmpty)
                  Label(
                    _busy
                        ? 'Loading tracking…'
                        : 'Tracking updates will appear here.',
                    size: 13,
                    color: muted,
                  )
                else ...[
                  Timeline(data.timeline),
                  Label(
                    'Updated ${displayTime(data.updatedAt)}',
                    color: muted,
                    size: 11,
                  ),
                ],
              ],
            ),
          ),
          if (data != null) ...[
            for (final shipment in data.shipments) ...[
              const SizedBox(height: 12),
              ShipmentPanel(shipment),
            ],
            if (data.deliveryAddress != null || data.paymentLabel != null) ...[
              const SizedBox(height: 18),
              Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (data.deliveryAddress != null) ...[
                      const Label('Delivery address', weight: FontWeight.w800),
                      Label(data.deliveryAddress!, color: muted),
                      const SizedBox(height: 10),
                    ],
                    if (data.paymentLabel != null)
                      Label('Paid using ${data.paymentLabel}', color: muted),
                  ],
                ),
              ),
            ],
          ],
          if (order != null) ...[
            const SizedBox(height: 18),
            OrderItems(order),
            for (final request in order.returns) ...[
              const SizedBox(height: 12),
              Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    StatusPill(request.label),
                    const SizedBox(height: 6),
                    Label(
                      'Return reference #${request.reference}',
                      weight: FontWeight.w700,
                    ),
                    if (request.message != null)
                      Label(request.message!, color: muted),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () {
                  final singleLine =
                      order.items.length == 1 ? order.items.first : null;
                  final safePartner = order.isMultiPartner
                      ? null
                      : (order.partnerId ?? singleLine?.partnerId);
                  CustomerSupportNavigator.openWithContext(
                    context,
                    surface: SupportEntrySurface.orderDetails,
                    initialScreen: CareScreen.orderHelp,
                    entryContext: CareContext(
                      entityType: 'ORDER',
                      entityId: order.id,
                      label: 'Order #${order.number}',
                      status: order.status,
                      partnerId: safePartner,
                      lineId: singleLine?.id,
                      metadata: {
                        'order_id': order.id,
                        if (singleLine != null) 'order_line_id': singleLine.id,
                        if (singleLine?.productId != null)
                          'product_id': singleLine!.productId,
                        if (singleLine?.skuId != null)
                          'sku_id': singleLine!.skuId,
                        if (singleLine?.brandId != null)
                          'brand_id': singleLine!.brandId,
                        if (singleLine?.brandName != null)
                          'brand_name': singleLine!.brandName,
                        if (safePartner != null) 'partner_id': safePartner,
                        if (order.paymentId != null)
                          'payment_id': order.paymentId,
                      },
                    ),
                  );
                },
                icon: const Icon(Icons.support_agent_rounded, color: green),
                label: Text(
                  order.active
                      ? 'Need help, tracking or cancellation?'
                      : 'Need help with this order or payment?',
                ),
              ),
            ),
          ],
        ],
      ),
      footer: order?.canRequestReturn == true
          ? wideButton('Return or exchange', () async {
              await shopPush(
                context,
                ReturnScreen(repository: widget.repository, order: order!),
              );
              if (mounted) await _load();
            }, secondary: true)
          : null,
    );
  }
}

class ShipmentPanel extends StatelessWidget {
  const ShipmentPanel(this.shipment, {super.key});
  final Shipment shipment;
  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Label(shipment.label, size: 16, weight: FontWeight.w800),
        Label(shipment.itemSummary, color: muted, size: 12),
        if (shipment.eta != null) ...[
          const SizedBox(height: 8),
          Label(shipment.eta!, color: green, weight: FontWeight.w700),
        ],
        if (shipment.exception != null) ...[
          const SizedBox(height: 8),
          StatusPill(shipment.exception!, warning: true),
        ],
        if (shipment.carrier != null)
          Label(shipment.carrier!, color: muted, size: 12),
        if (shipment.trackingNumber != null)
          TextButton.icon(
            icon: const Icon(Icons.copy_rounded, size: 15),
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              await Clipboard.setData(
                ClipboardData(text: shipment.trackingNumber!),
              );
              messenger.showSnackBar(
                const SnackBar(content: Text('Tracking number copied')),
              );
            },
            label: Text(
              shipment.trackingNumber!,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        if (shipment.timeline.isNotEmpty) ...[
          const SizedBox(height: 12),
          Timeline(shipment.timeline),
        ],
      ],
    ),
  );
}

class Timeline extends StatelessWidget {
  const Timeline(this.steps, {super.key});
  final List<OrderStep> steps;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (var i = 0; i < steps.length; i++)
        _TimelineRow(steps[i], last: i == steps.length - 1),
    ],
  );
}

class _TimelineRow extends StatelessWidget {
  const _TimelineRow(this.step, {required this.last});
  final OrderStep step;
  final bool last;
  @override
  Widget build(BuildContext context) {
    final (color, background, icon, semantic) = switch (step.state) {
      TrackingStepState.completed => (
        green,
        mint,
        Icons.check_rounded,
        'Completed',
      ),
      TrackingStepState.current => (
        Colors.white,
        green,
        Icons.circle,
        'Current',
      ),
      TrackingStepState.upcoming => (
        muted,
        surface,
        Icons.circle_outlined,
        'Upcoming',
      ),
      TrackingStepState.exception => (
        gold,
        paleGold,
        Icons.priority_high_rounded,
        'Attention',
      ),
    };
    return Semantics(
      label: '$semantic · ${step.title}',
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 28,
              child: Column(
                children: [
                  Container(
                    width: 25,
                    height: 25,
                    decoration: BoxDecoration(
                      color: background,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      icon,
                      size: step.state == TrackingStepState.current ? 8 : 15,
                      color: color,
                    ),
                  ),
                  if (!last)
                    Expanded(
                      child: VerticalDivider(
                        width: 2,
                        thickness: 2,
                        color: step.state == TrackingStepState.completed
                            ? const Color(0xffa2cdb4)
                            : lineColor,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(top: 2, bottom: last ? 12 : 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Label(
                      step.title,
                      color: step.state == TrackingStepState.upcoming
                          ? muted
                          : ink,
                      weight: FontWeight.w800,
                    ),
                    if (step.at != null)
                      Label(displayTime(step.at!), size: 11, color: muted),
                    if (step.subtitle != null)
                      Label(step.subtitle!, size: 12, color: muted),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
