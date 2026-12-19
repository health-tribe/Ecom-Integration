# Health Tribe — RC4.4 Final Consolidation & Release Assurance Report

**Release Candidate Tag:** `rc/rc4.4-release-consolidation-20261219` (Local Only — Zero Remote Pushes)  
**Branch:** `integrate/rc4.4-final-consolidation`  
**Prior Baseline:** `rc/rc4.3-release-consolidation-20261219` (`7cd1caec5e8e3dfaf2d700769f78b09084feaa0a` / `bc3c771f597c9c10db67d2299e58ea710f238f29` / `fbbffd0a53db60695bc1d663074471847f42c3e4`)  
**Frozen Earlier Tags Preserved:** `rc/rc4.1-freeze-20261219`, `rc/rc4.2-release-consolidation-20261219`, `rc/rc4.3-release-consolidation-20261219`

---

## 1. Authoritative Consolidated Checkpoints

| Repository | Worktree | Branch | RC4.3 Base Commit | RC4.4 Final HEAD |
|---|---|---|---|---|
| Backend (`FastAPI`) | `/Users/nirmalapanchole/health-tribe-rc4-4-consolidation/backend` | `integrate/rc4.4-final-consolidation` | `7cd1caec5e8e3dfaf2d700769f78b09084feaa0a` | `5588c7eb4780ef914ccb09ed7708b93ba4d00732` |
| Flutter App | `/Users/nirmalapanchole/health-tribe-rc4-4-consolidation/app` | `integrate/rc4.4-final-consolidation` | `bc3c771f597c9c10db67d2299e58ea710f238f29` | `567ad2953948945d2ddf8030db17960a53cc1545` |
| Web Admin (`React/Vite`) | `/Users/nirmalapanchole/health-tribe-rc4-4-consolidation/admin` | `integrate/rc4.4-final-consolidation` | `fbbffd0a53db60695bc1d663074471847f42c3e4` | `eda3cc1a925efc69885d458d7a27737c88ec380e` |

All three worktrees are completely clean (`git status -s` empty) and locally tagged `rc/rc4.4-release-consolidation-20261219`. No remote git pushes, staging/production mutations, AWS changes, or live third-party provider charges were executed.

---

## 2. Executive Domain Go / No-Go Decisions

Full tabular details are provided in `matrices/DOMAIN_GO_NO_GO_DECISION.csv` and `matrices/EXTERNAL_AND_DEVICE_GATES_REGISTER.csv`.

| Domain | Decision | Local Code & Test Status | Blocking External / Device Gate |
|---|---|---|---|
| **Android OTP Login** | `GO_FOR_STAGING_DEV_QA` | `VERIFIED_LOCAL` (`12` backend + `9` Flutter tests) | `EXT-01`, `DEV-01` (live MSG91 DLT SMS + Cognito `CUSTOM_AUTH` on physical Android) |
| **Legal Hub & Platform Compliance** | `GO_FOR_STAGING_DEV_QA` | `VERIFIED_LOCAL` (`4` backend + Flutter + Admin tests) | `LEG-01` (legal copy + statutory CIN/GSTIN/FSSAI/Grievance Officer details before prod) |
| **Recommendation Engine & Data Firewall** | `GO_FOR_STAGING_WITH_FIREWALL` | `VERIFIED_LOCAL` (`user_vitals`/`hlth_issues`/`doc_limits`/HealthKit blocked) | `NONE` |
| **Club Construct & Wallet Loyalty** | `GO_FOR_STAGING_DEV_QA` | `VERIFIED_LOCAL` (fixed 1 Gold = 1,000 Silver = INR 1, no cash withdrawal) | `DEV-01`/`DEV-02` + App Store 3.1.1 external sign-off for paid Club tiers |
| **Native App Billing (StoreKit / Play)** | `NO_GO_PRODUCTION_HOLD_FLAG_OFF` | `VERIFIED_LOCAL` (`HT_APPLE_BILLING_ENABLED=0`, `HT_GOOGLE_BILLING_ENABLED=0`) | `EXT-03`, `EXT-04` (App Store Connect IAP IDs + JWS, Play Service Account + RTDN) |
| **Physical Commerce (Shopify + Razorpay)** | `CONDITIONAL_GO_STAGING` | `VERIFIED_LOCAL` (`364/364` Shopify + C01–C16) | `EXT-02` (live/staging Razorpay webhook secrets + merchant OAuth tokens) |
| **Uniware & Shiprocket OMS/Logistics** | `NO_GO_PRODUCTION_HOLD_FLAG_OFF` | `VERIFIED_LOCAL` (`132/132` OMS + H2B/H3/H4 behind OFF flags) | `EXT-06` (`HT_UNIWARE_ENABLED=0`, `HT_SHIPROCKET_WRITES_ENABLED=0`) |
| **Social / Buddy / Ping / Poke / Trek / Run V2** | `GO_FOR_STAGING_DEV_QA` | `VERIFIED_LOCAL` | `DEV-01`, `DEV-02`, `EXT-05`, `EXT-07`, `EXT-08` |
| **Internal P2P Peer Chat (`G23` / `S40`)** | `DEFERRED_APPROVED` | `isInternalPeerChatAvailable = false` | N/A |

