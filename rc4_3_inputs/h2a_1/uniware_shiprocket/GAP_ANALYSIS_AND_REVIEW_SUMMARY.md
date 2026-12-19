# Health Tribe — Uniware, Shiprocket & Unified Commerce Integration
## Phase 0 Audit, Phase 1 Hardening & Standalone Phase 2–4 Review Handover

- **Date:** 2026-12-19
- **Repository:** `health-tribe/Ecom-Integration` (`main` @ `14424733`)
- **Development Directory:** `uniware_shiprocket/`
- **Existing Modules Preserved:** `shopify/` (`364 passed`), `customer_support/` (`200 passed`), `canonical_repositories/` (untouched)

## 1. Phase 0 Gap Analysis Summary
1. **Already Implemented:** M1 10-route Uniware Model A router (`uniware.py`), guarded Shiprocket REST client (`shiprocket.py`), tracking webhook (`shipping_webhook.py`), fulfilment coordinator (`fulfilment.py`), plus new standalone `routing.py` extensions, `reconciliation.py`, `reference_store.py`, and `admin_contracts.py`.
2. **Reusable from Shopify & Canonical Backend:** `shopify/connector/operations.py` (`OperationLedger`), `shopify/connector/api_trail.py` (`LocalTrail`), and `canonical_repositories/backend/migrations/sql/20261217_01..04_commerce_integration_*.sql` + `20261208_06_commerce_shipments.sql`.
3. **Missing for Uniware:** Live Model A vendor onboarding/UAT scope sign-off, mixed `thirdPartyShipping` confirmation, and Model B (direct enterprise tenant APIs) if required.
4. **Missing for Shiprocket:** Account-approved APIs (`addpickup`, weight discrepancy, shipping billing, COD remittance) and live UAT certification.
5. **Missing in Shared Commerce Engine:** Canonical PostgreSQL repository adapters, SSRF-safe private S3 label downloader (`load_private_pdf`), and scheduled async reconciliation worker wiring.
6. **Canonical Backend Changes Needed (Pending Approval):** Additive PG migration (`migrations/20261219_02_unified_oms_logistics.sql`, replacing earlier draft `01`) to allow `'SHIPROCKET'` & `'HEALTH_TRIBE'` in `commerce_integration_connections` / `_operations` / `_api_trail`, separate `OMS` vs `LOGISTICS` active connections per seller, and add package/routing/inbox/commercial policy tables; plus mounting routers behind feature flags.
7. **Admin Changes Needed (Pending Approval):** Mount connection capability, warehouse/pickup mapping, pickup approval, exceptions/reconciliation, and commercial shipping panels inside `canonical_repositories/admin` (`src/components/admin/seller/` + `/support-admin/*`).
8. **Provider Approval / Credentials Needed:** Unicommerce UAT seller credentials & `MarketplaceBaseUrl` agreement; Shiprocket dedicated API user, authorized `channel_id`, mapped pickup locations, and opaque webhook `x-api-key`.
9. **Completed Independently in `uniware_shiprocket/`:** Full M1 hardening, multi-brand capability & shared-account routing, multi-package/reverse/cancellation lifecycle, durable tracking & inventory reconciliation, offline SQLite reference repositories, RBAC Admin contracts, draft PG migrations (`up`/`down`), `memory.md`, and `docs/*.md`.
10. **Recommended Sequence:** Review & test PG migration on disposable DB -> Implement PG repositories & S3 label loader -> Wire Admin UI panels -> Run read-only provider verification -> Run controlled synthetic UAT writes -> Pilot 1 brand with flags off by default.

