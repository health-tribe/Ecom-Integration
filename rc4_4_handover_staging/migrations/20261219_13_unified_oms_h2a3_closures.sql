-- Canonical post-manifest order 100 (Slot 20261219_13 — After RC4.3 _08, _09, _10, _11, _12)
-- Upgrades an existing RC4.3 database (7cd1caec) holding _08.._12_snapshots_column_reconciliation
-- to full H2A.3 / H2B schema, constraint, and trigger parity without modifying frozen _08.._12.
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
    IF EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.commerce_integration_warehouse_routes'::regclass AND conname = 'chk_ci_wh_serviceability_allowlist') THEN
        ALTER TABLE public.commerce_integration_warehouse_routes DROP CONSTRAINT chk_ci_wh_serviceability_allowlist;
    END IF;
    ALTER TABLE public.commerce_integration_warehouse_routes ADD CONSTRAINT chk_ci_wh_serviceability_allowlist CHECK (serviceability_mode NOT IN ('ALLOWLIST', 'PROVIDER_VERIFIED') OR (serviceable_pincodes IS NOT NULL AND jsonb_typeof(serviceable_pincodes) = 'array' AND jsonb_array_length(serviceable_pincodes) > 0));
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.commerce_integration_warehouse_routes'::regclass AND conname = 'chk_ci_wh_serviceability_provider_conn') THEN
        ALTER TABLE public.commerce_integration_warehouse_routes ADD CONSTRAINT chk_ci_wh_serviceability_provider_conn CHECK (serviceability_mode <> 'PROVIDER_VERIFIED' OR logistics_connection_id IS NOT NULL);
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

ALTER TABLE public.commerce_integration_report_batches
    DROP CONSTRAINT IF EXISTS chk_ci_report_approval_rules;
ALTER TABLE public.commerce_integration_report_batches
    ADD CONSTRAINT chk_ci_report_approval_rules CHECK (
        status NOT IN ('APPLIED', 'PARTIAL_APPLIED')
        OR (
            approved_by IS NOT NULL
            AND applied_at IS NOT NULL
            AND valid_rows > 0
            AND (requires_maker_checker = false OR approved_by <> created_by)
        )
    );

CREATE OR REPLACE FUNCTION public.fn_ci_inventory_reservations_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_pool public.commerce_integration_internal_inventory%ROWTYPE;
    v_active_reserved integer;
