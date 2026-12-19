# Event, Webhook & State Transition Matrices

## 1. Event & Webhook Registry (`EVT-ID` / `WH-ID`)

| ID | Source | Name / Topic | Durable Storage | Idempotency Key | Side-Effect Boundary |
|---|---|---|---|---|---|
| `WH-01` | Shiprocket Webhook | `POST /logistics/events/{endpoint_id}` | `commerce_integration_logistics_webhooks` or `unmapped_webhooks` | `(logistics_connection_id, awb, event_hash)` | Enqueues observation only; unmapped AWBs quarantined (`UNMAPPED_AWB`); **never triggers refund** |
| `WH-02` | Uniware Callback | `POST /updateInventory` | `commerce_integration_uniware_inbox` | `(connection_id, payload_hash, received_at)` | Queues `INVENTORY_ABSOLUTE_OBSERVATION`; watermark prevents stale overwrites (`RV-01`) |
| `WH-03` | Uniware Callback | `POST /orders/cancel` | `commerce_integration_uniware_inbox` | `(connection_id, payload_hash)` | Records `CANCEL` receipt; **never triggers refund or wallet credit** |
| `WH-04` | Uniware Callback | `POST /orders/dispatch` | `commerce_integration_uniware_inbox` | `(connection_id, payload_hash)` | Records `DISPATCH` receipt + `selfShipping` metadata |
| `WH-05` | Uniware Callback | `POST /orders/labels` | `commerce_integration_uniware_inbox` | `(connection_id, payload_hash)` | Records `PACKAGE` dimensions/weight/invoice metadata |
| `EVT-01` | Internal Checkout | `CHECKOUT_STOCK_RESERVED` | `commerce_integration_inventory_reservations` | `(seller_id, facility_id, sku_id, checkout_id)` | Reserves ATP stock with TTL |
| `EVT-02` | Internal Payment | `PAYMENT_VERIFIED_SUBORDER_RELEASED` | `commerce_integration_order_routes` + `policy_snapshots` | `(seller_id, order_id)` | Commits reservation, freezes commercial policy snapshot |
| `EVT-03` | Fulfilment Worker | `SHIPMENT_LABEL_PUBLISHED` | `commerce_integration_packages` | `(seller_id, package_id)` | Sets `label_ready=true` ONLY after `PrivateDocumentLoader` PDF + SHA-256 stored (`RV-06`) |
| `EVT-04` | Fulfilment Worker | `PICKUP_AND_MANIFEST_REQUESTED` | `commerce_integration_packages` | `Scope.key("PICKUP"\|"MANIFEST")` | Requires explicit `pickup_approved=true` and `label_ready=true` |
| `EVT-05` | Reconciliation | `PACKAGE_EXCEPTION_RAISED` | `provider_exceptions` / `commerce_integration_incidents` | `(partner_id, entity_id, exception_code)` | Routes `NDR`, `RTO_*`, `LOST`, `DAMAGED`, `UNKNOWN`, `CONFLICT_REVIEW` to Support/Finance |

## 2. Forward Package State Transition Matrix (`RV-02`)

