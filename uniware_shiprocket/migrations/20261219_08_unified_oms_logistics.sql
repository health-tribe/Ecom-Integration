-- H1 CANDIDATE ADDITIVE MIGRATION (VERIFIED ON DISPOSABLE PG17; DO NOT APPLY TO EXISTING HEALTH TRIBE DB WITHOUT EXPLICIT APPROVAL)
-- Canonical backend (bbb1b40 + RC4.1 workspace 20261219_07) occupies 20261219_01..05 and 20261219_07.
-- Target canonical landing filename: 20261219_08_unified_oms_logistics.sql (+ _down.sql).
-- Reuses canonical commerce_sellers, commerce_skus, commerce_seller_listings,
-- commerce_inventory_balances, commerce_inventory_reservations, commerce_inventory_ledger,
-- commerce_checkouts, commerce_orders, commerce_order_items, commerce_shipments,
-- commerce_order_returns, and commerce_integration_* M1-M4 tables.

BEGIN;

-- 0. Precondition check
DO $$
BEGIN
    IF to_regclass('public.commerce_sellers') IS NULL
       OR to_regclass('public.commerce_skus') IS NULL
       OR to_regclass('public.commerce_seller_listings') IS NULL
       OR to_regclass('public.commerce_inventory_balances') IS NULL
       OR to_regclass('public.commerce_inventory_reservations') IS NULL
       OR to_regclass('public.commerce_inventory_ledger') IS NULL
       OR to_regclass('public.commerce_checkouts') IS NULL
       OR to_regclass('public.commerce_orders') IS NULL
       OR to_regclass('public.commerce_order_items') IS NULL
       OR to_regclass('public.commerce_shipments') IS NULL
       OR to_regclass('public.commerce_order_returns') IS NULL
       OR to_regclass('public.commerce_integration_connections') IS NULL
       OR to_regclass('public.commerce_integration_operations') IS NULL
       OR to_regclass('public.commerce_integration_api_trail') IS NULL
       OR to_regclass('public.profiles') IS NULL THEN
        RAISE EXCEPTION 'Precondition failed: required canonical commerce/integration tables missing';
    END IF;
END $$;

ALTER TABLE public.commerce_checkouts
    ADD COLUMN IF NOT EXISTS unified_channel_plan_json jsonb NOT NULL DEFAULT '{}'::jsonb;

-- 1. Extend commerce_integration_connections for OMS + LOGISTICS & shared central accounts
ALTER TABLE public.commerce_integration_connections
    DROP CONSTRAINT IF EXISTS chk_ci_connections_provider;
ALTER TABLE public.commerce_integration_connections
    ADD CONSTRAINT chk_ci_connections_provider
    CHECK (provider IN ('SHOPIFY', 'UNIWARE', 'SHIPROCKET', 'HEALTH_TRIBE'));

ALTER TABLE public.commerce_integration_connections
    ADD COLUMN IF NOT EXISTS domain_role text NOT NULL DEFAULT 'OMS',
    ADD COLUMN IF NOT EXISTS shared_account boolean NOT NULL DEFAULT false;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public.commerce_integration_connections'::regclass
          AND conname = 'chk_ci_connections_domain_role'
    ) THEN
        ALTER TABLE public.commerce_integration_connections
            ADD CONSTRAINT chk_ci_connections_domain_role
            CHECK (domain_role IN ('OMS', 'LOGISTICS'));
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public.commerce_integration_connections'::regclass
          AND conname = 'chk_ci_connections_shared_logistics_only'
    ) THEN
        ALTER TABLE public.commerce_integration_connections
            ADD CONSTRAINT chk_ci_connections_shared_logistics_only
            CHECK (shared_account = false OR domain_role = 'LOGISTICS');
    END IF;
END $$;

DROP INDEX IF EXISTS public.uq_ci_connections_one_active_per_seller;
CREATE UNIQUE INDEX IF NOT EXISTS uq_ci_connections_one_active_per_seller_role
    ON public.commerce_integration_connections (seller_id, domain_role)
    WHERE status = 'ACTIVE';

-- 2. Extend commerce_integration_operations and commerce_integration_api_trail for SHIPROCKET
ALTER TABLE public.commerce_integration_operations
    DROP CONSTRAINT IF EXISTS chk_ci_operations_provider;
ALTER TABLE public.commerce_integration_operations
    ADD CONSTRAINT chk_ci_operations_provider
    CHECK (provider IN ('SHOPIFY', 'UNIWARE', 'SHIPROCKET'));

ALTER TABLE public.commerce_integration_operations
    DROP CONSTRAINT IF EXISTS chk_ci_operations_type;
ALTER TABLE public.commerce_integration_operations
    ADD CONSTRAINT chk_ci_operations_type
    CHECK (operation_type IN (
        'CREATE_ORDER', 'CANCEL_ORDER', 'CREATE_REFUND', 'CREATE_RETURN',
        'CREATE_FORWARD', 'CREATE_REVERSE', 'ALLOCATE_AWB', 'LABEL',
        'PICKUP', 'MANIFEST', 'CANCEL_ORDER_SUBMISSION', 'CANCEL_SHIPMENT_SUBMISSION',
        'PRINT_INVOICE', 'NDR_ACTION'
    ));

ALTER TABLE public.commerce_integration_api_trail
    DROP CONSTRAINT IF EXISTS chk_ci_api_trail_provider;
ALTER TABLE public.commerce_integration_api_trail
    ADD CONSTRAINT chk_ci_api_trail_provider
    CHECK (provider IN ('SHOPIFY', 'UNIWARE', 'SHIPROCKET', 'INTERNAL'));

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

-- 3. Connection Capabilities & Fulfilment Mode Configuration
CREATE TABLE IF NOT EXISTS public.commerce_integration_connection_capabilities (
    connection_id uuid PRIMARY KEY,
    seller_id uuid NOT NULL,
    fulfilment_model text NOT NULL DEFAULT 'HEALTH_TRIBE_LOGISTICS',
    catalogue_enabled boolean NOT NULL DEFAULT true,
    inventory_enabled boolean NOT NULL DEFAULT true,
    orders_enabled boolean NOT NULL DEFAULT true,
    shipping_enabled boolean NOT NULL DEFAULT false,
    third_party_shipping boolean NOT NULL DEFAULT false,
    cod_enabled boolean NOT NULL DEFAULT false,
    split_across_warehouses boolean NOT NULL DEFAULT false,
    generation bigint NOT NULL DEFAULT 1,
    updated_by uuid NULL REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT fk_ci_cap_connection
        FOREIGN KEY (connection_id, seller_id)
        REFERENCES public.commerce_integration_connections(id, seller_id)
        ON DELETE RESTRICT,
    CONSTRAINT chk_ci_cap_fulfilment_model
        CHECK (fulfilment_model IN ('HEALTH_TRIBE_LOGISTICS', 'BRAND_MANAGED_LOGISTICS', 'THIRD_PARTY_LOGISTICS')),
    CONSTRAINT chk_ci_cap_generation_pos CHECK (generation >= 1)
);

CREATE OR REPLACE FUNCTION public.fn_ci_connection_capabilities_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'commerce_integration_connection_capabilities cannot be deleted';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtext('ci_conn_cap:' || NEW.connection_id::text));
    IF NEW.connection_id <> OLD.connection_id OR NEW.seller_id <> OLD.seller_id THEN
        RAISE EXCEPTION 'Immutable connection_capabilities identity cannot change';
    END IF;
    IF NEW.generation <= OLD.generation THEN
        RAISE EXCEPTION 'Stale connection_capabilities generation: expected > %, got %', OLD.generation, NEW.generation;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_ci_connection_capabilities_guard ON public.commerce_integration_connection_capabilities;
