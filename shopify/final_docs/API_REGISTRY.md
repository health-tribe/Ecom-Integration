# Complete API registry — v1.1.0
49 Admin HTTP operations + 2 separate webhook app operations = 51. API contracts generated from actual fully composed FastAPI schema in offline acceptance. No new public API in Phases 3, 4 or final stage.
All Admin APIs except OAuth start/callback require trusted principal, role and partner scope. OAuth uses signed/one-time session and browser state. Webhook route validates HMAC and store allowlist; production trusted tenant binding still required. Health route is a health probe, not business API.
| Phase | Method | Exact path | Handler summary |
|---|---|---|---|
| 1 | GET | `/api/v1/integration/oauth/shopify/callback` | Merchant Callback |
| 1 | GET | `/api/v1/integration/oauth/shopify/start` | Merchant Start |
| 1 | GET | `/api/v1/integration/partners/{partner_id}/incidents` | List Incidents |
| 1 | GET | `/api/v1/integration/partners/{partner_id}/incidents/{incident_id}` | Incident Details |
| 1 | POST | `/api/v1/integration/partners/{partner_id}/incidents/{incident_id}/actions` | Incident Action |
| 1 | GET | `/api/v1/integration/partners/{partner_id}/incidents/{incident_id}/history` | Incident History |
| 1 | POST | `/api/v1/integration/partners/{partner_id}/incidents/{incident_id}/retry` | Retry Incident |
| 1 | POST | `/api/v1/integration/partners/{partner_id}/integrations` | Register Integration |
| 1 | POST | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/authorize` | Authorize Merchant |
| 1 | GET | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/status` | Integration Status |
| 1 | POST | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/verify` | Verify Connection |
| 1 | GET | `/health` | Health |
| 1 | POST | `/webhooks/shopify` | Receive Webhook |
| 2A | GET | `/api/v1/integration/partners/{partner_id}/integrations` | List Connections |
| 2A | POST | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/activate` | Activate Connection |
| 2A | GET | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/catalogue` | Catalogue |
| 2A | POST | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/catalogue/sync` | Sync |
| 2A | GET | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/catalogue/sync/{job_id}` | Sync Status |
| 2A | POST | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/deactivate` | Deactivate Connection |
| 2A | GET | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/locations` | Locations |
| 2A | GET | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/sku-mappings` | List Sku |
| 2A | POST | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/sku-mappings` | Create Sku |
| 2A | DELETE | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/sku-mappings/{mapping_id}` | Deactivate Sku |
| 2A | PUT | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/sku-mappings/{mapping_id}` | Update Sku |
| 2A | POST | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/switch` | Switch |
| 2A | GET | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/warehouse-mappings` | List Warehouse |
| 2A | POST | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/warehouse-mappings` | Create Warehouse |
| 2A | DELETE | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/warehouse-mappings/{mapping_id}` | Deactivate Warehouse |
| 2A | PUT | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/warehouse-mappings/{mapping_id}` | Update Warehouse |
| 2B | GET | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/inventory/configuration` | Config |
| 2B | PUT | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/inventory/configuration` | Configure |
| 2B | POST | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/inventory/refresh` | Batch |
| 2B | GET | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/inventory/skus/{sku_id}` | Availability |
| 2B | POST | `/api/v1/integration/partners/{partner_id}/integrations/{connection_id}/inventory/skus/{sku_id}/refresh` | Refresh |
| 2B | GET | `/api/v1/integration/partners/{partner_id}/orders/{order_id}/actions` | Actions |
| 2B | POST | `/api/v1/integration/partners/{partner_id}/orders/{order_id}/cancel` | Submit Cancel |
| 2B | POST | `/api/v1/integration/partners/{partner_id}/orders/{order_id}/dispatch` | Dispatch |
| 2B | POST | `/api/v1/integration/partners/{partner_id}/orders/{order_id}/refunds` | Submit Refund |
| 2B | GET | `/api/v1/integration/partners/{partner_id}/orders/{order_id}/returns` | Read Returns |
| 2B | POST | `/api/v1/integration/partners/{partner_id}/orders/{order_id}/returns` | Submit Return |
| 2B | GET | `/api/v1/integration/partners/{partner_id}/orders/{order_id}/route` | Route |
| 2B | GET | `/api/v1/integration/partners/{partner_id}/orders/{order_id}/shipments` | Read Shipments |
| 2B | GET | `/api/v1/integration/partners/{partner_id}/orders/{order_id}/status` | Read Status |
| 2C | GET | `/api/v1/integration/partners/{partner_id}/monitoring/correlations/{correlation_id}` | Correlation |
| 2C | GET | `/api/v1/integration/partners/{partner_id}/monitoring/dashboard/exceptions` | Exceptions |
| 2C | GET | `/api/v1/integration/partners/{partner_id}/monitoring/dashboard/operations` | Operations |
| 2C | GET | `/api/v1/integration/partners/{partner_id}/monitoring/dashboard/overview` | Overview |
| 2C | GET | `/api/v1/integration/partners/{partner_id}/monitoring/transactions` | Transactions |
| 2C | GET | `/api/v1/integration/partners/{partner_id}/monitoring/transactions/export` | Export |
| 2C | GET | `/api/v1/integration/partners/{partner_id}/monitoring/transactions/failures` | Failures |
| 2C | GET | `/api/v1/integration/partners/{partner_id}/monitoring/transactions/{transaction_id}` | Detail |

## Contract and role details
See `evidence/OPENAPI_ADMIN.json` and `evidence/OPENAPI_WEBHOOK.json` for exact schemas, request bodies and validation. Phase-specific API registries provide role rules; technical/super roles for transaction payloads, finance/super for refund, operator roles for dispatch/cancel/return and configuration, authorized readers for general views. No production write enablement.

## Internal adapter and reuse inventory
Existing 10 CommerceProvider methods: `get_shop`, `get_catalogue_page`, `get_inventory`, `get_order`, `get_shipments`, `get_returns`, `create_order`, `cancel_order`, `create_refund`, `create_return`. New internal contracts: `ReadProvider.verify`, `catalogue_page`, `locations`, `location`, inventory read; `OrderProvider.dispatch/status/shipments/returns/action`; `LocalAutomation.configure/tick/run_forever`; `LocalRecoveryService.recover`; `quarantine_abandoned`, `after_sales_evidence`, `inspect_after_sales_candidate`. These are not public HTTP APIs.

Existing backend reuse required: PartnerRepository; canonical SKU/warehouse approvals; checkout/approved orders/actions; payment/refund/settlement authority; existing auth, order and inventory reservation; canonical PostgreSQL persistence. No proposed additional public endpoints for final stage.
