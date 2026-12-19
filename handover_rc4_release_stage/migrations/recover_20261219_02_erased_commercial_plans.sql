-- recover_20261219_02_erased_commercial_plans.sql
-- RC4.1 Final Hardened Recovery for legacy pre-hardening 20261219_02 environments:
--   1. Dry-run is strictly default AND performs ZERO persistent database writes (session pg_temp manifest + NOTICE only).
--   2. Backup verification CANNOT be bypassed by ht.recovery_require_backup='false' alone:
--        - Any bypass of missing backup requires ht.recovery_exact_provenance_exception='true' AND reason >= 10 chars,
--        - AND in apply mode, exact_provenance_exception + exact exception_reason MUST match the APPROVED manifest!
--        - Whenever club_membership_tiers_backup_pre_20261219_02 exists, full plan JSON/price/tier/status/digest
--          verification ALWAYS runs.
--   3. Concurrency-safe across BOTH identical and different overlapping run_keys via sorted tier-level advisory
--      locks + SELECT ... FOR UPDATE OF t + atomic compare-and-set (ROW_COUNT = 1).
--   4. Captures complete before_state_json and RETURNING after_state_json provenance (including approved_by/at,
--      updated_by/at, approval details) into club_commercial_recovery_manifests.

BEGIN;

CREATE TEMP TABLE IF NOT EXISTS pg_temp.rc4_recovery_dry_run_manifest (
    recovery_run_key TEXT NOT NULL,
    tier_code TEXT NOT NULL,
    disposition TEXT NOT NULL,
    reason TEXT NOT NULL,
    candidate_snapshot_version INTEGER,
    candidate_event_id UUID,
    candidate_plan_digest TEXT,
    proposed_price_paise BIGINT,
    proposed_plans_json JSONB,
    manifest_sha256 TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
) ON COMMIT PRESERVE ROWS;

TRUNCATE TABLE pg_temp.rc4_recovery_dry_run_manifest;

DO $$
DECLARE
    v_mode TEXT := LOWER(COALESCE(NULLIF(TRIM(current_setting('ht.recovery_mode', true)), ''), 'dry_run'));
    v_run_key TEXT := COALESCE(NULLIF(TRIM(current_setting('ht.recovery_run_key', true)), ''), 'legacy02_default_recovery');
    v_allowlist_raw TEXT := TRIM(COALESCE(current_setting('ht.recovery_allowlist_tiers', true), ''));
    v_require_backup BOOLEAN := LOWER(COALESCE(NULLIF(TRIM(current_setting('ht.recovery_require_backup', true)), ''), 'true')) = 'true';
    v_exact_exception BOOLEAN := LOWER(COALESCE(NULLIF(TRIM(current_setting('ht.recovery_exact_provenance_exception', true)), ''), 'false')) = 'true';
    v_exception_reason TEXT := TRIM(COALESCE(current_setting('ht.recovery_exception_reason', true), ''));
    v_expected_manifest_sha256 TEXT := LOWER(TRIM(COALESCE(current_setting('ht.recovery_manifest_sha256', true), '')));
    v_approved_by_raw TEXT := TRIM(COALESCE(current_setting('ht.recovery_approved_by', true), ''));
    v_has_backup_table BOOLEAN := false;
    v_allowlist_arr TEXT[] := ARRAY[]::TEXT[];
    v_lock_tier TEXT;
    v_rec RECORD;
    v_after_row RECORD;
    v_candidates JSONB := '[]'::jsonb;
    v_eligible_canon JSONB := '[]'::jsonb;
    v_computed_manifest_sha256 TEXT;
    v_manifest RECORD;
    v_manifest_status TEXT := '';
    v_manifest_allowlist TEXT[];
    v_before_state JSONB := '[]'::jsonb;
    v_after_state JSONB := '[]'::jsonb;
    v_restored_summary JSONB := '[]'::jsonb;
    v_restored_count INTEGER := 0;
    v_upd_rows INTEGER := 0;
    v_audit_exists BOOLEAN := false;
    v_allow_exception_bypass BOOLEAN := false;
