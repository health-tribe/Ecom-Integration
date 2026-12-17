import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/commerce_models.dart';
import '../../providers/commerce_provider.dart';
import '../commerce_routes.dart';
import '../theme/product_discover_theme.dart';
import '../widgets/product_discover_cards.dart';
import '../widgets/product_discover_helpers.dart';

/// Approved Figma screen family (`12190:4294`, `12186:4295`..`12186:4841`, `12216:4302`..`12216:5359`):
/// Left category rail + top `Type / Brand / Tags / Sort` bar + `<N> products found` +
/// 2-column grid + empty/error states + floating `Build your cart / Cart N` dock.
class ProductCategoryListingScreen extends ConsumerStatefulWidget {
  const ProductCategoryListingScreen({
    super.key,
    this.initialCategory,
    this.initialBrand,
    this.initialQuery,
    this.collectionKey,
    this.productIds,
    this.title,
    this.onReturnToSupport,
  });

  final String? initialCategory;
  final String? initialBrand;
  final String? initialQuery;
  final String? collectionKey;
  final List<String>? productIds;
  final String? title;
  final VoidCallback? onReturnToSupport;

  @override
  ConsumerState<ProductCategoryListingScreen> createState() =>
      _ProductCategoryListingScreenState();
}

class _ProductCategoryListingScreenState
    extends ConsumerState<ProductCategoryListingScreen> {
  static const String _allKey = 'All categories';

  late String _selectedCategory;
  String? _selectedType;
  String? _selectedBrand;
  String? _selectedTag;
  ProductSortOption _sortOption = ProductSortOption.recommended;
  late String _searchQuery;
  bool _showSearch = false;
  late final TextEditingController _searchCtrl;
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _selectedCategory = (widget.initialCategory ?? '').trim().isEmpty
        ? _allKey
        : widget.initialCategory!.trim();
    _selectedBrand = widget.initialBrand?.trim().isEmpty == true
        ? null
        : widget.initialBrand?.trim();
    _searchQuery = widget.initialQuery?.trim() ?? '';
    _searchCtrl = TextEditingController(text: _searchQuery);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctrl = ref.read(commerceControllerProvider);
      if (ctrl.products == null && !ctrl.catalogBusy) {
        ctrl.loadCatalog(
          query: _searchQuery,
          brandId: CatalogFacetHelper.resolveBrandId(
            ctrl.facetBrands,
            _selectedBrand,
          ),
          categoryId: _selectedCategory == _allKey
              ? null
              : CatalogFacetHelper.resolveCategoryId(
                  ctrl.facetCategories,
                  _selectedCategory,
                ),
        );
      } else if (_hasRemoteFilterScope) {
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

  bool get _hasRemoteFilterScope =>
      _searchQuery.isNotEmpty ||
      _selectedBrand != null ||
      _selectedCategory != _allKey;

  void _syncBackendCatalog({bool immediate = false, bool forceRefresh = false}) {
    _searchDebounce?.cancel();
    Future<void> dispatch() async {
      if (!mounted) return;
      final ctrl = ref.read(commerceControllerProvider);
      final canonicalCat = _selectedCategory == _allKey
          ? null
          : CatalogFacetHelper.resolveCategoryId(
              ctrl.facetCategories,
              _selectedCategory,
            );
      final canonicalBrand = CatalogFacetHelper.resolveBrandId(
        ctrl.facetBrands,
        _selectedBrand,
      );
      await ctrl.loadCatalog(
        query: _searchQuery,
        brandId: canonicalBrand,
        categoryId: canonicalCat,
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
      _selectedType = null;
      _selectedBrand = null;
      _selectedTag = null;
      _sortOption = ProductSortOption.recommended;
      _searchQuery = '';
      _searchCtrl.clear();
    });
    _syncBackendCatalog(immediate: true, forceRefresh: true);
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(commerceControllerProvider);
    final rawProducts = controller.products ?? const <Product>[];

    // Optional scoped productIds (e.g., campaign collection) or popular/featured collection
    final scopedProducts = rawProducts.where((p) {
      if (widget.productIds != null &&
          widget.productIds!.isNotEmpty &&
          !widget.productIds!.contains(p.id)) {
        return false;
      }
      if (widget.collectionKey == 'popular' &&
          !p.isPopular &&
          rawProducts.any((item) => item.isPopular)) {
        return false;
      }
      if (widget.collectionKey == 'featured' &&
          !p.isFeatured &&
          rawProducts.any((item) => item.isFeatured)) {
        return false;
      }
      return true;
    }).toList(growable: false);

    final facetPool = controller.unfilteredProducts;
    final categories = controller.facetCategories;
    // Ensure explicitly requested category appears in the rail even if empty (0 products -> approved empty state)
    final railCategories = <CatalogCategory>[
      const CatalogCategory(id: _allKey, name: _allKey),
      ...categories,
      if (_selectedCategory != _allKey &&
          !categories.any(
            (c) =>
                c.name.toLowerCase() == _selectedCategory.toLowerCase() ||
                (c.code ?? '').toLowerCase() == _selectedCategory.toLowerCase(),
          ))
        CatalogCategory(id: _selectedCategory, name: _selectedCategory),
    ];

    final availableTypes = ProductDiscoverHelpers.distinctTypes(
      facetPool.isNotEmpty ? facetPool : scopedProducts,
    );
    final availableBrands = controller.facetBrands;
    final availableTags = ProductDiscoverHelpers.distinctTags(
      facetPool.isNotEmpty ? facetPool : scopedProducts,
    );

    final filtered = ProductDiscoverHelpers.filterAndSortProducts(
      scopedProducts,
      query: _searchQuery,
      category: _selectedCategory == _allKey ? null : _selectedCategory,
      brand: _selectedBrand,
      typeFilter: _selectedType,
      tagOrFormat: _selectedTag,
      sortOption: _sortOption,
    );

    final activeCat = railCategories.firstWhere(
      (c) =>
          c.name.toLowerCase() == _selectedCategory.toLowerCase() ||
          (c.code ?? '').toLowerCase() == _selectedCategory.toLowerCase(),
      orElse: () => railCategories.first,
    );

    final hasFilters = _selectedType != null ||
        _selectedBrand != null ||
        _selectedTag != null ||
        _searchQuery.isNotEmpty ||
        _sortOption != ProductSortOption.recommended;

    final headerTitle = widget.title ??
        (_selectedCategory == _allKey ? 'All categories' : activeCat.name);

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
              _buildHeader(context, headerTitle),
              if (widget.onReturnToSupport != null)
                ReturnToCareBanner(onReturn: widget.onReturnToSupport!),
              if (_showSearch) _buildSearchField(),
              if (controller.catalogBusy && rawProducts.isNotEmpty)
                const LinearProgressIndicator(
                  minHeight: 2,
                  color: ProductDiscoverTheme.primary400,
                  backgroundColor: ProductDiscoverTheme.primaryAlpha10,
                ),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildLeftCategoryRail(railCategories),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildTopFiltersBar(
                          types: availableTypes,
                          brands: availableBrands,
                          tags: availableTags,
                          hasFilters: hasFilters,
                        ),
                        Container(
                          height: 40,
                          color: ProductDiscoverTheme.neutral100,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '${filtered.length} ${filtered.length == 1 ? 'product' : 'products'} found',
                            style: ProductDiscoverTheme.body1(
                              color: ProductDiscoverTheme.neutral800,
                            ).copyWith(fontSize: 14),
                          ),
                        ),
                        Expanded(
                          child: _buildRightResultsBody(
                            controller: controller,
                            rawProducts: rawProducts,
                            filtered: filtered,
                            activeCat: activeCat,
                            hasFilters: hasFilters,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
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

  Widget _buildHeader(BuildContext context, String title) {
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
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ProductDiscoverTheme.titleScreen(),
            ),
          ),
          IconButton(
            tooltip: 'Search category',
            onPressed: () => setState(() => _showSearch = !_showSearch),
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

  Widget _buildSearchField() {
    return Container(
      color: ProductDiscoverTheme.neutral100,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: TextField(
        controller: _searchCtrl,
        onChanged: (v) {
          setState(() => _searchQuery = v.trim());
          _syncBackendCatalog();
        },
        onSubmitted: (_) => _syncBackendCatalog(immediate: true),
        style: ProductDiscoverTheme.body1(color: ProductDiscoverTheme.inkBlack),
        decoration: InputDecoration(
          hintText: 'Search products in catalogue',
          hintStyle: ProductDiscoverTheme.body1(),
          prefixIcon: const Icon(Icons.search_rounded, size: 18),
          suffixIcon: _searchQuery.isEmpty
              ? null
              : IconButton(
                  onPressed: () {
                    setState(() {
                      _searchQuery = '';
                      _searchCtrl.clear();
                    });
                    _syncBackendCatalog(immediate: true);
                  },
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 10),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(
              color: ProductDiscoverTheme.lineGrey100,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLeftCategoryRail(List<CatalogCategory> categories) {
    return Container(
      width: 84,
      decoration: const BoxDecoration(
        color: ProductDiscoverTheme.neutral100,
        border: Border(
          right: BorderSide(color: ProductDiscoverTheme.neutral200),
        ),
      ),
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        itemCount: categories.length,
        separatorBuilder: (_, __) => const SizedBox(height: 4),
        itemBuilder: (_, index) {
          final cat = categories[index];
          final isSelected =
              _selectedCategory.toLowerCase() == cat.name.toLowerCase() ||
              (cat.code != null &&
                  _selectedCategory.toLowerCase() == cat.code!.toLowerCase());
          return InkWell(
            onTap: () {
              setState(() {
                _selectedCategory = cat.name;
                _selectedType = null;
              });
              _syncBackendCatalog(immediate: true);
            },
            borderRadius: BorderRadius.circular(12),
            child: Container(
              height: 86,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              decoration: BoxDecoration(
                color: isSelected
                    ? ProductDiscoverTheme.primaryAlpha10
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (cat.name == _allKey)
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: ProductDiscoverTheme.primaryAlpha10,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.grid_view_rounded,
                        size: 20,
                        color: ProductDiscoverTheme.primary500,
                      ),
                    )
                  else
                    SizedBox(
                      width: 38,
                      height: 38,
                      child: ProductDiscoverImage(
                        imageUrl: cat.imageUrl,
                        fallbackAsset:
                            ProductDiscoverTheme.categoryFallbackAsset(
                          cat.code ?? cat.name,
                          smallThumb: true,
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  const SizedBox(height: 4),
                  Expanded(
                    child: Center(
                      child: Text(
                        cat.name,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: isSelected
                            ? ProductDiscoverTheme.captionChip().copyWith(
                                fontSize: 11,
                                height: 1.15,
                              )
                            : ProductDiscoverTheme.body2().copyWith(
                                fontSize: 11,
                                height: 1.15,
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTopFiltersBar({
    required List<String> types,
    required List<CatalogBrand> brands,
    required List<String> tags,
    required bool hasFilters,
  }) {
    return Container(
      height: 56,
      decoration: const BoxDecoration(
        color: ProductDiscoverTheme.neutral100,
        border: Border(
          bottom: BorderSide(color: ProductDiscoverTheme.neutral200),
        ),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        children: [
          _railFilterButton(
            label: _selectedType ?? 'Type',
            active: _selectedType != null,
            onTap: () => _pickType(types),
          ),
          const SizedBox(width: 8),
          _railFilterButton(
            label: _selectedBrand ?? 'Brand',
            active: _selectedBrand != null,
            onTap: () => _pickBrand(brands),
          ),
          const SizedBox(width: 8),
          _railFilterButton(
            label: _selectedTag ?? 'Tags',
            active: _selectedTag != null,
            onTap: () => _pickTag(tags),
          ),
          const SizedBox(width: 8),
          _railFilterButton(
            label: _sortOption == ProductSortOption.recommended
                ? 'Sort'
                : _sortOption.label,
            active: _sortOption != ProductSortOption.recommended,
            onTap: _pickSort,
          ),
          if (hasFilters) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: _clearFilters,
              child: Text(
                'Clear',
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

  Widget _railFilterButton({
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: active
              ? ProductDiscoverTheme.primaryAlpha10
              : ProductDiscoverTheme.neutral100,
          borderRadius: BorderRadius.circular(8),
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
              style: ProductDiscoverTheme.body1Bold(
                color: active
                    ? ProductDiscoverTheme.primary500
                    : ProductDiscoverTheme.inkBlack,
              ),
            ),
            const SizedBox(width: 5),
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

  Widget _buildRightResultsBody({
    required CommerceController controller,
    required List<Product> rawProducts,
    required List<Product> filtered,
    required CatalogCategory activeCat,
    required bool hasFilters,
  }) {
    if (controller.catalogBusy && rawProducts.isEmpty) {
      return const Center(
        child: CircularProgressIndicator(color: ProductDiscoverTheme.primary400),
      );
    }
    if (controller.catalogError != null && rawProducts.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Center(
          child: ProductDiscoveryErrorState(
            message: controller.catalogError!,
            onRetry: () => _syncBackendCatalog(
              immediate: true,
              forceRefresh: true,
            ),
          ),
        ),
      );
    }
    if (filtered.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        child: SingleChildScrollView(
          child: ProductDiscoveryEmptyState(
            categoryImageUrl: activeCat.imageUrl,
            categoryFallbackAsset: ProductDiscoverTheme.categoryFallbackAsset(
              activeCat.code ?? activeCat.name,
            ),
            onReset: hasFilters
                ? _clearFilters
                : (_selectedCategory != _allKey
                      ? () {
                          setState(() => _selectedCategory = _allKey);
                          _syncBackendCatalog(immediate: true, forceRefresh: true);
                        }
                      : null),
            resetLabel:
                hasFilters ? 'Clear filters' : 'Browse all categories',
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cardWidth = (constraints.maxWidth - 32) / 2;
        final extent = cardWidth + 146;
        return RefreshIndicator(
          color: ProductDiscoverTheme.primary400,
          onRefresh: () async => _syncBackendCatalog(
            immediate: true,
            forceRefresh: true,
          ),
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 8,
              mainAxisSpacing: 18,
              mainAxisExtent: extent,
            ),
            itemCount: filtered.length,
            itemBuilder: (_, index) {
              final product = filtered[index];
              final cartQty = ProductDiscoverHelpers.cartQuantityForProduct(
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
                onToggleFavorite: () => controller.toggleFavorite(product.id),
                onQuickAdd: () => ProductDiscoverHelpers.adjustCartQuantity(
                  context,
                  controller,
                  product,
                  delta: 1,
                ),
                onDecrement: () => ProductDiscoverHelpers.adjustCartQuantity(
                  context,
                  controller,
                  product,
                  delta: -1,
                ),
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _pickType(List<String> types) async {
    final picked = await ProductDiscoverHelpers.showFilterOptionSheet<String>(
      context,
      title: 'Type',
      selectedValue: _selectedType ?? 'All types',
      options: [
        (label: 'All types', value: 'All types'),
        for (final t in types) (label: t, value: t),
      ],
    );
    if (picked == null) return;
    setState(() => _selectedType = picked == 'All types' ? null : picked);
  }

  Future<void> _pickBrand(List<CatalogBrand> brands) async {
    final picked = await ProductDiscoverHelpers.showFilterOptionSheet<String>(
      context,
      title: 'Brand',
      selectedValue: _selectedBrand ?? 'All brands',
      options: [
        (label: 'All brands', value: 'All brands'),
        for (final b in brands)
          (label: '${b.name} (${b.itemCount})', value: b.name),
      ],
    );
    if (picked == null) return;
    setState(() => _selectedBrand = picked == 'All brands' ? null : picked);
    _syncBackendCatalog(immediate: true);
  }

  Future<void> _pickTag(List<String> tags) async {
    final picked = await ProductDiscoverHelpers.showFilterOptionSheet<String>(
      context,
      title: 'Tags & Format',
      selectedValue: _selectedTag ?? 'All tags',
      options: [
        (label: 'All tags', value: 'All tags'),
        for (final t in tags) (label: t, value: t),
      ],
    );
    if (picked == null) return;
    setState(() => _selectedTag = picked == 'All tags' ? null : picked);
  }

  Future<void> _pickSort() async {
    final picked =
        await ProductDiscoverHelpers.showFilterOptionSheet<ProductSortOption>(
      context,
      title: 'Sort products',
      selectedValue: _sortOption,
      options: [
        for (final s in ProductSortOption.values) (label: s.label, value: s),
      ],
    );
    if (picked == null) return;
    setState(() => _sortOption = picked);
  }
}
