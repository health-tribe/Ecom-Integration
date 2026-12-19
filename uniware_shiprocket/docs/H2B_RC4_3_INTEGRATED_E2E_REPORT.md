# Health Tribe Unified Commerce — RC4.3 Integrated E2E & Release Acceptance Report

- **Date:** 2026-12-19
- **Candidate Workstreams (Isolated Branches — Canonical Repositories Untouched):**
  - **Backend H2B (`rc/h2b-rc4.3-unified-commerce-backend`):** `ba905676fde7207068c7d51b8ddadb60e9c90ba2` (rebased onto RC4.3 latest consolidation `7cd1caec5e8e3dfaf2d700769f78b09084feaa0a`; original `fb1f9d76` resolved to `fb1f9d76123b8f05c08be1532f13708ad0da5c79`; additive patch `docs/H2B_RC4_3_BACKEND_CANDIDATE.patch`, `810483` bytes)
  - **Web Admin H3 (`rc/h3-unified-commerce-admin`):** `30286c46afb0dc7b72b600006a2a84b9096d748a` (based on RC4.3 `fbbffd0a53db60695bc1d663074471847f42c3e4`; additive patch `docs/H3_ADMIN_RC_ADDITIVE.patch`, `243066` bytes)
  - **Flutter App H4 (`rc/h4-unified-commerce-app`):** `d6cc0681e8ac783032b4f9098ea2565efaeb29cb` (rebased onto RC4.3 `bc3c771f597c9c10db67d2299e58ea710f238f29`; additive patch `docs/H4_FLUTTER_RC_ADDITIVE.patch`, `176827` bytes)
- **Feature Flag Default Posture:** `HT_UNIWARE_ENABLED=0`, `HT_SHIPROCKET_WRITES_ENABLED=0`, `HT_SHIPROCKET_COD_ENABLED=0`, `HT_COMMERCE_OPS_ENABLED=0`, `HT_UNIFIED_WORKERS_ENABLED=0` (all 5 default OFF).

---

## 1. Execution Tier Separation (No Over-Claiming)

| Execution Tier | Scope Covered | Status | Evidence Log |
| :--- | :--- | :--- | :--- |
| **Mock-Contract & Standalone Unit/Widget Suites** | `uniware_shiprocket` (132), `shopify` allowlist (364), `customer_support` (200), H3 Admin Vitest + `tsc` + Vite build (120), H4 Flutter tests + `analyze` + `build/web` (70) | **PASSED** (0 failed across all 5 suites) | `uniware_shiprocket_tests.log`, `shopify_regression.log`, `customer_support_regression.log`, `h3_admin_vitest_and_build.log`, `h4_flutter_analyze_and_test.log` |
| **Canonical PG17 Lifecycle & Flag-Matrix Suites** | RC4.3 migration `20261219_13` UP / repeat-UP / clean DOWN (100% parity) / RE-UP / guarded DOWN; Flags-OFF (`128 passed, 1 skipped`); Flags-ON (`157 passed, 1 skipped`); Auth contract (`3/3`) | **PASSED** (0 failed; 1 documented path skip) | `h2b_rc43_pg17_lifecycle.log`, `h2b_rc43_flags_off.log`, `h2b_rc43_flags_on.log`, `h2b_rc43_auth_contract.log` |
| **Local Live Stack Cross-Client HTTP + Sandbox + PG17 E2E** | Live `uvicorn :8010` + Loopback Razorpay/Uniware/Shiprocket HTTP sandbox `:18999` + PG17 `:55433` (`verify_live_stack_e2e.py` exercising `/api/auth/login`, `/api/auth/session`, `/api/auth/verify-otp`, CI01-CI05 CAS & 422, bundle gate, pincode 600001->400001, multi-brand split checkout, loopback capture/refund, maker-checker billing CSV) | **PASSED** (`279` sanitized HTTP trace entries) | `h2b_rc43_live_stack_e2e.log`, `live_e2e_http_trace.jsonl` |
| **Interactive Chrome Browser DevTools UI Driving (`CI01–15`, `CM01–09`)** | Vite Admin `:5174` & Flutter `build/web` `:8088` launched cleanly against `:8010`; automated Chrome DevTools attachment blocked | **BLOCKED (`DevToolsActivePort` ENOENT)** — Chrome remote debugging (`chrome://inspect/#remote-debugging`) not enabled on host | Recorded in handover & FigJam manifest; no synthetic UI claim |
| **Staging Smoke Testing & Sandbox/Live Provider UAT** | AWS RDS migration, Secrets Manager creds, live Unicommerce/Shiprocket API mutations | **PENDING APPROVAL** | Awaits staging merge & credential provisioning |

