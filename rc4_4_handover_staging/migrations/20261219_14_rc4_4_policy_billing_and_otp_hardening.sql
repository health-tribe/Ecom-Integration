-- Canonical post-manifest order 101 (Slot 20261219_14 — After RC4.4 _13_unified_oms_h2a3_closures)
-- Additive RC4.4 hardening:
--   1) OTP Proof Ledger safe retry/resend state support
--   2) Canonical Legal, Customer Policies, Club Terms, Consent & Grievance Hub
--   3) Native Billing (Apple StoreKit / Google Play Billing) server routing & verification ledger
-- DO NOT APPLY TO PRODUCTION WITHOUT EXPLICIT APPROVAL.

BEGIN;

-- =============================================================================
-- 1. OTP PROOF LEDGER SAFE RETRY & RESEND SUPERSEDE SUPPORT
-- =============================================================================
ALTER TABLE public.otp_auth_login_sends
    ADD COLUMN IF NOT EXISTS failed_attempts integer NOT NULL DEFAULT 0;

ALTER TABLE public.otp_auth_login_sends
    DROP CONSTRAINT IF EXISTS otp_auth_login_sends_state_check;
ALTER TABLE public.otp_auth_login_sends
    ADD CONSTRAINT otp_auth_login_sends_state_check
    CHECK (state IN (
        'sending', 'sent', 'verifying', 'verified', 'failed',
        'uncertain', 'expired', 'superseded', 'locked'
    ));

-- =============================================================================
-- 2. CANONICAL LEGAL, CUSTOMER POLICY, CONSENT & GRIEVANCE FRAMEWORK
-- =============================================================================
CREATE TABLE IF NOT EXISTS public.legal_documents (
    doc_key text PRIMARY KEY,
    title text NOT NULL,
    category text NOT NULL CHECK (category IN ('CORE_LEGAL', 'CUSTOMER_POLICY', 'CLUB_REWARDS', 'CONSENT_PRIVACY', 'GRIEVANCE')),
    public_path text NOT NULL UNIQUE,
    display_order integer NOT NULL DEFAULT 0,
    is_active boolean NOT NULL DEFAULT true,
    requires_explicit_acceptance boolean NOT NULL DEFAULT false,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.legal_document_versions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    doc_key text NOT NULL REFERENCES public.legal_documents(doc_key) ON DELETE CASCADE,
    version_label text NOT NULL,
    version_number integer NOT NULL CHECK (version_number >= 1),
    jurisdiction text NOT NULL DEFAULT 'IN',
    storefront text NOT NULL DEFAULT 'all',
    status text NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT', 'IN_REVIEW', 'APPROVED', 'PUBLISHED', 'SUPERSEDED', 'ARCHIVED')),
    requires_reacceptance boolean NOT NULL DEFAULT false,
    summary text NOT NULL DEFAULT '',
    content_markdown text NOT NULL,
    content_sha256 char(64) NOT NULL,
    effective_from timestamptz,
    published_at timestamptz,
    created_by uuid,
    approved_by uuid,
    approved_at timestamptz,
    change_reason text NOT NULL DEFAULT '',
    metadata_json jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (doc_key, version_number)
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_legal_doc_single_published
    ON public.legal_document_versions (doc_key, jurisdiction, storefront)
    WHERE status = 'PUBLISHED';

CREATE TABLE IF NOT EXISTS public.user_legal_acceptances (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    doc_key text NOT NULL REFERENCES public.legal_documents(doc_key) ON DELETE CASCADE,
    version_id uuid NOT NULL REFERENCES public.legal_document_versions(id) ON DELETE RESTRICT,
    version_number integer NOT NULL,
    content_sha256 char(64) NOT NULL,
    acceptance_context text NOT NULL CHECK (acceptance_context IN (
        'ACCOUNT_CREATION', 'LOGIN', 'POLICY_UPDATE', 'CHECKOUT', 'CLUB_JOIN', 'UGC_POST', 'SETTINGS'
    )),
    accepted_at timestamptz NOT NULL DEFAULT now(),
    metadata_json jsonb NOT NULL DEFAULT '{}'::jsonb,
    UNIQUE (user_id, doc_key, version_id, acceptance_context)
);
CREATE INDEX IF NOT EXISTS idx_user_legal_acceptances_user
    ON public.user_legal_acceptances (user_id, doc_key, accepted_at DESC);

CREATE TABLE IF NOT EXISTS public.user_purpose_consents (
    user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    purpose_key text NOT NULL CHECK (purpose_key IN (
        'health_insights', 'shopping_assistant', 'commercial_recommendations',
        'promotional_notifications', 'analytics_telemetry',
        'social_memory_tagging', 'location_privacy_zones'
    )),
    granted boolean NOT NULL DEFAULT false,
    os_permission_status text NOT NULL DEFAULT 'unknown',
    source_surface text NOT NULL DEFAULT 'settings',
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, purpose_key)
);

