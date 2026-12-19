# Health Tribe RC4.4 Unified Commerce Delta Handover & Interactive Acceptance Report

**Date:** 2026-12-19
**Audience:** Agent 1 (`integrate/rc4.4-final-consolidation` / `integrate/rc4.4.1-corrective-candidate`) & Release Approvers
**Scope:** Selective delta integration of RC4.3 commerce hardening (`ba905676` backend, `30286c46` admin, `d6cc0681` flutter) onto Agent 1's consolidated **RC4.4** release (`5588c7eb` backend, `eda3cc1a` admin, `567ad295` / `f1d902dd` app), fail-closed closure of manual `PROVIDER_VERIFIED` & `UNRESTRICTED_VERIFIED` arbitrary-source activation, isolated Chrome interactive Web Admin E2E, live-HTTP Flutter widget E2E, and post-commit RC4.4 regression gates.

---

## 1. Verified Candidate Commits, Worktrees & Delta Patches

> `/Users/nirmalapanchole/health-tribe-rc4-4-consolidation/*` was left 100% untouched. All work ran in dedicated RC4.4 closure worktrees.

| Workstream | Base Commit (Agent 1 RC4.4) | Delta Candidate HEAD | Isolated Worktree / Branch | Clean Additive Patch |
|---|---|---|---|---|
| **Backend** | `5588c7eb4780ef914ccb09ed7708b93ba4d00732` | `4c218e0a45cf169136ec01fbf8964c8001513b77` | `/Users/nirmalapanchole/health-tribe-rc4-4-commerce-backend` (`rc4.4/commerce-closure-backend`) | `docs/H2B_RC4_4_COMMERCE_DELTA.patch` (23,510 bytes; `git apply --check` OK) |
| **Web Admin** | `eda3cc1a925efc69885d458d7a27737c88ec380e` | `c1b15f688591b7c61b649d13ac4c212a510d5fec` | `/Users/nirmalapanchole/health-tribe-rc4-4-commerce-admin` (`rc4.4/commerce-closure-admin`) | `docs/H3_ADMIN_RC4_4_COMMERCE_DELTA.patch` (8,584 bytes; `git apply --check` OK) |
| **Flutter App** | `567ad2953948945d2ddf8030db17960a53cc1545` (`rc4.4.1` HEAD `f1d902dd` noted) | `567ad2953948945d2ddf8030db17960a53cc1545` (zero delta needed) | `/Users/nirmalapanchole/health-tribe-rc4-4-commerce-app` (detached) | None required — 3-way diff confirmed `lib/features/commerce/*` & commerce tests already aligned (with RC4.4 `LegalDocumentViewerScreen` preserved in `cart_screen.dart`). |

---

## 2. Selective Delta & Security Closure Summary

1. **Auth Login / Session Role & Partner Grants (`routers/auth.py`):**
   - Merged direct-PostgreSQL lookup on `public.commerce_integration_role_grants` into `/api/auth/login` and `/api/auth/session` (strictly gated on `HT_COMMERCE_OPS_ENABLED=1`) while keeping all RC4.4 OTP/Cognito hardened flows untouched.
2. **Shopify TrailMiddleware & Route Normalization (`routers/commerce_shopify.py`):**
   - Added `_ShopifyRouteTemplateNormalizer` and `_attach_shopify_trail_middleware` without altering `main.py` (`legal_router`, AASA/deep links, native billing) or `shopify/`.
3. **Notifications Compatibility (`integrations/notification_delivery.py`):**
   - Restored `notification.setdefault("read", False)` while keeping RC4.4 `routers/notifications.py` intact.
