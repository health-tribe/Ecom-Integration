# Backend integration handoff
## Ownership boundaries
The standalone connector owns provider connectivity, OAuth storage, catalogue copies, mappings, provider stock evidence, routing claims, provider order references, after-sales execution evidence and integration diagnostics. Health Tribe owns canonical partner and catalogue masters, prices, orders, splits, tax and shipping calculations, customer payments, rewards, refunds, settlement and customer support. Partner owns inventory and fulfilment. Uniware is a future adapter. No production connector execution is enabled in this delivery.

## Composition and interfaces
| Interface | Existing backend obligation | Local reference |
|---|---|---|
| PartnerRepository.get_partner | Return canonical eligible partner or None, enforce partner isolation | test_phase2a.Partners (dummy only) |
| ConnectionRepository + LifecycleRepository | Shared connection persistence, state revisions, verified evidence, claims | LocalPhase2ARepository |
| CatalogueMappingRepository | Jobs, staging, snapshots, canonical eligibility, versioned mappings | LocalPhase2ARepository |
| MasterData.sku_eligible / warehouse_approved | Resolve current listing eligibility and optional fulfilment approval | Dummy Masters; replace in backend |
| InventoryRepository | Versioned policy + observations, webhook watermark | LocalPhase2BRepository |
| OrderSource.approved_order / approved_action | Supply immutable canonical approved snapshots, not client-provided money/addresses | test fixture; no production implementation |
| OrderRepository | Route and claim transaction, action idempotency, historical ownership | LocalPhase2BRepository |
| MonitoringRepository | Scoped, bounded diagnostics over real stores | LocalMonitoringRepository |
| Admin dependency | Validated backend identity, role, canonical partner grants; default deny | AdminPrincipal |
| Credential service | Encrypted merchant credentials, OAuth state and refresh; secret/key management | MerchantCredentialStore / MerchantOAuth |

### Composition reference (illustrative, do not paste into existing backend blindly)
```python
# Instantiate the actual canonical adapters and ONE shared repository.
phase2a = Phase2AService(partners, repo, repo, masters, read_factories)
stock = InventoryService(phase2a, repo, manual_reader=authoritative_reader)
orders = OrderService(phase2a, stock, repo, approved_order_source,
                      order_factories, allow_test_writes=False)
monitor = MonitoringService(monitoring_repo, trail)
app.include_router(create_admin_router(
    partners, repo, merchant_oauth, incidents, recovery,
    admin_dependency=authenticated_admin_dependency,
    assignee_validator=canonical_assignee_validator,
    phase2a=phase2a, inventory_service=stock,
    order_service=orders, monitoring_service=monitor))
app.add_middleware(TrailMiddleware, trail=trail)
```
`ShopifyReadProvider` uses MerchantOfflineAuth; `ShopifyOrderProvider` factory must use a client bound to the same connection and protected ledger/recovery. Do not set test writes true in the production composition root. SQLite reference classes and local flock are not multi-host production repositories. Do not put dummy fixture classes in the deployed app.

### Backend integration sequence
1. Inspect existing Health Tribe partner/catalogue/order/auth schemas and existing commerce services. Identify canonical IDs and FK types. Reuse tables and extend existing repositories only where gaps exist. Review PostgreSQL design template and produce actual migrations separately.
2. Compose read-only routes with validated backend principals. Test token/role/partner enforcement for every route and ensure existing API prefixes are not duplicated. Secure OAuth browser callback and credential secrets; validate scopes and shop identity. Explicitly bind webhook tenant to a trusted ingress/registration identity, not only a shop-domain header.
3. Wire the single durable inbox to inventory watermark and lifecycle processing, route claims and ledger to canonical orders, and canonical approval snapshots to after-sales. Use split-order identity where a cart has several partners. Backfill historical routes only after matching original order/connection/reference and verified external IDs.
4. Use transactional constraints, distributed worker leases and fencing, versioned inventory contexts, recovery/incident audit. Scheduler enrollment belongs to trusted operator/worker lifecycle. Replace local locks before multi-instance rollout.
5. Add Admin screens per ADMIN_WORKFLOWS.md. Test read and write permissions, stale stock, explicit optional warehouses, uncertainty, asynchronous cancellation and failure states. No direct frontend credentials or financial amounts accepted as authority.
6. Complete staging/live dummy-store acceptance and security review; keep production writes blocked until release owner signs off.

### Monetary and stock contract
`ApprovedOrder` contains canonical partner/order/revision, test flag, tuple of `ApprovedLine(sku_id,quantity,unit_price)`, INR currency, total, optional shipping address, taxes_included. Current reference accepts simple tax-inclusive INR line totals; shipping surcharge/discount/tax complexity must be validated before production. Inventory availability is not a hold. `ApprovedAction` contains canonical action ID, kind, test flag, external line ID, quantity, approved amount and restock flag. Client sends action ID only. Refund partner-side test gateway record is not customer money movement.

### Recovery runbook
On UNCERTAIN or timeout, show original route and correlation. Lock the canonical order from redispatch; inspect operation ledger and financial recovery evidence. For abandoned local claims use `LocalRecoveryService.recover(..., writers_upgraded=True)` only with trusted partner scope. For lower-level IN_PROGRESS ledger quarantine stop ALL writers and explicitly attest `writers_stopped=True`. For ambiguous refund/return use `inspect_after_sales_candidate` to gather read-only evidence; exact amounts do not prove identity. Human review or stronger provider evidence required. Never resend automatically or switch an existing route.
