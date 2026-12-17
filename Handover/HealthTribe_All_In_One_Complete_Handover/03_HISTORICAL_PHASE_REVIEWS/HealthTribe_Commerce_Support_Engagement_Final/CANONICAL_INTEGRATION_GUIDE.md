# Canonical Backend Integration Guide

Target Audience: Health Tribe Canonical Backend & DevOps Engineering Team.

## 1. Apply Database Migrations (`PostgreSQL 17.11`)
Review and apply `canonical_integration_kit/migrations/0001_create_support_schema_up.sql` inside an isolated `support` PostgreSQL schema:
- **Scope:** `52` tables, `76` indexes (including `idx_tel_brand`, `idx_tel_sku`, `idx_tel_product` + partial unique indexes `uq_one_active_assignment`, `uq_active_financial_action_scope`, `uq_active_payment_refund_scope`, `uq_active_sla_timer`, `uq_active_callback_per_ticket`, `uq_active_callback_per_chat`), and `29` PL/pgSQL immutability & draft-locking triggers/functions — **validated live on local PostgreSQL 17 cluster** (`initdb`/`pg_ctl`/`psql -v ON_ERROR_STOP=1`: UP/DOWN `rc=0`, table count `52`).
- **Cross-schema FKs:** Verify `customer_id`, `partner_id`, `order_id`, and `payment_id` index types align with `public.profiles(id)` (`UUID`), `public.commerce_orders(id)`, etc.
- **Rollback:** `canonical_integration_kit/migrations/0001_drop_support_schema_down.sql`.

## 2. Apply Currency Invariant Patches (`1 Gold = 1,000 Silver = INR 1.00`)
- Apply `canonical_integration_kit/patches/wallet_service_default_1000_silver_per_gold.patch` against `backend/services/wallet_service.py` (`DEFAULT_SILVER_PER_GOLD` `100` -> `1000`).
- Upstream Flutter `official_challenge_models.dart` fallback alignment (`100` -> `1000`) is already applied inside `Health-Tribe-App-integration/` and exported as `canonical_integration_kit/patches/flutter_ucge_default_1000_silver_per_gold.patch`.
- Both changes strictly preserve existing versioned rows in `public.currency_configurations`, explicit `silver_per_gold` / `silver_per_gold_snapshot` values, and historical ledger transactions.
- Verify using `python canonical_integration_kit/patches/wallet_currency_contract_test.py` and `flutter test test/ucge_dynamic_challenge_test.dart`.

## 3. Mount Support Router & Canonical Adapters
Use `canonical_integration_kit/adapters/canonical_support_router_mount_and_adapters.py`:
1. Implement `CanonicalBackendBindings` wrapping:
   - `backend/core/auth_deps.py` (`Cognito` RS256 verification + `canonical_identity.resolve_many_to_canonical_strict`) + verified customer `contact_ref` lookup & verification (`verify_customer_contact_ref`).
   - `services/commerce_orders.py`, `services/commerce_company.py`, `services/wallet_service.py`, `integrations/storage.py` (private S3 bucket + KMS), `integrations/notification_delivery.py` (OneSignal / MSG91 + HMAC webhook verification `verify_hmac_signed_notification_callback`).
   - `shopify/connector/admin_api.py` bridge for merchant-owned Shopify provider mirror/incidents.
2. Mount via `mount_support_into_canonical_app(app, services=..., verify_cognito_bearer_fn=...)`.
3. Enforce fail-closed startup guards: `require_sla=True`, `allow_isolated_reference_mode=False`, valid `S3EvidenceStorageConfig`, `NotificationDeliveryConfig`, `DeepLinkSigningConfig`. Never mount `InMemoryReference*` adapters or `X-User-ID` auth in staging/production.

## 4. Hook Account Deletion & Engagement Suppression
- **Account Deletion (DPDP):** Before purging a user account in `repositories/account_lifecycle.py`, call `GET /api/v1/support/admin/customers/{customer_id}/erasure-hold` as a `COMPLIANCE_OFFICER` service actor. Hold deletion if `erasure_decision == "RETAIN_IF_HOLD"`.
- **Engagement Suppression:** Mobile `EngagementCoordinator` polls `GET /api/v1/support/customer/suppression-summary` and cancels promotional nudges while `suppression_status == "UNRESOLVED_COMPLAINT"`.
