# Health Tribe — Discover Product Journey API & Integration Contracts

## 1. Authoritative Commerce Catalogue API

The Flutter application treats the Health Tribe backend as authoritative for all product, listing, pricing, tax, inventory, discount, cart, wallet, checkout, order, campaign, and support state. Direct calls to partner Shopify storefronts or client-side total calculations are prohibited.

### 1.1 List Products Catalogue

- **Method & Path**: `GET /api/commerce/products`
- **Repository Method**: `CommerceRepository.catalog({String? query, String? brandId, String? categoryId})`
- **Controller Method**: `CommerceController.loadCatalog({String? query, String? brandId, String? categoryId})`
- **Query Parameters**:
  - `q` (optional string): Search query matching title, brand, product code, category, tags, or SKU.
  - `brand_id` (optional string): Filter by backend brand ID or normalized brand key.
  - `category_id` (optional string): Filter by backend category code/ID.
- **Flutter Parser**: `Product.fromBackendCatalogJson(Map<String, dynamic> json)` (supports `products` / `items` list wrappers, `skus` or `listings`, `default_listing_id` / `default_sku_id`).
- **Expected Product JSON Fields**:
  - `id`, `product_code` (e.g., `DEMO_FORME_BCAA`, `DEMO_FORME_PROTEIN_BAR`)
  - `title`, `subtitle`, `description`
  - `brand`, `brand_id`
  - `category`, `category_code`, `category_name`, `subcategory`
  - `tags`, `collections`, `is_featured`, `is_popular`, `sort_priority`
  - `image_url`, `images`, `default_listing_id`
  - `listings` / `skus[]`: `id`, `sku_code` (e.g., `DEMO_FORME_BCAA_CL_300G`, `DEMO_FORME_PB_DCC`), `variant_label`, `price_paise`, `mrp_paise`, `stock`, `in_stock`, `gold_redeemable_max_coins`, `silver_reward_estimate`, `tax_included`
  - `reward_info` (`PurchaseRewardInfo`)

### 1.2 Product Detail

- **Method & Path**: `GET /api/commerce/products/{productId}`
- **Repository Method**: `CommerceRepository.product(String productId)`
- **Behavior**: Returns enriched `Product` including full image gallery, variant `Listing[]`, stock per SKU, pricing/MRP, taxes, applicable offers, and purchase reward metadata.

### 1.3 Cart, Wallet, Checkout & Orders (Reused Existing Endpoints)

- `GET /api/commerce/cart` — Fetch active cart (`CartQuote`)
- `POST /api/commerce/cart/items` — Add / update quantity by `listing_id` + `quantity`
- `GET /api/wallet/balance` — Fetch authoritative wallet balance (`1 Gold = 1,000 Silver = INR 1`)
- `POST /api/commerce/checkouts` — Create checkout quote/session
- `GET /api/commerce/orders` & `GET /api/commerce/orders/{orderId}` — Order history & details

### 1.4 Dedicated Facet Endpoints (Future / Gap Tracked)

- `GET /api/commerce/categories` — Currently **not implemented** on backend (`commerce_qa.py`). Flutter derives categories dynamically via `CatalogFacetHelper.extractCategories(products)` from `GET /api/commerce/products`.
- `GET /api/commerce/brands` — Currently **not implemented** on backend (`commerce_qa.py`). Flutter derives brands dynamically via `CatalogFacetHelper.extractBrands(products)` from `GET /api/commerce/products`.

---

## 2. Discover Tab & Marketing Campaign Integration

### 2.1 Discover Filter Tabs

- **Endpoint**: `GET /api/discovery/filters`
- **Model**: `DiscoveryContentType.product` (`DiscoveryContentType.fromString`: accepts `'PRODUCT'`, `'PRODUCTS'`).
- **Behavior**: When backend returns a tab with `content_type: "PRODUCT"`, `DiscoverPage` routes or renders the Product entry. Additionally, `_DiscoverFilterBar` exposes a fallback `Products` entry chip (`ValueKey('filter_chip_products_entry')`) so users can enter `ProductCatalogueHubScreen` cleanly without breaking existing tabs (`All`, `Challenges`, `Care`, etc.).

### 2.2 Marketing Banners / Engagement Cards

- **Provider**: `offerProvider` / `OfferProduct`
- **Routing Helper**: `ProductDiscoverHelpers.resolveOfferDestination(OfferProduct offer)`
- **Supported Targets**:
  - Specific `productId` / `skuId` -> `openCommerceProduct` / `openCommerceShop(initialProductId: ..., initialSkuId: ...)`
  - Category / brand destination -> `openProductCategory` / `ProductCategoryListingScreen`
- **Compatibility**: Preserves Engagement frequency caps, eligibility, support suppression contracts, and avoids duplicate overlay headlines when banner artwork (such as `forme_bcaa_campaign.webp`, `forme_protein_bar_campaign.webp`) includes embedded typography.

---

## 3. Customer Care & ML Intent Deep-Link Contracts

`openCommerceShop(...)` in `lib/features/commerce/presentation/commerce_routes.dart` provides the unified reusable entry contract for Customer Care (`CustomerSupportNavigator`) and ML product discovery intents without creating duplicate screens:

```dart
Future<void> openCommerceShop(
  BuildContext context, {
  bool replace = false,
  String? title,
  List<String>? productIds,
  String? initialQuery,
  String? initialBrand,
  String? initialCategory,
  String? initialProductId,
  String? initialSkuId,
  VoidCallback? onReturnToSupport,
})
```

### Supported Flows

1. **Search by product name**: `openCommerceShop(context, initialQuery: ...)` -> pre-fills search & filters live catalogue.
2. **Search by brand**: `openCommerceShop(context, initialBrand: ...)` -> opens `ProductCategoryListingScreen` filtered to brand.
3. **Search by category**: `openCommerceShop(context, initialCategory: ...)` -> opens `ProductCategoryListingScreen` for category.
4. **Open product details by ID / SKU**: `openCommerceShop(context, initialProductId: ..., initialSkuId: ...)` or `openCommerceProduct(context, productId: ..., initialSkuId: ...)` -> opens `ProductScreen` pre-selecting the requested `initialSkuId`.
5. **Open cart**: `openCommerceCart(context)`.
6. **Return to original Customer Care conversation**: `onReturnToSupport` renders `ReturnToCareBanner` at the top of catalogue/listing/product screens and invokes the callback cleanly.

---

## 4. Local QA Fixture Adapter Policy

- **Where**: `DemoCommerceRepository.qaCatalogFixtures` (`lib/features/commerce/data/repositories/demo_commerce_repository.dart`).
- **Purpose**: Explicit local QA / offline widget test fixture adapter used strictly when `DemoCommerceRepository` is active or when the QA backend is unreachable in isolated offline tests.
- **No Production Hardcoding**: Production UI widgets (`ProductCatalogueHubScreen`, `CuratedPicksScreen`, `ProductCategoryListingScreen`, `ProductScreen`, `ShopScreen`) read strictly from `CommerceController` / `CommerceRepository` and contain zero hardcoded prices, stock counts, or reward values.
