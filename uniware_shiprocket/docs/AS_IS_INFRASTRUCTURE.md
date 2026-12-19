# As-Is Health Tribe Infrastructure Architecture (Phase 5B Audit)

> **Audit Basis:** Direct inspection of `canonical_repositories/backend`, `canonical_repositories/admin`, `canonical_repositories/app`, `shopify/`, and `customer_support/` on 2026-12-19. Nothing is assumed deployed merely because offline tests pass.

## 1. Environment & Deployment Status Matrix

| Component | Source Repository / Path | Deployment & Runtime Mechanism | Actual Deployment / Mounting Status |
|---|---|---|---|
| **FastAPI Core API** | `canonical_repositories/backend/main.py` | AWS ECS Fargate (`ap-south-1`, account `497119757289`), `healthtribe-api` container on port `8080`, `WEB_CONCURRENCY=4` | Deployed via `.github/workflows/aws.yml` (`aws-staging-migration-uat` -> `healthtribe-staging`) & `deploy-production.yml` (`workflow_dispatch` -> `healthtribe-production`) |
| **PostgreSQL Canonical DB** | `canonical_repositories/backend/migrations/sql/` (`psycopg2-binary`, `core/database.py`) | AWS RDS / PostgreSQL (`DATABASE_URL` / `DIRECT_URL`) | Canonical `commerce_*` (`20261203_*`..`20261210_*`) and `commerce_integration_*` (`20261217_01..04`) DDL defined in repo; **Unified OMS/Logistics `20261219_02` NOT applied** |
| **Auth & RBAC** | `core/auth_deps.py`, `core/canonical_identity.py`, `core/stage3_rbac.py`, `commerce_integration_role_grants` | AWS Cognito + Local JWT; strict canonical UUID resolution; `CUSTOMER_CARE`, `OPERATIONS_ADMIN`, `FINANCE_ADMIN`, `TECHNICAL_ADMIN`, `SUPER_ADMIN` | Active in backend |
| **Payments & Wallet** | `integrations/payment.py`, `services/wallet_service.py`, `services/commerce_checkout.py`, `services/commerce_coin_redemption.py` | Razorpay (`RAZORPAY_KEY_ID/SECRET/WEBHOOK_SECRET` from AWS Secrets Manager) + `user_coin_wallets` (`1 Gold = 1,000 Silver = INR 1`) | Active in backend |
| **Object Storage (S3)** | `integrations/storage.py`, `PRIVATE_S3_BUCKET`, `MEDIA_S3_BUCKET` | AWS S3 (`healthtribe-private-production-497119757289` in prod) + `LOCAL_STORAGE_ENABLED=true` local fallback | Active in backend; **private shipping label S3 loader NOT yet wired** |
| **Cache & Queues** | `core/redis.py`, `valkey-glide==2.5.3` | `REDIS_URL` from AWS Secrets Manager (staging); `NullRedis` no-op fallback when unset | No dedicated SQS/Celery worker service in `ecs-task-definition*.json`; background processing uses DB-leased inbox/outbox tables |
| **Shopify Integration** | `Ecom-Integration/shopify/` + `backend/routers/commerce_shopify.py` + `repositories/commerce_integration_m1..m4.py` | Feature-gated (`HT_SHOPIFY_INTEGRATION_ENABLED`, `HT_SHOPIFY_LIVE_PROVIDERS_ENABLED`, `HT_SHOPIFY_WRITE_ENABLED`, `HT_SHOPIFY_WEBHOOK_INGRESS_ENABLED`) | **Mounted in `main.py` (`mount_shopify_integration`), flags ABSENT/DEFAULT `0` in ECS task definitions** (disabled in staging/prod) |
| **Uniware & Shiprocket** | `Ecom-Integration/uniware_shiprocket/commerce_integrations/` | Standalone package + offline SQLite fixtures | **NOT mounted in `canonical_repositories/backend`; NOT deployed; NOT live-tested** |
| **Customer Support** | `Ecom-Integration/customer_support/` + `backend/routers/support.py` | Mounted via `mount_support_integration(app)` in `main.py` (`200` standalone tests) | Mounted in backend; Web Admin mounted at `/support-admin/*`; Flutter care screens in `lib/features/customer_support/` |
| **Web Admin** | `canonical_repositories/admin/` (`Vite + React 18 + TS + Tailwind + shadcn/ui`) | `src/pages/Admin.tsx` + `src/components/admin/seller/*` + `src/pages/SupportAdmin.tsx` | Active; **NO Uniware/Shiprocket/Logistics/Manual Report tabs yet** |
| **Flutter Mobile App** | `canonical_repositories/app/lib/features/` | `commerce/` (Shop, Catalogue, PDP, Cart, Checkout, Razorpay, Orders, Returns), `recommendations/`, `discover/`, `customer_support/` | Active; **multi-package / partial-delivery / RTO tracking UX requires canonical backend projection alignment** |

## 2. Canonical Commerce Capabilities & Gaps
- **Already Reusable:**
  - `commerce_sellers`, `commerce_skus`, `commerce_seller_listings`, `commerce_orders`, `commerce_order_items`, `commerce_shipments`, `commerce_order_returns`, `commerce_order_refunds`.
  - `commerce_inventory_balances` (`listing_id`-level), `commerce_inventory_reservations`, `commerce_inventory_ledger`.
  - `commerce_integration_role_grants`, `connections`, `credentials`, `mappings`, `order_routes`, `operations`, `operation_recovery`, `incidents`, `api_trail`, `audit_log`.
  - `services/recommendation_engine.py` (Phase 6B contextual recommendations across 8 placements, deterministic dietary/safety/allergen filtering).
- **Critical As-Is Gaps Blocking Multi-Brand OMS + Logistics:**
  1. `commerce_integration_connections` allows only 1 active row per `seller_id` and restricts `provider IN ('SHOPIFY', 'UNIWARE')`.
  2. `commerce_inventory_balances` is keyed by `listing_id` rather than `(seller_id, facility_id, sku_id)` warehouse pool and lacks safety stock, batch/expiry, quarantine, and external watermark authority.
  3. `commerce_shipments` enforces `UNIQUE (order_id, seller_id)` (1 shipment per seller per order), which cannot represent multi-package forward shipments or separate reverse-pickup shipments.
  4. `commerce_integration_webhook_events` trigger enforces `provider = 'SHOPIFY'`.
  5. No manual/CSV report batch import/export tables or maker-checker workflows exist yet.