4. **Fail-Closed Serviceability Provenance Gate (`admin_contracts.py`, `commerce_unified_integrations.py`, Admin `CI05`):**
   - Resolved the manual `UNRESTRICTED_VERIFIED` arbitrary-text gap alongside manual `PROVIDER_VERIFIED`:
     - `PUT /api/v1/commerce-ops/partners/{partner_id}/warehouses` rejects both manual `PROVIDER_VERIFIED` and manual `UNRESTRICTED_VERIFIED` with HTTP `422` (`COMMERCE_UNVERIFIED_SERVICEABILITY_PROVENANCE`).
     - Added server-controlled `verify_warehouse_provider_serviceability(...)` as the sole persistence path for provider-verified / unrestricted-verified modes.
     - Disabled both `PROVIDER_VERIFIED` and `UNRESTRICTED_VERIFIED` in the Admin `CI05` dropdown (`ConnectionsScreens.tsx`) and client validator (`commerceUnifiedOps.ts`).

---

## 3. Migration Sequence Integrity (`migrations/CANONICAL_POST_MANIFEST_ORDER.json`)

Preserved Agent 1's exact RC4.4 migration chain without overwrite or extra slots:
- `order 98`: `20261219_11_oms_h2a_schema_reconciliation`
- `order 99`: `20261219_12_snapshots_column_reconciliation`
- `order 100`: `20261219_13_unified_oms_h2a3_closures` (+ `_down.sql` guarded rollback)
- `order 101`: `20261219_14_rc4_4_policy_billing_and_otp_hardening` (+ `_down.sql`)

Disposable PG17.11 lifecycle (`test_evidence/rc44_pg17_lifecycle.log`):
- `_13` UP + repeat-UP: 100% baseline parity.
- `_14` UP + repeat-UP: 100% baseline parity.
- `_14` + `_13` clean DOWN: 100% baseline parity.
- `_13` + `_14` RE-UP: PASS.
- `_13` guarded DOWN on live `PROVIDER_VERIFIED` data: refused destructive rollback as designed.
- Post-test DB/cluster stop: `CLEANUP_EC=0`.

---

## 4. Acceptance Classification: Interactive Browser vs HTTP/Widget E2E vs Pending UAT

