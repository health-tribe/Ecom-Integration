-- GUARDED ROLLBACK MIGRATION (RV-04: Safe Precondition Checks; Refuses Destructive Drops on Live Data)
-- DO NOT APPLY TO ANY EXISTING HEALTH TRIBE DB WITHOUT EXPLICIT APPROVAL.
BEGIN;

DO $$
DECLARE
    v_cnt bigint;
BEGIN
    IF to_regclass('public.commerce_integration_packages') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.commerce_integration_packages;
        IF v_cnt > 0 THEN
            RAISE EXCEPTION 'Rollback blocked: commerce_integration_packages has % live rows; disable feature flags instead', v_cnt;
        END IF;
    END IF;
    IF to_regclass('public.commerce_integration_warehouse_routes') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.commerce_integration_warehouse_routes;
        IF v_cnt > 0 THEN
            RAISE EXCEPTION 'Rollback blocked: commerce_integration_warehouse_routes has % live rows', v_cnt;
        END IF;
    END IF;
    IF to_regclass('public.commerce_integration_routing_authorities') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.commerce_integration_routing_authorities;
        IF v_cnt > 0 THEN
            RAISE EXCEPTION 'Rollback blocked: commerce_integration_routing_authorities has % live rows', v_cnt;
        END IF;
    END IF;
    IF to_regclass('public.commerce_integration_internal_inventory') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.commerce_integration_internal_inventory;
        IF v_cnt > 0 THEN
            RAISE EXCEPTION 'Rollback blocked: commerce_integration_internal_inventory has % live rows', v_cnt;
        END IF;
    END IF;
    IF to_regclass('public.commerce_integration_inventory_batches') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.commerce_integration_inventory_batches;
        IF v_cnt > 0 THEN
            RAISE EXCEPTION 'Rollback blocked: commerce_integration_inventory_batches has % live rows', v_cnt;
        END IF;
    END IF;
    IF to_regclass('public.commerce_integration_late_payment_exceptions') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.commerce_integration_late_payment_exceptions;
        IF v_cnt > 0 THEN
            RAISE EXCEPTION 'Rollback blocked: commerce_integration_late_payment_exceptions has % live rows', v_cnt;
        END IF;
    END IF;
    IF to_regclass('public.commerce_integration_policy_snapshots') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.commerce_integration_policy_snapshots;
        IF v_cnt > 0 THEN
            RAISE EXCEPTION 'Rollback blocked: commerce_integration_policy_snapshots has % live rows', v_cnt;
        END IF;
    END IF;
    IF to_regclass('public.commerce_integration_report_batches') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.commerce_integration_report_batches;
        IF v_cnt > 0 THEN
            RAISE EXCEPTION 'Rollback blocked: commerce_integration_report_batches has % live rows', v_cnt;
        END IF;
    END IF;
    IF to_regclass('public.commerce_integration_manual_after_sales_evidence') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.commerce_integration_manual_after_sales_evidence;
        IF v_cnt > 0 THEN
            RAISE EXCEPTION 'Rollback blocked: commerce_integration_manual_after_sales_evidence has % live rows', v_cnt;
        END IF;
    END IF;
    IF to_regclass('public.commerce_integration_manual_settlement_records') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.commerce_integration_manual_settlement_records;
        IF v_cnt > 0 THEN
            RAISE EXCEPTION 'Rollback blocked: commerce_integration_manual_settlement_records has % live rows', v_cnt;
        END IF;
    END IF;
    IF to_regclass('public.commerce_integration_manual_order_acks') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.commerce_integration_manual_order_acks;
        IF v_cnt > 0 THEN
            RAISE EXCEPTION 'Rollback blocked: commerce_integration_manual_order_acks has % live rows', v_cnt;
        END IF;
    END IF;
    IF to_regclass('public.commerce_integration_manual_portal_evidence') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.commerce_integration_manual_portal_evidence;
        IF v_cnt > 0 THEN
            RAISE EXCEPTION 'Rollback blocked: commerce_integration_manual_portal_evidence has % live rows', v_cnt;
        END IF;
    END IF;
    IF to_regclass('public.commerce_integration_connection_capabilities') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.commerce_integration_connection_capabilities;
        IF v_cnt > 0 THEN
            RAISE EXCEPTION 'Rollback blocked: commerce_integration_connection_capabilities has % live rows', v_cnt;
        END IF;
    END IF;
    IF to_regclass('public.commerce_integration_unmapped_webhooks') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.commerce_integration_unmapped_webhooks;
        IF v_cnt > 0 THEN
            RAISE EXCEPTION 'Rollback blocked: commerce_integration_unmapped_webhooks has % live rows', v_cnt;
        END IF;
    END IF;
    SELECT COUNT(*) INTO v_cnt
      FROM public.commerce_integration_connections
     WHERE provider IN ('SHIPROCKET', 'HEALTH_TRIBE')
        OR domain_role <> 'OMS'
        OR shared_account = true;
    IF v_cnt > 0 THEN
        RAISE EXCEPTION 'Rollback blocked: % non-legacy connection rows exist in commerce_integration_connections', v_cnt;
    END IF;
    SELECT COUNT(*) INTO v_cnt
      FROM (
          SELECT seller_id FROM public.commerce_integration_connections
           WHERE status = 'ACTIVE' GROUP BY seller_id HAVING COUNT(*) > 1
      ) dup;
    IF v_cnt > 0 THEN
        RAISE EXCEPTION 'Rollback blocked: % sellers have multiple active connections', v_cnt;
    END IF;
    SELECT COUNT(*) INTO v_cnt
      FROM public.commerce_integration_operations
     WHERE provider = 'SHIPROCKET'
        OR operation_type NOT IN ('CREATE_ORDER', 'CANCEL_ORDER', 'CREATE_REFUND', 'CREATE_RETURN');
    IF v_cnt > 0 THEN
        RAISE EXCEPTION 'Rollback blocked: % Shiprocket operation rows exist', v_cnt;
    END IF;
    SELECT COUNT(*) INTO v_cnt
      FROM public.commerce_integration_api_trail
     WHERE provider = 'SHIPROCKET';
    IF v_cnt > 0 THEN
        RAISE EXCEPTION 'Rollback blocked: % Shiprocket trail rows exist', v_cnt;
    END IF;
    SELECT COUNT(*) INTO v_cnt
      FROM public.commerce_integration_audit_log
     WHERE entity_type NOT IN (
         'ROLE_GRANT', 'CONNECTION', 'CREDENTIAL', 'CATALOGUE_JOB',
         'MAPPING', 'INVENTORY', 'ORDER_ROUTE', 'OPERATION_LEDGER', 'AUTOMATION'
     );
    IF v_cnt > 0 THEN
        RAISE EXCEPTION 'Rollback blocked: % unified commerce audit_log rows exist', v_cnt;
    END IF;
