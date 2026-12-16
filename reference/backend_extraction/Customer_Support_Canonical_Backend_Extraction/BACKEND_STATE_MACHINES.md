# Health Tribe — Canonical State Machines (`BACKEND_STATE_MACHINES.md`)

## 1. Commerce Order Status (`public.commerce_orders.status`)
- **Enum / Literal** (`schemas/commerce_orders.py:111`): `PAID`, `PACKED`, `SHIPPED`, `DELIVERED`, `CANCELLED`
- **Creation**: Created directly in `PAID` upon checkout payment verification (`repositories/commerce_orders.py:448`).
- **Transitions**:
  - `PAID` -> `PACKED` | `CANCELLED`
  - `PACKED` -> `SHIPPED` | `CANCELLED` (only if no shipment is `SHIPPED`/`DELIVERED`)
  - `SHIPPED` -> `DELIVERED`
  - **Terminal**: `DELIVERED` (except returns on items), `CANCELLED`
- **Audit Table**: `public.commerce_order_status_history(order_id, from_status, to_status, actor_user_id, reason, created_at)`

## 2. Commerce Shipment Status (`public.commerce_shipments.status`)
- **Per-Seller Split**: One row per `(order_id, seller_id)` (`repositories/commerce_orders.py:346-356`).
- **Seller-Allowed Transitions** (`schemas/commerce_orders.py:112`): `PACKED`, `SHIPPED` (via `update_order_status_seller`).
- **Other States**: `PAID` (initial), `DELIVERED`, `CANCELLED`.
- **Gap**: No `IN_TRANSIT`, `OUT_FOR_DELIVERY`, `DELIVERY_FAILED`, `RTO`, `AWB`, or `courier` fields.

## 3. Commerce Return Status (`public.commerce_order_returns.status`)
- **Enum / Literal** (`schemas/commerce_orders.py:113`): `REQUESTED`, `APPROVED`, `REJECTED`, `RECEIVED`, `REFUNDED`
- **Terminal**: `REJECTED`, `REFUNDED`

## 4. Commerce Refund Status (`public.commerce_order_refunds.status`)
- **States** (`repositories/commerce_orders.py`): `PENDING`, `PROCESSED`, `FAILED`, `NOT_APPLICABLE`
- **Terminal**: `PROCESSED`, `NOT_APPLICABLE` (`FAILED` can be retried by admin via `retry_order_refund_admin`).

## 5. Account Lifecycle Status (`public.account_lifecycle.status`)
- **States** (`services/account_lifecycle_service.py`): `active`, `deactivated`, `deletion_pending`, `deleted`
- **Access Gate** (`core/auth_deps.py:106-125`): Any state != `active` raises `403` (`ACCOUNT_DELETION_PENDING` or `ACCOUNT_ACCESS_RESTRICTED`).

## 6. Seller Application & Product Approval
- **Seller Status** (`schemas/commerce.py:32`): `ACTIVE`, `SUSPENDED`, `ARCHIVED`
- **Product Status** (`schemas/commerce.py:29`): `DRAFT`, `ACTIVE`, `INACTIVE`, `ARCHIVED`
- **Listing Status** (`schemas/commerce.py:35`): `DRAFT`, `ACTIVE`, `PAUSED`, `OUT_OF_STOCK`, `ARCHIVED`
