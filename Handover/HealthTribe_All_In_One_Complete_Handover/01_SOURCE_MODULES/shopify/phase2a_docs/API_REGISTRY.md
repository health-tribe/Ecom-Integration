# API registry — Phase 2A candidate
Admin base: `/api/v1/integration/partners/{partner_id}`. Connection base C: `/integrations/{connection_id}` relative to admin base. All new endpoints use existing AdminPrincipal and partner scope. Read roles: CUSTOMER_CARE, OPERATIONS_ADMIN, FINANCE_ADMIN, TECHNICAL_ADMIN, SUPER_ADMIN; mutations: OPERATIONS_ADMIN, TECHNICAL_ADMIN, SUPER_ADMIN. Default auth denies. Error status: 401 unauthenticated, 403 scope/role denied, 404 missing resource, 409 state/version/uniqueness/provider conflicts, 422 invalid request.

## Existing 13 HTTP endpoints (11 admin, 2 webhook)
|Method|Path|Phase 2A action|
|---|---|---|
|POST|/integrations|Reuse registration|
|POST|C/authorize|Extend reauthorisation|
|GET|/api/v1/integration/oauth/shopify/start|Reuse|
|GET|/api/v1/integration/oauth/shopify/callback|Extend state recheck|
|GET|C/status|Reuse|
|POST|C/verify|Persist evidence when Phase 2A wired|
|GET|/incidents|Reuse|
|GET|/incidents/{incident_id}|Reuse|
|GET|/incidents/{incident_id}/history|Reuse|
|POST|/incidents/{incident_id}/actions|Reuse|
|POST|/incidents/{incident_id}/retry|Reuse|
|GET|/health|Separate webhook app, reuse|
|POST|/webhooks/shopify|Separate webhook app, reuse|

## New 16 HTTP endpoints (implemented, opt-in)
|Method|Path|Input/response|
|---|---|---|
|GET|/integrations|Connection list (no credentials)|
|POST|C/activate|Fresh verification; connection view|
|POST|C/deactivate|Connection view, DRAINING|
|POST|C/switch|previous_connection_id; atomic switch|
|POST|C/catalogue/sync|mode INITIAL or INCREMENTAL, optional job_id; one page, job view|
|GET|C/catalogue/sync/{job_id}|Job state, pages, revision, watermark, last error|
|GET|C/catalogue|offset, limit; committed catalogue|
|GET|C/sku-mappings|offset, limit; mapping list|
|POST|C/sku-mappings|local_id, external_id, priority; mapping view|
|PUT|C/sku-mappings/{mapping_id}|Same + expected_version; mapping view|
|DELETE|C/sku-mappings/{mapping_id}|expected_version query parameter; soft deactivation|
|GET|C/locations|cursor; provider location page|
|GET|C/warehouse-mappings|offset, limit; mappings (separate from discovery)|
|POST|C/warehouse-mappings|local_id, external_id, priority; mapping view|
|PUT|C/warehouse-mappings/{mapping_id}|Same + expected_version|
|DELETE|C/warehouse-mappings/{mapping_id}|expected_version query parameter; soft deactivation|

Total after opt-in: 29 across admin and webhook apps. Consolidated initial/incremental sync into one endpoint; added separate warehouse mapping list. 10 pre-existing CommerceProvider methods remain internal: get_shop, get_catalogue_page, get_inventory, get_order, get_shipments, get_returns, create_order, cancel_order, create_refund, create_return. New onboarding ReadProvider methods: verify, catalogue_page, locations, location. No new order or financial APIs in this phase.

Existing backend reuse required: partner eligibility; canonical SKU listing eligibility; warehouse approval; authenticated principal; authoritative connection/data persistence; app assembly; order identity and original provider/connection pinning in Phase 2B.

Phase 2B/2C APIs remain proposed: inventory (5), order management (5), refunds/returns (4), transaction explorer (5), dashboard (3). Counts provisional; avoid duplicate commerce functionality.
