import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/features/offers/presentation/widgets/discover_offer_card.dart';
import 'package:health_tribe_app/features/offers/providers/offer_provider.dart';

import '../../data/models/commerce_models.dart';
import '../../providers/commerce_provider.dart';
import '../commerce_routes.dart';
import '../theme/product_discover_theme.dart';
import '../widgets/product_discover_cards.dart';
import '../widgets/product_discover_helpers.dart';

enum _HubFilterSegment { allItems, products, brands }

/// Approved Figma screen `12257:5433` & `12263:5003` ("Product catalogue · Wireframe (rebuilt)"):
/// Main Discover -> Products entry hub.
class ProductCatalogueHubScreen extends ConsumerStatefulWidget {
  const ProductCatalogueHubScreen({
    super.key,
    this.initialQuery,
    this.initialBrand,
    this.initialCategory,
    this.title,
    this.productIds,
    this.onReturnToSupport,
  });

  final String? initialQuery;
  final String? initialBrand;
  final String? initialCategory;
  final String? title;
  final List<String>? productIds;
  final VoidCallback? onReturnToSupport;

  @override
  ConsumerState<ProductCatalogueHubScreen> createState() =>
      _ProductCatalogueHubScreenState();
}

class _ProductCatalogueHubScreenState
    extends ConsumerState<ProductCatalogueHubScreen> {
  late final TextEditingController _searchCtrl;
  final FocusNode _searchFocus = FocusNode();

  _HubFilterSegment _segment = _HubFilterSegment.allItems;
  String _selectedCuratedTab = 'Top picks';
  String? _activeBrandFilter;
  String? _activeCategoryFilter;
  ProductSortOption _sortOption = ProductSortOption.recommended;
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _searchCtrl = TextEditingController(text: widget.initialQuery ?? '');
    _activeBrandFilter = widget.initialBrand?.trim().isEmpty == true
        ? null
        : widget.initialBrand?.trim();
    _activeCategoryFilter = widget.initialCategory?.trim().isEmpty == true
        ? null
        : widget.initialCategory?.trim();
    if (_activeBrandFilter != null || _activeCategoryFilter != null) {
      _segment = _HubFilterSegment.products;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctrl = ref.read(commerceControllerProvider);
      if (ctrl.products == null && !ctrl.catalogBusy) {
        ctrl.loadCatalog(
          query: _searchCtrl.text.trim(),
          brandId: _activeBrandFilter,
          categoryId: _activeCategoryFilter,
        );
      } else if (_hasRemoteSearchScope) {
        _syncBackendCatalog(immediate: true);
      }
      if (ctrl.quote == null && !ctrl.busy) {
        ctrl.refreshCart();
      }
      ref.read(offerProvider.notifier).loadOffer();
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  bool get _hasRemoteSearchScope =>
      _searchCtrl.text.trim().isNotEmpty ||
      _activeBrandFilter != null ||
      _activeCategoryFilter != null;

  void _syncBackendCatalog({bool immediate = false, bool forceRefresh = false}) {
    _searchDebounce?.cancel();
    Future<void> dispatch() async {
      if (!mounted) return;
      final ctrl = ref.read(commerceControllerProvider);
      final canonicalCat = CatalogFacetHelper.resolveCategoryId(
        ctrl.facetCategories,
        _activeCategoryFilter,
      );
      final canonicalBrand = CatalogFacetHelper.resolveBrandId(
        ctrl.facetBrands,
        _activeBrandFilter,
      );
      await ctrl.loadCatalog(
        query: _searchCtrl.text.trim(),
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

  void _clearAllFilters() {
    _searchDebounce?.cancel();
    setState(() {
      _searchCtrl.clear();
      _activeBrandFilter = null;
      _activeCategoryFilter = null;
      _sortOption = ProductSortOption.recommended;
      _segment = _HubFilterSegment.allItems;
    });
    _syncBackendCatalog(immediate: true, forceRefresh: true);
  }

  List<String> _buildSearchSuggestions(
    List<Product> products,
    List<CatalogBrand> brands,
    List<CatalogCategory> categories,
  ) {
    final q = _searchCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final suggestions = <String>{};
    for (final b in brands) {
      if (b.name.toLowerCase().contains(q)) suggestions.add(b.name);
      if (suggestions.length >= 4) break;
    }
    for (final c in categories) {
      if (c.name.toLowerCase().contains(q)) suggestions.add(c.name);
      if (suggestions.length >= 7) break;
    }
    for (final p in products) {
      if (p.title.toLowerCase().contains(q)) suggestions.add(p.title);
      if (suggestions.length >= 10) break;
    }
    return suggestions.toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(commerceControllerProvider);
    final activeProducts = controller.products ?? const <Product>[];
    final fullPool = controller.unfilteredProducts;
    final hasSearchQuery = _searchCtrl.text.trim().isNotEmpty;
    final hasSubFilter =
        _activeBrandFilter != null || _activeCategoryFilter != null;
    final isFilteredView =
        hasSearchQuery || hasSubFilter || _segment == _HubFilterSegment.products;

    final baseList = isFilteredView ? activeProducts : fullPool;
    final scopedProducts = widget.productIds != null &&
            widget.productIds!.isNotEmpty
        ? baseList
            .where((p) => widget.productIds!.contains(p.id))
            .toList(growable: false)
        : baseList;

    final categories = widget.productIds != null && widget.productIds!.isNotEmpty
        ? CatalogFacetHelper.deriveCategories(scopedProducts)
        : controller.facetCategories;
    final brands = widget.productIds != null && widget.productIds!.isNotEmpty
        ? CatalogFacetHelper.deriveBrands(scopedProducts)
        : controller.facetBrands;
    final offerState = ref.watch(offerProvider);

    final suggestions = _buildSearchSuggestions(
      fullPool.isNotEmpty ? fullPool : scopedProducts,
      brands,
      categories,
    );

    final filteredProducts = ProductDiscoverHelpers.filterAndSortProducts(
      scopedProducts,
      query: _searchCtrl.text,
      category: _activeCategoryFilter,
      brand: _activeBrandFilter,
      sortOption: _sortOption,
    );

    final cartCount = controller.quote?.itemCount ?? 0;

    return Scaffold(
      backgroundColor: ProductDiscoverTheme.neutral100,
      body: RefreshIndicator(
        color: ProductDiscoverTheme.primary400,
        onRefresh: () async {
          _syncBackendCatalog(immediate: true, forceRefresh: true);
          await ref.read(offerProvider.notifier).loadOffer(
                forceRefresh: true,
              );
        },
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (!isFilteredView &&
                _segment != _HubFilterSegment.brands &&
                !controller.catalogBusy &&
                scopedProducts.isNotEmpty)
              SliverToBoxAdapter(
                child: _buildSmoothTopWithFullSections(
                  context,
                  controller: controller,
                  products: scopedProducts,
                  categories: categories,
                  brands: brands,
                  offerState: offerState,
                  cartCount: cartCount,
                  suggestions: suggestions,
                ),
              )
            else ...[
              SliverToBoxAdapter(
                child: _buildTopGradientHeader(
                  context,
                  cartCount: cartCount,
                  suggestions: suggestions,
                ),
              ),
              if (widget.onReturnToSupport != null)
                SliverToBoxAdapter(
                  child: ReturnToCareBanner(onReturn: widget.onReturnToSupport!),
                ),
              if (controller.catalogBusy && scopedProducts.isNotEmpty)
                const SliverToBoxAdapter(
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    color: ProductDiscoverTheme.primary400,
                    backgroundColor: ProductDiscoverTheme.primaryAlpha10,
                  ),
                ),
              if (hasSubFilter)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (_activeBrandFilter != null)
                          InputChip(
                            label: Text('Brand: $_activeBrandFilter'),
                            onDeleted: () {
                              setState(() => _activeBrandFilter = null);
                              _syncBackendCatalog(immediate: true);
                            },
                            backgroundColor: ProductDiscoverTheme.primaryAlpha10,
                            side: const BorderSide(
                              color: ProductDiscoverTheme.primary400,
                            ),
                          ),
                        if (_activeCategoryFilter != null)
                          InputChip(
                            label: Text('Category: $_activeCategoryFilter'),
                            onDeleted: () {
                              setState(() => _activeCategoryFilter = null);
                              _syncBackendCatalog(immediate: true);
                            },
                            backgroundColor: ProductDiscoverTheme.primaryAlpha10,
                            side: const BorderSide(
                              color: ProductDiscoverTheme.primary400,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              if (controller.catalogBusy && scopedProducts.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: CircularProgressIndicator(
                      color: ProductDiscoverTheme.primary400,
                    ),
                  ),
                )
              else if (controller.catalogError != null &&
                  scopedProducts.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: ProductDiscoveryErrorState(
                        message: controller.catalogError!,
                        onRetry: () => _syncBackendCatalog(
                          immediate: true,
                          forceRefresh: true,
                        ),
                      ),
                    ),
                  ),
                )
              else if (scopedProducts.isEmpty && !isFilteredView)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: ProductDiscoveryEmptyState(
                        onReset: () => _syncBackendCatalog(
                          immediate: true,
                          forceRefresh: true,
                        ),
                        resetLabel: 'Reload catalogue',
                      ),
                    ),
                  ),
                )
              else if (_segment == _HubFilterSegment.brands && !hasSearchQuery)
                SliverToBoxAdapter(
                  child: _buildBrandsDiscoverySection(brands),
                )
              else
                SliverToBoxAdapter(
                  child: _buildFilteredProductsGrid(
                    controller: controller,
                    products: filteredProducts,
                    hasActiveReset: hasSearchQuery || hasSubFilter,
                  ),
                ),
            ],
            SliverToBoxAdapter(
              child: SizedBox(
                height: 24 + MediaQuery.paddingOf(context).bottom,
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: FloatingCartDockBar(
        itemCount: cartCount,
        payablePaise: controller.quote?.payablePaise ?? 0,
        onOpenCart: () => openCommerceCart(context, ref),
      ),
    );
  }

  /// Combines the top header + Curated Picks inside one continuous green-to-white
  /// gradient backdrop matching Figma `12257:5433` (`0% -> 18.75% -> 48.558%`).
  Widget _buildSmoothTopWithFullSections(
    BuildContext context, {
    required CommerceController controller,
    required List<Product> products,
    required List<CatalogCategory> categories,
    required List<CatalogBrand> brands,
    required OfferState offerState,
    required int cartCount,
    required List<String> suggestions,
  }) {
    final topPad = MediaQuery.paddingOf(context).top;
    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: 414 + topPad,
          child: const DecoratedBox(
            decoration: BoxDecoration(
              gradient: ProductDiscoverTheme.hubBackdropGradient,
            ),
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildTopGradientHeader(
              context,
              cartCount: cartCount,
              suggestions: suggestions,
              useOwnGradient: false,
            ),
            if (widget.onReturnToSupport != null)
              ReturnToCareBanner(onReturn: widget.onReturnToSupport!),
            const SizedBox(height: 12),
            _buildFullCatalogueSections(
              context,
              controller: controller,
              products: products,
              categories: categories,
              offerState: offerState,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTopGradientHeader(
    BuildContext context, {
    required int cartCount,
    required List<String> suggestions,
    bool useOwnGradient = true,
  }) {
    final topPad = MediaQuery.paddingOf(context).top;
    const hPad = 16.0;
    return Container(
      decoration: useOwnGradient
          ? const BoxDecoration(
              gradient: ProductDiscoverTheme.hubHeaderGradient,
            )
          : null,
      padding: EdgeInsets.fromLTRB(hPad, topPad + 12, hPad, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 40,
                height: 44,
                child: InkWell(
                  onTap: () => Navigator.of(context).maybePop(),
                  borderRadius: BorderRadius.circular(12),
                  child: const Center(
                    child: DiscoverProductSvg(
                      ProductDiscoverTheme.svgBack,
                      size: 24,
                      fallbackIcon: Icons.arrow_back_ios_new_rounded,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      widget.title ?? 'Products',
                      maxLines: 1,
                      style: ProductDiscoverTheme.h1Bold(),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            height: 44,
            decoration: BoxDecoration(
              color: ProductDiscoverTheme.neutral100,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: ProductDiscoverTheme.lineGrey100),
            ),
            child: TextField(
              controller: _searchCtrl,
              focusNode: _searchFocus,
              onChanged: (_) {
                setState(() {});
                _syncBackendCatalog();
              },
              onSubmitted: (_) => _syncBackendCatalog(immediate: true),
              textInputAction: TextInputAction.search,
              style: ProductDiscoverTheme.body1(
                color: ProductDiscoverTheme.inkBlack,
              ),
              decoration: InputDecoration(
                hintText: 'Search products or brands',
                hintStyle: ProductDiscoverTheme.body1(),
                prefixIcon: const Padding(
                  padding: EdgeInsets.all(13),
                  child: DiscoverProductSvg(
                    ProductDiscoverTheme.svgSearch,
                    size: 16,
                    fallbackIcon: Icons.search_rounded,
                  ),
                ),
                suffixIcon: _searchCtrl.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        onPressed: () {
                          setState(() => _searchCtrl.clear());
                          _syncBackendCatalog(immediate: true);
                        },
                        icon: const Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: ProductDiscoverTheme.neutral800,
                        ),
                      ),
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(
                  vertical: 11,
                  horizontal: 6,
                ),
              ),
            ),
          ),
          if (suggestions.isNotEmpty) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 32,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: suggestions.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (_, i) {
                  final text = suggestions[i];
                  return ActionChip(
                    label: Text(text, style: ProductDiscoverTheme.body2()),
                    onPressed: () {
                      setState(() {
                        _searchCtrl.text = text;
                        _searchCtrl.selection = TextSelection.collapsed(
                          offset: text.length,
                        );
                      });
                      _syncBackendCatalog(immediate: true);
                    },
                    backgroundColor: ProductDiscoverTheme.neutral100,
                    side: const BorderSide(
                      color: ProductDiscoverTheme.lineGrey100,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  );
                },
              ),
            ),
          ],
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _segmentPill(
                  label: 'All items',
                  selected: _segment == _HubFilterSegment.allItems,
                  onTap: () =>
                      setState(() => _segment = _HubFilterSegment.allItems),
                ),
                const SizedBox(width: 8),
                _segmentPill(
                  label: 'Products',
                  selected: _segment == _HubFilterSegment.products,
                  onTap: () =>
                      setState(() => _segment = _HubFilterSegment.products),
                ),
                const SizedBox(width: 8),
                _segmentPill(
                  label: 'Brands',
                  selected: _segment == _HubFilterSegment.brands,
                  onTap: () =>
                      setState(() => _segment = _HubFilterSegment.brands),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _segmentPill({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? ProductDiscoverTheme.primaryAlpha10
              : ProductDiscoverTheme.neutral100,
          borderRadius: BorderRadius.circular(999),
          border: selected
              ? null
              : Border.all(color: ProductDiscoverTheme.lineGrey100),
        ),
        child: Text(
          label,
          style: selected
              ? ProductDiscoverTheme.body1Bold(
                  color: ProductDiscoverTheme.primary500,
                )
              : ProductDiscoverTheme.body1(),
        ),
      ),
    );
  }

  Widget _buildFullCatalogueSections(
    BuildContext context, {
    required CommerceController controller,
    required List<Product> products,
    required List<CatalogCategory> categories,
    required OfferState offerState,
  }) {
    final curatedProducts = ProductDiscoverHelpers.filterAndSortProducts(
      products,
      category: _selectedCuratedTab,
    );
    final popularProducts = products.where((p) => p.isPopular).toList();
    final effectivePopular =
        popularProducts.isNotEmpty ? popularProducts : products;
    final featuredProducts = products.where((p) => p.isFeatured).toList();
    final effectiveFeatured =
        featuredProducts.isNotEmpty ? featuredProducts : products.reversed.toList();
    const hPad = 16.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (offerState.hasActiveAdminOffer && offerState.offers.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: hPad),
            child: DiscoverOfferCarousel(
              offers: offerState.offers,
              onOfferTap: (offer) =>
                  ProductDiscoverHelpers.openCampaignDestination(
                context,
                ref,
                offer,
                onReturnToSupport: widget.onReturnToSupport,
              ),
            ),
          ),
          const SizedBox(height: 18),
        ],
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: hPad),
          child: Text('Curated Picks', style: ProductDiscoverTheme.title2Bold()),
        ),
        const SizedBox(height: 12),
        _buildCuratedCategoryStrip(categories),
        const SizedBox(height: 12),
        if (curatedProducts.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: hPad),
            child: ProductDiscoveryEmptyState(
              title: 'No items under $_selectedCuratedTab',
              subtitle: 'Pick another category tab or view all curated picks.',
              onReset: () => setState(() => _selectedCuratedTab = 'Top picks'),
              resetLabel: 'Show Top picks',
            ),
          )
        else
          SizedBox(
            height: 262,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: hPad),
              itemCount: curatedProducts.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (_, index) {
                final product = curatedProducts[index];
                return ProductHubCarouselCard(
                  product: product,
                  cartQuantity: ProductDiscoverHelpers.cartQuantityForProduct(
                    controller,
                    product,
                  ),
                  busy: controller.busy,
                  onTap: () => openCommerceProduct(
                    context,
                    ref,
                    product.id,
                    onReturnToSupport: widget.onReturnToSupport,
                  ),
                  onQuickAdd: () => ProductDiscoverHelpers.adjustCartQuantity(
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
            ),
          ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: hPad),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                onTap: () => openCuratedPicks(
                  context,
                  ref,
                  initialCategory: _selectedCuratedTab,
                  onReturnToSupport: widget.onReturnToSupport,
                ),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  height: 40,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: ProductDiscoverTheme.neutral100,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: ProductDiscoverTheme.primary400),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    'See all',
                    style: ProductDiscoverTheme.body1Bold(
                      color: ProductDiscoverTheme.primary500,
                    ).copyWith(fontSize: 14),
                  ),
                ),
              ),
              if (categories.isNotEmpty) ...[
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        'Categories',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ProductDiscoverTheme.title2Bold(),
                      ),
                    ),
                    TextButton(
                      onPressed: () => openProductCategory(
                        context,
                        ref,
                        onReturnToSupport: widget.onReturnToSupport,
                      ),
                      child: Text(
                        'Browse all',
                        style: ProductDiscoverTheme.body2(
                          color: ProductDiscoverTheme.primary500,
                        ).copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                CategoryBentoGrid(
                  categories: categories,
                  onSelectCategory: (cat) => openProductCategory(
                    context,
                    ref,
                    initialCategory: cat.name,
                    title: cat.name,
                    onReturnToSupport: widget.onReturnToSupport,
                  ),
                ),
              ],
              const SizedBox(height: 20),
              LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth < 300) {
                    return Column(
                      children: [
                        CatalogueGroupShowcaseCard(
                          title: 'Popular picks',
                          products: effectivePopular,
                          onHeaderTap: () => openProductCategory(
                            context,
                            ref,
                            collectionKey: 'popular',
                            title: 'Popular picks',
                            onReturnToSupport: widget.onReturnToSupport,
                          ),
                          onProductTap: (p) => openCommerceProduct(
                            context,
                            ref,
                            p.id,
                            onReturnToSupport: widget.onReturnToSupport,
                          ),
                        ),
                        const SizedBox(height: 16),
                        CatalogueGroupShowcaseCard(
                          title: 'Featured',
                          products: effectiveFeatured,
                          isFeatured2By3: true,
                          onHeaderTap: () => openProductCategory(
                            context,
                            ref,
                            collectionKey: 'featured',
                            title: 'Featured',
                            onReturnToSupport: widget.onReturnToSupport,
                          ),
                          onProductTap: (p) => openCommerceProduct(
                            context,
                            ref,
                            p.id,
                            onReturnToSupport: widget.onReturnToSupport,
                          ),
                        ),
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: CatalogueGroupShowcaseCard(
                          title: 'Popular picks',
                          products: effectivePopular,
                          onHeaderTap: () => openProductCategory(
                            context,
                            ref,
                            collectionKey: 'popular',
                            title: 'Popular picks',
                            onReturnToSupport: widget.onReturnToSupport,
                          ),
                          onProductTap: (p) => openCommerceProduct(
                            context,
                            ref,
                            p.id,
                            onReturnToSupport: widget.onReturnToSupport,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: CatalogueGroupShowcaseCard(
                          title: 'Featured',
                          products: effectiveFeatured,
                          isFeatured2By3: true,
                          onHeaderTap: () => openProductCategory(
                            context,
                            ref,
                            collectionKey: 'featured',
                            title: 'Featured',
                            onReturnToSupport: widget.onReturnToSupport,
                          ),
                          onProductTap: (p) => openCommerceProduct(
                            context,
                            ref,
                            p.id,
                            onReturnToSupport: widget.onReturnToSupport,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 20),
              CatalogueGroupShowcaseCard(
                title: 'Popular picks · Large',
                products: effectivePopular,
                isLarge: true,
                onHeaderTap: () => openProductCategory(
                  context,
                  ref,
                  collectionKey: 'popular',
                  title: 'Popular picks · Large',
                  onReturnToSupport: widget.onReturnToSupport,
                ),
                onProductTap: (p) => openCommerceProduct(
                  context,
                  ref,
                  p.id,
                  onReturnToSupport: widget.onReturnToSupport,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCuratedCategoryStrip(List<CatalogCategory> categories) {
    return CuratedCategoryTabStrip(
      categories: categories,
      selectedCategory: _selectedCuratedTab,
      onSelect: (cat) => setState(() => _selectedCuratedTab = cat.name),
      useLavenderSurface: true,
    );
  }

  Widget _buildFilteredProductsGrid({
    required CommerceController controller,
    required List<Product> products,
    required bool hasActiveReset,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${products.length} ${products.length == 1 ? 'product' : 'products'} found',
                style: ProductDiscoverTheme.body1(),
              ),
              InkWell(
                onTap: () async {
                  final picked = await ProductDiscoverHelpers.showFilterOptionSheet<
                      ProductSortOption>(
                    context,
                    title: 'Sort products',
                    selectedValue: _sortOption,
                    options: [
                      for (final o in ProductSortOption.values)
                        (label: o.label, value: o),
                    ],
                  );
                  if (picked != null) setState(() => _sortOption = picked);
                },
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _sortOption.label,
                        style: ProductDiscoverTheme.body2(
                          color: ProductDiscoverTheme.primary500,
                        ).copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(width: 4),
                      const DiscoverProductSvg(
                        ProductDiscoverTheme.svgChevronDown,
                        size: 12,
                        fallbackIcon: Icons.keyboard_arrow_down_rounded,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (products.isEmpty)
            ProductDiscoveryEmptyState(
              title: 'No matching products',
              subtitle: 'Try a different keyword or clear active filters.',
              onReset: hasActiveReset ? _clearAllFilters : null,
              resetLabel: 'Reset filters',
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final cardWidth = (constraints.maxWidth - 12) / 2;
                final extent = cardWidth + 142;
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 20,
                    mainAxisExtent: extent,
                  ),
                  itemCount: products.length,
              itemBuilder: (_, index) {
                final product = products[index];
                return ProductGridCard(
                  product: product,
                  isFavorite: controller.isFavorite(product.id),
                  cartQuantity: ProductDiscoverHelpers.cartQuantityForProduct(
                    controller,
                    product,
                  ),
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
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildBrandsDiscoverySection(List<CatalogBrand> brands) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${brands.length} ${brands.length == 1 ? 'brand' : 'brands'} in catalogue',
            style: ProductDiscoverTheme.body1(),
          ),
          const SizedBox(height: 12),
          if (brands.isEmpty)
            const ProductDiscoveryEmptyState(
              title: 'No brands available',
              subtitle: 'Brands will appear once partner catalogues load.',
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: 1.25,
              ),
              itemCount: brands.length,
              itemBuilder: (_, index) {
                final brand = brands[index];
                return InkWell(
                  onTap: () => openProductCategory(
                    context,
                    ref,
                    initialBrand: brand.name,
                    title: brand.name,
                    onReturnToSupport: widget.onReturnToSupport,
                  ),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: ProductDiscoverTheme.neutral100,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: ProductDiscoverTheme.neutral200,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: ProductDiscoverTheme.primaryAlpha10,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: ProductDiscoverImage(
                                imageUrl: brand.previewImageUrl,
                                fallbackAsset: ProductDiscoverTheme.imgProtein,
                              ),
                            ),
                            const Spacer(),
                            const Icon(
                              Icons.arrow_forward_ios_rounded,
                              size: 14,
                              color: ProductDiscoverTheme.neutral800,
                            ),
                          ],
                        ),
                        const Spacer(),
                        Text(
                          brand.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: ProductDiscoverTheme.productTitle(),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${brand.itemCount} ${brand.itemCount == 1 ? 'product' : 'products'}',
                          style: ProductDiscoverTheme.body2(),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}
