# Backend handover

## Scope and authority
Health Tribe owns checkout, product approval, customer relationship, pricing, rewards, real payment/refund execution, settlement and customer support. Shopify partner owns stock and fulfilment. A single Earthed Backend Sync application is intended for multiple independent merchant stores, with one app identity and separate merchant offline tokens. One active provider per partner (SHOPIFY or UNIWARE); Uniware implementation excluded. Reuse existing partner registry; do not create another. Do not delete historical provider/order associations on switching; remove the previous active route only after draining unresolved operations and preserve audit history.

## Architecture
```mermaid
flowchart TD
 A[App / Admin] --> B[Existing FastAPI backend]
 B --> C[Partner registry and active connection repository]
 C --> D[IntegrationRouter / ShopifyAdapter]
 D --> E[ProtectedWriteExecutor + OperationLedger]
 E --> F[ShopifyClient + MerchantOfflineAuth]
 F --> G[Merchant Shopify GraphQL API]
 G --> H[Webhook receiver]
 H --> I[Durable inbox]
 I --> J[Inventory and lifecycle worker]
 J --> K[Projections and incident centre]
 E --> L[FinancialRecovery]
 L --> K
 F --> M[API Transaction Trail]
 H --> M
 B --> M
```
Current SQLite implementations are reference components; production must use existing PostgreSQL and secure credential management. No existing backend repository was inspected or changed.

## Composition and integration order
1. Preserve existing auth, user/order/partner/SKU tables. Implement `PartnerRepository.get_partner(partner_id)`, `ConnectionRepository.get_active_connections(partner_id)`, `register_pending(request, actor_id)` and `get_connection(partner_id, connection_id)` (admin router needs the last method even if not declared in Protocol). Enforce store identity ownership and atomic unique active provider per partner. Activation is a backend-owned transition after verification and SKU/location checks. Enforce generation/fencing at each dispatch, not only when adapter created.
2. Create OAuth credential store and `MerchantOAuth(client_id, client_secret, public_base_url, required_scopes, store, trail=trail)`. Secrets in Keychain for local dev; production secret manager and encryption key rotation. Set HTTPS callback `/api/v1/integration/oauth/shopify/callback`. One-use invite and state expire after 900 seconds. Verify scopes and store domain before activation. Reauthorization, uninstall/revocation, privacy/compliance webhooks and distributed refresh locking require production work; independent merchant install still unverified.
3. Create `OperationLedger(operation_db)` then `FinancialRecovery(operation_db, incident_db)`, sharing ledger DB. Instantiate `ShopifyClient(MerchantOfflineAuth(oauth, connection), trail=trail)` and `ShopifyAdapter(client, ledger, connection, financial_recovery=recovery)`. Close client at lifecycle end. Pass recovery explicitly; do not assume default wiring. Validate exact current code signatures from packaged source. Use stable operation IDs per business intention; same ID and payload cannot create another mutation. Changed payload conflicts. HTTP or GraphQL uncertainty requires read-only reconciliation, never blind mutation retry. Local production writes are intentionally blocked.
4. Use `webhook_receiver.create_app(secret, db_path, allowed_shops, trail=trail)` for local reference. Mount equivalent backend endpoint with raw body HMAC verification before JSON processing, active store ownership, event deduplication, durable ACK. Replace static allowlist with authoritative connection lookup and enforce allowed topics. Subscribe merchant stores only after verification. Handle unrelated merchant orders without attempting to project them into Health Tribe; current worker uses a test order allowlist. Do not start a continuous worker on production with that test allowlist.
5. Instantiate `AutomaticLifecycleWorker(client, db_path, partner_id, allowed_orders, financial_recovery=recovery)` in local tests. `run_once` / `run_forever` handles bounded inventory and lifecycle processing plus incidents. Local file lock is not a distributed lock; production needs DB leases/claiming, crash recovery, job supervision and per-connection fencing. Store event identity and update timestamp; duplicate/stale events must not overwrite newer data. Conflicts need authoritative reads. No blanket mutation replay.
6. Integrate admin router `create_admin_router(partners, connections, oauth, incidents, recovery, admin_dependency=..., assignee_validator=...)`; here recovery means `IncidentRecovery`, not `FinancialRecovery`. Use trusted authenticated principal, not caller-provided role or partner list. Make permissions and incident assignment changes transactional. No activation/disconnect API currently supplied. See API_AND_ADMIN.md.

## Inventory and catalogue
Map Health Tribe SKU + partner connection to Shopify variant GID, numeric inventory item ID and approved location IDs. Keep external variant and item IDs distinct. Catalogue page cursor and nested pagination need verification/completion. Initial import from Shopify is staging data, not approval to publish. Inventory projection is keyed by provider/store/item/location and stores absolute available quantity, not deltas. Aggregate only eligible locations; do not treat negative inventory as sellable. Stock from other sales channels is reflected only when they update Shopify. Webhook delivery is asynchronous; authoritative pre-check plus provider order enforcement, reservation/compensation and periodic reconciliation are required. Do not use BYPASS for real stock deduction. Local order writer default BYPASS is intentional for dummy tests only. Preserve mapping across provider changes and route historical order lifecycle to original provider.

## Orders and finance
Adapter reads: get_shop, get_catalogue_page(first,cursor), get_inventory(variant_id), get_order(order_id), get_shipments(order_id), get_returns(order_id).
Writes: create_order(operation_id,order_reference,order,inventory_behaviour=None); cancel_order(operation_id,order_id,reference,restock=False,refund=False,reason='OTHER'); create_refund(operation_id,order_id,reference,line_item_id,quantity,amount); create_return(operation_id,order_id,reference,fulfillment_line_item_id,quantity).
Current writes allow only test/simulated orders/payments. Do not simply toggle test_mode. Implement trusted SKU and amount derivation, real payment ownership, tax and shipping breakdown, eligibility and cumulative per-line/refund guards, concurrent order-level coordination, payment reconciliation and approval. Shopify cancellation returns CANCELLATION_SUBMITTED for accepted jobs, not final success; verify asynchronously. Refund/return creation is distinct from completion. Keep real refunds in Health Tribe payment system; Shopify mirror must not double-refund. Recovery evidence is not authorisation to replay. Resolve operation incidents only using verified evidence and backend audit actions.

## Event topics tested
inventory_levels/update, orders/updated, orders/cancelled, fulfillments/create, fulfillments/update, fulfillment_events/create, refunds/create, returns/close. Webhook payloads may contain only resource ID: hydrate authoritative state and verify parent order. Existing delivery-parent scan is test-only; replace with indexed order/shipment mapping and complete pagination. Mandatory app/privacy topics and lifecycle changes still need implementation and verification against current Shopify requirements.
