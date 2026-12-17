# Health Tribe — Discover Product Journey Master Handover

## 1. Executive Summary

This handover packages the complete **Discover Product tab and Product Shopping Journey** for `Health-Tribe-App-integration`, built strictly from the approved Figma Dev Handoff designs (`https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI/TheHealthTribe`, fileKey `G4mbhkDGnL0x50vlNR5MmI`) in an isolated Git worktree and feature branch (`feat/discover-product-journey`, commit `8c9a70c` based on `2e8cf6f`).

### Scope Delivered

- **Discover Entry Integration**: Extended `DiscoveryContentType` with `DiscoveryContentType.product` (`'PRODUCT'` / `'PRODUCTS'`) and added the `Products` entry chip (`ValueKey('filter_chip_products_entry')`) in `DiscoverPage` without altering existing Discover tabs or host `Bottomnavigation`.
- **Discover Products Hub (`ProductCatalogueHubScreen`)**: Implements the approved green-to-white gradient header, live `Cart <count>` pill, rounded search input, `All items | Products | Brands` segmented pills, `Curated Picks` strip (`#D9DEFA`) with horizontal product cards and `+` quick-add, `See all` CTA, asymmetric `Categories` bento stack (`CategoryBentoGrid`), `Popular picks`, `Featured`, and showcase sections.
- **Curated Picks (`CuratedPicksScreen`)**: Implements wishlist heart filter toggle, expandable search, category chips, `Filters` + `Type ⌄` + `Format ⌄` dropdown sheets, live `<N> products found` count, 2-column product grid with quick-add & heart toggles, and persistent `FloatingCartDockBar`.
- **Category & Brand Listing (`ProductCategoryListingScreen`)**: Implements the `84px` left vertical category rail, horizontal `Type ⌄`, `Brand ⌄`, `Tags ⌄`, and `Sort ⌄` filter/sort controls, 2-column grid, approved empty state (`ProductDiscoveryEmptyState`), error recovery (`ProductDiscoveryErrorState`), and `FloatingCartDockBar`.
- **Brand Discovery**: Selecting the `Brands` segment pill renders a dynamic 2-column Brand grid populated via `CatalogFacetHelper.extractBrands(products)` and opens brand-filtered listings.
- **Product Detail, Cart, Checkout & Orders**: Enhanced `ProductScreen` with `initialSkuId` selection, `Buy now` CTA, `ReturnToCareBanner`, related products carousel, and `Need help with this product?` Customer Care handoff (`CustomerSupportNavigator.openFromProduct`), while reusing existing authoritative `HealthTribeCart`, `CheckoutScreen`, `OrderHistoryScreen`, and `OrderDetailScreen`.
- **Dynamic Backend & Demo Compatibility**: All widgets bind dynamically to `CommerceRepository` / `CommerceController` (`GET /api/commerce/products`, `/api/commerce/products/{id}`, cart/wallet/checkout/orders, `offerProvider` campaigns) with zero hardcoded prices, stock, or reward amounts in UI widgets. Compatible with `DEMO_FORME_BCAA` / `DEMO_FORME_BCAA_CL_300G` and `DEMO_FORME_PROTEIN_BAR` / `DEMO_FORME_PB_DCC`.
- **Currency & Wallet Invariant**: Preserves `1 Gold = 1,000 Silver = INR 1` end to end.

---

## 2. Isolation & Git Provenance

- **Baseline Repo**: `/Users/nirmalapanchole/health-tribe-integrations`
- **Baseline Branch & Commit**: `main` at `2e8cf6f` (`Update HealthTribe Care Intelligence V1.2 handover artifacts and patches`)
- **Isolated Worktree**: `/Users/nirmalapanchole/health-tribe-discover-product-wt`
- **Feature Branch & Commit**: `feat/discover-product-journey` at `8c9a70c` (`feat(discover-product): implement Discover Product tab and approved product journey`)
- **Pre-Implementation Backup**: `/Users/nirmalapanchole/health-tribe-integrations/backups/pre_discover_product_journey_20261216T183043Z/`
- **Active Consolidated Workspace**: `/Users/nirmalapanchole/health-tribe-integrations/Health-Tribe-App-integration` was left **completely untouched**. No merge into `main` has been performed.

---

## 3. Handover Package Contents

- `PRODUCT_JOURNEY_MASTER_HANDOVER.md` — This overview
- `FIGMA_SCREEN_INVENTORY.csv` — Node-by-node Figma inventory, entry points, destinations, Flutter targets, assets, APIs
- `FIGMA_TO_FLUTTER_MAPPING.csv` — Design-to-code mapping and fidelity notes
- `PRODUCT_NAVIGATION_FLOW.md` — End-to-end navigation graph, route helpers, and Customer Care deep-link contracts
- `PRODUCT_API_DEPENDENCY_MATRIX.csv` — Backend endpoints, parameters, authoritative ownership, and QA fallback behavior
- `ASSET_MANIFEST.csv` — All 25 assets (11 SVG, 14 WebP) with SHA-256 checksums, dimensions, and byte savings
- `VISUAL_COMPARISON_REPORT.md` — Frame-by-frame visual comparison between Figma references and rendered Flutter PNGs
- `REGRESSION_TEST_REPORT.md` — Static analysis and full Flutter regression suite verification log
- `ALL_RELEVANT_PATHS.md` — Complete file inventory across source, assets, tests, backups, and handover deliverables
- `INTEGRATION_AND_MERGE_GUIDE.md` — Step-by-step guide and conflict reconciliation for the 6 shared files
- `KNOWN_GAPS_AND_DEPENDENCIES.md` — Disconnected Figma flows, backend endpoint proposals, and intentional constraints
- `ROLLBACK_GUIDE.md` — Safe revert and restoration procedures
- `contracts/product_catalogue_api_contracts.md` — Detailed API, campaign, and Customer Care integration contracts
- `patches/feat_discover_product_journey_from_2e8cf6f.patch` — Portable binary git patch (`2e8cf6f..8c9a70c`)
- `source/Health-Tribe-App-integration/` — Full copy of modified and new source, test, and asset files (no secrets)
- `screenshots/figma_reference/` (11 PNGs) and `screenshots/flutter_rendered/` (6 PNGs)