BEGIN
    PERFORM pg_advisory_xact_lock(
        hashtext('ci_inv_res:' || NEW.seller_id::text || ':' || NEW.facility_id || ':' || NEW.sku_id::text)
    );
    SELECT * INTO v_pool
      FROM public.commerce_integration_internal_inventory
     WHERE seller_id = NEW.seller_id
       AND facility_id = NEW.facility_id
       AND sku_id = NEW.sku_id
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Inventory pool not found for reservation';
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.balance_id <> v_pool.balance_id THEN
            RAISE EXCEPTION 'Reservation balance_id % does not match pool balance_id %', NEW.balance_id, v_pool.balance_id;
        END IF;
        IF NEW.status <> 'RESERVED' THEN
            RAISE EXCEPTION 'New reservation must start in RESERVED state';
        END IF;
        IF v_pool.suspended OR NOT v_pool.authority_enabled THEN
            RAISE EXCEPTION 'Cannot reserve stock on suspended or unenabled inventory pool';
        END IF;
        IF NEW.authority_generation <> v_pool.authority_generation THEN
            RAISE EXCEPTION 'Reservation authority_generation mismatch';
        END IF;
        SELECT COALESCE(SUM(r.quantity), 0) INTO v_active_reserved
          FROM public.commerce_integration_inventory_reservations r
         WHERE r.seller_id = NEW.seller_id
           AND r.facility_id = NEW.facility_id
           AND r.sku_id = NEW.sku_id
           AND r.status = 'RESERVED'
           AND r.expires_at > now();
        IF (v_pool.on_hand_qty - GREATEST(v_pool.reserved_qty, v_active_reserved) - v_pool.safety_stock_qty - v_pool.quarantined_qty) < NEW.quantity THEN
            RAISE EXCEPTION 'Insufficient ATP stock for reservation';
        END IF;
        RETURN NEW;
    END IF;
    IF NEW.id <> OLD.id
       OR NEW.seller_id <> OLD.seller_id
       OR NEW.facility_id <> OLD.facility_id
       OR NEW.sku_id <> OLD.sku_id
       OR NEW.balance_id <> OLD.balance_id
       OR NEW.checkout_id <> OLD.checkout_id
       OR NEW.quantity <> OLD.quantity
       OR NEW.facility_route_generation <> OLD.facility_route_generation
       OR NEW.oms_connection_id IS DISTINCT FROM OLD.oms_connection_id
       OR NEW.logistics_connection_id IS DISTINCT FROM OLD.logistics_connection_id
       OR NEW.delivery_pincode IS DISTINCT FROM OLD.delivery_pincode
       OR NEW.request_fingerprint IS DISTINCT FROM OLD.request_fingerprint
       OR NEW.fulfilment_channel <> OLD.fulfilment_channel
       OR NEW.allocation_plan_json <> OLD.allocation_plan_json
       OR NEW.expires_at <> OLD.expires_at THEN
        RAISE EXCEPTION 'Immutable reservation fields cannot change';
    END IF;
    IF OLD.status IN ('COMMITTED', 'RELEASED', 'EXPIRED') AND NEW.status <> OLD.status THEN
        RAISE EXCEPTION 'Terminal reservation state % cannot transition to %', OLD.status, NEW.status;
    END IF;
    IF OLD.status = 'RESERVED' AND NEW.status = 'COMMITTED' THEN
        IF now() >= OLD.expires_at THEN
            RAISE EXCEPTION 'Cannot commit expired reservation %; route late payment to exception/refund', OLD.id;
        END IF;
        IF v_pool.suspended OR NOT v_pool.authority_enabled OR (v_pool.on_hand_qty - v_pool.quarantined_qty) < OLD.quantity THEN
            RAISE EXCEPTION 'Cannot commit reservation %: pool suspended or sellable stock insufficient', OLD.id;
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ci_report_batches_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'commerce_integration_report_batches cannot be deleted';
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.requires_maker_checker AND NEW.status IN ('APPLIED', 'PARTIAL_APPLIED') THEN
            RAISE EXCEPTION 'Maker/checker workflow % cannot start directly in % state', NEW.workflow_type, NEW.status;
        END IF;
        RETURN NEW;
    END IF;
    PERFORM pg_advisory_xact_lock(hashtext('ci_report_batch:' || NEW.id::text));
    IF NEW.seller_id <> OLD.seller_id
       OR NEW.facility_id <> OLD.facility_id
       OR NEW.workflow_type <> OLD.workflow_type
       OR NEW.direction <> OLD.direction
       OR NEW.file_sha256 <> OLD.file_sha256
       OR NEW.template_version <> OLD.template_version
       OR NEW.requires_maker_checker <> OLD.requires_maker_checker
       OR NEW.created_by <> OLD.created_by THEN
        RAISE EXCEPTION 'Immutable report batch identity fields cannot change';
    END IF;
    IF OLD.status IN ('APPLIED', 'REJECTED', 'FAILED') AND NEW.status <> OLD.status THEN
        RAISE EXCEPTION 'Report batch % in terminal status % cannot transition to %', OLD.id, OLD.status, NEW.status;
    END IF;
    IF OLD.status IN ('APPLIED', 'PARTIAL_APPLIED') AND (
        NEW.total_rows <> OLD.total_rows
        OR NEW.valid_rows <> OLD.valid_rows
        OR NEW.failed_rows <> OLD.failed_rows
        OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
        OR NEW.applied_at IS DISTINCT FROM OLD.applied_at
        OR (OLD.status = 'APPLIED' AND NEW IS DISTINCT FROM OLD)
    ) THEN
        RAISE EXCEPTION 'Applied report batch % metrics and approval metadata are immutable', OLD.id;
    END IF;
    IF NEW.status IN ('APPLIED', 'PARTIAL_APPLIED') THEN
        IF NEW.valid_rows <= 0 OR (NEW.valid_rows + NEW.failed_rows) > NEW.total_rows THEN
            RAISE EXCEPTION 'Report batch % cannot mark % with valid_rows=%, failed_rows=%, total_rows=%',
                NEW.id, NEW.status, NEW.valid_rows, NEW.failed_rows, NEW.total_rows;
        END IF;
        IF NEW.approved_by IS NOT NULL AND NEW.requires_maker_checker AND NEW.approved_by = NEW.created_by THEN
            RAISE EXCEPTION 'Maker/checker violation: batch creator % cannot approve batch %', NEW.created_by, NEW.id;
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ci_manual_after_sales_evidence_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch public.commerce_integration_report_batches%ROWTYPE;
    v_pkg public.commerce_integration_packages%ROWTYPE;
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'commerce_integration_manual_after_sales_evidence cannot be deleted';
    END IF;
    SELECT * INTO v_batch FROM public.commerce_integration_report_batches WHERE id = NEW.batch_id;
    IF NOT FOUND
       OR v_batch.seller_id <> NEW.seller_id
       OR v_batch.facility_id <> NEW.facility_id
       OR v_batch.workflow_type <> 'CANCEL_NDR_RTO_RETURN_IMPORT' THEN
        RAISE EXCEPTION 'Manual after-sales batch % ownership or workflow mismatch', NEW.batch_id;
    END IF;
    IF NEW.package_id IS NOT NULL THEN
        SELECT * INTO v_pkg FROM public.commerce_integration_packages WHERE id = NEW.package_id;
        IF NOT FOUND
           OR v_pkg.seller_id <> NEW.seller_id
           OR v_pkg.facility_id <> NEW.facility_id
           OR v_pkg.package_code <> NEW.package_code THEN
            RAISE EXCEPTION 'Manual after-sales package % ownership or facility mismatch', NEW.package_id;
        END IF;
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.review_status <> 'PENDING_REVIEW' THEN
            RAISE EXCEPTION 'Manual after-sales evidence must start in PENDING_REVIEW';
        END IF;
        RETURN NEW;
    END IF;
    PERFORM pg_advisory_xact_lock(hashtext('ci_manual_after_sales:' || NEW.id::text));
    IF NEW.id <> OLD.id
       OR NEW.batch_id <> OLD.batch_id
       OR NEW.seller_id <> OLD.seller_id
       OR NEW.facility_id <> OLD.facility_id
       OR NEW.package_id IS DISTINCT FROM OLD.package_id
       OR NEW.package_code <> OLD.package_code
       OR NEW.event_type <> OLD.event_type
       OR NEW.source_timestamp <> OLD.source_timestamp THEN
        RAISE EXCEPTION 'Immutable manual after-sales evidence identity fields cannot change';
    END IF;
    IF NEW.reviewed_by IS NOT NULL AND NEW.reviewed_by = v_batch.created_by THEN
        RAISE EXCEPTION 'Maker/checker violation: batch creator % cannot review or approve own after-sales evidence', v_batch.created_by;
    END IF;
    IF OLD.review_status IN ('REJECTED', 'RESOLVED') THEN
        IF NEW IS DISTINCT FROM OLD THEN
            RAISE EXCEPTION 'Manual after-sales evidence % is immutable in terminal status %', OLD.id, OLD.review_status;
        END IF;
    END IF;
    IF OLD.review_status = 'APPROVED' THEN
        IF NEW.review_status = 'APPROVED' AND NEW IS DISTINCT FROM OLD THEN
            RAISE EXCEPTION 'Approved manual after-sales evidence % cannot be modified in same status', OLD.id;
        END IF;
        IF NEW.review_status NOT IN ('APPROVED', 'RESOLVED', 'REJECTED') THEN
            RAISE EXCEPTION 'Illegal manual after-sales transition % -> %', OLD.review_status, NEW.review_status;
        END IF;
        IF NEW.reason <> OLD.reason
           OR NEW.requires_support <> OLD.requires_support
           OR NEW.requires_finance <> OLD.requires_finance THEN
            RAISE EXCEPTION 'Approved manual after-sales evidence % payload fields are immutable', OLD.id;
        END IF;
    END IF;
    IF OLD.review_status = 'PENDING_REVIEW' AND NEW.review_status = 'RESOLVED' THEN
        RAISE EXCEPTION 'Approval bypass blocked: PENDING_REVIEW -> RESOLVED requires intermediate APPROVED state';
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ci_manual_settlement_records_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch public.commerce_integration_report_batches%ROWTYPE;
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'commerce_integration_manual_settlement_records cannot be deleted';
    END IF;
    SELECT * INTO v_batch FROM public.commerce_integration_report_batches WHERE id = NEW.batch_id;
    IF NOT FOUND
       OR v_batch.seller_id <> NEW.seller_id
       OR v_batch.facility_id <> NEW.facility_id
       OR v_batch.workflow_type <> 'BILLING_SETTLEMENT_IMPORT' THEN
        RAISE EXCEPTION 'Manual settlement batch % ownership or workflow mismatch', NEW.batch_id;
    END IF;
    IF NEW.order_item_id IS NOT NULL THEN
        IF NOT EXISTS (
            SELECT 1 FROM public.commerce_order_items oi
             WHERE oi.id = NEW.order_item_id AND oi.seller_id = NEW.seller_id
        ) THEN
            RAISE EXCEPTION 'Manual settlement order_item % does not belong to seller %', NEW.order_item_id, NEW.seller_id;
        END IF;
        IF EXISTS (
            SELECT 1
              FROM public.commerce_integration_package_items pi
              JOIN public.commerce_integration_packages p ON p.id = pi.package_id
             WHERE pi.order_item_id = NEW.order_item_id
        ) AND NOT EXISTS (
            SELECT 1
              FROM public.commerce_integration_package_items pi
              JOIN public.commerce_integration_packages p ON p.id = pi.package_id
             WHERE pi.order_item_id = NEW.order_item_id
               AND p.seller_id = NEW.seller_id
               AND p.facility_id = NEW.facility_id
        ) THEN
            RAISE EXCEPTION 'Manual settlement order_item % is allocated to a different facility than %',
                NEW.order_item_id, NEW.facility_id;
        END IF;
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.review_status <> 'RECONCILED_PENDING_PAYOUT' THEN
            RAISE EXCEPTION 'Manual settlement record must start in RECONCILED_PENDING_PAYOUT';
        END IF;
        RETURN NEW;
    END IF;
    PERFORM pg_advisory_xact_lock(hashtext('ci_manual_settlement:' || NEW.id::text));
    IF NEW.id <> OLD.id
       OR NEW.batch_id <> OLD.batch_id
       OR NEW.seller_id <> OLD.seller_id
       OR NEW.facility_id <> OLD.facility_id
       OR NEW.order_item_id IS DISTINCT FROM OLD.order_item_id
       OR NEW.sub_order_id <> OLD.sub_order_id
       OR NEW.gross_paise <> OLD.gross_paise
       OR NEW.shipping_charge_paise <> OLD.shipping_charge_paise
       OR NEW.commission_paise <> OLD.commission_paise
       OR NEW.approved_adjustment_paise <> OLD.approved_adjustment_paise
       OR NEW.net_payable_paise <> OLD.net_payable_paise THEN
        RAISE EXCEPTION 'Immutable manual settlement identity and monetary fields cannot change';
    END IF;
    IF NEW.reviewed_by IS NOT NULL AND NEW.reviewed_by = v_batch.created_by THEN
        RAISE EXCEPTION 'Maker/checker violation: batch creator % cannot review or approve own settlement record', v_batch.created_by;
    END IF;
    IF OLD.review_status = 'SETTLED' AND NEW IS DISTINCT FROM OLD THEN
        RAISE EXCEPTION 'Manual settlement record % is immutable in terminal SETTLED state', OLD.id;
    END IF;
    IF OLD.review_status = 'APPROVED_FOR_PAYOUT' THEN
        IF NEW.review_status = 'APPROVED_FOR_PAYOUT' AND NEW IS DISTINCT FROM OLD THEN
            RAISE EXCEPTION 'Approved manual settlement record % cannot be modified in same status', OLD.id;
        END IF;
        IF NEW.review_status NOT IN ('APPROVED_FOR_PAYOUT', 'SETTLED') THEN
            RAISE EXCEPTION 'Illegal manual settlement transition % -> %', OLD.review_status, NEW.review_status;
        END IF;
    END IF;
    IF (OLD.review_status = 'RECONCILED_PENDING_PAYOUT' AND NEW.review_status NOT IN ('RECONCILED_PENDING_PAYOUT', 'APPROVED_FOR_PAYOUT', 'DISPUTED'))
       OR (OLD.review_status = 'DISPUTED' AND NEW.review_status NOT IN ('DISPUTED', 'APPROVED_FOR_PAYOUT')) THEN
        RAISE EXCEPTION 'Illegal manual settlement transition % -> %', OLD.review_status, NEW.review_status;
    END IF;
    RETURN NEW;