CREATE TRIGGER trg_ci_connection_capabilities_guard
    BEFORE UPDATE OR DELETE ON public.commerce_integration_connection_capabilities
    FOR EACH ROW EXECUTE FUNCTION public.fn_ci_connection_capabilities_guard();

-- 4. Warehouse & Pickup Location Routing Configuration (with cross-partner, canonical mapping & CAS triggers)
-- External warehouse codes live solely in public.commerce_integration_mappings (kind='WAREHOUSE') to avoid dual sources of truth.
CREATE TABLE IF NOT EXISTS public.commerce_integration_warehouse_routes (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    seller_id uuid NOT NULL REFERENCES public.commerce_sellers(id) ON DELETE RESTRICT,
    facility_id text NOT NULL,
    oms_connection_id uuid NOT NULL,
    warehouse_mapping_id uuid NULL REFERENCES public.commerce_integration_mappings(id) ON DELETE RESTRICT,
    logistics_connection_id uuid NULL REFERENCES public.commerce_integration_connections(id) ON DELETE RESTRICT,
    pickup_location text NOT NULL,
    pickup_pincode char(6) NOT NULL,
    approved_pickup_id bigint NULL,
    approved_courier_ids jsonb NOT NULL DEFAULT '[]'::jsonb,
    serviceability_mode text NOT NULL DEFAULT 'UNCONFIGURED'
        CHECK (serviceability_mode IN ('UNCONFIGURED', 'ALLOWLIST', 'UNRESTRICTED_VERIFIED', 'PROVIDER_VERIFIED')),
    serviceable_pincodes jsonb NULL,
    serviceability_verified_at timestamptz NULL,
    serviceability_source text NULL,
    priority integer NOT NULL DEFAULT 0,
    cod_enabled boolean NOT NULL DEFAULT false,
    active boolean NOT NULL DEFAULT true,
    generation bigint NOT NULL DEFAULT 1,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT fk_ci_wh_oms_conn
        FOREIGN KEY (oms_connection_id, seller_id)
        REFERENCES public.commerce_integration_connections(id, seller_id)
        ON DELETE RESTRICT,
    CONSTRAINT chk_ci_wh_facility_nonblank CHECK (char_length(btrim(facility_id)) BETWEEN 1 AND 100),
    CONSTRAINT chk_ci_wh_pickup_nonblank CHECK (char_length(btrim(pickup_location)) BETWEEN 1 AND 100),
    CONSTRAINT chk_ci_wh_pincode CHECK (pickup_pincode ~ '^[1-9][0-9]{5}$'),
    CONSTRAINT chk_ci_wh_pickup_id_pos CHECK (approved_pickup_id IS NULL OR approved_pickup_id >= 1),
    CONSTRAINT chk_ci_wh_pickup_id_requires_logistics CHECK (approved_pickup_id IS NULL OR logistics_connection_id IS NOT NULL),
    CONSTRAINT chk_ci_wh_generation_pos CHECK (generation >= 1),
    CONSTRAINT chk_ci_wh_couriers_array CHECK (jsonb_typeof(approved_courier_ids) = 'array'),
    CONSTRAINT chk_ci_wh_serviceable_pins_array CHECK (serviceable_pincodes IS NULL OR jsonb_typeof(serviceable_pincodes) = 'array'),
    CONSTRAINT chk_ci_wh_serviceability_allowlist CHECK (
        serviceability_mode NOT IN ('ALLOWLIST', 'PROVIDER_VERIFIED')
        OR (serviceable_pincodes IS NOT NULL AND jsonb_typeof(serviceable_pincodes) = 'array' AND jsonb_array_length(serviceable_pincodes) > 0)
    ),
    CONSTRAINT chk_ci_wh_serviceability_provider_conn CHECK (
        serviceability_mode <> 'PROVIDER_VERIFIED'
        OR logistics_connection_id IS NOT NULL
    ),
    CONSTRAINT chk_ci_wh_serviceability_verified CHECK (
        serviceability_mode NOT IN ('UNRESTRICTED_VERIFIED', 'PROVIDER_VERIFIED')
        OR (serviceability_verified_at IS NOT NULL AND serviceability_source IS NOT NULL AND char_length(btrim(serviceability_source)) >= 1)
    )
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_ci_wh_active_seller_facility
    ON public.commerce_integration_warehouse_routes (seller_id, facility_id)
    WHERE active = true;

CREATE OR REPLACE FUNCTION public.fn_ci_check_logistics_connection_access(
    p_seller_id uuid,
    p_oms_connection_id uuid,
    p_logistics_connection_id uuid
) RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
    IF p_oms_connection_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.commerce_integration_connections c
         WHERE c.id = p_oms_connection_id AND c.seller_id = p_seller_id AND c.domain_role = 'OMS'
    ) THEN
        RAISE EXCEPTION 'OMS connection % does not belong to seller % with domain_role=OMS',
            p_oms_connection_id, p_seller_id;
    END IF;
    IF p_logistics_connection_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.commerce_integration_connections c
         WHERE c.id = p_logistics_connection_id
           AND c.domain_role = 'LOGISTICS'
           AND (c.seller_id = p_seller_id OR c.shared_account = true)
    ) THEN
        RAISE EXCEPTION 'Logistics connection % is not authorized for seller %',
            p_logistics_connection_id, p_seller_id;
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ci_warehouse_routes_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM pg_advisory_xact_lock(hashtext('ci_wh_route:' || NEW.seller_id::text || ':' || NEW.facility_id));
    PERFORM public.fn_ci_check_logistics_connection_access(
        NEW.seller_id, NEW.oms_connection_id, NEW.logistics_connection_id
    );
    IF NEW.warehouse_mapping_id IS NOT NULL AND NOT EXISTS (
        SELECT 1
          FROM public.commerce_integration_mappings m
         WHERE m.id = NEW.warehouse_mapping_id
           AND m.seller_id = NEW.seller_id
           AND m.connection_id = NEW.oms_connection_id
           AND m.kind = 'WAREHOUSE'
           AND m.canonical_warehouse_id = NEW.facility_id
           AND m.active = true
    ) THEN
        RAISE EXCEPTION 'warehouse_mapping_id % must be an active WAREHOUSE mapping for seller %, connection %, facility %',
            NEW.warehouse_mapping_id, NEW.seller_id, NEW.oms_connection_id, NEW.facility_id;
    END IF;
    IF TG_OP = 'UPDATE' THEN
        IF NEW.id <> OLD.id OR NEW.seller_id <> OLD.seller_id OR NEW.facility_id <> OLD.facility_id THEN
            RAISE EXCEPTION 'Immutable warehouse route identity cannot change';
        END IF;
        IF NEW.generation <= OLD.generation THEN
            RAISE EXCEPTION 'Stale warehouse route generation: expected > %, got %', OLD.generation, NEW.generation;
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_ci_warehouse_routes_guard ON public.commerce_integration_warehouse_routes;
CREATE TRIGGER trg_ci_warehouse_routes_guard
    BEFORE INSERT OR UPDATE ON public.commerce_integration_warehouse_routes
    FOR EACH ROW EXECUTE FUNCTION public.fn_ci_warehouse_routes_guard();

