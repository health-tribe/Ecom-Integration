# Canonical Backend Integration Kit (`canonical_integration_kit/`)

Ready-to-apply PostgreSQL migrations, scoped canonical patches, and adapter wiring prepared **outside** the canonical backend repository (zero direct edits to the extracted backend).

## Contents

1. **`migrations/0001_create_support_schema_up.sql` & `0001_drop_support_schema_down.sql`**
   - Schema-isolated (`support.*`) PostgreSQL 17.11 DDL for all **52 tables**, **76 indexes/partial unique constraints**, and **29 immutability & draft-locking triggers/functions** (including `admin_saved_views` & `admin_export_jobs` w/ `metadata_json`, validated live on PostgreSQL 17 via `initdb`/`pg_ctl`/`psql`).
   - Includes safe rollback script (`DROP TRIGGER`, `DROP FUNCTION`, `DROP TABLE ... CASCADE`, `DROP SCHEMA`).
2. **`patches/wallet_service_default_1000_silver_per_gold.patch`, `patches/flutter_ucge_default_1000_silver_per_gold.patch` & `wallet_currency_contract_test.py`**
   - Scoped unified diffs for canonical `backend/services/wallet_service.py` and upstream Flutter `official_challenge_models.dart` (already applied in integrated `Health-Tribe-App-integration/`) aligning omitted fallbacks from `100` -> `1000` (`1 Gold = 1,000 Silver = INR 1`), while preserving versioned `public.currency_configurations` and explicit historical ledger/denomination ratios (`100:1` / `10:1`).
3. **`adapters/canonical_support_router_mount_and_adapters.py`**
   - Production fail-closed adapter assembly (`CanonicalCustomerIdentityAdapter`, Cognito Bearer dependency rejecting spoofed `X-User-ID`, `S3EvidenceStorageConfig`, `NotificationDeliveryConfig`, `DeepLinkSigningConfig`, HMAC webhook signature check, and `create_support_router(..., require_sla=True, allow_isolated_reference_mode=False)`).
4. **Account Deletion & Engagement Suppression**
   - Account deletion worker/repository checks `GET /api/v1/support/admin/customers/{customer_id}/erasure-hold` (`RETAIN_IF_HOLD` when open disputes, P0 safety cases, legal holds, or active financial actions exist).
   - Engagement coordinator consumes `GET /api/v1/support/customer/suppression-summary`.
