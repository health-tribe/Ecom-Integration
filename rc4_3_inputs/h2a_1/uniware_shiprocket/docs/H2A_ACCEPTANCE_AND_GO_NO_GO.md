# H2A Canonical Backend Integration Report & GO/NO-GO Decision

- **Date:** 2026-12-19
- **Canonical Baseline Submodules (Untouched & Preserved):**
  - `canonical_repositories/backend`: `5ab2b1927b811e09fba83ae7669d445ffc242688` (`rc/rc4.1-freeze-20261219`) — clean, `dirty: 0`
  - `canonical_repositories/admin`: `fbbffd0a53db60695bc1d663074471847f42c3e4` — clean
  - `canonical_repositories/app`: `13ff06d8de12b28cbc9eb1488eb3dc43adcb7733` — clean
- **Isolated Review Branch & Commits (`/Users/nirmalapanchole/health-tribe-h2a-backend`):**
  - Branch: `review/h2a-unified-commerce-backend`
  - Base: `5ab2b1927b811e09fba83ae7669d445ffc242688`
  - Commit 1: `a5a57cb76f52d8d6792f964d774d64c216a98d1e` (`commerce_integrations/*` + `20261219_08_unified_oms_logistics*.sql`)
  - Commit 2: `38af5d455c9bf22f00bf675e033f2dff0567eb23` (`H2A unified commerce ops router, checkout service, PG repositories, storage, worker & tests`)
  - Patch Artifact: `HealthTribe_H2A_Backend_Worktree.patch` (`12,637` lines)

---

## 1. H2A Scope Implemented on Isolated Review Worktree

1. **Migration Slot (`20261219_08_unified_oms_logistics.sql` + `_down.sql`):**
   - Verified collision-free monotonic slot after `20261219_07_rc4_1_recovery_and_snapshot_hardening.sql`.
   - Hardened SQL triggers blocking same-status tampering (`APPROVED -> APPROVED`, `APPROVED_FOR_PAYOUT -> APPROVED_FOR_PAYOUT`), post-review `reviewed_by` self-approval substitution, approval bypass (`PENDING_REVIEW -> RESOLVED`), immutable batch metrics/metadata once `APPLIED`, immutable settlement monetary columns, and expanded `commerce_integration_audit_log` entity types cleanly.
2. **PostgreSQL Repositories (`repositories/commerce_unified_integrations.py`, `m2.py`, `m4.py`):**
   - Implemented `PgUnifiedAdminRepository`, `PgShipmentRepository`, `PgLogisticsInboxBackend`, `PgMarketplaceBackend`, `PgInternalInventoryRepository`, `PgCommercialPolicyRepository`, and `PgManualReportRepository` using canonical connections, mappings (`kind='WAREHOUSE'`), operations ledger, API trail, and append-only audit log (`pg_advisory_xact_lock`, CAS `expected_generation`/`expected_version`).
   - Enforced domain-separated `RV-30` enums (`OPERATION_PROVIDERS`, `API_TRAIL_SOURCES`, `CONNECTION_PROVIDERS`, `INVENTORY_AUTHORITIES`) in `m2.py` and `m4.py` while keeping Shopify untouched. Zero SQLite reference stores mounted.
3. **Private Document Storage (`integrations/storage.py`):**
   - Added `"commerce-labels"` and `"commerce-reports"` to `PRIVATE_SOURCE_BUCKETS` with `store_private_commerce_pdf`, `load_private_commerce_pdf` (`%PDF-` + SHA-256 verification), and `store_private_manual_report_csv` (zero public/presigned URL exposure).
4. **Feature-Gated FastAPI Routers (`routers/commerce_unified_ops.py` -> `main.py`):**
   - Mounted **28** H2A operations across `/api/v1/commerce-ops/*`, `/api/commerce/logistics/events/{endpoint_id}`, and `/api/uniware/*` gated behind flags **all defaulting `OFF` (`0`)**:
     - `HT_UNIWARE_ENABLED=0`
     - `HT_SHIPROCKET_WRITES_ENABLED=0`
     - `HT_SHIPROCKET_COD_ENABLED=0`
     - `HT_COMMERCE_OPS_ENABLED=0`
     - `HT_UNIFIED_WORKERS_ENABLED=0`