-- 5. Per-(Seller, Facility, SKU) Single-Authority Capability Routing
CREATE TABLE IF NOT EXISTS public.commerce_integration_routing_authorities (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    seller_id uuid NOT NULL REFERENCES public.commerce_sellers(id) ON DELETE RESTRICT,
    facility_id text NOT NULL,
    sku_id uuid NOT NULL REFERENCES public.commerce_skus(id) ON DELETE RESTRICT,
    catalogue_connection_id uuid NOT NULL,
    inventory_connection_id uuid NOT NULL,
    orders_connection_id uuid NOT NULL,
    shipping_connection_id uuid NULL REFERENCES public.commerce_integration_connections(id) ON DELETE RESTRICT,
    active boolean NOT NULL DEFAULT true,
    generation bigint NOT NULL DEFAULT 1,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT fk_ci_ra_cat FOREIGN KEY (catalogue_connection_id, seller_id)
        REFERENCES public.commerce_integration_connections(id, seller_id) ON DELETE RESTRICT,
    CONSTRAINT fk_ci_ra_inv FOREIGN KEY (inventory_connection_id, seller_id)
        REFERENCES public.commerce_integration_connections(id, seller_id) ON DELETE RESTRICT,
    CONSTRAINT fk_ci_ra_ord FOREIGN KEY (orders_connection_id, seller_id)
        REFERENCES public.commerce_integration_connections(id, seller_id) ON DELETE RESTRICT,
    CONSTRAINT chk_ci_ra_facility_nonblank CHECK (char_length(btrim(facility_id)) BETWEEN 1 AND 100)
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_ci_ra_active_pool
    ON public.commerce_integration_routing_authorities (seller_id, facility_id, sku_id)
    WHERE active = true;

CREATE OR REPLACE FUNCTION public.fn_ci_routing_authorities_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM public.fn_ci_check_logistics_connection_access(
        NEW.seller_id, NEW.orders_connection_id, NEW.shipping_connection_id
    );
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_ci_routing_authorities_guard ON public.commerce_integration_routing_authorities;
CREATE TRIGGER trg_ci_routing_authorities_guard
    BEFORE INSERT OR UPDATE ON public.commerce_integration_routing_authorities
    FOR EACH ROW EXECUTE FUNCTION public.fn_ci_routing_authorities_guard();

-- 6. Multi-Package Fulfilment Packages & Strict Ownership / Allocation Guards (RV-03, RV-06)
CREATE TABLE IF NOT EXISTS public.commerce_integration_packages (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    seller_id uuid NOT NULL REFERENCES public.commerce_sellers(id) ON DELETE RESTRICT,
    order_id uuid NOT NULL REFERENCES public.commerce_orders(id) ON DELETE RESTRICT,
    canonical_shipment_id uuid NULL REFERENCES public.commerce_shipments(id) ON DELETE RESTRICT,
    canonical_return_id uuid NULL REFERENCES public.commerce_order_returns(id) ON DELETE RESTRICT,
    package_code text NOT NULL,
    direction text NOT NULL DEFAULT 'FORWARD',
    facility_id text NOT NULL,
    oms_connection_id uuid NOT NULL,
    logistics_connection_id uuid NULL REFERENCES public.commerce_integration_connections(id) ON DELETE RESTRICT,
    route_generation bigint NOT NULL,
    plan_hash char(64) NOT NULL,
    external_order_id bigint NULL,
    external_shipment_id bigint NULL,
    awb text NULL,
    awb_assigned boolean NOT NULL DEFAULT false,
    courier_id integer NULL,
    courier_name text NULL,
    label_storage_key text NULL,
    label_sha256 char(64) NULL,
    label_ready boolean NOT NULL DEFAULT false,
    pickup_approved boolean NOT NULL DEFAULT false,
    pickup_approved_by uuid NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
    pickup_approved_at timestamptz NULL,
    pickup_approval_remarks text NULL,
    pickup_requested boolean NOT NULL DEFAULT false,
    manifest_storage_key text NULL,
    manifest_sha256 char(64) NULL,
    manifest_ready boolean NOT NULL DEFAULT false,
    invoice_storage_key text NULL,
    invoice_sha256 char(64) NULL,
    package_status text NOT NULL DEFAULT 'CREATED',
    last_source_ts timestamptz NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT fk_ci_pkg_oms_conn FOREIGN KEY (oms_connection_id, seller_id)
        REFERENCES public.commerce_integration_connections(id, seller_id) ON DELETE RESTRICT,
    CONSTRAINT uq_ci_packages_seller_code UNIQUE (seller_id, package_code),
    CONSTRAINT uq_ci_packages_id_seller_log UNIQUE (id, seller_id, logistics_connection_id),
    CONSTRAINT chk_ci_packages_direction CHECK (direction IN ('FORWARD', 'REVERSE')),
    CONSTRAINT chk_ci_packages_reverse_needs_return CHECK (direction <> 'REVERSE' OR canonical_return_id IS NOT NULL),
    CONSTRAINT chk_ci_packages_label_ready_requires_pdf CHECK (
        label_ready = false OR (awb IS NOT NULL AND label_storage_key IS NOT NULL AND label_sha256 IS NOT NULL)
    ),
    CONSTRAINT chk_ci_packages_pickup_requires_label CHECK (pickup_requested = false OR (pickup_approved = true AND label_ready = true)),
    CONSTRAINT chk_ci_packages_pickup_approval_audit CHECK (
        pickup_approved = false OR (pickup_approved_by IS NOT NULL AND pickup_approved_at IS NOT NULL)
    ),
    CONSTRAINT chk_ci_packages_manifest_ready_requires_file CHECK (
        manifest_ready = false OR (manifest_storage_key IS NOT NULL AND manifest_sha256 IS NOT NULL)
    )
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_ci_packages_logistics_awb
    ON public.commerce_integration_packages (logistics_connection_id, awb)
    WHERE awb IS NOT NULL AND logistics_connection_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.fn_ci_packages_ownership_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM public.fn_ci_check_logistics_connection_access(
        NEW.seller_id, NEW.oms_connection_id, NEW.logistics_connection_id
    );
    IF NEW.canonical_shipment_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.commerce_shipments s
         WHERE s.id = NEW.canonical_shipment_id AND s.order_id = NEW.order_id AND s.seller_id = NEW.seller_id
    ) THEN
        RAISE EXCEPTION 'canonical_shipment_id % does not belong to order % and seller %',
            NEW.canonical_shipment_id, NEW.order_id, NEW.seller_id;
    END IF;
    IF NEW.canonical_return_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.commerce_order_returns rt
         WHERE rt.id = NEW.canonical_return_id AND rt.order_id = NEW.order_id AND rt.seller_id = NEW.seller_id
    ) THEN
        RAISE EXCEPTION 'canonical_return_id % does not belong to order % and seller %',
            NEW.canonical_return_id, NEW.order_id, NEW.seller_id;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_ci_packages_ownership_guard ON public.commerce_integration_packages;
CREATE TRIGGER trg_ci_packages_ownership_guard
    BEFORE INSERT OR UPDATE ON public.commerce_integration_packages
    FOR EACH ROW EXECUTE FUNCTION public.fn_ci_packages_ownership_guard();

CREATE TABLE IF NOT EXISTS public.commerce_integration_package_items (
    package_id uuid NOT NULL REFERENCES public.commerce_integration_packages(id) ON DELETE CASCADE,
    order_item_id uuid NOT NULL REFERENCES public.commerce_order_items(id) ON DELETE RESTRICT,
    quantity integer NOT NULL CHECK (quantity > 0),
    PRIMARY KEY (package_id, order_item_id)
);

CREATE OR REPLACE FUNCTION public.fn_ci_package_items_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_pkg public.commerce_integration_packages%ROWTYPE;
    v_item_qty integer;
    v_allocated integer;