END;
$$;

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

CREATE OR REPLACE FUNCTION public.fn_ci_manual_order_acks_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch public.commerce_integration_report_batches%ROWTYPE;
BEGIN
    IF TG_OP <> 'INSERT' THEN
        RAISE EXCEPTION 'commerce_integration_manual_order_acks is append-only';
    END IF;
    SELECT * INTO v_batch FROM public.commerce_integration_report_batches WHERE id = NEW.batch_id;
    IF NOT FOUND OR v_batch.seller_id <> NEW.seller_id OR v_batch.facility_id <> NEW.facility_id OR v_batch.workflow_type <> 'ORDER_ACK_IMPORT' THEN
        RAISE EXCEPTION 'Order ACK batch % ownership or workflow mismatch', NEW.batch_id;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_ci_manual_order_acks_guard ON public.commerce_integration_manual_order_acks;
CREATE TRIGGER trg_ci_manual_order_acks_guard
    BEFORE INSERT OR UPDATE OR DELETE ON public.commerce_integration_manual_order_acks
    FOR EACH ROW EXECUTE FUNCTION public.fn_ci_manual_order_acks_guard();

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

CREATE OR REPLACE FUNCTION public.fn_ci_manual_portal_evidence_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch public.commerce_integration_report_batches%ROWTYPE;
    v_exp public.commerce_integration_report_batches%ROWTYPE;