| Layer / Scope | Mode & Environment | What Was Executed & Observed | Evidence |
|---|---|---|---|
| **Web Admin Chrome Interactive E2E** | Isolated Chrome (`--user-data-dir=/tmp/ht_chrome_rc44_e2e` CDP `:9229`, normal Chrome profile untouched) against Vite `:5174` + FastAPI `:8010` + PG17 `:55433` | `tech@`: login -> `CI01` -> `CI02` (no creds) -> `CI03` CAS -> `CI05` dropdown excludes `PROVIDER_VERIFIED` & `UNRESTRICTED_VERIFIED`, saves `ALLOWLIST [400001, 560001]` HTTP 200 + PG17 CAS increment -> `INV-SCREEN` -> `CI07` suborders -> `CI09` streams private `label.pdf` (77 bytes) & approves internal pickup (`pickup_approved=true`, `pickup_requested=false`) -> `CI10` & `CI11`.<br>`maker@`: `MAN-SCREEN` Read-Only CSV Preview (`read_only_preview=true`, 0 DB batch rows) -> Create Maker Batch (`f03f4fe8-62ea-4892-a088-4107ee936b73`), self-approve blocked by Maker/Checker guard.<br>`checker@`: `MAN-SCREEN` Commit Batch (`APPLIED`) -> `CI14` shows `SO-E2E-C34886` (`₹850.00` / `₹722.50`, `RECONCILED_PENDING_PAYOUT`, `Payout Triggered: No`) -> `POLICY-SCREEN`. | `test_evidence/rc44_chrome_e2e.log`<br>`test_evidence/screenshots/rc44_01..13*.png`<br>`test_evidence/live_e2e_http_trace.jsonl` (1,795 traced lines w/ `X-E2E-Run-Id`) |
| **Customer API + Security Gates + PG17** | FastAPI `:8010` + Loopback Sandbox `:18999` + PG17 `:55433` | Manual `PROVIDER_VERIFIED` & arbitrary `UNRESTRICTED_VERIFIED` rejected HTTP `422`; bundle gate enforced; unserviceable `600001` rejected; split physical order `afe80eed-...` across `WH-ALPHA-BLR` + `WH-BETA-2` (`commerce_integration_policy_snapshots` persisted `commission_amount_paise=12750`); digital cancel & refund (`6da16f8f-...`) HTTP 200. | `test_evidence/rc44_chrome_e2e.log`<br>`test_evidence/live_e2e_http_trace.jsonl` |
| **Flutter Web Chrome Probe** | Isolated Chrome (`:9229`) against `build/web` (`:8088`) | `PhoneLoginPage` rendered and accepted `9820001234`, but tapping `LOGIN` threw an uncaught JS error (`console_errors` on `main.dart.js`). Inspection of Agent 1's `lib/features/auth/screens/phone_login_page.dart:95,166,238` showed unguarded `dart:io` `Platform.isAndroid` calls without `kIsWeb` guard. Left Agent 1 OTP code untouched; flagged for Web target if Web customer login is enabled. | `test_evidence/screenshots/rc44_06_flutter_login.png`<br>`test_evidence/screenshots/rc44_07_flutter_otp_sent.png`<br>`test_evidence/rc44_chrome_e2e.log` |
| **Flutter Live-HTTP Widget E2E** | macOS Flutter engine (`LiveTestWidgetsFlutterBinding`) connected directly over HTTP to `:8010` + PG17 `:55433` (`X-E2E-Run-Id: rc44-flutter-live-ui`) | Authenticated buyer (`9820001234` / OTP `101010`), rendered `HealthTribeCart` with live Gold Coin Wallet (`992 GC`), `Pure Magnesium Glycinate` (`-₹127` GC) & `Organic Greens Blend` + RC4.4 Customer Policies link; tapped real Checkout CTA -> live `POST /api/commerce/checkout` -> rendered `CheckoutScreen` (`Pay ₹1,923`), `OrderDetailScreen` (split `ShipmentPanel`s), and `ProductCatalogueHubScreen`. Temp test removed afterward (`git status` clean). | `test_evidence/rc44_flutter_live_e2e.log`<br>`rc44_flutter_live_{cart,checkout,order_detail,discover}.png` |
| **Live Provider / Physical Device UAT** | **NOT EXECUTED** (Pending Approval & Staging Credentials) | Real Uniware, Shiprocket, Razorpay live keys, Apple/Google native billing store receipts, physical iOS/Android OTP autofill, AWS staging deploy/RDS. | Pending Staging & UAT Gate |

---

## 5. Post-Commit Verification & Transparent Failure / Skip Accounting

