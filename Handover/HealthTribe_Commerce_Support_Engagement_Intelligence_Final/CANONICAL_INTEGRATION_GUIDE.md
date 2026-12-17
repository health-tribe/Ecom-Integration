# Canonical Backend Integration Guide

Target Audience: Health Tribe Canonical Backend & DevOps Engineering Team.

## 1. Apply Database Migrations (`PostgreSQL 17.11`)
Review and apply `canonical_integration_kit/migrations/0001_create_support_schema_up.sql` inside an isolated `support` PostgreSQL schema:
- **Scope:** `52` tables, `76` indexes (including `idx_tel_brand`, `idx_tel_sku`, `idx_tel_product`, `uq_one_active_assignment`, `uq_active_financial_action_scope`, `uq_active_payment_refund_scope`, `uq_active_sla_timer`, `uq_active_callback_per_ticket`, `uq_active_callback_per_chat`), and `29` PL/pgSQL immutability & draft-locking triggers/functions — **validated live on local PG 17.11** (`psql -v ON_ERROR_STOP=1`: UP/DOWN `rc=0`, table count `52`).
- Includes `human_support_channel_configs.callback_windows_json` and `callback_requests.{preferred_slot_id, preferred_slot_code, scheduled_slot_id, scheduled_slot_code}`.
- **Cross-schema FKs:** Verify `customer_id`, `partner_id`, `order_id`, and `payment_id` index types match `public.profiles(id)` (`UUID`), `public.commerce_orders(id)`, etc.
- **Rollback:** `canonical_integration_kit/migrations/0001_drop_support_schema_down.sql`.

## 2. Apply Currency Invariant Patches (`1 Gold = 1,000 Silver = INR 1.00`)
- Apply `canonical_integration_kit/patches/wallet_service_default_1000_silver_per_gold.patch` against `backend/services/wallet_service.py` (`DEFAULT_SILVER_PER_GOLD` `100` -> `1000`), preserving existing `currency_configurations` and historical ledger balances.
- Verify with `./shopify/.venv/bin/python canonical_integration_kit/patches/wallet_currency_contract_test.py`.

## 3. Mount Support Router, P0 Outbox Recovery Worker & Canonical Adapters
Use `canonical_integration_kit/adapters/canonical_support_router_mount_and_adapters.py`:
1. Implement `CanonicalBackendBindings` wrapping Cognito RS256 auth (`backend/core/auth_deps.py`), verified customer `contact_ref` lookup (`verify_customer_contact_ref`), `commerce_orders`, `commerce_company`, `wallet_service`, private S3+KMS + malware scanner webhook, OneSignal/MSG91 + HMAC callback verification, and Shopify mirror bridge (`shopify/connector/admin_api.py`).
2. Wire `ChatService(..., assignment_service=services["assignment_service"], phase1b_repo=phase1b_repo)` AND pass `chat_service=services["chat_service"]` into `AutomationAndRecoveryWorker` so durable automatic `P0` safety chat escalations (`CHAT_P0_ESCALATION_PENDING`) recover cleanly across timeouts/restarts.
3. Mount via `mount_support_into_canonical_app(app, services=..., verify_cognito_bearer_fn=...)` enforcing `require_sla=True`, `allow_isolated_reference_mode=False`, `S3EvidenceStorageConfig`, `NotificationDeliveryConfig`, and `DeepLinkSigningConfig`. Never mount `InMemoryReference*` adapters or `X-User-ID` auth in staging/production.

## 4. Hook Account Deletion & Engagement Suppression
- **DPDP Erasure Hold:** Call `GET /api/v1/support/admin/customers/{customer_id}/erasure-hold` as `COMPLIANCE_OFFICER` before purging accounts; retain on `RETAIN_IF_HOLD`.
- **Engagement Suppression:** Mobile `EngagementCoordinator` reads `GET /api/v1/support/customer/suppression-summary` and suppresses promo nudges when `suppression_status == "UNRESOLVED_COMPLAINT"`.
