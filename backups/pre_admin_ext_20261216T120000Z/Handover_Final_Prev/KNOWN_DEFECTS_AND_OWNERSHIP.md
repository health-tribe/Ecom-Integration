# Known Defects, Root Causes & Ownership Split

## 1. Zero Unresolved Failures in Handed-Over Scope
All tests owned by **Customer Support (`customer_support/`)**, **Shopify Connector (`shopify/`)**, **Engagement (`healthtribe_engagement/`)**, **Customer Care Flutter (`Health-Tribe-App-integration/`)**, **Modular Web Admin (`web_admin_customer_support/`)**, and **Canonical Wallet Patch (`canonical_integration_kit/`)** pass **100%**.

## 2. Host Flutter Pre-Existing Unrelated Failures (`17` cases across `11` suites — Owned by Tech Team Mobile)
These failures existed in `Health-Tribe-App-integration/test/` under `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.15:8000` and are strictly outside Support/Engagement scope (host tests were NOT altered or suppressed):

1. `test/onboarding_unification_test.dart` (`1` failure): expects 1 `"kcal"` widget; refactored `KlikInsightPage` renders 2.
2. `test/challenge_hub_dynamic_test.dart` (`4` failures): widget copy mismatch vs legacy test expectations (e.g., `"Snap your progress"`, `"Day 1"` check-in sheet text).
3. `test/features/challenges/widget_setup_test.dart` (`3` failures): expects `'1/30 days'` vs `'1/3 meals'` + `RenderFlex overflow` in `phone_preview_stage.dart`.
4. `test/bottomnavigation_test.dart` (`2` remaining `DiscoverPage` Shimmer timer failures after fixing `DioClient.instance.init()`): `DiscoverPage` Shimmer animation schedules repeating timers during pumpAndSettle.
5. `test/challenge_progress_ui_test.dart` (`1` failure): expects `"Day 8 of 30"` header text after UI refactor.
6. `test/challenges_integration_regression_test.dart` (`1` failure): `"Day 8 of 30"` UI string drift.
7. `test/running_step3b3_3b5_test.dart` (`1` golden failure): visual golden pixel drift on macOS vs CI Linux/Figma baseline.
8. `test/running_group2_group3_ui_test.dart` (`1` golden failure): golden pixel drift after widget layout updates.
9. `test/discover_challenges_cache_test.dart` (`1` failure): `DiscoverPage` Shimmer active timer teardown assertion.
10. `test/rewards_challenges_mapping_test.dart` (`1` failure): expects `"Done ✓"` chip copy after challenges mapping update.
11. `test/running_meal_widget_w2_test.dart` (`1` golden failure): golden preview pixel drift.

*Concurrency note on `test/stage3b_moderation_visibility_test.dart`*: passes `19/19` in 6s standalone; under parallel `-j 2` host execution it experienced an intermittent test-runner async timer stall, avoided when running isolated (`flutter test test/stage3b_moderation_visibility_test.dart`).

## 3. Canonical Currency Fallback Drift (`wallet_service.py` — Owned by Tech Team Backend)
- **Root Cause:** `reference/backend_extraction/.../services/wallet_service.py:19,107` sets empty-table fallback `DEFAULT_SILVER_PER_GOLD = 100` (while `SILVER_PER_GOLD = 1000` is right below at line 21). Meanwhile Flutter `official_challenge_models.dart:692` & `challenge_hub_page.dart:1264` also fall back to `100` when `silverPerGold` is omitted (asserted explicitly by pre-existing `test/ucge_dynamic_challenge_test.dart:73-76`).
- **Resolution Delivered:** `canonical_integration_kit/patches/wallet_service_default_1000_silver_per_gold.patch` updates the canonical fallback to `1000` (keeping `currency_configurations` row versions and historical ledger transactions intact), verified by `wallet_currency_contract_test.py`. Tech team should apply this patch during canonical backend deployment and remove the legacy `100` fallback test/default in Flutter once coordinated.

## 4. Environment & External Cutover Items (Not Local Code Defects)
- `Pyrefly`: `0` errors across `customer_support/` with `1` pre-existing warning at `sqlite_reference.py:245` (`str(db_path)` kept for Python 3.9/3.10 path-like safety).
- `127.0.0.1` local QA reference DB (`support_reference.db`) and Web Admin `DevPreviewHarness` are strictly test/QA fixtures and **must not** be deployed to staging/production.
