-- rollback_20261219_02_commercial_recovery.sql
-- RC4.1 Hardened, Fail-Closed Rollback of an APPLIED club_commercial_recovery_manifests run:
--   1. Deterministic sorted tier-level advisory locks + SELECT ... FOR UPDATE prevent cross-run overlap races.
--   2. Compares live club_membership_tiers row state (ALL commercial & provenance columns) AND post-apply
--      audit logs against recorded after_state_json; fails closed on ANY post-recovery membership edit.
--   3. Restores complete pre-recovery before_state_json (including commercial_approved_by/at, updated_by/at,
--      approval details, provenance & pricing) with atomic compare-and-set (ROW_COUNT = 1).

BEGIN;

DO $$
DECLARE
    v_run_key TEXT := TRIM(COALESCE(current_setting('ht.recovery_run_key', true), ''));
    v_actor_raw TEXT := TRIM(COALESCE(current_setting('ht.recovery_rollback_approved_by', true), ''));
    v_reason TEXT := TRIM(COALESCE(current_setting('ht.recovery_rollback_reason', true), ''));
    v_actor_id UUID;
    v_manifest RECORD;
    v_lock_tier TEXT;
    v_tier_codes TEXT[];
    v_pair RECORD;
    v_live RECORD;
    v_post_edit_exists BOOLEAN := false;
    v_upd_rows INTEGER := 0;
    v_after_rec JSONB;
    v_before_rec JSONB;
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

    -- Read target tiers first (if manifest exists) or serialize by run_key then sorted tiers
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
    IF jsonb_typeof(v_manifest.before_state_json) <> 'array'
       OR jsonb_typeof(v_manifest.after_state_json) <> 'array'
       OR jsonb_array_length(v_manifest.before_state_json) <> jsonb_array_length(v_manifest.after_state_json) THEN
        RAISE EXCEPTION 'Manifest "%" has incomplete before/after state provenance; refusing rollback', v_run_key;
    END IF;

    SELECT COALESCE(array_agg(DISTINCT LOWER(b->>'tier_code') ORDER BY LOWER(b->>'tier_code')), ARRAY[]::TEXT[])
      INTO v_tier_codes
      FROM jsonb_array_elements(v_manifest.before_state_json) b
     WHERE COALESCE(b->>'tier_code', '') <> '';

    -- Deterministic sorted tier-level advisory locks + row locks before any comparison or write
    FOREACH v_lock_tier IN ARRAY v_tier_codes
    LOOP
        PERFORM pg_advisory_xact_lock(hashtext('club_commercial_recovery_tier'), hashtext(v_lock_tier));
    END LOOP;

    IF array_length(v_tier_codes, 1) IS NOT NULL THEN
        PERFORM t.tier_code
          FROM public.club_membership_tiers t
         WHERE LOWER(t.tier_code) = ANY(v_tier_codes)
         ORDER BY LOWER(t.tier_code)
         FOR UPDATE OF t;
    END IF;

    -- Pass 1 (Zero-write verification): Fail closed if ANY tier diverged from recorded after_state_json
    FOR v_pair IN
        SELECT b_item
          FROM jsonb_array_elements(v_manifest.before_state_json) b_item
         ORDER BY LOWER(COALESCE(b_item->>'tier_code', ''))
    LOOP
        v_before_rec := v_pair.b_item;
        SELECT a_item
          INTO v_after_rec
          FROM jsonb_array_elements(v_manifest.after_state_json) a_item
         WHERE LOWER(COALESCE(a_item->>'tier_code', '')) = LOWER(COALESCE(v_before_rec->>'tier_code', ''))
         LIMIT 1;

        IF v_after_rec IS NULL THEN
            RAISE EXCEPTION 'Manifest "%" missing after_state_json provenance for tier "%"', v_run_key, v_before_rec->>'tier_code';
        END IF;

        IF NOT (v_after_rec ? 'tier_type' AND v_after_rec ? 'status' AND v_after_rec ? 'price_paise'
                AND v_after_rec ? 'plan_options_json' AND v_after_rec ? 'commercial_approved'
                AND v_after_rec ? 'commercial_provenance' AND v_after_rec ? 'commercial_plan_digest') THEN
            RAISE EXCEPTION 'Manifest "%" after_state_json lacks complete provenance fields for tier "%"', v_run_key, v_before_rec->>'tier_code';
        END IF;

        SELECT t.tier_code,
               UPPER(COALESCE(t.tier_type, '')) AS tier_type,
               UPPER(COALESCE(t.status, '')) AS status,
               t.price_paise,
               COALESCE(t.plan_options_json, '[]'::jsonb) AS plan_options_json,
               t.commercial_approved,
               t.commercial_approved_by,
               t.commercial_approved_at,
               t.commercial_provenance,
               t.commercial_approved_snapshot_version,
               t.commercial_approved_event_id,
               t.commercial_plan_digest,
               COALESCE(t.commercial_approval_details_json, '{}'::jsonb) AS commercial_approval_details_json,
               t.updated_by,
               t.updated_at
          INTO v_live
          FROM public.club_membership_tiers t
         WHERE LOWER(t.tier_code) = LOWER(v_before_rec->>'tier_code')
         FOR UPDATE;

        IF v_live.tier_code IS NULL THEN
            RAISE EXCEPTION 'Target tier "%" no longer exists; refusing rollback of run_key "%"', v_before_rec->>'tier_code', v_run_key;
        END IF;

        IF v_live.tier_type IS DISTINCT FROM UPPER(COALESCE(v_after_rec->>'tier_type', ''))
           OR v_live.status IS DISTINCT FROM UPPER(COALESCE(v_after_rec->>'status', ''))
           OR v_live.price_paise IS DISTINCT FROM NULLIF(v_after_rec->>'price_paise', '')::bigint
           OR v_live.plan_options_json IS DISTINCT FROM COALESCE(v_after_rec->'plan_options_json', '[]'::jsonb)
           OR v_live.commercial_approved IS DISTINCT FROM (v_after_rec->>'commercial_approved')::boolean
           OR v_live.commercial_approved_by IS DISTINCT FROM NULLIF(v_after_rec->>'commercial_approved_by', '')::uuid
           OR v_live.commercial_approved_at IS DISTINCT FROM NULLIF(v_after_rec->>'commercial_approved_at', '')::timestamptz
           OR v_live.commercial_provenance IS DISTINCT FROM NULLIF(v_after_rec->>'commercial_provenance', '')
           OR v_live.commercial_approved_snapshot_version IS DISTINCT FROM NULLIF(v_after_rec->>'commercial_approved_snapshot_version', '')::integer
           OR v_live.commercial_approved_event_id IS DISTINCT FROM NULLIF(v_after_rec->>'commercial_approved_event_id', '')::uuid
           OR v_live.commercial_plan_digest IS DISTINCT FROM NULLIF(v_after_rec->>'commercial_plan_digest', '')
           OR v_live.commercial_approval_details_json IS DISTINCT FROM COALESCE(v_after_rec->'commercial_approval_details_json', '{}'::jsonb)
           OR v_live.updated_by IS DISTINCT FROM NULLIF(v_after_rec->>'updated_by', '')::uuid
           OR v_live.updated_at IS DISTINCT FROM NULLIF(v_after_rec->>'updated_at', '')::timestamptz THEN
            RAISE EXCEPTION 'Post-recovery divergence detected on tier "%": live row does not match manifest after_state_json; refusing rollback of run_key "%"',
                v_live.tier_code, v_run_key;
        END IF;

        SELECT EXISTS (
            SELECT 1
              FROM public.stage3_config_audit_log a
             WHERE a.namespace = 'club'
               AND a.action IN ('UPSERT_TIER', 'PUBLISH_SNAPSHOT', 'ROLLBACK_SNAPSHOT', 'DELETE_TIER')
               AND v_manifest.applied_at IS NOT NULL
               AND a.created_at >= v_manifest.applied_at
               AND LOWER(COALESCE(a.diff_json->'after'->>'tier_code', a.scope_ref, '')) = LOWER(v_live.tier_code)
        ) INTO v_post_edit_exists;

        IF v_post_edit_exists THEN
            RAISE EXCEPTION 'Post-recovery Admin audit event detected for tier "%"; refusing rollback of run_key "%"', v_live.tier_code, v_run_key;
        END IF;
    END LOOP;

    -- Pass 2: Atomic compare-and-set restoration of complete before_state_json provenance
    FOR v_pair IN
        SELECT b_item
          FROM jsonb_array_elements(v_manifest.before_state_json) b_item
         ORDER BY LOWER(COALESCE(b_item->>'tier_code', ''))
    LOOP
        v_before_rec := v_pair.b_item;
        SELECT a_item
          INTO v_after_rec
          FROM jsonb_array_elements(v_manifest.after_state_json) a_item
         WHERE LOWER(COALESCE(a_item->>'tier_code', '')) = LOWER(COALESCE(v_before_rec->>'tier_code', ''))
         LIMIT 1;

        UPDATE public.club_membership_tiers
           SET tier_type = COALESCE(NULLIF(UPPER(v_before_rec->>'tier_type'), ''), tier_type),
               status = COALESCE(NULLIF(UPPER(v_before_rec->>'status'), ''), status),
               price_paise = COALESCE((v_before_rec->>'price_paise')::bigint, 0),
               plan_options_json = COALESCE(v_before_rec->'plan_options_json', '[]'::jsonb),
               commercial_approved = COALESCE((v_before_rec->>'commercial_approved')::boolean, false),
               commercial_approved_by = NULLIF(v_before_rec->>'commercial_approved_by', '')::uuid,
               commercial_approved_at = NULLIF(v_before_rec->>'commercial_approved_at', '')::timestamptz,
               commercial_approved_snapshot_version = NULLIF(v_before_rec->>'commercial_approved_snapshot_version', '')::integer,
               commercial_approved_event_id = NULLIF(v_before_rec->>'commercial_approved_event_id', '')::uuid,
               commercial_plan_digest = NULLIF(v_before_rec->>'commercial_plan_digest', ''),
               commercial_provenance = COALESCE(NULLIF(v_before_rec->>'commercial_provenance', ''), 'UNAPPROVED_SEED'),
               commercial_approval_details_json = COALESCE(v_before_rec->'commercial_approval_details_json', '{}'::jsonb),
               updated_by = NULLIF(v_before_rec->>'updated_by', '')::uuid,
               updated_at = COALESCE(NULLIF(v_before_rec->>'updated_at', '')::timestamptz, now())
         WHERE LOWER(tier_code) = LOWER(v_before_rec->>'tier_code')
           AND price_paise IS NOT DISTINCT FROM NULLIF(v_after_rec->>'price_paise', '')::bigint
           AND COALESCE(plan_options_json, '[]'::jsonb) IS NOT DISTINCT FROM COALESCE(v_after_rec->'plan_options_json', '[]'::jsonb)
           AND commercial_plan_digest IS NOT DISTINCT FROM NULLIF(v_after_rec->>'commercial_plan_digest', '')
           AND updated_at IS NOT DISTINCT FROM NULLIF(v_after_rec->>'updated_at', '')::timestamptz;

        GET DIAGNOSTICS v_upd_rows = ROW_COUNT;
        IF v_upd_rows <> 1 THEN
            RAISE EXCEPTION 'Atomic compare-and-set failure rolling back tier "%"', v_before_rec->>'tier_code';
        END IF;
    END LOOP;

    UPDATE public.club_commercial_recovery_manifests
       SET status = 'ROLLED_BACK',
           rolled_back_at = now(),
           rolled_back_by = v_actor_id
     WHERE id = v_manifest.id
       AND status = 'APPLIED';

    GET DIAGNOSTICS v_upd_rows = ROW_COUNT;
    IF v_upd_rows <> 1 THEN
        RAISE EXCEPTION 'Concurrent manifest state transition conflict during rollback of "%"', v_run_key;
    END IF;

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
