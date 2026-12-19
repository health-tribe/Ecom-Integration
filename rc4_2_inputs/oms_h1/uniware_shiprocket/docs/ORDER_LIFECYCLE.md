# Order & Fulfilment Lifecycle

## 1. End-to-End Multi-Brand Checkout to Settlement Flow
1. **Checkout & Payment**: Customer checks out -> Payment verified (or approved COD) -> Stock reserved in canonical DB -> Parent order created.
2. **Partner Sub-Order Allocation (`routing.allocate_multi_brand_cart`)**:
   - Cart lines split by `partner_id`.
   - Serviceable warehouse selected by `(priority, facility_id)`.
   - Single OMS authority pinned (`SHOPIFY`, `UNIWARE`, or `HEALTH_TRIBE`).
   - Single Logistics authority pinned (`SHIPROCKET` or Brand-managed `None`).
3. **OMS Order Release & Packing**:
   - For Uniware: `GET /orders` (`orderStatus=CREATED`) returns released sub-orders in IST. Warehouse packs items and posts `POST /orders/labels` (dimensions in mm, weight in g, GST/invoice metadata) -> committed to `commerce_integration_uniware_inbox`.
4. **Shiprocket Shipment Preparation (`FulfilmentCoordinator.prepare_label`)**:
   - Canonical worker validates `ShipmentPlan`, checks `serviceability()`, executes `create_forward` (`/orders/create/adhoc`), binds `(order_id, shipment_id)`, executes `assign_awb`, verifies via `get_shipment`, calls `generate_label`, fetches private PDF via strict SSRF-safe downloader, and stores private label bytes (`publish_label`).
   - Uniware retrieves courier via `GET /courierDetails` and label PDF via `GET /orders/labels`.
5. **Pickup & Manifest (`FulfilmentCoordinator.schedule_pickup`)**:
   - Blocked until warehouse explicitly sets `pickup_approved=True`.
   - Executes `pickup` (`/courier/generate/pickup`) and `generate_manifest` (`/manifests/generate`).
6. **Tracking, NDR, RTO & Multi-Package Aggregation (`reconciliation.py`)**:
   - Shiprocket webhooks land in durable inbox (`shipping_webhook.py` -> `reconcile_shiprocket_tracking`).
   - Out-of-order timestamps and forward rank regressions are ignored (`STALE_IGNORED`).
   - `aggregate_suborder_status` ensures delivering 1 of 2 packages transitions sub-order to `PARTIALLY_FULFILLED`, **never** `DELIVERED`, until every active package reaches `DELIVERED`.
   - `NDR`, `RTO_*`, `LOST`, `DAMAGED`, and `UNKNOWN` statuses raise `provider_exceptions` flags for Support / Operations / Finance review.
7. **Returns, Reverse Pickup & Cancellation (`FulfilmentCoordinator.prepare_reverse` / `cancel_package_shipment`)**:
   - Reverse pickup requires `approved_return=True` and a distinct `package_id` (`direction="REVERSE"`).
   - Cancellations (`POST /orders/cancel`, `cancel_package_shipment`) record `CANCELLATION_SUBMITTED` and wait for reconciliation.

## 2. Separate State Machines (No Cross-Domain Shortcuts)
- **Order Lifecycle (`OrderLifecycleStatus`)**: `PENDING_PAYMENT -> CREATED -> CONFIRMED -> PARTIALLY_FULFILLED | FULFILLED -> DELIVERED | PARTIALLY_CANCELLED | CANCELLED | RETURN_REQUESTED -> CLOSED`.
- **Package Fulfilment (`PackageFulfilmentStatus`)**: `CREATED -> PACKED -> LABEL_READY -> PICKUP_REQUESTED -> MANIFESTED -> PICKED_UP -> IN_TRANSIT -> OUT_FOR_DELIVERY -> DELIVERED` (plus `NDR`, `RTO_INITIATED`, `RTO_IN_TRANSIT`, `RTO_DELIVERED`, `CANCELLATION_SUBMITTED`, `CANCELLED`, `LOST`, `DAMAGED`, `EXCEPTION`).
- **Return Lifecycle (`ReturnLifecycleStatus`)**: `REQUESTED -> APPROVED -> REVERSE_PICKUP_SCHEDULED -> REVERSE_IN_TRANSIT -> RECEIVED -> QC_PASSED | QC_FAILED -> REFUND_ELIGIBLE -> CLOSED`.
- **Refund Approval (`RefundApprovalStatus`)**: `NOT_APPLICABLE -> PENDING_FINANCE_REVIEW -> APPROVED | REJECTED -> EXECUTED`.
- **Hard Invariant**: `reconcile_shiprocket_tracking` and Uniware `CANCEL` receipts ALWAYS keep `refund_triggered = False`. Refunds and wallet adjustments remain solely controlled by Finance / Payments workflows.
