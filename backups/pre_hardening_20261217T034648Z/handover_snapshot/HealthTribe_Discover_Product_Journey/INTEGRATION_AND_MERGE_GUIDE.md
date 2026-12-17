# Health Tribe — Integration and Merge Guide

> [!IMPORTANT]
> Do **not** merge `feat/discover-product-journey` into `main` until the active Customer Care / Commerce / Engagement / ML Intelligence workstream commits its changes in `/Users/nirmalapanchole/health-tribe-integrations/Health-Tribe-App-integration` and a 3-way merge review is completed on the 6 shared files below.

---

## 1. Shared Files & Conflict Reconciliation Matrix

The baseline snapshot (`backups/pre_discover_product_journey_20261216T183043Z/git_status_baseline.txt`) showed uncommitted active work in `/Users/nirmalapanchole/health-tribe-integrations/Health-Tribe-App-integration`. Six files overlap between both workstreams:

| # | Shared File | What Consolidated Workstream Modifies | What `feat/discover-product-journey` Adds | Safe Merge Resolution Strategy |
| :-: | :--- | :--- | :--- | :--- |
| 1 | `Health-Tribe-App-integration/pubspec.yaml` | `dependencies:` (`healthtribe_care_intelligence` package addition) | `flutter.assets:` adds `- assets/images/commerce/discover/` | Keep **both** hunks; non-overlapping YAML sections. |
| 2 | `lib/features/commerce/data/repositories/commerce_repository.dart` | Customer Care / Commerce reconciliation updates | Optional named parameters `catalog({String? query, String? brandId, String? categoryId})` + `Product.fromBackendCatalogJson` usage + `q`/`brand_id`/`category_id` query forwarding | Keep consolidated edits; adopt optional `{String? query, String? brandId, String? categoryId}` signature and query forwarding in `ApiCommerceRepository.catalog`. |
| 3 | `lib/features/commerce/data/repositories/demo_commerce_repository.dart` | Demo FORME product/campaign wiring (`DEMO_FORME_BCAA`, `DEMO_FORME_PROTEIN_BAR`) | Matches `catalog({String? query, String? brandId, String? categoryId})` override + `qaCatalogFixtures` fallback | Keep consolidated live QA / FORME wiring as primary; merge filtering signature and offline fixture fallback cleanly. |
| 4 | `lib/features/commerce/providers/commerce_controller.dart` | Controller updates for cart/support reconciliation | `loadCatalog({String? query, String? brandId, String? categoryId})` forwarding params | Merge the optional filter parameters into `loadCatalog`. |
| 5 | `lib/features/commerce/presentation/commerce_routes.dart` | Support-to-commerce route params (`title`, `productIds`, `initialProductId`, `initialSkuId`, `onReturnToSupport`) | Adds `initialQuery`, `initialBrand`, `initialCategory`, `openProductCatalogueHub`, `openCuratedPicks`, `openProductCategory` while keeping all existing params backward compatible | Keep union of all named parameters in `openCommerceShop` and export new route helpers alongside existing ones. |
| 6 | `lib/features/commerce/presentation/screens/shop_screen.dart` | `CommerceShopScreen` parameter updates for support reconciliation | Accepts `initialQuery`, `initialBrand`, `initialCategory`, `initialProductId`, `initialSkuId`, `onReturnToSupport` and delegates cleanly to Hub / Category / PDP | Reconcile `CommerceShopScreen` constructor parameters so Customer Care and Discover both compile with zero breaking signature changes. |

---

## 2. Step-by-Step Integration Procedure

1. **Commit or checkpoint** the consolidated workstream in `/Users/nirmalapanchole/health-tribe-integrations/Health-Tribe-App-integration` first.
2. **Create an integration branch** from that checkpoint:
   ```bash
   git checkout -b integrate/discover-product-journey
   ```
3. **Apply portable patch with 3-way merge** (or copy `source/Health-Tribe-App-integration/` files + resolve the 6 shared files manually):
   ```bash
   git apply --3way patches/feat_discover_product_journey_from_2e8cf6f.patch
   ```
4. **Verify `lib/core/constants/api_endpoints.dart`** stays untracked/gitignored and matches your environment flavor.
5. **Run pub & verification**:
   ```bash
   cd Health-Tribe-App-integration
   flutter pub get
   flutter analyze lib/features/commerce lib/features/discover test/discover_product_journey_test.dart
   flutter test --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8000 \
     test/discover_product_journey_test.dart \
     test/shared_support_engagement_reconciliation_test.dart \
     test/commerce_flow_test.dart
   ```
6. **QA Smoke Test with Live FORME Demo Catalogue**:
   - Confirm `DEMO_FORME_BCAA` (`DEMO_FORME_BCAA_CL_300G`) and `DEMO_FORME_PROTEIN_BAR` (`DEMO_FORME_PB_DCC`) appear dynamically in `ProductCatalogueHubScreen`, Category `Protein`, and `Brands -> FORME Nutrition`, and Customer Care product intent opens `ProductScreen(initialSkuId: ...)` with `ReturnToCareBanner`.