| Suite / Check | Post-Commit Result | Notes / Exact Failures & Skips | Log File |
|---|---|---|---|
| **Admin (`tsc` + `vitest` + `vite build`)** | `21/21` files, `122/122` tests PASS, `vite build` 11.44s (173 PWA entries) (`ADMIN_EC=0`) | Clean post-commit `c1b15f6`. *(Earlier parallel CPU run saw 1 timing flake in `delivery-policy-approval.test.tsx`; sequential re-run passed `122/122`.)* | `test_evidence/rc44_admin_vitest_and_build.log` |
| **Flutter (`analyze` + `test` + `build web`)** | `flutter analyze` 0 issues; `49/49` commerce/discover/RC4.4/Club tests PASS; `build/web` PASS | Run on `567ad29` (plus live-HTTP widget E2E `1/1` PASS). *(Agent 1 OTP `phone_login_page.dart` has pre-existing unguarded `Platform.isAndroid` on Web target.)* | `test_evidence/rc44_flutter_test_and_build.log`, `rc44_flutter_live_e2e.log` |
| **Standalone Shopify Allowlist** | `364/364` passed (`SHOPIFY_EC=0`, `shopify/.venv` Py 3.9.6) | Must run under `shopify/.venv` Py 3.9 (`3.12` saw 4 test timing/compat failures). | `test_evidence/rc44_standalone_regressions.log` |
| **Standalone Customer Support Allowlist** | `200/200` passed (`SUPPORT_EC=0`, `shopify/.venv` Py 3.9.6) | Must run under Py 3.9 (`test_python39_compatibility_and_zero_shopify_imports`). | `test_evidence/rc44_standalone_regressions.log` |
| **Standalone Uniware / Shiprocket** | `132/132` passed (`UNIWARE_EC=0`, Py 3.9.6 & Py 3.12) | Zero skips, zero failures. | `test_evidence/rc44_standalone_regressions.log` |
| **Backend RC4.4 Curated Matrix (`Flags OFF`)** | `116 passed, 9 skipped` (`FLAGS_OFF_EC=0`) | Skips: `4` sibling `Ecom-Integration` directory-name checks + `4` `HT_RUN_M*_PG_TESTS=1` opt-in guards + `1` `Need >=2 profiles/sellers` guard in `m1..m4_schema.py` (PG17 `_13/_14` verified via `pg17_rc44_runner`). | `test_evidence/rc44_backend_flags_off.log` |
| **Backend RC4.4 Curated Matrix (`Flags ON`)** | `116 passed, 9 skipped` (`FLAGS_ON_EC=0`) | Same 9 skips in `m1..m4_schema.py`. Covers `rc4_4_legal_firewall_billing_deeplinks`, `rc4_4_otp_android_closure`, `rc4_3_commerce_c01_c16_e2e`, Club, Wallet, Rewards, OTP/Cognito, Shopify host, `h2a..h2b`. | `test_evidence/rc44_backend_flags_on.log` |
| **Pre-Existing Baseline Note (Earlier Run)** | `160 passed, 1 skipped, 8 errors` | All `8` setup errors came from pre-existing `tests/test_phase6_recommendation_intelligence.py` (`setUpClass` FK missing `cat_protein_id = 615ff4c3-e62d-4705-9480-aacf1aac67ec` in base taxonomy seed). Left untouched per scope boundary. | Preserved in prior log history; reported transparently. |

---

## 6. Default-OFF Staging Feature Flag Posture

All 8 runtime backend flags & Admin UI gates remain **OFF by default**:
- `HT_COMMERCE_OPS_ENABLED=0`
- `HT_UNIWARE_ENABLED=0`
- `HT_SHIPROCKET_WRITES_ENABLED=0`
- `HT_SHIPROCKET_COD_ENABLED=0`
- `HT_UNIFIED_WORKERS_ENABLED=0`
- `HT_APPLE_BILLING_ENABLED=0`
- `HT_GOOGLE_BILLING_ENABLED=0`
- `HT_NATIVE_BILLING_PRODUCTION_ENABLED=0`
- Admin `VITE_COMMERCE_OPS_UI_ENABLED=false` (defaults false in code/build config unless explicitly enabled in staging env)

---

## 7. Remaining Gates Before Live Cutover

1. **Agent 1 Consolidation & Push (Only on Release Approval):** Apply `docs/H2B_RC4_4_COMMERCE_DELTA.patch` and `docs/H3_ADMIN_RC4_4_COMMERCE_DELTA.patch` onto `integrate/rc4.4-final-consolidation` / `rc4.4.1`, or cherry-pick `4c218e0` and `c1b15f6`.
2. **Optional Web Customer Login Fix (Agent 1 OTP Owner):** Guard `Platform.isAndroid` with `!kIsWeb && Platform.isAndroid` in `lib/features/auth/screens/phone_login_page.dart` if Flutter Web customer portal will be served.
3. **Staging RDS / AWS Deploy & Sandbox UAT:** Apply `_11.._14` to staging RDS with automated backups, verify private S3 KMS buckets, then run controlled sandbox UAT for Uniware, Shiprocket, Razorpay, Apple/Google store receipts, and physical Android/iOS builds before enabling any flag.
