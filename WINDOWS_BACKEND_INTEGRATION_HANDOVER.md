# WINDOWS BACKEND INTEGRATION HANDOVER (CANONICAL CUTOVER PACKAGE)

**Date:** 2026-12-17  
**Canonical Repository Audited (Read-Only):** `https://github.com/health-tribe/htt-flutter.git` (`local-testing` HEAD `07817b3f14ae55ba731e7a1c8f42a157667495cd`; note `main` is at `ce4946737fd9ed8b4e8a5d8c06a9ebe1ccbca69f` — reconcile against active Windows working branch before applying).  
**Boundary:** No canonical source edits, AWS changes, Shopify mutations, or DB migrations were executed from Mac.

---

## 1. Authoritative Artifact Kit Supplied from Mac

- **Support Backend Engine:** `customer_support/` (latest Mac closure updates include `tickets/service.py` authoritative `is_safety_critical` P0 elevation + `sqlite_admin_ops.py` P0 dashboard parity; `200+` unit/acceptance tests verified).
- **Canonical Integration Kit (`canonical_integration_kit/`):**
  - PostgreSQL 17 DDL: `migrations/0001_create_support_schema_up.sql` & `0001_drop_support_schema_down.sql` (`52` tables, `76` indexes, `29` immutability/draft triggers).
  - Router & Fail-Closed Adapters: `adapters/canonical_support_router_mount_and_adapters.py` (`CanonicalBackendBindings`, `create_support_router(..., require_sla=True, allow_isolated_reference_mode=False)`).
  - Currency Patch: `patches/wallet_service_default_1000_silver_per_gold.patch` (`DEFAULT_SILVER_PER_GOLD = 1000` on `htt-flutter/services/wallet_service.py:19`, preserving historical denominations).
- **Endpoint Reconciliation Registry:** `MIDDLEWARE_API_REGISTRY.json` (`938` AST routes across `64` routers in `htt-flutter/main.py` vs `266` stale `openapi.json` paths) and `MIDDLEWARE_API_RECONCILIATION.csv` (`277` reconciled items).

---

## 2. Prioritized `MW-01` .. `MW-10` Implementation Checklist for Windows Agent

| ID | Component / Gap | Status in `local-testing` (`07817b3f`) | Exact Windows Implementation Action Required |
|---|---|---|---|
| **MW-01** | **Customer Support Router + PG Schema (`/api/v1/support/*`)** | `0` routes mounted | Apply `0001_create_support_schema_up.sql`; wire PostgreSQL `support.*` repositories + `CanonicalBackendBindings` in `main.py` (`require_sla=True`, `allow_isolated_reference_mode=False`). |
| **MW-02** | **Wallet Conversion Default (`services/wallet_service.py:19`)** | Still `DEFAULT_SILVER_PER_GOLD = 100` | Apply `wallet_service_default_1000_silver_per_gold.patch` (`1 Gold = 1,000 Silver = INR 1` for new ops while preserving existing ledger rows). |
| **MW-03** | **Order & Catalog Partner Fields (`commerce_orders.py`, `commerce_admin_catalog.py`)** | Emits `seller_id` only | Emit `partner_id`, `partner_ids[]`, and `is_multi_partner` alongside `seller_id` (Flutter already accepts `partner_id ?? seller_id` cleanly). |
| **MW-04** | **Shopify Connector Router (`routers/commerce_shopify.py`)** | Present unmounted in `main.py` | Mount under feature gate preserving Shopify Admin API `2026-10` and `X-Shopify-Hmac-Sha256` verification. |
| **MW-05** | **Discovery Feature Flags (`GET /api/config/features`)** | Absent (`404`) | Expose feature flags payload consumed by Flutter `FeatureFlagsNotifier` (`discover_products_enabled`, trending, series, `official_running_rewards_enabled: false`). |
| **MW-06** | **Authoritative Entity Ownership (`verify_entity_ownership`)** | Local QA only | Implement fail-closed server ownership verification across `ORDER`, order lines, `PAYMENT` (incl. failed/pending checkout before order creation), `WALLET`, `CHALLENGE`, and `RETURN`. Client `context_attribution` hints must never bypass authorization. |
| **MW-07** | **DPDP Account Erasure Hold (`routers/account.py`)** | Not calling Support hold check | Query `GET /api/v1/support/admin/customers/{id}/erasure-hold` (`RETAIN_IF_HOLD`) before account deletion/purging. |
| **MW-08** | **Engagement Suppression Summary** | Absent | Expose `GET /api/v1/support/customer/suppression-summary` consumed by Flutter `EngagementCoordinator`. |
| **MW-09** | **Cognito Admin Session Claims & Single-Flight Refresh (`/api/auth/session`, `/api/auth/refresh`)** | `roles` partial; no `partner_ids[]` | Include Support roles (`super_admin`, `operations_admin`, `finance_admin`, `support_supervisor`, `compliance_officer`, `technical_admin`, `customer_care`, `partner_admin`, `partner_agent`) + `partner_ids[]` in `/api/auth/session`; ensure `/api/auth/refresh` rotates tokens cleanly for `learn-hub`. |
| **MW-10** | **Production Bridges & Storage** | Local sandbox / memory only | Bind live Cognito JWT verifier (no `X-User-ID`), S3 KMS `support-evidence` presigned URLs, OneSignal/MSG91 notifications, HMAC deep links, and Razorpay maker-checker payout executor. |

> **Out-of-Scope `learn-hub` Non-Support Endpoints Flagged:** `GET /api/metadata/goals`, `GET /api/metadata/levels`, `GET /api/v1/series/admin/all`, and `POST /api/programs/mark-complete/{participantId}` had `0` matching routes in `htt-flutter/local-testing` (`LEGACY_OR_DISCONNECTED`).
