# Health Tribe — Master Release Acceptance & Reproducible Closure Report (`rc/release-hardening-closure-20261219`)

- **Release Decision:** **`CLOSURE_VERIFIED (P0-RC3-01 through P1-RC3-09)` — `HOLD FOR DEVICE UAT & EXTERNAL WINDOWS SKU SEEDS (P0-RC3-10)`**
- **Release Branch & Local Tag:** `integrate/unified-social-identity` / `rc/release-hardening-closure-20261219` (local only — zero remote pushes, zero staging/production deployments, zero real financial transactions)
- **FigJam Independent Review Board:** `B4C86YuOYis9tS9psaoQGJ` ([`50:2330`](https://www.figma.com/board/B4C86YuOYis9tS9psaoQGJ?node-id=50-2330) & [`24:2277`](https://www.figma.com/board/B4C86YuOYis9tS9psaoQGJ?node-id=24-2277), updated and visually verified via `figjam_50_2330_rc3_review.png`)
- **Locked Currency Policy:** `1 Gold Coin = 1,000 Silver Coins = INR 1` (historical ledger compatibility preserved; official Running Rewards disabled)

---

## 1. Authoritative Git Reproducibility Manifest

Every bundle and cumulative binary patch in [`bundles/`](bundles/) and [`patches/`](patches/) was exported directly from clean (`dirty: 0`) repositories on `integrate/unified-social-identity` and verified by clean scratch replay (`git apply --binary` and `git fetch` from incremental bundle onto declared base commits) inside [`logs/REPRO_CHECK_REPORT.txt`](logs/REPRO_CHECK_REPORT.txt):

| Repository | Declared Base Commit (Full SHA-1) | Final HEAD & Tag Commit (Full SHA-1) | Verified HEAD Tree Hash | Replay Check |
|---|---|---|---|---|
| `canonical_repositories/backend` | `1af03b617b47d5b8635204835eccb509c30fec9a` | `883420d4f7c1f46ea33072326c2e9cb32fdc165f` | `54246bb0403555fc2ab718e93a6d5b7a75e1ce79` | `PASS` (`patch_tree == bundle_tree == HEAD^{tree}`) |
| `canonical_repositories/admin` | `ae812ead998a8576f76bd1a29cc0fa3abf17cdb0` | `fbbffd0a53db60695bc1d663074471847f42c3e4` | `bf6176ded25c50cbac5e58890eb617e1ce08e776` | `PASS` (`patch_tree == bundle_tree == HEAD^{tree}`) |
| `canonical_repositories/app` | `82db3782b38985b8a6b4602caf3197295caf6128` | `13ff06d8de12b28cbc9eb1488eb3dc43adcb7733` | `db85427d476bae76082dc3b567b2ab4a13bb925b` | `PASS` (`patch_tree == bundle_tree == HEAD^{tree}`) |

> **Base Hash Correction Note (`P1-RC3-09`):** Earlier documentation misprinted the truncated/duplicated Flutter base hash; the verified exact base commit hash in `canonical_repositories/app` is `82db3782b38985b8a6b4602caf3197295caf6128`.

---

## 2. Independent Review Findings Closure (`P0-RC3-01` .. `P0-RC3-10`)

| Gate | Finding | Resolution Summary | Verification Evidence | Status |
|---|---|---|---|---|
| `P0-RC3-01` | Refund identity matching & settlement safety | `repositories/commerce_orders.py` & `integrations/payment.py` now enforce 5-tuple refund identity (`intent_id + payment_id + currency + amount + unique gateway_refund_id`, never amount-only), distinguish `PROCESSING` / `PROVIDER_PENDING` / `REFUNDED` / `FAILED` / `MANUAL_REVIEW` (`pending != settled`), fail closed on lookup failure (`GATEWAY_REFUND_LOOKUP_FAILED`), enforce `attempt_token` + `lease_expires_at` worker fencing (`409 COMMERCE_REFUND_IN_FLIGHT`), send `X-Razorpay-Idempotency`, paginate `fetch_razorpay_refunds_for_payment(count=100, skip=...)`, record immutable `commerce_late_capture_refund_events`, and converge `refund.created`/`processed`/`failed` webhooks. | `test_p0_rc3_01_refund_identity_matching_pending_states_fencing_and_webhooks` + `13/13` in `test_club_p0_payments_commerce_governance_adversarial.py` | **CLOSED** |
| `P0-RC3-02` | Recovery cannot infer deletion (`20261219_02` & recovery script) | Hardened `20261219_02`, `20261219_03`, `20261219_04`, and `recover_20261219_02_erased_commercial_plans.sql`: dry-run manifest by default, signed allowlist + exact tier/plan/version/digest/event correlation, missing backup quarantines into `club_commercial_recovery_quarantine`, scalar `jsonb_typeof` array element guards, and preservation of intentionally free, disabled, revoked, and post-02 modified tiers. | `logs/mig_verify_report.txt` (`ALL_RC3_MIGRATION_AND_RECOVERY_CHECKS_PASSED` — DOWN `04→01`, UP `01→04`, malformed scalar JSON, and 2-run byte-identical allowlist recovery with 1 audit event) | **CLOSED** |
| `P0-RC3-03` | Commercial approval provenance & immutable snapshots | `20261219_04` adds `commercial_plan_digest`, `club_ecosystem_snapshots.payload_sha256`, and `fn_club_snapshots_immutable_payload`; `services/club_config_service.py::upsert_club_tier` blocks Maker self-approval without Checker and rejects scalar JSON array elements; `approve_club_draft_snapshot` stamps exact tier/plan/version/digest/event correlation. | `test_p0_rc3_03_maker_edit_cannot_self_grant_commercial_approval` + `Club P0` suite | **CLOSED** |
| `P0-RC3-04` | Admin `GET /api/admin/commerce/checkouts/late-capture-refunds` contract | Enforces `stage3.club.view`, typed `LateCaptureRefundListResponse` (`filtered_summary`, `global_summary`), strict UUID/status/limit(`1..200`)/offset validation, `currency='INR'`, `refund_paise > 0`, `provider_payment_id` & `gateway_refund_id` uniqueness, and secret/token redaction (`sanitized_error`, `sanitized_metadata`). | `test_p0_rc3_04_05_admin_refund_queue_and_retry_contracts` + Admin `107/107` Vitest | **CLOSED** |
| `P0-RC3-05` | Admin `POST /api/admin/commerce/checkouts/late-capture-refunds/{refund_id}/retry` | Enforces `stage3.club.publish` (+ `stage3.club.approve` when `override_approved=true`), typed `LateCaptureRefundRetryRequest` (`StrictBool` rejects string `'false'`/`'true'`, trimmed `reason >= 5`, `UUID attempt_token`), blocks active worker lease overrides (`409 COMMERCE_REFUND_IN_FLIGHT`), and appends immutable audit event rows. | `test_p0_rc3_04_05_admin_refund_queue_and_retry_contracts` + Admin `ClubEcosystemPanel.tsx` (`107/107` Vitest, `0` TS errors, Vite `12.83s`) | **CLOSED** |
| `P0-RC3-06` | Base vs RC regression triage & raw logs | Compared Base (`1af03b6` backend failing subset `25 failed / 63 passed`; `82db378` Flutter failing files `101 passed / 19 failed`) against RC under identical env (`APP_ENV=local`, `LOCAL_STORAGE_ENABLED=true`, `LOCAL_JWT_SECRET`, isolated PG17). Backend RC: **`896 passed, 19 failed, 34 skipped, 21 subtests passed`** (`19/19` present in base + 7 DB commerce tests fixed + `test_phase5_catalog_media::test_05` passes with `PUBLIC_API_BASE_URL`). Flutter RC: **`+971 ~2 -19`** (`19/19` present in base + 1 new parity pass). | [`REGRESSION_FAILURE_DISPOSITION_MATRIX.csv`](REGRESSION_FAILURE_DISPOSITION_MATRIX.csv), [`logs/backend_full_regression_log.txt`](logs/backend_full_regression_log.txt), [`logs/flutter_full_regression_log.txt`](logs/flutter_full_regression_log.txt), [`logs/admin_tsc_vitest_build_log.txt`](logs/admin_tsc_vitest_build_log.txt) | **CLOSED** |
| `P1-RC3-07` | Smart recommendations across all 8 placements & Admin governance | Verified live HTTP `POST /api/recommendations/context` across all 8 placements (`NUTRITION_INSIGHTS`, `MEAL_IDEAS`, `MEAL_PLAN`, `GROCERY_LIST`, `KLIK_POST_LOG`, `YAP_CHAT`, `POST_RUN`, `FITNESS_INSIGHTS`, `DISCOVER`), explainability (`why_this`/`approved_reason`), allergy suppression, missing-mapping fail-closed (`allow_cold_start_fallback=False`), consent opt-out/cache reset, and Maker-Checker kill-switch (`kill_switch_enabled` + `expected_version_lock` + `reason`). | `test_p1_rc3_07_recommendation_all_8_placements_live_e2e_governance` (`4/4` RC3) + `test_phase6_recommendation_intelligence.py` (`8/8`) + `test_recommendation_taxonomy_and_outcomes.py` (`1/1`) | **CLOSED** |
| `P1-RC3-08` | Figma ↔ Flutter parity (`M00–M14`, `W00–W02`, `C03`, `R00–R12`, `Guide`, `Hike`) | Updated `KlikFitnessCombinedScreen` (`12781:7631`) with light header, `Activity & hydration`, yellow `Today` hero card (`workout_character_12881_9537.svg`), 3 summary tiles, stacked activity rows, soft-green `Activity source` (`Synced readings can't be edited.`), `#14AE5C` `Back to KliK journeys` CTA (`GUIDE_fitness` upgraded to **`PASS`**). Expanded `R00–R12` + `C03` + `M00–M14` + `W00–W02` individually with `E09 → R09 (12787:6681)` crosswalk and per-frame test references. | [`FIGMA_NAMED_FRAME_PARITY_MATRIX.csv`](FIGMA_NAMED_FRAME_PARITY_MATRIX.csv), `test/club_p0_closure_widget_test.dart`, `test/club_ecosystem_config_test.dart`, `test/final_closure_screens_test.dart` (`12/12` pass), `flutter analyze lib` (`0` issues) | **CLOSED (STATIC)** |
| `P1-RC3-09` | Evidence integrity, OpenAPI export & SHA-256 manifest | Exported `OPENAPI_SCHEMA.json` & `OPENAPI_SCHEMA_WITH_SHOPIFY.json` (**`1,144` paths / `1,390` ops / `626` schemas**), updated [`FEATURE_AND_API_TRACEABILITY_MATRIX.csv`](FEATURE_AND_API_TRACEABILITY_MATRIX.csv), attached all raw logs and bundles/patches, computed `SHA256SUMS.txt` last, and verified cleanly inside `/tmp` unpack. | `OPENAPI_SCHEMA.json`, `SHA256SUMS.txt`, `REPRO_CHECK_REPORT.txt` | **CLOSED** |
| `P0-RC3-10` | Integrated release gates, OMS slot 05 & sibling regression | Verified PG17 chain `20261219_01..04` + host OMS `uniware_shiprocket` slot `05` (`UP→DOWN→UP`); updated `uniware_shiprocket/docs/DATABASE_MIGRATION_REVIEW.md` to `20261219_05_unified_oms_logistics.sql`; ran sibling suites: `shopify/run_regression.py` (`364 passed`), `customer_support/run_support_regression.py` (`200 passed`), `uniware_shiprocket/commerce_integrations/tests` (`122 passed`); Discovery 500-row `EXPLAIN ANALYZE` (`Execution Time: 0.261 ms`, `Bitmap Index Scan`); built iOS `Runner.app` (`28.6s`). | `logs/discovery_500_benchmark.txt`, `logs/flutter_ios_build_log.txt`, `logs/flutter_toolchain.txt`, `logs/ios_devices.txt` | **OPEN_DEVICE_GATES** |

---

## 3. Verification Summary Across Stack

1. **Backend (`canonical_repositories/backend` @ `883420d`):**
   - Full `pytest tests/`: **896 passed, 19 failed, 34 skipped, 21 subtests passed** in `122.66s` (with `PUBLIC_API_BASE_URL=http://127.0.0.1:8000` separately verified in `test_phase5_catalog_media.py` + `test_profile_avatar_media.py` to pass `12/13`, resolving `test_profile_avatar_media::test_05`). All 19 failures match base `1af03b6` (`100%` `in_base=True`); `7` DB commerce tests fixed since `1af03b6`.
   - OpenAPI schemas (`OPENAPI_SCHEMA.json` & `OPENAPI_SCHEMA_WITH_SHOPIFY.json`): **`1,144` paths / `1,390` operations / `626` schemas** (includes `LateCaptureRefundListResponse` & `LateCaptureRefundRetryRequest`).
   - PG17 scratch migration & recovery verification (`logs/mig_verify_report.txt`): `20261219_04→01` DOWN, `01→04` UP, malformed scalar JSON arrays, quarantine & 2-run byte-identical allowlist recovery -> `ALL_RC3_MIGRATION_AND_RECOVERY_CHECKS_PASSED`.
   - Discovery 500-row `public.profiles` `EXPLAIN ANALYZE` (`logs/discovery_500_benchmark.txt`): `Planning Time: 0.220 ms`, **`Execution Time: 0.261 ms`** (`Bitmap Index Scan on idx_profiles_public_discovery_filter`, `shared hit=14`).
2. **Web Admin (`canonical_repositories/admin` @ `fbbffd0`):**
   - `npx tsc --noEmit`: `0` errors.
   - `npx vitest run`: **`18 files / 107 tests passed`**.
   - `npm run build`: `vite build` clean in `12.83s` (`dist/`, PWA precache `167` entries).
3. **Flutter App (`canonical_repositories/app` @ `13ff06d`):**
   - `flutter analyze lib`: **`No issues found!` (`3.4s`)**.
   - `flutter test -j 1` (full suite): **`+971 ~2 -19`** (`971 passed, 2 skipped, 19 pre-existing failures`; `19/19` confirmed present in base `82db378`, `+1` new `GUIDE_fitness` Figma parity pass).
   - `flutter build ios --debug --no-codesign`: **`✓ Built build/ios/iphoneos/Runner.app` (`28.6s`)**.
4. **Sibling Commerce & Support Integrations:**
   - `shopify/run_regression.py`: **364 passed (`7.53s`)**.
   - `customer_support/run_support_regression.py`: **200 passed (`38.29s`)**.
   - `uniware_shiprocket/commerce_integrations/tests`: **122 passed (`2.48s`)**.
   - `uniware_shiprocket` OMS migration slot `05` on PG17 (`01→04` + OMS `UP→DOWN→UP`): **PASS**.

---

## 4. Remaining Open External Gates (`HOLD FOR DEVICE UAT`)

1. **Android SDK / Emulator / Physical Android Device:** `flutter doctor -v` (`logs/flutter_toolchain.txt`) reports `[✗] Android toolchain - develop for Android devices`. Android builds and on-device Android verification (Health Connect, Widget, Notification UAT) cannot execute on this host.
2. **Physical iOS Devices:** `xcrun devicectl list devices` (`logs/ios_devices.txt`) reports `Admin’s iPhone`, `Swaroopa’s iPhone`, and `iPhone` as `unavailable` (zero USB/paired physical devices reachable). On-device iOS testing (HealthKit, Live Activities, WidgetKit, Push, Razorpay SDK webview, Microphone/Camera) requires physical iPhone hardware; note also `Runner.app` iOS Simulator arm64 limitation due to Google MLKit transitive pods.
3. **External Windows `earthed-soul` SKU Fixture (`3` tests):** `test_commerce_integration_offline_acceptance.py` `test_07`, `test_08`, and `test_10` fail locally because target SKU `3c2ae773-74ed-4934-8951-66f6615b6573` for `earthed-soul.myshopify.com` belongs to the external Windows DB seed.