BEGIN
    SELECT * INTO v_pkg FROM public.commerce_integration_packages WHERE id = NEW.package_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Package % not found', NEW.package_id;
    END IF;
    SELECT quantity INTO v_item_qty
      FROM public.commerce_order_items oi
     WHERE oi.id = NEW.order_item_id
       AND oi.order_id = v_pkg.order_id
       AND oi.seller_id = v_pkg.seller_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Order item % does not belong to package order % and seller %',
            NEW.order_item_id, v_pkg.order_id, v_pkg.seller_id;
    END IF;
    PERFORM pg_advisory_xact_lock(hashtext('ci_pkg_alloc:' || v_pkg.order_id::text || ':' || v_pkg.direction));
    SELECT COALESCE(SUM(pi.quantity), 0) INTO v_allocated
      FROM public.commerce_integration_package_items pi
      JOIN public.commerce_integration_packages p ON p.id = pi.package_id
     WHERE p.order_id = v_pkg.order_id
       AND p.direction = v_pkg.direction
       AND pi.order_item_id = NEW.order_item_id
       AND pi.package_id <> NEW.package_id;
    IF v_allocated + NEW.quantity > v_item_qty THEN
        RAISE EXCEPTION 'Package quantity over-allocation for item %: % + % > %',
            NEW.order_item_id, v_allocated, NEW.quantity, v_item_qty;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_ci_package_items_guard ON public.commerce_integration_package_items;
CREATE TRIGGER trg_ci_package_items_guard
    BEFORE INSERT OR UPDATE ON public.commerce_integration_package_items
    FOR EACH ROW EXECUTE FUNCTION public.fn_ci_package_items_guard();

-- 7. Durable Logistics Webhook, Unmapped Quarantine & Uniware Observation Inboxes (RV-10)
CREATE TABLE IF NOT EXISTS public.commerce_integration_logistics_webhooks (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    provider text NOT NULL DEFAULT 'SHIPROCKET',
    logistics_connection_id uuid NOT NULL REFERENCES public.commerce_integration_connections(id) ON DELETE RESTRICT,
    seller_id uuid NOT NULL REFERENCES public.commerce_sellers(id) ON DELETE RESTRICT,
    package_id uuid NOT NULL,
    awb text NOT NULL,
    shipment_status_id integer NOT NULL,
    normalized_status text NOT NULL,
    source_timestamp timestamptz NULL,
    event_hash char(64) NOT NULL,
    state text NOT NULL DEFAULT 'PENDING',
    attempt_count integer NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
    lease_owner text NULL,
    lease_until timestamptz NULL,
    next_attempt_at timestamptz NOT NULL DEFAULT now(),
    last_error text NULL,
    requires_support_review boolean NOT NULL DEFAULT false,
    requires_finance_review boolean NOT NULL DEFAULT false,
    received_at timestamptz NOT NULL DEFAULT now(),
    processed_at timestamptz NULL,
    CONSTRAINT fk_ci_log_wh_package FOREIGN KEY (package_id, seller_id, logistics_connection_id)
        REFERENCES public.commerce_integration_packages(id, seller_id, logistics_connection_id) ON DELETE RESTRICT,
    CONSTRAINT uq_ci_log_wh_dedupe UNIQUE (logistics_connection_id, awb, event_hash),
    CONSTRAINT chk_ci_log_wh_state CHECK (state IN ('PENDING', 'PROCESSED', 'STALE_IGNORED', 'CONFLICT_REVIEW', 'MANUAL_REVIEW', 'DEAD_LETTER')),
    CONSTRAINT chk_ci_log_wh_lease_pair CHECK ((lease_owner IS NULL) = (lease_until IS NULL))
);

CREATE TABLE IF NOT EXISTS public.commerce_integration_unmapped_webhooks (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    logistics_connection_id uuid NOT NULL REFERENCES public.commerce_integration_connections(id) ON DELETE RESTRICT,
    awb text NOT NULL,
    shipment_status_id integer NOT NULL,
    normalized_status text NOT NULL,
    source_timestamp timestamptz NULL,
    event_hash char(64) NOT NULL,
    state text NOT NULL DEFAULT 'UNMAPPED_AWB',
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    resolved_seller_id uuid NULL REFERENCES public.commerce_sellers(id) ON DELETE RESTRICT,
    resolved_package_id uuid NULL REFERENCES public.commerce_integration_packages(id) ON DELETE RESTRICT,
    resolved_by uuid NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
    resolved_at timestamptz NULL,
    resolution_remarks text NULL,
    received_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT uq_ci_unmapped_wh_dedupe UNIQUE (logistics_connection_id, awb, event_hash),
    CONSTRAINT chk_ci_unmapped_wh_state CHECK (state IN ('UNMAPPED_AWB', 'PROMOTED', 'DISMISSED')),
    CONSTRAINT chk_ci_unmapped_wh_promoted_refs CHECK (
        state <> 'PROMOTED'
        OR (resolved_seller_id IS NOT NULL AND resolved_package_id IS NOT NULL AND resolved_by IS NOT NULL AND resolved_at IS NOT NULL)
    ),
    CONSTRAINT chk_ci_unmapped_wh_dismissed_refs CHECK (
        state <> 'DISMISSED'
        OR (resolved_by IS NOT NULL AND resolved_at IS NOT NULL)
    )
);

CREATE OR REPLACE FUNCTION public.fn_ci_unmapped_webhooks_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'commerce_integration_unmapped_webhooks cannot be deleted';
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.state <> 'UNMAPPED_AWB' OR NEW.version <> 1 THEN
            RAISE EXCEPTION 'New unmapped webhook must start in UNMAPPED_AWB state at version 1';
        END IF;
        RETURN NEW;
    END IF;
    PERFORM pg_advisory_xact_lock(hashtext('ci_unmapped_wh:' || NEW.id::text));
    IF NEW.id <> OLD.id
       OR NEW.logistics_connection_id <> OLD.logistics_connection_id
       OR NEW.awb <> OLD.awb
       OR NEW.event_hash <> OLD.event_hash THEN
        RAISE EXCEPTION 'Immutable unmapped webhook identity cannot change';
    END IF;
    IF OLD.state <> 'UNMAPPED_AWB' THEN
        RAISE EXCEPTION 'Resolved unmapped webhook % in terminal state % cannot change', OLD.id, OLD.state;
    END IF;
    IF NEW.version <= OLD.version THEN
        RAISE EXCEPTION 'Stale unmapped webhook version: expected > %, got %', OLD.version, NEW.version;
    END IF;
    IF NEW.state = 'PROMOTED' AND NOT EXISTS (
        SELECT 1
          FROM public.commerce_integration_packages p
         WHERE p.id = NEW.resolved_package_id
           AND p.seller_id = NEW.resolved_seller_id
           AND p.logistics_connection_id = NEW.logistics_connection_id
           AND p.awb = NEW.awb
    ) THEN
        RAISE EXCEPTION 'Promoted unmapped webhook package % does not match seller %, connection %, AWB %',
            NEW.resolved_package_id, NEW.resolved_seller_id, NEW.logistics_connection_id, NEW.awb;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_ci_unmapped_webhooks_guard ON public.commerce_integration_unmapped_webhooks;
CREATE TRIGGER trg_ci_unmapped_webhooks_guard
    BEFORE INSERT OR UPDATE OR DELETE ON public.commerce_integration_unmapped_webhooks
    FOR EACH ROW EXECUTE FUNCTION public.fn_ci_unmapped_webhooks_guard();

CREATE TABLE IF NOT EXISTS public.commerce_integration_uniware_inbox (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    connection_id uuid NOT NULL,
    seller_id uuid NOT NULL,
    kind text NOT NULL,
    payload_hash char(64) NOT NULL,
    payload jsonb NOT NULL,
    state text NOT NULL DEFAULT 'RECONCILE_REQUIRED',
    attempt_count integer NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
    lease_owner text NULL,
    lease_until timestamptz NULL,
    next_attempt_at timestamptz NOT NULL DEFAULT now(),
    last_error text NULL,
    received_at timestamptz NOT NULL DEFAULT now(),
    processed_at timestamptz NULL,
    CONSTRAINT fk_ci_uc_inbox_conn FOREIGN KEY (connection_id, seller_id)
        REFERENCES public.commerce_integration_connections(id, seller_id) ON DELETE RESTRICT,
    CONSTRAINT chk_ci_uc_inbox_kind CHECK (kind IN ('INVENTORY_ABSOLUTE_OBSERVATION', 'CANCEL', 'DISPATCH', 'PACKAGE')),
    CONSTRAINT chk_ci_uc_inbox_state CHECK (state IN ('RECONCILE_REQUIRED', 'PROCESSED', 'STALE_IGNORED', 'CONFLICT_REVIEW', 'MANUAL_REVIEW', 'DEAD_LETTER')),
    CONSTRAINT chk_ci_uc_inbox_lease_pair CHECK ((lease_owner IS NULL) = (lease_until IS NULL))
);

