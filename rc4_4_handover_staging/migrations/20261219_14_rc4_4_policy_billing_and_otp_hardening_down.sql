-- GUARDED DOWN MIGRATION FOR 20261219_14_rc4_4_policy_billing_and_otp_hardening.sql
BEGIN;

DO $$
DECLARE v_cnt bigint;
BEGIN
    IF to_regclass('public.club_payment_transactions') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.club_payment_transactions;
        IF v_cnt > 0 THEN RAISE EXCEPTION 'Rollback blocked: club_payment_transactions has % rows', v_cnt; END IF;
    END IF;
    IF to_regclass('public.user_legal_acceptances') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.user_legal_acceptances;
        IF v_cnt > 0 THEN RAISE EXCEPTION 'Rollback blocked: user_legal_acceptances has % rows', v_cnt; END IF;
    END IF;
    IF to_regclass('public.transaction_policy_snapshots') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.transaction_policy_snapshots;
        IF v_cnt > 0 THEN RAISE EXCEPTION 'Rollback blocked: transaction_policy_snapshots has % rows', v_cnt; END IF;
    END IF;
    IF to_regclass('public.legal_grievance_requests') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.legal_grievance_requests;
        IF v_cnt > 0 THEN RAISE EXCEPTION 'Rollback blocked: legal_grievance_requests has % rows', v_cnt; END IF;
    END IF;
    IF to_regclass('public.otp_auth_login_sends') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.otp_auth_login_sends WHERE state IN ('superseded', 'locked');
        IF v_cnt > 0 THEN RAISE EXCEPTION 'Rollback blocked: otp_auth_login_sends has % superseded/locked rows', v_cnt; END IF;
    END IF;
END $$;

DROP TABLE IF EXISTS public.club_native_webhook_events;
DROP TABLE IF EXISTS public.club_payment_transactions;
ALTER TABLE public.club_membership_tiers
    DROP COLUMN IF EXISTS approved_billing_programs_json,
    DROP COLUMN IF EXISTS native_billing_enabled,
    DROP COLUMN IF EXISTS native_android_product_id,
    DROP COLUMN IF EXISTS native_ios_product_id,
    DROP COLUMN IF EXISTS benefit_classification;

DROP TABLE IF EXISTS public.legal_policy_audit_log;
DROP TABLE IF EXISTS public.transaction_policy_snapshots;
DROP TABLE IF EXISTS public.legal_grievance_requests;
DROP TABLE IF EXISTS public.user_purpose_consents;
DROP TABLE IF EXISTS public.user_legal_acceptances;
DROP TABLE IF EXISTS public.legal_document_versions;
DROP TABLE IF EXISTS public.legal_documents;

ALTER TABLE public.otp_auth_login_sends
    DROP CONSTRAINT IF EXISTS otp_auth_login_sends_state_check;
ALTER TABLE public.otp_auth_login_sends
    ADD CONSTRAINT otp_auth_login_sends_state_check
    CHECK (state IN ('sending','sent','verifying','verified','failed','uncertain','expired'));
ALTER TABLE public.otp_auth_login_sends
    DROP COLUMN IF EXISTS failed_attempts;

COMMIT;
