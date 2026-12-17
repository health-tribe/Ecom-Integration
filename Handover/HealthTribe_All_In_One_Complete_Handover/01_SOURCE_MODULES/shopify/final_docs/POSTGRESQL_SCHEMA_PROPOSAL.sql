-- HEALTH TRIBE v1.1 — DESIGN TEMPLATE ONLY; NOT AN EXECUTABLE MIGRATION.
-- Replace __CANONICAL_*__ and __CONNECTION__ with EXISTING tables, columns and ID types.
-- All TEXT IDs below are illustrative; preserve actual backend ID types and FK relationships.
-- Never create a duplicate partner/product/order/warehouse registry. Review with DBA.
-- Existing connection table must provide connection_id, partner_id, provider, store_id,
-- status, credential_reference, revision BIGINT, generation BIGINT, verified_evidence JSONB.
BEGIN;
CREATE UNIQUE INDEX integration_one_active_partner ON __CONNECTION__(partner_id) WHERE status='ACTIVE';
CREATE UNIQUE INDEX integration_provider_store ON __CONNECTION__(provider,store_id);
CREATE TABLE integration_dispatch_claim (
 claim_id TEXT PRIMARY KEY, connection_id TEXT NOT NULL REFERENCES __CONNECTION__(connection_id),
 generation BIGINT NOT NULL, operation_id TEXT UNIQUE NOT NULL, created_at TIMESTAMPTZ NOT NULL DEFAULT now());
CREATE TABLE integration_catalogue_job (
 job_id TEXT PRIMARY KEY, connection_id TEXT NOT NULL REFERENCES __CONNECTION__(connection_id),
 generation BIGINT NOT NULL, mode TEXT NOT NULL CHECK(mode IN ('INITIAL','INCREMENTAL')),
 status TEXT NOT NULL, cursor TEXT, since_at TIMESTAMPTZ, until_at TIMESTAMPTZ NOT NULL,
 revision BIGINT NOT NULL DEFAULT 0, pages INTEGER NOT NULL DEFAULT 0, last_error_code TEXT);
CREATE UNIQUE INDEX integration_open_catalogue_job ON integration_catalogue_job(connection_id) WHERE status='OPEN';
CREATE TABLE integration_catalogue_stage (
 job_id TEXT NOT NULL REFERENCES integration_catalogue_job(job_id), external_variant_id TEXT NOT NULL,
 payload JSONB NOT NULL, PRIMARY KEY(job_id,external_variant_id));
CREATE TABLE integration_catalogue_snapshot (
 connection_id TEXT NOT NULL REFERENCES __CONNECTION__(connection_id), external_variant_id TEXT NOT NULL,
 active BOOLEAN NOT NULL, payload JSONB NOT NULL, PRIMARY KEY(connection_id,external_variant_id));
CREATE TABLE integration_mapping (
 mapping_id TEXT PRIMARY KEY, connection_id TEXT NOT NULL REFERENCES __CONNECTION__(connection_id),
 kind TEXT NOT NULL CHECK(kind IN ('SKU','WAREHOUSE')), canonical_id TEXT NOT NULL,
 external_id TEXT NOT NULL, version BIGINT NOT NULL CHECK(version>=1),
 active BOOLEAN NOT NULL, priority INTEGER NOT NULL CHECK(priority BETWEEN 0 AND 1000));
-- Use separate typed SKU/warehouse tables or FK validation against canonical masters in actual migration.
CREATE UNIQUE INDEX integration_active_mapping_local ON integration_mapping(connection_id,kind,canonical_id) WHERE active;
CREATE UNIQUE INDEX integration_active_mapping_external ON integration_mapping(connection_id,kind,external_id) WHERE active;
CREATE TABLE integration_inventory_policy (
 connection_id TEXT PRIMARY KEY REFERENCES __CONNECTION__(connection_id), version BIGINT NOT NULL,
 mode TEXT NOT NULL CHECK(mode IN ('CENTRAL','LOCATION_SPECIFIC','AGGREGATED','MANUAL')),
 max_age_seconds INTEGER NOT NULL CHECK(max_age_seconds BETWEEN 30 AND 86400),
 require_location_allocation BOOLEAN NOT NULL DEFAULT FALSE, overrides JSONB NOT NULL DEFAULT '{}'::jsonb);