5. **Canonical Checkout & Order Integration (`services/commerce_unified_checkout.py`, `commerce_checkout.py`, `commerce_orders.py`):**
   - Integrated per-seller warehouse allocation & pool reservation on `create_checkout` (`HT_COMMERCE_OPS_ENABLED=1`), immutable `commerce_integration_policy_snapshots` + `commerce_integration_packages` creation on `finalize_checkout`, explicit `product_type = 'PHYSICAL'` vs `'DIGITAL'` separation (wellness services never ship), and `commerce_integration_late_payment_exceptions` escalation on expired captures. Preserves Razorpay, Club, Gold/Silver wallet, coins, rewards, refunds, and Shopify when `OFF` or `ON`.
6. **Durable Workers (`workers/commerce_unified_worker.py`):**
   - `drain_logistics_webhooks()` using `reconcile_shiprocket_tracking()`, `reconcile_uncertain_operations()` using `evaluate_uncertain_write()` with strict `replayed_mutations == 0`, and `sweep_expired_reservations()`.
7. **Task 7 Semantic & Tamper Closures:**
   - Verified `GET /settlements` and `POST /manual-reports/preview` are strictly non-mutating reads; `POST /pickup-approvals` requires `expected_generation >= 1` and performs internal approval only (`provider_pickup_dispatched=False`); navigation-only `67` `IX-*` entries keep `http_method=NONE`; exact route-to-DTO-to-repo-to-DB-to-test matrix audited in `docs/H2A_ROUTE_DTO_REPO_DB_TRACEABILITY.json` (`28` mounted ops) & `docs/H2_IX_BINDING_REGISTER.json` (`177/177` `IX-*`).

---

## 2. Executed Verification Summary (Disposable PG 17.11 & Suites)

| Suite / Check | Environment & Flags | Result | Evidence Log |
|---|---|---|---|
| Uniware/Shiprocket Standalone (`unittest`) | Python 3.12.16 | **132 passed, 0 failed** | `test_evidence/h2a_uniware_shiprocket_132.log` |
| Shopify Allowlist (`run_regression.py`) | Python 3.9.6 (`shopify/.venv`) | **364 passed, 0 failed** | `test_evidence/h2a_shopify_regression.log` |
| Customer Support Allowlist (`run_support_regression.py`) | Python 3.9.6 (`shopify/.venv`) | **200 passed, 0 failed** | `test_evidence/h2a_customer_support_regression.log` |
| Disposable PG 17.11 Lifecycle (`20261219_08`) | `127.0.0.1:55433` (`full_schema` -> `20261219_07` + `0001_support` -> `08`) | **PASS** (`UP -> Clean DOWN -> Parity -> RE-UP -> Guarded DOWN block`) | `test_evidence/h2a_pg17_lifecycle.log` |
| Canonical 10-File PG17 Suite (Flags Default `OFF`) | `127.0.0.1:55433`, Python 3.12.16 | **53 passed, 14 env-gated skips, 1 failed** (`club_p0::test_p0_taxonomy_draft_isolation...` missing staging `klik_wheel_discovery` row in `club_feature_discovery_guides`; **0** H2A/M1–M4/RC3/RC4 failures) | `test_evidence/h2a_canonical_pg17_suite.log` |
| H2A + M1–M4 Schema + RC3 + RC4 (Flags `ON`: `HT_COMMERCE_OPS_ENABLED=1`, `HT_UNIWARE_ENABLED=1`) | `127.0.0.1:55433`, Python 3.12.16 | **37 passed, 9 gated skips, 0 failed** (**6/6** `test_h2a_unified_commerce.py` PASS) | `test_evidence/h2a_flags_on_suite.log` |

---

## 3. H2 Acceptance Decision & Gated Prerequisites

- **Recommendation:** **GO (Conditional on Explicit Merge/Migration Approval — H2A Complete on Isolated Review Branch)**
- **Ready for H3 (Admin) & H4 (Flutter) Contracting:** Yes, strictly after user reviews and approves:
  1. Merging `review/h2a-unified-commerce-backend` (`38af5d4`) into target integration branch and applying `20261219_08_unified_oms_logistics.sql` on staging (while keeping all `HT_*` runtime flags `OFF`).
  2. Founder UX sign-off on multi-brand split checkout confirmation UX & customer delay/cancellation copy (`HG-09`/`HG-10`).
  3. Implementing H3 (`canonical_repositories/admin` `CI01..CI15`) & H4 (`canonical_repositories/app` `CM01..CM09`) before enabling flags or starting non-prod Live Sandbox UAT (`HG-12`).
