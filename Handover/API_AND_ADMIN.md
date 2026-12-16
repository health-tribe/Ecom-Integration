# Admin integration contracts
Base `/api/v1/integration`. Existing router is mounted by backend. Obtain authoritative OpenAPI via app.openapi() after composing the real repositories/dependencies; this table is the reviewed route contract, not a generated OpenAPI schema.

| Method/path (relative to base) | Request | Success / purpose |
|---|---|---|
| POST /partners/{partner_id}/integrations | provider, store_id | 201 connection fields, PENDING |
| POST /partners/{partner_id}/integrations/{connection_id}/authorize | none | authorization_url, no-store |
| GET /oauth/shopify/start | ticket query | 302 Shopify authorization, secure state cookie |
| GET /oauth/shopify/callback | signed Shopify query and state cookie | connection_id, partner_id, status AUTHORISED |
| GET /partners/{partner_id}/integrations/{connection_id}/status | none | public connection fields, merchant credential/expiry state |
| POST /partners/{partner_id}/integrations/{connection_id}/verify | none | verification PASSED, shop_id, granted_scopes, activation_required |
| GET /partners/{partner_id}/incidents | none | open incident rows |
| GET /partners/{partner_id}/incidents/{incident_id} | none | incident details |
| GET /partners/{partner_id}/incidents/{incident_id}/history | none | action history |
| POST /partners/{partner_id}/incidents/{incident_id}/actions | action, optional remarks, assigned_to | updated action/result |
| POST /partners/{partner_id}/incidents/{incident_id}/retry | remarks | retry request result |

Webhook POST /webhooks/shopify (separate app): signed raw JSON and Shopify headers; returns received and duplicate booleans on durable persistence. 401 invalid HMAC, 403 unknown store, 400 bad metadata/JSON, 413 oversized, 503 storage unavailable. Never forward raw payloads to UI.

Admin errors: 401 unauthenticated, 403 role or partner denied, 404 connection/incident not found, 409 rejected state or verification, 422 invalid request model. OAuth invalid/expired/replayed state returns 400. Public connection fields: connection_id, partner_id, provider, store_id, status. Do not show credential references or tokens. Verification is evidence, not activation. Status is not a guarantee of live access.

## Admin frontend flow
Use existing UI styling and partner registry. Add integrations tab: select provider, enter canonical .myshopify.com domain, register pending connection, generate short-lived link, send to merchant via approved channel, refresh status, verify access and display activation-required. Do not expose invite links in logs; do not treat OAuth callback as automatic activation. Existing backend must supply activation/switch/disconnect endpoints before UI enables those controls. Show inventory mapping by approved location and SKU, last sync, stale/conflict state; no invented endpoints for catalogue mapping.

Resolution Centre: list incidents, filter by partner/status/team using backend contracts; detail shows source type/id, order reference, classification, actions and timeline. ASSIGN requires authorised assignee; START/ADD_NOTE/RESOLVE/REOPEN subject to role and state. Verify actual action tokens against source. Customer care reads only; operations/technical/finance role rules plus explicit partner membership; finance restrictions and assignee permissions server-side. Retry endpoint permits eligible assigned dead-letter lifecycle events, not mutation replay or arbitrary conflicts. Inventory failed/reconcile items require investigation. No API trail explorer endpoints currently shipped: implement restricted search/detail and audit access separately.