-- 8. Versioned Commercial Policies, Product Overrides & Immutable Order Snapshots (RV-09, RV-22)
CREATE TABLE IF NOT EXISTS public.commerce_integration_commercial_policies (
    seller_id uuid PRIMARY KEY REFERENCES public.commerce_sellers(id) ON DELETE RESTRICT,
    policy_version bigint NOT NULL DEFAULT 1 CHECK (policy_version >= 1),
    commission_basis text NOT NULL DEFAULT 'ACTIVE_SELLING_PRICE_AFTER_DISCOUNT'
        CHECK (commission_basis IN ('ACTIVE_SELLING_PRICE_AFTER_DISCOUNT', 'MRP', 'BASE_PRICE')),
    commission_bps integer NOT NULL DEFAULT 0 CHECK (commission_bps BETWEEN 0 AND 10000),
    tax_allocation text NOT NULL DEFAULT 'GST_INCLUSIVE_SELLER'
        CHECK (tax_allocation IN ('GST_INCLUSIVE_SELLER', 'GST_EXCLUSIVE_PLATFORM')),
    discount_allocation text NOT NULL DEFAULT 'BRAND_FUNDED'
        CHECK (discount_allocation IN ('BRAND_FUNDED', 'HEALTH_TRIBE_FUNDED', 'SHARED')),
    shipping_payer text NOT NULL DEFAULT 'CUSTOMER' CHECK (shipping_payer IN ('CUSTOMER', 'BRAND', 'HEALTH_TRIBE', 'SPLIT')),
    reverse_shipping_payer text NOT NULL DEFAULT 'BRAND' CHECK (reverse_shipping_payer IN ('CUSTOMER', 'BRAND', 'HEALTH_TRIBE')),
    rto_charge_payer text NOT NULL DEFAULT 'BRAND' CHECK (rto_charge_payer IN ('BRAND', 'HEALTH_TRIBE')),
    return_eligible boolean NOT NULL DEFAULT true,
    return_window_days integer NOT NULL DEFAULT 7 CHECK (return_window_days BETWEEN 0 AND 90),
    free_shipping_threshold_paise bigint NULL CHECK (free_shipping_threshold_paise IS NULL OR free_shipping_threshold_paise >= 0),
    settlement_cycle_days integer NOT NULL DEFAULT 7 CHECK (settlement_cycle_days BETWEEN 1 AND 90),
    approval_status text NOT NULL DEFAULT 'DRAFT'
        CHECK (approval_status IN ('DRAFT', 'PENDING_APPROVAL', 'APPROVED', 'REJECTED')),
    created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
    updated_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
    approved_by uuid NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
    approved_at timestamptz NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT chk_ci_comm_pol_approved_has_approver
        CHECK (approval_status <> 'APPROVED' OR (approved_by IS NOT NULL AND approved_at IS NOT NULL))
);

CREATE OR REPLACE FUNCTION public.fn_ci_commercial_policy_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.approval_status = 'APPROVED' AND NEW.approved_by = NEW.created_by THEN
            RAISE EXCEPTION 'Commercial policy approval requires approved_by <> created_by';
        END IF;
        RETURN NEW;
    END IF;
    IF NEW.seller_id <> OLD.seller_id OR NEW.created_by <> OLD.created_by THEN
        RAISE EXCEPTION 'Immutable commercial policy ownership fields cannot change';
    END IF;
    IF (
        NEW.commission_basis <> OLD.commission_basis
        OR NEW.commission_bps <> OLD.commission_bps
        OR NEW.tax_allocation <> OLD.tax_allocation
        OR NEW.discount_allocation <> OLD.discount_allocation
        OR NEW.shipping_payer <> OLD.shipping_payer
        OR NEW.reverse_shipping_payer <> OLD.reverse_shipping_payer
        OR NEW.rto_charge_payer <> OLD.rto_charge_payer
        OR NEW.return_eligible <> OLD.return_eligible
        OR NEW.return_window_days <> OLD.return_window_days
        OR NEW.free_shipping_threshold_paise IS DISTINCT FROM OLD.free_shipping_threshold_paise
        OR NEW.settlement_cycle_days <> OLD.settlement_cycle_days
    ) AND NEW.policy_version <= OLD.policy_version THEN
        RAISE EXCEPTION 'Commercial policy changes must increment policy_version';
    END IF;
    IF NEW.approval_status = 'APPROVED' AND NEW.approved_by = NEW.updated_by THEN
        RAISE EXCEPTION 'Commercial policy approval requires independent approver (approved_by <> updated_by)';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_ci_commercial_policy_guard ON public.commerce_integration_commercial_policies;
CREATE TRIGGER trg_ci_commercial_policy_guard
    BEFORE INSERT OR UPDATE ON public.commerce_integration_commercial_policies
    FOR EACH ROW EXECUTE FUNCTION public.fn_ci_commercial_policy_guard();

CREATE TABLE IF NOT EXISTS public.commerce_integration_product_policy_overrides (
    seller_id uuid NOT NULL REFERENCES public.commerce_sellers(id) ON DELETE RESTRICT,
    sku_id uuid NOT NULL REFERENCES public.commerce_skus(id) ON DELETE RESTRICT,
    override_version bigint NOT NULL DEFAULT 1 CHECK (override_version >= 1),
    commission_bps integer NULL CHECK (commission_bps IS NULL OR commission_bps BETWEEN 0 AND 10000),
    return_eligible boolean NULL,
    return_window_days integer NULL CHECK (return_window_days IS NULL OR return_window_days BETWEEN 0 AND 90),
    shipping_payer text NULL CHECK (shipping_payer IS NULL OR shipping_payer IN ('CUSTOMER', 'BRAND', 'HEALTH_TRIBE', 'SPLIT')),
    approval_status text NOT NULL DEFAULT 'DRAFT'
        CHECK (approval_status IN ('DRAFT', 'PENDING_APPROVAL', 'APPROVED', 'REJECTED')),
    created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
    updated_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
    approved_by uuid NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
    approved_at timestamptz NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (seller_id, sku_id),
    CONSTRAINT chk_ci_prod_ov_approved_has_approver
        CHECK (approval_status <> 'APPROVED' OR (approved_by IS NOT NULL AND approved_at IS NOT NULL))
);

CREATE OR REPLACE FUNCTION public.fn_ci_product_override_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.approval_status = 'APPROVED' AND NEW.approved_by = NEW.created_by THEN
            RAISE EXCEPTION 'Product policy override approval requires approved_by <> created_by';
        END IF;
        RETURN NEW;
    END IF;
    IF NEW.seller_id <> OLD.seller_id OR NEW.sku_id <> OLD.sku_id OR NEW.created_by <> OLD.created_by THEN
        RAISE EXCEPTION 'Immutable product override ownership fields cannot change';
    END IF;
    IF (
        NEW.commission_bps IS DISTINCT FROM OLD.commission_bps
        OR NEW.return_eligible IS DISTINCT FROM OLD.return_eligible
        OR NEW.return_window_days IS DISTINCT FROM OLD.return_window_days
        OR NEW.shipping_payer IS DISTINCT FROM OLD.shipping_payer
    ) AND NEW.override_version <= OLD.override_version THEN
        RAISE EXCEPTION 'Product policy override changes must increment override_version';
    END IF;
    IF NEW.approval_status = 'APPROVED' AND NEW.approved_by = NEW.updated_by THEN
        RAISE EXCEPTION 'Product policy override approval requires independent approver';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_ci_product_override_guard ON public.commerce_integration_product_policy_overrides;