---

## 2. E2E-01 .. E2E-06 Journey Matrix

| Journey | Coverage & Key Verification | Mode / Evidence | Result |
| :--- | :--- | :--- | :--- |
| **E2E-01: Release Preflight** | Slot `20261219_13` (`order: 100`) applied cleanly after RC4.3 `_12`; Flags-OFF (`128 passed, 1 skipped`); Flags-ON (`157 passed, 1 skipped`); Auth/RBAC/Club/Wallet/Support clean; Shopify `TrailMiddleware` baseline RED (`h2b_rc43_baseline_red_repro.log`) resolved (`3/3` Host HTTP GREEN); Notifications defensive `read` fix (`2/2` GREEN) | Real PG17 + FastAPI (`h2b_rc43_flags_off.log`, `h2b_rc43_flags_on.log`, `h2b_rc43_blockers_green.log`) | **PASS** |
| **E2E-02: Admin Partner Onboarding** | Live `/api/auth/login` + `/api/auth/session` resolve `technical_admin` / `operations_admin` / `finance_admin` / `customer_care` and `partner_ids`; `CI01–CI06` capabilities CAS `409` on stale generation, no leaked secrets/credentials, manual `PROVIDER_VERIFIED` blocked `422`, valid `ALLOWLIST` `[400001, 560001]` persisted; Admin Vitest `120/120` covers full UI form/CTA/CAS interactions | Live `:8010` + PG17 (`h2b_rc43_live_stack_e2e.log`) + Vitest (`h3_admin_vitest_and_build.log`) | **PASS** (Chrome click-through blocked) |
| **E2E-03: Customer Purchase** | OTP login (`9820001234` / `101010`), gated `BUNDLE` SKU rejected (`COMMERCE_CART_ITEM_INELIGIBLE`), unserviceable `600001` rejected before allocation, serviceable `400001` multi-brand cart (Alpha Qty 1 + Beta Qty 3 fallback to `WH-BETA-2`) w/ Gold coins (`1 Gold = 1000 Silver = 100p`) checked out (`201`), Razorpay order -> loopback capture recovery, `2` split PG packages created, stock decremented strictly (`-1`, `-3`); Digital-only checkout without delivery address; plus H2A.2/H2A.3 PG17 tests covering expiry/replay/drift/late-payment recovery | Live `:8010` + Sandbox `:18999` + PG17 (`h2b_rc43_live_stack_e2e.log`, `test_h2a2_red_green.py`, `test_h2a3_red_green.py`, `test_h2b_rc_integrated_e2e.py`) + Flutter `70/70` (`h4_flutter_analyze_and_test.log`) | **PASS** (Chrome click-through blocked) |
| **E2E-04: Fulfilment & Manual Operations** | Maker (`maker@healthtribe.test`) CSV preview (`BILLING_SETTLEMENT_IMPORT` v`1.0`) & batch upload against real sub-order ID, Maker self-approval blocked (`403`/`409`), Checker (`checker@healthtribe.test`) approval committed; `132/132` standalone + `test_h2b_rc_integrated_e2e.py` covering Uniware pull, pickup approval separation (`IX-CI09-05`), private `%PDF-` label bytes & SHA-256 download, duplicate/out-of-order webhooks, `UNCERTAIN` quarantine, and all 10 manual workflows | Live `:8010` + PG17 (`h2b_rc43_live_stack_e2e.log`) + `test_h2b_rc_integrated_e2e.py` + `uniware_shiprocket_tests.log` | **PASS** (Chrome click-through blocked) |
| **E2E-05: After-Sales, Returns & Settlement** | Digital order cancel + loopback Razorpay refund (`200` on `/orders/{id}/refund`), policy-snapshotted maker-checker settlement import verified (`gross=85000p, commission=12750p, net=72250p`); `test_h2b_rc_integrated_e2e.py` + `test_h2a2_red_green.py` cover return submission/inspection, duplicate refund protection, and no auto-payout from report approval | Live `:8010` + PG17 (`h2b_rc43_live_stack_e2e.log`) + `test_h2b_rc_integrated_e2e.py` + `h2a2_red_green.py` | **PASS** |
| **E2E-06: Existing Functionality Preservation** | Shopify (`364/364`), Customer Support (`200/200`), Club & Governance Adversarial (`13/13`), C01–C16 (`2/2`), Discovery Phase 1–2, UCGE Wallet/XP/Rewards, Snapshot Completion (`4/4`), Notifications/Social RC4.3 (`2/2`) | `shopify_regression.log`, `customer_support_regression.log`, `h2b_rc43_flags_off.log`, `h2b_rc43_flags_on.log` | **PASS** |

