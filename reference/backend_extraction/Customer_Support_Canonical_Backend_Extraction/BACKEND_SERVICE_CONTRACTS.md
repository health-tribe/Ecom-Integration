# Health Tribe — Canonical Service Contracts (`BACKEND_SERVICE_CONTRACTS.md`)

All canonical services are Python modules in `backend/services/` and `backend/core/` wrapping `psycopg2` repositories (`backend/repositories/`). FastAPI async routes offload synchronous DB work using `starlette.concurrency.run_in_threadpool`.

## 1. Identity & Account Lifecycle
- `core/auth_deps.py::get_current_user(authorization: Optional[str], x_user_id: Optional[str]) -> str`
  - Returns canonical UUID string; raises `401` on invalid/missing JWT, `403` on non-active account, `503` if canonical identity lookup fails.
- `core/auth_deps.py::get_authenticated_account_user(...) -> str`
  - Same without account-active check (used by `/api/v1/account/status` and `/cancel-deletion`).
- `core/canonical_identity.py::resolve_many_to_canonical_strict(user_ids: Iterable[str]) -> dict[str, str]`
- `services/account_lifecycle_service.py::get_account_status(user_id: str) -> dict`

## 2. Orders, Payments, Returns & Refunds (`services/commerce_orders.py`)
- `list_user_orders(user_id: str, *, limit: int = 20, offset: int = 0) -> dict[str, Any]` (`commerce_orders.py:183`)
- `get_user_order(user_id: str, order_id: str) -> dict[str, Any]` (`commerce_orders.py:188`)
- `cancel_order_customer(order_id: str, user_id: str, *, reason: Optional[str] = None) -> dict[str, Any]` (`commerce_orders.py:193`)
- `get_user_order_refund(user_id: str, order_id: str) -> dict[str, Any]` (`commerce_orders.py:203`)
- `retry_order_refund_admin(order_id: str, admin_id: str) -> dict[str, Any]` (`commerce_orders.py:208`)
- `update_order_status_admin(order_id: str, admin_id: str, *, target_status: str, reason: Optional[str] = None) -> dict[str, Any]` (`commerce_orders.py:213`)
- `create_order_return_customer(order_id: str, user_id: str, *, order_item_id: str, quantity: int, reason: str) -> dict[str, Any]`
- `update_order_return_admin(return_id: str, admin_id: str, *, status: str, restock_approved: Optional[bool] = None, admin_note: Optional[str] = None) -> dict[str, Any]`
- `handle_razorpay_webhook(*, raw_body: bytes, signature: Optional[str], header_event_id: Optional[str] = None) -> dict[str, Any]` (`commerce_orders.py:101`)

## 3. Wallet & Rewards (`services/wallet_service.py`)
- `get_active_currency_config(*, cur=None, at_time: datetime | None = None) -> dict[str, Any]` (`wallet_service.py:63`)
- `normalize_to_silver(*, gold: int = 0, silver: int = 0, require_positive: bool = True, silver_per_gold: int | None = None, cur=None) -> int` (`wallet_service.py:139`)
- Wallet ledger (`public.user_coin_wallets`, `public.coin_transactions`) is append-only; balances are stored as non-negative integer Silver units.

## 4. Notifications & Storage
- `integrations/notification_delivery.py::create_app_notification(*, user_id: str, notification_type: str, title: str, body: str, actor_id: Optional[str] = None, action_status: Optional[str] = None, action_table: Optional[str] = None, action_payload: Optional[dict] = None, push_data: Optional[dict] = None, send_push: bool = True) -> Optional[dict]` (`notification_delivery.py:10`)
- `integrations/storage.py`: `presigned_get_url(...)`, `put_object_bytes(...)`, `delete_object(...)`, `local_storage_enabled()`.

## 5. Challenges & Activity
- `services/universal_challenge_engine.py`, `services/activity_adapters.py`, `services/running_service.py`, `services/reward_engine.py`.
- `routers/activity.py`: `HEALTH_CONNECT` and `APPLE_HEALTHKIT` step ingestion.