CREATE TRIGGER trg_ci_product_override_guard
    BEFORE INSERT OR UPDATE ON public.commerce_integration_product_policy_overrides
    FOR EACH ROW EXECUTE FUNCTION public.fn_ci_product_override_guard();

CREATE TABLE IF NOT EXISTS public.commerce_integration_policy_snapshots (
    order_id uuid NOT NULL REFERENCES public.commerce_orders(id) ON DELETE RESTRICT,
    order_item_id uuid NOT NULL REFERENCES public.commerce_order_items(id) ON DELETE RESTRICT,
    seller_id uuid NOT NULL REFERENCES public.commerce_sellers(id) ON DELETE RESTRICT,
    sku_id uuid NOT NULL REFERENCES public.commerce_skus(id) ON DELETE RESTRICT,
    quantity integer NOT NULL CHECK (quantity > 0),
    policy_version bigint NOT NULL,
    override_version bigint NULL,
    commission_basis text NOT NULL,
    commission_bps integer NOT NULL,
    commission_base_paise bigint NOT NULL CHECK (commission_base_paise >= 0),
    commission_amount_paise bigint NOT NULL CHECK (commission_amount_paise >= 0),
    tax_allocation text NOT NULL,
    discount_allocation text NOT NULL,
    shipping_payer text NOT NULL,
    reverse_shipping_payer text NOT NULL,
    rto_charge_payer text NOT NULL,
    return_eligible boolean NOT NULL,
    return_window_days integer NOT NULL,
    free_shipping_threshold_paise bigint NULL,
    settlement_cycle_days integer NOT NULL,
    snapshot_hash char(64) NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (order_id, order_item_id)
);

CREATE OR REPLACE FUNCTION public.fn_ci_policy_snapshots_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_pol public.commerce_integration_commercial_policies%ROWTYPE;
    v_ov public.commerce_integration_product_policy_overrides%ROWTYPE;
BEGIN
    IF TG_OP IN ('UPDATE', 'DELETE') THEN
        RAISE EXCEPTION 'commerce_integration_policy_snapshots is immutable (append-only)';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM public.commerce_order_items oi
         WHERE oi.id = NEW.order_item_id
           AND oi.order_id = NEW.order_id
           AND oi.seller_id = NEW.seller_id
           AND oi.sku_id = NEW.sku_id
           AND oi.quantity = NEW.quantity
    ) THEN
        RAISE EXCEPTION 'Policy snapshot composite ownership mismatch for order %, item %, seller %, sku %',
            NEW.order_id, NEW.order_item_id, NEW.seller_id, NEW.sku_id;
    END IF;
    SELECT * INTO v_pol FROM public.commerce_integration_commercial_policies WHERE seller_id = NEW.seller_id;
    IF NOT FOUND OR v_pol.approval_status <> 'APPROVED' OR v_pol.policy_version <> NEW.policy_version THEN
        RAISE EXCEPTION 'Policy snapshot requires APPROVED commercial policy matching version % for seller %',
            NEW.policy_version, NEW.seller_id;
    END IF;
    IF NEW.override_version IS NOT NULL THEN
        SELECT * INTO v_ov
          FROM public.commerce_integration_product_policy_overrides
         WHERE seller_id = NEW.seller_id AND sku_id = NEW.sku_id;
        IF NOT FOUND OR v_ov.approval_status <> 'APPROVED' OR v_ov.override_version <> NEW.override_version THEN
            RAISE EXCEPTION 'Policy snapshot override requires APPROVED override matching version %',
                NEW.override_version;
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_ci_policy_snapshots_guard ON public.commerce_integration_policy_snapshots;
CREATE TRIGGER trg_ci_policy_snapshots_guard
    BEFORE INSERT OR UPDATE OR DELETE ON public.commerce_integration_policy_snapshots
    FOR EACH ROW EXECUTE FUNCTION public.fn_ci_policy_snapshots_guard();

-- 9. Phase 5C/6A Unified Facility Pool Linked to Single Canonical Stock Store (RV-17, RV-18, RV-19, RV-21, RV-22)
-- Canonical commerce_inventory_balances / reservations / ledger remain the SINGLE authoritative stock store.
-- Each per-(seller, facility, sku) integration pool anchors via balance_id to commerce_inventory_balances.
CREATE TABLE IF NOT EXISTS public.commerce_integration_internal_inventory (
    seller_id uuid NOT NULL REFERENCES public.commerce_sellers(id) ON DELETE RESTRICT,
    facility_id text NOT NULL,
    sku_id uuid NOT NULL REFERENCES public.commerce_skus(id) ON DELETE RESTRICT,
    balance_id uuid NOT NULL REFERENCES public.commerce_inventory_balances(id) ON DELETE RESTRICT,
    authoritative_source text NOT NULL DEFAULT 'INTERNAL'
        CHECK (authoritative_source IN ('INTERNAL', 'SHOPIFY', 'UNIWARE')),
    authority_generation bigint NOT NULL DEFAULT 1 CHECK (authority_generation >= 1),
    authority_enabled boolean NOT NULL DEFAULT true,
    on_hand_qty integer NOT NULL DEFAULT 0 CHECK (on_hand_qty >= 0),
    reserved_qty integer NOT NULL DEFAULT 0 CHECK (reserved_qty >= 0),
    safety_stock_qty integer NOT NULL DEFAULT 0 CHECK (safety_stock_qty >= 0),
    quarantined_qty integer NOT NULL DEFAULT 0 CHECK (quarantined_qty >= 0),
    suspended boolean NOT NULL DEFAULT false,
    external_observed_qty integer NULL CHECK (external_observed_qty IS NULL OR external_observed_qty >= 0),
    external_observed_at timestamptz NULL,
    external_source_version text NULL,
    version bigint NOT NULL DEFAULT 1,
    updated_by uuid NULL REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (seller_id, facility_id, sku_id),
    CONSTRAINT chk_ci_int_inv_facility_nonblank CHECK (char_length(btrim(facility_id)) BETWEEN 1 AND 100),
    CONSTRAINT chk_ci_int_inv_reserved_le_on_hand CHECK (reserved_qty <= on_hand_qty),
    CONSTRAINT chk_ci_int_inv_quarantined_le_on_hand CHECK (quarantined_qty <= on_hand_qty)
);

CREATE OR REPLACE FUNCTION public.fn_ci_internal_inventory_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_bal public.commerce_inventory_balances%ROWTYPE;
    v_other_on_hand bigint;
