# Health Tribe Unified Commerce — Consolidated Release Candidate & Staging Approval Gate

- **Date:** 2026-12-19
- **Decision Status:** **READY FOR STAGING DEPLOYMENT APPROVAL (ALL OFFLINE / PG17 / E2E GATES GREEN; LIVE PROVIDER WRITES & FLAGS REMAIN OFF BY DEFAULT)**

---

## 1. Consolidated Release Candidate Branches & Patches (No Canonical Merge Executed)

| Workstream | Isolated Branch & Worktree | Base Commit | Candidate HEAD | Additive Patch (`docs/`) | Clean `git apply --check` |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Backend H2B (RC4.3 — Recommended)** | `rc/h2b-rc4.3-unified-commerce-backend` (`/Users/nirmalapanchole/health-tribe-h2b-rc-backend`) | `fb1f9d76` | `6abd8de7f6a1ff3ae7e574cd18ead36687cfaf47` | `H2B_RC4_3_BACKEND_CANDIDATE.patch` | **PASS** |
| **Web Admin H3 (`CI01–CI15`+)** | `rc/h3-unified-commerce-admin` (`/Users/nirmalapanchole/health-tribe-h3-rc-admin`) | `fbbffd0a` | `1955dcd6d98f978bfd4b2494d38b0b185aecedb3` | `H3_ADMIN_RC_ADDITIVE.patch` | **PASS** |
| **Flutter App H4 (`CM01–CM09`)** | `rc/h4-unified-commerce-app` (`/Users/nirmalapanchole/health-tribe-h4-rc-app`) | `0b39b7ac` | `2570ab2d30106e1fa6835a3913dbb45aff0f9792` | `H4_FLUTTER_RC_ADDITIVE.patch` | **PASS** |
| **Backend H2A.3 (RC4.1 Reference)** | `review/h2a-unified-commerce-backend` (`/Users/nirmalapanchole/health-tribe-h2a-backend`) | `5ab2b192` | `67b670b3570a13df8e63f61417c9c235b6127562` | `H2A_3_BACKEND_ADDITIVE.patch` | **PASS** |
| **Backend RC4.2 Candidate Patch** | Detached clean apply over `14130ab6` (`20261219_11` delta) | `14130ab6` | Synthetic verified tree | `H2B_RC4_2_BACKEND_CANDIDATE.patch` | **PASS** |

---

## 2. Migration Strategy & Feature-Flag Posture

- **RC4.3 Staging Migration Slot (No Collision):** Apply canonical post-manifest order `99` — `migrations/sql/20261219_12_unified_oms_h2a3_closures.sql` (following existing `_08`..`_11` untouched). Guarded DOWN: `migrations/sql/20261219_12_unified_oms_h2a3_closures_down.sql`.
- **RC4.2 Companion Slot (If Targeting `14130ab`):** `migrations/rc4_2/20261219_11_unified_oms_h2a_closures.sql` (+ `_down.sql`).
- **Default Runtime Flags (ALL OFF until explicit UAT sign-off):**
  - Backend: `HT_UNIWARE_ENABLED=0`, `HT_SHIPROCKET_WRITES_ENABLED=0`, `HT_SHIPROCKET_COD_ENABLED=0`, `HT_COMMERCE_OPS_ENABLED=0`, `HT_UNIFIED_WORKERS_ENABLED=0`.
  - Admin UI: `VITE_COMMERCE_OPS_UI_ENABLED=false` (and `VITE_COMMERCE_OPS_ENABLED=false`).
  - Worker Scheduling: `CommerceUnifiedWorker.run_unified_worker_cycle()` and CLI fail-closed (`executed: False`) while `HT_UNIFIED_WORKERS_ENABLED=0`; external EventBridge/ECS worker task definition remains dormant until flag approval.

---

## 3. Summary of Verified Integrated Testing

- **Backend PG17 Flags-ON (`6abd8de`):** `104 passed, 0 failed, 0 skipped` (`h2b_rc43_flags_on.log`) + `2 passed, 0 failed` cross-workstream HTTP+PG17 E2E (`h2b_rc_integrated_e2e.log`) = **106/106 passing on RC4.3**.
- **Backend PG17 Flags-OFF:** `62 passed, 0 failed, 0 skipped` (`h2b_rc43_flags_off.log`).
- **H2A..H2A.3 `_08` Suite (`67b670b`):** `27 passed, 0 failed, 0 skipped` (`h2a_3_green_closure.log`).
- **Standalone Suites:** Uniware/Shiprocket `132/132` (`h2a_3_uniware_shiprocket_132.log`), Shopify `364/364` (`h2a_3_shopify_regression.log`), Customer Support `200/200` (`h2a_3_customer_support_regression.log`).
- **H3 Admin (`1955dcd`):** `120/120` Vitest + `tsc --noEmit` + `npm run build` (`h3_admin_vitest_and_build.log`).
- **H4 Flutter (`2570ab2`):** `70/70` Flutter tests + `flutter analyze` (`h4_flutter_analyze_and_test.log`).
- **PG17 Lifecycle Parity:** `_12` UP / repeat-UP / clean DOWN / RE-UP / guarded DOWN PASS (`h2b_rc43_pg17_lifecycle.log`) and RC4.2 `_11` lifecycle PASS (`h2a_3_rc42_delta_mig.log`). All temporary PostgreSQL clusters dropped and stopped (`CLEANUP_EC=0`).

---

## 4. Remaining Dependencies Requiring Explicit Approval Before Activation

1. **Staging Merge & Migration Approval:** Explicit sign-off to merge `rc/h2b-rc4.3-unified-commerce-backend`, `rc/h3-unified-commerce-admin`, and `rc/h4-unified-commerce-app` into canonical release branches and execute `20261219_12_unified_oms_h2a3_closures.sql` on staging RDS.
2. **Upstream Host Items Outside Diff:** Resolve `TrailMiddleware(oauth_callback_path=)` signature mismatch in `routers/commerce_shopify.py` (pre-existing across RC4.1–RC4.3).
3. **Production Environment Secrets & Buckets:** Provision AWS Secrets Manager Unicommerce & Shiprocket sandbox/prod credentials, verify `PRIVATE_S3_BUCKET` prefixes (`commerce-labels/`, `commerce-reports/`), and keep KMS key ARN references per seller.
4. **Live Provider UAT Gate:** Execute dry-run sandbox UAT (`UNIVERSE/UNIWARE` Model A, `SHIPROCKET` pickup/manifest/NDR) only after staging merge and explicit flag-enable authorization; keep `HT_SHIPROCKET_COD_ENABLED=0` until founder/finance sign-off.
5. **Product Owner Sign-Offs:** Multi-brand split-cart customer messaging preference and FigJam board visual sync from `docs/H2A_3_FIGJAM_SYNC_MANIFEST.json`.