---

## 3. Scope Delivered in RC4.4

1. **Uniware & Shiprocket H2B / H3 / H4 Three-Way Consolidation:**
   - Integrated Backend H2B (`6abd8de7`), Admin H3 (`1955dcd`), and Flutter H4 (`2570ab2d`) onto the final RC4.3 tree without regressing Agent 1 / Agent A / Agent B closures.
   - Resolved migration slot collision cleanly via `migrations/sql/20261219_13_unified_oms_h2a3_closures{,_down}.sql` (order `100` in `CANONICAL_POST_MANIFEST_ORDER.json`), fixed `TrailMiddleware` signature drift in `routers/commerce_shopify.py`, and fixed notification `read` `KeyError` in `routers/notifications.py`.
2. **Android OTP P0 Closure & Login UX Preservation:**
   - Backend (`services/otp_proof_ledger.py`, `services/otp_login_service.py`): retryable wrong OTP up to 5 attempts -> `'locked'`, upstream 5xx fail-closed `503` via `mark_uncertain()`, and 15-second resend supersede (`429` before cooldown).
   - Flutter: `SmsUserConsent` fallback in `MainActivity.kt`, international `0091`/`+91`/`+91 0...` normalization in `phone_number_formatter.dart` and `delete_account_page.dart`, preserved `#F7F6F2` + `#14AE5C` `PhoneLoginPage` layout with concise inline Legal notice below CTA, and backend `terms`/`privacy` acceptance recording upon verified OTP login in `otp_page.dart`.
3. **Canonical Legal, Customer Policies, Consent & Grievance Hub:**
   - Additive migration `20261219_14_rc4_4_policy_billing_and_otp_hardening{,_down}.sql` (order `101`) adding 7 Legal Hub tables (`legal_documents`, `legal_document_versions`, `user_legal_acceptances`, `user_purpose_consents`, `legal_grievance_requests`, `transaction_policy_snapshots`, `legal_policy_audit_log`), OTP ledger extensions, and Native Billing tables/columns.
   - Full Backend (`repositories/legal_policies.py`, `services/legal_policies_service.py`, `routers/legal_policies.py`), Web Admin (`LegalPolicyManagerPanel.tsx`, `CanonicalPolicyPage.tsx`, `/legal` & `/eula`..`/grievance` routes), and Flutter (`lib/features/legal/`, Settings, Cart, Login) integration.
