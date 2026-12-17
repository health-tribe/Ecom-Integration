# Known Defects, Root Causes & Ownership Split

## 1. Zero Unresolved Failures in Handed-Over Scope
All suites owned by **Customer Support (`customer_support/`, `199/199`)**, **Shopify Connector (`shopify/`, `364/364`, `281/281` hashes)**, **Engagement (`healthtribe_engagement/`, `80/80`)**, **Care Intelligence & Shared ML (`healthtribe_care_intelligence/`, `62/62`)**, **Customer Care + ML + Reconciliation Flutter (`Health-Tribe-App-integration/`, `58/58` + `101/101` w/ UCGE/Commerce/OfflineSync/Stage3B + `10/10` live local HTTP E2E + `16/16` UCGE)**, **Modular Web Admin (`web_admin_customer_support/`, `8/8` Vitest + `tsc` + Vite + `13` Chrome PNG screenshots)**, and **Canonical Integration Kit (`52`-table/`80`-index PG 17 DDL + `wallet_currency_contract_test.py`)** pass **100%**.

## 2. Host Flutter Pre-Existing Unrelated Failures (`17` documented drifts — Owned by Tech Team Mobile)
These unrelated failures existed in `Health-Tribe-App-integration/test/` under `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8000` (existing host tests were NOT weakened or suppressed):
1. `test/onboarding_unification_test.dart` (`1` failure): expects 1 `"kcal"` widget; `KlikInsightPage` renders 2.
2. `test/challenge_hub_dynamic_test.dart` (`4` failures): widget copy mismatch vs legacy expectations.
3. `test/features/challenges/widget_setup_test.dart` (`3` failures): `'1/30 days'` vs `'1/3 meals'` + `RenderFlex overflow`.
4. `test/bottomnavigation_test.dart` (`2` `DiscoverPage` Shimmer repeating-timer assertions).
5. `test/challenge_progress_ui_test.dart` (`1` failure): `"Day 8 of 30"` header text drift.
6. `test/challenges_integration_regression_test.dart` (`1` failure): `"Day 8 of 30"` UI string drift.
7. `test/running_step3b3_3b5_test.dart` (`1` golden failure): macOS vs Linux golden pixel drift.
8. `test/running_group2_group3_ui_test.dart` (`1` golden failure): golden pixel drift.
9. `test/discover_challenges_cache_test.dart` (`1` failure): `DiscoverPage` Shimmer timer teardown assertion.
10. `test/rewards_challenges_mapping_test.dart` (`1` failure): `"Done ✓"` chip copy drift.
11. `test/running_meal_widget_w2_test.dart` (`1` golden failure): visual preview pixel drift.

*Concurrency notes:* `test/running_offline_sync_test.dart` (`Group B`) timing sensitivity under `-j 2` was resolved via reactive `waitUntil` polling and passes **`13 / 13`** (both standalone and in `-j 2`); `test/stage3b_moderation_visibility_test.dart` passes **`19 / 19`** standalone and in integrated `-j 1` runs (note: running the full 100+ test-file host suite under `-j 2` can contend on final isolate teardown around `stage3b`). `test/customer_support_local_backend_e2e_test.dart` skips cleanly (`1` skipped) when `HT_TEST_BACKEND_URL` is unset, and passes **`10 / 10`** when pointed at `local_support_ref_server.py`.

## 3. Canonical Currency Fallback Reconciliation (`1 Gold = 1,000 Silver`)
- **Canonical Backend (`wallet_service.py` — Pending Tech Team Merge):** `canonical_integration_kit/patches/wallet_service_default_1000_silver_per_gold.patch` updates empty-table fallback `DEFAULT_SILVER_PER_GOLD = 100` -> `1000` while preserving existing `currency_configurations` and ledger history (`wallet_currency_contract_test.py` OK).
- **Flutter Challenges (`official_challenge_models.dart` — RESOLVED & TESTED):** `1000:1` default fallback applied without mutating explicit historical `silver_per_gold` / `silver_per_gold_snapshot` values (`16/16` UCGE tests passing; exported in `flutter_ucge_default_1000_silver_per_gold.patch`).

## 4. Resolved ML/P0, Callback, Admin & Workstation Blockers
- **Backend ML Safety, Candidate Privacy & Durable Automatic P0 Escalation:** `BACKEND_ML_CORRECTIONS.patch` logic (`ML-05..07`), strict `ml_kit_candidates` URI/OTP/PIN/free-text stripping, and automatic P0 ticket + `q-safety` routing + `CHAT_P0_ESCALATION_PENDING` outbox crash recovery implemented and verified (`10/10` in `test_ml_safety_p0_durability_and_privacy.py`).
- **Authoritative `Asia/Kolkata` `09:00–18:00` 3-Slot Callbacks:** Backend, PostgreSQL 17 DDL, Flutter UI/controller/repository, and Web Admin `CallbacksConsoleScreen` updated to Mon–Fri `09:00–18:00` IST (Sat/Sun off unless configured), 3 scheduling windows (`09_12`, `12_15`, `15_18`), advisory `Any available window`, atomic `409` capacity limits, out-of-hours attempt restriction, and `legacy_out_of_hours` detection/reschedule.
- **Native Workstation SDK Blockers:** Android SDK & `iOS 26.5` Platform SDK are not installed on this workstation; physical device release gates in `NATIVE_DEVICE_TEST_RUNBOOK.md` must pass before enabling `CareIntelligenceFeatureFlags.masterEnabled = true`.
- **Static Analysis & Test Artifacts:** `Pyrefly`: `0` errors (`1` warning at `sqlite_reference.py:259`); `flutter analyze --no-fatal-infos`: `0` errors (`1` pre-existing info at `run_route_preview.dart:215`). Local QA fixture `support_reference.db` and Web Admin `DevPreviewHarness` must never be deployed outside dev/QA.
