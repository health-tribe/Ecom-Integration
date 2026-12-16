# Health Tribe — Financial Controls & Refund Architecture (`BACKEND_FINANCIAL_CONTROLS.md`)

## 1. Payment Authority
- **Provider**: Razorpay (`backend/integrations/payment.py`, `RAZORPAY_API_BASE = "https://api.razorpay.com/v1"`).
- **Monetary Representation**: Integer **paise** (`int(payable_paise)`, INR). Zero floating-point arithmetic in `commerce_orders` or `wallet_service`.
- **Signature Verification**:
  - Client payment verification: HMAC-SHA256 of `f"{order_id}|{payment_id}"` with `RAZORPAY_KEY_SECRET` (`payment.py:46-63`).
  - Webhook verification: HMAC-SHA256 of `raw_body` with `RAZORPAY_WEBHOOK_SECRET` (`payment.py:66-80`, max 1 MB payload).
- **HTTP Timeouts**: `httpx.Client(timeout=20.0)` (`payment.py:406, 437, 483`).
- **Debited Without Order**: `recover_checkout_payment(checkout_id, user_id)` (`commerce_orders.py:76`) + `process_razorpay_webhook` (`commerce_orders.py:2018`).

## 2. Refund Execution & Concurrency Safeguards
- **Two-Phase Refund Pattern** (`repositories/commerce_orders.py:1015-1240, 2680-2795`):
  - **Phase 1 (Inside DB Transaction with `FOR UPDATE`)**:
    - Locks `commerce_orders`, `commerce_shipments` (ordered by `seller_id ASC`), and `commerce_order_returns`.
    - Inserts `public.commerce_order_refunds` with `status = 'PENDING'` (or `'PROCESSED'`/`'NOT_APPLICABLE'` for zero-payable orders).
    - `UniqueViolation` on `commerce_order_refunds` prevents duplicate cancellation refunds (`COMMERCE_REFUND_CONFLICT`).
    - For returns (`refund_source = 'RETURN'`), checks `already_order_received_qty` and caps coin refunds to `remaining_order_coins`; uses deterministic `idempotency_key = f"commerce:return:refund:{return_id}"`.
    - Releases DB locks before external HTTP call.
  - **Phase 2 (Outside DB Locks)**:
    - `_execute_razorpay_refund_and_persist(...)` calls `create_razorpay_refund_paise(resolved_payment_id, refund_paise, notes)`.
    - Opens a short DB transaction, locks `commerce_orders` and `commerce_order_refunds` (`FOR UPDATE`), and updates `status` to `'PROCESSED'` (with `provider_refund_id`) or `'FAILED'` (with `error_message`).
- **Retry**: `retry_order_refund_admin` (`commerce_orders.py:1314`) claims a retry lease before releasing DB locks and calling Razorpay.

## 3. Gaps for Customer Support
- **No Standalone Ad-Hoc Partial Refund**: Partial refunds only exist via item-level returns (`commerce_order_returns`). There is no general-purpose "goodwill/partial refund of X paise on an order" API.
- **No Maker-Checker Approval**: `retry_order_refund_admin` and `update_order_return_admin` execute immediately under `require_admin_role` without a two-person approval workflow.
- **No Partner Settlement Adjustment**: No `commerce_settlements` or partner payout ledger exists in the backend.
- **No Shopify Refund Mirroring**: Shopify is not integrated; Razorpay is the sole financial authority.
