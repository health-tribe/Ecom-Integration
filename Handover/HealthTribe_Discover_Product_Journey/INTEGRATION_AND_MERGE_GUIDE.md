# Health Tribe — Integration and Merge Guide

> [!IMPORTANT]
> Do **not** merge `feat/discover-product-journey` (`27e2a80`) into `main` until the active Customer Care / Commerce / Engagement / ML Intelligence workstream commits its changes in `/Users/nirmalapanchole/health-tribe-integrations/Health-Tribe-App-integration` and completes a 3-way merge review on the 6 shared files below.

---

## 1. Read-Only Audit of Consolidated Workstream vs `feat/discover-product-journey`

Inspected read-only against the active consolidated workspace (`/Users/nirmalapanchole/health-tribe-integrations/Health-Tribe-App-integration`):

| # | Shared File | Consolidated Workstream Diffs | `feat/discover-product-journey` Additions | Reconciliation Strategy |
| :-: | :--- | :--- | :--- | :--- |
| 1 | `pubspec.yaml` | `dependencies:` adds `healthtribe_care_intelligence` | `flutter.assets:` adds `- assets/images/commerce/discover/` | Non-overlapping YAML sections; keep **both**. |
| 2 | `lib/features/commerce/data/repositories/commerce_repository.dart` | `catalog({String? query, String? brandId, String? categoryId})` forwarding `q`, `brand_id`, `category_id` + `Product.fromBackendCatalogJson` | Preserves identical `catalog(...)` signature/query forwarding and adds `QaCatalogMode` (`liveLocalBackend` / `offlineFixtures`) & `QaCatalogConfig` | Keep consolidated base; merge `QaCatalogMode` & `QaCatalogConfig`. |
| 3 | `lib/features/commerce/data/repositories/demo_commerce_repository.dart` | `catalog({String? query, String? brandId, String? categoryId})` + FORME QA product integration | Preserves consolidated signature/FORME `/api/commerce/products` & `/api/commerce/products/{id}` mapping, adding explicit `QaCatalogMode` & optional `liveRequest` (never silent fixture fallback in live UAT or prod) | Keep consolidated FORME wiring; adopt explicit `QaCatalogMode` branch cleanly. |
| 4 | `lib/features/commerce/providers/commerce_controller.dart` | Adds `catalogQuery`, `catalogBrandId`, `catalogCategoryId` getters & query params on `loadCatalog` | Preserves `catalogQuery`/`catalogBrandId`/`catalogCategoryId` alias getters and adds monotonic revision fencing, stale response rejection, duplicate coalescing, `ensureFacetsLoaded()`, and `resetForAccountSwitch(notify: ...)` | Merge hardened `CommerceController` (all consolidated getters preserved 1:1). |
| 5 | `lib/features/commerce/presentation/commerce_routes.dart` | Adds `initialQuery`, `initialBrand`, `initialCategory`, `onReturnToSupport` to `openCommerceShop` | Preserves all consolidated params (`replace`, `title`, `productIds`, `initialQuery`, `initialBrand`, `initialCategory`, `onReturnToSupport`), adds `initialProductId` & `initialSkuId`, plus `openProductCatalogueHub`, `openCuratedPicks`, `openProductCategory` | Keep union of named parameters & new route helpers. |
| 6 | `lib/features/commerce/presentation/screens/shop_screen.dart` | Adds `initialQuery`, `initialBrand`, `initialCategory`, `onReturnToSupport` alongside `onChallenge`, `title`, `productIds` | Preserves every consolidated parameter (`onChallenge`, `title`, `productIds`, `initialQuery`, `initialBrand`, `initialCategory`, `onReturnToSupport`) plus `initialProductId`/`initialSkuId` and delegates to `ProductCatalogueHubScreen` / `ProductScreen` | Keep `CommerceShopScreen` parameter superset cleanly. |

Additional isolated file added/modified solely in `feat/discover-product-journey` (outside the 6 shared files, verified conflict-free):
- `lib/core/config/feature_flags.dart` (`FeatureFlagKeys.discoverProductsEnabled` + `discoverProductsEnabledProvider`)

---

## 2. Step-by-Step Integration Procedure

1. Commit the active consolidated workstream changes in `/Users/nirmalapanchole/health-tribe-integrations/Health-Tribe-App-integration`.
2. Create an integration branch from that commit:
   ```bash
   git checkout -b integrate/discover-product-journey
   ```
3. Apply the portable binary patch with 3-way conflict resolution:
   ```bash
   git apply --3way patches/feat_discover_product_journey_from_2e8cf6f.patch
   ```
4. Verify `lib/core/constants/api_endpoints.dart` stays gitignored and matches your environment flavor.
5. Note on Discover Publication in QA vs Production:
   - In production, the `Products` tab only appears when `GET /api/discovery/filters` includes `content_type: "PRODUCT"` or `GET /api/config/features` enables `discover_products_enabled`.
   - For local QA testing when backend hasn't published the flag yet, launch with `--dart-define=FLAVOR=dev --dart-define=ENABLE_DISCOVER_PRODUCTS=true`.
6. Run verification:
   ```bash
   cd Health-Tribe-App-integration
   flutter pub get
   flutter analyze lib/features/commerce lib/features/discover lib/core/config/feature_flags.dart
   flutter test --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8765 \
     test/discover_product_journey_test.dart \
     test/discover_product_live_http_integration_test.dart \
     test/shared_support_engagement_reconciliation_test.dart \
     test/commerce_flow_test.dart
   ```