4. **Recommendation Platform Policy Data Firewall & Catalog Queue Fix:**
   - Blocked `user_vitals`, `hlth_issues`, `doc_limits`, and HealthKit/Health Connect `gulp_water_logs` from entering recommendation evaluation or sponsorships (`repositories/recommendations.py`, `schemas/stage3_config.py`, `services/stage3_config_service.py`, `services/recommendation_engine.py`, Admin `RecTaxonomyTagsPanel.tsx`).
   - Ordered `get_unmapped_catalog_report()` (`services/recommendation_taxonomy_service.py`) by `updated_at DESC NULLS LAST, name ASC` so newly added products appear immediately in Admin unmapped catalog audits.
5. **Native Billing Foundation & Deep-Link / AASA Parity:**
   - Implemented `services/native_billing_service.py`, `routers/club_config.py` native routes, and Flutter `NativeBillingService` strictly gated off by default (`HT_APPLE_BILLING_ENABLED=0`, `HT_GOOGLE_BILLING_ENABLED=0`, `HT_NATIVE_BILLING_PRODUCTION_ENABLED=0`).
   - Unified `ShareLinkService.baseUrl = 'https://healthtribe.co.in'` (including `stories_page.dart`, `meal_logged_reward_sheet.dart`, `meal_share_sheet.dart`), expanded AASA routes in `buddy_ping_poke_service.py`, and wired `orders`, `product`, `commerce`, `partner`, `brand`, `legal`, `privacy`, `terms`, `delete-account` in `NavigationIntentResolver` & `DeepLinkService`.
6. **Test Flavor Isolation & Regression Closure:**
   - Added `dart_test.yaml` (`dev_flavor` tag), `test/rc4_4_prod_safety_guards_test.dart`, `klik_insight_page.dart` wheel interaction guard, regenerated verified Flutter `3.44.6` goldens (`goldens/w2/*.png`, `goldens/club_p0/01_club_redemption_store.png`), and updated `WalletActivityScreen` (`SingleChildScrollView` + `Column`) for clean small-viewport rendering.

---

## 4. Exact Post-Final-Edit Verification Results