CREATE TABLE IF NOT EXISTS public.legal_grievance_requests (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    request_type text NOT NULL CHECK (request_type IN ('GRIEVANCE', 'PRIVACY_QUESTION', 'DATA_EXPORT', 'ACCOUNT_DELETION_ESCALATION')),
    contact_email text NOT NULL DEFAULT '',
    subject text NOT NULL,
    description text NOT NULL,
    order_id uuid,
    status text NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'IN_REVIEW', 'RESOLVED', 'CLOSED')),
    resolution_notes text NOT NULL DEFAULT '',
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.transaction_policy_snapshots (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    entity_type text NOT NULL CHECK (entity_type IN ('COMMERCE_CHECKOUT', 'COMMERCE_ORDER', 'CLUB_MEMBERSHIP_INTENT', 'CLUB_USER_MEMBERSHIP')),
    entity_id uuid NOT NULL,
    user_id uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    doc_key text NOT NULL REFERENCES public.legal_documents(doc_key) ON DELETE RESTRICT,
    version_id uuid NOT NULL REFERENCES public.legal_document_versions(id) ON DELETE RESTRICT,
    version_number integer NOT NULL,
    content_sha256 char(64) NOT NULL,
    captured_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (entity_type, entity_id, doc_key)
);

CREATE TABLE IF NOT EXISTS public.legal_policy_audit_log (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    doc_key text NOT NULL,
    version_id uuid,
    actor_user_id uuid,
    action text NOT NULL,
    details_json jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at timestamptz NOT NULL DEFAULT now()
);

-- Seed 8 canonical Legal & Policies Hub documents + v1 PUBLISHED baseline (idempotent)
INSERT INTO public.legal_documents (doc_key, title, category, public_path, display_order, is_active, requires_explicit_acceptance)
VALUES
    ('terms', 'Terms & Conditions', 'CORE_LEGAL', '/terms-and-conditions', 1, true, true),
    ('privacy', 'Privacy Policy', 'CORE_LEGAL', '/privacy-policy', 2, true, true),
    ('eula', 'End-User Licence Agreement (EULA)', 'CORE_LEGAL', '/eula', 3, true, false),
    ('community_guidelines', 'Community Guidelines', 'CORE_LEGAL', '/community-guidelines', 4, true, false),
    ('customer_policies', 'Customer Policies (Shipping, Returns, Refunds & Safety)', 'CUSTOMER_POLICY', '/customer-policies', 5, true, false),
    ('club_membership_rewards', 'Club Membership & Rewards Terms', 'CLUB_REWARDS', '/club-policy', 6, true, false),
    ('consent_permissions', 'Consent & Permissions Notice', 'CONSENT_PRIVACY', '/consent-permissions', 7, true, false),
    ('grievance_redressal', 'Customer Care & Grievance Redressal', 'GRIEVANCE', '/grievance', 8, true, false)
ON CONFLICT (doc_key) DO UPDATE SET
    title = EXCLUDED.title,
    category = EXCLUDED.category,
    public_path = EXCLUDED.public_path,
    display_order = EXCLUDED.display_order,
    is_active = EXCLUDED.is_active,
    updated_at = now();

