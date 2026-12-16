import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/commerce_models.dart';
import '../../providers/commerce_provider.dart';
import '../widgets/commerce_format.dart';
import '../widgets/commerce_ui.dart';
import 'cart_screen.dart';
import 'order_screens.dart';
import 'product_screen.dart';

/// Full Commerce Shop entry screen (Catalog, Cart, Orders, Checkout, Delivery Address).
/// Uses [commerceControllerProvider] and [deliveryAddressProvider].
class CommerceShopScreen extends ConsumerStatefulWidget {
  const CommerceShopScreen({
    super.key,
    this.onChallenge,
    this.title,
    this.productIds,
  });

  final void Function(ChallengeLink challenge)? onChallenge;
  final String? title;
  final List<String>? productIds;

  @override
  ConsumerState<CommerceShopScreen> createState() => _CommerceShopScreenState();
}

class _CommerceShopScreenState extends ConsumerState<CommerceShopScreen> {
  String _search = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctrl = ref.read(commerceControllerProvider);
      if (widget.productIds != null || ctrl.products == null) {
        ctrl.loadCatalog();
      }
    });
  }

  void _openCart() {
    shopPush(
      context,
      HealthTribeCart(
        onContinueShopping: () => Navigator.of(context).popUntil((r) => r.isFirst),
        onCheckoutSession: _openCheckout,
      ),
    );
  }

  void _openHistory() {
    final repo = ref.read(commerceRepositoryProvider);
    shopPush(
      context,
      OrderHistoryScreen(
        repository: repo,
        shop: () => Navigator.of(context).popUntil((r) => r.isFirst),
      ),
    );
  }

  void _openProduct(String id) {
    shopPush(
      context,
      ProductScreen(
        id: id,
        openCart: _openCart,
        openChallenge: _openChallenge,
        openShop: () => Navigator.of(context).popUntil((r) => r.isFirst),
      ),
    );
  }

  void _openCheckout(CheckoutSession session) {
    final repo = ref.read(commerceRepositoryProvider);
    shopPush(
      context,
      CheckoutScreen(
        initial: session,
        openHistory: () {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(
              builder: (_) => OrderHistoryScreen(
                repository: repo,
                shop: () => Navigator.of(context).popUntil((r) => r.isFirst),
              ),
            ),
          );
        },
        openOrder: (order) => shopPush(
          context,
          OrderDetailScreen(
            repository: repo,
            id: order.id,
            seed: order,
          ),
        ),
        shop: () => Navigator.of(context).popUntil((r) => r.isFirst),
      ),
    );
  }

  void _openChallenge(ChallengeLink challenge) {
    if (widget.onChallenge != null) {
      widget.onChallenge!(challenge);
      return;
    }
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(challenge.title),
        content: Text(challenge.description),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(commerceControllerProvider);
    final allowedIds = widget.productIds?.toSet();
    final items = (controller.products ?? <Product>[])
        .where((item) => allowedIds == null || allowedIds.contains(item.id))
        .where(
          (item) =>
              '${item.title} ${item.brand} ${item.listings.map((l) => l.variant).join(' ')}'
                  .toLowerCase()
                  .contains(_search.trim().toLowerCase()),
        )
        .toList();

    return ShopPage(
      title: (widget.title != null && widget.title!.trim().isNotEmpty)
          ? widget.title!.trim()
          : 'Health Tribe Shop',
      busy: controller.catalogBusy,
      actions: [
        IconButton(
          tooltip: 'Order history',
          onPressed: _openHistory,
          icon: const Icon(
            Icons.receipt_long_outlined,
            size: 22,
            color: green,
          ),
        ),
        IconButton(
          tooltip: 'Your cart',
          onPressed: _openCart,
          icon: Badge(
            isLabelVisible: (controller.quote?.itemCount ?? 0) > 0,
            label: Text('${controller.quote?.itemCount ?? 0}'),
            backgroundColor: green,
            child: const Icon(
              Icons.shopping_bag_outlined,
              size: 22,
              color: green,
            ),
          ),
        ),
      ],
      body: shopList([
        TextField(
          onChanged: (value) => setState(() => _search = value),
          decoration: InputDecoration(
            hintText: 'Search products',
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
            prefixIcon: const Icon(Icons.search_outlined, size: 20),
            prefixIconConstraints: const BoxConstraints(minWidth: 37),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(26),
              borderSide: const BorderSide(color: lineColor),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(26),
              borderSide: const BorderSide(color: lineColor),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(26),
              borderSide: const BorderSide(color: green, width: 1.5),
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (controller.catalogError != null)
          Failure(controller.catalogError!, controller.loadCatalog),
        if (items.isEmpty &&
            !controller.catalogBusy &&
            controller.catalogError == null)
          const Label('No products found.', color: muted),
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Panel(
              padding: EdgeInsets.zero,
              child: ListTile(
                key: ValueKey('shop-product-${item.id}'),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(17),
                ),
                leading: Container(
                  width: 46,
                  height: 48,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: mint,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: ShopImage(item.images.firstOrNull, fit: BoxFit.contain),
                ),
                title: Label(item.title, weight: FontWeight.w800),
                subtitle: Label(
                  item.listings.isEmpty
                      ? item.brand
                      : '${item.brand} · From ${money(item.listings.map((l) => l.price).reduce((a, b) => a < b ? a : b))}',
                  color: muted,
                  size: 12,
                ),
                trailing: const Icon(Icons.chevron_right_rounded, color: green),
                onTap: () => _openProduct(item.id),
              ),
            ),
          ),
      ]),
    );
  }
}
