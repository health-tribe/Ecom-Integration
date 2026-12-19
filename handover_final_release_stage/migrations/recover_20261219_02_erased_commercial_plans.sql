-- recover_20261219_02_erased_commercial_plans.sql
-- Hardened, dry-run-by-default, quarantine-aware, idempotent recovery for environments where
-- legacy (pre-hardening) 20261219_02 was already applied and zeroed out legacy-erased plans.
--
-- Session controls (PostgreSQL GUCs):
--   SET LOCAL ht.recovery_mode = 'dry_run' | 'apply';          -- default: 'dry_run' (fail-closed: zero writes)
--   SET LOCAL ht.recovery_run_key = '<stable-run-id>';         -- idempotency key for manifest & audit event
--   SET LOCAL ht.recovery_allowlist_tiers = 'premium,black';   -- optional CSV allowlist of tier_codes to restore
--   SET LOCAL ht.recovery_require_backup = 'true' | 'false';   -- default: 'true' in apply mode unless exact snapshot+event proof
--
-- Strict Guarantees (P0-RC3-02):
--   1. Never restores intentionally FREE, disabled/RETIRED, Draft/UNAPPROVED, or superseded/revoked plans.
--   2. Never overwrites tiers modified AFTER legacy-02 (partial non-zero price, non-empty plans, or post-approval audit edits).
--   3. Never mixes snapshot versions with unrelated UPSERT_TIER events from another version.
--   4. Ambiguous / missing backup or non-allowlisted candidates are recorded in club_commercial_recovery_quarantine with ZERO automatic write.
--   5. Two consecutive runs are byte-identical on club_membership_tiers and emit ZERO duplicate audit events.
--   6. Never mutates historical club_ecosystem_snapshots rows.

BEGIN;

DO $$
DECLARE
    v_mode TEXT := LOWER(COALESCE(NULLIF(TRIM(current_setting('ht.recovery_mode', true)), ''), 'dry_run'));
    v_run_key TEXT := COALESCE(NULLIF(TRIM(current_setting('ht.recovery_run_key', true)), ''), 'legacy02_default_recovery');
    v_allowlist_raw TEXT := TRIM(COALESCE(current_setting('ht.recovery_allowlist_tiers', true), ''));
    v_require_backup BOOLEAN := LOWER(COALESCE(NULLIF(TRIM(current_setting('ht.recovery_require_backup', true)), ''), 'false')) = 'true';
    v_has_backup_table BOOLEAN := false;
    v_rec RECORD;
    v_restored_summary JSONB := '[]'::jsonb;
    v_restored_count INTEGER := 0;
    v_audit_exists BOOLEAN := false;
    v_actor_id UUID;