BEGIN
    IF TG_OP <> 'INSERT' THEN
        RAISE EXCEPTION 'commerce_integration_manual_portal_evidence is append-only';
    END IF;
    SELECT * INTO v_batch FROM public.commerce_integration_report_batches WHERE id = NEW.batch_id;
    IF NOT FOUND OR v_batch.seller_id <> NEW.seller_id OR v_batch.facility_id <> NEW.facility_id OR v_batch.workflow_type <> 'PARTNER_PORTAL_UPLOAD' THEN
        RAISE EXCEPTION 'Portal upload batch % ownership or workflow mismatch', NEW.batch_id;
    END IF;
    SELECT * INTO v_exp FROM public.commerce_integration_report_batches WHERE id = NEW.export_batch_id;
    IF NOT FOUND OR v_exp.seller_id <> NEW.seller_id OR v_exp.direction <> 'EXPORT' OR v_exp.status NOT IN ('APPLIED', 'PARTIAL_APPLIED') THEN
        RAISE EXCEPTION 'Referenced export batch % must be an applied seller EXPORT batch', NEW.export_batch_id;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_ci_manual_portal_evidence_guard ON public.commerce_integration_manual_portal_evidence;
CREATE TRIGGER trg_ci_manual_portal_evidence_guard
    BEFORE INSERT OR UPDATE OR DELETE ON public.commerce_integration_manual_portal_evidence
    FOR EACH ROW EXECUTE FUNCTION public.fn_ci_manual_portal_evidence_guard();

COMMIT;
