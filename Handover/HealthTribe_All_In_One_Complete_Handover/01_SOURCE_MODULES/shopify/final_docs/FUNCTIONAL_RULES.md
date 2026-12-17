# Functional rules — consolidated v1.1
| ID | Rule | Enforcement / owner |
|---|---|---|
| INT-01 | Canonical partner eligibility required; no duplicate partner registry. | PartnerRepository, RegistrationService |
| INT-02 | One active provider per partner; verify before activation/switch. | Phase2AService + repository transactional constraint |
| INT-03 | Previous connection becomes DRAINING; old order provider/connection/store immutable. | LocalPhase2ARepository, OrderService |
| INT-04 | No switch during in-flight new dispatch; generation/revision fences prevent stale adapter use. | IntegrationRouter, claim_route, begin_order |
| INT-05 | Merchant reauthorisation preserves connection identity; invitation and callback state checked. | MerchantOAuth, admin_api |
| CAT-01 | Import initial catalogue in bounded pages; resume same job and checkpoint. | Phase2AService.sync |
| CAT-02 | Publish snapshot only after completion; incremental timestamp overlap; full snapshot retires missing items. | LocalPhase2ARepository |
| CAT-03 | Partner price informational, never overwrite Health Tribe pricing or product code. | ReadProvider normalization + canonical backend |
| MAP-01 | Validate canonical SKU approval and active external variant; one-to-one active mapping per connection. | MasterData + mapping repository |
| MAP-02 | Warehouse mapping optional; approved canonical warehouse and active provider location required when used. | MasterData, Phase2AService |
| MAP-03 | Mapping updates require expected_version; deactivation preserves history. | Mapping repository |
| INV-01 | CENTRAL uses provider-reported quantity without warehouse map; aggregate only if opted in. | InventoryService |
| INV-02 | LOCATION_SPECIFIC requires exactly one approved location; AGGREGATED needs complete selected-location evidence. | LocalPhase2BRepository, InventoryService |
| INV-03 | MANUAL uses authoritative injected reader, never fabricated stock. | InventoryService |
| INV-04 | Default 300s freshness; unknown or stale stock is not available. Policy/mapping/generation/webhook changes invalidate cache. | InventoryService + context |
| INV-05 | Avoid double count by one authoritative source and unique external location mapping; canonical backend must detect duplicate physical pools across systems. | Integration + backend inventory authority |
| INV-06 | Availability is not reservation; provider-managed dispatch default. Explicit location allocation blocked if unsupported. | OrderService; ShopifyOrderProvider supports_location_routing=False |
| ORD-01 | Read approved canonical order and revision; only supported INR test order; validate amount, quantity, stock and SKU. | OrderSource + OrderService |
| ORD-02 | Atomically pin provider/store/connection, operation fingerprint and dispatch claim before network mutation. | OrderRepository + OperationLedger |
| ORD-03 | Repeated order ID returns existing route; uncertainty blocks replay/failover. | OrderService + protected writer |
| ORD-04 | HTTP 200 does not establish successful order; inspect status. SUCCEEDED needs external ID; UNCERTAIN requires review. | Admin UI/backend; API trail outcome |
| ORD-05 | Historical status, shipments and actions resolve original connection even after switch. | OrderService.historical |
| AFT-01 | Canonical approved action ID required; verify original test order and reference. | OrderSource + adapter |
| AFT-02 | Cancellation never requests original-payment refund; asynchronous submission is not final cancellation. | ShopifyOrderProvider, ShopifyCancellation |
| AFT-03 | Refund bounded by test payment balance and line quantity; NO_RESTOCK; test gateway only. Return requires delivered eligible quantity. | ShopifyAfterSales |
| AFT-04 | Customer refunds, settlement and real payment decisions remain backend-owned. | Health Tribe |
| REC-01 | Abandoned claims recovered only with trusted operator and exclusive local fence; lower-level quarantine only when all writers stopped. | LocalRecoveryService, quarantine_abandoned |
| REC-02 | Uncertain financial mutations never replayed automatically. Candidate amount/quantity match is not definitive operation identity. | phase4_recovery |
| MON-01 | Trail retains actual permitted business values; secrets, health/customer free text and unapproved fields omitted; auth and denied admin traffic metadata only. | TrailTransport, TrailMiddleware |
| MON-02 | Unknown/untrusted partner attribution excluded from explorer. Payload access technical/super admin; audited and bounded. | MonitoringService + repository |
| MON-03 | Stored connection state and retained API metrics are not live health/SLA. Unwired data sources reported unavailable. | Dashboard |
| AUT-01 | Explicit scheduler enrolment; 30s–24h intervals, bounded ticks, restart checkpoints, exponential backoff. | LocalAutomation |
| AUT-02 | No worker started by installer; production deployment needs distributed leases and trusted lifecycle composition. | Backend owner |
