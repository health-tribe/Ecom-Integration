# Health Tribe — Discover Product Journey Master Handover

## 1. Executive Summary

This handover packages the hardened **Discover Product tab and Product Shopping Journey** for `Health-Tribe-App-integration`, built strictly from the approved Figma Dev Handoff designs (`https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI/TheHealthTribe`, fileKey `G4mbhkDGnL0x50vlNR5MmI`) in an isolated Git worktree (`feat/discover-product-journey`), committed at `27e2a80` (following `8c9a70c`, branched from `2e8cf6f`).

### Hardened Scope Delivered

- **Authoritative Backend Search & Facet Stability**:
  - `ProductCatalogueHubScreen`, `CuratedPicksScreen`, and `ProductCategoryListingScreen` dispatch debounced (`300ms`) searches and immediate filter/rail changes to `CommerceController.loadCatalog(query, brandId, categoryId)` using canonical category/brand identifiers (`CatalogFacetHelper.resolveCategoryId` / `resolveBrandId`).
  - `CommerceController` enforces monotonic revision fencing (`_catalogRequestRevision`), stale response rejection, duplicate in-flight/completed request coalescing (`forceRefresh` bypass), background full-facet hydration (`ensureFacetsLoaded`), cart state preservation during searches, and `resetForAccountSwitch(notify: ...)` account isolation.
- **Explicit QA Catalogue Mode (`QaCatalogMode`)**:
  - Distinguishes `QaCatalogMode.liveLocalBackend` (default, `--dart-define=QA_CATALOG_MODE=live_local_backend`) from `QaCatalogMode.offlineFixtures` (`--dart-define=QA_CATALOG_MODE=offline_fixtures`, forbidden when `Env.isProd` is true).
  - Live QA UAT never substitutes `qaCatalogFixtures` on API/network failures — it surfaces `CommerceError` (`ProductDiscoveryErrorState`) with retry.
- **Backend-Controlled Product Tab Visibility**:
  - `DiscoverPage` exposes Products when `GET /api/discovery/filters` returns `content_type: "PRODUCT"` or when `FeatureFlagKeys.discoverProductsEnabled` (`discover_products_enabled`) is published by `GET /api/config/features`.
  - Supports an explicit non-production QA compile-time override (`--dart-define=ENABLE_DISCOVER_PRODUCTS=true`, ignored in `prod`). Never unconditionally exposes unpublished commerce tabs in production.
- **Top Section Visual Parity (`12257:5433` & `12180:4294`)**:
  - Added continuous full-top backdrop gradient (`ProductDiscoverTheme.hubBackdropGradient`, stops `[0.0, 0.386, 1.0]`) spanning seamlessly behind header, search, pills, and `Curated Picks`.
  - Extracted shared `CuratedCategoryTabStrip` (`ClipRRect` `8px`, `1px` full-width smooth bottom baseline hairline, animated `65x4px` `#0B6234` active bar, 1-line `Supplements` fit, soft `Top picks` tile).
- **Session-Only Wishlist Clarity**:
  - Confirmed zero backend wishlist API exists; heart toggles remain strictly in-session UI filters (`Saved in this session (not synced)`), preserving Figma visuals without claiming server persistence.
- **Dynamic Catalogue, FORME Demo & Care Compatibility**:
  - Reuses existing `HealthTribeCart`, `CheckoutScreen`, order screens, `1 Gold = 1,000 Silver = INR 1` currency contract, `offerProvider` campaigns, `CustomerSupportNavigator`, `ReturnToCareBanner`, and FORME demo SKUs (`DEMO_FORME_BCAA` / `DEMO_FORME_BCAA_CL_300G`, `DEMO_FORME_PROTEIN_BAR` / `DEMO_FORME_PB_DCC`).

---

## 2. Isolation & Git Provenance

- **Baseline Repo (`main`, untouched)**: `/Users/nirmalapanchole/health-tribe-integrations` @ `2e8cf6f`
- **Isolated Worktree**: `/Users/nirmalapanchole/health-tribe-discover-product-wt` (`feat/discover-product-journey`)
- **Commits**: `8c9a70c` (initial feature), `27e2a80` (final hardening)
- **Pre-Implementation Backup**: `/Users/nirmalapanchole/health-tribe-integrations/backups/pre_discover_product_journey_20261216T183043Z/`
- **Pre-Hardening & Prior Handover Backup**: `/Users/nirmalapanchole/health-tribe-integrations/backups/pre_hardening_20261217T034648Z/`
- **Active Consolidated Workspace**: `/Users/nirmalapanchole/health-tribe-integrations/Health-Tribe-App-integration` remains untouched and unmerged.