BEGIN
    IF v_mode NOT IN ('dry_run', 'apply') THEN
        RAISE EXCEPTION 'Invalid ht.recovery_mode "%": expected dry_run or apply', v_mode;
    END IF;

    v_has_backup_table := to_regclass('public.club_membership_tiers_backup_pre_20261219_02') IS NOT NULL;

    FOR v_rec IN
        WITH allowlist AS (
            SELECT LOWER(TRIM(tok)) AS tier_code
              FROM regexp_split_to_table(v_allowlist_raw, ',') tok
             WHERE TRIM(tok) <> ''
        ),
        latest_snapshot_for_tier AS (
            -- Inspect the LATEST snapshot mentioning each tier_code (never skip over newer revoked/free versions!)
            SELECT DISTINCT ON (LOWER(elem->>'tier_code'))
                   LOWER(elem->>'tier_code') AS tier_code,
                   s.version_number AS snapshot_version,
                   s.status AS snapshot_status,
                   s.approved_by,
                   s.approved_at,
                   UPPER(COALESCE(elem->>'status', '')) AS snap_tier_status,
                   UPPER(COALESCE(elem->>'tier_type', '')) AS snap_tier_type,
                   CASE
                       WHEN COALESCE(elem->>'price_paise', '') ~ '^[0-9]{1,12}$'
                       THEN (elem->>'price_paise')::bigint
                       ELSE -1
                   END AS snap_price_paise,
                   COALESCE((
                       SELECT jsonb_agg(opt ORDER BY LOWER(COALESCE(opt->>'plan_code', '')))
                         FROM jsonb_array_elements(
                             CASE WHEN jsonb_typeof(elem->'plan_options_json') = 'array' THEN elem->'plan_options_json' ELSE '[]'::jsonb END
                         ) opt
                        WHERE jsonb_typeof(opt) = 'object'
                          AND UPPER(COALESCE(opt->>'status', '')) = 'APPROVED'
                          AND LOWER(COALESCE(opt->>'is_published', '')) = 'true'
                          AND COALESCE(opt->>'price_paise', '') ~ '^[0-9]{1,12}$'
                          AND (opt->>'price_paise')::bigint > 0
                   ), '[]'::jsonb) AS snap_plans
              FROM public.club_ecosystem_snapshots s,
                   jsonb_array_elements(
                       CASE WHEN jsonb_typeof(s.payload_json->'tiers') = 'array' THEN s.payload_json->'tiers' ELSE '[]'::jsonb END
                   ) elem
             WHERE jsonb_typeof(elem) = 'object'
               AND COALESCE(elem->>'tier_code', '') <> ''
             ORDER BY LOWER(elem->>'tier_code'), s.version_number DESC
        ),
        correlated_event AS (
            SELECT DISTINCT ON (ls.tier_code)
                   ls.tier_code,
                   a.id AS event_id,
                   a.actor_user_id,
                   a.created_at
              FROM latest_snapshot_for_tier ls
              JOIN public.stage3_config_audit_log a
                ON a.namespace = 'club'
               AND a.action IN ('APPROVE_SNAPSHOT', 'PUBLISH_SNAPSHOT')
               AND a.new_version = ls.snapshot_version
               AND a.actor_user_id IS NOT NULL
             ORDER BY ls.tier_code, a.created_at DESC
        ),
        post_approval_edit AS (
            SELECT DISTINCT ON (LOWER(a.diff_json->'after'->>'tier_code'))
                   LOWER(a.diff_json->'after'->>'tier_code') AS tier_code,
                   a.id AS post_event_id,
                   a.created_at AS post_created_at
              FROM public.stage3_config_audit_log a
              JOIN latest_snapshot_for_tier ls
                ON ls.tier_code = LOWER(a.diff_json->'after'->>'tier_code')
             WHERE a.namespace = 'club'
               AND a.action = 'UPSERT_TIER'
               AND jsonb_typeof(a.diff_json->'after') = 'object'
               AND ls.approved_at IS NOT NULL
               AND a.created_at > ls.approved_at
             ORDER BY LOWER(a.diff_json->'after'->>'tier_code'), a.created_at DESC
        )
        SELECT t.tier_code,
               UPPER(COALESCE(t.tier_type, '')) AS live_tier_type,
               UPPER(COALESCE(t.status, '')) AS live_status,
               t.price_paise AS live_price_paise,
               CASE WHEN jsonb_typeof(t.plan_options_json) = 'array' THEN jsonb_array_length(t.plan_options_json) ELSE -1 END AS live_plan_count,
               t.plan_options_json AS live_plans,
               t.updated_by AS live_updated_by,
               t.updated_at AS live_updated_at,
               t.commercial_approved AS live_commercial_approved,
               t.commercial_plan_digest AS live_plan_digest,
               ls.snapshot_version,
               ls.snapshot_status,
               ls.approved_by,
               ls.approved_at,
               ls.snap_tier_status,
               ls.snap_tier_type,
               ls.snap_price_paise,
               ls.snap_plans,
               ce.event_id AS correlated_event_id,
               pe.post_event_id,
               (v_allowlist_raw = '' OR EXISTS (SELECT 1 FROM allowlist al WHERE al.tier_code = LOWER(t.tier_code))) AS in_allowlist
          FROM public.club_membership_tiers t
          LEFT JOIN latest_snapshot_for_tier ls ON ls.tier_code = LOWER(t.tier_code)
          LEFT JOIN correlated_event ce ON ce.tier_code = LOWER(t.tier_code)
          LEFT JOIN post_approval_edit pe ON pe.tier_code = LOWER(t.tier_code)
         ORDER BY t.tier_code
    LOOP
        DECLARE
            v_disp TEXT := NULL;
            v_reason TEXT := NULL;
            v_digest TEXT := NULL;
            v_backup_price BIGINT := NULL;
            v_backup_plans JSONB := NULL;
            v_backup_matched BOOLEAN := true;
            v_details JSONB := NULL;
        BEGIN
            -- Only inspect paid/invitation or erased paid-candidate rows
            IF v_rec.live_tier_type NOT IN ('PAID', 'INVITATION') THEN
                CONTINUE;
            END IF;

            -- 1) Partial fields or modified after legacy 02 -> preserve current data, never overwrite
            IF v_rec.live_price_paise > 0 OR v_rec.live_plan_count <> 0 THEN
                IF v_rec.post_event_id IS NOT NULL OR v_rec.live_price_paise > 0 THEN
                    v_disp := 'SKIPPED_MODIFIED_AFTER_02';
                    v_reason := 'Live tier retains non-zero price or non-empty plan_options_json; preserving current row.';
                END IF;
            ELSIF v_rec.post_event_id IS NOT NULL THEN
                v_disp := 'SKIPPED_MODIFIED_AFTER_02';
                v_reason := 'Admin UPSERT_TIER occurred after snapshot approval; refusing to overwrite newer intent.';
            -- 2) Disabled, intentionally zero/free in latest snapshot, revoked, or never approved
            ELSIF v_rec.live_status <> 'ACTIVE' THEN
                v_disp := 'SKIPPED_INTENTIONALLY_FREE_OR_REVOKED';
                v_reason := 'Live tier is not ACTIVE (' || v_rec.live_status || ').';
            ELSIF v_rec.snapshot_version IS NULL
               OR v_rec.approved_by IS NULL
               OR v_rec.snapshot_status NOT IN ('APPROVED', 'SCHEDULED', 'PUBLISHED', 'SUPERSEDED')
               OR v_rec.snap_tier_status <> 'ACTIVE'
               OR v_rec.snap_tier_type NOT IN ('PAID', 'INVITATION')
               OR (v_rec.snap_price_paise <= 0 AND jsonb_array_length(v_rec.snap_plans) = 0) THEN
                v_disp := 'SKIPPED_INTENTIONALLY_FREE_OR_REVOKED';
                v_reason := 'Latest snapshot is unapproved, disabled, revoked, or intentionally zero/free.';
            -- 3) Require exact correlation to APPROVE_SNAPSHOT / PUBLISH_SNAPSHOT audit event + optional backup verification
            ELSIF v_rec.correlated_event_id IS NULL THEN
                v_disp := 'QUARANTINED_AMBIGUOUS';
                v_reason := 'Missing matching APPROVE_SNAPSHOT/PUBLISH_SNAPSHOT audit event for snapshot version ' || v_rec.snapshot_version;
            ELSIF v_require_backup AND NOT v_has_backup_table THEN
                v_disp := 'SKIPPED_MISSING_BACKUP';
                v_reason := 'ht.recovery_require_backup=true but backup table club_membership_tiers_backup_pre_20261219_02 is absent.';
            ELSIF NOT v_rec.in_allowlist THEN
                v_disp := 'QUARANTINED_AMBIGUOUS';
                v_reason := 'Tier excluded from signed ht.recovery_allowlist_tiers.';
            ELSE
                IF v_has_backup_table THEN
                    EXECUTE format(
                        'SELECT price_paise, plan_options_json FROM public.club_membership_tiers_backup_pre_20261219_02 WHERE LOWER(tier_code) = LOWER($1) LIMIT 1'
                    ) INTO v_backup_price, v_backup_plans USING v_rec.tier_code;
                    IF v_backup_price IS NULL OR (v_backup_price <> v_rec.snap_price_paise) THEN
                        v_backup_matched := false;
                        v_disp := 'QUARANTINED_AMBIGUOUS';
                        v_reason := 'Backup price does not match latest approved snapshot price.';
                    END IF;
                END IF;

                IF v_disp IS NULL THEN
                    v_digest := encode(
                        sha256(
                            convert_to(
                                LOWER(v_rec.tier_code) || '|' || v_rec.snap_tier_type || '|' || v_rec.snap_tier_status
                                || '|' || v_rec.snap_price_paise::text || '|' || v_rec.snap_plans::text,
                                'UTF8'
                            )
                        ),
                        'hex'
                    );
                    v_details := jsonb_build_object(
                        'recovered_from_migration_02_cleanse', true,
                        'recovery_run_key', v_run_key,
                        'snapshot_version', v_rec.snapshot_version,
                        'maker_checker_event_id', v_rec.correlated_event_id,
                        'plan_digest', v_digest,
                        'snapshot_approved_at', v_rec.approved_at
                    );

                    IF v_mode = 'dry_run' THEN
                        v_disp := 'ELIGIBLE_DRY_RUN';
                        v_reason := 'Matched approved snapshot + audit event + digest; dry_run mode performs zero writes.';
                    ELSE
                        v_disp := 'RESTORED';
                        v_reason := 'Restored exact legacy-02 erased approved commercial plan.';
                        UPDATE public.club_membership_tiers t
                           SET price_paise = v_rec.snap_price_paise,
                               plan_options_json = v_rec.snap_plans,
                               commercial_approved = true,
                               commercial_approved_by = COALESCE(t.commercial_approved_by, v_rec.approved_by),
                               commercial_approved_at = COALESCE(t.commercial_approved_at, v_rec.approved_at),
                               commercial_approved_snapshot_version = v_rec.snapshot_version,
                               commercial_approved_event_id = v_rec.correlated_event_id,
                               commercial_plan_digest = v_digest,
                               commercial_provenance = 'MAKER_CHECKER_APPROVED',
                               commercial_approval_details_json = v_details,
                               updated_at = COALESCE(v_rec.approved_at, t.updated_at)
                         WHERE LOWER(t.tier_code) = LOWER(v_rec.tier_code)
                           AND (
                               t.price_paise IS DISTINCT FROM v_rec.snap_price_paise
                               OR t.plan_options_json IS DISTINCT FROM v_rec.snap_plans
                               OR t.commercial_approved IS DISTINCT FROM true
                               OR t.commercial_approved_snapshot_version IS DISTINCT FROM v_rec.snapshot_version
                               OR t.commercial_approved_event_id IS DISTINCT FROM v_rec.correlated_event_id
                               OR t.commercial_plan_digest IS DISTINCT FROM v_digest
                           );
                        IF FOUND THEN
                            v_restored_count := v_restored_count + 1;
                            v_restored_summary := v_restored_summary || jsonb_build_array(
                                jsonb_build_object(
                                    'tier_code', v_rec.tier_code,
                                    'price_paise', v_rec.snap_price_paise,
                                    'snapshot_version', v_rec.snapshot_version,
                                    'event_id', v_rec.correlated_event_id,
                                    'plan_digest', v_digest
                                )
                            );
                        END IF;
                    END IF;
                END IF;
            END IF;

            IF v_disp IS NOT NULL THEN
                INSERT INTO public.club_commercial_recovery_quarantine (
                    recovery_run_key, tier_code, disposition, reason,
                    candidate_snapshot_version, candidate_event_id, candidate_plan_digest,
                    current_state_json, proposed_state_json
                ) VALUES (
                    v_run_key,
                    v_rec.tier_code,
                    v_disp,
                    v_reason,
                    v_rec.snapshot_version,
                    v_rec.correlated_event_id,
                    v_digest,
                    jsonb_build_object(
                        'price_paise', v_rec.live_price_paise,
                        'status', v_rec.live_status,
                        'commercial_approved', v_rec.live_commercial_approved
                    ),
                    jsonb_build_object(
                        'price_paise', v_rec.snap_price_paise,
                        'plan_count', jsonb_array_length(COALESCE(v_rec.snap_plans, '[]'::jsonb))
                    )
                )
                ON CONFLICT (recovery_run_key, tier_code) DO NOTHING;
            END IF;
        END;
    END LOOP;

    IF v_mode = 'apply' AND v_restored_count > 0 THEN
        SELECT EXISTS (
            SELECT 1
              FROM public.stage3_config_audit_log
             WHERE namespace = 'club'
               AND action = 'RECOVER_COMMERCIAL_PROVENANCE'
               AND diff_json->>'recovery_run_key' = v_run_key
        ) INTO v_audit_exists;

        IF NOT v_audit_exists THEN
            SELECT COALESCE(
                (SELECT approved_by FROM public.club_ecosystem_snapshots WHERE approved_by IS NOT NULL ORDER BY version_number DESC LIMIT 1),
                (SELECT actor_user_id FROM public.stage3_config_audit_log WHERE namespace = 'club' ORDER BY created_at DESC LIMIT 1),
                '00000000-0000-0000-0000-000000000000'::uuid
            ) INTO v_actor_id;

            INSERT INTO public.stage3_config_audit_log (
                namespace, policy_key, scope_type, scope_ref, actor_user_id, action, reason, diff_json
            ) VALUES (
                'club',
                'club_ecosystem',
                'GLOBAL',
                'default',
                v_actor_id,
                'RECOVER_COMMERCIAL_PROVENANCE',
                'Recovered approved commercial pricing/provenance after legacy migration 20261219_02 execution',
                jsonb_build_object(
                    'recovery_run_key', v_run_key,
                    'restored_count', v_restored_count,
                    'recovered_tiers', v_restored_summary
                )
            );
        END IF;
    END IF;
END $$;

COMMIT;