BEGIN
    IF v_mode NOT IN ('dry_run', 'apply') THEN
        RAISE EXCEPTION 'Invalid ht.recovery_mode "%": expected dry_run or apply', v_mode;
    END IF;

    SELECT COALESCE(array_agg(DISTINCT LOWER(TRIM(tok)) ORDER BY LOWER(TRIM(tok))), ARRAY[]::TEXT[])
      INTO v_allowlist_arr
      FROM regexp_split_to_table(v_allowlist_raw, ',') tok
     WHERE TRIM(tok) <> '';

    IF NOT v_require_backup AND NOT v_exact_exception THEN
        RAISE EXCEPTION 'Backup verification cannot be disabled without explicit ht.recovery_exact_provenance_exception=true and documented ht.recovery_exception_reason';
    END IF;

    IF v_exact_exception AND char_length(v_exception_reason) < 10 THEN
        RAISE EXCEPTION 'Exact provenance exception requires ht.recovery_exception_reason >= 10 chars';
    END IF;

    IF v_mode = 'apply' THEN
        IF array_length(v_allowlist_arr, 1) IS NULL THEN
            RAISE EXCEPTION 'Apply mode requires a non-empty explicit ht.recovery_allowlist_tiers list';
        END IF;

        -- Deterministic tier-level advisory locks BEFORE manifest/tier reads serialize concurrent overlapping runs
        FOREACH v_lock_tier IN ARRAY v_allowlist_arr
        LOOP
            PERFORM pg_advisory_xact_lock(hashtext('club_commercial_recovery_tier'), hashtext(v_lock_tier));
        END LOOP;
        PERFORM pg_advisory_xact_lock(hashtext('club_commercial_recovery'), hashtext(v_run_key));

        SELECT *
          INTO v_manifest
          FROM public.club_commercial_recovery_manifests
         WHERE recovery_run_key = v_run_key
         FOR UPDATE;

        IF v_manifest.id IS NULL THEN
            RAISE EXCEPTION 'Missing approved recovery manifest in club_commercial_recovery_manifests for run_key "%"', v_run_key;
        END IF;
        v_manifest_status := v_manifest.status;
        IF v_manifest_status = 'ROLLED_BACK' THEN
            RAISE EXCEPTION 'Recovery manifest "%" was ROLLED_BACK and cannot be reapplied', v_run_key;
        END IF;
        IF v_expected_manifest_sha256 <> '' AND v_expected_manifest_sha256 <> v_manifest.manifest_sha256 THEN
            RAISE EXCEPTION 'Manifest SHA-256 mismatch (session vs stored manifest) for run_key "%"', v_run_key;
        END IF;
        SELECT COALESCE(array_agg(LOWER(x) ORDER BY LOWER(x)), ARRAY[]::TEXT[])
          INTO v_manifest_allowlist
          FROM jsonb_array_elements_text(v_manifest.allowlist_tiers_json) x;
        IF v_manifest_allowlist IS DISTINCT FROM v_allowlist_arr THEN
            RAISE EXCEPTION 'Session allowlist does not match approved manifest allowlist for run_key "%"', v_run_key;
        END IF;
        IF v_approved_by_raw <> '' AND v_approved_by_raw::uuid IS DISTINCT FROM v_manifest.approved_by THEN
            RAISE EXCEPTION 'ht.recovery_approved_by does not match manifest.approved_by for run_key "%"', v_run_key;
        END IF;

        -- Validate BOTH session exception settings AND manifest authorization symmetrically
        IF v_exact_exception AND NOT v_manifest.exact_provenance_exception THEN
            RAISE EXCEPTION 'Approved manifest "%" did not authorize exact_provenance_exception', v_run_key;
        END IF;
        IF v_manifest.exact_provenance_exception THEN
            IF NOT v_exact_exception THEN
                RAISE EXCEPTION 'Manifest "%" requires explicit session ht.recovery_exact_provenance_exception=true and matching exception reason', v_run_key;
            END IF;
            IF btrim(COALESCE(v_manifest.exception_reason, '')) <> v_exception_reason
               OR char_length(v_exception_reason) < 10 THEN
                RAISE EXCEPTION 'Session ht.recovery_exception_reason does not match approved manifest exception_reason for run_key "%"', v_run_key;
            END IF;
        END IF;

        v_allow_exception_bypass := (v_manifest.exact_provenance_exception IS TRUE AND v_exact_exception IS TRUE);
    ELSE
        PERFORM pg_advisory_xact_lock(hashtext('club_commercial_recovery'), hashtext(v_run_key));
        v_allow_exception_bypass := (v_exact_exception IS TRUE AND char_length(v_exception_reason) >= 10);
    END IF;

    v_has_backup_table := to_regclass('public.club_membership_tiers_backup_pre_20261219_02') IS NOT NULL;

    -- Lock target allowlisted tier rows in deterministic tier_code order during apply
    IF v_mode = 'apply' THEN
        PERFORM t.tier_code
          FROM public.club_membership_tiers t
         WHERE LOWER(t.tier_code) = ANY(v_allowlist_arr)
         ORDER BY LOWER(t.tier_code)
         FOR UPDATE OF t;
    END IF;

    FOR v_rec IN
        WITH latest_snapshot_for_tier AS (
            SELECT DISTINCT ON (LOWER(elem->>'tier_code'))
                   LOWER(elem->>'tier_code') AS tier_code,
                   s.version_number AS snapshot_version,
                   s.status AS snapshot_status,
                   s.approved_by,
                   s.approved_at,
                   s.payload_sha256 AS snapshot_payload_sha256,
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
               t.commercial_approved_by AS live_commercial_approved_by,
               t.commercial_approved_at AS live_commercial_approved_at,
               t.commercial_provenance AS live_provenance,
               t.commercial_approved_snapshot_version AS live_snap_ver,
               t.commercial_approved_event_id AS live_event_id,
               t.commercial_plan_digest AS live_plan_digest,
               t.commercial_approval_details_json AS live_approval_details_json,
               ls.snapshot_version,
               ls.snapshot_status,
               ls.approved_by,
               ls.approved_at,
               ls.snapshot_payload_sha256,
               ls.snap_tier_status,
               ls.snap_tier_type,
               ls.snap_price_paise,
               ls.snap_plans,
               ce.event_id AS correlated_event_id,
               pe.post_event_id,
               (array_length(v_allowlist_arr, 1) IS NULL OR LOWER(t.tier_code) = ANY(v_allowlist_arr)) AS in_allowlist
          FROM public.club_membership_tiers t
          LEFT JOIN latest_snapshot_for_tier ls ON ls.tier_code = LOWER(t.tier_code)
          LEFT JOIN correlated_event ce ON ce.tier_code = LOWER(t.tier_code)
          LEFT JOIN post_approval_edit pe ON pe.tier_code = LOWER(t.tier_code)
         ORDER BY LOWER(t.tier_code)
    LOOP
        DECLARE
            v_disp TEXT := NULL;
            v_reason TEXT := NULL;
            v_digest TEXT := NULL;
            v_backup_row RECORD;
            v_backup_plans_norm JSONB := '[]'::jsonb;
            v_backup_digest TEXT := NULL;
            v_already_applied BOOLEAN := false;
            v_applied_by_this_run BOOLEAN := false;
        BEGIN
            IF v_rec.live_tier_type NOT IN ('PAID', 'INVITATION') THEN
                CONTINUE;
            END IF;

            IF v_rec.snap_tier_status = 'ACTIVE' AND v_rec.snap_tier_type IN ('PAID', 'INVITATION') AND v_rec.snap_price_paise >= 0 THEN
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
            END IF;

            v_applied_by_this_run := (
                COALESCE(v_rec.live_approval_details_json->>'recovery_run_key', '') = v_run_key
                AND v_mode = 'apply'
                AND v_manifest_status = 'APPLIED'
            );

            v_already_applied := (
                v_applied_by_this_run
                AND v_digest IS NOT NULL
                AND v_rec.live_price_paise IS NOT DISTINCT FROM v_rec.snap_price_paise
                AND v_rec.live_plans IS NOT DISTINCT FROM v_rec.snap_plans
                AND v_rec.live_commercial_approved IS TRUE
                AND v_rec.live_snap_ver IS NOT DISTINCT FROM v_rec.snapshot_version
                AND v_rec.live_event_id IS NOT DISTINCT FROM v_rec.correlated_event_id
                AND v_rec.live_plan_digest IS NOT DISTINCT FROM v_digest
            );

            IF v_already_applied THEN
                v_disp := 'RESTORED';
                v_reason := 'Tier already matches approved snapshot + event + digest under same recovery_run_key (idempotent).';
                v_eligible_canon := v_eligible_canon || jsonb_build_array(
                    jsonb_build_object(
                        'tier_code', LOWER(v_rec.tier_code),
                        'snapshot_version', v_rec.snapshot_version,
                        'event_id', v_rec.correlated_event_id,
                        'price_paise', v_rec.snap_price_paise,
                        'plans_sha256', encode(sha256(convert_to(v_rec.snap_plans::text, 'UTF8')), 'hex'),
                        'plan_digest', v_digest
                    )
                );
            ELSIF v_rec.live_price_paise > 0 OR v_rec.live_plan_count <> 0 THEN
                v_disp := 'SKIPPED_MODIFIED_AFTER_02';
                v_reason := 'Live tier retains non-zero price or non-empty plan_options_json (or was already recovered by another run); preserving current row.';
            ELSIF v_rec.post_event_id IS NOT NULL THEN
                v_disp := 'SKIPPED_MODIFIED_AFTER_02';
                v_reason := 'Admin UPSERT_TIER occurred after snapshot approval; refusing to overwrite newer intent.';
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
            ELSIF v_rec.correlated_event_id IS NULL OR v_digest IS NULL THEN
                v_disp := 'QUARANTINED_AMBIGUOUS';
                v_reason := 'Missing matching APPROVE_SNAPSHOT/PUBLISH_SNAPSHOT audit event or valid plan digest.';
            ELSIF NOT v_has_backup_table AND NOT v_allow_exception_bypass THEN
                v_disp := 'SKIPPED_MISSING_BACKUP';
                v_reason := 'Backup table club_membership_tiers_backup_pre_20261219_02 is missing and no manifest-approved exact provenance exception is active.';
            ELSIF NOT v_rec.in_allowlist THEN
                v_disp := 'QUARANTINED_AMBIGUOUS';
                v_reason := 'Tier excluded from explicit ht.recovery_allowlist_tiers.';
            ELSE
                IF v_has_backup_table THEN
                    EXECUTE format(
                        'SELECT LOWER(tier_code) AS tier_code, UPPER(COALESCE(tier_type, '''')) AS tier_type,
                                UPPER(COALESCE(status, '''')) AS status, price_paise, plan_options_json
                           FROM public.club_membership_tiers_backup_pre_20261219_02
                          WHERE LOWER(tier_code) = LOWER($1) LIMIT 1'
                    ) INTO v_backup_row USING v_rec.tier_code;

                    IF v_backup_row.tier_code IS NULL THEN
                        IF NOT v_allow_exception_bypass THEN
                            v_disp := 'SKIPPED_MISSING_BACKUP';
                            v_reason := 'Tier missing from pre-02 backup table without manifest-approved provenance exception.';
                        END IF;
                    ELSE
                        SELECT COALESCE(jsonb_agg(opt ORDER BY LOWER(COALESCE(opt->>'plan_code', ''))), '[]'::jsonb)
                          INTO v_backup_plans_norm
                          FROM jsonb_array_elements(
                              CASE WHEN jsonb_typeof(v_backup_row.plan_options_json) = 'array' THEN v_backup_row.plan_options_json ELSE '[]'::jsonb END
                          ) opt
                         WHERE jsonb_typeof(opt) = 'object'
                           AND UPPER(COALESCE(opt->>'status', '')) = 'APPROVED'
                           AND LOWER(COALESCE(opt->>'is_published', '')) = 'true'
                           AND COALESCE(opt->>'price_paise', '') ~ '^[0-9]{1,12}$'
                           AND (opt->>'price_paise')::bigint > 0;

                        v_backup_digest := encode(
                            sha256(
                                convert_to(
                                    LOWER(v_backup_row.tier_code) || '|' || v_backup_row.tier_type || '|' || v_backup_row.status
                                    || '|' || COALESCE(v_backup_row.price_paise, -1)::text || '|' || v_backup_plans_norm::text,
                                    'UTF8'
                                )
                            ),
                            'hex'
                        );

                        IF v_backup_row.price_paise IS DISTINCT FROM v_rec.snap_price_paise
                           OR v_backup_row.tier_type IS DISTINCT FROM v_rec.snap_tier_type
                           OR v_backup_row.status IS DISTINCT FROM v_rec.snap_tier_status
                           OR v_backup_plans_norm IS DISTINCT FROM v_rec.snap_plans
                           OR v_backup_digest IS DISTINCT FROM v_digest THEN
                            v_disp := 'QUARANTINED_AMBIGUOUS';
                            v_reason := 'Backup row (plan JSON, price, tier_type, status, or digest) mismatches approved snapshot.';
                        END IF;
                    END IF;
                END IF;

                IF v_disp IS NULL THEN
                    v_disp := CASE WHEN v_mode = 'dry_run' THEN 'ELIGIBLE_DRY_RUN' ELSE 'RESTORED' END;
                    v_reason := CASE
                        WHEN v_mode = 'dry_run' THEN 'Matched backup/provenance + approved snapshot + event + digest; zero persistent writes in dry_run.'
                        ELSE 'Restored under approved manifest with full plan JSON, version & digest correlation.'
                    END;
                    v_eligible_canon := v_eligible_canon || jsonb_build_array(
                        jsonb_build_object(
                            'tier_code', LOWER(v_rec.tier_code),
                            'snapshot_version', v_rec.snapshot_version,
                            'event_id', v_rec.correlated_event_id,
                            'price_paise', v_rec.snap_price_paise,
                            'plans_sha256', encode(sha256(convert_to(v_rec.snap_plans::text, 'UTF8')), 'hex'),
                            'plan_digest', v_digest
                        )
                    );
                END IF;
            END IF;

            IF v_disp IS NOT NULL THEN
                v_candidates := v_candidates || jsonb_build_array(
                    jsonb_build_object(
                        'tier_code', v_rec.tier_code,
                        'disposition', v_disp,
                        'reason', v_reason,
                        'snapshot_version', v_rec.snapshot_version,
                        'event_id', v_rec.correlated_event_id,
                        'plan_digest', v_digest,
                        'snap_price_paise', v_rec.snap_price_paise,
                        'snap_plans', v_rec.snap_plans,
                        'snap_tier_type', v_rec.snap_tier_type,
                        'snap_tier_status', v_rec.snap_tier_status,
                        'approved_by', v_rec.approved_by,
                        'approved_at', v_rec.approved_at,
                        'live_tier_type', v_rec.live_tier_type,
                        'live_price_paise', v_rec.live_price_paise,
                        'live_plans', v_rec.live_plans,
                        'live_status', v_rec.live_status,
                        'live_commercial_approved', v_rec.live_commercial_approved,
                        'live_commercial_approved_by', v_rec.live_commercial_approved_by,
                        'live_commercial_approved_at', v_rec.live_commercial_approved_at,
                        'live_provenance', v_rec.live_provenance,
                        'live_snap_ver', v_rec.live_snap_ver,
                        'live_event_id', v_rec.live_event_id,
                        'live_plan_digest', v_rec.live_plan_digest,
                        'live_approval_details_json', COALESCE(v_rec.live_approval_details_json, '{}'::jsonb),
                        'live_updated_by', v_rec.live_updated_by,
                        'live_updated_at', v_rec.live_updated_at,
                        'already_applied', v_already_applied
                    )
                );
            END IF;
        END;
    END LOOP;

    v_computed_manifest_sha256 := encode(
        sha256(convert_to(v_eligible_canon::text || '|' || COALESCE(array_to_string(v_allowlist_arr, ','), ''), 'UTF8')),
        'hex'
    );

    IF v_mode = 'dry_run' THEN
        FOR v_rec IN SELECT * FROM jsonb_to_recordset(v_candidates) AS x(
            tier_code TEXT, disposition TEXT, reason TEXT, snapshot_version INTEGER,
            event_id UUID, plan_digest TEXT, snap_price_paise BIGINT, snap_plans JSONB
        )
        LOOP
            INSERT INTO pg_temp.rc4_recovery_dry_run_manifest (
                recovery_run_key, tier_code, disposition, reason,
                candidate_snapshot_version, candidate_event_id, candidate_plan_digest,
                proposed_price_paise, proposed_plans_json, manifest_sha256
            ) VALUES (
                v_run_key, v_rec.tier_code, v_rec.disposition, v_rec.reason,
                v_rec.snapshot_version, v_rec.event_id, v_rec.plan_digest,
                v_rec.snap_price_paise, v_rec.snap_plans, v_computed_manifest_sha256
            );
        END LOOP;
        RAISE NOTICE 'RC4_DRY_RUN_MANIFEST %', jsonb_build_object(
            'recovery_run_key', v_run_key,
            'manifest_sha256', v_computed_manifest_sha256,
            'eligible_count', jsonb_array_length(v_eligible_canon),
            'allowlist', to_jsonb(v_allowlist_arr),
            'exact_provenance_exception', v_allow_exception_bypass
        )::text;
        RETURN;
    END IF;

    IF v_manifest.manifest_sha256 <> v_computed_manifest_sha256 THEN
        RAISE EXCEPTION 'Live DB state manifest_sha256 (%) differs from approved manifest (%) for run_key "%"',
            v_computed_manifest_sha256, v_manifest.manifest_sha256, v_run_key;
    END IF;

    -- Perform atomic CAS transactional updates & record FULL before/after provenance
    FOR v_rec IN SELECT * FROM jsonb_to_recordset(v_candidates) AS x(
        tier_code TEXT, disposition TEXT, reason TEXT, snapshot_version INTEGER,
        event_id UUID, plan_digest TEXT, snap_price_paise BIGINT, snap_plans JSONB,
        snap_tier_type TEXT, snap_tier_status TEXT,
        approved_by UUID, approved_at TIMESTAMPTZ,
        live_tier_type TEXT, live_price_paise BIGINT, live_plans JSONB, live_status TEXT,
        live_commercial_approved BOOLEAN, live_commercial_approved_by UUID, live_commercial_approved_at TIMESTAMPTZ,
        live_provenance TEXT, live_snap_ver INTEGER, live_event_id UUID, live_plan_digest TEXT,
        live_approval_details_json JSONB, live_updated_by UUID, live_updated_at TIMESTAMPTZ,
        already_applied BOOLEAN
    )
    LOOP
        IF v_rec.disposition = 'RESTORED' AND NOT v_rec.already_applied THEN
            v_before_state := v_before_state || jsonb_build_array(
                jsonb_build_object(
                    'tier_code', v_rec.tier_code,
                    'tier_type', v_rec.live_tier_type,
                    'status', v_rec.live_status,
                    'price_paise', v_rec.live_price_paise,
                    'plan_options_json', COALESCE(v_rec.live_plans, '[]'::jsonb),
                    'commercial_approved', v_rec.live_commercial_approved,
                    'commercial_approved_by', v_rec.live_commercial_approved_by,
                    'commercial_approved_at', v_rec.live_commercial_approved_at,
                    'commercial_provenance', COALESCE(v_rec.live_provenance, 'UNAPPROVED_SEED'),
                    'commercial_approved_snapshot_version', v_rec.live_snap_ver,
                    'commercial_approved_event_id', v_rec.live_event_id,
                    'commercial_plan_digest', v_rec.live_plan_digest,
                    'commercial_approval_details_json', COALESCE(v_rec.live_approval_details_json, '{}'::jsonb),
                    'updated_by', v_rec.live_updated_by,
                    'updated_at', v_rec.live_updated_at
                )
            );

            UPDATE public.club_membership_tiers t
               SET price_paise = v_rec.snap_price_paise,
                   plan_options_json = v_rec.snap_plans,
                   commercial_approved = true,
                   commercial_approved_by = COALESCE(t.commercial_approved_by, v_rec.approved_by),
                   commercial_approved_at = COALESCE(t.commercial_approved_at, v_rec.approved_at),
                   commercial_approved_snapshot_version = v_rec.snapshot_version,
                   commercial_approved_event_id = v_rec.event_id,
                   commercial_plan_digest = v_rec.plan_digest,
                   commercial_provenance = 'MAKER_CHECKER_APPROVED',
                   commercial_approval_details_json = jsonb_build_object(
                       'recovered_from_migration_02_cleanse', true,
                       'recovery_run_key', v_run_key,
                       'manifest_sha256', v_computed_manifest_sha256,
                       'snapshot_version', v_rec.snapshot_version,
                       'maker_checker_event_id', v_rec.event_id,
                       'plan_digest', v_rec.plan_digest,
                       'snapshot_approved_at', v_rec.approved_at
                   ),
                   updated_at = COALESCE(v_rec.approved_at, t.updated_at)
             WHERE LOWER(t.tier_code) = LOWER(v_rec.tier_code)
               AND t.price_paise IS NOT DISTINCT FROM v_rec.live_price_paise
               AND t.plan_options_json IS NOT DISTINCT FROM v_rec.live_plans
               AND UPPER(COALESCE(t.status, '')) IS NOT DISTINCT FROM v_rec.live_status
               AND t.commercial_approved IS NOT DISTINCT FROM v_rec.live_commercial_approved
               AND t.commercial_plan_digest IS NOT DISTINCT FROM v_rec.live_plan_digest
               AND t.updated_at IS NOT DISTINCT FROM v_rec.live_updated_at
            RETURNING t.tier_code, t.tier_type, t.status, t.price_paise, t.plan_options_json,
                      t.commercial_approved, t.commercial_approved_by, t.commercial_approved_at,
                      t.commercial_provenance, t.commercial_approved_snapshot_version,
                      t.commercial_approved_event_id, t.commercial_plan_digest,
                      t.commercial_approval_details_json, t.updated_by, t.updated_at
              INTO v_after_row;

            GET DIAGNOSTICS v_upd_rows = ROW_COUNT;
            IF v_upd_rows <> 1 THEN
                RAISE EXCEPTION 'Concurrent compare-and-set failure applying commercial recovery on tier "%"', v_rec.tier_code;
            END IF;

            v_restored_count := v_restored_count + 1;
            v_restored_summary := v_restored_summary || jsonb_build_array(
                jsonb_build_object(
                    'tier_code', v_rec.tier_code,
                    'price_paise', v_rec.snap_price_paise,
                    'snapshot_version', v_rec.snapshot_version,
                    'event_id', v_rec.event_id,
                    'plan_digest', v_rec.plan_digest
                )
            );
            v_after_state := v_after_state || jsonb_build_array(
                jsonb_build_object(
                    'tier_code', v_after_row.tier_code,
                    'tier_type', UPPER(COALESCE(v_after_row.tier_type, '')),
                    'status', UPPER(COALESCE(v_after_row.status, '')),
                    'price_paise', v_after_row.price_paise,
                    'plan_options_json', COALESCE(v_after_row.plan_options_json, '[]'::jsonb),
                    'commercial_approved', v_after_row.commercial_approved,
                    'commercial_approved_by', v_after_row.commercial_approved_by,
                    'commercial_approved_at', v_after_row.commercial_approved_at,
                    'commercial_provenance', v_after_row.commercial_provenance,
                    'commercial_approved_snapshot_version', v_after_row.commercial_approved_snapshot_version,
                    'commercial_approved_event_id', v_after_row.commercial_approved_event_id,
                    'commercial_plan_digest', v_after_row.commercial_plan_digest,
                    'commercial_approval_details_json', COALESCE(v_after_row.commercial_approval_details_json, '{}'::jsonb),
                    'updated_by', v_after_row.updated_by,
                    'updated_at', v_after_row.updated_at
                )
            );
        END IF;

        INSERT INTO public.club_commercial_recovery_quarantine (
            recovery_run_key, tier_code, disposition, reason,
            candidate_snapshot_version, candidate_event_id, candidate_plan_digest,
            current_state_json, proposed_state_json
        ) VALUES (
            v_run_key,
            v_rec.tier_code,
            v_rec.disposition,
            v_rec.reason,
            v_rec.snapshot_version,
            v_rec.event_id,
            v_rec.plan_digest,
            jsonb_build_object('price_paise', v_rec.live_price_paise, 'status', v_rec.live_status, 'commercial_approved', v_rec.live_commercial_approved),
            jsonb_build_object('price_paise', v_rec.snap_price_paise, 'plan_count', jsonb_array_length(COALESCE(v_rec.snap_plans, '[]'::jsonb)))
        )
        ON CONFLICT (recovery_run_key, tier_code) DO UPDATE
           SET disposition = EXCLUDED.disposition,
               reason = EXCLUDED.reason,
               candidate_snapshot_version = EXCLUDED.candidate_snapshot_version,
               candidate_event_id = EXCLUDED.candidate_event_id,
               candidate_plan_digest = EXCLUDED.candidate_plan_digest,
               current_state_json = EXCLUDED.current_state_json,
               proposed_state_json = EXCLUDED.proposed_state_json;
    END LOOP;

    IF v_manifest.status = 'APPROVED' THEN
        UPDATE public.club_commercial_recovery_manifests
           SET status = 'APPLIED',
               applied_count = v_restored_count,
               before_state_json = v_before_state,
               after_state_json = v_after_state,
               applied_at = now()
         WHERE id = v_manifest.id
           AND status = 'APPROVED';
        GET DIAGNOSTICS v_upd_rows = ROW_COUNT;
        IF v_upd_rows <> 1 THEN
            RAISE EXCEPTION 'Manifest "%" state transition conflict during apply', v_run_key;
        END IF;
    END IF;

    IF v_restored_count > 0 THEN
        SELECT EXISTS (
            SELECT 1
              FROM public.stage3_config_audit_log
             WHERE namespace = 'club'
               AND action = 'RECOVER_COMMERCIAL_PROVENANCE'
               AND diff_json->>'recovery_run_key' = v_run_key
        ) INTO v_audit_exists;

        IF NOT v_audit_exists THEN
            INSERT INTO public.stage3_config_audit_log (
                namespace, policy_key, scope_type, scope_ref, actor_user_id, action, reason, diff_json
            ) VALUES (
                'club',
                'club_ecosystem',
                'GLOBAL',
                'default',
                v_manifest.approved_by,
                'RECOVER_COMMERCIAL_PROVENANCE',
                'Recovered approved commercial pricing/provenance under manifest ' || v_computed_manifest_sha256,
                jsonb_build_object(
                    'recovery_run_key', v_run_key,
                    'manifest_sha256', v_computed_manifest_sha256,
                    'restored_count', v_restored_count,
                    'recovered_tiers', v_restored_summary
                )
            );
        END IF;
    END IF;
END $$;

COMMIT;