CREATE TABLE integration_inventory_observation (
 connection_id TEXT NOT NULL REFERENCES __CONNECTION__(connection_id), sku_id TEXT NOT NULL,
 context JSONB NOT NULL, quantity INTEGER CHECK(quantity>=0), observed_at TIMESTAMPTZ NOT NULL,
 PRIMARY KEY(connection_id,sku_id));
CREATE TABLE integration_order_route (
 partner_id TEXT NOT NULL REFERENCES __CANONICAL_PARTNER__(partner_id), order_id TEXT NOT NULL,
 connection_id TEXT NOT NULL REFERENCES __CONNECTION__(connection_id), provider TEXT NOT NULL, store_id TEXT NOT NULL,
 operation_id TEXT NOT NULL UNIQUE, fingerprint TEXT NOT NULL, generation BIGINT NOT NULL,
 claim_id TEXT NOT NULL, status TEXT NOT NULL, external_order_id TEXT, lines JSONB NOT NULL,
 PRIMARY KEY(partner_id,order_id), UNIQUE(connection_id,external_order_id));
-- Add canonical partner-order FK with existing order identity/split model; enforce immutable route fields.
CREATE TABLE integration_order_action (
 partner_id TEXT NOT NULL, order_id TEXT NOT NULL, action_id TEXT NOT NULL,
 kind TEXT NOT NULL CHECK(kind IN ('CANCEL','REFUND','RETURN')), fingerprint TEXT NOT NULL,
 status TEXT NOT NULL, external_resource_id TEXT, PRIMARY KEY(partner_id,order_id,action_id),
 FOREIGN KEY(partner_id,order_id) REFERENCES integration_order_route(partner_id,order_id));
CREATE TABLE integration_schedule (
 connection_id TEXT NOT NULL REFERENCES __CONNECTION__(connection_id), kind TEXT NOT NULL CHECK(kind IN ('CATALOGUE','INVENTORY')),
 sku_id TEXT NOT NULL DEFAULT '', interval_seconds INTEGER NOT NULL CHECK(interval_seconds BETWEEN 30 AND 86400),
 next_due TIMESTAMPTZ NOT NULL, failures INTEGER NOT NULL DEFAULT 0, last_status TEXT,
 lease_owner TEXT, lease_until TIMESTAMPTZ, fencing_token BIGINT NOT NULL DEFAULT 0,
 PRIMARY KEY(connection_id,kind,sku_id));
CREATE INDEX integration_schedule_due ON integration_schedule(next_due);
CREATE TABLE integration_api_trail (
 transaction_id TEXT PRIMARY KEY, partner_id TEXT, connection_id TEXT, provider TEXT NOT NULL,
 created_at TIMESTAMPTZ NOT NULL, correlation_id TEXT NOT NULL, operation_id TEXT,
 direction TEXT NOT NULL, endpoint TEXT NOT NULL, http_status INTEGER, duration_ms INTEGER NOT NULL,
 outcome TEXT NOT NULL, expires_at TIMESTAMPTZ NOT NULL, sanitized_payload BYTEA NOT NULL);
CREATE INDEX integration_trail_partner_time ON integration_api_trail(partner_id,created_at DESC);
CREATE INDEX integration_trail_correlation ON integration_api_trail(correlation_id,created_at);
CREATE INDEX integration_trail_expiry ON integration_api_trail(expires_at);
CREATE TABLE integration_audit (
 audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY, partner_id TEXT NOT NULL,
 connection_id TEXT, actor_id TEXT NOT NULL, action TEXT NOT NULL, before_state JSONB, after_state JSONB,
 created_at TIMESTAMPTZ NOT NULL DEFAULT now());
-- Restrict UPDATE/DELETE on audit rows. Add role-specific row-level policies and trusted tenant attribution.
-- Reuse existing operation/recovery ledger, webhook inbox, projections and incident records or migrate their
-- exact local schemas after reviewing canonical backend equivalents. Do not duplicate these systems.
-- Workers: claim due reads with FOR UPDATE SKIP LOCKED, increment fencing_token; commit only matching lease.
-- Never use lease expiry to replay financial mutations. Preserve operation identity and manual review.
ROLLBACK; -- Explicit template safety; do not substitute names and run without a reviewed migration.
