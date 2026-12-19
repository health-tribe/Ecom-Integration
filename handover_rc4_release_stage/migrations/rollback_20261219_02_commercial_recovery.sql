-- rollback_20261219_02_commercial_recovery.sql
-- Auditable, advisory-locked rollback of a previously APPLIED club_commercial_recovery_manifests run.
-- Session GUCs:
--   SET LOCAL ht.recovery_run_key = '<run-key>';
--   SET LOCAL ht.recovery_rollback_approved_by = '<admin-uuid>';
--   SET LOCAL ht.recovery_rollback_reason = '<reason >= 8 chars>';

BEGIN;

DO $$
DECLARE
    v_run_key TEXT := TRIM(COALESCE(current_setting('ht.recovery_run_key', true), ''));
    v_actor_raw TEXT := TRIM(COALESCE(current_setting('ht.recovery_rollback_approved_by', true), ''));
    v_reason TEXT := TRIM(COALESCE(current_setting('ht.recovery_rollback_reason', true), ''));
    v_actor_id UUID;
    v_manifest RECORD;
    v_item JSONB;
BEGIN
    IF v_run_key = '' THEN
        RAISE EXCEPTION 'Rollback requires non-empty ht.recovery_run_key';
    END IF;
    IF v_actor_raw = '' THEN
        RAISE EXCEPTION 'Rollback requires ht.recovery_rollback_approved_by UUID';
    END IF;
    IF char_length(v_reason) < 8 THEN
        RAISE EXCEPTION 'Rollback requires ht.recovery_rollback_reason >= 8 chars';
    END IF;
    v_actor_id := v_actor_raw::uuid;

    PERFORM pg_advisory_xact_lock(hashtext('club_commercial_recovery'), hashtext(v_run_key));

    SELECT *
      INTO v_manifest
      FROM public.club_commercial_recovery_manifests
     WHERE recovery_run_key = v_run_key
     FOR UPDATE;

    IF v_manifest.id IS NULL THEN
        RAISE EXCEPTION 'Unknown recovery_run_key "%"', v_run_key;
    END IF;
    IF v_manifest.status <> 'APPLIED' THEN
        RAISE EXCEPTION 'Manifest "%" has status %; only APPLIED manifests can be rolled back', v_run_key, v_manifest.status;
    END IF;

    FOR v_item IN SELECT * FROM jsonb_array_elements(v_manifest.before_state_json)
    LOOP
        UPDATE public.club_membership_tiers
           SET price_paise = COALESCE((v_item->>'price_paise')::bigint, 0),
               plan_options_json = COALESCE(v_item->'plan_options_json', '[]'::jsonb),
               commercial_approved = COALESCE((v_item->>'commercial_approved')::boolean, false),
               commercial_approved_snapshot_version = NULLIF(v_item->>'commercial_approved_snapshot_version', '')::integer,
               commercial_approved_event_id = NULLIF(v_item->>'commercial_approved_event_id', '')::uuid,
               commercial_plan_digest = NULLIF(v_item->>'commercial_plan_digest', ''),
               commercial_provenance = COALESCE(NULLIF(v_item->>'commercial_provenance', ''), 'UNAPPROVED_SEED'),
               commercial_approval_details_json = jsonb_build_object('rolled_back_recovery_run_key', v_run_key, 'rolled_back_by', v_actor_id),
               updated_at = now()
         WHERE LOWER(tier_code) = LOWER(v_item->>'tier_code');
    END LOOP;

    UPDATE public.club_commercial_recovery_manifests
       SET status = 'ROLLED_BACK',
           rolled_back_at = now(),
           rolled_back_by = v_actor_id
     WHERE id = v_manifest.id;

    INSERT INTO public.stage3_config_audit_log (
        namespace, policy_key, scope_type, scope_ref, actor_user_id, action, reason, diff_json
    ) VALUES (
        'club',
        'club_ecosystem',
        'GLOBAL',
        'default',
        v_actor_id,
        'ROLLBACK_COMMERCIAL_RECOVERY',
        v_reason,
        jsonb_build_object(
            'recovery_run_key', v_run_key,
            'manifest_sha256', v_manifest.manifest_sha256,
            'restored_before_state', v_manifest.before_state_json
        )
    );
END $$;

COMMIT;