| Current State | Allowed Next States | Disallowed Regressions (Ignored / Manual Review) |
|---|---|---|
| `CREATED` | `PACKED`, `LABEL_READY`, `PICKUP_REQUESTED`, `MANIFESTED`, `PICKED_UP`, `IN_TRANSIT`, `OUT_FOR_DELIVERY`, `DELIVERED`, `CANCELLATION_SUBMITTED`, `CANCELLED`, `EXCEPTION` | Any unknown code -> `MANUAL_REVIEW` |
| `PACKED` | `LABEL_READY`, `PICKUP_REQUESTED`, `MANIFESTED`, `PICKED_UP`, `IN_TRANSIT`, `OUT_FOR_DELIVERY`, `DELIVERED`, `CANCELLATION_SUBMITTED`, `CANCELLED`, `EXCEPTION` | `CREATED` -> `STALE_IGNORED` |
| `LABEL_READY` | `PICKUP_REQUESTED`, `MANIFESTED`, `PICKED_UP`, `IN_TRANSIT`, `OUT_FOR_DELIVERY`, `DELIVERED`, `CANCELLATION_SUBMITTED`, `CANCELLED`, `EXCEPTION` | `CREATED`, `PACKED` -> `STALE_IGNORED` |
| `PICKED_UP` | `IN_TRANSIT`, `OUT_FOR_DELIVERY`, `DELIVERED`, `NDR`, `RTO_INITIATED`, `LOST`, `DAMAGED`, `EXCEPTION` | Earlier prep states -> `STALE_IGNORED` |
| `IN_TRANSIT` | `OUT_FOR_DELIVERY`, `DELIVERED`, `NDR`, `RTO_INITIATED`, `RTO_IN_TRANSIT`, `RTO_DELIVERED`, `LOST`, `DAMAGED`, `EXCEPTION` | `PICKED_UP` or earlier -> `STALE_IGNORED` |
| `OUT_FOR_DELIVERY` | `DELIVERED`, `NDR`, `RTO_INITIATED`, `RTO_IN_TRANSIT`, `RTO_DELIVERED`, `LOST`, `DAMAGED`, `EXCEPTION` | `IN_TRANSIT` or earlier -> `STALE_IGNORED` |
| `NDR` | `OUT_FOR_DELIVERY`, `DELIVERED`, `RTO_INITIATED`, `RTO_IN_TRANSIT`, `RTO_DELIVERED`, `LOST`, `DAMAGED`, `EXCEPTION` | `PICKED_UP`, `LABEL_READY` -> `MANUAL_REVIEW` |
| `RTO_INITIATED` | `RTO_IN_TRANSIT`, `RTO_DELIVERED`, `LOST`, `DAMAGED`, `EXCEPTION` | **All forward states (`IN_TRANSIT`, `OUT_FOR_DELIVERY`, `DELIVERED`) -> `STALE_IGNORED`** |
| `RTO_IN_TRANSIT` | `RTO_DELIVERED`, `LOST`, `DAMAGED`, `EXCEPTION` | **All forward states (`IN_TRANSIT`, etc.) & `RTO_INITIATED` -> `STALE_IGNORED` / `MANUAL_REVIEW`** |
| `DELIVERED` / `CANCELLED` / `RTO_DELIVERED` / `LOST` / `DAMAGED` | *(Terminal — none)* | Any post-terminal event -> `MANUAL_REVIEW` |

## 3. Reverse Package State Transition Matrix (`direction="REVERSE"`)
- `CREATED` -> `LABEL_READY`, `PICKUP_REQUESTED`, `PICKED_UP`, `IN_TRANSIT`, `DELIVERED`, `CANCELLED`, `EXCEPTION`
- `PICKED_UP` -> `IN_TRANSIT`, `DELIVERED`, `LOST`, `DAMAGED`, `EXCEPTION`
- `IN_TRANSIT` -> `DELIVERED`, `LOST`, `DAMAGED`, `EXCEPTION`
- Reverse packages update `ReturnLifecycleStatus` only; **never** alter `OrderLifecycleStatus` (`RV-07`).

## 4. Multi-Package Forward Sub-Order Aggregation (`RV-07`)
- All `FORWARD` packages `DELIVERED` -> `DELIVERED`
- All `FORWARD` packages `CANCELLED` -> `CANCELLED`
- Any `FORWARD` package `LOST` or `DAMAGED` -> `LOST_OR_DAMAGED`
- Any `FORWARD` package in `RTO_*` (and no loss/damage) -> `DELIVERY_FAILED_OR_RTO`
- Mix of `CANCELLED` + active un-delivered -> `PARTIALLY_CANCELLED`
- Mix of `DELIVERED` + active/cancelled -> `PARTIALLY_FULFILLED`
- All `FORWARD` packages in transit/picked up/NDR -> `FULFILLED`
