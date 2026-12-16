# Health Tribe — Database Transactions & Concurrency (`BACKEND_TRANSACTION_AND_CONCURRENCY.md`)

## 1. Connection & Session Architecture
- **No SQLAlchemy**: Direct `psycopg2` connections via `core/database.py::get_connection()` and `repositories/profiles.py::_get_connection()`.
- **No Shared Request-Scoped Session / Unit of Work**: Each repository function opens its own `conn = _get_connection()`, runs `with conn:` (commit on exit, rollback on exception), and closes `conn.close()` in `finally`.
- **Async Bridging**: FastAPI `async def` routes call synchronous repository/service functions via `starlette.concurrency.run_in_threadpool(...)`.

## 2. Locking & Concurrency Patterns Observed
- **Row-Level Locks**: Extensive use of `SELECT ... FOR UPDATE` in `commerce_orders.py`, `commerce_inventory.py`, `wallet_service.py`, `canonical_identity.py`.
- **Deadlock Prevention**: Consistent lock ordering (`ORDER BY seller_id ASC`, `ORDER BY listing_id ASC, id ASC` in `commerce_orders.py:371, 1033, 1076`).
- **Advisory Locks**: `pg_advisory_xact_lock(hashtextextended(%s, 0))` in `core/canonical_identity.py:83` for serializing first-login identity provisioning.
- **Savepoints**: `SAVEPOINT sp_order_num_{attempt}` in `commerce_orders.py:414` for order-number collision retries.
- **Idempotency**: `ON CONFLICT (...) DO NOTHING` / `DO UPDATE` on `commerce_payment_webhook_events`, `coin_transactions.idempotency_key`, and `user_identity_links`.
- **External Call Isolation**: Razorpay HTTP calls are strictly executed *outside* DB transactions (`_execute_razorpay_refund_and_persist`), with `PENDING` -> `PROCESSED`/`FAILED` state persisted in short transactions.

## 3. Compatibility with Future PostgreSQL `support` Schema
- Because repositories open and commit their own `psycopg2` connections independently, **cross-module atomic transactions require passing an explicit `cur` (cursor) parameter** (as `wallet_service.py` and `commerce_inventory.py` already support via `cur=None`).
- **Risk**: Calling a service method that opens its own `_get_connection()` inside another transaction will commit independently and cannot be rolled back if the outer support operation fails.
- **Recommendation**: For atomic support + commerce/wallet operations, either pass `cur` into canonical repository functions or use an outbox/saga pattern.
