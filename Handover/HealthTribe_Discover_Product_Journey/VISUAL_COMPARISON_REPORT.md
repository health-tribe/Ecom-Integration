# Health Tribe — Visual Comparison Report (Figma vs Flutter Rendered)

This report compares the approved Figma frames (`screenshots/figma_reference/`) against refreshed Flutter visual captures (`screenshots/flutter_rendered/`) generated at `390x844` via `test/discover_product_visual_capture_test.dart`.

---

## 1. Visual Honesty & Test Harness Caveat

Per Section 6 ("Do not claim pixel-perfect Figma fidelity based solely on headless screenshots with fallback fonts and placeholder images"):
- **Typography in Headless Capture vs Runtime**: No local TTF font files are bundled under `assets/fonts/` in `Health-Tribe-App-integration`; therefore `test/discover_product_visual_capture_test.dart` enables `ProductDiscoverTheme.useSystemFallback = true` with preloaded SDK `Roboto` + `MaterialIcons` to keep golden layout deterministic without network fetches to `fonts.gstatic.com`. On actual iOS/Android runtime builds, `GoogleFonts.dmSans` renders the approved `DM Sans` weights.
- **Imagery**: All 14 local WebP category/product thumbnails (`cat_*.webp`) and 11 SVG vectors (`icon_*.svg`) are verified real binary assets from Figma (SHA-256 matched in `ASSET_MANIFEST.csv`), rendered cleanly without placeholder fallbacks; live FORME SKUs additionally load real `forme_bcaa_*.webp` / `forme_protein_bar_*.webp` media from the QA/production server.

---

## 2. Screen-by-Screen Comparison

| # | Screen | Figma Reference | Flutter Capture | Fidelity & Observed Differences |
| :-: | :--- | :--- | :--- | :--- |
| 1 | Discover Products Hub | `12257_5433_product_catalogue_hub.png`, `12263_5003_product_catalogue_hub_clean.png`, Figma strip `12257:5619` | `01_product_catalogue_hub.png` | **Hardened visual alignment**:<br>1. Continuous top green-to-white backdrop gradient (`ProductDiscoverTheme.hubBackdropGradient`, stops `[0.0, 0.386, 1.0]` over `414px`) now flows smoothly down behind `< Products`, search bar, segment pills, `Curated Picks` heading, `#D9DEFA` strip, and top of product cards matching Figma `12257:5433`.<br>2. Shared `CuratedCategoryTabStrip` renders clean `8px` `ClipRRect`, continuous full-width `1px` bottom baseline hairline, animated `65x4px` `#0B6234` active bar flush on that line, centered `Top picks` tile, and 1-line `Supplements` fit.<br>**Intentional differences**: Static Figma wireframe bottom bar (`Browse \| Saved \| Account`) omitted so host `Bottomnavigation` owns shell navigation; live selling price, strikethrough MRP, `% OFF` badges, and `Browse all` are bound dynamically. |
| 2 | Curated Picks / All Products | `12180_4294_curated_picks_all_products.png` | `02_curated_picks.png` | Reuses `CuratedCategoryTabStrip(useLavenderSurface: false)` with continuous `#EBEBEB` hairline baseline and 1-line `Supplements` label, matching `12180:4294` header, filter row (`Filters`, `Type ⌄`, `Format ⌄`, category pills), `6 products found`, 2-col grid, and `FloatingCartDockBar`. |
| 3 | Protein Category Listing | `12186_4295_protein_catalogue.png` | `03_category_listing_protein.png` | Matches `84px` left rail, top `Type / Brand / Tags / Sort` bar, 2-col grid, category tags, and `FloatingCartDockBar`. |
| 4 | Category Empty State | `12186_4708_wellness_empty_state.png` | `04_category_empty_state.png` | Matches `0 products found`, soft green panel, thumbnail, and empty message plus `Browse all categories` / `Clear filters` recovery action. |
| 5 | Product Detail Page (PDP) | `12244_5826_shop_detail_whey_protein.png`, `12243_16129` | `05_product_detail.png` | Preserves approved rich PDP (`ProductScreen`) with gallery, stock badge, `Gold Coin` redemption, `Silver`/`Gold` purchase reward pill, tabbed specs, Customer Care row, related items, `Buy now`, and `Add to cart`. |
| 6 | Brand Discovery Grid | `12155_4841` context | `06_brand_discovery.png` | Dynamic 2-column brand cards styled with `ProductDiscoverTheme` tokens (`14px` card radius, `#EBEBEB` border, item counts). |
