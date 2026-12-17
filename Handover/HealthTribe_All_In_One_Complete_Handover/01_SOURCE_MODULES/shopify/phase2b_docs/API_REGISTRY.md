# API registry — Phase 2B
Prefix /api/v1/integration. Existing Phase 1: 13 routes across admin and webhook app. Phase 2A: 16 routes, see phase2a_docs/API_REGISTRY.md. Phase 2B: 14 new routes, 43 total across applications; admin OpenAPI contains 41 routes, excluding two webhook app routes.

## Inventory (5)
Base /partners/{partner_id}/integrations/{connection_id}/inventory
|Method|Suffix|Purpose|
|---|---|---|
|GET|/configuration|Read policy|
|PUT|/configuration|Versioned policy update|
|GET|/skus/{sku_id}|Read cached availability|
|POST|/skus/{sku_id}/refresh|Read provider stock and persist|
|POST|/refresh|Batch refresh up to 25 SKUs|

## Orders (5)
Base /partners/{partner_id}/orders/{order_id}
|Method|Suffix|Purpose|
|---|---|---|
|POST|/dispatch|Approved test order handoff (disabled default)|
|GET|/route|Pinned connection and execution status|
|GET|/status|Historical provider status|
|GET|/shipments|Shipment summary|
|POST|/cancel|Approved cancellation (disabled default)|

## After-sales (4)
Same orders base.
|Method|Suffix|Purpose|
|---|---|---|
|POST|/refunds|Approved partner-side test refund (finance/super admin)|
|POST|/returns|Approved test return|
|GET|/returns|Historical provider returns|
|GET|/actions|Action history|

Existing backend reuse: partner registry, product/SKU master, warehouse master, checkout/order approvals, payment/refund/settlement authority, auth, inventory reservations. Internal methods: inventory, dispatch, status, shipments, returns, action; existing 10-method CommerceProvider contract preserved. Phase 2C proposed 8 endpoints.
