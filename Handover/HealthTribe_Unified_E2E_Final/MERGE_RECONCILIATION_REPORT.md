# Merge Reconciliation Report (`integrate/healthtribe-unified-e2e`)

- **Base Consolidated Commit (`main`)**: `5e07423f...` (`Push latest Discover, Care Intelligence, Customer Support, Web Admin, Device QA, and Handover updates`)
- **Merged Product Journey Commit (`feat/discover-product-journey`)**: `27e2a80...` (originally branched from `2e8cf6fa8d20c2be39458d91461148f97dd943ec`)
- **Merge Strategy**: Explicit 3-way merge (`git checkout -b integrate/healthtribe-unified-e2e 5e07423 && git merge --no-commit --no-ff 27e2a80`) with line-by-line conflict resolution — zero blanket `--ours`/`--theirs`.

## Reconciled Overlapping Files

1. `Health-Tribe-App-integration/pubspec.yaml`
   - Preserved `healthtribe_care_intelligence` package dependency from `main` AND `assets/images/commerce/discover/` asset directory from `27e2a80`.
2. `Health-Tribe-App-integration/lib/core/providers/app_providers.dart` & `ios/`
   - Preserved `sharedMlServiceProvider`, `careIntelligenceFeatureFlagsProvider`, ML Kit Pods (`Podfile`/`Podfile.lock`), and Xcode project references from `main`.
   - Added opt-in QA flag gate `ENABLE_CARE_INTELLIGENCE` (default `false` in prod) in `app_providers.dart` and `NSAllowsLocalNetworking = true` + safe `NotificationService.swift` unwrap for LAN physical iPhone UAT.
3. `Health-Tribe-App-integration/lib/features/commerce/data/repositories/commerce_repository.dart`
   - Adopted `27e2a80` clean `Uri(queryParameters: qp).query` construction.
   - Added pass-through parsing of `payment_methods` & `payment_method_id` in `cart()` and `case 'set_payment':` (`POST /api/commerce/cart/payment-method`) in `updateCart()`.
4. `Health-Tribe-App-integration/lib/features/commerce/data/repositories/demo_commerce_repository.dart`
   - Retained `27e2a80` strict `QaCatalogMode.liveLocalBackend` vs `QaCatalogMode.offlineFixtures` separation (no silent fallback to mock sipper when backend fails; throws `QA_FIXTURES_FORBIDDEN` in prod).
5. `Health-Tribe-App-integration/lib/features/commerce/providers/commerce_controller.dart`
   - Reconciled `27e2a80` request revision fencing + facet caching (`unfilteredProducts`, `facetCategories`, `facetBrands`).
   - Added missing `_sessionEpoch` guards across async `_run`, `updateCart`, and `startOrResumePayment`, and ensured `updateCart` initializes cart on demand if `_quote == null`.
6. `Health-Tribe-App-integration/lib/features/commerce/presentation/commerce_routes.dart` & `screens/shop_screen.dart`
   - Kept both `openCommerceShop(...)` (with full `initialQuery`, `initialBrand`, `initialCategory`, `initialProductId`, `initialSkuId`, `onReturnToSupport` contract required by Support/Engagement) and `openProductCatalogueHub` / `openCuratedPicks` / `openProductCategory`.
   - Unified `CommerceShopScreen` to delegate to `ProductCatalogueHubScreen` / `ProductScreen`.

## Post-Merge Bug Fixes & UI Improvements Applied

- **Product Catalogue Hub (`product_catalogue_hub_screen.dart`, `product_discover_cards.dart`)**: Removed 24px full-body horizontal trimming so carousels & category strips run edge-to-edge (`hPad = 16`), removed top-right `Cart 0` pill in favor of bottom floating cart dock (`FloatingCartDockBar`).
- **Product Detail (`product_screen.dart`, `commerce_ui.dart`)**: Removed mobile `ConstrainedBox(maxWidth: 520)` & hero `SafeArea` top crop; made hero gradient & detail cards full edge-to-edge; fixed `Add to cart` / `Buy now` remaining disabled when `quote == null`, surfaced `SnackBar` errors, and verified Figma `12243:16129` `Added to your cart` + `[- qty +]` + `Go to Cart` dock transition.
- **Gold Coin Reallocation (`commerce_qa.py`, `cart_screen.dart`)**: Tracked `gc_selected_at` sequence on cart items so enabling Gold Coins on Matcha (`prod-matcha-100`) prioritizes Matcha (`40 GC`) and apportions remaining balance (`210 GC`) to Cocoa instead of silently returning `redeemed_gc: 0, gc_reason: null`; added explicit `gc_reason` when wallet limit reached (`1 Gold = 1,000 Silver = INR 1`).
- **Missing Preview Assets (`offer_product_model.dart`, `offer_repository.dart`)**: Replaced non-existent `*-original-fit.webp` paths with bundled `assets/images/commerce/discover/*` assets and guarded Hive cache reads in tests.
- **Customer Care ML Coordinator Wiring (`support_navigation.dart`)**: Wired `intelligenceCoordinator` into standard `_push(...)` route launches in addition to deep-link `openFromContainer(...)`.
