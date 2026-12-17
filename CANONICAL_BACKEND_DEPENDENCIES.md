# CANONICAL BACKEND DEPENDENCIES (WINDOWS BACKEND TEAM)

**Date:** 2026-12-17  
**Canonical Middleware Reference Audited (Read-Only):** `https://github.com/health-tribe/htt-flutter.git` (`local-testing`, HEAD `07817b3f14ae55ba731e7a1c8f42a157667495cd`)  
**Boundary Rule:** Canonical backend services, PostgreSQL schema migrations, Shopify connectors, payment execution, and Cognito authentication belong exclusively to the Windows backend agent.

---

## 1. Confirmed State of `htt-flutter/local-testing` (Read-Only Audit)

- **`/api/v1/support/*` Routes Mounted:** `0` (`customer_support` router is not yet mounted in `htt-flutter/main.py`).
- **Ready Package & Kit Supplied from Mac (`canonical_integration_kit/`):**
  - PostgreSQL 17 DDL (`0001_create_support_schema_up.sql` & `0001_drop_support_schema_down.sql`: `52` tables, `76` indexes, `29` immutability/draft triggers).
  - Fail-closed router & adapter bindings (`adapters/canonical_support_router_mount_and_adapters.py`: `CanonicalBackendBindings`, `create_support_router(..., require_sla=True, allow_isolated_reference_mode=False)`).
- **Wallet Currency Default Unpatched in `local-testing`:** `htt-flutter/services/wallet_service.py:19` still defines `DEFAULT_SILVER_PER_GOLD = 100`. Windows agent must apply `canonical_integration_kit/patches/wallet_service_default_1000_silver_per_gold.patch` (`1 Gold = 1,000 Silver = INR 1` for new operations, preserving historical versions).
- **Unmounted Shopify Router (`htt-flutter/routers/commerce_shopify.py`):** Exists at `07817b3f` (`POST /webhooks/shopify` + Admin router), not yet mounted in `main.py`.

---

## 2. Backend Contracts Required by Integrated Flutter & Web Admin Hosts

1. **Mount Customer Support & Partner APIs (`/api/v1/support/*`):** Mount all 189 routes with live Cognito Bearer verification (rejecting `X-User-ID`), S3 KMS `support-evidence` presigned URLs, OneSignal/MSG91 notifications, and `support.*` PostgreSQL repositories.
2. **Authoritative Entity Ownership (`verify_entity_ownership`):** Support and fail closed (`403`/`404`) on `ORDER` (including order line ownership), `PAYMENT` (including failed/pending checkout attempts with no order yet), `WALLET`, `CHALLENGE` enrollments, and `RETURN`. Client-supplied `metadata['context_attribution']` (`order_id`, `order_line_id`, `product_id`, `sku_id`, `payment_id`, `checkout_session_id`, `challenge_id`, `run_session_id`, `brand_id`, `brand_name`, `partner_id`, `return_id`) must never grant authorization by itself.
3. **Order & Product Partner Attribution (`commerce_orders.py`, `commerce_admin_catalog.py`):** Emit `partner_id`, `partner_ids[]`, and `is_multi_partner` alongside existing `seller_id`. (Flutter `commerce_models.dart` also reads `seller_id` fallback safely without fabrication.)
4. **Admin `/api/auth/session` Support Claims & Refresh (`routers/auth.py`):** Return `roles` supporting `operations_admin`, `finance_admin`, `support_supervisor`, `customer_care`, `compliance_officer`, `technical_admin`, `super_admin`, `partner_admin`, `partner_agent`, plus `partner_ids[]` for partner accounts, paired with `/api/auth/refresh`.
5. **Discovery & Product Feature Flags (`GET /api/config/features`):** Implement or align feature flags response consumed by Flutter `FeatureFlagsNotifier`.
6. **Account Erasure Hold & Engagement Suppression:** Consult `GET /api/v1/support/admin/customers/{id}/erasure-hold` inside `routers/account.py` deletion flow (`RETAIN_IF_HOLD`), and expose `GET /api/v1/support/customer/suppression-summary`.