END $$;

DROP TABLE IF EXISTS public.commerce_integration_manual_portal_evidence;
DROP TABLE IF EXISTS public.commerce_integration_manual_order_acks;
DROP TABLE IF EXISTS public.commerce_integration_manual_settlement_records;
DROP TABLE IF EXISTS public.commerce_integration_manual_after_sales_evidence;
DROP TABLE IF EXISTS public.commerce_integration_report_batches;
DROP TABLE IF EXISTS public.commerce_integration_late_payment_exceptions;
DROP TABLE IF EXISTS public.commerce_integration_inventory_reservations;
DROP TABLE IF EXISTS public.commerce_integration_inventory_batches;
DROP TABLE IF EXISTS public.commerce_integration_internal_inventory;
DROP TABLE IF EXISTS public.commerce_integration_policy_snapshots;
DROP TABLE IF EXISTS public.commerce_integration_product_policy_overrides;
DROP TABLE IF EXISTS public.commerce_integration_commercial_policies;
DROP TABLE IF EXISTS public.commerce_integration_uniware_inbox;
DROP TABLE IF EXISTS public.commerce_integration_unmapped_webhooks;
DROP TABLE IF EXISTS public.commerce_integration_logistics_webhooks;
DROP TABLE IF EXISTS public.commerce_integration_package_items;
DROP TABLE IF EXISTS public.commerce_integration_packages;
DROP TABLE IF EXISTS public.commerce_integration_routing_authorities;
DROP TABLE IF EXISTS public.commerce_integration_warehouse_routes;
DROP TABLE IF EXISTS public.commerce_integration_connection_capabilities;

