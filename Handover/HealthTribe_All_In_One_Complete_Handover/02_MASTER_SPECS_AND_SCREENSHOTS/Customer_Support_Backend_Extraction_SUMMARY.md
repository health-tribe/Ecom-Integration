# Health Tribe — Canonical Backend Extraction Summary (`Customer_Support_Backend_Extraction_SUMMARY.md`)

## 1. Executive Summary
This read-only extraction captures the actual canonical backend implementation of Health Tribe (`c:\aws_Local_testing\backend`) to align the standalone Customer Support & Resolution module.

**Key Architectural Realities Discovered**:
1. **No SQLAlchemy / Alembic**: The backend uses `FastAPI 0.162.5`, `Pydantic 2.14.3`, and direct `psycopg2 2.9.13` parameterized SQL against **PostgreSQL 17.11** (`252` base tables: `229` in `public`, `23` in `auth`), with manual SQL migrations (`backend/migrations/`).
2. **Mounted API Surface**: `938` HTTP method+path combinations (`932` OpenAPI operations across `745` paths + `6` non-schema routes).
3. **Canonical Customer Identity**: `core/auth_deps.py::get_current_user` validates Local HS256 or Cognito RS256 JWTs, resolves aliases strictly via `public.user_identity_links` (`canonical_user_id`), and enforces `public.account_lifecycle` status (`active` required). `canonical_user_id` (`public.profiles.id`) IS the canonical `customer_id`.
4. **Coarse-Grained Admin RBAC**: Only `user`, `expert`, `admin`, and `moderator` roles exist in `public.user_roles`, plus `SELLER_SENSITIVE_REVEAL_ADMIN_IDS` allowlist and `commerce_seller_members` for seller portal access. Support-specific roles (`CUSTOMER_CARE`, `FINANCE_ADMIN`, `PARTNER_AGENT`, etc.) do **not** exist.
5. **Commerce & Financial Authority**: Razorpay (`integrations/payment.py`) is the sole payment provider, using integer **paise** and a two-phase `FOR UPDATE` + external HTTP refund pattern (`commerce_order_refunds`). Multi-seller orders split into per-seller `commerce_shipments` rows. However, **Shopify, Uniware, 3PL tracking/AWB/EDD, Diagnostics, and Device pairing/registration are 0% implemented**.

---

## 2. Repository & Environment Identification
- **Repository Root**: `c:\aws_Local_testing`
- **Git Branch / Commit**: `master` @ `89a457f304a428a2a6d8244e262fb383c931aaac`
- **Runtime**: Python `3.10.11`, FastAPI `0.162.5`, Pydantic `2.14.3`, psycopg2 `2.9.13`, PyJWT `2.15.1`, boto3 `1.44.1`, redis `8.1.0`, pytest `9.2.0`
- **Database**: Local PostgreSQL `17.11` (`healthtribe`, `APP_ENV=local`, `RUN_STARTUP_MIGRATIONS=false`)
- **Database Table Counts**: `252` base tables (`229` in `public`, `23` in `auth`), `2,830` columns, `0` views.

---

## 3. Compatibility Table (DEP-01 through DEP-13)
| ID | Customer Support Dependency | Canonical Backend Source | Status | Blocking Gap |
|---|---|---|---|---|
| DEP-01 | `CustomerIdentityProvider` | `core/auth_deps.py::get_current_user`, `core/canonical_identity.py` | **DIRECT_REUSE** | None |
| DEP-02 | `ActorAuthorizationProvider` | `routers/admin.py::require_admin_role`, `user_roles` | **ADAPTER_REQUIRED** | Missing granular support & partner-agent RBAC |
| DEP-03 | `OrderContextProvider` & `FulfilmentUnitResolver` | `services/commerce_orders.py`, `commerce_orders`, `commerce_shipments` | **ADAPTER_REQUIRED** | Needs admin/support-scoped lookup; lacks 3PL fields |
| DEP-04 | `ShipmentTrackingBridge` | `public.commerce_shipments` (`PAID/PACKED/SHIPPED/DELIVERED/CANCELLED`) | **PARTIALLY_AVAILABLE** | Missing AWB, courier, tracking URL, EDD/ADD, POD |
| DEP-05 | `PaymentFinancialBridge` | `services/commerce_orders.py`, `integrations/payment.py` (Razorpay) | **ADAPTER_REQUIRED** | No standalone ad-hoc partial refund outside returns |
| DEP-06 | `CommerceActionBridge` | `cancel_order_customer`, `create_order_return_customer` | **PARTIALLY_AVAILABLE** | No partial order cancellation or replacement order flow |
| DEP-07 | `SupportApprovalBridge` | None | **MISSING** | No maker-checker approval workflow |
| DEP-08 | `RewardsWalletBridge` | `services/wallet_service.py`, `user_coin_wallets`, `coin_transactions` | **ADAPTER_REQUIRED** | Needs support-approved idempotent credit/reversal API |
| DEP-09 | `DiagnosticsContextBridge` | None | **MISSING** | Diagnostics module not implemented |
| DEP-10 | `DeviceContextBridge` | `routers/activity.py` (`HEALTH_CONNECT`/`APPLE_HEALTHKIT` enum only) | **MISSING** | Device pairing/registration/warranty not implemented |
| DEP-11 | `EvidenceStorageProvider` | `integrations/storage.py` (S3 + local signed URLs) | **ADAPTER_REQUIRED** | Needs `support-evidence` bucket + pre-ticket TTL cleanup |
| DEP-12 | `NotificationDeliveryProvider` | `integrations/notification_delivery.py::create_app_notification` | **ADAPTER_REQUIRED** | Push + in-app + OTP SMS only; no email/WhatsApp workers |
| DEP-13 | `PartnerRegistryProvider` & `HistoricalRoutingBridge` | `commerce_sellers`, `commerce_seller_members`, `commerce_order_items` | **PARTIALLY_AVAILABLE** | No partner settlements or historical routing config snapshot |

---

## 4. Security, Concurrency & Integration Findings
- **Cross-Customer Isolation**: Enforced in `get_current_user` (`X-User-ID` ignored) and repository `WHERE user_id = %s::uuid` checks.
- **Transaction & Concurrency**: Each repository function opens and commits its own `psycopg2` connection with `FOR UPDATE` row locks in deterministic order (`seller_id ASC`, `listing_id ASC`). External Razorpay HTTP calls run *outside* DB locks (`_execute_razorpay_refund_and_persist`).
- **Event Infrastructure**: Only domain-specific outboxes (`moderation_outbox`, `media_erasure_outbox`) and webhook tables (`commerce_payment_webhook_events`, `msg91_webhook_events`) exist. No generic order/refund/wallet event bus.
- **Inspection Limitations**: Full `backend/tests/` suite was not run to avoid DB/external side effects; isolated unit suite `backend/auth_isolated/tests/test_principal.py` ran and passed (`16 passed in 0.08s`).

---

## 5. Handover Package Contents
All artifacts (`A` through `Q`) and `435` extracted source files are in `Handover/Customer_Support_Canonical_Backend_Extraction/` and packaged in `Handover/Customer_Support_Backend_Extraction.zip`.
