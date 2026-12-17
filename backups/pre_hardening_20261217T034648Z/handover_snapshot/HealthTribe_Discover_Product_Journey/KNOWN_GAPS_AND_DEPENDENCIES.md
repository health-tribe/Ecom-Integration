# Health Tribe — Known Gaps, Prototype Findings & Dependencies

## 1. Figma Prototype Disconnections & Intentions

The Figma Dev Handoff `Product` section (`12211:4604`) contains several structural wireframe gaps identified during inspection. Rather than inventing unapproved commerce flows, each gap was handled conservatively:

1. **Wireframe Bottom Navigation (`12257:5433`, `12263:5003`)**:
   - **Figma state**: Shows a 3-item bottom bar (`Browse | Saved | Account`) that has no linked destination frames (`Saved` wishlist screen and shop `Account` screen do not exist in `12211:4604`).
   - **Flutter handling**: Preserved the existing Health Tribe shell `Bottomnavigation` on `DiscoverPage` and standard pushed navigation for sub-screens. Wishlist heart toggles work locally in `CuratedPicksScreen` / `ProductCategoryListingScreen` filter state without creating an unapproved standalone `Saved` route.

2. **Filter Dropdown Modals (`Type ▾`, `Brand ▾`, `Tags ▾`, `Format ▾`)**:
   - **Figma state**: Filter chips appear on `12180:4294`, `12190:4294`, and `12186:*` frames without separate bottom-sheet artboards.
   - **Flutter handling**: Implemented `ProductDiscoverHelpers.showFacetPickerSheet` using approved modal bottom sheet radius, colors, and typography from `ProductDiscoverTheme`.

3. **Brands View (`Brands` pill in `12257:5433`)**:
   - **Figma state**: Segmented pill `Brands` has no dedicated screen frame.
   - **Flutter handling**: Displays a dynamic 2-column Brand grid (`CatalogFacetHelper.extractBrands(products)`) inside `ProductCatalogueHubScreen` and routes selections to brand-filtered `ProductCategoryListingScreen`.

4. **Wireframe Cart / Checkout / Order Confirm (`12244:4780`, `12244:4781`, `12244:4782`)**:
   - **Figma state**: Low-fidelity wireframe frames (`"Prototype purchase"`) superseded by production `Order Screens` (`12243:15171`).
   - **Flutter handling**: Routed directly to Health Tribe's approved, server-authoritative `HealthTribeCart`, `CheckoutScreen`, `OrderHistoryScreen`, and `OrderDetailScreen`.

5. **Out-of-Scope PDP Visual Framing (`12244:5826..6792`)**:
   - **Figma state**: 22 prototype variant frames primarily switching image/SKU overlays.
   - **Flutter handling**: Enhanced the existing approved `ProductScreen` (`12243:16129` compliant) with `initialSkuId`, dynamic variant selection, `Buy now`, Customer Care handoff, and `ReturnToCareBanner`.

---

## 2. Backend & Platform Dependencies

1. **Dedicated Category & Brand Endpoints (`GET /api/commerce/categories`, `GET /api/commerce/brands`)**:
   - **Current state**: Not yet exposed by `commerce_qa.py`.
   - **Current mitigation**: `CatalogFacetHelper` derives categories and brands dynamically from `GET /api/commerce/products` with priority/alpha ordering and mapped asset thumbnails. Once dedicated endpoints go live, swap only `CommerceRepository` without changing UI widgets.

2. **Discovery Tab Backend Config (`GET /api/discovery/filters`)**:
   - **Current state**: Live DB may return tabs (`ALL`, `CHALLENGE`, etc.) without a `PRODUCT` row yet.
   - **Current mitigation**: `DiscoveryContentType.product` parses `'PRODUCT'`/`'PRODUCTS'` when backend configures it, and `_DiscoverFilterBar` ensures the `Products` entry chip (`filter_chip_products_entry`) is always accessible.

3. **Local QA Fixture Adapter (`DemoCommerceRepository.qaCatalogFixtures`)**:
   - Explicitly isolated inside `DemoCommerceRepository` for offline widget tests and unavailable QA server scenarios. Production `ApiCommerceRepository` never uses local fixtures.

4. **Reconciliation with Consolidated Workspace (`Health-Tribe-App-integration`)**:
   - Requires careful 3-way review on the 6 overlapping files documented in `INTEGRATION_AND_MERGE_GUIDE.md` before merging `feat/discover-product-journey` into `main`.