## 2. Package Contents
- `commerce_integrations/`: Hardened M1 + Phase 5A–5D + Phase 6A–6C + H1 corrective closure modules and `tests/` (**132** offline tests across 15 test modules, incl. `provider_contracts.py` & `test_h1_qa27_and_pg17_contracts.py`).
- `migrations/`: Verified H1 additive PostgreSQL candidate **`20261219_08_unified_oms_logistics.sql`** + guarded `_down.sql` (following RC4 `20261219_05` + RC4.1 `20261219_07` at backend `bbb1b40`; alongside historical `20261219_02_unified_oms_logistics*.sql`; **NOT applied** to any existing Health Tribe DB).
- `docs/`: Added `H2_IX_BINDING_REGISTER.json` & `.csv` (**177/177** exact `IX-*` bindings across `36` screen groups, `29` families, `172` `IQ-*` specs, and `67` navigation-only boundaries), `CANONICAL_ROUTE_REGISTRY.json`, `CANONICAL_MIGRATION_INVENTORY.json`, `H2_INTERACTION_CONTRACT_MATRIX.json` & `.csv` (**30** grouped contracts), `FIGJAM_REVIEW_SPEC_20261219.json`, and `HG_CLOSURE_RECONCILIATION.json` alongside `ARCHITECTURE.md`, `AS_IS_INFRASTRUCTURE.md`, `INTERNAL_INVENTORY_ARCHITECTURE.md`, `MANUAL_OPERATIONS_AND_REPORTS.md`, `PRODUCT_LIFECYCLE_REGISTER.md`, `PROVIDER_API_MATRIX.md`, `DATA_MODEL.md`, `ORDER_LIFECYCLE.md`, `ADMIN_REQUIREMENTS.md`, `SECURITY_MODEL.md`, `TEST_MATRIX.md`, `LIVE_UAT_PLAN.md`, `RELEASE_CHECKLIST.md`, `EVENT_WEBHOOK_TRANSITION_MATRICES.md`, `ERROR_CATALOGUE.md`, `REVIEW_FINDINGS_REGISTER.md`, `DATABASE_MIGRATION_REVIEW.md`, `REMAINING_DEPENDENCIES_AND_GAPS.md`, `CANONICAL_HOST_IMPLEMENTATION_PLAN.md`, `FIGJAM_TRACEABILITY_AND_DIAGRAMS.md`.
- `memory.md`: Consolidated project memory and H1 corrective closure status log (**H2 GO upon user approval**).
- `test_evidence/`: Executed Red-to-Green, post-edit regression, clean-worktree patch check & full canonical PG17 logs (`h1_corrective_red_repro.log`, `h1_corrective_qa27_green.log`, `h1_qa27_red_repro.log`, `h1_qa27_tests.log`, `h1_pg17_verification.log`, `h1_patch_verification.log`, `uniware_shiprocket_tests.log`, `shopify_regression.log`, `customer_support_regression.log`).
- `SHA256SUMS.txt`: Per-file SHA-256 inventory.

## 3. Verification Summary (All Offline / Disposable PG17 — H1 Corrective Closure)
- `uniware_shiprocket/commerce_integrations/tests`: **132 passed, 0 failed, 0 skipped** (`85` original + `11` Phase 6A blockers + `11` Phase 6A hardening + `9` Phase 6B + `6` Phase 6C + `2` `QA27-B/C` + `1` `QA27` dual-alias residual + `5` `HG-02..07` + `2` Task 2 CAS & Task 3 `IX` register checks)
- Full Canonical Disposable PG 17.11 (`20261219_08` against `bbb1b40` + `20261219_07_rc4_1`): **PASS** (`18` tables incl. hardened `manual_after_sales_evidence` & `manual_settlement_records`, canonical `commerce_integration_mappings` reuse & `approved_pickup_id`, `4` provider domains, clean DOWN/RE-UP 100% baseline parity across `23` tables, `37` negative SQL checks, `8` race/expiry/late-payment/CAS checks, guarded DOWN blocks live rows)
- `shopify/run_regression.py` (`shopify/.venv/bin/python`): **364 passed, 0 failed, 0 skipped**
- `customer_support/run_support_regression.py` (`shopify/.venv/bin/python`): **200 passed, 0 failed, 0 skipped**
- Clean-worktree `HealthTribe_Uniware_Shiprocket_Additive.patch` (`14424733`): **PASS** (`h1_patch_verification.log`)
