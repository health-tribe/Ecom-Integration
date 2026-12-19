# Developer handover and release gates (Updated Phase 5)

## Working base and integration instruction

Repository: `health-tribe/Ecom-Integration` (base `14424733dd105f8799f0f71b647c33579514f765`, originally started from M1 `6f13b8c5`). Work on a separate local review branch and preserve existing Shopify, customer support, Admin, payment, rewards and settlement modules. The package is not a live installation. No branch, AWS infrastructure, canonical DB or provider account was mutated during creation.

1. Source lives under `uniware_shiprocket/commerce_integrations/` and draft PG migrations under `uniware_shiprocket/migrations/`. Do **not** reapply the historical M1 patch over the Phase 5 hardened source.
2. Run the offline suite (`85` tests), then the unchanged allowlisted Shopify (`364`) and Customer Support (`200`) regressions.
3. Read [AS_IS_INFRASTRUCTURE.md](file:///Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/docs/AS_IS_INFRASTRUCTURE.md), [DATABASE_MIGRATION_REVIEW.md](file:///Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/docs/DATABASE_MIGRATION_REVIEW.md), and [CANONICAL_HOST_IMPLEMENTATION_PLAN.md](file:///Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/docs/CANONICAL_HOST_IMPLEMENTATION_PLAN.md) prior to host changes.
4. See [REVIEW_FINDINGS_REGISTER.md](file:///Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/docs/REVIEW_FINDINGS_REGISTER.md) for closure of `RV-01`..`RV-12`.

## Canonical backend integration work (not implemented in M1)

- Implement MarketplaceBackend using existing partner registry, explicit grants, credentials and catalog/order repositories; no duplicate production seller registry. Dedicated seller credentials must be scoped to Uniware connection, hashed, rotated, rate-limited and revocable. Tokens must enforce partner/connection generation on each call; protect auth and traffic with rate limits and TLS. Do not persist raw secrets.
- Implement additive capability/warehouse/SKU routing, with a single authority per inventory pool and OMS per order/partner fulfilment. Shopify and Uniware capabilities may coexist only with explicit ownership. Persist original provider, account, facility, SKU mapping, generation, package and business intention; drain pending mutations before switching. Continue to route historic orders with their original connection.
- Implement durable Postgres inbox and reconciliation worker for UC observations and Shiprocket tracking. Use canonical ownership lookups, transactions, leased claims/fencing, bounded retry and dead letter behavior. UC absolute observations have no source version: compare against authoritative inventory or negotiated source version, never add them or apply stale updates. Same cancellation/dispatch must never trigger duplicate inventory or financial side effects. Unknown statuses, missing mappings and conflicting timestamps route to Resolution Centre.
- Translate approved canonical listing/price projections and released checkout suborders onto vendor allowlisted schemas. Expose only required shipping PII; never forward health context, user profile, rewards history or internal margin data. Confirm per-item pricing, tax, units, date, SLA and order status mapping. Source dates must be converted to Indian timezone. Exclude unverified or unpublished listings. Use SQL pagination, stable ordering and bounded date ranges.
- Mount `create_uniware_router(backend)` at a provider-approved base URL and `create_tracking_router(backend)` at the agreed opaque webhook path. Never mount LocalReferenceStore in staging/production. Existing APIs/auth/routers should stay intact.
- Inject ShiprocketClient with a backend secret-vault accessor, existing operation ledger and API trail. Implement authorize(scope, action, payload) by checking actual account/facility/package/resource and action entitlements; no permissive production callback. Implement mutation_lease and separate package_lease as canonical distributed leases (avoid nested-lock deadlocks). Client's write gate is false by default and must remain false until approved UAT.
- Persist Shiprocket source order ID, external order ID, shipment ID, AWB, courier, route and operation outcome, unique per account/package. Implement ShipmentRepository with transactional scope and binding conflict checks, approved courier map, package version, and explicit pickup approval. Never automatically adopt or replay ambiguous external orders. A confirmed ledger result is recoverable and does not mean order delivery/cancellation/refund is final.
- Host-private PDF loader must enforce provider-approved HTTPS storage origin, public IP egress policy/SSRF prevention, no redirects, size/type check and private encrypted storage. Never pass source label URLs or customer addresses to public UI/logs. Health Tribe invoice/brand tax ownership and logistics reconciliation require review.
- For callbacks, acknowledgement is durable receipt only. Validate actual provider retry/return semantics, shipping label response shape, token expiry/error behavior, and status flow with vendor. Store receipts before responding. Implement ingress metadata-only trail with authenticated attribution, not bodies.
- Implement read-only account verification and pickup-location mapping in Admin before any active route. Feature flags/capability settings for seller shipping vs marketplace shipping, COD, courier/warehouse eligibility, rate/pincode exceptions. Shiprocket pickup registration is an approved admin operation, not an implicit side effect of creating orders.
- Support after-sales workflows through existing customer support and finance services: cancellation/return approval, return window by SKU, reverse pickup, RTO, NDR review and reconciliation. No refund or reward reversal triggered solely by external provider receipt. Implement NDR mutation/reattempt approval later; M1 only reads NDR cases. Implement shipping charge, weight discrepancy, invoice and COD remittance imports and settlements separately once commercial policies and account permissions are confirmed.

## Live approval gates

| Gate | Evidence |
|---|---|
| UC integration team agreement | Marketplace channel onboarding, approved base route set, seller-specific authentication, stated shipment mode, UAT test production account |
| Shiprocket account | Dedicated API user, authorised reference channel, mapped brand pickup locations and multi-brand commercial agreement |
| Backend | Additive Postgres migration/backout on explicitly approved isolated test DB, canonical role/partner isolation, route fencing, durable inbox and workers, OpenAPI |
| Admin | Partner connection, facility mapping, inventory/OMS/logistics authority, verification, shipping incidents, settlement reconciliation |
| UAT | Read-only credential check; synthetic/sandbox controlled order/partial shipment/returns and cancel tests with separate approval for writes |
| Release | Full original Shopify allowlist, new provider regression, combined host and customer-support tests; no production credentials in client; rollout feature flags off by default |
| Deployment | Explicit approval after UAT and verification, never use staging branch to develop or auto-trigger deployment |

## Known gaps

- Only generic marketplace channel integration built. Direct enterprise Uniware tenant APIs are a different integration model and not built.
- This is offline implementation with mocked provider calls. No live API credentials, vendor-certified contract tests or approvals are available.
- Uniware optional invoice/acceptance/manifest/explicit push-order and cancellation-to-UC endpoints are not included; standard pull/status flow is implemented. Confirm mandatory/conditional scope with UC solutioning. Generic mode documentation is ambiguous, so mode is pinned per seller in M1.
- UC status/inventory projection worker, durable host tracking backend, production database, Admin/Flutter screens and existing API router composition are not yet implemented. Local fixture inbox does not advance real stock, invoice, cancellation or dispatch state.
- Shiprocket read-only serviceability and tracking, creation, AWB, label, pickup, manifest, cancel and reverse-order calls are implemented; invoice print, direct pickup registration, NDR actions, remittance, discrepancy and billing API modules are deferred. Provider response shapes can vary by account; conservative success evidence can lead to UNCERTAIN rather than false success.
- Exact shipment charge/tax and item allocations (including GST and one order across multiple brands/shipments) need commercial and finance validation.
- Reference fixture SQLite is deliberately restricted to non-production tests; production data belongs in existing Postgres schemas. No production changes in this package.