---

## 3. Screen-Level Acceptance Matrix (`CI01–CI15`, Ops Screens, `CM01–CM09`, `PR-*`)

| Screen Group | Component Verification (Vitest / Flutter Test / Backend HTTP) | Chrome DevTools Interactive E2E |
| :--- | :--- | :--- |
| `CI01–CI06` Connections, Capabilities CAS, Verify, Warehouse Serviceability, Authority | `commerce-unified-ops-ui.test.tsx` + `commerce-unified-ops-client.test.ts` (**120/120**); Live HTTP `:8010` + PG17 (`h2b_rc43_live_stack_e2e.log`) | Blocked (`DevToolsActivePort` ENOENT); Vite `:5174` built & served cleanly |
| `CI07–CI10`, `CI12` Suborders, Prep, Pickup/Docs, Tracking, NDR/RTO | **120/120** Admin Vitest + `test_h2b_rc_integrated_e2e.py` (private PDF SHA-256 + separate pickup approval) | Blocked (`DevToolsActivePort` ENOENT) |
| `CI11`, `CI13–CI15` Exceptions, Investigation, Settlements, Audit/Safety | **120/120** Admin Vitest + `test_h2a2_red_green.py` (non-mutating settlement preview, `409` CAS, no credential exposure) | Blocked (`DevToolsActivePort` ENOENT) |
| `INV-SCREEN`, `MAN-SCREEN`, `POLICY-SCREEN`, `SUPPORT-SCREEN` | **120/120** Admin Vitest + Live HTTP `:8010` (`BILLING_SETTLEMENT_IMPORT` preview + batch + self-approval block + checker approval) | Blocked (`DevToolsActivePort` ENOENT) |
| `CM01–CM09`, `PR-*` Discovery, Cart, Address/Pincode, Checkout, Payment Timeline, Order Detail, Split Packages, Cancel/Returns | **70/70** Flutter unit & widget tests (`h4_flutter_analyze_and_test.log`) + Live HTTP `:8010` (`600001`->`400001` split checkout + loopback Razorpay + digital cancel/refund) | Blocked (`DevToolsActivePort` ENOENT); `build/web` compiled & served cleanly on `:8088` |

---

## 4. Documented Baseline / Environment Notes (Full Transparency)

1. **`test_commerce_integration_m4_schema.py:111` (1 skip in Flags-OFF & Flags-ON):** Explicitly skips checking sibling `../Ecom-Integration/connector` because this machine checks out the root workspace under `health-tribe-integrations/`. Identical functionality is covered by `shopify/run_regression.py` (`364/364` passed).
2. **Pre-existing RC4.x `tests/test_discovery_phase3_*.py` / `phase4_phase5_e2e.py` schema mismatch:** Excluded from the clean commerce gate suite after diagnosis showed pre-existing test SQL inserting into non-existent `challenge_templates.intensity` (`challenges_buddy_migration.sql` defines `intensity_level`). Unchanged from untouched canonical RC4.3.
3. **Auth Session Role & Partner IDs Fix (`routers/auth.py` in `ba90567`):** Live stack testing uncovered that `/api/auth/login` and `/api/auth/session` omitted `commerce_integration_role_grants` roles and `partner_ids` (and `batch2_table` rejected `commerce_integration_role_grants`). Fixed cleanly via direct PostgreSQL query gated on `HT_COMMERCE_OPS_ENABLED=1` and re-verified on live `:8010` plus `test_auth_canonical_response_contract.py` (`3/3`) and full Flags-OFF/ON runs.
