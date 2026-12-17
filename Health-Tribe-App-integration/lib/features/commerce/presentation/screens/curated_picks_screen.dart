import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/commerce_models.dart';
import '../../providers/commerce_provider.dart';
import '../commerce_routes.dart';
import '../theme/product_discover_theme.dart';
import '../widgets/product_discover_cards.dart';
import '../widgets/product_discover_helpers.dart';

/// Approved Figma screen `12180:4294` ("Curated Picks · All products").
class CuratedPicksScreen extends ConsumerStatefulWidget {
  const CuratedPicksScreen({
    super.key,
    this.initialCategory,
    this.initialFavoritesOnly = false,
    this.onReturnToSupport,
  });

  final String? initialCategory;
  final bool initialFavoritesOnly;
  final VoidCallback? onReturnToSupport;

  @override
  ConsumerState<CuratedPicksScreen> createState() => _CuratedPicksScreenState();
}

class _CuratedPicksScreenState extends ConsumerState<CuratedPicksScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  late String _selectedCategory;
  String? _selectedType;
  String? _selectedFormat;
  ProductSortOption _sortOption = ProductSortOption.recommended;
  bool _favoritesOnly = false;
  bool _showSearch = false;
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _selectedCategory = widget.initialCategory ?? 'Top picks';
    _favoritesOnly = widget.initialFavoritesOnly;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctrl = ref.read(commerceControllerProvider);
      if (ctrl.products == null && !ctrl.catalogBusy) {
        ctrl.loadCatalog(
          categoryId: CatalogFacetHelper.resolveCategoryId(
            ctrl.facetCategories,
            _selectedCategory,
          ),
        );
      } else if (_selectedCategory != 'Top picks') {
        _syncBackendCatalog(immediate: true);
      }
      if (ctrl.quote == null && !ctrl.busy) {
        ctrl.refreshCart();
      }
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _syncBackendCatalog({bool immediate = false, bool forceRefresh = false}) {
    _searchDebounce?.cancel();
    Future<void> dispatch() async {
      if (!mounted) return;
      final ctrl = ref.read(commerceControllerProvider);
      final canonicalCategory = CatalogFacetHelper.resolveCategoryId(
        ctrl.facetCategories,
        _selectedCategory,
      );
      await ctrl.loadCatalog(
        query: _searchCtrl.text.trim(),
        categoryId: canonicalCategory,
        forceRefresh: forceRefresh,
      );
    }

    if (immediate) {
      unawaited(dispatch());
    } else {
      _searchDebounce = Timer(const Duration(milliseconds: 300), dispatch);
    }
  }

  void _clearFilters() {
    _searchDebounce?.cancel();
    setState(() {
      _selectedCategory = 'Top picks';
      _selectedType = null;
      _selectedFormat = null;
      _favoritesOnly = false;
      _sortOption = ProductSortOption.recommended;
      _searchCtrl.clear();
    });
    _syncBackendCatalog(immediate: true, forceRefresh: true);
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(commerceControllerProvider);
    final allProducts = controller.products ?? const <Product>[];
    final facetPool = controller.unfilteredProducts;
    final categories = controller.facetCategories;
    final availableTypes = ProductDiscoverHelpers.distinctTypes(
      facetPool.isNotEmpty ? facetPool : allProducts,
    );
    final availableFormats = ProductDiscoverHelpers.distinctTags(
      facetPool.isNotEmpty ? facetPool : allProducts,
    );

    final filtered = ProductDiscoverHelpers.filterAndSortProducts(
      allProducts,
      query: _searchCtrl.text,
      category: _selectedCategory,
      typeFilter: _selectedType,
      tagOrFormat: _selectedFormat,
      favoritesOnly: _favoritesOnly,
      isFavorite: controller.isFavorite,
      sortOption: _sortOption,
    );

    final hasActiveFilters = _selectedCategory != 'Top picks' ||
        _selectedType != null ||
        _selectedFormat != null ||
        _favoritesOnly ||
        _searchCtrl.text.trim().isNotEmpty ||
        _sortOption != ProductSortOption.recommended;

    final cartCount = controller.quote?.itemCount ?? 0;
    final cartPayable = controller.quote?.payablePaise ?? 0;

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && controller.hasPartialCatalogScope) {
          unawaited(controller.loadCatalog());
        }
      },
      child: Scaffold(
        backgroundColor: ProductDiscoverTheme.neutral100,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _buildHeader(context),
              if (widget.onReturnToSupport != null)
                ReturnToCareBanner(onReturn: widget.onReturnToSupport!),
              if (_showSearch) _buildInlineSearch(),
              CuratedCategoryTabStrip(
                categories: categories,
                selectedCategory: _selectedCategory,
                useLavenderSurface: false,
                onSelect: (cat) {
                  setState(() => _selectedCategory = cat.name);
                  _syncBackendCatalog(immediate: true);
                },
              ),
              _buildFilterControlsBar(
                availableTypes: availableTypes,
                availableFormats: availableFormats,
                categories: categories,
                hasActiveFilters: hasActiveFilters,
              ),
              if (controller.catalogBusy && allProducts.isNotEmpty)
                const LinearProgressIndicator(
                  minHeight: 2,
                  color: ProductDiscoverTheme.primary400,
                  backgroundColor: ProductDiscoverTheme.primaryAlpha10,
                ),
              _buildResultsSummaryRow(filtered.length, hasActiveFilters),
              Expanded(
                child: controller.catalogBusy && allProducts.isEmpty
                    ? const Center(
                        child: CircularProgressIndicator(
                          color: ProductDiscoverTheme.primary400,
                        ),
                      )
                    : controller.catalogError != null && allProducts.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(16),
                        child: Center(
                          child: ProductDiscoveryErrorState(
                            message: controller.catalogError!,
                            onRetry: () => _syncBackendCatalog(
                              immediate: true,
                              forceRefresh: true,
                            ),
                          ),
                        ),
                      )
                    : filtered.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                        child: SingleChildScrollView(
                          child: ProductDiscoveryEmptyState(
                            title: _favoritesOnly
                                ? 'No session favorites yet'
                                : 'No products listed yet',
                            subtitle: _favoritesOnly
                                ? 'Tap the heart on any product card to filter favorites in this session.'
                                : 'Try clearing a filter or exploring another category.',
                            onReset: hasActiveFilters ? _clearFilters : null,
                            resetLabel: 'Clear filters',
                          ),
                        ),
                      )
                    : RefreshIndicator(
                        color: ProductDiscoverTheme.primary400,
                        onRefresh: () => controller.loadCatalog(
                          query: _searchCtrl.text.trim(),
                          categoryId: CatalogFacetHelper.resolveCategoryId(
                            controller.facetCategories,
                            _selectedCategory,
                          ),
                          forceRefresh: true,
                        ),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final cardWidth = (constraints.maxWidth - 44) / 2;
                          final extent = cardWidth + 146;
                          return GridView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              crossAxisSpacing: 12,
                              mainAxisSpacing: 22,
                              mainAxisExtent: extent,
                            ),
                            itemCount: filtered.length,
                        itemBuilder: (_, index) {
                          final product = filtered[index];
                          final cartQty =
                              ProductDiscoverHelpers.cartQuantityForProduct(
                            controller,
                            product,
                          );
                          return ProductGridCard(
                            product: product,
                            isFavorite: controller.isFavorite(product.id),
                            cartQuantity: cartQty,
                            busy: controller.busy,
                            onTap: () => openCommerceProduct(
                              context,
                              ref,
                              product.id,
                              onReturnToSupport: widget.onReturnToSupport,
                            ),
                            onToggleFavorite: () =>
                                controller.toggleFavorite(product.id),
                            onQuickAdd: () =>
                                ProductDiscoverHelpers.adjustCartQuantity(
                                  context,
                                  controller,
                                  product,
                                  delta: 1,
                                ),
                            onDecrement: () =>
                                ProductDiscoverHelpers.adjustCartQuantity(
                                  context,
                                  controller,
                                  product,
                                  delta: -1,
                                ),
                          );
                        },
                          );
                        },
                      ),
                    ),
            ),
            FloatingCartDockBar(
              itemCount: cartCount,
              payablePaise: cartPayable,
              onOpenCart: () => openCommerceCart(context, ref),
            ),
          ],
        ),
      ),
    ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Container(
      height: 62,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
        color: ProductDiscoverTheme.neutral100,
        border: Border(
          bottom: BorderSide(color: ProductDiscoverTheme.neutral200),
        ),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const DiscoverProductSvg(
              ProductDiscoverTheme.svgBack,
              size: 24,
              fallbackIcon: Icons.arrow_back_ios_new_rounded,
            ),
          ),
          Expanded(
            child: Text(
              'Curated Picks',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ProductDiscoverTheme.titleScreen(),
            ),
          ),
          IconButton(
            tooltip: _favoritesOnly
                ? 'Show all products'
                : 'Session favorites (not synced)',
            onPressed: () => setState(() => _favoritesOnly = !_favoritesOnly),
            icon: _favoritesOnly
                ? const Icon(Icons.favorite_rounded, color: Colors.red, size: 23)
                : const DiscoverProductSvg(
                    ProductDiscoverTheme.svgHeartOutline,
                    size: 23,
                    fallbackIcon: Icons.favorite_border_rounded,
                  ),
          ),
          IconButton(
            tooltip: _showSearch ? 'Close search' : 'Search',
            onPressed: () {
              setState(() {
                _showSearch = !_showSearch;
                if (!_showSearch) {
                  _searchCtrl.clear();
                  _syncBackendCatalog(immediate: true);
                }
              });
            },
            icon: const DiscoverProductSvg(
              ProductDiscoverTheme.svgSearch,
              size: 20,
              color: ProductDiscoverTheme.inkBlack,
              fallbackIcon: Icons.search_rounded,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInlineSearch() {
    return Container(
      color: ProductDiscoverTheme.neutral100,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: TextField(
        controller: _searchCtrl,
        onChanged: (_) {
          setState(() {});
          _syncBackendCatalog();
        },
        onSubmitted: (_) => _syncBackendCatalog(immediate: true),
        autofocus: true,
        style: ProductDiscoverTheme.body1(color: ProductDiscoverTheme.inkBlack),
        decoration: InputDecoration(
          hintText: 'Search curated products or brands',
          hintStyle: ProductDiscoverTheme.body1(),
          prefixIcon: const Icon(
            Icons.search_rounded,
            size: 18,
            color: ProductDiscoverTheme.neutral800,
          ),
          suffixIcon: _searchCtrl.text.isEmpty
              ? null
              : IconButton(
                  onPressed: () {
                    setState(() => _searchCtrl.clear());
                    _syncBackendCatalog(immediate: true);
                  },
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 10,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(
              color: ProductDiscoverTheme.lineGrey100,
            ),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(
              color: ProductDiscoverTheme.lineGrey100,
            ),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(
              color: ProductDiscoverTheme.primary400,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFilterControlsBar({
    required List<String> availableTypes,
    required List<String> availableFormats,
    required List<CatalogCategory> categories,
    required bool hasActiveFilters,
  }) {
    return Container(
      height: 64,
      decoration: const BoxDecoration(
        color: ProductDiscoverTheme.neutral100,
        border: Border(
          bottom: BorderSide(color: ProductDiscoverTheme.neutral200),
        ),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        children: [
          _filterBoxButton(
            onTap: _openSortPicker,
            child: const DiscoverProductSvg(
              ProductDiscoverTheme.svgFilterSliders,
              size: 18,
              fallbackIcon: Icons.tune_rounded,
            ),
          ),
          const SizedBox(width: 8),
          _dropdownFilterChip(
            label: _selectedType ?? 'Type',
            active: _selectedType != null,
            onTap: () => _openTypePicker(availableTypes),
          ),
          const SizedBox(width: 8),
          _dropdownFilterChip(
            label: _selectedFormat ?? 'Format',
            active: _selectedFormat != null,
            onTap: () => _openFormatPicker(availableFormats),
          ),
          for (final cat in categories.take(4)) ...[
            const SizedBox(width: 8),
            _categoryPillChip(
              cat,
              active:
                  _selectedCategory.toLowerCase() == cat.name.toLowerCase(),
              onTap: () {
                setState(() {
                  _selectedCategory =
                      _selectedCategory.toLowerCase() == cat.name.toLowerCase()
                      ? 'Top picks'
                      : cat.name;
                });
                _syncBackendCatalog(immediate: true);
              },
            ),
          ],
          if (hasActiveFilters) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: _clearFilters,
              child: Text(
                'Clear filters',
                style: ProductDiscoverTheme.body1Bold(
                  color: ProductDiscoverTheme.primary500,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _filterBoxButton({
    required VoidCallback onTap,
    required Widget child,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: ProductDiscoverTheme.neutral100,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: ProductDiscoverTheme.neutral200),
        ),
        alignment: Alignment.center,
        child: child,
      ),
    );
  }

  Widget _dropdownFilterChip({
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: active
              ? ProductDiscoverTheme.primaryAlpha10
              : ProductDiscoverTheme.neutral100,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: active
                ? ProductDiscoverTheme.primary400
                : ProductDiscoverTheme.neutral200,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: ProductDiscoverTheme.body1(
                color: active
                    ? ProductDiscoverTheme.primary500
                    : ProductDiscoverTheme.inkBlack,
              ),
            ),
            const SizedBox(width: 6),
            const DiscoverProductSvg(
              ProductDiscoverTheme.svgChevronDown,
              size: 12,
              fallbackIcon: Icons.keyboard_arrow_down_rounded,
            ),
          ],
        ),
      ),
    );
  }

  Widget _categoryPillChip(
    CatalogCategory cat, {
    required bool active,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: active
              ? ProductDiscoverTheme.primaryAlpha10
              : ProductDiscoverTheme.neutral100,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: active
                ? ProductDiscoverTheme.primary400
                : ProductDiscoverTheme.neutral200,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: ProductDiscoverImage(
                imageUrl: cat.imageUrl,
                fallbackAsset: ProductDiscoverTheme.categoryFallbackAsset(
                  cat.code ?? cat.name,
                  smallThumb: true,
                ),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              cat.name,
              style: ProductDiscoverTheme.body1(
                color: active
                    ? ProductDiscoverTheme.primary500
                    : ProductDiscoverTheme.inkBlack,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResultsSummaryRow(int count, bool hasActiveFilters) {
    return Container(
      height: 40,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      alignment: Alignment.centerLeft,
      color: ProductDiscoverTheme.neutral100,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            '$count ${count == 1 ? 'product' : 'products'} found',
            style: ProductDiscoverTheme.body1(
              color: ProductDiscoverTheme.neutral800,
            ).copyWith(fontSize: 14),
          ),
          if (_sortOption != ProductSortOption.recommended)
            Text(
              _sortOption.label,
              style: ProductDiscoverTheme.body2(
                color: ProductDiscoverTheme.primary500,
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _openTypePicker(List<String> availableTypes) async {
    final picked = await ProductDiscoverHelpers.showFilterOptionSheet<String>(
      context,
      title: 'Filter by Type',
      selectedValue: _selectedType ?? 'All types',
      options: [
        (label: 'All types', value: 'All types'),
        for (final t in availableTypes) (label: t, value: t),
      ],
    );
    if (picked == null) return;
    setState(() => _selectedType = picked == 'All types' ? null : picked);
  }

  Future<void> _openFormatPicker(List<String> availableFormats) async {
    final picked = await ProductDiscoverHelpers.showFilterOptionSheet<String>(
      context,
      title: 'Filter by Format',
      selectedValue: _selectedFormat ?? 'All formats',
      options: [
        (label: 'All formats', value: 'All formats'),
        for (final f in availableFormats) (label: f, value: f),
      ],
    );
    if (picked == null) return;
    setState(() => _selectedFormat = picked == 'All formats' ? null : picked);
  }

  Future<void> _openSortPicker() async {
    final picked =
        await ProductDiscoverHelpers.showFilterOptionSheet<ProductSortOption>(
      context,
      title: 'Sort & Filter',
      selectedValue: _sortOption,
      options: [
        for (final opt in ProductSortOption.values)
          (label: opt.label, value: opt),
      ],
    );
    if (picked == null) return;
    setState(() => _sortOption = picked);
  }
}