BEGIN
    SELECT * INTO v_bal FROM public.commerce_inventory_balances WHERE id = NEW.balance_id;
    IF NOT FOUND OR v_bal.seller_id <> NEW.seller_id OR v_bal.sku_id <> NEW.sku_id THEN
        RAISE EXCEPTION 'balance_id % does not belong to seller % and sku %',
            NEW.balance_id, NEW.seller_id, NEW.sku_id;
    END IF;
    PERFORM pg_advisory_xact_lock(hashtext('ci_inv_bal:' || NEW.balance_id::text));
    SELECT COALESCE(SUM(on_hand_qty), 0) INTO v_other_on_hand
      FROM public.commerce_integration_internal_inventory
     WHERE balance_id = NEW.balance_id
       AND NOT (seller_id = NEW.seller_id AND facility_id = NEW.facility_id AND sku_id = NEW.sku_id);
    IF v_other_on_hand + NEW.on_hand_qty > v_bal.on_hand THEN
        RAISE EXCEPTION 'Facility pool sum (% + %) exceeds canonical commerce_inventory_balances.on_hand (%)',
            v_other_on_hand, NEW.on_hand_qty, v_bal.on_hand;
    END IF;
    IF TG_OP = 'UPDATE' THEN
        IF NEW.balance_id <> OLD.balance_id THEN
            RAISE EXCEPTION 'Immutable balance_id cannot change on inventory pool';
        END IF;
        IF NEW.authoritative_source <> OLD.authoritative_source THEN
            IF OLD.reserved_qty > 0 THEN
                RAISE EXCEPTION 'Cannot switch inventory authority while reservations are active';
            END IF;
            IF NEW.authority_generation <= OLD.authority_generation THEN
                RAISE EXCEPTION 'Authority switch must increment authority_generation';
            END IF;
            IF NEW.authority_enabled = true AND NEW.authoritative_source <> 'INTERNAL' AND NEW.external_observed_at IS NULL THEN
                RAISE EXCEPTION 'External authority cannot be enabled without fresh authoritative observation';
            END IF;
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_ci_internal_inventory_guard ON public.commerce_integration_internal_inventory;
CREATE TRIGGER trg_ci_internal_inventory_guard
    BEFORE INSERT OR UPDATE ON public.commerce_integration_internal_inventory
    FOR EACH ROW EXECUTE FUNCTION public.fn_ci_internal_inventory_guard();

