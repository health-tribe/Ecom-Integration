# Health Tribe — Canonical Backend Overview (`BACKEND_OVERVIEW.md`)

## 1. Repository & Runtime Identification
- **Repository Root**: `c:\aws_Local_testing`
- **Canonical Backend Directory**: `backend/`
- **Git Branch**: `master`
- **Git Commit**: `89a457f304a428a2a6d8244e262fb383c931aaac`
- **Checkout Environment**: Local development (`APP_ENV=local`, `RUN_STARTUP_MIGRATIONS=false`, `LOCAL_AUTH_ENABLED`, `LOCAL_STORAGE_ENABLED`, `DATABASE_URL` pointing to `localhost` / `healthtribe`)
- **Python**: `3.10.11` (venv at `backend/.venv`)
- **FastAPI**: `0.162.5`
- **Pydantic**: `2.14.3`
- **Database Driver**: `psycopg2` `2.9.13` (no SQLAlchemy ORM; direct parameterized SQL via `core/database.py` and `repositories/profiles.py::_get_connection()`)
- **PostgreSQL**: `PostgreSQL 17.11 on x86_64-windows` (`252` base tables: `229` in `public`, `23` in `auth`)
- **Migrations**: Manual SQL scripts (`backend/migrations/*.sql`) and Python runners (`backend/migrations/runners/*.py`); no Alembic
- **Cache / Valkey / Redis**: `redis` `8.1.0` (`healthtribe_cache/lifecycle.py`, `backend/redis_client.py`)
- **AWS SDK**: `boto3` `1.44.1` (S3 + Cognito)
- **JWT**: `PyJWT[crypto]` `2.15.1`
- **Test Framework**: `pytest` `9.2.0` (`anyio` `4.16.0`)

## 2. Application Entrypoint & Router Architecture
- **Entrypoint**: `backend/main.py` (`app = FastAPI(title="HealthTribe API", version="4.2.3", lifespan=valkey_lifespan)`)
- **Middleware**: `GZipMiddleware(minimum_size=1000)`, `CORSMiddleware(allow_origins=["*"], allow_credentials=True)`
- **Exception Handling**:
  - `global_exception_handler` (`main.py:155-177`): returns `500` `{"success": false, "error": {"code": "INTERNAL_SERVER_ERROR", "message": "..."}}`
  - `http_exception_handler` (`main.py:180-400`): maps HTTP status/detail dicts against `allowed_codes` into `{"success": false, "error": {"code": ..., "message": ...}}`
  - `discovery_validation_exception_handler` (`main.py:403-440`): custom 422 format for `/api/commerce/seller-registration` and `/api/admin/discovery`, `/api/discovery`
- **Mounted Endpoints**: `938` HTTP method+path combinations (`932` OpenAPI operations across `745` paths + `6` `include_in_schema=False` routes).
- **Versioning Conventions**: Mixed — `/v1/auth`, `/api/v1/workouts`, `/api/v1/activity`, `/api/v1/board`, `/api/v1/account`, `/api/challenges-v2`, `/api/users-v2`, and unversioned `/api/...` routes.

## 3. Authoritative Business Sources
| Domain | Authoritative Source | Status |
|---|---|---|
| Customer Identity & Auth | `core/auth_deps.py`, `core/canonical_identity.py`, `public.user_identity_links`, `public.auth_identities`, `public.profiles` | Implemented |
| Admin / Roles | `public.user_roles` (`user`, `expert`, `admin`, `moderator`), `routers/admin.py::require_admin_role` | Partial (no granular RBAC) |
| Commerce Catalogue & SKUs | `services/commerce_catalog.py`, `repositories/commerce_catalog.py`, `public.commerce_*` | Implemented |
| Orders, Returns, Refunds | `services/commerce_orders.py`, `repositories/commerce_orders.py`, `public.commerce_orders`, `public.commerce_order_items`, `public.commerce_order_returns`, `public.commerce_order_refunds` | Implemented |
| Payments | `integrations/payment.py` (Razorpay), `repositories/commerce_orders.py`, `public.commerce_payment_webhook_events` | Implemented |
| Inventory & Fulfilment | `services/commerce_inventory.py`, `repositories/commerce_inventory.py`, `public.commerce_inventory_items`, `public.commerce_shipments` | Partial (no 3PL/AWB/courier/EDD) |
| Partners / Sellers | `services/commerce_seller_*`, `services/commerce_company.py`, `public.commerce_sellers`, `public.commerce_seller_members` | Partial (no settlements/contracts) |
| Rewards & Wallet | `services/wallet_service.py`, `services/coin_conversion_service.py`, `public.user_coin_wallets`, `public.coin_transactions` | Implemented |
| Challenges & Activity | `services/universal_challenge_engine.py`, `services/activity_adapters.py`, `services/running_service.py` | Implemented |
| Diagnostics & Devices | None | **MISSING** |
| Notifications | `integrations/notification_delivery.py`, `integrations/onesignal.py`, `integrations/msg91.py`, `public.ap_notifications` | Partial (push + OTP SMS only) |
| Storage | `integrations/storage.py` (S3 + local signed URLs) | Implemented (no generic support staging) |
| Shopify / Uniware / 3PL | None | **MISSING** |