| Component / Check | Command / Environment | Observed Exact Result | Notes / Exceptions |
|---|---|---|---|
| **Backend Targeted Closures (22 suites)** | `pytest -q` (`APP_ENV=local`, PG17 `healthtribe_rc4_4_consolidation_test`) | **108 passed, 0 failed** (`25.17s`) | Covers RC4.4 OTP/Legal/Firewall/Billing, H2A/H2B OMS, C01–C16, Social, Refunds, Recommendations, Club P0, Media/Trek |
| **Backend Cognito Identity / CHIA** | `pytest -q` (`APP_ENV=test`, 2 Cognito files) | **9 passed, 0 failed** (`0.55s`) | `test_auth_identity_behavioral_regression.py`, `test_chia_login_integration.py` |
| **Backend Media / Avatar (:8000 URL)** | `pytest -q` (`APP_ENV=local`, `PUBLIC_API_BASE_URL=http://127.0.0.1:8000`) | **12 passed, 0 failed** (`5.95s`) | `test_phase3_media_modules.py`, `test_profile_avatar_media.py` |
| **Backend Full Sweep** | `pytest -q tests` (`APP_ENV=local`, single pass `/tmp/rc44_pytest_final.log`) | **938 passed, 30 failed, 35 skipped, 21 subtests passed** (`138.23s`) | 30 failures reconciled: 17 pre-cloned DB `uq_ci_connections_one_active_per_seller_role` fixture conflicts (`after_sales`/`offline_acceptance`/`order_dispatch`), 9 `APP_ENV=test`/pre-`CUSTOM_AUTH` OTP assertions, 2 live-server HTTP integration CLI scripts, 2 `PUBLIC_API_BASE_URL` port `:8000` vs `:8891` assertions. Zero RC4.4 regressions; see `BACKEND_SKIPPED_AND_EXCLUDED_REGISTER.csv`. |
| **Fresh DB Migration Replay (`11..14`)** | `psql` (`healthtribe_rc4_4_fresh_mig_test`) | **PASS** | Verified `11..14 UP -> idempotent 13..14 UP -> 14..13 DOWN -> 13..14 RE-UP` cleanly |
| **OpenAPI & PG17 Schema Export** | `main.app.openapi()` & `pg_dump --schema-only` | **1,168 paths / 1,415 ops / 644 schemas** | PG17: **337 public / 52 support / 1 auth** tables (`+11` public tables vs RC4.3) |
| **OMS (`uniware_shiprocket`)** | `pytest -q uniware_shiprocket` | **132 passed, 0 failed** (`3.57s`) | Executed cleanly against isolated test suite |
| **Shopify Connector (`shopify`)** | `shopify/.venv/bin/python shopify/run_regression.py` | **364 passed, 0 failed** (`13.05s`) | Requires Python 3.9 `shopify/.venv` (`360/364` on mismatched Python 3.12 env) |
| **Customer Support (`customer_support`)** | `shopify/.venv/bin/python -m pytest -q customer_support/tests` | **200 passed, 0 failed** (`38.08s`) | Enforces Python 3.9 runtime (`199/200` on Python 3.12 env) |
| **Web Admin (`admin`)** | `npx tsc --noEmit && npm test -- --run && npm run build` | **0 TS errors; 21/21 Vitest files (122/122 tests) passed; Vite built in 15.05s** | PWA precache: `173` entries (`11,517.36 KiB`) |
| **Flutter Static Analysis** | `flutter analyze lib/` + targeted test analysis | **No issues found** | Clean across `lib/` and all RC4.4 tests |
| **Flutter Prod-Default Suite (`-x dev_flavor`)** | `flutter test -j 1 -x dev_flavor` | **998 passed, 2 skipped, 0 failed** | Both skips require externally running live QA/test servers (`discover_product_live_http_integration_test.dart`, `customer_support_local_backend_e2e_test.dart`) |
| **Flutter Dev-Flavor Suite (`dev_flavor`)** | `flutter test -j 1 ... --dart-define=FLAVOR=dev` | **28 passed, 0 failed** | Covers `release_blockers_regression_test`, `discover_product_journey_test`, `customer_support_care_ml_integration_test` |
| **Flutter iOS Debug Build** | `flutter build ios --debug --no-codesign` | **PASS** (`Runner.app`, Xcode `77.9s`) | Unsigned iOS build verified; Android SDK absent in local macOS environment (`flutter doctor -v`) |

---

## 5. Handover Staging Contents & Verification Instructions

- `bundles/` — Git bundles (`backend_rc4_3_to_rc4_4.bundle`, `app_rc4_3_to_rc4_4.bundle`, `admin_rc4_3_to_rc4_4.bundle`) + `.diffstat.txt` from RC4.3 base commits. Verify cleanly with `git bundle verify <file>.bundle`.
- `matrices/` — `DOMAIN_GO_NO_GO_DECISION.csv`, `EXTERNAL_AND_DEVICE_GATES_REGISTER.csv`, `UNIFIED_CANONICAL_INTERACTION_TRACEABILITY.csv`, `BACKEND_SKIPPED_AND_EXCLUDED_REGISTER.csv`, `STAGING_DEPLOY_ROLLBACK_AND_OWNER_DECISIONS.md`.
- `migrations/` — `20261219_13_*.sql`, `20261219_14_*.sql`, and `CANONICAL_POST_MANIFEST_ORDER.json` (orders `68..101`).
- `memory/` — `PROJECT_MEMORY.md`, `memory.md`, `backend_memory.md`, `admin_memory.md`.
- `openapi_rc4_4.json`, `pg17_schema_rc4_4.sql`, `FEATURE_TRACEABILITY_MATRIX.csv`, `MASTER_RELEASE_ACCEPTANCE_REPORT.md`, and `SHA256SUMS.txt`.
