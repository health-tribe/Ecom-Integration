-- RC4.2 COMPANION DELTA MIGRATION (Slot 20261219_11 — After RC4.2 _08, _09, _10)
-- Upgrades an existing RC4.2 database (14130ab) that already holds base 20261219_08_unified_oms_logistics.sql
-- to full H2A.2 schema parity without colliding with slots 08, 09, or 10.
-- DO NOT APPLY TO PRODUCTION WITHOUT EXPLICIT APPROVAL.

BEGIN;

ALTER TABLE public.commerce_checkouts
    ADD COLUMN IF NOT EXISTS unified_channel_plan_json jsonb NOT NULL DEFAULT '{}'::jsonb;

ALTER TABLE public.commerce_integration_audit_log
    DROP CONSTRAINT IF EXISTS chk_ci_audit_log_entity_type;
ALTER TABLE public.commerce_integration_audit_log
    ADD CONSTRAINT chk_ci_audit_log_entity_type
    CHECK (entity_type IN (
        'ROLE_GRANT', 'CONNECTION', 'CREDENTIAL', 'CATALOGUE_JOB',
        'MAPPING', 'INVENTORY', 'ORDER_ROUTE', 'OPERATION_LEDGER', 'AUTOMATION',
        'WAREHOUSE_ROUTE', 'CAPABILITY', 'PACKAGE', 'COMMERCIAL_POLICY',
        'POLICY_OVERRIDE', 'INTERNAL_INVENTORY', 'REPORT_BATCH',
        'AFTER_SALES_EVIDENCE', 'SETTLEMENT_RECORD', 'LATE_PAYMENT', 'UNMAPPED_WEBHOOK',
        'ORDER_ACK', 'PORTAL_EVIDENCE'
    ));

ALTER TABLE public.commerce_integration_warehouse_routes
    ADD COLUMN IF NOT EXISTS serviceability_mode text NOT NULL DEFAULT 'UNCONFIGURED',
    ADD COLUMN IF NOT EXISTS serviceable_pincodes jsonb NULL,
    ADD COLUMN IF NOT EXISTS serviceability_verified_at timestamptz NULL,
    ADD COLUMN IF NOT EXISTS serviceability_source text NULL;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.commerce_integration_warehouse_routes'::regclass AND conname = 'chk_ci_wh_serviceable_pins_array') THEN
        ALTER TABLE public.commerce_integration_warehouse_routes ADD CONSTRAINT chk_ci_wh_serviceable_pins_array CHECK (serviceable_pincodes IS NULL OR jsonb_typeof(serviceable_pincodes) = 'array');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.commerce_integration_warehouse_routes'::regclass AND conname = 'chk_ci_wh_serviceability_mode') THEN
        ALTER TABLE public.commerce_integration_warehouse_routes ADD CONSTRAINT chk_ci_wh_serviceability_mode CHECK (serviceability_mode IN ('UNCONFIGURED', 'ALLOWLIST', 'UNRESTRICTED_VERIFIED', 'PROVIDER_VERIFIED'));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.commerce_integration_warehouse_routes'::regclass AND conname = 'chk_ci_wh_serviceability_allowlist') THEN
        ALTER TABLE public.commerce_integration_warehouse_routes ADD CONSTRAINT chk_ci_wh_serviceability_allowlist CHECK (serviceability_mode <> 'ALLOWLIST' OR (serviceable_pincodes IS NOT NULL AND jsonb_typeof(serviceable_pincodes) = 'array' AND jsonb_array_length(serviceable_pincodes) > 0));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.commerce_integration_warehouse_routes'::regclass AND conname = 'chk_ci_wh_serviceability_verified') THEN
        ALTER TABLE public.commerce_integration_warehouse_routes ADD CONSTRAINT chk_ci_wh_serviceability_verified CHECK (serviceability_mode NOT IN ('UNRESTRICTED_VERIFIED', 'PROVIDER_VERIFIED') OR (serviceability_verified_at IS NOT NULL AND serviceability_source IS NOT NULL AND char_length(btrim(serviceability_source)) >= 1));
    END IF;
END $$;

ALTER TABLE public.commerce_integration_logistics_webhooks
    ADD COLUMN IF NOT EXISTS attempt_count integer NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
    ADD COLUMN IF NOT EXISTS lease_owner text NULL,
    ADD COLUMN IF NOT EXISTS lease_until timestamptz NULL,
    ADD COLUMN IF NOT EXISTS next_attempt_at timestamptz NOT NULL DEFAULT now(),
    ADD COLUMN IF NOT EXISTS last_error text NULL,
    ADD COLUMN IF NOT EXISTS requires_support_review boolean NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS requires_finance_review boolean NOT NULL DEFAULT false;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.commerce_integration_logistics_webhooks'::regclass AND conname = 'chk_ci_log_wh_lease_pair') THEN
        ALTER TABLE public.commerce_integration_logistics_webhooks ADD CONSTRAINT chk_ci_log_wh_lease_pair CHECK ((lease_owner IS NULL) = (lease_until IS NULL));
    END IF;