DROP FUNCTION IF EXISTS public.fn_ci_manual_portal_evidence_guard();
DROP FUNCTION IF EXISTS public.fn_ci_manual_order_acks_guard();
DROP FUNCTION IF EXISTS public.fn_ci_manual_settlement_records_guard();
DROP FUNCTION IF EXISTS public.fn_ci_manual_after_sales_evidence_guard();
DROP FUNCTION IF EXISTS public.fn_ci_unmapped_webhooks_guard();
DROP FUNCTION IF EXISTS public.fn_ci_connection_capabilities_guard();
DROP FUNCTION IF EXISTS public.fn_ci_report_batches_guard();
DROP FUNCTION IF EXISTS public.fn_ci_inventory_reservations_guard();
DROP FUNCTION IF EXISTS public.fn_ci_internal_inventory_guard();
DROP FUNCTION IF EXISTS public.fn_ci_policy_snapshots_guard();
DROP FUNCTION IF EXISTS public.fn_ci_product_override_guard();
DROP FUNCTION IF EXISTS public.fn_ci_commercial_policy_guard();
DROP TRIGGER IF EXISTS trg_ci_package_items_guard ON public.commerce_integration_package_items;
DROP FUNCTION IF EXISTS public.fn_ci_package_items_guard();
DROP FUNCTION IF EXISTS public.fn_ci_packages_ownership_guard();
DROP FUNCTION IF EXISTS public.fn_ci_routing_authorities_guard();
DROP FUNCTION IF EXISTS public.fn_ci_warehouse_routes_guard();
DROP FUNCTION IF EXISTS public.fn_ci_check_logistics_connection_access(uuid, uuid, uuid);

ALTER TABLE public.commerce_checkouts
    DROP COLUMN IF EXISTS unified_channel_plan_json;

DROP INDEX IF EXISTS public.uq_ci_connections_one_active_per_seller_role;
CREATE UNIQUE INDEX IF NOT EXISTS uq_ci_connections_one_active_per_seller
    ON public.commerce_integration_connections (seller_id)
    WHERE status = 'ACTIVE';

ALTER TABLE public.commerce_integration_connections
    DROP CONSTRAINT IF EXISTS chk_ci_connections_shared_logistics_only,
    DROP CONSTRAINT IF EXISTS chk_ci_connections_domain_role,
    DROP COLUMN IF EXISTS domain_role,
    DROP COLUMN IF EXISTS shared_account;

ALTER TABLE public.commerce_integration_connections
    DROP CONSTRAINT IF EXISTS chk_ci_connections_provider;
ALTER TABLE public.commerce_integration_connections
    ADD CONSTRAINT chk_ci_connections_provider
    CHECK (provider IN ('SHOPIFY', 'UNIWARE'));

ALTER TABLE public.commerce_integration_operations
    DROP CONSTRAINT IF EXISTS chk_ci_operations_provider;
ALTER TABLE public.commerce_integration_operations
    ADD CONSTRAINT chk_ci_operations_provider
    CHECK (provider IN ('SHOPIFY', 'UNIWARE'));

ALTER TABLE public.commerce_integration_operations
    DROP CONSTRAINT IF EXISTS chk_ci_operations_type;
ALTER TABLE public.commerce_integration_operations
    ADD CONSTRAINT chk_ci_operations_type
    CHECK (operation_type IN ('CREATE_ORDER', 'CANCEL_ORDER', 'CREATE_REFUND', 'CREATE_RETURN'));

ALTER TABLE public.commerce_integration_api_trail
    DROP CONSTRAINT IF EXISTS chk_ci_api_trail_provider;
ALTER TABLE public.commerce_integration_api_trail
    ADD CONSTRAINT chk_ci_api_trail_provider
    CHECK (provider IN ('SHOPIFY', 'UNIWARE', 'INTERNAL'));

ALTER TABLE public.commerce_integration_audit_log
    DROP CONSTRAINT IF EXISTS chk_ci_audit_log_entity_type;
ALTER TABLE public.commerce_integration_audit_log
    ADD CONSTRAINT chk_ci_audit_log_entity_type
    CHECK (entity_type IN (
        'ROLE_GRANT', 'CONNECTION', 'CREDENTIAL', 'CATALOGUE_JOB',
        'MAPPING', 'INVENTORY', 'ORDER_ROUTE', 'OPERATION_LEDGER', 'AUTOMATION'
    ));

COMMIT;
