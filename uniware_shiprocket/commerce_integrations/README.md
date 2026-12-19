# Health Tribe Uniware + Shiprocket + Unified Commerce Integration (H1 Closure & H2 Contract Package)

**Base:** health-tribe/Ecom-Integration, main (`14424733`, originally branched from M1 `6f13b8c5`).
The new package is additive inside `uniware_shiprocket/`. Existing Shopify files and customer support modules remain unchanged. This package implements **10** Uniware marketplace channel method/path operations (**9** unique paths), **20** Shiprocket outbound logistics operations (**20** unique paths), **1** Shiprocket tracking webhook, and **10** Commerce Ops Admin contracts (**20** unique FastAPI OpenAPI paths / **21** method/path operations total), plus capability-based multi-brand routing, domain-separated provider contracts (`provider_contracts.py`), directional reconciliation, SSRF-hardened private document loader, unified internal inventory, manual/report integration framework, PG 17.11 verified H1 migration **`20261219_08_unified_oms_logistics.sql`**, the exact **177**-interaction binding register (`docs/H2_IX_BINDING_REGISTER.json`/`.csv`), and the **30**-interaction H2 full-stack contract matrix (`docs/H2_INTERACTION_CONTRACT_MATRIX.json`/`.csv`). It does not modify canonical repositories or deploy to AWS.

## Run locally from the Ecom-Integration root

```bash
shopify/.venv/bin/python -m unittest discover -s uniware_shiprocket/commerce_integrations/tests -t uniware_shiprocket -v
cd shopify && .venv/bin/python run_regression.py
```

The new suite uses HTTPX MockTransport, FastAPI TestClient, fake seller identities, fixture addresses, temporary SQLite and the existing Shopify OperationLedger and LocalTrail. It does not connect to any provider, staging environment or canonical DB. Never seed the local reference repository with actual customers, sellers or secrets.

## Package contents

| File | Responsibility |
|---|---|
| routing.py | Per-partner/facility/SKU capability routing, multi-warehouse split policy, commercial policy snapshots |
| provider_contracts.py | Domain-separated enums (`ConnectionProvider`, `OperationProvider`, `ApiTrailSource`, `InventoryAuthority`) matching SQL CHECKs |
| uniware.py | Ten provider-compatible marketplace routes across 9 unique paths, strict validation, PermissionError->401 handling, allowlists |
| shiprocket.py | Guarded Shiprocket REST client (20 outbound operations), shared-account response isolation, ledger + trail |
| shipping_webhook.py | Authenticated account-bound tracking callback; mapped AWB only + optional unmapped quarantine |
| fulfilment.py | Forward label/pickup/manifest, reverse pickup, and cancellation submission orchestration |
| reconciliation.py | Directional package transition matrices, inventory watermark guard, multi-package aggregation |
| document_loader.py | SSRF-hardened private PDF downloader (HTTPS, origin allowlist, DNS IP guard, 3xx block, SHA-256) |
| internal_inventory.py | Single-authority ATP stock pools, reservations, batch/expiry, quarantine, warehouse transfers |
| manual_reports.py | First-class 10-workflow manual & CSV report framework (preview, checksum dedupe, maker/checker) |
| admin_contracts.py | Ten partner- & role-scoped Commerce Ops Admin API contracts (`allow_mutations=False` default) |
| reference_store.py | Offline SQLite `PersistentShipmentRepository` & `LocalReconciliationStore` (non-prod only) |
| local_reference.py | Offline SQLite UAT fixture backend for Uniware marketplace routes (non-prod only) |
| api_contract.json | Full FastAPI OpenAPI (`20` unique paths / `21` ops) & Shiprocket outbound (`20` ops) + provider enums inventory |
| tests/ | Offline regression, hardening, review-fix, inventory, manual-ops, RBAC, Phase 6B & Phase 6C suites (`122` tests) |

## Uniware channel: external routes under an agreed base URL

All paths below are relative to the MarketplaceBaseUrl negotiated with Unicommerce. Use the provider-defined external paths and parameter names; do not publish under guessed production URLs.

| Method | Relative route | Behaviour |
|---|---|---|
| POST | /authToken | Validate seller-specific channel credentials, issue token |
| GET | /productsCount | Count approved published variants |
| GET | /products | Published catalogue with 50-product pagination, scoped SKU filter |
| GET | /orders | New released order pull (50/page, IST-aware 15-day window) OR specific status lookup (5/page, single order ID) |
| POST | /updateInventory | Validate scope and exact SKU/facility, queue an absolute-stock observation |
| POST | /orders/cancel | Validate items/quantity/order; acknowledge durable observation, not refund |
| POST | /orders/dispatch | Validate item quantities and shipping ownership; record observation |
| POST | /orders/labels | Marketplace shipping: package dimensions in mm, weight in g, seller invoice metadata |
| GET | /courierDetails | Return verified AWB/courier for exact mapped package; otherwise not assigned |
| GET | /orders/labels | Base64 JSON string of verified private PDF for exact mapped item set |