WITH seed_docs(doc_key, summary, content_markdown) AS (
    VALUES
    ('terms', 'Governs use of The Health Tribe mobile app, web properties, health tracking, social features, and commerce services.',
     E'# Terms & Conditions\n\nEffective Date: 19 December 2026 (Pending Final Legal Review)\n\nWelcome to The Health Tribe ("Health Tribe"). By creating an account or using the Health Tribe mobile applications, website (healthtribe.co.in), wellness tools, or commerce services, you agree to these Terms & Conditions.\n\n1. Eligibility & Account Security: You must be at least 18 years old or have lawful parental consent. Keep your phone number, OTPs, and account credentials confidential.\n2. Non-Medical Wellness Guidance: Nutrition, activity, sleep, hydration, AI responses (YAP/KliK), and community content are strictly informational and do not constitute medical diagnosis or treatment.\n3. Social & User Content: All posts, stories, comments, and buddy interactions are governed by our Community Guidelines and Moderation policies.\n4. Physical Commerce & Club Loyalty: Product orders and loyalty redemptions are subject to Customer Policies and Club Membership & Rewards Terms.\n5. Governing Law & Contact: Governed by the laws of India. Entity registration, GSTIN, and statutory dispute seat details are maintained by the Grievance Officer upon legal sign-off (support@healthtribe.co.in).'),
    ('privacy', 'Explains personal, health, location, notification, and commerce data collection, purpose limits, DPDP rights, and deletion.',
     E'# Privacy Policy\n\nEffective Date: 19 December 2026 (Pending Final Legal Review)\n\nHealth Tribe respects your privacy under applicable Indian data protection law (DPDP Act, 2023) and Apple/Google platform requirements.\n\n1. Platform Data Firewall: HealthKit, Health Connect, vitals, and sensitive health records are used strictly to provide user-requested health and fitness insights and are never sold, shared with advertisers/brands, or repurposed for commercial product targeting.\n2. Point-of-Use Permissions: Location (for optional GPS Runs/Treks), Camera/Photos (meal scan/selfies/posts), Health data, and Push Notifications are optional and requested only when you initiate the feature.\n3. Account Deletion & Data Rights: You may request access, consent revocation, data export, or account deletion inside Profile -> Settings or at https://healthtribe.co.in/delete-account.\n4. Grievance Contact: privacy@healthtribe.co.in / support@healthtribe.co.in.'),
    ('eula', 'Licensed application terms for iOS App Store and Android Google Play distribution, acceptable use, and safety rules.',
     E'# End-User Licence Agreement (EULA)\n\nHealth Tribe grants you a revocable, non-exclusive, non-transferable license to use the Health Tribe mobile application on Apple iOS and Android devices in accordance with the Apple App Store Terms and Google Play Terms of Service.\n\nZero tolerance applies to objectionable content, harassment, impersonation, automated scraping, or attempts to circumvent security controls. Users may report or block abusive accounts immediately within the app.'),
    ('community_guidelines', 'Standards for respectful wellness sharing, prohibited content, blocking, reporting, and moderation appeals.',
     E'# Community Guidelines\n\n1. Respect & Safety: No harassment, hate speech, non-consensual tagging, self-harm encouragement, or misleading medical/supplement cure claims.\n2. Privacy Zones & Consent: Do not share private personal locations, phone numbers, or another person''s health stats without consent.\n3. Reporting & Appeals: Every post, story, comment, and account can be muted, blocked, or reported via Moderation v5 with transparent appeal review.'),
    ('customer_policies', 'Physical commerce terms for shipping, delivery, cancellations, returns, replacements, refunds, product safety & seller responsibility.',
     E'# Customer Policies (Shipping, Returns, Refunds & Product Safety)\n\n1. Shipping & Delivery: Serviceability, seller dispatch, and estimated delivery timelines are verified prior to checkout confirmation.\n2. Cancellations & Returns: Pre-dispatch cancellations and eligible post-delivery return/replacement windows follow the category & policy snapshot captured at order confirmation.\n3. Refunds & Coin Restoration: Verified cash refunds return to the original payment method; redeemed loyalty coins are restored proportionally to your Health Tribe Wallet ledger upon approved return or cancellation.\n4. Damaged, Incorrect or Expired Goods & Recalls: Report issues via in-app Customer Care with order ID and evidence for escalation and seller/manufacturer recall compliance.\n5. Seller of Record & Compliance: Seller legal identity, FSSAI/statutory food/supplement disclosures where applicable, and Consumer Protection (E-Commerce) Rules contact info are linked per listing prior to order completion.'),
    ('club_membership_rewards', 'Governs free vs paid Club tiers, earning rules, 1 Gold = 1,000 Silver conversion, redemption scope, and payment rails.',
     E'# Club Membership & Rewards Terms\n\n1. Core Access for All: Core health tracking, AI meal/voice logging, social discovery, and baseline free-tier rewards remain available without a paid membership.\n2. Earned Coins (No Cash Withdrawal): 1 Gold Coin = 1,000 Silver Coins. Coins have no cash surrender value, cannot be withdrawn to bank/UPI, cannot be transferred peer-to-peer, and are usable solely toward eligible in-app commerce offers under active published rules.\n3. Paid Tiers & Billing Rails: Digital app entitlements require Apple In-App Purchase or Google Play Billing when enabled; physical goods orders use Razorpay. Renewal, grace, cancellation, and refund rules follow the versioned plan snapshot shown before purchase.'),
    ('consent_permissions', 'Explains separation between OS permissions and backend consents for insights, shopping assistant, notifications, and tagging.',
     E'# Consent & Permissions Notice\n\nOS permissions (Location, HealthKit/Health Connect, Camera, Notifications) control device access only. Purpose-specific preferences (optional promotional alerts, shopping assistant, memory tagging) are managed separately in Profile -> Settings -> Legal & Policies -> Consent & Permissions and can be revoked at any time without losing core app functionality.'),
    ('grievance_redressal', 'Customer Care contact channels, Grievance Officer designation, and escalation procedure.',
     E'# Customer Care & Grievance Redressal\n\nFor order disputes, refund delays, privacy/DPDP requests, content moderation appeals, or accessibility concerns:\n- In-App: Profile -> Settings -> Support / Grievance Redressal\n- Email: support@healthtribe.co.in (Grievance Officer designation & statutory phone/address details pending legal publication sign-off before live release).')
)
INSERT INTO public.legal_document_versions (
    doc_key, version_label, version_number, jurisdiction, storefront, status,
    requires_reacceptance, summary, content_markdown, content_sha256,
    effective_from, published_at, change_reason
)
SELECT
    s.doc_key,
    '1.0',
    1,
    'IN',
    'all',
    'PUBLISHED',
    false,
    s.summary,
    s.content_markdown,
    encode(digest(s.content_markdown, 'sha256'), 'hex'),
    now(),
    now(),
    'RC4.4 initial canonical single-source-of-truth seed'
