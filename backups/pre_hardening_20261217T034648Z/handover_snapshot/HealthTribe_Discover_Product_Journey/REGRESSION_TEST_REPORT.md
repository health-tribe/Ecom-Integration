# Health Tribe — Regression Test & Static Analysis Report

## 1. Environment & Execution Scope

- **Workspace**: `/Users/nirmalapanchole/health-tribe-discover-product-wt/Health-Tribe-App-integration`
- **Branch / Commit**: `feat/discover-product-journey` @ `8c9a70c`
- **Dart Defines Used**: `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8000` (required because default `prod` flavor rejects empty/non-HTTPS `API_BASE_URL` in `Env`)
- **Result**: **0 analyzer issues**, **50 passed / 0 failed / 0 skipped** across **13 test files**.

---

## 2. Flutter Static Analysis

Command:
```bash
flutter analyze lib/features/commerce lib/features/discover test/discover_product_journey_test.dart test/discover_product_visual_capture_test.dart
```
Observed output:
```
Analyzing 4 items...
No issues found! (ran in 2.9s)
```

---

## 3. Executed Test Suites (50/50 Passed)

### Batch 1 (`39/39 Passed`)

Command:
```bash
flutter test --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8000 \
  test/commerce_flow_test.dart \
  test/dynamic_discovery_test.dart \
  test/phase5_dynamic_discovery_test.dart \
  test/prd044_gold_coin_redemption_test.dart \
  test/prd046_purchase_rewards_test.dart \
  test/phase1_real_cart_test.dart \
  test/discover_product_journey_test.dart \
  test/discover_product_visual_capture_test.dart
```

Observed result: `+39: All tests passed!` (`0 failed`, `0 skipped`)

Coverage highlights in Batch 1:
- **Existing Discover & Commerce Regressions**: Dynamic Discover tab switching by `content_type`, address add/save/delete-undo/auto-fill, cart quantity updates/zero removal/stock block, Hive per-account address isolation, Gold Coin redemption (`prd044`), purchase rewards (`prd046`), and real cart flows (`phase1_real_cart_test`).
- **New Discover Product Journey (`test/discover_product_journey_test.dart`)**:
  - Discover `Products` entry chip navigation (`filter_chip_products_entry`), Hub search suggestions, Brand grid (`FORME Nutrition`, `GenomeCare`, `HealthTribe`, `TribeTech`), and marketing campaign routing.
  - Category listing sorting/filtering, `ProductDiscoveryEmptyState` (`12186:4708`), quick-add `+`, and `FloatingCartDockBar` count synchronization.
  - `CuratedPicksScreen` horizontal tabs, wishlist heart filter toggle, search, and `Clear filters`.
  - `ProductScreen` SKU/variant toggle, Gold/Silver reward display (`1 Gold = 1,000 Silver = INR 1`), out-of-stock state, and Customer Care `ReturnToCareBanner` round-trip.
  - API failure recovery (`ProductDiscoveryErrorState`), broken image fallback, and responsive small/large phone viewports (`320px` & `430px`) with zero layout overflows.
- **Visual Capture Harness (`test/discover_product_visual_capture_test.dart`)**: Captures all 6 rendered UI states (`390x844`) with zero exceptions.

### Batch 2 (`11/11 Passed`)

Command:
```bash
flutter test --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8000 \
  test/shared_support_engagement_reconciliation_test.dart \
  test/phase1_real_cart_repo_test.dart \
  test/prd045_coupons_extra_discounts_test.dart \
  test/prd047_checkout_reservation_test.dart \
  test/prd048_payment_settlement_test.dart
```

Observed result: `+11: All tests passed!` (`0 failed`, `0 skipped`)

Coverage highlights in Batch 2:
- Notification ID isolation across Meal, Support, Challenges, and Engagement; Support never suppressed by Engagement caps; logout/account switch epoch isolation (`shared_support_engagement_reconciliation_test`).
- Coupon apply/remove, automatic discounts, Gold Coin ordering (`prd045`), cart repository mutation/stock checks (`phase1_real_cart_repo_test`), checkout reservation/conflict/expiry (`prd047`), and payment settlement verification (`prd048`).