Uniware uses a seller-specific apiKey header. POST authentication was chosen rather than the alternative GET-auth contract to avoid placing passwords in query strings. Confirm provider acceptance of the chosen auth method, error responses, pagination and mixed shipping configurations during vendor onboarding. The generic overview distinguishes shipping modes, while Get Orders FAQ describes per-order thirdPartyShipping. This implementation conservatively pins the mode to each verified channel connection until UC confirms mixed-mode support.

Inventory callbacks lack a reliable source version/event identifier. The inbox preserves absolute observations rather than blindly overwriting newer stock or incrementing/decrementing quantities. The canonical worker must reconcile the authoritative snapshot before material availability changes. Likewise cancellation/dispatch are receipts; actual financial, stock, shipment and support transitions are backend-owned. Validate provider semantics for acceptance acknowledgement vs final processing during UAT. No refund is initiated by these routes.

## Shiprocket outbound capabilities

Base URL: https://apiv2.shiprocket.in/v1/external

- POST /auth/login with dedicated API user; Bearer token in subsequent calls.
- GET /courier/serviceability/ (mapped pickup pincode, destination, COD flag and parcel units).
- POST /orders/create/adhoc and /orders/create/return (distinct, preapproved package IDs).
- POST /courier/assign/awb, /courier/generate/label, /courier/generate/pickup and /manifests/generate.
- GET /orders/show/{id}, /shipments/{id}, /courier/track/awb/{awb}.
- GET /orders with exact channel_order_id and channel filter for uncertainty investigation; never authorizes replay.
- GET /ndr/{awb} (case read only; action/RTO approval deferred).
- POST /orders/cancel and /orders/cancel/shipment/awbs (submission only; verify final state).
- POST inbound /logistics/events/{endpoint_id} with account-specific x-api-key; do not include Shiprocket brand keywords in configured webhook URL.

One stable numeric source reference is derived per canonical partner/package. Same business operation plus changed payload/account/generation conflicts, rather than producing another shipment. Any timeout or unclear write result is UNCERTAIN. A 2xx response without expected evidence is also UNCERTAIN. No blind retries, refund or payment capture. COD is disabled by default. Live external mutation is disabled by default and additionally requires a backend route lease, authorization and verified payment/return/package state. The offline test transport is the only fixture exception to lease injection.

Package units are normalized from Health Tribe millimetres/grams to Shiprocket centimetres/kilograms. Price input is integer paise converted to INR numeric values. The selected payload keeps item prices GST-inclusive and order-level discounts separate; confirm exact tax, discount, COD and invoice accounting in sandbox/UAT before using live customer orders.

## Cross-provider flow

1. Canonical checkout releases only the appropriate partner sub-order after payment and stock checks.
2. Uniware fetches the order. It sends package/invoice metadata; a scoped durable receipt is committed.
3. Canonical worker reconciles the package, authorizes final parcel/warehouse/courier and builds an immutable ShipmentPlan.
4. FulfilmentCoordinator validates courier serviceability, creates the Shiprocket order, binds its shipment, assigns AWB, authoritatively reads the shipment, generates and privately publishes label.
5. Uniware retrieves the exact mapped courier and label. Pickup is a distinct approved operation; manifest follows pickup submission.
6. Shipping events enter durable inbox; authoritative read and item-level transition rules drive the customer's order tracking and partner settlement.

An order can have multiple separately mapped packages. Never mark an entire order delivered because one package delivers. Never submit the same order to both Shopify and Uniware when one is the OMS authority.

## Documentation consulted

- Unicommerce marketplace overview: https://documentation.unicommerce.com/docs/mp-overview.html
- POST authentication: https://documentation.unicommerce.com/docs/mp-post-authentication.html
- Count and products: https://documentation.unicommerce.com/docs/getproductscount.html ; https://documentation.unicommerce.com/docs/getproducts.html
- Orders/status: https://documentation.unicommerce.com/docs/getorders.html ; https://documentation.unicommerce.com/docs/getorders-sync.html
- Inventory: https://documentation.unicommerce.com/docs/updateinventory.html
- Courier/package/label: https://documentation.unicommerce.com/docs/getcourierdetails.html ; https://documentation.unicommerce.com/docs/postlabels.html ; https://documentation.unicommerce.com/docs/getlabels.html
- Dispatch/cancel: https://documentation.unicommerce.com/docs/post-orders-dispatch.html ; https://documentation.unicommerce.com/docs/post-orders-cancel.html
- UC partner testing and onboarding: https://documentation.unicommerce.com/docs/faq-mp.html
- Shiprocket API: https://apidocs.shiprocket.in/
- API user + workflow: https://support.shiprocket.in/support/solutions/articles/43000337456-shiprocket-api-document-helpsheet
- Shiprocket's official public Postman API workspace: https://www.postman.com/shiprocketdev/shiprocket-dev-s-public-workspace/documentation/qu05zax/shiprocket-api

Source review: 18 December 2026. Examples in tests are independently created synthetic examples; no copied customer payloads or provider credentials.
