# Canonical Host Implementation & Acceptance Plan (Stages H1–H4 — Awaiting Approval)

> **Boundary Notice:** No files in `canonical_repositories/backend`, `canonical_repositories/admin`, or `canonical_repositories/app` have been modified. Each stage below requires explicit user approval before execution. Mocked/offline tests are NOT live provider UAT.

---

## Stage H1 — Additive PostgreSQL Migration & Disposable Schema Verification (**COMPLETED LOCALLY ON PG 17.11; STAGING LANDING AWAITING APPROVAL**)

### Scope & Exact Canonical Slot
- **Target Repo:** `canonical_repositories/backend/migrations/sql/`
- **Numbering Audit (Verified Current):** `canonical_repositories/backend` (`bbb1b40` + RC4.1 `20261219_07` on disk) occupies `20261219_01..05` and `20261219_07` (`20261219_07_rc4_1_recovery_and_snapshot_hardening.sql`) + `recover_20261219_02` + `rollback_20261219_02`. Next monotonic free slot on disk is **`20261219_08`** (see [CANONICAL_MIGRATION_INVENTORY.json](file:///Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/docs/CANONICAL_MIGRATION_INVENTORY.json) & [CANONICAL_ROUTE_REGISTRY.json](file:///Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/docs/CANONICAL_ROUTE_REGISTRY.json)).
- **Verified H1 Candidate Artifacts:** [20261219_08_unified_oms_logistics.sql](file:///Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/migrations/20261219_08_unified_oms_logistics.sql) and [20261219_08_unified_oms_logistics_down.sql](file:///Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/migrations/20261219_08_unified_oms_logistics_down.sql).

### Executed Disposable PostgreSQL 17.11 Verification ([h1_pg17_verification.log](file:///Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/test_evidence/h1_pg17_verification.log))
1. **Full Current Canonical Baseline Compatibility:** Applied `full_schema_migration.sql` + 14 pre-manifest DDL scripts (`challenges_buddy_migration.sql` DDL-only excluding dummy buddy dev seeds per manifest policy) + all 67 `manifest.json` ordered migrations + all 30 post-manifest SQLs through `20261219_07_rc4_1` and `recover_20261219_02`, seeded across 23 canonical Shopify/Club/Payments/Refunds/Catalogue/Inventory tables.
2. **UP -> Clean DOWN -> RE-UP + Parity:** Verified all 18 new tables (including `commerce_integration_manual_after_sales_evidence` and `commerce_integration_manual_settlement_records` added for `HG-08`, plus canonical `commerce_integration_mappings (kind='WAREHOUSE')` reuse via `warehouse_mapping_id` and `approved_pickup_id` on `warehouse_routes`), 3 altered M1–M4 tables, and 4 domain provider CHECK constraints (`RV-30`). Clean DOWN removed all 18 tables; RE-UP restored schema with 100% SHA-256 baseline parity across all 23 pre-existing tables.
3. **37 Negative SQL Checks (`RV-21`, `RV-22`, `RV-30`, `HG-04`, `HG-08`, Task 2):** Verified rejection of `HEALTH_TRIBE`/`INTERNAL` on `operations`, `HEALTH_TRIBE` on `api_trail`, `SHIPROCKET`/`HEALTH_TRIBE` on `internal_inventory`, `label_ready=true` without PDF SHA-256, `pickup_approved=true` without actor/timestamp (`HG-04`), `manifest_ready=true` without file+SHA-256 (`HG-04`), `PARTNER_PORTAL_UPLOAD` with wrong direction (`HG-08`), cross-seller/cross-facility/wrong-workflow/duplicate/self-approval/illegal-transition/unauthorized-financial-flag on manual after-sales & settlement tables, stale non-incrementing CAS generations/versions (`connection_capabilities`, `warehouse_routes`, `unmapped_webhooks`), wrong `warehouse_mapping_id`, `policy_snapshots` mutation (`P0001`), cross-seller `balance_id`, exceeding `commerce_inventory_balances.on_hand`, and maker-checker self-approval.
4. **8 Concurrency, Expiry, Late-Payment & CAS Races + Guarded DOWN:** Blocked 2-session oversell race (`fn_ci_inventory_reservations_guard` strengthened cleanly with `GREATEST(v_pool.reserved_qty, v_active_reserved)`), blocked concurrent package over-allocation, rejected duplicate webhook (`23505`), blocked expired reservation commit (`P0001`), logged `commerce_integration_late_payment_exceptions`, verified 2-session CAS stale-write rejection (`[0, 1]` rowcounts on `connection_capabilities.generation`, `warehouse_routes.generation`, and `unmapped_webhooks.version`), and confirmed `20261219_08_unified_oms_logistics_down.sql` blocks destructive drops once live rows exist.

> **H2 Matrix & Exact IX Register:** See [H2_IX_BINDING_REGISTER.json](file:///Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/docs/H2_IX_BINDING_REGISTER.json) & [H2_IX_BINDING_REGISTER.csv](file:///Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/docs/H2_IX_BINDING_REGISTER.csv) (**177/177** exact `IX-*` interaction bindings across **36** screen groups, **29** families, **172** `IQ-*` specs, and **67** navigation-only boundaries), [H2_INTERACTION_CONTRACT_MATRIX.json](file:///Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/docs/H2_INTERACTION_CONTRACT_MATRIX.json) (**30** grouped contracts), [FIGJAM_REVIEW_SPEC_20261219.json](file:///Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/docs/FIGJAM_REVIEW_SPEC_20261219.json), and [HG_CLOSURE_RECONCILIATION.json](file:///Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/docs/HG_CLOSURE_RECONCILIATION.json) (**H2 GO upon user approval**).
2. **UP Migration (`20261219_08_unified_oms_logistics.sql`):** Execute forward migration cleanly in a single transaction boundary; confirm all 18 new tables, 3 altered M1–M4 constraints, and triggers exist and legacy Shopify/Club/Refund rows remain intact.
3. **Guarded DOWN Rejection:** Insert representative live rows (`SHIPROCKET`/`HEALTH_TRIBE`/`LOGISTICS`/`shared_account=true`, `packages`, `policy_snapshots`, `internal_inventory`, `report_batches`) and verify `20261219_08_unified_oms_logistics_down.sql` **raises an exception and refuses destructive drops**.
4. **Clean DOWN & RE-UP:** Delete test-only unified rows (retaining seeded Shopify/Club/Refund baseline), execute `20261219_08_unified_oms_logistics_down.sql` cleanly, confirm zero leftover unified objects and intact Shopify/Club/Refund rows, then re-run `20261219_08_unified_oms_logistics.sql` (`RE-UP`).
5. **Foreign Keys, Uniqueness & Four-Domain Provider CHECK Verification (`RV-30`):**
   - Positive & negative SQL inserts verifying `chk_ci_connections_provider` (`CONNECTION_PROVIDERS`), `chk_ci_operations_provider` (`OPERATION_PROVIDERS` — rejects `HEALTH_TRIBE`/`INTERNAL`), `chk_ci_api_trail_provider` (`API_TRAIL_SOURCES` — rejects `HEALTH_TRIBE`, accepts `INTERNAL`), `authoritative_source` (`INVENTORY_AUTHORITIES` — rejects `SHIPROCKET`/`HEALTH_TRIBE`), composite `fk_ci_policy_snapshots_order_item`, `uq_ci_inv_res_seller_fac_sku_chk`, and `chk_ci_packages_label_ready_requires_pdf`.
6. **Concurrent Transaction & Ownership Isolation Tests:** Two-session PostgreSQL lock tests verifying `pg_advisory_xact_lock` on `commerce_integration_package_items` (no over-allocation), `commerce_integration_inventory_reservations` (no oversell / expired commit -> `late_payment_exceptions`), cross-seller `balance_id`/`logistics_connection_id` rejection triggers, and immutability of `policy_snapshots`.
7. **Rollback & Recovery Strategy:** Primary production safeguard is runtime flags `OFF` (`HT_UNIWARE_ENABLED=0`, `HT_SHIPROCKET_WRITES_ENABLED=0`, `HT_SHIPROCKET_COD_ENABLED=0`, `HT_COMMERCE_OPS_ENABLED=0`), paired with pre-migration RDS snapshot + guarded `_down.sql` (pre-traffic only) + forward-only additive SQL post-traffic.

### Acceptance Gates (H1)
- All 7 verification steps above pass on disposable PG17 seeded with full current canonical migrations through `20261219_04_*` with zero errors or unintended Shopify/Club/Refund mutations before staging RDS consideration.

---

## Stage H2 — Canonical Repositories, Backend Routers, Workers & Private Storage

### Scope (`canonical_repositories/backend`)
1. **Package Distribution:** Vendor `commerce_integrations` into `canonical_repositories/backend/vendor/` (or installable internal module) without touching existing `healthtribe_shopify_connector`.
2. **Shared Ledger & Trail (`repositories/commerce_integration_m2.py`, `m4.py` — Domain-Separated `RV-30`):**
   - Preserve four distinct domain contracts matching `commerce_integrations/provider_contracts.py` and DB `CHECK` constraints (never introduce a blanket shared whitelist):
     - Connection provider (`CONNECTION_PROVIDERS` / `chk_ci_connections_provider`): `{'SHOPIFY', 'UNIWARE', 'SHIPROCKET', 'HEALTH_TRIBE'}`.
     - External operation ledger (`OPERATION_PROVIDERS` / `chk_ci_operations_provider` in `m2.py`): `{'SHOPIFY', 'UNIWARE', 'SHIPROCKET'}` ONLY (rejects `'HEALTH_TRIBE'` and `'INTERNAL'`; existing `'SHOPIFY'` behavior & recovery preserved untouched).
     - API trail source (`API_TRAIL_SOURCES` / `chk_ci_api_trail_provider` in `m4.py`): `{'SHOPIFY', 'UNIWARE', 'SHIPROCKET', 'INTERNAL'}` (rejects `'HEALTH_TRIBE'`; internal orchestration, document loader, manual ops, and `'HEALTH_TRIBE'` connection events map deliberately to `'INTERNAL'` via `map_trail_source_for_connection()`).
     - Inventory authority (`INVENTORY_AUTHORITIES` / `commerce_integration_internal_inventory.authoritative_source`): `{'INTERNAL', 'SHOPIFY', 'UNIWARE'}` (rejects `'SHIPROCKET'` and `'HEALTH_TRIBE'`).
3. **PG Repositories (`repositories/commerce_unified_integrations.py`):**
   - `PgMarketplaceBackend`, `PgShipmentRepository`, `PgLogisticsInboxBackend`, `PgInternalInventoryRepository`, `PgManualReportRepository`, and `PgCommercialPolicyRepository` backed by PostgreSQL transactions + `pg_advisory_xact_lock` (never mount SQLite reference stores in staging/production).
4. **Private S3 Document Storage (`integrations/storage.py`):**
   - Add `"commerce-labels"` and `"commerce-reports"` to `PRIVATE_SOURCE_BUCKETS` (SSE-KMS, private-only, SHA-256 digest stored in DB, zero public/presigned URL exposure in logs/APIs).
   - Wire `PrivateDocumentLoader` (`document_loader.py`) with `_PinnedPoolTransport` + `_PinnedResponseStream` + non-blocking DNS inside total deadline + fail-closed `::ffff:0:0/96` policy (and optional VPC `egress_proxy_url`).
5. **Routers & Feature Flags (`routers/commerce_unified_ops.py` -> `main.py`):**
   - Mount `create_uniware_router`, `create_tracking_router`, and `create_commerce_admin_router` + manual CSV report endpoints under flags defaulting OFF (`HT_UNIWARE_ENABLED=0`, `HT_SHIPROCKET_WRITES_ENABLED=0`, `HT_SHIPROCKET_COD_ENABLED=0`, `HT_COMMERCE_OPS_ENABLED=0`).
   - Enforce `core/auth_deps.get_current_user` + `commerce_integration_role_grants`, and hard privacy fence barring health/vitals/recommendation DTOs.
6. **Background Workers (`workers/commerce_unified_worker.py`):**
   - DB-leased loops for: Uniware & Shiprocket webhook inbox drain, unmapped AWB quarantine reconciliation, `UNCERTAIN` operation lookup (`find_order_evidence`), reservation TTL expiry & `late_payment_exceptions` escalation, batch expiry sweep, and 90-day raw CSV purge.

### Acceptance Gates (H2)
- All 132 standalone tests + new canonical FastAPI + PostgreSQL integration tests pass (zero mocked UAT claims).
- Private S3 label upload/download round-trip verified against disposable/staging private bucket with SHA-256 integrity and redacted errors.
- Shopify (`364`) & Customer Support (`200`) canonical suites pass with flags OFF and ON.
- Privacy boundary lint confirms zero health/vital/recommendation fields in partner/logistics payloads.

---

## Stage H3 — Admin Panels, Operational Controls & Manual Workflows

### Scope (`canonical_repositories/admin`)
1. **API Service (`src/services/commerce-ops.ts`):** Typed client through `src/lib/api-client.ts` (zero custom auth bypasses; follows `canonical_repositories/admin/AGENTS.md`).
2. **Seller & Ops Panels (`src/components/admin/seller/` + `/commerce-ops`):** Align visually & structurally with Figma `CI01..CI15`:
   - `IntegrationConnectionsPanel` (Uniware/Shiprocket/Health Tribe role onboarding & token revoke)
   - `WarehouseRoutingPanel` (pin allocation, split policy, priority rules)
   - `InternalInventoryAndBatchPanel` (authority switching, quarantine/recall wizard, lot transfers, shelf-life rules)
   - `PickupAndLabelOpsPanel` (manifest/label readiness gate, AWB rebind maker-checker)
   - `ManualReportsPanel` (all 10 CSV workflows, formula warning preview, commit exceptions & failed-row retry, portal evidence receipt)
   - `CommercialPolicyPanel` (maker/checker `APPROVED` policy versions & settlement reconciliation viewer)
3. **Support Linking:** Surface exception triage deep-links into existing `src/pages/SupportAdmin.tsx` (`/support-admin/*`) without mutating existing support moderation logic.

### Acceptance Gates (H3)
- `npm run test` (Vitest) covers every new component + existing `seller-admin.test.tsx`, `support-admin-host.test.tsx`, `recommendations-admin.test.tsx`.
- Role gating UI + backend enforced (`CUSTOMER_CARE` read-only, `FINANCE_ADMIN` policy/settlement approval, maker != checker enforced on creator self-approval attempts).

---

## Stage H4 — Flutter Customer Commerce & Per-Package Shipment Alignment

### Scope (`canonical_repositories/app`)
1. **Models (`lib/features/commerce/data/models/commerce_models.dart`):**
   - Extend `OrderSummary` with `List<PackageSummary> packages` (`packageId`, `packageStatus`, `statusLabel`, `courierDisplayName`, `trackingCodeMaskedOrSummary`, `direction`, `timelineEvents`, `itemIds`), while preserving backwards compatibility with order-level statuses.
2. **Screens (`lib/features/commerce/presentation/screens/order_screens.dart`, `return_screen.dart`):**
   - Render per-package tracking cards matching existing Figma `CM01..CM09` tokens/frames (`PARTIALLY_FULFILLED`, `DELIVERY_FAILED_OR_RTO`, `LOST_OR_DAMAGED`, multi-package partial delivery).
   - Separate forward package cards from approved reverse-pickup return flows; never display internal provider IDs, webhook payloads, or private S3/provider label URLs.

### Acceptance Gates (H4)
- `flutter analyze` and widget/unit tests pass for single-package, multi-package split, partial cancellation, RTO, lost/damaged, and reverse return states.
- Existing checkout, payment (`RazorpayCheckoutPage`), Coin/Club rewards, and recommendation screens remain unaffected.

---

## Live Provider UAT Gate (Post H1–H2, Separate Approval)
- Execute `docs/LIVE_UAT_PLAN.md` in non-production Unicommerce + Shiprocket sandbox accounts using synthetic test orders only, recording trace evidence before enabling production feature flags.

## Safe Rollback Across All Stages
- **Instant Runtime Disable:** Set `HT_UNIWARE_ENABLED=0`, `HT_SHIPROCKET_WRITES_ENABLED=0`, `HT_SHIPROCKET_COD_ENABLED=0`, `HT_COMMERCE_OPS_ENABLED=0` (halts new routes with zero effect on Shopify, Support, or Payments).
- **Schema Rollback:** Guarded `_down.sql` blocks drops once live data exists; forward-fix additive SQL is mandatory post-traffic.
