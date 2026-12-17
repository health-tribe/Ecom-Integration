# Health Tribe — All Relevant Paths

## 1. Git Worktree, Branch & Backup Locations

- **Baseline Repo**: `/Users/nirmalapanchole/health-tribe-integrations` (`main` @ `2e8cf6f`)
- **Isolated Worktree**: `/Users/nirmalapanchole/health-tribe-discover-product-wt` (`feat/discover-product-journey` @ `27e2a80`, initial commit `8c9a70c`)
- **Pre-Implementation Backup**: `/Users/nirmalapanchole/health-tribe-integrations/backups/pre_discover_product_journey_20261216T183043Z/`
- **Pre-Hardening & Prior Handover Backup**: `/Users/nirmalapanchole/health-tribe-integrations/backups/pre_hardening_20261217T034648Z/`
- **Untouched Active Consolidated Workspace**: `/Users/nirmalapanchole/health-tribe-integrations/Health-Tribe-App-integration`

---

## 2. Modified Existing Files (`Health-Tribe-App-integration/`)

### Shared Files (also modified in consolidated workspace — see `INTEGRATION_AND_MERGE_GUIDE.md`)
- `pubspec.yaml`
- `lib/features/commerce/data/repositories/commerce_repository.dart`
- `lib/features/commerce/data/repositories/demo_commerce_repository.dart`
- `lib/features/commerce/providers/commerce_controller.dart`
- `lib/features/commerce/presentation/commerce_routes.dart`
- `lib/features/commerce/presentation/screens/shop_screen.dart`

### Discover Product Feature-Only Modified Files
- `lib/core/config/feature_flags.dart`
- `lib/features/commerce/data/models/commerce_models.dart`
- `lib/features/commerce/providers/commerce_provider.dart`
- `lib/features/commerce/presentation/screens/product_screen.dart`
- `lib/features/commerce/presentation/widgets/commerce_ui.dart`
- `lib/features/discover/domain/models/discovery_models.dart`
- `lib/features/discover/presentation/screens/discover_page.dart`
- `lib/features/discover/providers/discovery_provider.dart`

---

## 3. New Files Added (`Health-Tribe-App-integration/`)

### Dart Implementation & Tests
- `lib/features/commerce/presentation/theme/product_discover_theme.dart`
- `lib/features/commerce/presentation/widgets/product_discover_cards.dart`
- `lib/features/commerce/presentation/widgets/product_discover_helpers.dart`
- `lib/features/commerce/presentation/screens/product_catalogue_hub_screen.dart`
- `lib/features/commerce/presentation/screens/curated_picks_screen.dart`
- `lib/features/commerce/presentation/screens/product_category_listing_screen.dart`
- `test/discover_product_journey_test.dart`
- `test/discover_product_live_http_integration_test.dart`
- `test/discover_product_visual_capture_test.dart`

### Bundled SVG & WebP Assets (`assets/images/commerce/discover/` — 25 files, SHA-256 verified)
- **SVG (11)**: `icon_back_dark.svg`, `icon_bag_green.svg`, `icon_cart_dark.svg`, `icon_cart_light.svg`, `icon_chevron_down.svg`, `icon_chevron_right.svg`, `icon_filter_sliders.svg`, `icon_heart_outline.svg`, `icon_heart_small.svg`, `icon_plus_green.svg`, `icon_search.svg`
- **WebP (14)**: `cat_dna_kits.webp`, `cat_health_checks_thumb.webp`, `cat_health_monitors_thumb.webp`, `cat_hydration_thumb.webp`, `cat_protein.webp`, `cat_protein_snacks_thumb.webp`, `cat_protein_thumb.webp`, `cat_smart_scales_thumb.webp`, `cat_smart_tech.webp`, `cat_supplements.webp`, `cat_supplements_thumb.webp`, `cat_top_picks.webp`, `cat_wearables.webp`, `cat_wellness_packages.webp`

---

## 4. Handover Deliverables (`/Users/nirmalapanchole/health-tribe-integrations/Handover/`)

- **Folder**: `/Users/nirmalapanchole/health-tribe-integrations/Handover/HealthTribe_Discover_Product_Journey/`
  - All 12 handover Markdown & CSV documents + `contracts/product_catalogue_api_contracts.md`
  - `patches/feat_discover_product_journey_from_2e8cf6f.patch` (`2e8cf6f..27e2a80`)
  - `source/Health-Tribe-App-integration/` (complete copy of modified/added files + 25 assets; zero secrets/api_endpoints/build dirs)
  - `screenshots/figma_reference/*.png` (11 files) & `screenshots/flutter_rendered/*.png` (6 refreshed files)
- **Archives**:
  - `HealthTribe_Discover_Product_Journey_Developer_Source.zip` (+ `.sha256`)
  - `HealthTribe_Discover_Product_Journey_Technical_Resources.zip` (+ `.sha256`)
