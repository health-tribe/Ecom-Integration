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
    this.initialQuery,
    this.initialBrand,
    this.initialCategory,
    this.onReturnToSupport,
  });

  final void Function(ChallengeLink challenge)? onChallenge;
  final String? title;
  final List<String>? productIds;
  final String? initialQuery;
  final String? initialBrand;
  final String? initialCategory;
  final VoidCallback? onReturnToSupport;

  @override
  ConsumerState<CommerceShopScreen> createState() => _CommerceShopScreenState();
}

class _CommerceShopScreenState extends ConsumerState<CommerceShopScreen> {
  late String _search;
  late String? _brandFilter;
  late String? _categoryFilter;
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _search = (widget.initialQuery ?? '').trim();
    _brandFilter = (widget.initialBrand?.trim().isEmpty ?? true)
        ? null
        : widget.initialBrand!.trim();
    _categoryFilter = (widget.initialCategory?.trim().isEmpty ?? true)
        ? null
        : widget.initialCategory!.trim();
    _searchController = TextEditingController(text: _search);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctrl = ref.read(commerceControllerProvider);
      final hasInitialDiscoveryFilter =
          _search.isNotEmpty || _brandFilter != null || _categoryFilter != null;
      if (widget.productIds != null ||
          ctrl.products == null ||
          hasInitialDiscoveryFilter) {
        final backendQuery = _search.isNotEmpty
            ? _search
            : (_brandFilter ?? _categoryFilter);
        ctrl.loadCatalog(query: backendQuery);
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _clearDiscoveryFilters() {
    setState(() {
      _search = '';
      _brandFilter = null;
      _categoryFilter = null;
      _searchController.clear();
    });
    ref.read(commerceControllerProvider).loadCatalog();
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
    final q = _search.trim().toLowerCase();
    final bf = _brandFilter?.trim().toLowerCase();
    final cf = _categoryFilter?.trim().toLowerCase();
    final items = (controller.products ?? <Product>[])
        .where((item) => allowedIds == null || allowedIds.contains(item.id))
        .where((item) {
          final haystack =
              '${item.title} ${item.brand} ${item.listings.map((l) => l.variant).join(' ')} ${item.sections.values.join(' ')}'
                  .toLowerCase();
          if (q.isNotEmpty && !haystack.contains(q)) return false;
          if (bf != null && bf.isNotEmpty && !item.brand.toLowerCase().contains(bf)) {
            return false;
          }
          if (cf != null && cf.isNotEmpty && !haystack.contains(cf)) {
            return false;
          }
          return true;
        })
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
          controller: _searchController,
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
            controller.catalogError == null) ...[
          const Label('No products found.', color: muted),
          if (_search.isNotEmpty || _brandFilter != null || _categoryFilter != null) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _clearDiscoveryFilters,
              child: const Text('Show all products'),
            ),
          ],
          if (widget.onReturnToSupport != null) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: widget.onReturnToSupport,
              child: const Text('Ask Customer Care'),
            ),
          ],
        ],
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