CREATE TABLE IF NOT EXISTS public.commerce_integration_inventory_batches (
    seller_id uuid NOT NULL,
    facility_id text NOT NULL,
    sku_id uuid NOT NULL,
    batch_code text NOT NULL,
    expiry_date date NULL,
    quantity integer NOT NULL CHECK (quantity >= 0),
    quarantined boolean NOT NULL DEFAULT false,
    recalled boolean NOT NULL DEFAULT false,
    updated_by uuid NULL REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (seller_id, facility_id, sku_id, batch_code),
    CONSTRAINT fk_ci_inv_batch_pool FOREIGN KEY (seller_id, facility_id, sku_id)
        REFERENCES public.commerce_integration_internal_inventory(seller_id, facility_id, sku_id) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS public.commerce_integration_inventory_reservations (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    seller_id uuid NOT NULL,
    facility_id text NOT NULL,
    sku_id uuid NOT NULL,
    balance_id uuid NOT NULL REFERENCES public.commerce_inventory_balances(id) ON DELETE RESTRICT,
    canonical_reservation_id uuid NULL UNIQUE REFERENCES public.commerce_inventory_reservations(id) ON DELETE RESTRICT,
    checkout_id uuid NOT NULL REFERENCES public.commerce_checkouts(id) ON DELETE RESTRICT,
    quantity integer NOT NULL CHECK (quantity > 0),
    status text NOT NULL DEFAULT 'RESERVED' CHECK (status IN ('RESERVED', 'COMMITTED', 'RELEASED', 'EXPIRED')),
    authority_generation bigint NOT NULL DEFAULT 1 CHECK (authority_generation >= 1),
    facility_route_generation bigint NOT NULL DEFAULT 1 CHECK (facility_route_generation >= 1),
    oms_connection_id uuid NULL,
    logistics_connection_id uuid NULL,
    delivery_pincode char(6) NULL,
    request_fingerprint char(64) NULL,
    fulfilment_channel text NOT NULL DEFAULT 'INTEGRATION_MANAGED'
        CHECK (fulfilment_channel IN ('INTEGRATION_MANAGED', 'LEGACY_SHOPIFY', 'LEGACY_LOCAL')),
    allocation_plan_json jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_by uuid NULL REFERENCES public.profiles(id) ON DELETE SET NULL,
    expires_at timestamptz NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT fk_ci_inv_res_pool FOREIGN KEY (seller_id, facility_id, sku_id)
        REFERENCES public.commerce_integration_internal_inventory(seller_id, facility_id, sku_id) ON DELETE RESTRICT,
    CONSTRAINT uq_ci_inv_res_seller_fac_sku_chk UNIQUE (seller_id, facility_id, sku_id, checkout_id),
    CONSTRAINT chk_ci_inv_res_ttl_bounded CHECK (expires_at > created_at AND expires_at <= created_at + interval '1 hour')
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

DROP TRIGGER IF EXISTS trg_ci_inventory_reservations_guard ON public.commerce_integration_inventory_reservations;
CREATE TRIGGER trg_ci_inventory_reservations_guard
    BEFORE INSERT OR UPDATE ON public.commerce_integration_inventory_reservations
    FOR EACH ROW EXECUTE FUNCTION public.fn_ci_inventory_reservations_guard();

CREATE TABLE IF NOT EXISTS public.commerce_integration_late_payment_exceptions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    reservation_id uuid NULL REFERENCES public.commerce_integration_inventory_reservations(id) ON DELETE RESTRICT,
    seller_id uuid NOT NULL REFERENCES public.commerce_sellers(id) ON DELETE RESTRICT,
    checkout_id uuid NOT NULL REFERENCES public.commerce_checkouts(id) ON DELETE RESTRICT,
    payment_ref text NULL,
    conflict_code text NULL,
    resolution_status text NOT NULL DEFAULT 'PENDING_REVIEW'
        CHECK (resolution_status IN ('PENDING_REVIEW', 'REALLOCATED', 'APPROVED_REFUND', 'CANCELLED')),
    resolved_by uuid NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
    reason text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    resolved_at timestamptz NULL
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_ci_late_pay_res
    ON public.commerce_integration_late_payment_exceptions (reservation_id)
    WHERE reservation_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS uq_ci_late_pay_chk_ref
    ON public.commerce_integration_late_payment_exceptions (checkout_id, COALESCE(payment_ref, ''));

-- 10. Phase 5D/6A Manual & Report-Based Batch Framework (RV-21)
CREATE TABLE IF NOT EXISTS public.commerce_integration_report_batches (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    seller_id uuid NOT NULL REFERENCES public.commerce_sellers(id) ON DELETE RESTRICT,
    facility_id text NOT NULL,
    workflow_type text NOT NULL
        CHECK (workflow_type IN (
            'ORDER_REPORT_EXPORT', 'EXTERNAL_INVENTORY_EXPORT', 'PARTNER_PORTAL_UPLOAD',
            'ORDER_ACK_IMPORT', 'INVENTORY_SNAPSHOT_IMPORT', 'AWB_SHIPMENT_IMPORT',
            'SHIPPING_DELIVERY_STATUS_IMPORT', 'CANCEL_NDR_RTO_RETURN_IMPORT', 'BILLING_SETTLEMENT_IMPORT'
        )),
    direction text NOT NULL CHECK (direction IN ('EXPORT', 'IMPORT', 'PORTAL_EVIDENCE')),
    template_version text NOT NULL,
    file_sha256 char(64) NOT NULL,
    storage_key text NULL,
    requires_maker_checker boolean NOT NULL DEFAULT true,
    status text NOT NULL DEFAULT 'PREVIEWED'
        CHECK (status IN ('PREVIEWED', 'PENDING_APPROVAL', 'APPLIED', 'PARTIAL_APPLIED', 'REJECTED', 'FAILED')),
    total_rows integer NOT NULL DEFAULT 0 CHECK (total_rows >= 0),
    valid_rows integer NOT NULL DEFAULT 0 CHECK (valid_rows >= 0),
    failed_rows integer NOT NULL DEFAULT 0 CHECK (failed_rows >= 0),
    row_errors_json jsonb NOT NULL DEFAULT '[]'::jsonb,
    approval_remarks text NULL,
    export_artifact_key text NULL,
    export_artifact_sha256 char(64) NULL,
    created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
    approved_by uuid NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
    created_at timestamptz NOT NULL DEFAULT now(),
    applied_at timestamptz NULL,
    CONSTRAINT uq_ci_report_batch_dedupe UNIQUE (seller_id, facility_id, workflow_type, direction, file_sha256),
    CONSTRAINT chk_ci_report_direction_matches_workflow CHECK (
        (workflow_type IN ('ORDER_REPORT_EXPORT', 'EXTERNAL_INVENTORY_EXPORT') AND direction = 'EXPORT')
        OR (workflow_type = 'PARTNER_PORTAL_UPLOAD' AND direction = 'PORTAL_EVIDENCE')
        OR (workflow_type IN (
            'ORDER_ACK_IMPORT', 'INVENTORY_SNAPSHOT_IMPORT', 'AWB_SHIPMENT_IMPORT',
            'SHIPPING_DELIVERY_STATUS_IMPORT', 'CANCEL_NDR_RTO_RETURN_IMPORT', 'BILLING_SETTLEMENT_IMPORT'
        ) AND direction = 'IMPORT')
    ),
    CONSTRAINT chk_ci_report_mc_flag_matches_workflow CHECK (
        requires_maker_checker = (workflow_type IN (
            'INVENTORY_SNAPSHOT_IMPORT', 'SHIPPING_DELIVERY_STATUS_IMPORT',
            'CANCEL_NDR_RTO_RETURN_IMPORT', 'BILLING_SETTLEMENT_IMPORT'
        ))
    ),
    CONSTRAINT chk_ci_report_approval_rules CHECK (
        status NOT IN ('APPLIED', 'PARTIAL_APPLIED')
        OR (
            approved_by IS NOT NULL
            AND applied_at IS NOT NULL
            AND valid_rows > 0
            AND (requires_maker_checker = false OR approved_by <> created_by)
        )
    )
);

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

DROP TRIGGER IF EXISTS trg_ci_report_batches_guard ON public.commerce_integration_report_batches;
CREATE TRIGGER trg_ci_report_batches_guard
    BEFORE INSERT OR UPDATE OR DELETE ON public.commerce_integration_report_batches
    FOR EACH ROW EXECUTE FUNCTION public.fn_ci_report_batches_guard();

-- 11. HG-08 PostgreSQL parity for manual after-sales evidence and manual settlement records
CREATE TABLE IF NOT EXISTS public.commerce_integration_manual_after_sales_evidence (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    batch_id uuid NOT NULL REFERENCES public.commerce_integration_report_batches(id) ON DELETE RESTRICT,
    seller_id uuid NOT NULL REFERENCES public.commerce_sellers(id) ON DELETE RESTRICT,
    facility_id text NOT NULL,
    package_id uuid NULL REFERENCES public.commerce_integration_packages(id) ON DELETE RESTRICT,
    package_code text NOT NULL,
    event_type text NOT NULL CHECK (event_type IN ('CANCEL_IMPORT', 'NDR_IMPORT', 'RTO_IMPORT', 'RETURN_IMPORT')),
    reason text NOT NULL,
    source_timestamp timestamptz NOT NULL,
    review_status text NOT NULL DEFAULT 'PENDING_REVIEW'
        CHECK (review_status IN ('PENDING_REVIEW', 'APPROVED', 'REJECTED', 'RESOLVED')),
    requires_support boolean NOT NULL DEFAULT true,
    requires_finance boolean NOT NULL DEFAULT false,
    refund_triggered boolean NOT NULL DEFAULT false,
    reward_adjusted boolean NOT NULL DEFAULT false,
    wallet_debited boolean NOT NULL DEFAULT false,
    reviewed_by uuid NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
    created_at timestamptz NOT NULL DEFAULT now(),
    reviewed_at timestamptz NULL,
    CONSTRAINT uq_ci_manual_after_sales_dedupe UNIQUE (seller_id, package_code, event_type, source_timestamp),
    CONSTRAINT chk_ci_manual_after_sales_facility_nonblank CHECK (char_length(btrim(facility_id)) BETWEEN 1 AND 100),
    CONSTRAINT chk_ci_manual_after_sales_pkg_ref CHECK (char_length(btrim(package_code)) BETWEEN 1 AND 100),
    CONSTRAINT chk_ci_manual_after_sales_no_auto_financial CHECK (
        refund_triggered = false AND reward_adjusted = false AND wallet_debited = false
    ),
    CONSTRAINT chk_ci_manual_after_sales_review_actor CHECK (
        review_status = 'PENDING_REVIEW' OR (reviewed_by IS NOT NULL AND reviewed_at IS NOT NULL)
    )
);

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

DROP TRIGGER IF EXISTS trg_ci_manual_after_sales_evidence_guard ON public.commerce_integration_manual_after_sales_evidence;
CREATE TRIGGER trg_ci_manual_after_sales_evidence_guard
    BEFORE INSERT OR UPDATE OR DELETE ON public.commerce_integration_manual_after_sales_evidence
    FOR EACH ROW EXECUTE FUNCTION public.fn_ci_manual_after_sales_evidence_guard();

CREATE TABLE IF NOT EXISTS public.commerce_integration_manual_settlement_records (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    batch_id uuid NOT NULL REFERENCES public.commerce_integration_report_batches(id) ON DELETE RESTRICT,
    seller_id uuid NOT NULL REFERENCES public.commerce_sellers(id) ON DELETE RESTRICT,
    facility_id text NOT NULL,
    order_item_id uuid NULL REFERENCES public.commerce_order_items(id) ON DELETE RESTRICT,
    sub_order_id text NOT NULL,
    gross_paise integer NOT NULL CHECK (gross_paise >= 0),
    shipping_charge_paise integer NOT NULL CHECK (shipping_charge_paise >= 0),
    commission_paise integer NOT NULL CHECK (commission_paise >= 0),
    approved_adjustment_paise integer NOT NULL DEFAULT 0,
    net_payable_paise integer NOT NULL,
    review_status text NOT NULL DEFAULT 'RECONCILED_PENDING_PAYOUT'
        CHECK (review_status IN ('RECONCILED_PENDING_PAYOUT', 'APPROVED_FOR_PAYOUT', 'DISPUTED', 'SETTLED')),
    payout_triggered boolean NOT NULL DEFAULT false,
    refund_triggered boolean NOT NULL DEFAULT false,
    wallet_debited boolean NOT NULL DEFAULT false,
    reviewed_by uuid NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
    created_at timestamptz NOT NULL DEFAULT now(),
    reviewed_at timestamptz NULL,
    CONSTRAINT uq_ci_manual_settlement_seller_suborder UNIQUE (seller_id, sub_order_id),
    CONSTRAINT chk_ci_manual_settlement_facility_nonblank CHECK (char_length(btrim(facility_id)) BETWEEN 1 AND 100),
    CONSTRAINT chk_ci_manual_settlement_suborder_nonblank CHECK (char_length(btrim(sub_order_id)) BETWEEN 1 AND 100),
    CONSTRAINT chk_ci_manual_settlement_arithmetic CHECK (
        net_payable_paise = gross_paise - shipping_charge_paise - commission_paise + approved_adjustment_paise
    ),
    CONSTRAINT chk_ci_manual_settlement_no_auto_payout CHECK (
        payout_triggered = false AND refund_triggered = false AND wallet_debited = false
    ),
    CONSTRAINT chk_ci_manual_settlement_review_actor CHECK (
        review_status = 'RECONCILED_PENDING_PAYOUT' OR (reviewed_by IS NOT NULL AND reviewed_at IS NOT NULL)
    )
);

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

DROP TRIGGER IF EXISTS trg_ci_manual_settlement_records_guard ON public.commerce_integration_manual_settlement_records;
CREATE TRIGGER trg_ci_manual_settlement_records_guard
    BEFORE INSERT OR UPDATE OR DELETE ON public.commerce_integration_manual_settlement_records
    FOR EACH ROW EXECUTE FUNCTION public.fn_ci_manual_settlement_records_guard();

-- 12. H2A.1-R06 durable manual order acknowledgement & partner portal upload evidence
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
