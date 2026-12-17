# Health Tribe — Regression Test & Static Analysis Report

## 1. Environment & Execution Scope

- **Workspace**: `/Users/nirmalapanchole/health-tribe-discover-product-wt/Health-Tribe-App-integration`
- **Branch / Commit**: `feat/discover-product-journey` @ `27e2a80`
- **Dart Defines**: `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8765` (+ `--dart-define=LIVE_QA_BACKEND_URL=http://127.0.0.1:8765` for live HTTP suite)
- **Summary**: **0 analyzer issues**, **57 passed / 0 failed / 0 skipped** across **14 test suites**.

---

## 2. Flutter Static Analysis

Command:
```bash
flutter analyze \
  lib/features/commerce \
  lib/features/discover \
  lib/core/config/feature_flags.dart \
  test/discover_product_journey_test.dart \
  test/discover_product_live_http_integration_test.dart \
  test/discover_product_visual_capture_test.dart
```
Observed output:
```
Analyzing 6 items...
No issues found! (ran in 3.0s)
```

---

## 3. Executed Test Suites (57/57 Passed)

### Batch 1 — Mocked Transport Widgets/Controllers + Visual Capture + Live HTTP QA Integration (`46/46 Passed`)

Executed suites:
1. `test/commerce_flow_test.dart` (mocked/demo transport)
2. `test/dynamic_discovery_test.dart` (mocked Dio transport)
3. `test/phase5_dynamic_discovery_test.dart` (mocked Dio transport)
4. `test/prd044_gold_coin_redemption_test.dart` (mocked transport)
5. `test/prd046_purchase_rewards_test.dart` (mocked transport)
6. `test/phase1_real_cart_test.dart` (mocked transport)
7. `test/discover_product_journey_test.dart` (mocked transport + controller/repo unit & widget tests)
   - Assets existence & non-empty validation (11 SVGs, 14 WebPs)
   - Discover `PRODUCT` tab navigation & publication gating (`discoverProductsEnabledProvider` true vs false)
   - Hub FORME demo rendering, suggestions, `Brands` discovery, search debounce (`300ms` single `q` forward), and cart count preservation (`Cart 1`)
   - Category listing canonical `category_id` forwarding (`PROTEIN`, `SUPPLEMENTS`), facet preservation on cold deep link (`ensureFacetsLoaded`), sorting, `12186:4708` empty state, quick-add `+`, filter reset
   - Curated Picks tab strip, session-only heart toggle (`Session favorites (not synced)`), `Clear filters`
   - `ProductScreen` SKU preselection (`DEMO_FORME_BCAA_CL_300G`), out-of-stock handling, `1 Gold = 1,000 Silver = INR 1` rewards, Customer Care `ReturnToCareBanner` round-trip
   - `CommerceController` stale response rejection (slow query ignored after fast query completes), duplicate in-flight/completed coalescing, `resetForAccountSwitch` account isolation
   - `DemoCommerceRepository` `QaCatalogMode.liveLocalBackend` error propagation (zero silent fixture substitution) vs explicit `QaCatalogMode.offlineFixtures`
8. `test/discover_product_visual_capture_test.dart` (headless golden capture with `CAPTURE_SCREENSHOTS=1`)
9. `test/discover_product_live_http_integration_test.dart` (**Real HTTP against live local QA server `http://127.0.0.1:8765`**)
   - Real HTTP `GET /api/commerce/products` -> verifies `DEMO_FORME_BCAA` & `DEMO_FORME_PROTEIN_BAR`
   - Real HTTP `GET /api/commerce/products?q=BCAA`, `?brand_id=DEMO_FORME`, `?category_id=SPORTS_NUTRITION`
   - Real HTTP `GET /api/commerce/products/DEMO_FORME_BCAA` -> verifies `DEMO_FORME_BCAA_CL_300G`
   - Real closed-port connectivity failure (`http://127.0.0.1:59999`) -> verifies `DemoCommerceRepository(qaCatalogMode: QaCatalogMode.liveLocalBackend)` throws `CommerceError` without silent fixture fallback

Observed output: `+46: All tests passed!` (`0 failed`, `0 skipped`)

### Batch 2 — Coexistence, Cart Repo, Coupons, Checkout & Settlement (`11/11 Passed`)

Executed suites (mocked/in-memory transport):
10. `test/shared_support_engagement_reconciliation_test.dart`
11. `test/phase1_real_cart_repo_test.dart`
12. `test/prd045_coupons_extra_discounts_test.dart`
13. `test/prd047_checkout_reservation_test.dart`
14. `test/prd048_payment_settlement_test.dart`

Observed output: `+11: All tests passed!` (`0 failed`, `0 skipped`)
