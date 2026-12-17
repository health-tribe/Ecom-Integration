# Health Tribe — Known Gaps, Prototype Findings & Dependencies

## 1. Backend Filtering & Pagination Boundaries

1. **Catalogue Query Params vs Client-Side Facets**:
   - `GET /api/commerce/products` currently supports `q`, `brand_id`, and `category_id` (`commerce_qa.py` lines 708-776). It does **not** yet support server-side pagination cursors, `sort`, `type`, or `tags` parameters.
   - **Mitigation**: `CommerceController.loadCatalog` authoritatively forwards `query` (`q`), canonical `brandId` (`brand_id`), and canonical `categoryId` (`category_id`), preserves full facets via `ensureFacetsLoaded()`, rejects stale out-of-order responses, coalesces duplicates, and bounds client filtering strictly to `type`, `tags`/`format`, session-favorites, and `sortOption`. Partial search subsets are explicitly tracked via `hasPartialCatalogScope` and reset cleanly on filter reset or back navigation.

2. **Dedicated Category & Brand Endpoints (`GET /api/commerce/categories`, `GET /api/commerce/brands`)**:
   - Not yet exposed by `commerce_qa.py`. Notice in the live QA backend (`8765`), only FORME products (`SPORTS_NUTRITION`, `HEALTHY_SNACKS`) populate `category_code`/`category_name`, while earlier seeded items leave category fields `null`. Client derives categories/brands faithfully from backend responses (`CatalogFacetHelper`) without inventing unbacked categories.

3. **Persistent Wishlist / Saved Products Service**:
   - Inspected the entire Flutter codebase (`lib/`): no server-backed wishlist endpoint or repository exists yet.
   - **Handling**: Kept Figma's heart icon toggle strictly as an **in-session** filter (`CommerceController._favorites`), explicitly labeled `'Session favorites (not synced)'` / `'No session favorites yet'` without introducing an unapproved backend or misleading persistence claims.

---

## 2. Publication Gating & Environment Separation

- **Product Tab Visibility (`DiscoverPage`)**: Production does **not** unconditionally expose Products. Visibility requires backend publication via `GET /api/discovery/filters` (`content_type: "PRODUCT"`) or `GET /api/config/features` (`discover_products_enabled: true`). Local QA may explicitly set `--dart-define=ENABLE_DISCOVER_PRODUCTS=true` in non-production builds (`FLAVOR=dev`/`staging`).
- **Explicit QA Catalogue Mode (`QaCatalogMode`)**: `DemoCommerceRepository` defaults to `QaCatalogMode.liveLocalBackend` and fails visibly (`CommerceError` -> `ProductDiscoveryErrorState`) on connectivity errors instead of silently substituting `qaCatalogFixtures`. `QaCatalogMode.offlineFixtures` is explicitly opt-in for isolated tests and forbidden in `Env.isProd`.

---

## 3. Figma Prototype Disconnections

1. **Wireframe Bottom Bar (`12257:5433`, `12263:5003`)**: `Browse | Saved | Account` has no target screens in `12211:4604`; host `Bottomnavigation` on Discover is preserved.
2. **Filter Dropdown Internals (`Type`, `Brand`, `Tags`, `Format`) & `Brands` Grid**: Implemented dynamically with `ProductDiscoverTheme` sheets and cards because no standalone artboards exist in `12211:4604`.
3. **Wireframe Checkout Frames (`12244:4780..4782`)**: Superseded by approved `Order Screens` (`12243:15171`) already wired to `HealthTribeCart`, `CheckoutScreen`, and order tracking.
