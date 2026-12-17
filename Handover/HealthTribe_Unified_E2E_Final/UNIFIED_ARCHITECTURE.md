# Health Tribe — Unified End-to-End Architecture

## 1. Single Application Shell & State Lifecycle

- **Flutter Application Root**: `Health-Tribe-App-integration/` (bundle ID `com.healthtribe.app`, Apple team `U3DL6N6NNL`, min iOS 16.0).
- **Authentication & Session Isolation**:
  - Single OTP / JWT auth flow via `AuthController` (`lib/features/auth/domain/auth_controller.dart`) & `TokenVault`.
  - Account switch / logout invalidates all Riverpod commerce & support state (`commerceControllerProvider` `_sessionEpoch++`, `careIntelligenceCoordinatorProvider`, `EngagementCoordinator.instance`).
- **Single Commerce Path (`ApiCommerceRepository`)**:
  - `commerceRepositoryProvider` in live backend mode ALWAYS instantiates `ApiCommerceRepository(dioCommerceRequest())`.
  - `DemoCommerceRepository` is strictly excluded from live UAT/production and throws `QA_FIXTURES_FORBIDDEN` if `offlineFixtures` is requested in `FLAVOR=prod`.
  - Server-authoritative cart calculation, GST (18%), Gold Coin redemption, coupon validation, inventory reservation, checkout idempotency, simulated Razorpay payment settlement, order history, shipment timeline, and returns persistence.
- **Reward & Wallet Currency Invariant**:
  - **1 Gold = 1,000 Silver = INR 1** (`silver_per_gold = 1000`, `paise_per_gold = 100`).
  - Idempotent reward crediting keyed by `order_id` (`rewarded_order_ids`).
- **Shared On-Device ML & Care Intelligence**:
  - Single app-root `sharedMlServiceProvider` (`MlKitLanguageIdAdapter`, `MlKitTextRecognitionAdapter`, `MlKitBarcodeScannerAdapter`) consumed by Nutrition/Meal logging, Voice/Search, Health Docs, and `careIntelligenceCoordinatorProvider`.
  - Master feature gate `careIntelligenceFeatureFlagsProvider` defaults to `CareIntelligenceFeatureFlags.productionDisabled` (`masterEnabled: false`) in production and activates only when `!Env.isProd && ENABLE_CARE_INTELLIGENCE=true`.
- **Engagement Coordination & Suppression**:
  - `EngagementCoordinator.instance` defaults `_masterEnabled = false` in production and honors live `GET /api/v1/support/customer/suppression-summary`.
  - Any open complaint or P0 `FOOD_SAFETY` escalation sets `suppression_status = UNRESOLVED_COMPLAINT`, blocking promotional commerce nudges until resolved/closed.

## 2. Backend & Operational Topology (Local QA Unified Entry Point)

- **Unified Local API Entry Point**: `Health-Tribe-App-device-qa/qa_server/run_qa_backend.py` wrapping `qa_tools/local_support_ref_server.py`.
  - LAN base URL for physical iPhone: `http://192.168.1.16:8765`
  - Loopback base URL for desktop/Web Admin/runners: `http://127.0.0.1:8765`
- **Mounted Subsystems**:
  - Discover & Health QA API (`/api/config/features`, `/api/discovery/filters`, `/api/stories/*`, `/api/v1/series`, `/api/challenges-v2/*`, `/api/health/*`)
  - Live Commerce & Offers API (`/api/offers/active`, `/api/commerce/products`, `/api/commerce/cart`, `/api/commerce/cart/payment-method`, `/api/commerce/addresses`, `/api/commerce/checkout`, `/api/commerce/checkouts/{id}/*`, `/api/commerce/orders`, `/api/commerce/orders/{id}/returns`)
  - QA Fulfilment & HMAC-Verified Webhook Simulator (`/api/commerce/admin/orders/{id}/simulate-fulfilment`, `/api/commerce/webhooks/shopify`)
  - Customer Support FastAPI Router (`/api/v1/support/*`) persisted to SQLite (`qa_device_uat.db`) with live synchronization from commerce orders, SKUs, brand/partner attributions (`app.state.qa_support_refs`), shipments, payments, and wallets.
  - Web Admin Preview (`web_admin_customer_support/`) on `http://127.0.0.1:4173` connected live to `http://127.0.0.1:8765`.
- **PostgreSQL 17 Canonical Schema**:
  - Verified independently on local PostgreSQL 17 (`0001_create_support_schema_up.sql` creating 52 `support.*` tables + 29 immutability triggers + indexes).