END $$;

ALTER TABLE public.commerce_integration_uniware_inbox
    ADD COLUMN IF NOT EXISTS attempt_count integer NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
    ADD COLUMN IF NOT EXISTS lease_owner text NULL,
    ADD COLUMN IF NOT EXISTS lease_until timestamptz NULL,
    ADD COLUMN IF NOT EXISTS next_attempt_at timestamptz NOT NULL DEFAULT now(),
    ADD COLUMN IF NOT EXISTS last_error text NULL;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.commerce_integration_uniware_inbox'::regclass AND conname = 'chk_ci_uc_inbox_lease_pair') THEN
        ALTER TABLE public.commerce_integration_uniware_inbox ADD CONSTRAINT chk_ci_uc_inbox_lease_pair CHECK ((lease_owner IS NULL) = (lease_until IS NULL));
    END IF;
END $$;

ALTER TABLE public.commerce_integration_inventory_reservations
    ADD COLUMN IF NOT EXISTS facility_route_generation bigint NOT NULL DEFAULT 1 CHECK (facility_route_generation >= 1),
    ADD COLUMN IF NOT EXISTS oms_connection_id uuid NULL,
    ADD COLUMN IF NOT EXISTS logistics_connection_id uuid NULL,
    ADD COLUMN IF NOT EXISTS delivery_pincode char(6) NULL,
    ADD COLUMN IF NOT EXISTS request_fingerprint char(64) NULL,
    ADD COLUMN IF NOT EXISTS fulfilment_channel text NOT NULL DEFAULT 'INTEGRATION_MANAGED',
    ADD COLUMN IF NOT EXISTS allocation_plan_json jsonb NOT NULL DEFAULT '{}'::jsonb;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.commerce_integration_inventory_reservations'::regclass AND conname = 'chk_ci_inv_res_channel') THEN
        ALTER TABLE public.commerce_integration_inventory_reservations ADD CONSTRAINT chk_ci_inv_res_channel CHECK (fulfilment_channel IN ('INTEGRATION_MANAGED', 'LEGACY_SHOPIFY', 'LEGACY_LOCAL'));
    END IF;
END $$;

ALTER TABLE public.commerce_integration_late_payment_exceptions
    ADD COLUMN IF NOT EXISTS conflict_code text NULL,
    ALTER COLUMN reservation_id DROP NOT NULL;

ALTER TABLE public.commerce_integration_late_payment_exceptions
    DROP CONSTRAINT IF EXISTS commerce_integration_late_payment_exceptions_reservation_id_key;

CREATE UNIQUE INDEX IF NOT EXISTS uq_ci_late_pay_res
    ON public.commerce_integration_late_payment_exceptions (reservation_id)
    WHERE reservation_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS uq_ci_late_pay_chk_ref
    ON public.commerce_integration_late_payment_exceptions (checkout_id, COALESCE(payment_ref, ''));

ALTER TABLE public.commerce_integration_report_batches
    ADD COLUMN IF NOT EXISTS storage_key text NULL,
    ADD COLUMN IF NOT EXISTS row_errors_json jsonb NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS approval_remarks text NULL,
    ADD COLUMN IF NOT EXISTS export_artifact_key text NULL,
    ADD COLUMN IF NOT EXISTS export_artifact_sha256 char(64) NULL;

CREATE TABLE IF NOT EXISTS public.commerce_integration_manual_order_acks (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    batch_id uuid NOT NULL REFERENCES public.commerce_integration_report_batches(id) ON DELETE RESTRICT,
    seller_id uuid NOT NULL REFERENCES public.commerce_sellers(id) ON DELETE RESTRICT,
    facility_id text NOT NULL,
    order_item_id uuid NULL REFERENCES public.commerce_order_items(id) ON DELETE RESTRICT,
    sub_order_id text NOT NULL,
    partner_order_ref text NOT NULL,
    accepted boolean NOT NULL,
    source_timestamp timestamptz NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT uq_ci_manual_ack_seller_suborder UNIQUE (seller_id, sub_order_id),
    CONSTRAINT uq_ci_manual_ack_seller_partner_ref UNIQUE (seller_id, partner_order_ref)
);

CREATE TABLE IF NOT EXISTS public.commerce_integration_manual_portal_evidence (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    batch_id uuid NOT NULL REFERENCES public.commerce_integration_report_batches(id) ON DELETE RESTRICT,
    export_batch_id uuid NOT NULL REFERENCES public.commerce_integration_report_batches(id) ON DELETE RESTRICT,
    seller_id uuid NOT NULL REFERENCES public.commerce_sellers(id) ON DELETE RESTRICT,
    facility_id text NOT NULL,
    portal_submission_ref text NOT NULL,
    evidence_sha256 char(64) NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT uq_ci_manual_portal_seller_ref UNIQUE (seller_id, portal_submission_ref),
    CONSTRAINT uq_ci_manual_portal_export_batch UNIQUE (export_batch_id)
);

COMMIT;
