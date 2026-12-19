# Unified Commerce Data Model

## 1. Canonical Reuse Audit (`canonical_repositories/backend/migrations/sql/`)
Before designing new tables, the existing PostgreSQL schema was audited:
- **Reused canonical commerce tables**:
  - `public.commerce_sellers` (`20261203_06`)
  - `public.commerce_skus` (`20261203_04`)
  - `public.commerce_seller_listings` (`20261203_06`)
  - `public.commerce_inventory_balances`, `commerce_inventory_reservations`, `commerce_inventory_ledger` (`20261208_01` — single authoritative stock store)
  - `public.commerce_checkouts` (`20261208_02`)
  - `public.commerce_orders`, `public.commerce_order_items` (`20261208_03`)
  - `public.commerce_shipments` (`20261208_06`)
  - `public.commerce_order_returns` (`20261208_07`)
- **Reused integration M1-M4 tables (`20261217_01..04`)**:
  - `public.commerce_integration_role_grants`
  - `public.commerce_integration_connections`
  - `public.commerce_integration_credentials`
  - `public.commerce_integration_mappings` (SKU & Warehouse mappings)
  - `public.commerce_integration_order_routes` (historic OMS order pinning)
  - `public.commerce_integration_operations` & `_operation_recovery`
  - `public.commerce_integration_incidents` & `_incident_actions`
  - `public.commerce_integration_api_trail`
  - `public.commerce_integration_audit_log`

## 2. Drafted Additive PostgreSQL Extensions (`uniware_shiprocket/migrations/20261219_02_unified_oms_logistics.sql` -> H1 candidate `20261219_08`, 18 New Tables)
> **Status:** Verified `UP -> Clean DOWN -> RE-UP` on a disposable PG 17.11 cluster against the full canonical schema (`manifest.json` 1..67 + `20261213_03..20261219_07_rc4_1` + `recover_20261219_02`). Because canonical `20261219_01..05` and `20261219_07` are occupied, H1 landing must use **`20261219_08_unified_oms_logistics.sql`** (+ `_down.sql`). **NOT applied** to any existing Health Tribe database pending explicit user approval.

1. **`commerce_integration_connections` extension (`ConnectionProvider`)**:
   - Expands `provider` check constraint to `('SHOPIFY', 'UNIWARE', 'SHIPROCKET', 'HEALTH_TRIBE')`.
   - Adds `domain_role` (`'OMS'` vs `'LOGISTICS'`) and `shared_account` (`boolean`) and replaces `uq_ci_connections_one_active_per_seller` with `uq_ci_connections_one_active_per_seller_role` (`(seller_id, domain_role)`), enabling one active OMS connection AND one active Logistics connection per seller!
2. **`commerce_integration_operations` (`OperationProvider`) & `commerce_integration_api_trail` (`ApiTrailSource`) extensions (`RV-30`)**:
   - **`commerce_integration_operations.provider`**: Strictly `('SHOPIFY', 'UNIWARE', 'SHIPROCKET')` (external provider ledgers only — `'HEALTH_TRIBE'` and `'INTERNAL'` forbidden), plus Shiprocket `operation_type` values (`CREATE_FORWARD`, `CREATE_REVERSE`, `ALLOCATE_AWB`, `LABEL`, `PICKUP`, `MANIFEST`, `CANCEL_ORDER_SUBMISSION`, `CANCEL_SHIPMENT_SUBMISSION`, `PRINT_INVOICE`, `NDR_ACTION`).
   - **`commerce_integration_api_trail.provider`**: Strictly `('SHOPIFY', 'UNIWARE', 'SHIPROCKET', 'INTERNAL')` (`'HEALTH_TRIBE'` connection/orchestration/document events map deliberately to `'INTERNAL'`).
3. **`commerce_integration_connection_capabilities`**:
   - Captures `fulfilment_model`, `catalogue_enabled`, `inventory_enabled`, `orders_enabled`, `shipping_enabled`, `third_party_shipping`, `cod_enabled`, `split_across_warehouses`, and `generation`.
4. **`commerce_integration_warehouse_routes` & `commerce_integration_routing_authorities`**:
   - Enforces `fn_ci_check_logistics_connection_access` trigger verifying OMS connections match `(seller_id, domain_role='OMS')` and logistics connections match `domain_role='LOGISTICS'` + `(seller_id OR shared_account=true)`.
5. **`commerce_integration_packages` & `commerce_integration_package_items`**:
   - Enforces `fn_ci_packages_ownership_guard` (canonical shipment/return ownership), `fn_ci_package_items_guard` (no quantity over-allocation per `(order_id, direction, order_item_id)`), `chk_ci_packages_label_ready_requires_pdf` (`RV-06`), `pickup_approved_by`/`pickup_approved_at`/`pickup_approval_remarks` audit (`chk_ci_packages_pickup_approval_audit`, `HG-04`), and `manifest_storage_key`/`manifest_sha256` + `invoice_storage_key`/`invoice_sha256` (`chk_ci_packages_manifest_ready_requires_file`, `HG-04`).
6. **`commerce_integration_logistics_webhooks`, `commerce_integration_unmapped_webhooks`, & `commerce_integration_uniware_inbox`**:
   - Account-bound durable inboxes plus isolated unmapped AWB quarantine without `seller_id`/`order_id` (`RV-10`).
7. **`commerce_integration_commercial_policies`, `_product_policy_overrides`, & `_policy_snapshots` (`RV-09`, `RV-22`)**:
   - Versioned per-partner and per-SKU commercial rules requiring `approval_status = 'APPROVED'` (`approved_by <> created_by`/`updated_by`), plus immutable order-time snapshots enforcing composite `(order_item_id, order_id, seller_id, sku_id, quantity)` ownership (`fn_ci_policy_snapshots_guard`).
8. **`commerce_integration_internal_inventory`, `_inventory_batches`, `_inventory_reservations`, `_late_payment_exceptions`, `_report_batches`, `_manual_after_sales_evidence`, & `_manual_settlement_records` (`RV-17..22`, `HG-08`)**:
   - Per-(seller, facility, sku) pools anchored via `balance_id` to `commerce_inventory_balances(id)` (`fn_ci_internal_inventory_guard`), `UNIQUE (seller_id, facility_id, sku_id, checkout_id)`, bounded TTL & `fn_ci_inventory_reservations_guard`, `late_payment_exceptions`, workflow-specific maker/checker `commerce_integration_report_batches` (including `PARTNER_PORTAL_UPLOAD` / `PORTAL_EVIDENCE` direction checks), and PostgreSQL parity tables for manual after-sales evidence & settlement records (`HG-08`).

## 3. Offline SQLite Reference Stores (Test-Only)
- `local_reference.py` (`LocalReferenceStore`), `reference_store.py` (`PersistentShipmentRepository`, `LocalReconciliationStore`), `internal_inventory.py` (`InternalInventoryStore`), and `manual_reports.py` (`ManualReportFramework`).
- **Strictly forbidden in staging/production.**
