# Unified Commerce Integration Architecture

## 1. High-Level Topology
Health Tribe operates a provider-independent Commerce Engine that separates **OMS / Inventory / Catalogue Authority** from **Logistics / Fulfilment Authority**:

```
Health Tribe Commerce Engine (FastAPI + PostgreSQL + Cognito)
  ├── Unified Partner Integration Layer (OMS)
  │     ├── Shopify (preserved in Ecom-Integration/shopify/ + canonical routers/commerce_shopify.py)
  │     ├── Uniware Marketplace Channel (uniware_shiprocket/commerce_integrations/uniware.py)
  │     └── Health Tribe Manual / Owned Inventory (HEALTH_TRIBE)
  └── Unified Logistics Integration Layer
        ├── Shiprocket (uniware_shiprocket/commerce_integrations/shiprocket.py + shipping_webhook.py)
        └── Brand-Managed Logistics (shipping_connection = None)
```

## 2. Independent Authority & Routing Rules
Implemented in `uniware_shiprocket/commerce_integrations/routing.py`:
- **Per-capability connections (`Route`)**: `catalogue`, `inventory`, `orders`, and optional `shipping` (`SHIPROCKET`) are independent `Connection` bindings.
- **Six supported brand combinations**:
  1. Brand A: `SHOPIFY` + Brand-managed (`shipping=None`)
  2. Brand B: `UNIWARE` + `SHIPROCKET` (shared or dedicated account)
  3. Brand C: `SHOPIFY` + `SHIPROCKET`
  4. Brand D: `UNIWARE` + Brand-managed (`shipping=None`)
  5. Brand E: `HEALTH_TRIBE` manual + `SHIPROCKET`
  6. Brand F: `HEALTH_TRIBE` inventory + `SHIPROCKET`
- **Multi-brand cart allocation (`allocate_multi_brand_cart`)**: groups checkout items by `partner_id`, selects a single serviceable warehouse by `(priority, facility_id)`, enforces single inventory pool authority per `(partner_id, facility_id, sku_id)`, and enforces a single OMS authority per partner sub-order.
- **Shared central Shiprocket account**: `Connection.account_id` + `shared_account=True` lets one Health Tribe Shiprocket account serve multiple approved brand warehouses (`WarehouseRouteConfig.logistics_account_id`) while retaining strict `partner_id` isolation in `Scope`, `OperationLedger`, and `ShipmentRepository`.
- **Immutable historic routes**: orders retain original connection, generation, warehouse, and provider bindings (`Route.assert_current` / `PersistentShipmentRepository.assert_plan`).

## 3. Uniware Integration Models (A vs B)
- **Model A (Implemented in M1 — Marketplace Channel)**: Uniware acts as the client calling Health Tribe's 10 marketplace routes (`POST /authToken`, `GET /productsCount`, `GET /products`, `GET /orders`, `POST /updateInventory`, `POST /orders/cancel`, `POST /orders/dispatch`, `POST /orders/labels`, `GET /courierDetails`, `GET /orders/labels`).
- **Model B (Assessed, Not Implemented)**: Direct Uniware enterprise tenant APIs where Health Tribe calls `<tenant>.unicommerce.com` REST APIs with tenant OAuth/Bearer tokens and `Facility` headers. Model B is only required if a brand cannot use Unicommerce's standard Marketplace Channel integration and requires per-tenant API credentials, vendor whitelisting, and separate contractual access.

## 4. Module Layout (`uniware_shiprocket/commerce_integrations/`)
- `routing.py`: Capability routing, multi-brand cart allocation, warehouse & single-authority checks.
- `uniware.py`: Hardened 10-route Uniware Marketplace FastAPI router + strict allowlisted projections.
- `shiprocket.py`: Guarded async Shiprocket REST client (`OperationLedger` + `LocalTrail` + `allow_mutations=False` default).
- `shipping_webhook.py`: Authenticated, account-bound Shiprocket tracking webhook inbox.
- `fulfilment.py`: `FulfilmentCoordinator` (`prepare_label`, `schedule_pickup`, `prepare_reverse`, `cancel_package_shipment`).
- `reconciliation.py`: Separate state machines, multi-package aggregation, stale inventory & out-of-order tracking guards, uncertain-write evaluation.
- `reference_store.py`: Offline-only SQLite `PersistentShipmentRepository` and `LocalReconciliationStore` (must never be mounted in staging/production).
- `admin_contracts.py`: Role- & partner-scoped Admin backend router aligned with `commerce_integration_role_grants`.
- `local_reference.py`: M1 SQLite UAT fixture store for Uniware channel tests.
