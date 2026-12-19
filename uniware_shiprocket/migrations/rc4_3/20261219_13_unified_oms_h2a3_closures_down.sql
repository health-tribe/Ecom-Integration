-- GUARDED DOWN MIGRATION FOR RC4.3 DELTA 20261219_13
BEGIN;

DO $$
DECLARE v_cnt bigint;
BEGIN
    IF to_regclass('public.commerce_integration_manual_order_acks') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.commerce_integration_manual_order_acks;
        IF v_cnt > 0 THEN RAISE EXCEPTION 'Rollback blocked: commerce_integration_manual_order_acks has % rows', v_cnt; END IF;
    END IF;
    IF to_regclass('public.commerce_integration_manual_portal_evidence') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.commerce_integration_manual_portal_evidence;
        IF v_cnt > 0 THEN RAISE EXCEPTION 'Rollback blocked: commerce_integration_manual_portal_evidence has % rows', v_cnt; END IF;
    END IF;
END $$;

DROP TRIGGER IF EXISTS trg_ci_manual_portal_evidence_guard ON public.commerce_integration_manual_portal_evidence;
DROP FUNCTION IF EXISTS public.fn_ci_manual_portal_evidence_guard();
DROP TRIGGER IF EXISTS trg_ci_manual_order_acks_guard ON public.commerce_integration_manual_order_acks;
DROP FUNCTION IF EXISTS public.fn_ci_manual_order_acks_guard();
DROP TABLE IF EXISTS public.commerce_integration_manual_portal_evidence;
DROP TABLE IF EXISTS public.commerce_integration_manual_order_acks;
DROP INDEX IF EXISTS public.uq_ci_late_pay_chk_ref;
DROP INDEX IF EXISTS public.uq_ci_late_pay_res;

ALTER TABLE public.commerce_integration_report_batches
    DROP COLUMN IF EXISTS export_artifact_sha256,
    DROP COLUMN IF EXISTS export_artifact_key,
    DROP COLUMN IF EXISTS approval_remarks,
    DROP COLUMN IF EXISTS row_errors_json,
    DROP COLUMN IF EXISTS storage_key;

ALTER TABLE public.commerce_integration_warehouse_routes
    DROP CONSTRAINT IF EXISTS chk_ci_wh_serviceability_provider_conn,
    DROP CONSTRAINT IF EXISTS chk_ci_wh_serviceability_verified,
    DROP CONSTRAINT IF EXISTS chk_ci_wh_serviceability_allowlist,
    DROP CONSTRAINT IF EXISTS chk_ci_wh_serviceability_mode,
    DROP CONSTRAINT IF EXISTS chk_ci_wh_serviceable_pins_array,
    DROP COLUMN IF EXISTS serviceability_source,
    DROP COLUMN IF EXISTS serviceability_verified_at,
    DROP COLUMN IF EXISTS serviceability_mode;

ALTER TABLE public.commerce_checkouts
    DROP COLUMN IF EXISTS unified_channel_plan_json;

COMMIT;