FROM seed_docs s
ON CONFLICT (doc_key, version_number) DO NOTHING;

-- =============================================================================
-- 3. NATIVE APP BILLING (APPLE STOREKIT & GOOGLE PLAY BILLING) & PAYMENT ROUTING
-- =============================================================================
ALTER TABLE public.club_membership_tiers
    ADD COLUMN IF NOT EXISTS benefit_classification text NOT NULL DEFAULT 'MIXED_UNAPPROVED'
        CHECK (benefit_classification IN ('PHYSICAL', 'DIGITAL_IOS', 'DIGITAL_ANDROID', 'COMMERCE_LOYALTY_APPROVED', 'MIXED_UNAPPROVED')),
    ADD COLUMN IF NOT EXISTS native_ios_product_id text,
    ADD COLUMN IF NOT EXISTS native_android_product_id text,
    ADD COLUMN IF NOT EXISTS native_billing_enabled boolean NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS approved_billing_programs_json jsonb NOT NULL DEFAULT '[]'::jsonb;

CREATE TABLE IF NOT EXISTS public.club_payment_transactions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    tier_code text NOT NULL REFERENCES public.club_membership_tiers(tier_code) ON DELETE RESTRICT,
    plan_code text NOT NULL DEFAULT '',
    payment_rail text NOT NULL CHECK (payment_rail IN ('RAZORPAY', 'APPLE_STOREKIT', 'GOOGLE_PLAY')),
    benefit_classification text NOT NULL CHECK (benefit_classification IN ('PHYSICAL', 'DIGITAL_IOS', 'DIGITAL_ANDROID', 'COMMERCE_LOYALTY_APPROVED')),
    environment text NOT NULL CHECK (environment IN ('SANDBOX', 'PRODUCTION', 'LOCAL_TEST')),
    storefront text NOT NULL DEFAULT 'IN',
    store_product_id text NOT NULL DEFAULT '',
    provider_order_id text,
    provider_transaction_id text NOT NULL,
    original_transaction_id text,
    purchase_token_sha256 char(64),
    verification_status text NOT NULL CHECK (verification_status IN (
        'PENDING', 'VERIFIED', 'ACKNOWLEDGED', 'EXPIRED', 'GRACE_PERIOD', 'BILLING_RETRY', 'ACCOUNT_HOLD', 'CANCELLED', 'REFUNDED', 'REVOKED', 'INVALID'
    )),
    amount_paise bigint NOT NULL DEFAULT 0 CHECK (amount_paise >= 0),
    currency text NOT NULL DEFAULT 'INR',
    acknowledged_at timestamptz,
    expires_at timestamptz,
    revoked_at timestamptz,
    idempotency_key text NOT NULL,
    raw_verification_json jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (payment_rail, provider_transaction_id),
    UNIQUE (payment_rail, user_id, idempotency_key)
);
CREATE INDEX IF NOT EXISTS idx_club_payment_tx_user
    ON public.club_payment_transactions (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_club_payment_tx_orig
    ON public.club_payment_transactions (payment_rail, original_transaction_id)
    WHERE original_transaction_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_club_payment_tx_google_token
    ON public.club_payment_transactions (purchase_token_sha256)
    WHERE purchase_token_sha256 IS NOT NULL AND verification_status IN ('VERIFIED', 'ACKNOWLEDGED', 'GRACE_PERIOD');

CREATE TABLE IF NOT EXISTS public.club_native_webhook_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    payment_rail text NOT NULL CHECK (payment_rail IN ('APPLE_STOREKIT', 'GOOGLE_PLAY')),
    provider_event_id text NOT NULL,
    notification_type text NOT NULL,
    environment text NOT NULL CHECK (environment IN ('SANDBOX', 'PRODUCTION', 'LOCAL_TEST')),
    provider_transaction_id text,
    original_transaction_id text,
    purchase_token_sha256 char(64),
    processing_status text NOT NULL DEFAULT 'RECEIVED' CHECK (processing_status IN ('RECEIVED', 'PROCESSED', 'DUPLICATE_IGNORED', 'REJECTED', 'FAILED')),
    payload_json jsonb NOT NULL DEFAULT '{}'::jsonb,
    processed_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (payment_rail, provider_event_id)
);

COMMIT;
