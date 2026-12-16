# Customer Support Module — Canonical PostgreSQL & Transaction Design (Phase 5C Blueprint)

**Important Gate:** Do **not** run PostgreSQL migrations, connect to the canonical `healthtribe` database, or implement a competing database access framework before Phase `5C`. Standalone development remains isolated on SQLite reference tests.

---

## 1. Canonical Database Conventions Observed (`source/backend/`)
- **Driver & Engine:** Direct `psycopg2 2.9.13` parameterized SQL against **PostgreSQL 17.11** (`252` base tables: `229` `public`, `23` `auth`, `0` views; no SQLAlchemy/Alembic).
- **Connection Pattern:** Every canonical repository opens and closes its own `_get_connection()`, committing on `with conn:` exit (`BACKEND_TRANSACTION_AND_CONCURRENCY.md`). Services offload sync DB work via `starlette.concurrency.run_in_threadpool(...)`.
- **Canonical Primary Key & Money Types:**
  - Customer ID (`public.profiles.id`), Order ID (`commerce_orders.id`), Order Item ID (`commerce_order_items.id`), Shipment ID (`commerce_shipments.id`), Seller ID (`commerce_sellers.id`), Wallet Transaction ID (`coin_transactions.id`): **PostgreSQL `uuid`**.
  - Money (`payable_paise`, `unit_price_paise`, `line_subtotal_paise`, `refund_paise`, `refund_amount_paise`): **`bigint` (`int8`) integer paise** (no float).
  - Wallet balances (`balance`, `silver_balance`, `gold_balance`): **`bigint` (`int8`) integer Silver/Gold units**.
  - Timestamps: **`timestamptz` (UTC)**.

---

## 2. Schema Placement & Foreign Key Strategy
- **Dedicated Schema `support`:** Place all Support-owned tables inside `support.*` in the same `healthtribe` PostgreSQL database to avoid colliding with the `229` tables in `public.*`.
- **Cross-Schema Referencing Rule:**
  - Store canonical references using exact native `uuid` columns (`customer_id uuid NOT NULL`, nullable `partner_id uuid` / `order_id uuid` / `payment_ref text`).
  - Use explicit foreign keys within `support.*` (`tickets`, `partner_cases`, `resolution_actions`, `sla_instances`, etc.).
  - Reference `public.*` entities (`public.profiles(id)`, `public.commerce_sellers(id)`, `public.commerce_orders(id)`) either with indexed `uuid` columns + application-layer canonical verification or verified `ON DELETE RESTRICT` FKs in Phase `5C` after confirming `account_erasure_service.py` `RETAIN_IF_HOLD` semantics (`GAP-08`).

---

## 3. Shared Transaction & Cross-Service Atomicity Rules
1. **Never Assume Two Independent `_get_connection()` Calls Share a Transaction:** Because canonical repositories close and commit their own `psycopg2` connection by default, passing an explicit `cur` parameter (already practiced by `wallet_service.py::credit_wallet(..., cur=...)` and `commerce_inventory.py`) is mandatory whenever two local DB mutations must commit atomically.
2. **External Calls Strictly Outside DB Locks:** Following `repositories/commerce_orders.py::_execute_razorpay_refund_and_persist`, execute Phase 1 (`SELECT ... FOR UPDATE` + reserve `DISPATCHING`/`PENDING` row + commit), release DB locks during external HTTP calls (Razorpay / S3 / Push), then run Phase 2 short transaction to record `PROCESSED`/`SENT`/`FAILED`/`UNCERTAIN`.
3. **Deterministic Lock Ordering:** Acquire `FOR UPDATE` locks in canonical ascending UUID order (`ticket_id`, `seller_id`, `listing_id`) to eliminate deadlocks.
4. **Worker Leasing & Queue Concurrency:** Replace SQLite `BEGIN IMMEDIATE` lease claims with PostgreSQL `FOR UPDATE SKIP LOCKED` on `support.jobs`, `support.event_outbox_consumers`, and `support.notification_deliveries`, guarded by `fencing_token = fencing_token + 1` and `row_version` CAS.
5. **Financial Reservations & Legal Hold:** Preserve `uq_active_financial_action_scope`, `uq_active_payment_refund_scope` partial unique indexes, cumulative balance checks in integer paise, append-only triggers on audit/approval/history tables, and `legal_hold = TRUE` blocks integrated with `account_erasure_service.py` (`GAP-08`).
