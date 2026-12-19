-- 20261219_03_p0_refund_audit_entitlement_and_provenance.sql
-- Additive, provenance-aware P0 hardening closure:
-- 1) Durable, idempotent late-capture refund intent/recovery ledger (commerce_late_capture_refunds)
-- 2) Explicit commercial approval provenance on club_membership_tiers without mutating historical snapshots
--    or erasing legitimately approved admin-configured plans
-- 3) Authoritative partial-refund cumulative accounting & entitlement reconstruction columns

BEGIN;

-- 1. Durable late-capture refund tracking (never silently swallow Razorpay refund errors or double-refund)
CREATE TABLE IF NOT EXISTS public.commerce_late_capture_refunds (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    checkout_id UUID NOT NULL REFERENCES public.commerce_checkouts(id) ON DELETE RESTRICT,
    order_id UUID REFERENCES public.commerce_orders(id) ON DELETE SET NULL,
    user_id UUID NOT NULL,
    provider TEXT NOT NULL DEFAULT 'razorpay',
    provider_order_id TEXT,
    provider_payment_id TEXT UNIQUE NOT NULL,
    gateway_refund_id TEXT UNIQUE,
    refund_paise BIGINT NOT NULL CHECK (refund_paise > 0),
    currency CHAR(3) NOT NULL DEFAULT 'INR' CHECK (currency = 'INR'),
    trigger_source TEXT NOT NULL
        CHECK (trigger_source IN ('VERIFY_PAYMENT', 'RECOVER_CHECKOUT', 'WEBHOOK', 'ADMIN_RETRY')),
    conflict_code TEXT NOT NULL,
    conflict_reason TEXT,
    status TEXT NOT NULL DEFAULT 'PENDING'
        CHECK (status IN ('PENDING', 'PROCESSING', 'REFUNDED', 'FAILED', 'MANUAL_REVIEW')),
    retry_count INTEGER NOT NULL DEFAULT 0 CHECK (retry_count >= 0),
    last_error_type TEXT,
    last_error_message TEXT,
    last_attempted_at TIMESTAMPTZ,
    reconciled_at TIMESTAMPTZ,
    metadata_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_commerce_late_capture_refunds_checkout
    ON public.commerce_late_capture_refunds (checkout_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_commerce_late_capture_refunds_status
    ON public.commerce_late_capture_refunds (status, updated_at DESC);

CREATE INDEX IF NOT EXISTS idx_commerce_late_capture_refunds_user
    ON public.commerce_late_capture_refunds (user_id, created_at DESC);

-- 2. Provenance-aware commercial approval columns on club_membership_tiers
--    Notice: historical snapshots (club_ecosystem_snapshots) are NOT modified in place so
--    transaction-pinned versions remain intact and audit history is preserved.
ALTER TABLE public.club_membership_tiers
    ADD COLUMN IF NOT EXISTS commercial_approved BOOLEAN NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS commercial_approved_by UUID,
    ADD COLUMN IF NOT EXISTS commercial_approved_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS commercial_approved_snapshot_version INTEGER,
    ADD COLUMN IF NOT EXISTS commercial_approved_event_id UUID,
    ADD COLUMN IF NOT EXISTS commercial_approval_details_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS commercial_provenance TEXT NOT NULL DEFAULT 'UNAPPROVED_SEED'
        CHECK (commercial_provenance IN ('UNAPPROVED_SEED', 'ADMIN_CONFIGURED', 'MAKER_CHECKER_APPROVED'));

-- Preserve legitimately Maker-Checker approved paid plans matching BOTH latest snapshot version/state
-- AND exact live tier/plan content, without ever self-approving admin-only drafts or stale revoked snapshots.
WITH latest_tier_snapshots AS (
    SELECT DISTINCT ON (LOWER(elem->>'tier_code'))
           LOWER(elem->>'tier_code') AS match_tier_code,
           s.version_number,
           s.status AS snapshot_status,
           s.approved_by,
           s.approved_at,
           UPPER(COALESCE(elem->>'status', 'ACTIVE')) AS snap_tier_status,
           UPPER(COALESCE(elem->>'tier_type', 'FREE')) AS snap_tier_type,
           CASE
               WHEN COALESCE(elem->>'price_paise', '') ~ '^[0-9]{1,12}$'
               THEN (elem->>'price_paise')::bigint
               ELSE -1
           END AS snap_price_paise,
           COALESCE((
               SELECT jsonb_agg(
                          jsonb_build_object(
                              'plan_code', LOWER(COALESCE(po->>'plan_code', '')),
                              'price_paise', (po->>'price_paise')::bigint,
                              'duration_days', CASE WHEN COALESCE(po->>'duration_days', '') ~ '^[0-9]{1,6}$' THEN (po->>'duration_days')::int ELSE 30 END,
                              'status', UPPER(COALESCE(po->>'status', '')),
                              'is_published', true
                          )
                          ORDER BY LOWER(COALESCE(po->>'plan_code', '')), (po->>'price_paise')::bigint
                      )
                 FROM jsonb_array_elements(
                     CASE WHEN jsonb_typeof(elem->'plan_options_json') = 'array' THEN elem->'plan_options_json' ELSE '[]'::jsonb END
                 ) po
                WHERE jsonb_typeof(po) = 'object'
                  AND UPPER(COALESCE(po->>'status', '')) = 'APPROVED'
                  AND LOWER(COALESCE(po->>'is_published', '')) = 'true'
                  AND COALESCE(po->>'price_paise', '') ~ '^[0-9]{1,12}$'
                  AND (po->>'price_paise')::bigint > 0
           ), '[]'::jsonb) AS snap_approved_plans
      FROM public.club_ecosystem_snapshots s,
           jsonb_array_elements(
               CASE WHEN jsonb_typeof(s.payload_json->'tiers') = 'array' THEN s.payload_json->'tiers' ELSE '[]'::jsonb END
           ) elem
     WHERE jsonb_typeof(elem) = 'object'
       AND COALESCE(elem->>'tier_code', '') <> ''
     ORDER BY LOWER(elem->>'tier_code'), s.version_number DESC
),
live_tier_plans AS (
    SELECT LOWER(t.tier_code) AS match_tier_code,
           COALESCE((
               SELECT jsonb_agg(
                          jsonb_build_object(
                              'plan_code', LOWER(COALESCE(opt->>'plan_code', '')),
                              'price_paise', (opt->>'price_paise')::bigint,
                              'duration_days', CASE WHEN COALESCE(opt->>'duration_days', '') ~ '^[0-9]{1,6}$' THEN (opt->>'duration_days')::int ELSE 30 END,
                              'status', UPPER(COALESCE(opt->>'status', '')),
                              'is_published', true
                          )
                          ORDER BY LOWER(COALESCE(opt->>'plan_code', '')), (opt->>'price_paise')::bigint
                      )
                 FROM jsonb_array_elements(
                     CASE WHEN jsonb_typeof(t.plan_options_json) = 'array' THEN t.plan_options_json ELSE '[]'::jsonb END
                 ) opt
                WHERE jsonb_typeof(opt) = 'object'
                  AND UPPER(COALESCE(opt->>'status', '')) = 'APPROVED'
                  AND LOWER(COALESCE(opt->>'is_published', '')) = 'true'
                  AND COALESCE(opt->>'price_paise', '') ~ '^[0-9]{1,12}$'
                  AND (opt->>'price_paise')::bigint > 0
           ), '[]'::jsonb) AS live_approved_plans
      FROM public.club_membership_tiers t
)
UPDATE public.club_membership_tiers t
   SET commercial_approved = true,
       commercial_approved_snapshot_version = COALESCE(
           t.commercial_approved_snapshot_version,
           snap_match.version_number
       ),
       commercial_approved_event_id = COALESCE(
           t.commercial_approved_event_id,
           ev_match.id
       ),
       commercial_provenance = 'MAKER_CHECKER_APPROVED',
       commercial_approved_at = COALESCE(t.commercial_approved_at, snap_match.approved_at),
       commercial_approved_by = COALESCE(t.commercial_approved_by, snap_match.approved_by),
       commercial_approval_details_json = jsonb_build_object(
           'tier_code', t.tier_code,
           'snapshot_version', snap_match.version_number,
           'maker_checker_event_id', ev_match.id,
           'plan_digest', encode(sha256(convert_to(ltp.live_approved_plans::text || '|' || t.price_paise::text, 'UTF8')), 'hex'),
           'approved_plan_codes', COALESCE((
               SELECT jsonb_agg(p->>'plan_code')
                 FROM jsonb_array_elements(ltp.live_approved_plans) p
           ), '[]'::jsonb),
           'correlated_at', COALESCE(snap_match.approved_at, t.updated_at)
       )
  FROM latest_tier_snapshots snap_match
  JOIN live_tier_plans ltp
    ON ltp.match_tier_code = snap_match.match_tier_code
  JOIN LATERAL (
      SELECT a.id
        FROM public.stage3_config_audit_log a
       WHERE a.namespace = 'club'
         AND a.action IN ('APPROVE_SNAPSHOT', 'PUBLISH_SNAPSHOT')
         AND a.new_version = snap_match.version_number
         AND a.actor_user_id IS NOT NULL
       ORDER BY a.created_at DESC
       LIMIT 1
  ) ev_match ON true
 WHERE snap_match.match_tier_code = LOWER(t.tier_code)
   AND snap_match.approved_by IS NOT NULL
   AND snap_match.snapshot_status IN ('APPROVED', 'SCHEDULED', 'PUBLISHED', 'SUPERSEDED')
   AND snap_match.snap_tier_status = 'ACTIVE'
   AND snap_match.snap_tier_type IN ('PAID', 'INVITATION')
   AND UPPER(COALESCE(t.status, '')) = 'ACTIVE'
   AND UPPER(COALESCE(t.tier_type, '')) = snap_match.snap_tier_type
   AND snap_match.snap_price_paise >= 0
   AND snap_match.snap_price_paise = t.price_paise
   AND snap_match.snap_approved_plans = ltp.live_approved_plans
   AND (
       (t.price_paise > 0 AND ltp.live_approved_plans = '[]'::jsonb)
       OR jsonb_array_length(ltp.live_approved_plans) > 0
   )
   AND t.updated_by IS NOT NULL;

-- Strip unapproved seeded 49900 / 129900 / 99900 variants ONLY when updated_by IS NULL and
-- commercial_approved = false (safely ignoring malformed scalar JSON array elements).
UPDATE public.club_membership_tiers t
   SET price_paise = CASE WHEN t.price_paise IN (49900, 129900, 99900) THEN 0 ELSE t.price_paise END,
       plan_options_json = CASE
           WHEN jsonb_typeof(t.plan_options_json) = 'array' THEN COALESCE((
               SELECT jsonb_agg(opt)
                 FROM jsonb_array_elements(t.plan_options_json) opt
                WHERE jsonb_typeof(opt) = 'object'
                  AND UPPER(COALESCE(opt->>'status', '')) = 'APPROVED'
                  AND LOWER(COALESCE(opt->>'is_published', '')) = 'true'
                  AND COALESCE(opt->>'price_paise', '') ~ '^[0-9]{1,12}$'
                  AND (opt->>'price_paise')::bigint > 0
           ), '[]'::jsonb)
           ELSE '[]'::jsonb
       END,
       updated_at = now()
 WHERE t.updated_by IS NULL
   AND t.commercial_approved = false
   AND (
       t.price_paise IN (49900, 129900, 99900)
       OR (
           jsonb_typeof(t.plan_options_json) = 'array'
           AND EXISTS (
               SELECT 1
                 FROM jsonb_array_elements(t.plan_options_json) opt
                WHERE jsonb_typeof(opt) = 'object'
                  AND COALESCE(opt->>'price_paise', '') ~ '^[0-9]{1,12}$'
                  AND (opt->>'price_paise')::bigint IN (49900, 129900, 99900)
                  AND UPPER(COALESCE(opt->>'status', '')) <> 'APPROVED'
           )
       )
   );

-- 3. Cumulative refund tracking & conflicting-payment telemetry on Club membership payment intents
ALTER TABLE public.club_membership_payment_intents
    ADD COLUMN IF NOT EXISTS refunded_paise BIGINT NOT NULL DEFAULT 0 CHECK (refunded_paise >= 0),
    ADD COLUMN IF NOT EXISTS gateway_status TEXT,
    ADD COLUMN IF NOT EXISTS conflicting_payment_id TEXT,
    ADD COLUMN IF NOT EXISTS entitlement_reconciled_at TIMESTAMPTZ;

UPDATE public.club_membership_payment_intents
   SET refunded_paise = GREATEST(
           refunded_paise,
           CASE
               WHEN COALESCE(metadata_json->>'refunded_paise', '') ~ '^[0-9]{1,12}$'
               THEN (metadata_json->>'refunded_paise')::bigint
               ELSE 0
           END
       )
 WHERE (metadata_json ? 'refunded_paise');

-- 4. Authoritative entitlement reconstruction link on club_user_memberships
ALTER TABLE public.club_user_memberships
    ADD COLUMN IF NOT EXISTS entitlement_source_intent_id UUID REFERENCES public.club_membership_payment_intents(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS last_reconstructed_at TIMESTAMPTZ;

COMMIT;
