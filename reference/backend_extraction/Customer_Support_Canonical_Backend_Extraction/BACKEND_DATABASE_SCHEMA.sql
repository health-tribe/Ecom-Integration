-- HealthTribe Local PostgreSQL 17.11 Schema-Only DDL
-- Extracted in read-only transaction from approved local `healthtribe` database
-- Zero data rows exported.

CREATE TYPE auth.aal_level AS ENUM ('aal1', 'aal2', 'aal3');
CREATE TYPE auth.code_challenge_method AS ENUM ('s256', 'plain');
CREATE TYPE auth.factor_status AS ENUM ('unverified', 'verified');
CREATE TYPE auth.factor_type AS ENUM ('totp', 'webauthn', 'phone');
CREATE TYPE auth.oauth_authorization_status AS ENUM ('pending', 'approved', 'denied', 'expired');
CREATE TYPE auth.oauth_client_type AS ENUM ('public', 'confidential');
CREATE TYPE auth.oauth_registration_type AS ENUM ('dynamic', 'manual');
CREATE TYPE auth.oauth_response_type AS ENUM ('code');
CREATE TYPE auth.one_time_token_type AS ENUM ('confirmation_token', 'reauthentication_token', 'recovery_token', 'email_change_token_new', 'email_change_token_current', 'phone_change_token');
CREATE TYPE public.account_status AS ENUM ('active', 'deactivated', 'deletion_pending', 'deletion_processing', 'deleted', 'erasure_complete');
CREATE TYPE public.app_role AS ENUM ('admin', 'user', 'expert');
CREATE TYPE public.deletion_request_status AS ENUM ('pending', 'cancelled', 'processing', 'completed', 'failed');
CREATE TYPE public.erasure_task_status AS ENUM ('pending', 'processing', 'completed', 'failed', 'skipped');
CREATE TYPE public.filter_tag_type AS ENUM ('SLEEP', 'GUIDED', 'RELAX', 'MEDITATION', 'FOCUS');
CREATE TYPE public.follow_status AS ENUM ('PENDING', 'ACCEPTED', 'BLOCKED');
CREATE TYPE public.intensity_level_type AS ENUM ('LOW', 'MEDIUM', 'HIGH');
CREATE TYPE public.issue_category_type AS ENUM ('BUG', 'UI_ISSUE', 'CRASH', 'PERFORMANCE', 'FEATURE_REQUEST', 'OTHER');
CREATE TYPE public.issue_priority_type AS ENUM ('LOW', 'MEDIUM', 'HIGH', 'C       
     RITICAL');
CREATE TYPE public.issue_status_type AS ENUM ('OPEN', 'IN_PROGRESS', 'FIXED       
     ', 'NOT_FIXED', 'CLOSED', 'DUPLICATE');
CREATE TYPE public.item_tag_type AS ENUM ('WORKOUTS', 'REHAB', 'TOP_RATED');
CREATE TYPE public.level_type_enum AS ENUM ('BEGINNER', 'INTERMEDIATE', 'ADVANCED');
CREATE TYPE public.muscle_group_type AS ENUM ('LEGS', 'CHEST', 'SHOULDER', 'TRICEPS', 'BACK', 'BICEPS', 'REST');
CREATE TYPE public.split_type_enum AS ENUM ('THREE_DAY_SPLIT', 'FULL_BODY', 'PUSH_PULL_LEGS', 'CUSTOM');
CREATE TYPE public.video_mute_type AS ENUM ('MUTE', 'UNMUTE');
CREATE TYPE public.workout_type_tab AS ENUM ('GYM_WORKOUT', 'WITH_WEIGHT', 'WORKOUT', 'FREE_WORKOUT');

CREATE TABLE auth.audit_log_entries (
    instance_id uuid,
    id uuid NOT NULL,
    payload json,
    created_at timestamp with time zone,
    ip_address varchar(64) DEFAULT ''::character varying NOT NULL,
    CONSTRAINT audit_log_entries_pkey PRIMARY KEY (id)
);
CREATE UNIQUE INDEX audit_log_entries_pkey ON auth.audit_log_entries USING btree (id);
CREATE INDEX audit_logs_instance_id_idx ON auth.audit_log_entries USING btree (instance_id);

CREATE TABLE auth.custom_oauth_providers (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    provider_type text NOT NULL,
    identifier text NOT NULL,
    name text NOT NULL,
    client_id text NOT NULL,
    client_secret text NOT NULL,
    acceptable_client_ids ARRAY DEFAULT '{}'::text[] NOT NULL,
    scopes ARRAY DEFAULT '{}'::text[] NOT NULL,
    pkce_enabled boolean DEFAULT true NOT NULL,
    attribute_mapping jsonb DEFAULT '{}'::jsonb NOT NULL,
    authorization_params jsonb DEFAULT '{}'::jsonb NOT NULL,
    enabled boolean DEFAULT true NOT NULL,
    email_optional boolean DEFAULT false NOT NULL,
    issuer text,
    discovery_url text,
    skip_nonce_check boolean DEFAULT false NOT NULL,
    cached_discovery jsonb,
    discovery_cached_at timestamp with time zone,
    authorization_url text,
    token_url text,
    userinfo_url text,
    jwks_uri text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    custom_claims_allowlist ARRAY DEFAULT '{}'::text[] NOT NULL,
    CONSTRAINT custom_oauth_providers_authorization_url_https CHECK (((authorization_url IS NULL) OR (authorization_url ~~ 'https://%'::text))),
    CONSTRAINT custom_oauth_providers_authorization_url_length CHECK (((authorization_url IS NULL) OR (char_length(authorization_url) <= 2048))),
    CONSTRAINT custom_oauth_providers_client_id_length CHECK (((char_length(client_id) >= 1) AND (char_length(client_id) <= 512))),
    CONSTRAINT custom_oauth_providers_discovery_url_length CHECK (((discovery_url IS NULL) OR (char_length(discovery_url) <= 2048))),
    CONSTRAINT custom_oauth_providers_identifier_format CHECK ((identifier ~ '^[a-z0-9][a-z0-9:-]{0,48}[a-z0-9]$'::text)),
    CONSTRAINT custom_oauth_providers_issuer_length CHECK (((issuer IS NULL) OR ((char_length(issuer) >= 1) AND (char_length(issuer) <= 2048)))),
    CONSTRAINT custom_oauth_providers_jwks_uri_https CHECK (((jwks_uri IS NULL) OR (jwks_uri ~~ 'https://%'::text))),
    CONSTRAINT custom_oauth_providers_jwks_uri_length CHECK (((jwks_uri IS NULL) OR (char_length(jwks_uri) <= 2048))),
    CONSTRAINT custom_oauth_providers_name_length CHECK (((char_length(name) >= 1) AND (char_length(name) <= 100))),
    CONSTRAINT custom_oauth_providers_oauth2_requires_endpoints CHECK (((provider_type <> 'oauth2'::text) OR ((authorization_url IS NOT NULL) AND (token_url IS NOT NULL) AND (userinfo_url IS NOT NULL)))),
    CONSTRAINT custom_oauth_providers_oidc_discovery_url_https CHECK (((provider_type <> 'oidc'::text) OR (discovery_url IS NULL) OR (discovery_url ~~ 'https://%'::text))),
    CONSTRAINT custom_oauth_providers_oidc_issuer_https CHECK (((provider_type <> 'oidc'::text) OR (issuer IS NULL) OR (issuer ~~ 'https://%'::text))),
    CONSTRAINT custom_oauth_providers_oidc_requires_issuer CHECK (((provider_type <> 'oidc'::text) OR (issuer IS NOT NULL))),
    CONSTRAINT custom_oauth_providers_provider_type_check CHECK ((provider_type = ANY (ARRAY['oauth2'::text, 'oidc'::text]))),
    CONSTRAINT custom_oauth_providers_token_url_https CHECK (((token_url IS NULL) OR (token_url ~~ 'https://%'::text))),
    CONSTRAINT custom_oauth_providers_token_url_length CHECK (((token_url IS NULL) OR (char_length(token_url) <= 2048))),
    CONSTRAINT custom_oauth_providers_userinfo_url_https CHECK (((userinfo_url IS NULL) OR (userinfo_url ~~ 'https://%'::text))),
    CONSTRAINT custom_oauth_providers_userinfo_url_length CHECK (((userinfo_url IS NULL) OR (char_length(userinfo_url) <= 2048))),
    CONSTRAINT custom_oauth_providers_pkey PRIMARY KEY (id),
    CONSTRAINT custom_oauth_providers_identifier_key UNIQUE (identifier)
);
CREATE INDEX custom_oauth_providers_created_at_idx ON auth.custom_oauth_providers USING btree (created_at);
CREATE INDEX custom_oauth_providers_enabled_idx ON auth.custom_oauth_providers USING btree (enabled);
CREATE INDEX custom_oauth_providers_identifier_idx ON auth.custom_oauth_providers USING btree (identifier);
CREATE UNIQUE INDEX custom_oauth_providers_identifier_key ON auth.custom_oauth_providers USING btree (identifier);
CREATE UNIQUE INDEX custom_oauth_providers_pkey ON auth.custom_oauth_providers USING btree (id);
CREATE INDEX custom_oauth_providers_provider_type_idx ON auth.custom_oauth_providers USING btree (provider_type);

CREATE TABLE auth.flow_state (
    id uuid NOT NULL,
    user_id uuid,
    auth_code text,
    code_challenge_method code_challenge_method,
    code_challenge text,
    provider_type text NOT NULL,
    provider_access_token text,
    provider_refresh_token text,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    authentication_method text NOT NULL,
    auth_code_issued_at timestamp with time zone,
    invite_token text,
    referrer text,
    oauth_client_state_id uuid,
    linking_target_id uuid,
    email_optional boolean DEFAULT false NOT NULL,
    CONSTRAINT flow_state_pkey PRIMARY KEY (id)
);
CREATE INDEX flow_state_created_at_idx ON auth.flow_state USING btree (created_at DESC);
CREATE UNIQUE INDEX flow_state_pkey ON auth.flow_state USING btree (id);
CREATE INDEX idx_auth_code ON auth.flow_state USING btree (auth_code);
CREATE INDEX idx_user_id_auth_method ON auth.flow_state USING btree (user_id, authentication_method);

CREATE TABLE auth.identities (
    provider_id text NOT NULL,
    user_id uuid NOT NULL,
    identity_data jsonb NOT NULL,
    provider text NOT NULL,
    last_sign_in_at timestamp with time zone,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    email text,
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    CONSTRAINT identities_pkey PRIMARY KEY (id),
    CONSTRAINT identities_provider_id_provider_unique UNIQUE (provider_id, provider)
);
ALTER TABLE auth.identities ADD CONSTRAINT identities_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX identities_email_idx ON auth.identities USING btree (email text_pattern_ops);
CREATE UNIQUE INDEX identities_pkey ON auth.identities USING btree (id);
CREATE UNIQUE INDEX identities_provider_id_provider_unique ON auth.identities USING btree (provider_id, provider);
CREATE INDEX identities_user_id_idx ON auth.identities USING btree (user_id);

CREATE TABLE auth.instances (
    id uuid NOT NULL,
    uuid uuid,
    raw_base_config text,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    CONSTRAINT instances_pkey PRIMARY KEY (id)
);
CREATE UNIQUE INDEX instances_pkey ON auth.instances USING btree (id);

CREATE TABLE auth.mfa_amr_claims (
    session_id uuid NOT NULL,
    created_at timestamp with time zone NOT NULL,
    updated_at timestamp with time zone NOT NULL,
    authentication_method text NOT NULL,
    id uuid NOT NULL,
    CONSTRAINT amr_id_pk PRIMARY KEY (id),
    CONSTRAINT mfa_amr_claims_session_id_authentication_method_pkey UNIQUE (session_id, authentication_method)
);
ALTER TABLE auth.mfa_amr_claims ADD CONSTRAINT mfa_amr_claims_session_id_fkey FOREIGN KEY (session_id) REFERENCES auth.sessions(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX amr_id_pk ON auth.mfa_amr_claims USING btree (id);
CREATE UNIQUE INDEX mfa_amr_claims_session_id_authentication_method_pkey ON auth.mfa_amr_claims USING btree (session_id, authentication_method);

CREATE TABLE auth.mfa_challenges (
    id uuid NOT NULL,
    factor_id uuid NOT NULL,
    created_at timestamp with time zone NOT NULL,
    verified_at timestamp with time zone,
    ip_address inet NOT NULL,
    otp_code text,
    web_authn_session_data jsonb,
    CONSTRAINT mfa_challenges_pkey PRIMARY KEY (id)
);
ALTER TABLE auth.mfa_challenges ADD CONSTRAINT mfa_challenges_auth_factor_id_fkey FOREIGN KEY (factor_id) REFERENCES auth.mfa_factors(id) ON DELETE CASCADE;
CREATE INDEX mfa_challenge_created_at_idx ON auth.mfa_challenges USING btree (created_at DESC);
CREATE UNIQUE INDEX mfa_challenges_pkey ON auth.mfa_challenges USING btree (id);

CREATE TABLE auth.mfa_factors (
    id uuid NOT NULL,
    user_id uuid NOT NULL,
    friendly_name text,
    factor_type factor_type NOT NULL,
    status factor_status NOT NULL,
    created_at timestamp with time zone NOT NULL,
    updated_at timestamp with time zone NOT NULL,
    secret text,
    phone text,
    last_challenged_at timestamp with time zone,
    web_authn_credential jsonb,
    web_authn_aaguid uuid,
    last_webauthn_challenge_data jsonb,
    CONSTRAINT mfa_factors_pkey PRIMARY KEY (id),
    CONSTRAINT mfa_factors_last_challenged_at_key UNIQUE (last_challenged_at)
);
ALTER TABLE auth.mfa_factors ADD CONSTRAINT mfa_factors_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX factor_id_created_at_idx ON auth.mfa_factors USING btree (user_id, created_at);
CREATE UNIQUE INDEX mfa_factors_last_challenged_at_key ON auth.mfa_factors USING btree (last_challenged_at);
CREATE UNIQUE INDEX mfa_factors_pkey ON auth.mfa_factors USING btree (id);
CREATE UNIQUE INDEX mfa_factors_user_friendly_name_unique ON auth.mfa_factors USING btree (friendly_name, user_id) WHERE (TRIM(BOTH FROM friendly_name) <> ''::text);
CREATE INDEX mfa_factors_user_id_idx ON auth.mfa_factors USING btree (user_id);
CREATE UNIQUE INDEX unique_phone_factor_per_user ON auth.mfa_factors USING btree (user_id, phone);

CREATE TABLE auth.oauth_authorizations (
    id uuid NOT NULL,
    authorization_id text NOT NULL,
    client_id uuid NOT NULL,
    user_id uuid,
    redirect_uri text NOT NULL,
    scope text NOT NULL,
    state text,
    resource text,
    code_challenge text,
    code_challenge_method code_challenge_method,
    response_type oauth_response_type DEFAULT 'code'::auth.oauth_response_type NOT NULL,
    status oauth_authorization_status DEFAULT 'pending'::auth.oauth_authorization_status NOT NULL,
    authorization_code text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    expires_at timestamp with time zone DEFAULT (now() + '00:03:00'::interval) NOT NULL,
    approved_at timestamp with time zone,
    nonce text,
    CONSTRAINT oauth_authorizations_authorization_code_length CHECK ((char_length(authorization_code) <= 255)),
    CONSTRAINT oauth_authorizations_code_challenge_length CHECK ((char_length(code_challenge) <= 128)),
    CONSTRAINT oauth_authorizations_expires_at_future CHECK ((expires_at > created_at)),
    CONSTRAINT oauth_authorizations_nonce_length CHECK ((char_length(nonce) <= 255)),
    CONSTRAINT oauth_authorizations_redirect_uri_length CHECK ((char_length(redirect_uri) <= 2048)),
    CONSTRAINT oauth_authorizations_resource_length CHECK ((char_length(resource) <= 2048)),
    CONSTRAINT oauth_authorizations_scope_length CHECK ((char_length(scope) <= 4096)),
    CONSTRAINT oauth_authorizations_state_length CHECK ((char_length(state) <= 4096)),
    CONSTRAINT oauth_authorizations_pkey PRIMARY KEY (id),
    CONSTRAINT oauth_authorizations_authorization_code_key UNIQUE (authorization_code),
    CONSTRAINT oauth_authorizations_authorization_id_key UNIQUE (authorization_id)
);
ALTER TABLE auth.oauth_authorizations ADD CONSTRAINT oauth_authorizations_client_id_fkey FOREIGN KEY (client_id) REFERENCES auth.oauth_clients(id) ON DELETE CASCADE;
ALTER TABLE auth.oauth_authorizations ADD CONSTRAINT oauth_authorizations_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX oauth_auth_pending_exp_idx ON auth.oauth_authorizations USING btree (expires_at) WHERE (status = 'pending'::auth.oauth_authorization_status);
CREATE UNIQUE INDEX oauth_authorizations_authorization_code_key ON auth.oauth_authorizations USING btree (authorization_code);
CREATE UNIQUE INDEX oauth_authorizations_authorization_id_key ON auth.oauth_authorizations USING btree (authorization_id);
CREATE UNIQUE INDEX oauth_authorizations_pkey ON auth.oauth_authorizations USING btree (id);

CREATE TABLE auth.oauth_client_states (
    id uuid NOT NULL,
    provider_type text NOT NULL,
    code_verifier text,
    created_at timestamp with time zone NOT NULL,
    CONSTRAINT oauth_client_states_pkey PRIMARY KEY (id)
);
CREATE INDEX idx_oauth_client_states_created_at ON auth.oauth_client_states USING btree (created_at);
CREATE UNIQUE INDEX oauth_client_states_pkey ON auth.oauth_client_states USING btree (id);

CREATE TABLE auth.oauth_clients (
    id uuid NOT NULL,
    client_secret_hash text,
    registration_type oauth_registration_type NOT NULL,
    redirect_uris text NOT NULL,
    grant_types text NOT NULL,
    client_name text,
    client_uri text,
    logo_uri text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    deleted_at timestamp with time zone,
    client_type oauth_client_type DEFAULT 'confidential'::auth.oauth_client_type NOT NULL,
    token_endpoint_auth_method text NOT NULL,
    CONSTRAINT oauth_clients_client_name_length CHECK ((char_length(client_name) <= 1024)),
    CONSTRAINT oauth_clients_client_uri_length CHECK ((char_length(client_uri) <= 2048)),
    CONSTRAINT oauth_clients_logo_uri_length CHECK ((char_length(logo_uri) <= 2048)),
    CONSTRAINT oauth_clients_token_endpoint_auth_method_check CHECK ((token_endpoint_auth_method = ANY (ARRAY['client_secret_basic'::text, 'client_secret_post'::text, 'none'::text]))),
    CONSTRAINT oauth_clients_pkey PRIMARY KEY (id)
);
CREATE INDEX oauth_clients_deleted_at_idx ON auth.oauth_clients USING btree (deleted_at);
CREATE UNIQUE INDEX oauth_clients_pkey ON auth.oauth_clients USING btree (id);

CREATE TABLE auth.oauth_consents (
    id uuid NOT NULL,
    user_id uuid NOT NULL,
    client_id uuid NOT NULL,
    scopes text NOT NULL,
    granted_at timestamp with time zone DEFAULT now() NOT NULL,
    revoked_at timestamp with time zone,
    CONSTRAINT oauth_consents_revoked_after_granted CHECK (((revoked_at IS NULL) OR (revoked_at >= granted_at))),
    CONSTRAINT oauth_consents_scopes_length CHECK ((char_length(scopes) <= 2048)),
    CONSTRAINT oauth_consents_scopes_not_empty CHECK ((char_length(TRIM(BOTH FROM scopes)) > 0)),
    CONSTRAINT oauth_consents_pkey PRIMARY KEY (id),
    CONSTRAINT oauth_consents_user_client_unique UNIQUE (user_id, client_id)
);
ALTER TABLE auth.oauth_consents ADD CONSTRAINT oauth_consents_client_id_fkey FOREIGN KEY (client_id) REFERENCES auth.oauth_clients(id) ON DELETE CASCADE;
ALTER TABLE auth.oauth_consents ADD CONSTRAINT oauth_consents_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX oauth_consents_active_client_idx ON auth.oauth_consents USING btree (client_id) WHERE (revoked_at IS NULL);
CREATE INDEX oauth_consents_active_user_client_idx ON auth.oauth_consents USING btree (user_id, client_id) WHERE (revoked_at IS NULL);
CREATE UNIQUE INDEX oauth_consents_pkey ON auth.oauth_consents USING btree (id);
CREATE UNIQUE INDEX oauth_consents_user_client_unique ON auth.oauth_consents USING btree (user_id, client_id);
CREATE INDEX oauth_consents_user_order_idx ON auth.oauth_consents USING btree (user_id, granted_at DESC);

CREATE TABLE auth.one_time_tokens (
    id uuid NOT NULL,
    user_id uuid NOT NULL,
    token_type one_time_token_type NOT NULL,
    token_hash text NOT NULL,
    relates_to text NOT NULL,
    created_at timestamp without time zone DEFAULT now() NOT NULL,
    updated_at timestamp without time zone DEFAULT now() NOT NULL,
    CONSTRAINT one_time_tokens_token_hash_check CHECK ((char_length(token_hash) > 0)),
    CONSTRAINT one_time_tokens_pkey PRIMARY KEY (id)
);
ALTER TABLE auth.one_time_tokens ADD CONSTRAINT one_time_tokens_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX one_time_tokens_pkey ON auth.one_time_tokens USING btree (id);
CREATE INDEX one_time_tokens_relates_to_hash_idx ON auth.one_time_tokens USING hash (relates_to);
CREATE INDEX one_time_tokens_token_hash_hash_idx ON auth.one_time_tokens USING hash (token_hash);
CREATE UNIQUE INDEX one_time_tokens_user_id_token_type_key ON auth.one_time_tokens USING btree (user_id, token_type);

CREATE TABLE auth.refresh_tokens (
    instance_id uuid,
    id bigint DEFAULT nextval('auth.refresh_tokens_id_seq'::regclass) NOT NULL,
    token varchar(255),
    user_id varchar(255),
    revoked boolean,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    parent varchar(255),
    session_id uuid,
    CONSTRAINT refresh_tokens_pkey PRIMARY KEY (id),
    CONSTRAINT refresh_tokens_token_unique UNIQUE (token)
);
ALTER TABLE auth.refresh_tokens ADD CONSTRAINT refresh_tokens_session_id_fkey FOREIGN KEY (session_id) REFERENCES auth.sessions(id) ON DELETE CASCADE;
CREATE INDEX refresh_tokens_instance_id_idx ON auth.refresh_tokens USING btree (instance_id);
CREATE INDEX refresh_tokens_instance_id_user_id_idx ON auth.refresh_tokens USING btree (instance_id, user_id);
CREATE INDEX refresh_tokens_parent_idx ON auth.refresh_tokens USING btree (parent);
CREATE UNIQUE INDEX refresh_tokens_pkey ON auth.refresh_tokens USING btree (id);
CREATE INDEX refresh_tokens_session_id_revoked_idx ON auth.refresh_tokens USING btree (session_id, revoked);
CREATE UNIQUE INDEX refresh_tokens_token_unique ON auth.refresh_tokens USING btree (token);
CREATE INDEX refresh_tokens_updated_at_idx ON auth.refresh_tokens USING btree (updated_at DESC);

CREATE TABLE auth.saml_providers (
    id uuid NOT NULL,
    sso_provider_id uuid NOT NULL,
    entity_id text NOT NULL,
    metadata_xml text NOT NULL,
    metadata_url text,
    attribute_mapping jsonb,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    name_id_format text,
    CONSTRAINT entity_id not empty CHECK ((char_length(entity_id) > 0)),
    CONSTRAINT metadata_url not empty CHECK (((metadata_url = NULL::text) OR (char_length(metadata_url) > 0))),
    CONSTRAINT metadata_xml not empty CHECK ((char_length(metadata_xml) > 0)),
    CONSTRAINT saml_providers_pkey PRIMARY KEY (id),
    CONSTRAINT saml_providers_entity_id_key UNIQUE (entity_id)
);
ALTER TABLE auth.saml_providers ADD CONSTRAINT saml_providers_sso_provider_id_fkey FOREIGN KEY (sso_provider_id) REFERENCES auth.sso_providers(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX saml_providers_entity_id_key ON auth.saml_providers USING btree (entity_id);
CREATE UNIQUE INDEX saml_providers_pkey ON auth.saml_providers USING btree (id);
CREATE INDEX saml_providers_sso_provider_id_idx ON auth.saml_providers USING btree (sso_provider_id);

CREATE TABLE auth.saml_relay_states (
    id uuid NOT NULL,
    sso_provider_id uuid NOT NULL,
    request_id text NOT NULL,
    for_email text,
    redirect_to text,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    flow_state_id uuid,
    CONSTRAINT request_id not empty CHECK ((char_length(request_id) > 0)),
    CONSTRAINT saml_relay_states_pkey PRIMARY KEY (id)
);
ALTER TABLE auth.saml_relay_states ADD CONSTRAINT saml_relay_states_flow_state_id_fkey FOREIGN KEY (flow_state_id) REFERENCES auth.flow_state(id) ON DELETE CASCADE;
ALTER TABLE auth.saml_relay_states ADD CONSTRAINT saml_relay_states_sso_provider_id_fkey FOREIGN KEY (sso_provider_id) REFERENCES auth.sso_providers(id) ON DELETE CASCADE;
CREATE INDEX saml_relay_states_created_at_idx ON auth.saml_relay_states USING btree (created_at DESC);
CREATE INDEX saml_relay_states_for_email_idx ON auth.saml_relay_states USING btree (for_email);
CREATE UNIQUE INDEX saml_relay_states_pkey ON auth.saml_relay_states USING btree (id);
CREATE INDEX saml_relay_states_sso_provider_id_idx ON auth.saml_relay_states USING btree (sso_provider_id);

CREATE TABLE auth.schema_migrations (
    version varchar(255) NOT NULL,
    CONSTRAINT schema_migrations_pkey PRIMARY KEY (version)
);
CREATE UNIQUE INDEX schema_migrations_pkey ON auth.schema_migrations USING btree (version);

CREATE TABLE auth.sessions (
    id uuid NOT NULL,
    user_id uuid NOT NULL,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    factor_id uuid,
    aal aal_level,
    not_after timestamp with time zone,
    refreshed_at timestamp without time zone,
    user_agent text,
    ip inet,
    tag text,
    oauth_client_id uuid,
    refresh_token_hmac_key text,
    refresh_token_counter bigint,
    scopes text,
    CONSTRAINT sessions_scopes_length CHECK ((char_length(scopes) <= 4096)),
    CONSTRAINT sessions_pkey PRIMARY KEY (id)
);
ALTER TABLE auth.sessions ADD CONSTRAINT sessions_oauth_client_id_fkey FOREIGN KEY (oauth_client_id) REFERENCES auth.oauth_clients(id) ON DELETE CASCADE;
ALTER TABLE auth.sessions ADD CONSTRAINT sessions_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX sessions_not_after_idx ON auth.sessions USING btree (not_after DESC);
CREATE INDEX sessions_oauth_client_id_idx ON auth.sessions USING btree (oauth_client_id);
CREATE UNIQUE INDEX sessions_pkey ON auth.sessions USING btree (id);
CREATE INDEX sessions_user_id_idx ON auth.sessions USING btree (user_id);
CREATE INDEX user_id_created_at_idx ON auth.sessions USING btree (user_id, created_at);

CREATE TABLE auth.sso_domains (
    id uuid NOT NULL,
    sso_provider_id uuid NOT NULL,
    domain text NOT NULL,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    CONSTRAINT domain not empty CHECK ((char_length(domain) > 0)),
    CONSTRAINT sso_domains_pkey PRIMARY KEY (id)
);
ALTER TABLE auth.sso_domains ADD CONSTRAINT sso_domains_sso_provider_id_fkey FOREIGN KEY (sso_provider_id) REFERENCES auth.sso_providers(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX sso_domains_domain_idx ON auth.sso_domains USING btree (lower(domain));
CREATE UNIQUE INDEX sso_domains_pkey ON auth.sso_domains USING btree (id);
CREATE INDEX sso_domains_sso_provider_id_idx ON auth.sso_domains USING btree (sso_provider_id);

CREATE TABLE auth.sso_providers (
    id uuid NOT NULL,
    resource_id text,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    disabled boolean,
    CONSTRAINT resource_id not empty CHECK (((resource_id = NULL::text) OR (char_length(resource_id) > 0))),
    CONSTRAINT sso_providers_pkey PRIMARY KEY (id)
);
CREATE UNIQUE INDEX sso_providers_pkey ON auth.sso_providers USING btree (id);
CREATE UNIQUE INDEX sso_providers_resource_id_idx ON auth.sso_providers USING btree (lower(resource_id));
CREATE INDEX sso_providers_resource_id_pattern_idx ON auth.sso_providers USING btree (resource_id text_pattern_ops);

CREATE TABLE auth.users (
    instance_id uuid,
    id uuid NOT NULL,
    aud varchar(255),
    role varchar(255),
    email varchar(255),
    encrypted_password varchar(255),
    email_confirmed_at timestamp with time zone,
    invited_at timestamp with time zone,
    confirmation_token varchar(255),
    confirmation_sent_at timestamp with time zone,
    recovery_token varchar(255),
    recovery_sent_at timestamp with time zone,
    email_change_token_new varchar(255),
    email_change varchar(255),
    email_change_sent_at timestamp with time zone,
    last_sign_in_at timestamp with time zone,
    raw_app_meta_data jsonb,
    raw_user_meta_data jsonb,
    is_super_admin boolean,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    phone text DEFAULT NULL::character varying,
    phone_confirmed_at timestamp with time zone,
    phone_change text DEFAULT ''::character varying,
    phone_change_token varchar(255) DEFAULT ''::character varying,
    phone_change_sent_at timestamp with time zone,
    confirmed_at timestamp with time zone,
    email_change_token_current varchar(255) DEFAULT ''::character varying,
    email_change_confirm_status smallint DEFAULT 0,
    banned_until timestamp with time zone,
    reauthentication_token varchar(255) DEFAULT ''::character varying,
    reauthentication_sent_at timestamp with time zone,
    is_sso_user boolean DEFAULT false NOT NULL,
    deleted_at timestamp with time zone,
    is_anonymous boolean DEFAULT false NOT NULL,
    CONSTRAINT users_email_change_confirm_status_check CHECK (((email_change_confirm_status >= 0) AND (email_change_confirm_status <= 2))),
    CONSTRAINT users_pkey PRIMARY KEY (id),
    CONSTRAINT users_phone_key UNIQUE (phone)
);
CREATE UNIQUE INDEX confirmation_token_idx ON auth.users USING btree (confirmation_token) WHERE ((confirmation_token)::text !~ '^[0-9 ]*$'::text);
CREATE UNIQUE INDEX email_change_token_current_idx ON auth.users USING btree (email_change_token_current) WHERE ((email_change_token_current)::text !~ '^[0-9 ]*$'::text);
CREATE UNIQUE INDEX email_change_token_new_idx ON auth.users USING btree (email_change_token_new) WHERE ((email_change_token_new)::text !~ '^[0-9 ]*$'::text);
CREATE UNIQUE INDEX reauthentication_token_idx ON auth.users USING btree (reauthentication_token) WHERE ((reauthentication_token)::text !~ '^[0-9 ]*$'::text);
CREATE UNIQUE INDEX recovery_token_idx ON auth.users USING btree (recovery_token) WHERE ((recovery_token)::text !~ '^[0-9 ]*$'::text);
CREATE UNIQUE INDEX users_email_partial_key ON auth.users USING btree (email) WHERE (is_sso_user = false);
CREATE INDEX users_instance_id_email_idx ON auth.users USING btree (instance_id, lower((email)::text));
CREATE INDEX users_instance_id_idx ON auth.users USING btree (instance_id);
CREATE INDEX users_is_anonymous_idx ON auth.users USING btree (is_anonymous);
CREATE UNIQUE INDEX users_phone_key ON auth.users USING btree (phone);
CREATE UNIQUE INDEX users_pkey ON auth.users USING btree (id);

CREATE TABLE auth.webauthn_challenges (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid,
    challenge_type text NOT NULL,
    session_data jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    CONSTRAINT webauthn_challenges_challenge_type_check CHECK ((challenge_type = ANY (ARRAY['signup'::text, 'registration'::text, 'authentication'::text]))),
    CONSTRAINT webauthn_challenges_pkey PRIMARY KEY (id)
);
ALTER TABLE auth.webauthn_challenges ADD CONSTRAINT webauthn_challenges_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX webauthn_challenges_expires_at_idx ON auth.webauthn_challenges USING btree (expires_at);
CREATE UNIQUE INDEX webauthn_challenges_pkey ON auth.webauthn_challenges USING btree (id);
CREATE INDEX webauthn_challenges_user_id_idx ON auth.webauthn_challenges USING btree (user_id);

CREATE TABLE auth.webauthn_credentials (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    credential_id bytea NOT NULL,
    public_key bytea NOT NULL,
    attestation_type text DEFAULT ''::text NOT NULL,
    aaguid uuid,
    sign_count bigint DEFAULT 0 NOT NULL,
    transports jsonb DEFAULT '[]'::jsonb NOT NULL,
    backup_eligible boolean DEFAULT false NOT NULL,
    backed_up boolean DEFAULT false NOT NULL,
    friendly_name text DEFAULT ''::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    last_used_at timestamp with time zone,
    CONSTRAINT webauthn_credentials_pkey PRIMARY KEY (id)
);
ALTER TABLE auth.webauthn_credentials ADD CONSTRAINT webauthn_credentials_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX webauthn_credentials_credential_id_key ON auth.webauthn_credentials USING btree (credential_id);
CREATE UNIQUE INDEX webauthn_credentials_pkey ON auth.webauthn_credentials USING btree (id);
CREATE INDEX webauthn_credentials_user_id_idx ON auth.webauthn_credentials USING btree (user_id);

CREATE TABLE public.account_deletion_requests (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    status deletion_request_status DEFAULT 'pending'::deletion_request_status NOT NULL,
    requested_at timestamp with time zone DEFAULT now() NOT NULL,
    scheduled_at timestamp with time zone NOT NULL,
    cancelled_at timestamp with time zone,
    started_at timestamp with time zone,
    completed_at timestamp with time zone,
    reason text,
    request_source text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_deletion_completed_after_started CHECK (((completed_at IS NULL) OR (started_at IS NULL) OR (completed_at >= started_at))),
    CONSTRAINT chk_deletion_scheduled_after_requested CHECK ((scheduled_at >= requested_at)),
    CONSTRAINT chk_deletion_started_after_requested CHECK (((started_at IS NULL) OR (started_at >= requested_at))),
    CONSTRAINT account_deletion_requests_pkey PRIMARY KEY (id)
);
CREATE UNIQUE INDEX account_deletion_requests_pkey ON public.account_deletion_requests USING btree (id);
CREATE INDEX idx_account_deletion_requests_status_scheduled ON public.account_deletion_requests USING btree (status, scheduled_at);
CREATE INDEX idx_account_deletion_requests_user_id ON public.account_deletion_requests USING btree (user_id);
CREATE INDEX idx_deletion_scheduler ON public.account_deletion_requests USING btree (scheduled_at) WHERE (status = 'pending'::deletion_request_status);
CREATE UNIQUE INDEX uq_account_deletion_requests_active_user ON public.account_deletion_requests USING btree (user_id) WHERE (status = ANY (ARRAY['pending'::deletion_request_status, 'processing'::deletion_request_status]));

CREATE TABLE public.account_erasure_ledger (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    deletion_request_id uuid NOT NULL,
    effective_deleted_at timestamp with time zone NOT NULL,
    erasure_completed_at timestamp with time zone,
    erasure_version integer DEFAULT 1 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT account_erasure_ledger_pkey PRIMARY KEY (id),
    CONSTRAINT uq_account_erasure_ledger_request UNIQUE (deletion_request_id)
);
ALTER TABLE public.account_erasure_ledger ADD CONSTRAINT fk_account_erasure_ledger_request FOREIGN KEY (deletion_request_id) REFERENCES account_deletion_requests(id);
CREATE UNIQUE INDEX account_erasure_ledger_pkey ON public.account_erasure_ledger USING btree (id);
CREATE INDEX idx_account_erasure_ledger_deleted_at ON public.account_erasure_ledger USING btree (effective_deleted_at);
CREATE INDEX idx_account_erasure_ledger_user ON public.account_erasure_ledger USING btree (user_id);
CREATE UNIQUE INDEX uq_account_erasure_ledger_request ON public.account_erasure_ledger USING btree (deletion_request_id);

CREATE TABLE public.account_erasure_tasks (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    deletion_request_id uuid NOT NULL,
    user_id uuid NOT NULL,
    domain text NOT NULL,
    status erasure_task_status DEFAULT 'pending'::erasure_task_status NOT NULL,
    attempt_count integer DEFAULT 0 NOT NULL,
    started_at timestamp with time zone,
    completed_at timestamp with time zone,
    last_error text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_erasure_attempt_count CHECK ((attempt_count >= 0)),
    CONSTRAINT account_erasure_tasks_pkey PRIMARY KEY (id),
    CONSTRAINT uq_account_erasure_task UNIQUE (deletion_request_id, domain)
);
ALTER TABLE public.account_erasure_tasks ADD CONSTRAINT fk_account_erasure_tasks_request FOREIGN KEY (deletion_request_id) REFERENCES account_deletion_requests(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX account_erasure_tasks_pkey ON public.account_erasure_tasks USING btree (id);
CREATE INDEX idx_account_erasure_tasks_request ON public.account_erasure_tasks USING btree (deletion_request_id);
CREATE INDEX idx_account_erasure_tasks_status ON public.account_erasure_tasks USING btree (status);
CREATE INDEX idx_account_erasure_tasks_user ON public.account_erasure_tasks USING btree (user_id);
CREATE INDEX idx_erasure_worker ON public.account_erasure_tasks USING btree (created_at) WHERE (status = ANY (ARRAY['pending'::erasure_task_status, 'failed'::erasure_task_status]));
CREATE UNIQUE INDEX uq_account_erasure_task ON public.account_erasure_tasks USING btree (deletion_request_id, domain);

CREATE TABLE public.account_lifecycle (
    user_id uuid NOT NULL,
    status account_status DEFAULT 'active'::account_status NOT NULL,
    deactivated_at timestamp with time zone,
    deletion_requested_at timestamp with time zone,
    deletion_scheduled_at timestamp with time zone,
    deletion_cancelled_at timestamp with time zone,
    deletion_started_at timestamp with time zone,
    deleted_at timestamp with time zone,
    erasure_due_at timestamp with time zone,
    erasure_completed_at timestamp with time zone,
    deletion_reason text,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT account_lifecycle_pkey PRIMARY KEY (user_id)
);
CREATE UNIQUE INDEX account_lifecycle_pkey ON public.account_lifecycle USING btree (user_id);

CREATE TABLE public.account_retention_holds (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    data_category text NOT NULL,
    legal_basis text NOT NULL,
    reason text NOT NULL,
    retain_until timestamp with time zone,
    case_reference text,
    active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_retention_hold_until CHECK (((retain_until IS NULL) OR (retain_until >= created_at))),
    CONSTRAINT account_retention_holds_pkey PRIMARY KEY (id)
);
CREATE UNIQUE INDEX account_retention_holds_pkey ON public.account_retention_holds USING btree (id);
CREATE INDEX idx_account_retention_holds_active ON public.account_retention_holds USING btree (user_id, active);
CREATE INDEX idx_account_retention_holds_user ON public.account_retention_holds USING btree (user_id);

CREATE TABLE public.achievement_definitions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    code text NOT NULL,
    name text NOT NULL,
    description text,
    icon text,
    eligibility_rules jsonb DEFAULT '{}'::jsonb NOT NULL,
    rule_ast jsonb NOT NULL,
    evaluation_period text DEFAULT 'LIFETIME'::text NOT NULL,
    repeatable boolean DEFAULT false NOT NULL,
    max_unlocks integer,
    gold_amount integer DEFAULT 0 NOT NULL,
    silver_amount integer DEFAULT 0 NOT NULL,
    coins integer DEFAULT 0 NOT NULL,
    xp_amount integer DEFAULT 0 NOT NULL,
    reversal_policy text DEFAULT 'RETAIN'::text NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    is_visible boolean DEFAULT true NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    silver_per_gold_snapshot integer,
    CONSTRAINT achievement_definitions_coins_check CHECK ((coins >= 0)),
    CONSTRAINT achievement_definitions_evaluation_period_check CHECK ((evaluation_period = ANY (ARRAY['DAILY'::text, 'WEEKLY'::text, 'MONTHLY'::text, 'LIFETIME'::text]))),
    CONSTRAINT achievement_definitions_gold_amount_check CHECK ((gold_amount >= 0)),
    CONSTRAINT achievement_definitions_max_unlocks_check CHECK (((max_unlocks IS NULL) OR (max_unlocks >= 1))),
    CONSTRAINT achievement_definitions_reversal_policy_check CHECK ((reversal_policy = ANY (ARRAY['RETAIN'::text, 'REVERSE'::text]))),
    CONSTRAINT achievement_definitions_silver_amount_check CHECK ((silver_amount >= 0)),
    CONSTRAINT achievement_definitions_xp_amount_check CHECK ((xp_amount >= 0)),
    CONSTRAINT achievement_definitions_pkey PRIMARY KEY (id),
    CONSTRAINT achievement_definitions_code_key UNIQUE (code)
);
CREATE UNIQUE INDEX achievement_definitions_code_key ON public.achievement_definitions USING btree (code);
CREATE UNIQUE INDEX achievement_definitions_pkey ON public.achievement_definitions USING btree (id);
CREATE INDEX idx_achievement_defs_active_visible ON public.achievement_definitions USING btree (is_active, is_visible);

CREATE TABLE public.achievement_evaluation_events (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    event_type text NOT NULL,
    source_type text,
    timezone_name text DEFAULT 'UTC'::text NOT NULL,
    status text DEFAULT 'PENDING'::text NOT NULL,
    attempts integer DEFAULT 0 NOT NULL,
    max_attempts integer DEFAULT 5 NOT NULL,
    next_retry_at timestamp with time zone DEFAULT now() NOT NULL,
    last_error text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    processed_at timestamp with time zone,
    CONSTRAINT achievement_evaluation_events_attempts_check CHECK ((attempts >= 0)),
    CONSTRAINT achievement_evaluation_events_max_attempts_check CHECK ((max_attempts >= 1)),
    CONSTRAINT achievement_evaluation_events_status_check CHECK ((status = ANY (ARRAY['PENDING'::text, 'PROCESSING'::text, 'COMPLETED'::text, 'FAILED'::text]))),
    CONSTRAINT achievement_evaluation_events_pkey PRIMARY KEY (id)
);
CREATE UNIQUE INDEX achievement_evaluation_events_pkey ON public.achievement_evaluation_events USING btree (id);
CREATE INDEX idx_ach_eval_events_pending ON public.achievement_evaluation_events USING btree (status, next_retry_at, created_at) WHERE (status = 'PENDING'::text);
CREATE INDEX idx_ach_eval_events_user ON public.achievement_evaluation_events USING btree (user_id, created_at DESC);

CREATE TABLE public.admin_challenge_audit_log (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    challenge_id uuid,
    config_version_id uuid,
    participant_id uuid,
    actor_user_id uuid NOT NULL,
    action text NOT NULL,
    reason text,
    details jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT admin_challenge_audit_log_pkey PRIMARY KEY (id)
);
ALTER TABLE public.admin_challenge_audit_log ADD CONSTRAINT admin_challenge_audit_log_challenge_id_fkey FOREIGN KEY (challenge_id) REFERENCES challenges(id) ON DELETE CASCADE;
ALTER TABLE public.admin_challenge_audit_log ADD CONSTRAINT admin_challenge_audit_log_config_version_id_fkey FOREIGN KEY (config_version_id) REFERENCES challenge_config_versions(id) ON DELETE SET NULL;
ALTER TABLE public.admin_challenge_audit_log ADD CONSTRAINT admin_challenge_audit_log_participant_id_fkey FOREIGN KEY (participant_id) REFERENCES challenge_participants(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX admin_challenge_audit_log_pkey ON public.admin_challenge_audit_log USING btree (id);
CREATE INDEX idx_admin_challenge_audit_actor_created ON public.admin_challenge_audit_log USING btree (actor_user_id, created_at DESC);
CREATE INDEX idx_admin_challenge_audit_challenge_created ON public.admin_challenge_audit_log USING btree (challenge_id, created_at DESC);

CREATE TABLE public.ai_chat_messages (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    conversation_id uuid NOT NULL,
    user_id uuid NOT NULL,
    role text NOT NULL,
    content text,
    image_url text,
    image_analysis jsonb,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT ai_chat_messages_role_check CHECK ((role = ANY (ARRAY['user'::text, 'assistant'::text]))),
    CONSTRAINT ai_chat_messages_pkey PRIMARY KEY (id)
);
ALTER TABLE public.ai_chat_messages ADD CONSTRAINT ai_chat_messages_conversation_id_fkey FOREIGN KEY (conversation_id) REFERENCES ai_conversations(id) ON DELETE CASCADE;
ALTER TABLE public.ai_chat_messages ADD CONSTRAINT ai_chat_messages_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX ai_chat_messages_pkey ON public.ai_chat_messages USING btree (id);
CREATE INDEX idx_ai_chat_messages_convo ON public.ai_chat_messages USING btree (conversation_id, created_at);
CREATE INDEX idx_ai_chat_messages_created_at ON public.ai_chat_messages USING btree (created_at);
CREATE INDEX idx_ai_chat_messages_user_id ON public.ai_chat_messages USING btree (user_id);

CREATE TABLE public.ai_conversations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    title text,
    context_type text DEFAULT 'nutrition'::text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    CONSTRAINT ai_conversations_context_type_check CHECK ((context_type = ANY (ARRAY['nutrition'::text, 'health'::text, 'general'::text]))),
    CONSTRAINT ai_conversations_pkey PRIMARY KEY (id)
);
ALTER TABLE public.ai_conversations ADD CONSTRAINT ai_conversations_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX ai_conversations_pkey ON public.ai_conversations USING btree (id);
CREATE INDEX idx_ai_conversations_created_at ON public.ai_conversations USING btree (created_at);
CREATE INDEX idx_ai_conversations_user ON public.ai_conversations USING btree (user_id);
CREATE INDEX idx_ai_conversations_user_id ON public.ai_conversations USING btree (user_id);

CREATE TABLE public.ai_inferences (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    session_id uuid NOT NULL,
    parent_inference_id uuid,
    original_inference_id uuid,
    rerun_number integer DEFAULT 0 NOT NULL,
    inference_type text NOT NULL,
    model text NOT NULL,
    prompt_version text NOT NULL,
    status text NOT NULL,
    request_data jsonb DEFAULT '{}'::jsonb NOT NULL,
    response_data jsonb DEFAULT '{}'::jsonb NOT NULL,
    image_url text,
    latency_ms integer,
    error_code text,
    error_message text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT ai_inferences_latency_ms_check CHECK (((latency_ms IS NULL) OR (latency_ms >= 0))),
    CONSTRAINT ai_inferences_rerun_number_check CHECK ((rerun_number >= 0)),
    CONSTRAINT ai_inferences_pkey PRIMARY KEY (id)
);
ALTER TABLE public.ai_inferences ADD CONSTRAINT ai_inferences_original_inference_id_fkey FOREIGN KEY (original_inference_id) REFERENCES ai_inferences(id) ON DELETE SET NULL;
ALTER TABLE public.ai_inferences ADD CONSTRAINT ai_inferences_parent_inference_id_fkey FOREIGN KEY (parent_inference_id) REFERENCES ai_inferences(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX ai_inferences_pkey ON public.ai_inferences USING btree (id);
CREATE INDEX idx_ai_inferences_original ON public.ai_inferences USING btree (original_inference_id, rerun_number);
CREATE INDEX idx_ai_inferences_session_created ON public.ai_inferences USING btree (session_id, created_at DESC);
CREATE INDEX idx_ai_inferences_user_created ON public.ai_inferences USING btree (user_id, created_at DESC);

CREATE TABLE public.ap_challenge_items (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    notification_id uuid,
    user_id uuid NOT NULL,
    challenge_id uuid,
    inviter_name text,
    group_name text,
    status text DEFAULT 'PENDING'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT ap_challenge_items_status_check CHECK ((status = ANY (ARRAY['PENDING'::text, 'ACCEPTED'::text, 'DECLINED'::text]))),
    CONSTRAINT ap_challenge_items_pkey PRIMARY KEY (id)
);
ALTER TABLE public.ap_challenge_items ADD CONSTRAINT ap_challenge_items_notification_id_fkey FOREIGN KEY (notification_id) REFERENCES ap_notifications(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX ap_challenge_items_pkey ON public.ap_challenge_items USING btree (id);
CREATE INDEX idx_ap_challenge_items_created_at ON public.ap_challenge_items USING btree (created_at);
CREATE INDEX idx_ap_challenge_items_notification ON public.ap_challenge_items USING btree (notification_id);
CREATE INDEX idx_ap_challenge_items_status ON public.ap_challenge_items USING btree (status);
CREATE INDEX idx_ap_challenge_items_user ON public.ap_challenge_items USING btree (user_id);
CREATE INDEX idx_ap_challenge_items_user_id ON public.ap_challenge_items USING btree (user_id);

CREATE TABLE public.ap_invite_items (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    notification_id uuid,
    user_id uuid NOT NULL,
    from_user_id uuid,
    user_name text,
    user_bio text,
    avatar_uri text,
    status text DEFAULT 'PENDING'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT ap_invite_items_status_check CHECK ((status = ANY (ARRAY['PENDING'::text, 'ACCEPTED'::text, 'DECLINED'::text]))),
    CONSTRAINT ap_invite_items_pkey PRIMARY KEY (id)
);
ALTER TABLE public.ap_invite_items ADD CONSTRAINT ap_invite_items_notification_id_fkey FOREIGN KEY (notification_id) REFERENCES ap_notifications(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX ap_invite_items_pkey ON public.ap_invite_items USING btree (id);
CREATE INDEX idx_ap_invite_items_created_at ON public.ap_invite_items USING btree (created_at);
CREATE INDEX idx_ap_invite_items_notification ON public.ap_invite_items USING btree (notification_id);
CREATE INDEX idx_ap_invite_items_status ON public.ap_invite_items USING btree (status);
CREATE INDEX idx_ap_invite_items_user ON public.ap_invite_items USING btree (user_id);
CREATE INDEX idx_ap_invite_items_user_id ON public.ap_invite_items USING btree (user_id);

CREATE TABLE public.ap_notifications (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    notification_type text NOT NULL,
    title text NOT NULL,
    body text,
    read boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    actor_id uuid,
    action_status text,
    CONSTRAINT ap_notifications_pkey PRIMARY KEY (id)
);
ALTER TABLE public.ap_notifications ADD CONSTRAINT ap_notifications_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX ap_notifications_pkey ON public.ap_notifications USING btree (id);
CREATE INDEX idx_ap_notifications_created_at ON public.ap_notifications USING btree (created_at);
CREATE INDEX idx_ap_notifications_user ON public.ap_notifications USING btree (user_id);
CREATE INDEX idx_ap_notifications_user_id ON public.ap_notifications USING btree (user_id);

CREATE TABLE public.ap_push_tokens (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    token text NOT NULL,
    platform text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT ap_push_tokens_platform_check CHECK ((platform = ANY (ARRAY['ios'::text, 'android'::text, 'web'::text]))),
    CONSTRAINT ap_push_tokens_pkey PRIMARY KEY (id),
    CONSTRAINT ap_push_tokens_user_id_token_key UNIQUE (user_id, token)
);
CREATE UNIQUE INDEX ap_push_tokens_pkey ON public.ap_push_tokens USING btree (id);
CREATE UNIQUE INDEX ap_push_tokens_user_id_token_key ON public.ap_push_tokens USING btree (user_id, token);
CREATE INDEX idx_ap_push_tokens_created_at ON public.ap_push_tokens USING btree (created_at);
CREATE INDEX idx_ap_push_tokens_user ON public.ap_push_tokens USING btree (user_id);
CREATE INDEX idx_ap_push_tokens_user_id ON public.ap_push_tokens USING btree (user_id);

CREATE TABLE public.ap_request_items (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    notification_id uuid,
    user_id uuid NOT NULL,
    request_type text NOT NULL,
    title text NOT NULL,
    body text,
    actor_avatar_uri text,
    status text DEFAULT 'PENDING'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT ap_request_items_request_type_check CHECK ((request_type = ANY (ARRAY['FRIEND_REQUEST'::text, 'ACTIVITY_INVITE'::text, 'CHALLENGE_JOIN'::text]))),
    CONSTRAINT ap_request_items_status_check CHECK ((status = ANY (ARRAY['PENDING'::text, 'ACCEPTED'::text, 'DECLINED'::text]))),
    CONSTRAINT ap_request_items_pkey PRIMARY KEY (id)
);
ALTER TABLE public.ap_request_items ADD CONSTRAINT ap_request_items_notification_id_fkey FOREIGN KEY (notification_id) REFERENCES ap_notifications(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX ap_request_items_pkey ON public.ap_request_items USING btree (id);
CREATE INDEX idx_ap_request_items_created_at ON public.ap_request_items USING btree (created_at);
CREATE INDEX idx_ap_request_items_notification ON public.ap_request_items USING btree (notification_id);
CREATE INDEX idx_ap_request_items_status ON public.ap_request_items USING btree (status);
CREATE INDEX idx_ap_request_items_user ON public.ap_request_items USING btree (user_id);
CREATE INDEX idx_ap_request_items_user_id ON public.ap_request_items USING btree (user_id);

CREATE TABLE public.apple_review_cognito_grants (
    challenge_id uuid NOT NULL,
    attempt_id uuid NOT NULL,
    canonical_user_id uuid NOT NULL,
    cognito_sub text NOT NULL,
    pool_id text NOT NULL,
    client_id text NOT NULL,
    secret_digest character NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    consumed_at timestamp with time zone,
    CONSTRAINT apple_review_cognito_grants_pkey PRIMARY KEY (challenge_id),
    CONSTRAINT apple_review_cognito_grants_attempt_id_key UNIQUE (attempt_id)
);
ALTER TABLE public.apple_review_cognito_grants ADD CONSTRAINT apple_review_cognito_grants_attempt_id_fkey FOREIGN KEY (attempt_id) REFERENCES apple_review_login_attempts(id);
ALTER TABLE public.apple_review_cognito_grants ADD CONSTRAINT apple_review_cognito_grants_canonical_user_id_fkey FOREIGN KEY (canonical_user_id) REFERENCES profiles(id);
ALTER TABLE public.apple_review_cognito_grants ADD CONSTRAINT apple_review_cognito_grants_challenge_id_fkey FOREIGN KEY (challenge_id) REFERENCES otp_auth_challenges(id);
CREATE UNIQUE INDEX apple_review_cognito_grants_attempt_id_key ON public.apple_review_cognito_grants USING btree (attempt_id);
CREATE UNIQUE INDEX apple_review_cognito_grants_pkey ON public.apple_review_cognito_grants USING btree (challenge_id);

CREATE TABLE public.apple_review_login_attempts (
    id uuid NOT NULL,
    canonical_user_id uuid NOT NULL,
    cognito_sub text NOT NULL,
    mobile_digest character NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    failures integer DEFAULT 0 NOT NULL,
    verified_at timestamp with time zone,
    consumed_at timestamp with time zone,
    CONSTRAINT apple_review_login_attempts_failures_check CHECK (((failures >= 0) AND (failures <= 5))),
    CONSTRAINT apple_review_login_attempts_pkey PRIMARY KEY (id)
);
ALTER TABLE public.apple_review_login_attempts ADD CONSTRAINT apple_review_login_attempts_canonical_user_id_fkey FOREIGN KEY (canonical_user_id) REFERENCES profiles(id);
CREATE INDEX apple_review_attempts_by_owner ON public.apple_review_login_attempts USING btree (canonical_user_id, created_at DESC);
CREATE UNIQUE INDEX apple_review_login_attempts_pkey ON public.apple_review_login_attempts USING btree (id);

CREATE TABLE public.appointment_remarks (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    appointment_id uuid NOT NULL,
    expert_id uuid NOT NULL,
    remarks text,
    prescriptions jsonb DEFAULT '[]'::jsonb,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    sections jsonb DEFAULT '{}'::jsonb,
    shared_with_user boolean DEFAULT true,
    attachment_url text,
    attachment_name text,
    attachment_mime text,
    CONSTRAINT appointment_remarks_pkey PRIMARY KEY (id),
    CONSTRAINT appointment_remarks_appointment_expert_unique UNIQUE (appointment_id, expert_id)
);
ALTER TABLE public.appointment_remarks ADD CONSTRAINT appointment_remarks_appointment_id_fkey FOREIGN KEY (appointment_id) REFERENCES appointments(id) ON DELETE CASCADE;
ALTER TABLE public.appointment_remarks ADD CONSTRAINT appointment_remarks_expert_id_fkey FOREIGN KEY (expert_id) REFERENCES expert_profiles(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX appointment_remarks_appointment_expert_unique ON public.appointment_remarks USING btree (appointment_id, expert_id);
CREATE UNIQUE INDEX appointment_remarks_pkey ON public.appointment_remarks USING btree (id);
CREATE INDEX idx_appointment_remarks_created_at ON public.appointment_remarks USING btree (created_at);

CREATE TABLE public.appointments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    expert_id uuid NOT NULL,
    scheduled_at timestamp with time zone NOT NULL,
    duration_minutes integer DEFAULT 30 NOT NULL,
    status text DEFAULT 'pending'::text NOT NULL,
    notes text,
    cancel_reason text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    meeting_link text,
    CONSTRAINT appointments_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'confirmed'::text, 'completed'::text, 'cancelled'::text, 'rejected'::text]))),
    CONSTRAINT appointments_pkey PRIMARY KEY (id)
);
ALTER TABLE public.appointments ADD CONSTRAINT appointments_expert_id_fkey FOREIGN KEY (expert_id) REFERENCES expert_profiles(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX appointments_pkey ON public.appointments USING btree (id);
CREATE INDEX idx_appointments_created_at ON public.appointments USING btree (created_at);
CREATE INDEX idx_appointments_expert ON public.appointments USING btree (expert_id, created_at DESC);
CREATE INDEX idx_appointments_status ON public.appointments USING btree (status);
CREATE INDEX idx_appointments_user ON public.appointments USING btree (user_id, created_at DESC);
CREATE INDEX idx_appointments_user_id ON public.appointments USING btree (user_id);
CREATE TRIGGER trg_appointment_booked AFTER INSERT ON public.appointments FOR EACH ROW EXECUTE FUNCTION notify_appointment_booked();

CREATE TABLE public.auth_identities (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    provider text NOT NULL,
    provider_user_id text NOT NULL,
    user_id uuid NOT NULL,
    email text,
    mobile_no text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT auth_identities_pkey PRIMARY KEY (id),
    CONSTRAINT auth_identities_provider_subject_key UNIQUE (provider, provider_user_id),
    CONSTRAINT auth_identities_provider_user_key UNIQUE (provider, user_id)
);
ALTER TABLE public.auth_identities ADD CONSTRAINT auth_identities_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX auth_identities_pkey ON public.auth_identities USING btree (id);
CREATE UNIQUE INDEX auth_identities_provider_subject_key ON public.auth_identities USING btree (provider, provider_user_id);
CREATE UNIQUE INDEX auth_identities_provider_user_key ON public.auth_identities USING btree (provider, user_id);
CREATE INDEX idx_auth_identities_email ON public.auth_identities USING btree (email) WHERE (email IS NOT NULL);
CREATE INDEX idx_auth_identities_mobile ON public.auth_identities USING btree (mobile_no) WHERE (mobile_no IS NOT NULL);
CREATE INDEX idx_auth_identities_user_id ON public.auth_identities USING btree (user_id);

CREATE TABLE public.board_configs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    theme text DEFAULT 'blue'::text NOT NULL,
    header_bg_image_url text,
    card_shape text DEFAULT 'rounded'::text NOT NULL,
    profile_shape text DEFAULT 'circle'::text NOT NULL,
    name_font text DEFAULT 'sans'::text NOT NULL,
    name_effect text DEFAULT 'none'::text NOT NULL,
    floating_effect text DEFAULT 'none'::text NOT NULL,
    effect_color text DEFAULT '#FFFFFF'::text NOT NULL,
    interactive_fx text DEFAULT 'none'::text NOT NULL,
    active_badge text DEFAULT 'none'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT board_configs_active_badge_check CHECK ((active_badge = ANY (ARRAY['star'::text, 'fire'::text, 'trophy'::text, 'crown'::text, 'none'::text]))),
    CONSTRAINT board_configs_card_shape_check CHECK ((card_shape = ANY (ARRAY['waves'::text, 'fluid'::text, 'rounded'::text, 'sharp'::text, 'circle'::text, 'hexagon'::text]))),
    CONSTRAINT board_configs_floating_effect_check CHECK ((floating_effect = ANY (ARRAY['none'::text, 'glow'::text, 'shadow'::text, 'neon'::text, 'gradient'::text, 'sparkle'::text, 'float'::text, 'pulse'::text, 'bounce'::text]))),
    CONSTRAINT board_configs_interactive_fx_check CHECK ((interactive_fx = ANY (ARRAY['none'::text, 'glow'::text, 'shadow'::text, 'neon'::text, 'gradient'::text, 'sparkle'::text, 'float'::text, 'pulse'::text, 'bounce'::text]))),
    CONSTRAINT board_configs_name_effect_check CHECK ((name_effect = ANY (ARRAY['none'::text, 'glow'::text, 'shadow'::text, 'neon'::text, 'gradient'::text, 'sparkle'::text, 'float'::text, 'pulse'::text, 'bounce'::text]))),
    CONSTRAINT board_configs_name_font_check CHECK ((name_font = ANY (ARRAY['sans'::text, 'serif'::text, 'mono'::text, 'display'::text, 'handwriting'::text]))),
    CONSTRAINT board_configs_profile_shape_check CHECK ((profile_shape = ANY (ARRAY['waves'::text, 'fluid'::text, 'rounded'::text, 'sharp'::text, 'circle'::text, 'hexagon'::text]))),
    CONSTRAINT board_configs_theme_check CHECK ((theme = ANY (ARRAY['blue'::text, 'purple'::text, 'rose'::text, 'green'::text, 'orange'::text, 'dark'::text]))),
    CONSTRAINT board_configs_pkey PRIMARY KEY (id),
    CONSTRAINT board_configs_user_id_key UNIQUE (user_id)
);
ALTER TABLE public.board_configs ADD CONSTRAINT board_configs_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX board_configs_pkey ON public.board_configs USING btree (id);
CREATE UNIQUE INDEX board_configs_user_id_key ON public.board_configs USING btree (user_id);
CREATE INDEX idx_board_configs_created_at ON public.board_configs USING btree (created_at);
CREATE INDEX idx_board_configs_user_id ON public.board_configs USING btree (user_id);
CREATE TRIGGER trg_board_configs_updated BEFORE UPDATE ON public.board_configs FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

CREATE TABLE public.board_posts (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    title text DEFAULT ''::text NOT NULL,
    caption text DEFAULT ''::text NOT NULL,
    image_url text NOT NULL,
    display_order integer DEFAULT 0 NOT NULL,
    likes_count integer DEFAULT 0 NOT NULL,
    comments_count integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT board_posts_pkey PRIMARY KEY (id)
);
ALTER TABLE public.board_posts ADD CONSTRAINT board_posts_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX board_posts_pkey ON public.board_posts USING btree (id);
CREATE INDEX idx_board_posts_created_at ON public.board_posts USING btree (created_at);
CREATE INDEX idx_board_posts_order ON public.board_posts USING btree (user_id, display_order);
CREATE INDEX idx_board_posts_user ON public.board_posts USING btree (user_id, created_at DESC);
CREATE INDEX idx_board_posts_user_id ON public.board_posts USING btree (user_id);
CREATE TRIGGER trg_board_posts_updated BEFORE UPDATE ON public.board_posts FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

CREATE TABLE public.board_profiles (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    profile_name text DEFAULT 'User'::text NOT NULL,
    user_year integer DEFAULT EXTRACT(year FROM now()) NOT NULL,
    progress_tracker integer DEFAULT 0 NOT NULL,
    achievement_badge text DEFAULT 'none'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT board_profiles_achievement_badge_check CHECK ((achievement_badge = ANY (ARRAY['runner'::text, 'challenger'::text, 'discipliner'::text, 'legend'::text, 'none'::text]))),
    CONSTRAINT board_profiles_progress_tracker_check CHECK (((progress_tracker >= 0) AND (progress_tracker <= 100))),
    CONSTRAINT board_profiles_pkey PRIMARY KEY (id),
    CONSTRAINT board_profiles_user_id_key UNIQUE (user_id)
);
ALTER TABLE public.board_profiles ADD CONSTRAINT board_profiles_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX board_profiles_pkey ON public.board_profiles USING btree (id);
CREATE UNIQUE INDEX board_profiles_user_id_key ON public.board_profiles USING btree (user_id);
CREATE INDEX idx_board_profiles_created_at ON public.board_profiles USING btree (created_at);
CREATE INDEX idx_board_profiles_user ON public.board_profiles USING btree (user_id);
CREATE INDEX idx_board_profiles_user_id ON public.board_profiles USING btree (user_id);
CREATE TRIGGER trg_board_profiles_updated BEFORE UPDATE ON public.board_profiles FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

CREATE TABLE public.buddies (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    buddy_id uuid NOT NULL,
    status text DEFAULT 'PENDING'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT buddies_status_check CHECK ((status = ANY (ARRAY['PENDING'::text, 'ACCEPTED'::text, 'DECLINED'::text, 'REMOVED'::text]))),
    CONSTRAINT buddies_pkey PRIMARY KEY (id),
    CONSTRAINT buddies_user_id_buddy_id_key UNIQUE (user_id, buddy_id)
);
CREATE UNIQUE INDEX buddies_pkey ON public.buddies USING btree (id);
CREATE UNIQUE INDEX buddies_user_id_buddy_id_key ON public.buddies USING btree (user_id, buddy_id);
CREATE INDEX idx_buddies_buddy ON public.buddies USING btree (buddy_id);
CREATE INDEX idx_buddies_created_at ON public.buddies USING btree (created_at);
CREATE INDEX idx_buddies_status ON public.buddies USING btree (status);
CREATE INDEX idx_buddies_user ON public.buddies USING btree (user_id);
CREATE INDEX idx_buddies_user_id ON public.buddies USING btree (user_id);

CREATE TABLE public.bug_reports (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    title varchar(255) NOT NULL,
    description text NOT NULL,
    category issue_category_type DEFAULT 'BUG'::issue_category_type,
    priority issue_priority_type DEFAULT 'MEDIUM'::issue_priority_type,
    status issue_status_type DEFAULT 'OPEN'::issue_status_type,
    screenshots jsonb DEFAULT '[]'::jsonb,
    device_info jsonb DEFAULT '{}'::jsonb,
    admin_notes text,
    resolved_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    api_endpoint text,
    error_message text,
    error_status_code integer,
    CONSTRAINT bug_reports_pkey PRIMARY KEY (id)
);
CREATE UNIQUE INDEX bug_reports_pkey ON public.bug_reports USING btree (id);
CREATE INDEX idx_bug_reports_created ON public.bug_reports USING btree (created_at DESC);
CREATE INDEX idx_bug_reports_created_at ON public.bug_reports USING btree (created_at);
CREATE INDEX idx_bug_reports_priority ON public.bug_reports USING btree (priority);
CREATE INDEX idx_bug_reports_status ON public.bug_reports USING btree (status);
CREATE INDEX idx_bug_reports_user ON public.bug_reports USING btree (user_id);
CREATE INDEX idx_bug_reports_user_id ON public.bug_reports USING btree (user_id);

CREATE TABLE public.certificates (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    masterclass_id uuid NOT NULL,
    certificate_number text DEFAULT ('CERT-'::text || substr((gen_random_uuid())::text, 1, 8)) NOT NULL,
    issued_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT certificates_pkey PRIMARY KEY (id),
    CONSTRAINT certificates_certificate_number_key UNIQUE (certificate_number),
    CONSTRAINT certificates_user_id_masterclass_id_key UNIQUE (user_id, masterclass_id)
);
ALTER TABLE public.certificates ADD CONSTRAINT certificates_masterclass_id_fkey FOREIGN KEY (masterclass_id) REFERENCES masterclasses(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX certificates_certificate_number_key ON public.certificates USING btree (certificate_number);
CREATE UNIQUE INDEX certificates_pkey ON public.certificates USING btree (id);
CREATE UNIQUE INDEX certificates_user_id_masterclass_id_key ON public.certificates USING btree (user_id, masterclass_id);
CREATE INDEX idx_certificates_user_id ON public.certificates USING btree (user_id);

CREATE TABLE public.challenge_activities (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    config_version_id uuid NOT NULL,
    challenge_id uuid NOT NULL,
    activity_code text NOT NULL,
    activity_name text NOT NULL,
    description text,
    source_type text NOT NULL,
    source_filter jsonb DEFAULT '{}'::jsonb NOT NULL,
    target_value numeric(14,2) DEFAULT 1 NOT NULL,
    target_unit text DEFAULT 'count'::text NOT NULL,
    aggregation text DEFAULT 'COUNT'::text NOT NULL,
    is_required boolean DEFAULT true NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT challenge_activities_aggregation_check CHECK ((aggregation = ANY (ARRAY['COUNT'::text, 'SUM'::text, 'MAX'::text]))),
    CONSTRAINT challenge_activities_source_filter_check CHECK ((jsonb_typeof(source_filter) = 'object'::text)),
    CONSTRAINT challenge_activities_source_type_check CHECK ((source_type = ANY (ARRAY['WORKOUT_SESSION'::text, 'NUTRITION_DIARY'::text, 'STORY'::text, 'USER_VITAL'::text, 'STEP_COUNT'::text, 'RUNNING_DISTANCE'::text, 'MANUAL'::text, 'EXTERNAL'::text]))),
    CONSTRAINT challenge_activities_target_value_check CHECK ((target_value > (0)::numeric)),
    CONSTRAINT challenge_activities_pkey PRIMARY KEY (id),
    CONSTRAINT uq_activity_version_campaign UNIQUE (id, config_version_id, challenge_id),
    CONSTRAINT uq_activity_version_code UNIQUE (config_version_id, activity_code),
    CONSTRAINT uq_activity_version_source UNIQUE (id, config_version_id, challenge_id, source_type)
);
ALTER TABLE public.challenge_activities ADD CONSTRAINT fk_activity_config_version FOREIGN KEY (config_version_id, challenge_id) REFERENCES challenge_config_versions(id, challenge_id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX challenge_activities_pkey ON public.challenge_activities USING btree (id);
CREATE UNIQUE INDEX uq_activity_version_campaign ON public.challenge_activities USING btree (id, config_version_id, challenge_id);
CREATE UNIQUE INDEX uq_activity_version_code ON public.challenge_activities USING btree (config_version_id, activity_code);
CREATE UNIQUE INDEX uq_activity_version_source ON public.challenge_activities USING btree (id, config_version_id, challenge_id, source_type);

CREATE TABLE public.challenge_activity_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    participant_id uuid NOT NULL,
    challenge_id uuid NOT NULL,
    config_version_id uuid NOT NULL,
    activity_id uuid NOT NULL,
    activity_date date NOT NULL,
    event_at timestamp with time zone NOT NULL,
    source_type text NOT NULL,
    source_reference_id text NOT NULL,
    completed_value numeric(14,2) NOT NULL,
    status text DEFAULT 'COMPLETED'::text NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT challenge_activity_logs_completed_value_check CHECK ((completed_value > (0)::numeric)),
    CONSTRAINT challenge_activity_logs_metadata_check CHECK ((jsonb_typeof(metadata) = 'object'::text)),
    CONSTRAINT challenge_activity_logs_status_check CHECK ((status = ANY (ARRAY['COMPLETED'::text, 'REVOKED'::text]))),
    CONSTRAINT challenge_activity_logs_pkey PRIMARY KEY (id),
    CONSTRAINT uq_activity_source_event UNIQUE (participant_id, activity_id, source_type, source_reference_id)
);
ALTER TABLE public.challenge_activity_logs ADD CONSTRAINT fk_log_activity_version FOREIGN KEY (activity_id, config_version_id, challenge_id, source_type) REFERENCES challenge_activities(id, config_version_id, challenge_id, source_type) ON DELETE RESTRICT;
ALTER TABLE public.challenge_activity_logs ADD CONSTRAINT fk_log_participant_version FOREIGN KEY (participant_id, config_version_id, challenge_id) REFERENCES challenge_participants(id, config_version_id, challenge_id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX challenge_activity_logs_pkey ON public.challenge_activity_logs USING btree (id);
CREATE INDEX idx_challenge_logs_activity ON public.challenge_activity_logs USING btree (activity_id, event_at DESC);
CREATE INDEX idx_challenge_logs_daily ON public.challenge_activity_logs USING btree (participant_id, activity_date, status);
CREATE UNIQUE INDEX uq_activity_source_event ON public.challenge_activity_logs USING btree (participant_id, activity_id, source_type, source_reference_id);

CREATE TABLE public.challenge_categories (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    code text NOT NULL,
    name text NOT NULL,
    description text,
    icon_url text,
    is_active boolean DEFAULT true NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_challenge_category_code CHECK ((code ~ '^[A-Z][A-Z0-9_]*$'::text)),
    CONSTRAINT challenge_categories_pkey PRIMARY KEY (id),
    CONSTRAINT challenge_categories_code_key UNIQUE (code),
    CONSTRAINT challenge_categories_name_key UNIQUE (name)
);
CREATE UNIQUE INDEX challenge_categories_code_key ON public.challenge_categories USING btree (code);
CREATE UNIQUE INDEX challenge_categories_name_key ON public.challenge_categories USING btree (name);
CREATE UNIQUE INDEX challenge_categories_pkey ON public.challenge_categories USING btree (id);

CREATE TABLE public.challenge_config_versions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    challenge_id uuid NOT NULL,
    version_number integer NOT NULL,
    status text DEFAULT 'DRAFT'::text NOT NULL,
    duration_days integer NOT NULL,
    completion_mode text DEFAULT 'STREAK'::text NOT NULL,
    rules jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    published_at timestamp with time zone,
    activity_reversal_policy text DEFAULT 'RETAIN'::text NOT NULL,
    reward_budget_silver integer,
    reward_budget_xp integer,
    enforce_reward_budget boolean DEFAULT false NOT NULL,
    silver_per_gold_snapshot integer,
    presentation jsonb,
    CONSTRAINT chk_activity_reversal_policy CHECK ((activity_reversal_policy = ANY (ARRAY['RETAIN'::text, 'REVERSE'::text]))),
    CONSTRAINT chk_config_completion_mode CHECK ((completion_mode = ANY (ARRAY['STREAK'::text, 'TOTAL_DAYS'::text]))),
    CONSTRAINT chk_config_duration CHECK (((duration_days >= 1) AND (duration_days <= 365))),
    CONSTRAINT chk_config_publication CHECK ((((status = 'DRAFT'::text) AND (published_at IS NULL)) OR ((status = 'PUBLISHED'::text) AND (published_at IS NOT NULL)))),
    CONSTRAINT chk_config_reward_budget_silver CHECK (((reward_budget_silver IS NULL) OR (reward_budget_silver >= 0))),
    CONSTRAINT chk_config_reward_budget_xp CHECK (((reward_budget_xp IS NULL) OR (reward_budget_xp >= 0))),
    CONSTRAINT chk_config_rules CHECK ((jsonb_typeof(rules) = 'object'::text)),
    CONSTRAINT chk_config_status CHECK ((status = ANY (ARRAY['DRAFT'::text, 'PUBLISHED'::text]))),
    CONSTRAINT chk_config_version_number CHECK ((version_number > 0)),
    CONSTRAINT challenge_config_versions_pkey PRIMARY KEY (id),
    CONSTRAINT uq_challenge_version UNIQUE (challenge_id, version_number),
    CONSTRAINT uq_config_version_campaign UNIQUE (id, challenge_id)
);
ALTER TABLE public.challenge_config_versions ADD CONSTRAINT challenge_config_versions_challenge_id_fkey FOREIGN KEY (challenge_id) REFERENCES challenges(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX challenge_config_versions_pkey ON public.challenge_config_versions USING btree (id);
CREATE INDEX idx_config_versions_campaign ON public.challenge_config_versions USING btree (challenge_id);
CREATE INDEX idx_config_versions_challenge_ver_desc ON public.challenge_config_versions USING btree (challenge_id, version_number DESC) INCLUDE (status, published_at, duration_days, completion_mode);
CREATE UNIQUE INDEX uq_challenge_version ON public.challenge_config_versions USING btree (challenge_id, version_number);
CREATE UNIQUE INDEX uq_config_version_campaign ON public.challenge_config_versions USING btree (id, challenge_id);

CREATE TABLE public.challenge_counter (
    challenge_id uuid NOT NULL,
    current_joined_count bigint DEFAULT 0 NOT NULL,
    total_joined_count bigint DEFAULT 0 NOT NULL,
    total_quit_count bigint DEFAULT 0 NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    total_freeze_recoveries bigint DEFAULT 0 NOT NULL,
    total_coin_recoveries bigint DEFAULT 0 NOT NULL,
    total_recovery_coins_spent bigint DEFAULT 0 NOT NULL,
    CONSTRAINT challenge_participation_counters_current_joined_count_check CHECK ((current_joined_count >= 0)),
    CONSTRAINT challenge_participation_counters_total_joined_count_check CHECK ((total_joined_count >= 0)),
    CONSTRAINT challenge_participation_counters_total_quit_count_check CHECK ((total_quit_count >= 0)),
    CONSTRAINT challenge_participation_counters_pkey PRIMARY KEY (challenge_id)
);
ALTER TABLE public.challenge_counter ADD CONSTRAINT challenge_participation_counters_challenge_id_fkey FOREIGN KEY (challenge_id) REFERENCES challenges(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX challenge_participation_counters_pkey ON public.challenge_counter USING btree (challenge_id);

CREATE TABLE public.challenge_daily_progress (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    participant_id uuid NOT NULL,
    challenge_id uuid NOT NULL,
    config_version_id uuid NOT NULL,
    activity_date date NOT NULL,
    completed_activities integer DEFAULT 0 NOT NULL,
    required_activities integer NOT NULL,
    is_completed boolean DEFAULT false NOT NULL,
    current_streak integer DEFAULT 0 NOT NULL,
    longest_streak integer DEFAULT 0 NOT NULL,
    completed_at timestamp with time zone,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT challenge_daily_progress_check CHECK ((longest_streak >= current_streak)),
    CONSTRAINT challenge_daily_progress_completed_activities_check CHECK ((completed_activities >= 0)),
    CONSTRAINT challenge_daily_progress_current_streak_check CHECK ((current_streak >= 0)),
    CONSTRAINT challenge_daily_progress_required_activities_check CHECK ((required_activities > 0)),
    CONSTRAINT chk_daily_progress_completed_at CHECK (((is_completed AND (completed_at IS NOT NULL)) OR ((NOT is_completed) AND (completed_at IS NULL)))),
    CONSTRAINT chk_daily_progress_completion CHECK ((is_completed = (completed_activities >= required_activities))),
    CONSTRAINT challenge_daily_progress_pkey PRIMARY KEY (id),
    CONSTRAINT uq_participant_daily_progress UNIQUE (participant_id, challenge_id, config_version_id, activity_date)
);
ALTER TABLE public.challenge_daily_progress ADD CONSTRAINT fk_progress_participant_version FOREIGN KEY (participant_id, config_version_id, challenge_id) REFERENCES challenge_participants(id, config_version_id, challenge_id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX challenge_daily_progress_pkey ON public.challenge_daily_progress USING btree (id);
CREATE INDEX idx_daily_progress_date ON public.challenge_daily_progress USING btree (activity_date, is_completed);
CREATE UNIQUE INDEX uq_participant_daily_progress ON public.challenge_daily_progress USING btree (participant_id, challenge_id, config_version_id, activity_date);

CREATE TABLE public.challenge_participants (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    challenge_id uuid NOT NULL,
    user_id uuid NOT NULL,
    progress double precision DEFAULT 0,
    steps_logged integer DEFAULT 0,
    status text DEFAULT 'ACTIVE'::text NOT NULL,
    joined_at timestamp with time zone DEFAULT now(),
    config_version_id uuid,
    cycle_started_at timestamp with time zone,
    cycle_ends_at timestamp with time zone,
    timezone text,
    strk_frz_count integer DEFAULT 0 NOT NULL,
    free_frz_count integer DEFAULT 0 NOT NULL,
    granted_freeze_milestones jsonb DEFAULT '[]'::jsonb NOT NULL,
    CONSTRAINT challenge_participants_granted_freeze_milestones_check CHECK ((jsonb_typeof(granted_freeze_milestones) = 'array'::text)),
    CONSTRAINT challenge_participants_progress_check CHECK (((progress >= (0)::double precision) AND (progress <= (1)::double precision))),
    CONSTRAINT challenge_participants_status_check CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'COMPLETED'::text, 'ABORTED'::text, 'FAILED'::text]))),
    CONSTRAINT chk_free_frz_count_nonnegative CHECK ((free_frz_count >= 0)),
    CONSTRAINT chk_participant_cycle CHECK ((((cycle_started_at IS NULL) AND (cycle_ends_at IS NULL)) OR ((cycle_started_at IS NOT NULL) AND (cycle_ends_at IS NOT NULL) AND (cycle_ends_at > cycle_started_at)))),
    CONSTRAINT chk_participant_timezone CHECK (((timezone IS NULL) OR (btrim(timezone) <> ''::text))),
    CONSTRAINT chk_strk_frz_count_nonnegative CHECK ((strk_frz_count >= 0)),
    CONSTRAINT challenge_participants_pkey PRIMARY KEY (id),
    CONSTRAINT challenge_participants_challenge_id_user_id_key UNIQUE (challenge_id, user_id),
    CONSTRAINT uq_participant_challenge_pair UNIQUE (id, challenge_id),
    CONSTRAINT uq_participant_user_version_campaign UNIQUE (id, user_id, config_version_id, challenge_id),
    CONSTRAINT uq_participant_version_campaign UNIQUE (id, config_version_id, challenge_id)
);
ALTER TABLE public.challenge_participants ADD CONSTRAINT challenge_participants_challenge_id_fkey FOREIGN KEY (challenge_id) REFERENCES challenges(id) ON DELETE CASCADE;
ALTER TABLE public.challenge_participants ADD CONSTRAINT fk_challenge_participants_user_profile FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
ALTER TABLE public.challenge_participants ADD CONSTRAINT fk_participant_config_version FOREIGN KEY (config_version_id, challenge_id) REFERENCES challenge_config_versions(id, challenge_id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX challenge_participants_challenge_id_user_id_key ON public.challenge_participants USING btree (challenge_id, user_id);
CREATE UNIQUE INDEX challenge_participants_pkey ON public.challenge_participants USING btree (id);
CREATE INDEX idx_challenge_participants_challenge ON public.challenge_participants USING btree (challenge_id);
CREATE INDEX idx_challenge_participants_status ON public.challenge_participants USING btree (status);
CREATE INDEX idx_challenge_participants_user ON public.challenge_participants USING btree (user_id);
CREATE INDEX idx_challenge_participants_user_id ON public.challenge_participants USING btree (user_id);
CREATE INDEX idx_participant_config_version ON public.challenge_participants USING btree (config_version_id);
CREATE UNIQUE INDEX uq_participant_challenge_pair ON public.challenge_participants USING btree (id, challenge_id);
CREATE UNIQUE INDEX uq_participant_user_version_campaign ON public.challenge_participants USING btree (id, user_id, config_version_id, challenge_id);
CREATE UNIQUE INDEX uq_participant_version_campaign ON public.challenge_participants USING btree (id, config_version_id, challenge_id);
CREATE TRIGGER trg_challenge_participation_counters AFTER INSERT OR DELETE OR UPDATE OF status, challenge_id ON public.challenge_participants FOR EACH ROW EXECUTE FUNCTION sync_challenge_participation_counters();

CREATE TABLE public.challenge_reward_claims (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    participant_id uuid NOT NULL,
    user_id uuid NOT NULL,
    challenge_id uuid NOT NULL,
    config_version_id uuid NOT NULL,
    reward_id uuid NOT NULL,
    claim_key text NOT NULL,
    coins_awarded bigint NOT NULL,
    reversal_status text DEFAULT 'NONE'::text NOT NULL,
    reversed_coins bigint DEFAULT 0 NOT NULL,
    reversal_requested_at timestamp with time zone,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    awarded_at timestamp with time zone DEFAULT now() NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    xp_awarded integer DEFAULT 0 NOT NULL,
    reversed_xp integer DEFAULT 0 NOT NULL,
    coin_transaction_id uuid,
    xp_transaction_id uuid,
    CONSTRAINT challenge_reward_claims_award_positive_check CHECK (((coins_awarded > 0) OR (xp_awarded > 0))),
    CONSTRAINT challenge_reward_claims_coins_awarded_check CHECK ((coins_awarded >= 0)),
    CONSTRAINT challenge_reward_claims_metadata_check CHECK ((jsonb_typeof(metadata) = 'object'::text)),
    CONSTRAINT challenge_reward_claims_reversal_status_check CHECK ((reversal_status = ANY (ARRAY['NONE'::text, 'PENDING'::text, 'PARTIAL'::text, 'COMPLETED'::text]))),
    CONSTRAINT challenge_reward_claims_reversed_coins_check CHECK ((reversed_coins >= 0)),
    CONSTRAINT challenge_reward_claims_reversed_xp_check CHECK ((reversed_xp >= 0)),
    CONSTRAINT challenge_reward_claims_xp_awarded_check CHECK ((xp_awarded >= 0)),
    CONSTRAINT chk_claim_reversal_amount CHECK (((reversed_coins <= coins_awarded) AND (reversed_xp <= xp_awarded))),
    CONSTRAINT challenge_reward_claims_pkey PRIMARY KEY (id),
    CONSTRAINT uq_claim_idempotency UNIQUE (participant_id, reward_id, claim_key),
    CONSTRAINT uq_claim_user_pair UNIQUE (id, user_id)
);
ALTER TABLE public.challenge_reward_claims ADD CONSTRAINT challenge_reward_claims_coin_transaction_id_fkey FOREIGN KEY (coin_transaction_id) REFERENCES coin_transactions(id) ON DELETE RESTRICT;
ALTER TABLE public.challenge_reward_claims ADD CONSTRAINT challenge_reward_claims_xp_transaction_id_fkey FOREIGN KEY (xp_transaction_id) REFERENCES xp_transactions(id) ON DELETE RESTRICT;
ALTER TABLE public.challenge_reward_claims ADD CONSTRAINT fk_claim_participant FOREIGN KEY (participant_id, user_id, config_version_id, challenge_id) REFERENCES challenge_participants(id, user_id, config_version_id, challenge_id) ON DELETE RESTRICT;
ALTER TABLE public.challenge_reward_claims ADD CONSTRAINT fk_claim_reward FOREIGN KEY (reward_id, config_version_id, challenge_id) REFERENCES challenge_rewards(id, config_version_id, challenge_id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX challenge_reward_claims_pkey ON public.challenge_reward_claims USING btree (id);
CREATE INDEX idx_reward_claim_pending_reversal ON public.challenge_reward_claims USING btree (user_id, awarded_at) WHERE (reversal_status = ANY (ARRAY['PENDING'::text, 'PARTIAL'::text]));
CREATE INDEX idx_reward_claim_user ON public.challenge_reward_claims USING btree (user_id, awarded_at DESC);
CREATE UNIQUE INDEX uq_claim_idempotency ON public.challenge_reward_claims USING btree (participant_id, reward_id, claim_key);
CREATE UNIQUE INDEX uq_claim_user_pair ON public.challenge_reward_claims USING btree (id, user_id);

CREATE TABLE public.challenge_rewards (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    config_version_id uuid NOT NULL,
    challenge_id uuid NOT NULL,
    activity_id uuid,
    reward_code text NOT NULL,
    reward_name text NOT NULL,
    trigger_type text NOT NULL,
    trigger_value integer DEFAULT 0 NOT NULL,
    coins bigint NOT NULL,
    max_claims_per_day integer,
    max_claims_per_cycle integer,
    conditions jsonb DEFAULT '{}'::jsonb NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    xp_amount integer DEFAULT 0 NOT NULL,
    reward_rule jsonb,
    evaluation_period text DEFAULT 'CHALLENGE'::text NOT NULL,
    frequency text DEFAULT 'ONCE_PER_CYCLE'::text NOT NULL,
    stacking_mode text DEFAULT 'STACKABLE'::text NOT NULL,
    reward_group text,
    tier_order integer DEFAULT 0 NOT NULL,
    reversal_policy text,
    description text,
    CONSTRAINT challenge_rewards_coins_xp_check CHECK (((coins >= 0) AND ((coins > 0) OR (xp_amount > 0)))),
    CONSTRAINT challenge_rewards_conditions_check CHECK ((jsonb_typeof(conditions) = 'object'::text)),
    CONSTRAINT challenge_rewards_evaluation_period_check CHECK ((evaluation_period = ANY (ARRAY['EVENT'::text, 'DAY'::text, 'WEEK'::text, 'CHALLENGE'::text]))),
    CONSTRAINT challenge_rewards_frequency_check CHECK ((frequency = ANY (ARRAY['ONCE_PER_CYCLE'::text, 'PER_EVENT'::text, 'DAILY'::text, 'WEEKLY'::text, 'MILESTONE'::text]))),
    CONSTRAINT challenge_rewards_max_claims_per_cycle_check CHECK (((max_claims_per_cycle IS NULL) OR (max_claims_per_cycle > 0))),
    CONSTRAINT challenge_rewards_max_claims_per_day_check CHECK (((max_claims_per_day IS NULL) OR (max_claims_per_day > 0))),
    CONSTRAINT challenge_rewards_reversal_policy_check CHECK (((reversal_policy IS NULL) OR (reversal_policy = ANY (ARRAY['RETAIN'::text, 'REVERSE'::text])))),
    CONSTRAINT challenge_rewards_stacking_mode_check CHECK ((stacking_mode = ANY (ARRAY['STACKABLE'::text, 'HIGHEST_ONLY'::text]))),
    CONSTRAINT challenge_rewards_trigger_type_check CHECK ((trigger_type = ANY (ARRAY['JOIN'::text, 'DAILY_COMPLETION'::text, 'WEEKLY_COMPLETION'::text, 'CONSECUTIVE_DAYS'::text, 'TOTAL_COMPLETED_DAYS'::text, 'ACTIVITY_COMPLETION'::text, 'PARTIAL_ACTIVITY'::text, 'CUMULATIVE_TARGET'::text, 'CHALLENGE_COMPLETION'::text, 'CUSTOM_RULE'::text]))),
    CONSTRAINT challenge_rewards_trigger_value_check CHECK ((trigger_value >= 0)),
    CONSTRAINT challenge_rewards_xp_amount_check CHECK ((xp_amount >= 0)),
    CONSTRAINT chk_reward_activity_required CHECK (((trigger_type <> 'ACTIVITY_COMPLETION'::text) OR (activity_id IS NOT NULL))),
    CONSTRAINT challenge_rewards_pkey PRIMARY KEY (id),
    CONSTRAINT uq_reward_version_campaign UNIQUE (id, config_version_id, challenge_id),
    CONSTRAINT uq_reward_version_code UNIQUE (config_version_id, reward_code)
);
ALTER TABLE public.challenge_rewards ADD CONSTRAINT fk_reward_activity FOREIGN KEY (activity_id, config_version_id, challenge_id) REFERENCES challenge_activities(id, config_version_id, challenge_id) ON DELETE RESTRICT;
ALTER TABLE public.challenge_rewards ADD CONSTRAINT fk_reward_config_version FOREIGN KEY (config_version_id, challenge_id) REFERENCES challenge_config_versions(id, challenge_id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX challenge_rewards_pkey ON public.challenge_rewards USING btree (id);
CREATE UNIQUE INDEX uq_reward_version_campaign ON public.challenge_rewards USING btree (id, config_version_id, challenge_id);
CREATE UNIQUE INDEX uq_reward_version_code ON public.challenge_rewards USING btree (config_version_id, reward_code);

CREATE TABLE public.challenge_streak_recoveries (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    participant_id uuid NOT NULL,
    challenge_id uuid NOT NULL,
    period text NOT NULL,
    missed_period_start date NOT NULL,
    recovery_method text NOT NULL,
    coins_spent bigint DEFAULT 0 NOT NULL,
    coin_transaction_id uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    status text DEFAULT 'APPLIED'::text NOT NULL,
    action_type text DEFAULT 'REPAIR'::text NOT NULL,
    source_mode text DEFAULT 'MANUAL'::text NOT NULL,
    refund_transaction_id uuid,
    refunded_at timestamp with time zone,
    CONSTRAINT challenge_streak_recoveries_action_type_check CHECK ((action_type = ANY (ARRAY['FREEZE'::text, 'REPAIR'::text]))),
    CONSTRAINT challenge_streak_recoveries_coins_spent_check CHECK ((coins_spent >= 0)),
    CONSTRAINT challenge_streak_recoveries_period_check CHECK ((period = ANY (ARRAY['DAY'::text, 'WEEK'::text]))),
    CONSTRAINT challenge_streak_recoveries_recovery_method_check CHECK ((recovery_method = ANY (ARRAY['FREEZE'::text, 'COINS'::text]))),
    CONSTRAINT challenge_streak_recoveries_source_mode_check CHECK ((source_mode = ANY (ARRAY['MANUAL'::text, 'AUTO'::text]))),
    CONSTRAINT challenge_streak_recoveries_status_check CHECK ((status = ANY (ARRAY['APPLIED'::text, 'REFUNDED'::text]))),
    CONSTRAINT chk_recovery_payment CHECK ((((recovery_method = 'FREEZE'::text) AND (coins_spent = 0) AND (coin_transaction_id IS NULL)) OR ((recovery_method = 'COINS'::text) AND (((coins_spent = 0) AND (coin_transaction_id IS NULL)) OR ((coins_spent > 0) AND (coin_transaction_id IS NOT NULL)))))),
    CONSTRAINT challenge_streak_recoveries_pkey PRIMARY KEY (id),
    CONSTRAINT challenge_streak_recoveries_coin_transaction_id_key UNIQUE (coin_transaction_id),
    CONSTRAINT uq_participant_period_recovery UNIQUE (participant_id, period, missed_period_start)
);
ALTER TABLE public.challenge_streak_recoveries ADD CONSTRAINT challenge_streak_recoveries_coin_transaction_id_fkey FOREIGN KEY (coin_transaction_id) REFERENCES coin_transactions(id) ON DELETE RESTRICT;
ALTER TABLE public.challenge_streak_recoveries ADD CONSTRAINT challenge_streak_recoveries_refund_transaction_id_fkey FOREIGN KEY (refund_transaction_id) REFERENCES coin_transactions(id) ON DELETE RESTRICT;
ALTER TABLE public.challenge_streak_recoveries ADD CONSTRAINT fk_recovery_participant FOREIGN KEY (participant_id, challenge_id) REFERENCES challenge_participants(id, challenge_id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX challenge_streak_recoveries_coin_transaction_id_key ON public.challenge_streak_recoveries USING btree (coin_transaction_id);
CREATE UNIQUE INDEX challenge_streak_recoveries_pkey ON public.challenge_streak_recoveries USING btree (id);
CREATE INDEX idx_streak_recoveries_challenge ON public.challenge_streak_recoveries USING btree (challenge_id);
CREATE UNIQUE INDEX uq_participant_period_recovery ON public.challenge_streak_recoveries USING btree (participant_id, period, missed_period_start);
CREATE TRIGGER trg_challenge_streak_recovery_counters AFTER INSERT ON public.challenge_streak_recoveries FOR EACH ROW EXECUTE FUNCTION sync_challenge_streak_recovery_counters();

CREATE TABLE public.challenge_templates (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title text NOT NULL,
    description text DEFAULT ''::text,
    duration text DEFAULT '7d'::text,
    time_estimate text DEFAULT '30 min'::text,
    intensity text DEFAULT 'MEDIUM'::text,
    icon_url text,
    is_active boolean DEFAULT true,
    sort_order integer DEFAULT 0,
    created_at timestamp with time zone DEFAULT now(),
    category_id uuid,
    challenge_code text,
    duration_days integer,
    completion_mode text DEFAULT 'STREAK'::text NOT NULL,
    rules jsonb DEFAULT '{}'::jsonb NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT challenge_templates_intensity_check CHECK ((intensity = ANY (ARRAY['LOW'::text, 'MEDIUM'::text, 'HIGH'::text]))),
    CONSTRAINT chk_template_completion_mode CHECK ((completion_mode = ANY (ARRAY['STREAK'::text, 'TOTAL_DAYS'::text]))),
    CONSTRAINT chk_template_duration CHECK (((duration_days IS NULL) OR ((duration_days >= 1) AND (duration_days <= 365)))),
    CONSTRAINT chk_template_rules CHECK ((jsonb_typeof(rules) = 'object'::text)),
    CONSTRAINT challenge_templates_pkey PRIMARY KEY (id),
    CONSTRAINT challenge_templates_challenge_code_key UNIQUE (challenge_code)
);
ALTER TABLE public.challenge_templates ADD CONSTRAINT fk_template_category FOREIGN KEY (category_id) REFERENCES challenge_categories(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX challenge_templates_challenge_code_key ON public.challenge_templates USING btree (challenge_code);
CREATE UNIQUE INDEX challenge_templates_pkey ON public.challenge_templates USING btree (id);
CREATE INDEX idx_challenge_templates_created_at ON public.challenge_templates USING btree (created_at);

CREATE TABLE public.challenges (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    template_id uuid,
    title text NOT NULL,
    status text DEFAULT 'ONGOING'::text NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    finished_at timestamp with time zone,
    challenge_kind text DEFAULT 'SOCIAL'::text NOT NULL,
    enrollment_start_at timestamp with time zone,
    enrollment_end_at timestamp with time zone,
    start_at timestamp with time zone,
    end_at timestamp with time zone,
    published_at timestamp with time zone,
    timezone text DEFAULT 'Asia/Kolkata'::text NOT NULL,
    is_reward_enabled boolean DEFAULT false NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    withdrawn_at timestamp with time zone,
    withdrawn_by uuid,
    description text,
    card_image_key text,
    progress_prompt_text text,
    instructions text,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    max_participants integer,
    archived_at timestamp with time zone,
    archived_by uuid,
    version_lock integer DEFAULT 1 NOT NULL,
    CONSTRAINT challenges_status_check CHECK ((status = ANY (ARRAY['ONGOING'::text, 'FINISHED'::text, 'ABORTED'::text]))),
    CONSTRAINT chk_challenge_kind CHECK ((challenge_kind = ANY (ARRAY['SOCIAL'::text, 'OFFICIAL'::text]))),
    CONSTRAINT chk_challenge_timezone CHECK ((btrim(timezone) <> ''::text)),
    CONSTRAINT chk_challenge_windows CHECK ((((start_at IS NULL) OR (end_at IS NULL) OR (start_at < end_at)) AND ((enrollment_start_at IS NULL) OR (enrollment_end_at IS NULL) OR (enrollment_start_at < enrollment_end_at)) AND ((enrollment_end_at IS NULL) OR (end_at IS NULL) OR (enrollment_end_at <= end_at)))),
    CONSTRAINT chk_challenges_max_participants CHECK (((max_participants IS NULL) OR (max_participants > 0))),
    CONSTRAINT challenges_pkey PRIMARY KEY (id)
);
ALTER TABLE public.challenges ADD CONSTRAINT challenges_template_id_fkey FOREIGN KEY (template_id) REFERENCES challenge_templates(id);
CREATE UNIQUE INDEX challenges_pkey ON public.challenges USING btree (id);
CREATE INDEX idx_challenges_created_at ON public.challenges USING btree (created_at);
CREATE INDEX idx_challenges_created_by ON public.challenges USING btree (created_by);
CREATE INDEX idx_challenges_official_discoverable ON public.challenges USING btree (published_at DESC, id DESC) WHERE ((challenge_kind = 'OFFICIAL'::text) AND (status = 'ONGOING'::text) AND (published_at IS NOT NULL) AND (withdrawn_at IS NULL));
CREATE INDEX idx_challenges_status ON public.challenges USING btree (status);

CREATE TABLE public.chat_history (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    messages jsonb DEFAULT '[]'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chat_history_pkey PRIMARY KEY (id)
);
CREATE UNIQUE INDEX chat_history_pkey ON public.chat_history USING btree (id);
CREATE INDEX idx_chat_history_created_at ON public.chat_history USING btree (created_at);
CREATE INDEX idx_chat_history_user_id ON public.chat_history USING btree (user_id);

CREATE TABLE public.chia_manual_identity_usernames (
    canonical_user_id uuid NOT NULL,
    cognito_sub text NOT NULL,
    cognito_username text NOT NULL,
    previous_cognito_sub text,
    activated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT chia_manual_identity_usernames_check CHECK ((cognito_sub <> previous_cognito_sub)),
    CONSTRAINT chia_manual_identity_usernames_pkey PRIMARY KEY (canonical_user_id),
    CONSTRAINT chia_manual_identity_usernames_cognito_sub_key UNIQUE (cognito_sub),
    CONSTRAINT chia_manual_identity_usernames_cognito_username_key UNIQUE (cognito_username)
);
ALTER TABLE public.chia_manual_identity_usernames ADD CONSTRAINT chia_manual_identity_usernames_canonical_user_id_fkey FOREIGN KEY (canonical_user_id) REFERENCES profiles(id);
CREATE UNIQUE INDEX chia_manual_identity_usernames_cognito_sub_key ON public.chia_manual_identity_usernames USING btree (cognito_sub);
CREATE UNIQUE INDEX chia_manual_identity_usernames_cognito_username_key ON public.chia_manual_identity_usernames USING btree (cognito_username);
CREATE UNIQUE INDEX chia_manual_identity_usernames_pkey ON public.chia_manual_identity_usernames USING btree (canonical_user_id);

CREATE TABLE public.chia_pending_challenge_grants (
    challenge_id uuid NOT NULL,
    rotation_id uuid NOT NULL,
    verified_attempt_id uuid NOT NULL,
    answer_digest character NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    consumed_at timestamp with time zone,
    attested_at timestamp with time zone,
    CONSTRAINT chia_pending_challenge_grants_expires_at_check CHECK ((expires_at > '-infinity'::timestamp with time zone)),
    CONSTRAINT chia_pending_challenge_grants_pkey PRIMARY KEY (challenge_id),
    CONSTRAINT chia_pending_challenge_grants_verified_attempt_id_key UNIQUE (verified_attempt_id)
);
ALTER TABLE public.chia_pending_challenge_grants ADD CONSTRAINT chia_pending_challenge_grants_challenge_id_fkey FOREIGN KEY (challenge_id) REFERENCES otp_auth_challenges(id);
ALTER TABLE public.chia_pending_challenge_grants ADD CONSTRAINT chia_pending_challenge_grants_rotation_id_fkey FOREIGN KEY (rotation_id) REFERENCES cognito_identity_rotations(id);
ALTER TABLE public.chia_pending_challenge_grants ADD CONSTRAINT chia_pending_challenge_grants_verified_attempt_id_fkey FOREIGN KEY (verified_attempt_id) REFERENCES otp_auth_verified_attempts(id);
CREATE UNIQUE INDEX chia_pending_challenge_grants_pkey ON public.chia_pending_challenge_grants USING btree (challenge_id);
CREATE UNIQUE INDEX chia_pending_challenge_grants_verified_attempt_id_key ON public.chia_pending_challenge_grants USING btree (verified_attempt_id);

CREATE TABLE public.chia_replacement_login_attestations (
    rotation_id uuid NOT NULL,
    canonical_user_id uuid NOT NULL,
    old_cognito_sub text NOT NULL,
    new_cognito_sub text NOT NULL,
    cognito_pool_id text NOT NULL,
    cognito_client_id text NOT NULL,
    verified_at timestamp with time zone NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    consumed_at timestamp with time zone,
    CONSTRAINT chia_replacement_login_attestations_check CHECK ((new_cognito_sub <> old_cognito_sub)),
    CONSTRAINT chia_replacement_login_attestations_check1 CHECK ((expires_at > verified_at)),
    CONSTRAINT chia_replacement_login_attestations_check2 CHECK ((expires_at <= (verified_at + '00:02:00'::interval))),
    CONSTRAINT chia_replacement_login_attestations_new_cognito_sub_check CHECK ((length(new_cognito_sub) > 0)),
    CONSTRAINT chia_replacement_login_attestations_old_cognito_sub_check CHECK ((length(old_cognito_sub) > 0)),
    CONSTRAINT chia_replacement_login_attestations_pkey PRIMARY KEY (rotation_id)
);
ALTER TABLE public.chia_replacement_login_attestations ADD CONSTRAINT chia_replacement_login_attestations_rotation_id_fkey FOREIGN KEY (rotation_id) REFERENCES cognito_identity_rotations(id);
CREATE UNIQUE INDEX chia_replacement_login_attestations_pkey ON public.chia_replacement_login_attestations USING btree (rotation_id);

CREATE TABLE public.cognito_identity_rotations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    canonical_user_id uuid NOT NULL,
    mobile_digest character NOT NULL,
    old_cognito_sub text NOT NULL,
    old_cognito_username text NOT NULL,
    new_cognito_sub text,
    new_cognito_username text NOT NULL,
    verified_send_id uuid NOT NULL,
    verified_attempt_id uuid NOT NULL,
    state text DEFAULT 'reserved'::text NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    activated_at timestamp with time zone,
    last_error_code text,
    CONSTRAINT cognito_identity_rotations_check CHECK (((state <> 'active'::text) OR ((new_cognito_sub IS NOT NULL) AND (verified_send_id IS NOT NULL) AND (activated_at IS NOT NULL)))),
    CONSTRAINT cognito_identity_rotations_state_check CHECK ((state = ANY (ARRAY['reserved'::text, 'creating'::text, 'created'::text, 'activating'::text, 'active'::text, 'uncertain'::text, 'failed'::text]))),
    CONSTRAINT cognito_identity_rotations_pkey PRIMARY KEY (id),
    CONSTRAINT cognito_identity_rotations_verified_attempt_id_key UNIQUE (verified_attempt_id)
);
ALTER TABLE public.cognito_identity_rotations ADD CONSTRAINT cognito_identity_rotations_canonical_user_id_fkey FOREIGN KEY (canonical_user_id) REFERENCES profiles(id);
ALTER TABLE public.cognito_identity_rotations ADD CONSTRAINT cognito_identity_rotations_verified_attempt_id_fkey FOREIGN KEY (verified_attempt_id) REFERENCES otp_auth_verified_attempts(id);
ALTER TABLE public.cognito_identity_rotations ADD CONSTRAINT cognito_identity_rotations_verified_send_id_fkey FOREIGN KEY (verified_send_id) REFERENCES otp_auth_login_sends(id);
CREATE UNIQUE INDEX cognito_identity_rotations_pkey ON public.cognito_identity_rotations USING btree (id);
CREATE UNIQUE INDEX cognito_identity_rotations_verified_attempt_id_key ON public.cognito_identity_rotations USING btree (verified_attempt_id);
CREATE UNIQUE INDEX cognito_rotation_one_pending_mobile ON public.cognito_identity_rotations USING btree (mobile_digest) WHERE (state = ANY (ARRAY['reserved'::text, 'creating'::text, 'created'::text, 'activating'::text, 'uncertain'::text]));
CREATE UNIQUE INDEX cognito_rotation_one_pending_owner ON public.cognito_identity_rotations USING btree (canonical_user_id) WHERE (state = ANY (ARRAY['reserved'::text, 'creating'::text, 'created'::text, 'activating'::text, 'uncertain'::text]));
CREATE UNIQUE INDEX cognito_rotation_unique_new_sub ON public.cognito_identity_rotations USING btree (new_cognito_sub) WHERE (new_cognito_sub IS NOT NULL);
CREATE UNIQUE INDEX cognito_rotation_unique_new_username ON public.cognito_identity_rotations USING btree (new_cognito_username);
CREATE UNIQUE INDEX cognito_rotation_unique_verified_send ON public.cognito_identity_rotations USING btree (verified_send_id) WHERE (verified_send_id IS NOT NULL);
CREATE TRIGGER chia_rotation_binding_guard_trigger BEFORE UPDATE ON public.cognito_identity_rotations FOR EACH ROW EXECUTE FUNCTION chia_rotation_binding_guard();
CREATE TRIGGER chia_rotation_insert_guard_trigger BEFORE INSERT ON public.cognito_identity_rotations FOR EACH ROW EXECUTE FUNCTION chia_rotation_insert_guard();
CREATE TRIGGER chia_rotation_login_attestation_guard BEFORE UPDATE OF state ON public.cognito_identity_rotations FOR EACH ROW WHEN (((old.state = 'created'::text) AND (new.state = 'activating'::text))) EXECUTE FUNCTION chia_require_login_attestation_on_activation();

CREATE TABLE public.coin_conversion_policies (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    version_number integer NOT NULL,
    is_conversion_enabled boolean DEFAULT false NOT NULL,
    is_user_initiated_enabled boolean DEFAULT false NOT NULL,
    allow_silver_to_gold boolean DEFAULT false NOT NULL,
    min_source_silver_amount bigint DEFAULT 100 NOT NULL,
    max_daily_silver_amount bigint,
    effective_from timestamp with time zone DEFAULT now() NOT NULL,
    effective_until timestamp with time zone,
    is_active boolean DEFAULT false NOT NULL,
    reason text NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_coin_conversion_policies_daily_limit CHECK (((max_daily_silver_amount IS NULL) OR (max_daily_silver_amount >= min_source_silver_amount))),
    CONSTRAINT chk_coin_conversion_policies_reason_nonempty CHECK ((length(TRIM(BOTH FROM reason)) > 0)),
    CONSTRAINT coin_conversion_policies_min_source_silver_amount_check CHECK ((min_source_silver_amount >= 1)),
    CONSTRAINT coin_conversion_policies_version_number_check CHECK ((version_number >= 1)),
    CONSTRAINT coin_conversion_policies_pkey PRIMARY KEY (id),
    CONSTRAINT coin_conversion_policies_version_number_key UNIQUE (version_number)
);
CREATE UNIQUE INDEX coin_conversion_policies_pkey ON public.coin_conversion_policies USING btree (id);
CREATE UNIQUE INDEX coin_conversion_policies_version_number_key ON public.coin_conversion_policies USING btree (version_number);
CREATE UNIQUE INDEX idx_coin_conversion_policies_single_active ON public.coin_conversion_policies USING btree (is_active) WHERE (is_active = true);
CREATE TRIGGER trg_coin_conversion_policies_immutable BEFORE UPDATE ON public.coin_conversion_policies FOR EACH ROW EXECUTE FUNCTION fn_enforce_conversion_policy_immutability();

CREATE TABLE public.coin_conversions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    source_denomination text DEFAULT 'SILVER'::text NOT NULL,
    destination_denomination text DEFAULT 'GOLD'::text NOT NULL,
    source_amount bigint NOT NULL,
    destination_amount bigint NOT NULL,
    currency_config_version integer NOT NULL,
    conversion_policy_version integer NOT NULL,
    silver_per_gold_snapshot integer NOT NULL,
    paise_per_gold_snapshot bigint NOT NULL,
    debit_transaction_id uuid,
    credit_transaction_id uuid,
    idempotency_key text NOT NULL,
    status text DEFAULT 'PENDING'::text NOT NULL,
    initiated_by uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    completed_at timestamp with time zone,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    initiation_context text DEFAULT 'USER'::text NOT NULL,
    CONSTRAINT chk_coin_conversions_direction CHECK (((source_denomination = 'SILVER'::text) AND (destination_denomination = 'GOLD'::text))),
    CONSTRAINT chk_coin_conversions_distinct_tx CHECK (((debit_transaction_id IS NULL) OR (credit_transaction_id IS NULL) OR (debit_transaction_id <> credit_transaction_id))),
    CONSTRAINT chk_coin_conversions_exact_ratio CHECK ((source_amount = (destination_amount * silver_per_gold_snapshot))),
    CONSTRAINT chk_coin_conversions_idempotency_nonempty CHECK ((length(TRIM(BOTH FROM idempotency_key)) > 0)),
    CONSTRAINT chk_coin_conversions_initiation_context CHECK ((initiation_context = ANY (ARRAY['USER'::text, 'ADMIN'::text, 'SYSTEM'::text]))),
    CONSTRAINT chk_coin_conversions_status CHECK ((status = ANY (ARRAY['PENDING'::text, 'COMPLETED'::text, 'FAILED'::text]))),
    CONSTRAINT chk_coin_conversions_status_tx_consistency CHECK ((((status = 'COMPLETED'::text) AND (debit_transaction_id IS NOT NULL) AND (credit_transaction_id IS NOT NULL) AND (completed_at IS NOT NULL)) OR ((status = ANY (ARRAY['PENDING'::text, 'FAILED'::text])) AND (debit_transaction_id IS NULL) AND (credit_transaction_id IS NULL) AND (completed_at IS NULL)))),
    CONSTRAINT chk_coin_conversions_user_actor_match CHECK (((initiation_context <> 'USER'::text) OR (initiated_by = user_id))),
    CONSTRAINT coin_conversions_conversion_policy_version_check CHECK ((conversion_policy_version >= 1)),
    CONSTRAINT coin_conversions_currency_config_version_check CHECK ((currency_config_version >= 1)),
    CONSTRAINT coin_conversions_destination_amount_check CHECK ((destination_amount > 0)),
    CONSTRAINT coin_conversions_paise_per_gold_snapshot_check CHECK ((paise_per_gold_snapshot >= 1)),
    CONSTRAINT coin_conversions_silver_per_gold_snapshot_check CHECK ((silver_per_gold_snapshot >= 1)),
    CONSTRAINT coin_conversions_source_amount_check CHECK ((source_amount > 0)),
    CONSTRAINT coin_conversions_pkey PRIMARY KEY (id),
    CONSTRAINT uq_coin_conversions_user_idempotency UNIQUE (user_id, idempotency_key)
);
ALTER TABLE public.coin_conversions ADD CONSTRAINT fk_coin_conversions_credit_tx FOREIGN KEY (credit_transaction_id, user_id) REFERENCES coin_transactions(id, user_id) ON UPDATE RESTRICT ON DELETE RESTRICT;
ALTER TABLE public.coin_conversions ADD CONSTRAINT fk_coin_conversions_currency_snapshot FOREIGN KEY (currency_config_version, silver_per_gold_snapshot, paise_per_gold_snapshot) REFERENCES currency_configurations(version_number, silver_per_gold, paise_per_gold) ON UPDATE RESTRICT ON DELETE RESTRICT;
ALTER TABLE public.coin_conversions ADD CONSTRAINT fk_coin_conversions_debit_tx FOREIGN KEY (debit_transaction_id, user_id) REFERENCES coin_transactions(id, user_id) ON UPDATE RESTRICT ON DELETE RESTRICT;
ALTER TABLE public.coin_conversions ADD CONSTRAINT fk_coin_conversions_policy_version FOREIGN KEY (conversion_policy_version) REFERENCES coin_conversion_policies(version_number) ON UPDATE RESTRICT ON DELETE RESTRICT;
CREATE UNIQUE INDEX coin_conversions_pkey ON public.coin_conversions USING btree (id);
CREATE INDEX idx_coin_conversions_user_created ON public.coin_conversions USING btree (user_id, created_at DESC, id DESC);
CREATE UNIQUE INDEX uq_coin_conversions_credit_tx ON public.coin_conversions USING btree (credit_transaction_id) WHERE (credit_transaction_id IS NOT NULL);
CREATE UNIQUE INDEX uq_coin_conversions_debit_tx ON public.coin_conversions USING btree (debit_transaction_id) WHERE (debit_transaction_id IS NOT NULL);
CREATE UNIQUE INDEX uq_coin_conversions_user_idempotency ON public.coin_conversions USING btree (user_id, idempotency_key);
CREATE TRIGGER trg_coin_conversions_immutable_completed BEFORE DELETE OR UPDATE ON public.coin_conversions FOR EACH ROW EXECUTE FUNCTION fn_enforce_completed_conversion_immutability();
CREATE TRIGGER trg_coin_conversions_validate_linked_tx BEFORE INSERT OR UPDATE ON public.coin_conversions FOR EACH ROW EXECUTE FUNCTION fn_validate_coin_conversion_linked_tx();

CREATE TABLE public.coin_transactions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    transaction_type text NOT NULL,
    amount bigint NOT NULL,
    reward_claim_id uuid,
    related_transaction_id uuid,
    source_type text NOT NULL,
    source_reference text,
    idempotency_key text NOT NULL,
    description text,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    balance_before bigint,
    balance_after bigint,
    silver_per_gold_snapshot integer DEFAULT 100 NOT NULL,
    coin_denomination text,
    denomination_amount bigint,
    denomination_balance_before bigint,
    denomination_balance_after bigint,
    currency_config_version integer,
    paise_per_gold_snapshot bigint,
    CONSTRAINT chk_coin_idempotency_key CHECK ((length(TRIM(BOTH FROM idempotency_key)) > 0)),
    CONSTRAINT chk_coin_tx_conversion_canonical_equiv CHECK (((transaction_type <> ALL (ARRAY['CONVERSION_DEBIT'::text, 'CONVERSION_CREDIT'::text])) OR (((transaction_type = 'CONVERSION_DEBIT'::text) AND (coin_denomination = 'SILVER'::text) AND (denomination_amount < 0) AND (amount = denomination_amount)) OR ((transaction_type = 'CONVERSION_CREDIT'::text) AND (coin_denomination = 'GOLD'::text) AND (denomination_amount > 0) AND (amount = (denomination_amount * silver_per_gold_snapshot)))))),
    CONSTRAINT chk_coin_tx_conversion_requires_denomination CHECK (((transaction_type <> ALL (ARRAY['CONVERSION_DEBIT'::text, 'CONVERSION_CREDIT'::text])) OR (coin_denomination IS NOT NULL))),
    CONSTRAINT chk_coin_tx_currency_version_pos CHECK (((currency_config_version IS NULL) OR (currency_config_version >= 1))),
    CONSTRAINT chk_coin_tx_denomination CHECK (((coin_denomination IS NULL) OR (coin_denomination = ANY (ARRAY['GOLD'::text, 'SILVER'::text])))),
    CONSTRAINT chk_coin_tx_denomination_consistency CHECK ((((coin_denomination IS NULL) AND (denomination_amount IS NULL) AND (denomination_balance_before IS NULL) AND (denomination_balance_after IS NULL)) OR ((coin_denomination IS NOT NULL) AND (denomination_amount IS NOT NULL) AND (denomination_balance_before IS NOT NULL) AND (denomination_balance_after IS NOT NULL) AND (denomination_balance_before >= 0) AND (denomination_balance_after >= 0) AND (denomination_balance_after = (denomination_balance_before + denomination_amount)) AND (((transaction_type = ANY (ARRAY['EARN'::text, 'CONVERSION_CREDIT'::text])) AND (denomination_amount > 0)) OR ((transaction_type = ANY (ARRAY['SPEND'::text, 'REVERSAL'::text, 'REVERSAL_RECOVERY'::text, 'CONVERSION_DEBIT'::text])) AND (denomination_amount < 0)) OR ((transaction_type = 'ADJUSTMENT'::text) AND (denomination_amount <> 0)))))),
    CONSTRAINT chk_coin_tx_denomination_snapshot_required CHECK (((coin_denomination IS NULL) OR ((currency_config_version IS NOT NULL) AND (silver_per_gold_snapshot IS NOT NULL) AND (silver_per_gold_snapshot > 0) AND (paise_per_gold_snapshot IS NOT NULL) AND (paise_per_gold_snapshot > 0)))),
    CONSTRAINT chk_coin_tx_paise_per_gold_pos CHECK (((paise_per_gold_snapshot IS NULL) OR (paise_per_gold_snapshot >= 1))),
    CONSTRAINT coin_transactions_check CHECK ((((transaction_type = ANY (ARRAY['EARN'::text, 'CONVERSION_CREDIT'::text])) AND (amount > 0)) OR ((transaction_type = ANY (ARRAY['SPEND'::text, 'REVERSAL'::text, 'REVERSAL_RECOVERY'::text, 'CONVERSION_DEBIT'::text])) AND (amount < 0)) OR ((transaction_type = 'ADJUSTMENT'::text) AND (amount <> 0)))),
    CONSTRAINT coin_transactions_metadata_check CHECK ((jsonb_typeof(metadata) = 'object'::text)),
    CONSTRAINT coin_transactions_transaction_type_check CHECK ((transaction_type = ANY (ARRAY['EARN'::text, 'SPEND'::text, 'REVERSAL'::text, 'REVERSAL_RECOVERY'::text, 'ADJUSTMENT'::text, 'CONVERSION_DEBIT'::text, 'CONVERSION_CREDIT'::text]))),
    CONSTRAINT coin_transactions_pkey PRIMARY KEY (id),
    CONSTRAINT uq_coin_transaction_idempotency UNIQUE (user_id, idempotency_key),
    CONSTRAINT uq_coin_transaction_user UNIQUE (id, user_id)
);
ALTER TABLE public.coin_transactions ADD CONSTRAINT fk_coin_related_transaction FOREIGN KEY (related_transaction_id, user_id) REFERENCES coin_transactions(id, user_id) ON DELETE RESTRICT;
ALTER TABLE public.coin_transactions ADD CONSTRAINT fk_coin_transaction_claim FOREIGN KEY (reward_claim_id, user_id) REFERENCES challenge_reward_claims(id, user_id) ON DELETE RESTRICT;
ALTER TABLE public.coin_transactions ADD CONSTRAINT fk_coin_tx_currency_snapshot FOREIGN KEY (currency_config_version, silver_per_gold_snapshot, paise_per_gold_snapshot) REFERENCES currency_configurations(version_number, silver_per_gold, paise_per_gold) ON UPDATE RESTRICT ON DELETE RESTRICT;
CREATE UNIQUE INDEX coin_transactions_pkey ON public.coin_transactions USING btree (id);
CREATE INDEX idx_coin_transactions_claim ON public.coin_transactions USING btree (reward_claim_id);
CREATE INDEX idx_coin_transactions_user ON public.coin_transactions USING btree (user_id, created_at DESC);
CREATE INDEX idx_coin_transactions_user_denom ON public.coin_transactions USING btree (user_id, coin_denomination, created_at DESC, id DESC) WHERE (coin_denomination IS NOT NULL);
CREATE UNIQUE INDEX uq_coin_transaction_idempotency ON public.coin_transactions USING btree (user_id, idempotency_key);
CREATE UNIQUE INDEX uq_coin_transaction_user ON public.coin_transactions USING btree (id, user_id);
CREATE TRIGGER trg_coin_tx_conversion_immutable BEFORE DELETE OR UPDATE ON public.coin_transactions FOR EACH ROW EXECUTE FUNCTION fn_enforce_conversion_tx_immutability();
CREATE CONSTRAINT TRIGGER trg_coin_tx_conversion_no_orphan AFTER INSERT ON public.coin_transactions DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION fn_check_conversion_tx_not_orphan();

CREATE TABLE public.commerce_attribute_definitions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    code text NOT NULL,
    label text NOT NULL,
    data_type text NOT NULL,
    unit text,
    options_json jsonb DEFAULT '[]'::jsonb NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    created_by uuid,
    updated_by uuid,
    deleted_by uuid,
    deleted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    validation_rules_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    default_display_section text DEFAULT 'SPECIFICATIONS'::text NOT NULL,
    CONSTRAINT chk_commerce_attr_def_code_format CHECK ((code ~ '^[a-z0-9_]{2,64}$'::text)),
    CONSTRAINT chk_commerce_attr_def_data_type CHECK ((data_type = ANY (ARRAY['TEXT'::text, 'TEXTAREA'::text, 'NUMBER'::text, 'BOOLEAN'::text, 'ENUM'::text, 'MULTI_ENUM'::text, 'DATE'::text, 'LIST'::text]))),
    CONSTRAINT chk_commerce_attr_def_deleted_inactive CHECK (((deleted_at IS NULL) OR (is_active = false))),
    CONSTRAINT chk_commerce_attr_def_label_nonblank CHECK (((char_length(btrim(label)) >= 1) AND (char_length(btrim(label)) <= 120))),
    CONSTRAINT chk_commerce_attr_def_options_array CHECK ((jsonb_typeof(options_json) = 'array'::text)),
    CONSTRAINT chk_commerce_attr_def_options_by_type CHECK ((((data_type = ANY (ARRAY['ENUM'::text, 'MULTI_ENUM'::text])) AND (jsonb_array_length(options_json) >= 1)) OR ((data_type = ANY (ARRAY['TEXT'::text, 'TEXTAREA'::text, 'NUMBER'::text, 'BOOLEAN'::text, 'DATE'::text, 'LIST'::text])) AND (jsonb_array_length(options_json) = 0)))),
    CONSTRAINT chk_commerce_attr_def_section CHECK ((default_display_section = ANY (ARRAY['HIGHLIGHTS'::text, 'SPECIFICATIONS'::text, 'MANUFACTURER_INFO'::text, 'NUTRITION'::text, 'WARRANTY'::text, 'GUARANTEE'::text, 'USAGE_AND_CARE'::text, 'GENERAL'::text]))),
    CONSTRAINT chk_commerce_attr_def_unit_nonblank CHECK (((unit IS NULL) OR ((char_length(btrim(unit)) >= 1) AND (char_length(btrim(unit)) <= 32)))),
    CONSTRAINT chk_commerce_attr_def_validation_object CHECK ((jsonb_typeof(validation_rules_json) = 'object'::text)),
    CONSTRAINT chk_commerce_attr_def_version_pos CHECK ((version >= 1)),
    CONSTRAINT commerce_attribute_definitions_pkey PRIMARY KEY (id)
);
ALTER TABLE public.commerce_attribute_definitions ADD CONSTRAINT commerce_attribute_definitions_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_attribute_definitions ADD CONSTRAINT commerce_attribute_definitions_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_attribute_definitions ADD CONSTRAINT commerce_attribute_definitions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX commerce_attribute_definitions_pkey ON public.commerce_attribute_definitions USING btree (id);
CREATE INDEX idx_commerce_attr_def_active_code ON public.commerce_attribute_definitions USING btree (is_active, code, id) WHERE (deleted_at IS NULL);
CREATE UNIQUE INDEX uq_commerce_attr_def_code_active ON public.commerce_attribute_definitions USING btree (lower(code)) WHERE (deleted_at IS NULL);

CREATE TABLE public.commerce_brands (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    slug text NOT NULL,
    name text NOT NULL,
    description text,
    logo_key text,
    is_active boolean DEFAULT true NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    created_by uuid,
    updated_by uuid,
    deleted_by uuid,
    deleted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_commerce_brands_deleted_inactive CHECK (((deleted_at IS NULL) OR (is_active = false))),
    CONSTRAINT chk_commerce_brands_name_nonblank CHECK (((char_length(btrim(name)) >= 1) AND (char_length(btrim(name)) <= 120))),
    CONSTRAINT chk_commerce_brands_slug_format CHECK (((slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$'::text) AND ((char_length(slug) >= 1) AND (char_length(slug) <= 120)))),
    CONSTRAINT chk_commerce_brands_version_pos CHECK ((version >= 1)),
    CONSTRAINT commerce_brands_pkey PRIMARY KEY (id)
);
ALTER TABLE public.commerce_brands ADD CONSTRAINT commerce_brands_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_brands ADD CONSTRAINT commerce_brands_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_brands ADD CONSTRAINT commerce_brands_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX commerce_brands_pkey ON public.commerce_brands USING btree (id);
CREATE INDEX idx_commerce_brands_active_name ON public.commerce_brands USING btree (is_active, name, id) WHERE (deleted_at IS NULL);
CREATE UNIQUE INDEX uq_commerce_brands_name_active ON public.commerce_brands USING btree (lower(btrim(name))) WHERE (deleted_at IS NULL);
CREATE UNIQUE INDEX uq_commerce_brands_slug_active ON public.commerce_brands USING btree (lower(slug)) WHERE (deleted_at IS NULL);

CREATE TABLE public.commerce_cart_coupons (
    user_id uuid NOT NULL,
    coupon_id text NOT NULL,
    applied_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT commerce_cart_coupons_pkey PRIMARY KEY (user_id)
);
ALTER TABLE public.commerce_cart_coupons ADD CONSTRAINT commerce_cart_coupons_coupon_id_fkey FOREIGN KEY (coupon_id) REFERENCES commerce_coupons(id) ON DELETE CASCADE;
ALTER TABLE public.commerce_cart_coupons ADD CONSTRAINT commerce_cart_coupons_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX commerce_cart_coupons_pkey ON public.commerce_cart_coupons USING btree (user_id);

CREATE TABLE public.commerce_cart_items (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    listing_id uuid NOT NULL,
    sku_id uuid NOT NULL,
    quantity integer NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    use_gold_coins boolean DEFAULT false NOT NULL,
    CONSTRAINT chk_commerce_cart_qty_pos CHECK ((quantity > 0)),
    CONSTRAINT commerce_cart_items_pkey PRIMARY KEY (id),
    CONSTRAINT uq_commerce_cart_user_listing_sku UNIQUE (user_id, listing_id, sku_id)
);
ALTER TABLE public.commerce_cart_items ADD CONSTRAINT commerce_cart_items_listing_id_fkey FOREIGN KEY (listing_id) REFERENCES commerce_seller_listings(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_cart_items ADD CONSTRAINT commerce_cart_items_sku_id_fkey FOREIGN KEY (sku_id) REFERENCES commerce_skus(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_cart_items ADD CONSTRAINT commerce_cart_items_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX commerce_cart_items_pkey ON public.commerce_cart_items USING btree (id);
CREATE INDEX idx_commerce_cart_items_user_created ON public.commerce_cart_items USING btree (user_id, created_at, id);
CREATE UNIQUE INDEX uq_commerce_cart_user_listing_sku ON public.commerce_cart_items USING btree (user_id, listing_id, sku_id);

CREATE TABLE public.commerce_catalog_audit_log (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    entity_type text NOT NULL,
    entity_id uuid NOT NULL,
    actor_user_id uuid,
    action text NOT NULL,
    old_values jsonb,
    new_values jsonb,
    reason text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_commerce_audit_action CHECK ((action = ANY (ARRAY['CREATE'::text, 'UPDATE'::text, 'ACTIVATE'::text, 'DEACTIVATE'::text, 'STATUS_CHANGE'::text, 'SOFT_DELETE'::text, 'MAP_SET'::text, 'MEDIA_ADD'::text, 'MEDIA_REORDER'::text, 'MEDIA_DELETE'::text, 'SUBMIT'::text, 'APPROVE'::text, 'REJECT'::text, 'REQUEST_CHANGES'::text]))),
    CONSTRAINT chk_commerce_audit_entity_type CHECK ((entity_type = ANY (ARRAY['CATEGORY'::text, 'CATEGORY_REQUEST'::text, 'BRAND'::text, 'SELLER_BRAND'::text, 'ATTRIBUTE'::text, 'CATEGORY_ATTRIBUTE'::text, 'PRODUCT'::text, 'SKU'::text, 'PRODUCT_MEDIA'::text, 'SELLER'::text, 'LISTING'::text]))),
    CONSTRAINT chk_commerce_audit_new_no_pii CHECK (((new_values IS NULL) OR (NOT (new_values ?| ARRAY['email'::text, 'mobile_no'::text, 'phone'::text, 'full_name'::text, 'ip_address'::text, 'user_agent'::text])))),
    CONSTRAINT chk_commerce_audit_new_object CHECK (((new_values IS NULL) OR (jsonb_typeof(new_values) = 'object'::text))),
    CONSTRAINT chk_commerce_audit_old_no_pii CHECK (((old_values IS NULL) OR (NOT (old_values ?| ARRAY['email'::text, 'mobile_no'::text, 'phone'::text, 'full_name'::text, 'ip_address'::text, 'user_agent'::text])))),
    CONSTRAINT chk_commerce_audit_old_object CHECK (((old_values IS NULL) OR (jsonb_typeof(old_values) = 'object'::text))),
    CONSTRAINT commerce_catalog_audit_log_pkey PRIMARY KEY (id)
);
ALTER TABLE public.commerce_catalog_audit_log ADD CONSTRAINT commerce_catalog_audit_log_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX commerce_catalog_audit_log_pkey ON public.commerce_catalog_audit_log USING btree (id);
CREATE INDEX idx_commerce_audit_entity_created ON public.commerce_catalog_audit_log USING btree (entity_type, entity_id, created_at DESC);

CREATE TABLE public.commerce_categories (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    parent_id uuid,
    slug text NOT NULL,
    name text NOT NULL,
    description text,
    image_key text,
    display_order integer DEFAULT 0 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    created_by uuid,
    updated_by uuid,
    deleted_by uuid,
    deleted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_commerce_categories_deleted_inactive CHECK (((deleted_at IS NULL) OR (is_active = false))),
    CONSTRAINT chk_commerce_categories_display_order_nonneg CHECK ((display_order >= 0)),
    CONSTRAINT chk_commerce_categories_name_nonblank CHECK (((char_length(btrim(name)) >= 1) AND (char_length(btrim(name)) <= 120))),
    CONSTRAINT chk_commerce_categories_no_self_parent CHECK (((parent_id IS NULL) OR (parent_id <> id))),
    CONSTRAINT chk_commerce_categories_slug_format CHECK (((slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$'::text) AND ((char_length(slug) >= 1) AND (char_length(slug) <= 120)))),
    CONSTRAINT chk_commerce_categories_version_pos CHECK ((version >= 1)),
    CONSTRAINT commerce_categories_pkey PRIMARY KEY (id)
);
ALTER TABLE public.commerce_categories ADD CONSTRAINT commerce_categories_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_categories ADD CONSTRAINT commerce_categories_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_categories ADD CONSTRAINT commerce_categories_parent_id_fkey FOREIGN KEY (parent_id) REFERENCES commerce_categories(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_categories ADD CONSTRAINT commerce_categories_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX commerce_categories_pkey ON public.commerce_categories USING btree (id);
CREATE INDEX idx_commerce_categories_active_order ON public.commerce_categories USING btree (is_active, display_order, id) WHERE (deleted_at IS NULL);
CREATE INDEX idx_commerce_categories_parent_order ON public.commerce_categories USING btree (parent_id, display_order, id) WHERE (deleted_at IS NULL);
CREATE UNIQUE INDEX uq_commerce_categories_sibling_name_active ON public.commerce_categories USING btree (COALESCE(parent_id, '00000000-0000-0000-0000-000000000000'::uuid), lower(btrim(name))) WHERE (deleted_at IS NULL);
CREATE UNIQUE INDEX uq_commerce_categories_slug_active ON public.commerce_categories USING btree (lower(slug)) WHERE (deleted_at IS NULL);

CREATE TABLE public.commerce_category_attributes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    category_id uuid NOT NULL,
    attribute_id uuid NOT NULL,
    is_required boolean DEFAULT false NOT NULL,
    is_filterable boolean DEFAULT false NOT NULL,
    is_variant_axis boolean DEFAULT false NOT NULL,
    display_order integer DEFAULT 0 NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    attribute_scope text DEFAULT 'PRODUCT'::text NOT NULL,
    requirement_mode text DEFAULT 'OPTIONAL'::text NOT NULL,
    display_section text DEFAULT 'SPECIFICATIONS'::text NOT NULL,
    is_enabled boolean DEFAULT true NOT NULL,
    visibility_rule_json jsonb,
    required_rule_json jsonb,
    CONSTRAINT chk_commerce_cat_attr_display_order_nonneg CHECK ((display_order >= 0)),
    CONSTRAINT chk_commerce_cat_attr_req_mode CHECK ((requirement_mode = ANY (ARRAY['MANDATORY'::text, 'OPTIONAL'::text, 'CONDITIONAL'::text]))),
    CONSTRAINT chk_commerce_cat_attr_req_rule CHECK (((required_rule_json IS NULL) OR (jsonb_typeof(required_rule_json) = 'object'::text))),
    CONSTRAINT chk_commerce_cat_attr_scope CHECK ((attribute_scope = ANY (ARRAY['PRODUCT'::text, 'SKU'::text]))),
    CONSTRAINT chk_commerce_cat_attr_section CHECK ((display_section = ANY (ARRAY['HIGHLIGHTS'::text, 'SPECIFICATIONS'::text, 'MANUFACTURER_INFO'::text, 'NUTRITION'::text, 'WARRANTY'::text, 'GUARANTEE'::text, 'USAGE_AND_CARE'::text, 'GENERAL'::text]))),
    CONSTRAINT chk_commerce_cat_attr_vis_rule CHECK (((visibility_rule_json IS NULL) OR (jsonb_typeof(visibility_rule_json) = 'object'::text))),
    CONSTRAINT commerce_category_attributes_pkey PRIMARY KEY (id),
    CONSTRAINT uq_commerce_cat_attr_pair UNIQUE (category_id, attribute_id)
);
ALTER TABLE public.commerce_category_attributes ADD CONSTRAINT commerce_category_attributes_attribute_id_fkey FOREIGN KEY (attribute_id) REFERENCES commerce_attribute_definitions(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_category_attributes ADD CONSTRAINT commerce_category_attributes_category_id_fkey FOREIGN KEY (category_id) REFERENCES commerce_categories(id) ON DELETE CASCADE;
ALTER TABLE public.commerce_category_attributes ADD CONSTRAINT commerce_category_attributes_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_category_attributes ADD CONSTRAINT commerce_category_attributes_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX commerce_category_attributes_pkey ON public.commerce_category_attributes USING btree (id);
CREATE INDEX idx_commerce_cat_attr_attr ON public.commerce_category_attributes USING btree (attribute_id);
CREATE INDEX idx_commerce_cat_attr_cat_order ON public.commerce_category_attributes USING btree (category_id, display_order, id);
CREATE UNIQUE INDEX uq_commerce_cat_attr_pair ON public.commerce_category_attributes USING btree (category_id, attribute_id);

CREATE TABLE public.commerce_category_requests (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    seller_id uuid NOT NULL,
    requested_name text NOT NULL,
    parent_category_id uuid,
    description text,
    status text DEFAULT 'PENDING'::text NOT NULL,
    resolved_category_id uuid,
    review_note text,
    submitted_by uuid,
    reviewed_by uuid,
    reviewed_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_commerce_cat_req_name_nonblank CHECK (((char_length(btrim(requested_name)) >= 2) AND (char_length(btrim(requested_name)) <= 120))),
    CONSTRAINT commerce_category_requests_status_check CHECK ((status = ANY (ARRAY['PENDING'::text, 'APPROVED'::text, 'MAPPED'::text, 'REJECTED'::text]))),
    CONSTRAINT commerce_category_requests_pkey PRIMARY KEY (id)
);
ALTER TABLE public.commerce_category_requests ADD CONSTRAINT commerce_category_requests_parent_category_id_fkey FOREIGN KEY (parent_category_id) REFERENCES commerce_categories(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_category_requests ADD CONSTRAINT commerce_category_requests_resolved_category_id_fkey FOREIGN KEY (resolved_category_id) REFERENCES commerce_categories(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_category_requests ADD CONSTRAINT commerce_category_requests_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_category_requests ADD CONSTRAINT commerce_category_requests_seller_id_fkey FOREIGN KEY (seller_id) REFERENCES commerce_sellers(id) ON DELETE CASCADE;
ALTER TABLE public.commerce_category_requests ADD CONSTRAINT commerce_category_requests_submitted_by_fkey FOREIGN KEY (submitted_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX commerce_category_requests_pkey ON public.commerce_category_requests USING btree (id);
CREATE INDEX idx_commerce_cat_req_seller ON public.commerce_category_requests USING btree (seller_id, created_at DESC);
CREATE INDEX idx_commerce_cat_req_status ON public.commerce_category_requests USING btree (status, created_at DESC);

CREATE TABLE public.commerce_checkouts (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    idempotency_key text NOT NULL,
    status text NOT NULL,
    reservation_id uuid,
    reservation_ids_json jsonb DEFAULT '[]'::jsonb NOT NULL,
    items_snapshot_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    subtotal_paise bigint NOT NULL,
    coin_discount_paise bigint DEFAULT 0 NOT NULL,
    payable_paise bigint NOT NULL,
    coin_type_used text,
    coins_debited bigint DEFAULT 0 NOT NULL,
    payment_ref text,
    expires_at timestamp with time zone NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    delivery_address_id uuid,
    delivery_address_snapshot_json jsonb,
    mrp_total_paise bigint DEFAULT 0 NOT NULL,
    mrp_savings_paise bigint DEFAULT 0 NOT NULL,
    coupon_discount_paise bigint DEFAULT 0 NOT NULL,
    automatic_discount_paise bigint DEFAULT 0 NOT NULL,
    delivery_fee_paise bigint DEFAULT 0 NOT NULL,
    delivery_original_fee_paise bigint DEFAULT 0 NOT NULL,
    delivery_saving_paise bigint DEFAULT 0 NOT NULL,
    platform_fee_paise bigint DEFAULT 0 NOT NULL,
    currency_config_version integer,
    quote_hash text,
    payment_status text DEFAULT 'NOT_STARTED'::text NOT NULL,
    payment_provider text,
    payment_order_id text,
    payment_initiated_at timestamp with time zone,
    payment_verified_at timestamp with time zone,
    payment_failure_reason text,
    coins_held bigint DEFAULT 0 NOT NULL,
    coin_hold_status text DEFAULT 'NONE'::text NOT NULL,
    coupon_hold_status text DEFAULT 'NONE'::text NOT NULL,
    CONSTRAINT chk_commerce_chk_coin_hold_status CHECK ((coin_hold_status = ANY (ARRAY['NONE'::text, 'HELD'::text, 'SETTLED'::text, 'RELEASED'::text]))),
    CONSTRAINT chk_commerce_chk_coin_type CHECK (((coin_type_used IS NULL) OR (coin_type_used = ANY (ARRAY['GOLD'::text, 'SILVER'::text])))),
    CONSTRAINT chk_commerce_chk_coins_held_nonneg CHECK ((coins_held >= 0)),
    CONSTRAINT chk_commerce_chk_coins_nonneg CHECK ((coins_debited >= 0)),
    CONSTRAINT chk_commerce_chk_coupon_hold_status CHECK ((coupon_hold_status = ANY (ARRAY['NONE'::text, 'HELD'::text, 'CONSUMED'::text, 'RELEASED'::text]))),
    CONSTRAINT chk_commerce_chk_discount_bounds CHECK (((coin_discount_paise >= 0) AND (coin_discount_paise <= subtotal_paise))),
    CONSTRAINT chk_commerce_chk_idem_nonblank CHECK (((char_length(btrim(idempotency_key)) >= 1) AND (char_length(btrim(idempotency_key)) <= 200))),
    CONSTRAINT chk_commerce_chk_payable_nonneg CHECK ((payable_paise >= 0)),
    CONSTRAINT chk_commerce_chk_payment_status CHECK ((payment_status = ANY (ARRAY['NOT_STARTED'::text, 'PAYMENT_INITIATED'::text, 'PAYMENT_PROCESSING'::text, 'PAYMENT_CAPTURED'::text, 'PAYMENT_FAILED'::text, 'PAYMENT_CANCELLED'::text, 'PAYMENT_EXPIRED'::text]))),
    CONSTRAINT chk_commerce_chk_prd047_fees_nonneg CHECK (((mrp_total_paise >= 0) AND (mrp_savings_paise >= 0) AND (coupon_discount_paise >= 0) AND (automatic_discount_paise >= 0) AND (delivery_fee_paise >= 0) AND (delivery_original_fee_paise >= 0) AND (delivery_saving_paise >= 0) AND (platform_fee_paise >= 0))),
    CONSTRAINT chk_commerce_chk_status CHECK ((status = ANY (ARRAY['PENDING_PAYMENT'::text, 'COMPLETED'::text, 'EXPIRED'::text, 'CANCELLED'::text, 'FAILED'::text]))),
    CONSTRAINT chk_commerce_chk_subtotal_nonneg CHECK ((subtotal_paise >= 0)),
    CONSTRAINT commerce_checkouts_pkey PRIMARY KEY (id),
    CONSTRAINT commerce_checkouts_idempotency_key_key UNIQUE (idempotency_key)
);
ALTER TABLE public.commerce_checkouts ADD CONSTRAINT commerce_checkouts_reservation_id_fkey FOREIGN KEY (reservation_id) REFERENCES commerce_inventory_reservations(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_checkouts ADD CONSTRAINT commerce_checkouts_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX commerce_checkouts_idempotency_key_key ON public.commerce_checkouts USING btree (idempotency_key);
CREATE UNIQUE INDEX commerce_checkouts_pkey ON public.commerce_checkouts USING btree (id);
CREATE INDEX idx_commerce_checkouts_coin_held ON public.commerce_checkouts USING btree (user_id) WHERE (coin_hold_status = 'HELD'::text);
CREATE INDEX idx_commerce_checkouts_payment_order_col ON public.commerce_checkouts USING btree (payment_order_id) WHERE (payment_order_id IS NOT NULL);
CREATE INDEX idx_commerce_checkouts_payment_order_id ON public.commerce_checkouts USING btree ((((items_snapshot_json -> 'payment_order'::text) ->> 'order_id'::text))) WHERE (((items_snapshot_json -> 'payment_order'::text) ->> 'order_id'::text) IS NOT NULL);
CREATE INDEX idx_commerce_checkouts_payment_ref ON public.commerce_checkouts USING btree (payment_ref) WHERE (payment_ref IS NOT NULL);
CREATE INDEX idx_commerce_checkouts_status_expires ON public.commerce_checkouts USING btree (status, expires_at);
CREATE INDEX idx_commerce_checkouts_user_created ON public.commerce_checkouts USING btree (user_id, created_at DESC, id DESC);
CREATE UNIQUE INDEX uq_commerce_checkouts_user_active_quote ON public.commerce_checkouts USING btree (user_id) WHERE ((status = 'PENDING_PAYMENT'::text) AND (quote_hash IS NOT NULL));

CREATE TABLE public.commerce_coupon_redemptions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    coupon_id text NOT NULL,
    user_id uuid NOT NULL,
    order_id uuid,
    discount_paise bigint NOT NULL,
    brand_share_paise bigint DEFAULT 0 NOT NULL,
    health_tribe_share_paise bigint DEFAULT 0 NOT NULL,
    status text DEFAULT 'REDEEMED'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    checkout_id uuid,
    offer_mode text DEFAULT 'COUPON'::text NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_commerce_coupon_redemptions_offer_mode CHECK ((offer_mode = ANY (ARRAY['COUPON'::text, 'AUTOMATIC'::text]))),
    CONSTRAINT commerce_coupon_redemptions_brand_share_paise_check CHECK ((brand_share_paise >= 0)),
    CONSTRAINT commerce_coupon_redemptions_discount_paise_check CHECK ((discount_paise >= 0)),
    CONSTRAINT commerce_coupon_redemptions_health_tribe_share_paise_check CHECK ((health_tribe_share_paise >= 0)),
    CONSTRAINT commerce_coupon_redemptions_status_check CHECK ((status = ANY (ARRAY['HELD'::text, 'REDEEMED'::text, 'RELEASED'::text, 'REVERSED'::text]))),
    CONSTRAINT commerce_coupon_redemptions_pkey PRIMARY KEY (id)
);
ALTER TABLE public.commerce_coupon_redemptions ADD CONSTRAINT commerce_coupon_redemptions_checkout_id_fkey FOREIGN KEY (checkout_id) REFERENCES commerce_checkouts(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_coupon_redemptions ADD CONSTRAINT commerce_coupon_redemptions_coupon_id_fkey FOREIGN KEY (coupon_id) REFERENCES commerce_coupons(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_coupon_redemptions ADD CONSTRAINT commerce_coupon_redemptions_order_id_fkey FOREIGN KEY (order_id) REFERENCES commerce_orders(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_coupon_redemptions ADD CONSTRAINT commerce_coupon_redemptions_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX commerce_coupon_redemptions_pkey ON public.commerce_coupon_redemptions USING btree (id);
CREATE INDEX idx_commerce_coupon_redemptions_held ON public.commerce_coupon_redemptions USING btree (coupon_id, status) WHERE (status = 'HELD'::text);
CREATE INDEX idx_commerce_coupon_redemptions_lookup ON public.commerce_coupon_redemptions USING btree (coupon_id, user_id, status);
CREATE UNIQUE INDEX uq_commerce_coupon_redemptions_checkout_coupon ON public.commerce_coupon_redemptions USING btree (checkout_id, coupon_id) WHERE (checkout_id IS NOT NULL);

CREATE TABLE public.commerce_coupons (
    id text NOT NULL,
    code text NOT NULL,
    title text NOT NULL,
    subtitle text DEFAULT ''::text NOT NULL,
    scope text DEFAULT 'ALL'::text NOT NULL,
    offer_id text,
    discount_type text DEFAULT 'FLAT'::text NOT NULL,
    discount_value numeric(12,2) DEFAULT 0 NOT NULL,
    max_discount_rupees numeric(12,2),
    min_order_rupees numeric(12,2) DEFAULT 0 NOT NULL,
    stackable_with_coins boolean DEFAULT true NOT NULL,
    max_uses integer,
    used_count integer DEFAULT 0 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    application_mode text DEFAULT 'COUPON'::text NOT NULL,
    eligible_seller_ids jsonb DEFAULT '[]'::jsonb NOT NULL,
    eligible_brand_ids jsonb DEFAULT '[]'::jsonb NOT NULL,
    eligible_product_ids jsonb DEFAULT '[]'::jsonb NOT NULL,
    valid_from timestamp with time zone,
    valid_until timestamp with time zone,
    per_user_limit integer,
    stackable_with_offers boolean DEFAULT false NOT NULL,
    funding_source text DEFAULT 'HEALTH_TRIBE'::text NOT NULL,
    brand_contribution_pct numeric(5,2) DEFAULT 0 NOT NULL,
    health_tribe_contribution_pct numeric(5,2) DEFAULT 100 NOT NULL,
    created_by uuid,
    updated_by uuid,
    CONSTRAINT chk_commerce_coupons_application_mode CHECK ((application_mode = ANY (ARRAY['COUPON'::text, 'AUTOMATIC'::text]))),
    CONSTRAINT chk_commerce_coupons_discount_type CHECK ((discount_type = ANY (ARRAY['FLAT'::text, 'PERCENT'::text]))),
    CONSTRAINT chk_commerce_coupons_discount_value CHECK (((discount_value > (0)::numeric) AND ((discount_type <> 'PERCENT'::text) OR (discount_value <= (100)::numeric)))),
    CONSTRAINT chk_commerce_coupons_eligibility_arrays CHECK (((jsonb_typeof(eligible_seller_ids) = 'array'::text) AND (jsonb_typeof(eligible_brand_ids) = 'array'::text) AND (jsonb_typeof(eligible_product_ids) = 'array'::text))),
    CONSTRAINT chk_commerce_coupons_funding_split CHECK (((funding_source = ANY (ARRAY['BRAND'::text, 'HEALTH_TRIBE'::text, 'SHARED'::text])) AND (brand_contribution_pct >= (0)::numeric) AND (health_tribe_contribution_pct >= (0)::numeric) AND ((brand_contribution_pct + health_tribe_contribution_pct) = (100)::numeric) AND (((funding_source = 'BRAND'::text) AND (brand_contribution_pct = (100)::numeric) AND (health_tribe_contribution_pct = (0)::numeric)) OR ((funding_source = 'HEALTH_TRIBE'::text) AND (brand_contribution_pct = (0)::numeric) AND (health_tribe_contribution_pct = (100)::numeric)) OR ((funding_source = 'SHARED'::text) AND (brand_contribution_pct > (0)::numeric) AND (health_tribe_contribution_pct > (0)::numeric))))),
    CONSTRAINT chk_commerce_coupons_min_max_rupees CHECK (((min_order_rupees >= (0)::numeric) AND ((max_discount_rupees IS NULL) OR (max_discount_rupees >= (0)::numeric)))),
    CONSTRAINT chk_commerce_coupons_scope CHECK ((scope = ANY (ARRAY['GLOBAL'::text, 'ALL'::text, 'COMPANY'::text, 'BRAND'::text, 'PRODUCT'::text]))),
    CONSTRAINT chk_commerce_coupons_usage_limits CHECK ((((max_uses IS NULL) OR (max_uses >= 1)) AND ((per_user_limit IS NULL) OR (per_user_limit >= 1)) AND (used_count >= 0))),
    CONSTRAINT chk_commerce_coupons_validity_window CHECK (((valid_from IS NULL) OR (valid_until IS NULL) OR (valid_until > valid_from))),
    CONSTRAINT commerce_coupons_pkey PRIMARY KEY (id),
    CONSTRAINT commerce_coupons_code_key UNIQUE (code)
);
ALTER TABLE public.commerce_coupons ADD CONSTRAINT commerce_coupons_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_coupons ADD CONSTRAINT commerce_coupons_offer_id_fkey FOREIGN KEY (offer_id) REFERENCES discover_offers(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_coupons ADD CONSTRAINT commerce_coupons_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX commerce_coupons_code_key ON public.commerce_coupons USING btree (code);
CREATE UNIQUE INDEX commerce_coupons_pkey ON public.commerce_coupons USING btree (id);
CREATE INDEX idx_commerce_coupons_active_mode ON public.commerce_coupons USING btree (is_active, application_mode, valid_from, valid_until);
CREATE UNIQUE INDEX uq_commerce_coupons_upper_code ON public.commerce_coupons USING btree (upper(btrim(code)));

CREATE TABLE public.commerce_inventory_balances (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    listing_id uuid NOT NULL,
    sku_id uuid NOT NULL,
    seller_id uuid NOT NULL,
    on_hand integer DEFAULT 0 NOT NULL,
    reserved integer DEFAULT 0 NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_commerce_inv_bal_on_hand_nonneg CHECK ((on_hand >= 0)),
    CONSTRAINT chk_commerce_inv_bal_reserved_le_on_hand CHECK ((reserved <= on_hand)),
    CONSTRAINT chk_commerce_inv_bal_reserved_nonneg CHECK ((reserved >= 0)),
    CONSTRAINT chk_commerce_inv_bal_version_pos CHECK ((version >= 1)),
    CONSTRAINT commerce_inventory_balances_pkey PRIMARY KEY (id),
    CONSTRAINT commerce_inventory_balances_listing_id_key UNIQUE (listing_id)
);
ALTER TABLE public.commerce_inventory_balances ADD CONSTRAINT commerce_inventory_balances_listing_id_fkey FOREIGN KEY (listing_id) REFERENCES commerce_seller_listings(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_inventory_balances ADD CONSTRAINT commerce_inventory_balances_seller_id_fkey FOREIGN KEY (seller_id) REFERENCES commerce_sellers(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_inventory_balances ADD CONSTRAINT commerce_inventory_balances_sku_id_fkey FOREIGN KEY (sku_id) REFERENCES commerce_skus(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_inventory_balances ADD CONSTRAINT commerce_inventory_balances_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX commerce_inventory_balances_listing_id_key ON public.commerce_inventory_balances USING btree (listing_id);
CREATE UNIQUE INDEX commerce_inventory_balances_pkey ON public.commerce_inventory_balances USING btree (id);

CREATE TABLE public.commerce_inventory_ledger (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    balance_id uuid NOT NULL,
    reservation_id uuid,
    action text NOT NULL,
    delta_on_hand integer NOT NULL,
    delta_reserved integer NOT NULL,
    on_hand_after integer NOT NULL,
    reserved_after integer NOT NULL,
    actor_user_id uuid,
    reason text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    order_id uuid,
    CONSTRAINT chk_commerce_inv_ledger_action CHECK ((action = ANY (ARRAY['RESTOCK'::text, 'ADJUSTMENT'::text, 'RESERVE'::text, 'RELEASE'::text, 'EXPIRE'::text, 'COMMIT'::text, 'CANCEL_RESTOCK'::text, 'RETURN_RESTOCK'::text]))),
    CONSTRAINT chk_commerce_inv_ledger_on_hand_nonneg CHECK ((on_hand_after >= 0)),
    CONSTRAINT chk_commerce_inv_ledger_reserved_nonneg CHECK ((reserved_after >= 0)),
    CONSTRAINT commerce_inventory_ledger_pkey PRIMARY KEY (id)
);
ALTER TABLE public.commerce_inventory_ledger ADD CONSTRAINT commerce_inventory_ledger_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_inventory_ledger ADD CONSTRAINT commerce_inventory_ledger_balance_id_fkey FOREIGN KEY (balance_id) REFERENCES commerce_inventory_balances(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_inventory_ledger ADD CONSTRAINT commerce_inventory_ledger_order_id_fkey FOREIGN KEY (order_id) REFERENCES commerce_orders(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_inventory_ledger ADD CONSTRAINT commerce_inventory_ledger_reservation_id_fkey FOREIGN KEY (reservation_id) REFERENCES commerce_inventory_reservations(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX commerce_inventory_ledger_pkey ON public.commerce_inventory_ledger USING btree (id);
CREATE INDEX idx_commerce_inv_ledger_balance_created ON public.commerce_inventory_ledger USING btree (balance_id, created_at DESC, id DESC);
CREATE INDEX idx_commerce_inv_ledger_order_id ON public.commerce_inventory_ledger USING btree (order_id) WHERE (order_id IS NOT NULL);

CREATE TABLE public.commerce_inventory_reservations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    balance_id uuid NOT NULL,
    listing_id uuid NOT NULL,
    user_id uuid NOT NULL,
    idempotency_key text NOT NULL,
    quantity integer NOT NULL,
    status text NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_commerce_inv_res_idem_nonblank CHECK (((char_length(btrim(idempotency_key)) >= 1) AND (char_length(btrim(idempotency_key)) <= 200))),
    CONSTRAINT chk_commerce_inv_res_qty_pos CHECK ((quantity > 0)),
    CONSTRAINT chk_commerce_inv_res_status CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'COMMITTED'::text, 'RELEASED'::text, 'EXPIRED'::text]))),
    CONSTRAINT commerce_inventory_reservations_pkey PRIMARY KEY (id),
    CONSTRAINT commerce_inventory_reservations_idempotency_key_key UNIQUE (idempotency_key)
);
ALTER TABLE public.commerce_inventory_reservations ADD CONSTRAINT commerce_inventory_reservations_balance_id_fkey FOREIGN KEY (balance_id) REFERENCES commerce_inventory_balances(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_inventory_reservations ADD CONSTRAINT commerce_inventory_reservations_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_inventory_reservations ADD CONSTRAINT fk_commerce_inv_res_listing FOREIGN KEY (listing_id) REFERENCES commerce_seller_listings(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX commerce_inventory_reservations_idempotency_key_key ON public.commerce_inventory_reservations USING btree (idempotency_key);
CREATE UNIQUE INDEX commerce_inventory_reservations_pkey ON public.commerce_inventory_reservations USING btree (id);
CREATE INDEX idx_commerce_inv_res_balance_status ON public.commerce_inventory_reservations USING btree (balance_id, status);
CREATE INDEX idx_commerce_inv_res_status_expires ON public.commerce_inventory_reservations USING btree (status, expires_at);
CREATE INDEX idx_commerce_inventory_reservations_user_id ON public.commerce_inventory_reservations USING btree (user_id);

CREATE TABLE public.commerce_order_items (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    order_id uuid NOT NULL,
    listing_id uuid NOT NULL,
    sku_id uuid NOT NULL,
    seller_id uuid NOT NULL,
    quantity integer NOT NULL,
    unit_price_paise bigint NOT NULL,
    line_subtotal_paise bigint NOT NULL,
    tax_rate_bps integer DEFAULT 0 NOT NULL,
    hsn_sac_code text,
    item_snapshot_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    purchase_reward_snapshot_json jsonb,
    CONSTRAINT chk_commerce_order_items_qty_pos CHECK ((quantity > 0)),
    CONSTRAINT chk_commerce_order_items_sub_nonneg CHECK ((line_subtotal_paise >= 0)),
    CONSTRAINT chk_commerce_order_items_tax_bounds CHECK (((tax_rate_bps >= 0) AND (tax_rate_bps <= 10000))),
    CONSTRAINT chk_commerce_order_items_unit_nonneg CHECK ((unit_price_paise >= 0)),
    CONSTRAINT commerce_order_items_pkey PRIMARY KEY (id)
);
ALTER TABLE public.commerce_order_items ADD CONSTRAINT commerce_order_items_listing_id_fkey FOREIGN KEY (listing_id) REFERENCES commerce_seller_listings(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_order_items ADD CONSTRAINT commerce_order_items_order_id_fkey FOREIGN KEY (order_id) REFERENCES commerce_orders(id) ON DELETE CASCADE;
ALTER TABLE public.commerce_order_items ADD CONSTRAINT commerce_order_items_seller_id_fkey FOREIGN KEY (seller_id) REFERENCES commerce_sellers(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_order_items ADD CONSTRAINT commerce_order_items_sku_id_fkey FOREIGN KEY (sku_id) REFERENCES commerce_skus(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX commerce_order_items_pkey ON public.commerce_order_items USING btree (id);
CREATE INDEX idx_commerce_order_items_order_id ON public.commerce_order_items USING btree (order_id, id);
CREATE INDEX idx_commerce_order_items_seller_order ON public.commerce_order_items USING btree (seller_id, order_id);

CREATE TABLE public.commerce_order_refunds (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    order_id uuid NOT NULL,
    user_id uuid NOT NULL,
    status text NOT NULL,
    refund_paise bigint DEFAULT 0 NOT NULL,
    coins_to_refund bigint DEFAULT 0 NOT NULL,
    provider text,
    provider_payment_id text,
    provider_refund_id text,
    reason text,
    error_message text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    refund_source text DEFAULT 'CANCELLATION'::text NOT NULL,
    CONSTRAINT chk_commerce_order_refunds_coins_nonneg CHECK ((coins_to_refund >= 0)),
    CONSTRAINT chk_commerce_order_refunds_paise_nonneg CHECK ((refund_paise >= 0)),
    CONSTRAINT chk_commerce_order_refunds_source CHECK ((refund_source = ANY (ARRAY['CANCELLATION'::text, 'RETURN'::text]))),
    CONSTRAINT chk_commerce_order_refunds_status CHECK ((status = ANY (ARRAY['PENDING'::text, 'PROCESSED'::text, 'FAILED'::text, 'NOT_APPLICABLE'::text]))),
    CONSTRAINT commerce_order_refunds_pkey PRIMARY KEY (id),
    CONSTRAINT commerce_order_refunds_provider_refund_id_key UNIQUE (provider_refund_id)
);
ALTER TABLE public.commerce_order_refunds ADD CONSTRAINT commerce_order_refunds_order_id_fkey FOREIGN KEY (order_id) REFERENCES commerce_orders(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_order_refunds ADD CONSTRAINT commerce_order_refunds_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX commerce_order_refunds_pkey ON public.commerce_order_refunds USING btree (id);
CREATE UNIQUE INDEX commerce_order_refunds_provider_refund_id_key ON public.commerce_order_refunds USING btree (provider_refund_id);
CREATE INDEX idx_commerce_order_refunds_provider_payment_id ON public.commerce_order_refunds USING btree (provider_payment_id);
CREATE INDEX idx_commerce_order_refunds_status_created ON public.commerce_order_refunds USING btree (status, created_at DESC);
CREATE INDEX idx_commerce_order_refunds_user_created ON public.commerce_order_refunds USING btree (user_id, created_at DESC, id DESC);
CREATE UNIQUE INDEX uq_commerce_order_refunds_cancel_order ON public.commerce_order_refunds USING btree (order_id) WHERE (refund_source = 'CANCELLATION'::text);

CREATE TABLE public.commerce_order_returns (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    order_id uuid NOT NULL,
    order_item_id uuid NOT NULL,
    user_id uuid NOT NULL,
    seller_id uuid NOT NULL,
    quantity integer NOT NULL,
    reason text NOT NULL,
    status text DEFAULT 'REQUESTED'::text NOT NULL,
    restock_approved boolean DEFAULT false NOT NULL,
    refund_amount_paise bigint NOT NULL,
    coin_refund_paise bigint DEFAULT 0 NOT NULL,
    refund_id uuid,
    admin_note text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    resolved_at timestamp with time zone,
    CONSTRAINT chk_commerce_order_returns_coin_nonneg CHECK ((coin_refund_paise >= 0)),
    CONSTRAINT chk_commerce_order_returns_qty_pos CHECK ((quantity > 0)),
    CONSTRAINT chk_commerce_order_returns_refund_nonneg CHECK ((refund_amount_paise >= 0)),
    CONSTRAINT chk_commerce_order_returns_status CHECK ((status = ANY (ARRAY['REQUESTED'::text, 'APPROVED'::text, 'REJECTED'::text, 'RECEIVED'::text, 'REFUNDED'::text]))),
    CONSTRAINT commerce_order_returns_pkey PRIMARY KEY (id)
);
ALTER TABLE public.commerce_order_returns ADD CONSTRAINT commerce_order_returns_order_id_fkey FOREIGN KEY (order_id) REFERENCES commerce_orders(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_order_returns ADD CONSTRAINT commerce_order_returns_order_item_id_fkey FOREIGN KEY (order_item_id) REFERENCES commerce_order_items(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_order_returns ADD CONSTRAINT commerce_order_returns_refund_id_fkey FOREIGN KEY (refund_id) REFERENCES commerce_order_refunds(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_order_returns ADD CONSTRAINT commerce_order_returns_seller_id_fkey FOREIGN KEY (seller_id) REFERENCES commerce_sellers(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_order_returns ADD CONSTRAINT commerce_order_returns_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX commerce_order_returns_pkey ON public.commerce_order_returns USING btree (id);
CREATE INDEX idx_commerce_order_returns_order_item ON public.commerce_order_returns USING btree (order_id, order_item_id);
CREATE INDEX idx_commerce_order_returns_refund_id ON public.commerce_order_returns USING btree (refund_id);
CREATE INDEX idx_commerce_order_returns_seller_status_created ON public.commerce_order_returns USING btree (seller_id, status, created_at DESC);
CREATE INDEX idx_commerce_order_returns_status_created ON public.commerce_order_returns USING btree (status, created_at DESC, id DESC);
CREATE INDEX idx_commerce_order_returns_user_created ON public.commerce_order_returns USING btree (user_id, created_at DESC, id DESC);

CREATE TABLE public.commerce_order_status_history (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    order_id uuid NOT NULL,
    from_status text,
    to_status text NOT NULL,
    actor_user_id uuid,
    reason text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_commerce_order_hist_from_status CHECK (((from_status IS NULL) OR (from_status = ANY (ARRAY['PAID'::text, 'PACKED'::text, 'SHIPPED'::text, 'DELIVERED'::text, 'CANCELLED'::text])))),
    CONSTRAINT chk_commerce_order_hist_to_status CHECK ((to_status = ANY (ARRAY['PAID'::text, 'PACKED'::text, 'SHIPPED'::text, 'DELIVERED'::text, 'CANCELLED'::text]))),
    CONSTRAINT commerce_order_status_history_pkey PRIMARY KEY (id)
);
ALTER TABLE public.commerce_order_status_history ADD CONSTRAINT commerce_order_status_history_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_order_status_history ADD CONSTRAINT commerce_order_status_history_order_id_fkey FOREIGN KEY (order_id) REFERENCES commerce_orders(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX commerce_order_status_history_pkey ON public.commerce_order_status_history USING btree (id);
CREATE INDEX idx_commerce_order_hist_order_created ON public.commerce_order_status_history USING btree (order_id, created_at, id);

CREATE TABLE public.commerce_orders (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    order_number text NOT NULL,
    checkout_id uuid NOT NULL,
    user_id uuid NOT NULL,
    status text NOT NULL,
    subtotal_paise bigint NOT NULL,
    coin_discount_paise bigint DEFAULT 0 NOT NULL,
    payable_paise bigint NOT NULL,
    coin_type_used text,
    coins_debited bigint DEFAULT 0 NOT NULL,
    payment_ref text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    delivery_address_id uuid,
    delivery_address_snapshot_json jsonb,
    purchase_reward_snapshot_json jsonb,
    mrp_total_paise bigint DEFAULT 0 NOT NULL,
    mrp_savings_paise bigint DEFAULT 0 NOT NULL,
    coupon_discount_paise bigint DEFAULT 0 NOT NULL,
    automatic_discount_paise bigint DEFAULT 0 NOT NULL,
    delivery_fee_paise bigint DEFAULT 0 NOT NULL,
    delivery_original_fee_paise bigint DEFAULT 0 NOT NULL,
    delivery_saving_paise bigint DEFAULT 0 NOT NULL,
    platform_fee_paise bigint DEFAULT 0 NOT NULL,
    gross_savings_paise bigint DEFAULT 0 NOT NULL,
    currency_config_version integer,
    quote_hash text,
    payment_order_id text,
    payment_provider text,
    checkout_snapshot_json jsonb,
    CONSTRAINT chk_commerce_orders_coin_type CHECK (((coin_type_used IS NULL) OR (coin_type_used = ANY (ARRAY['GOLD'::text, 'SILVER'::text])))),
    CONSTRAINT chk_commerce_orders_coins_nonneg CHECK ((coins_debited >= 0)),
    CONSTRAINT chk_commerce_orders_discount_bounds CHECK (((coin_discount_paise >= 0) AND (coin_discount_paise <= subtotal_paise))),
    CONSTRAINT chk_commerce_orders_number_nonblank CHECK (((char_length(btrim(order_number)) >= 4) AND (char_length(btrim(order_number)) <= 64))),
    CONSTRAINT chk_commerce_orders_payable_nonneg CHECK ((payable_paise >= 0)),
    CONSTRAINT chk_commerce_orders_prd048_fees_nonneg CHECK (((mrp_total_paise >= 0) AND (mrp_savings_paise >= 0) AND (coupon_discount_paise >= 0) AND (automatic_discount_paise >= 0) AND (delivery_fee_paise >= 0) AND (delivery_original_fee_paise >= 0) AND (delivery_saving_paise >= 0) AND (platform_fee_paise >= 0) AND (gross_savings_paise >= 0))),
    CONSTRAINT chk_commerce_orders_status CHECK ((status = ANY (ARRAY['PAID'::text, 'PACKED'::text, 'SHIPPED'::text, 'DELIVERED'::text, 'CANCELLED'::text]))),
    CONSTRAINT chk_commerce_orders_subtotal_nonneg CHECK ((subtotal_paise >= 0)),
    CONSTRAINT commerce_orders_pkey PRIMARY KEY (id),
    CONSTRAINT commerce_orders_checkout_id_key UNIQUE (checkout_id),
    CONSTRAINT commerce_orders_order_number_key UNIQUE (order_number)
);
ALTER TABLE public.commerce_orders ADD CONSTRAINT commerce_orders_checkout_id_fkey FOREIGN KEY (checkout_id) REFERENCES commerce_checkouts(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_orders ADD CONSTRAINT commerce_orders_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX commerce_orders_checkout_id_key ON public.commerce_orders USING btree (checkout_id);
CREATE UNIQUE INDEX commerce_orders_order_number_key ON public.commerce_orders USING btree (order_number);
CREATE UNIQUE INDEX commerce_orders_pkey ON public.commerce_orders USING btree (id);
CREATE INDEX idx_commerce_orders_payment_ref ON public.commerce_orders USING btree (payment_ref);
CREATE INDEX idx_commerce_orders_status_created ON public.commerce_orders USING btree (status, created_at DESC);
CREATE INDEX idx_commerce_orders_user_created ON public.commerce_orders USING btree (user_id, created_at DESC, id DESC);

CREATE TABLE public.commerce_payment_webhook_events (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    provider text DEFAULT 'razorpay'::text NOT NULL,
    event_id text NOT NULL,
    event_type text NOT NULL,
    provider_order_id text,
    provider_payment_id text,
    checkout_id uuid,
    processing_status text NOT NULL,
    payload_json jsonb NOT NULL,
    error_message text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_commerce_pay_wh_event_id_nonblank CHECK (((char_length(btrim(event_id)) >= 1) AND (char_length(btrim(event_id)) <= 256))),
    CONSTRAINT chk_commerce_pay_wh_status CHECK ((processing_status = ANY (ARRAY['PROCESSED'::text, 'IGNORED'::text, 'FAILED'::text]))),
    CONSTRAINT commerce_payment_webhook_events_pkey PRIMARY KEY (id),
    CONSTRAINT commerce_payment_webhook_events_event_id_key UNIQUE (event_id)
);
ALTER TABLE public.commerce_payment_webhook_events ADD CONSTRAINT commerce_payment_webhook_events_checkout_id_fkey FOREIGN KEY (checkout_id) REFERENCES commerce_checkouts(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX commerce_payment_webhook_events_event_id_key ON public.commerce_payment_webhook_events USING btree (event_id);
CREATE UNIQUE INDEX commerce_payment_webhook_events_pkey ON public.commerce_payment_webhook_events USING btree (id);
CREATE INDEX idx_commerce_pay_wh_provider_order_id ON public.commerce_payment_webhook_events USING btree (provider_order_id);

CREATE TABLE public.commerce_product_media (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    product_id uuid NOT NULL,
    sku_id uuid,
    media_type text NOT NULL,
    content_type text NOT NULL,
    file_size_bytes bigint NOT NULL,
    storage_key text NOT NULL,
    alt_text text,
    display_order integer DEFAULT 0 NOT NULL,
    is_primary boolean DEFAULT false NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_commerce_media_display_order_nonneg CHECK ((display_order >= 0)),
    CONSTRAINT chk_commerce_media_key_nonblank CHECK ((char_length(btrim(storage_key)) > 0)),
    CONSTRAINT chk_commerce_media_primary_image_only CHECK (((NOT is_primary) OR (media_type = 'IMAGE'::text))),
    CONSTRAINT chk_commerce_media_size_pos CHECK ((file_size_bytes > 0)),
    CONSTRAINT chk_commerce_media_type CHECK ((media_type = ANY (ARRAY['IMAGE'::text, 'VIDEO'::text]))),
    CONSTRAINT commerce_product_media_pkey PRIMARY KEY (id)
);
ALTER TABLE public.commerce_product_media ADD CONSTRAINT commerce_product_media_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_product_media ADD CONSTRAINT commerce_product_media_product_id_fkey FOREIGN KEY (product_id) REFERENCES commerce_products(id) ON DELETE CASCADE;
ALTER TABLE public.commerce_product_media ADD CONSTRAINT commerce_product_media_sku_id_fkey FOREIGN KEY (sku_id) REFERENCES commerce_skus(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX commerce_product_media_pkey ON public.commerce_product_media USING btree (id);
CREATE INDEX idx_commerce_media_product_order ON public.commerce_product_media USING btree (product_id, display_order, created_at, id);
CREATE INDEX idx_commerce_media_storage_key ON public.commerce_product_media USING btree (storage_key);
CREATE UNIQUE INDEX uq_commerce_media_primary_product ON public.commerce_product_media USING btree (product_id) WHERE ((is_primary = true) AND (sku_id IS NULL));
CREATE UNIQUE INDEX uq_commerce_media_primary_sku ON public.commerce_product_media USING btree (sku_id) WHERE ((is_primary = true) AND (sku_id IS NOT NULL));

CREATE TABLE public.commerce_products (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    category_id uuid,
    brand_id uuid,
    slug text NOT NULL,
    name text NOT NULL,
    subtitle text,
    description text,
    product_type text DEFAULT 'PHYSICAL'::text NOT NULL,
    status text DEFAULT 'DRAFT'::text NOT NULL,
    attributes_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    tax_rate_bps integer DEFAULT 0 NOT NULL,
    hsn_sac_code text,
    is_coin_redeemable boolean DEFAULT false NOT NULL,
    max_coin_discount_bps integer DEFAULT 0 NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    created_by uuid,
    updated_by uuid,
    deleted_by uuid,
    deleted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    allowed_coin_type text DEFAULT 'BOTH'::text NOT NULL,
    owner_seller_id uuid,
    approval_status text DEFAULT 'APPROVED'::text NOT NULL,
    submitted_at timestamp with time zone,
    reviewed_at timestamp with time zone,
    reviewed_by uuid,
    review_note text,
    details_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    category_request_id uuid,
    delivery_policy_json jsonb,
    max_coin_redemption_silver bigint DEFAULT 0 NOT NULL,
    purchase_reward_policy_json jsonb,
    CONSTRAINT chk_commerce_products_active_has_category CHECK (((status <> 'ACTIVE'::text) OR (category_id IS NOT NULL))),
    CONSTRAINT chk_commerce_products_allowed_coin_type CHECK ((allowed_coin_type = ANY (ARRAY['GOLD'::text, 'SILVER'::text, 'BOTH'::text]))),
    CONSTRAINT chk_commerce_products_approval_status CHECK ((approval_status = ANY (ARRAY['DRAFT'::text, 'SUBMITTED'::text, 'APPROVED'::text, 'REJECTED'::text, 'CHANGES_REQUESTED'::text]))),
    CONSTRAINT chk_commerce_products_attributes_object CHECK ((jsonb_typeof(attributes_json) = 'object'::text)),
    CONSTRAINT chk_commerce_products_category_or_request CHECK (((deleted_at IS NOT NULL) OR (category_id IS NOT NULL) OR (category_request_id IS NOT NULL))),
    CONSTRAINT chk_commerce_products_coin_bps CHECK (((max_coin_discount_bps >= 0) AND (max_coin_discount_bps <= 10000))),
    CONSTRAINT chk_commerce_products_deleted_archived CHECK (((deleted_at IS NULL) OR (status = 'ARCHIVED'::text))),
    CONSTRAINT chk_commerce_products_details_object CHECK ((jsonb_typeof(details_json) = 'object'::text)),
    CONSTRAINT chk_commerce_products_name_nonblank CHECK (((char_length(btrim(name)) >= 1) AND (char_length(btrim(name)) <= 200))),
    CONSTRAINT chk_commerce_products_purchase_reward_policy_obj CHECK (((purchase_reward_policy_json IS NULL) OR (jsonb_typeof(purchase_reward_policy_json) = 'object'::text))),
    CONSTRAINT chk_commerce_products_slug_format CHECK (((slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$'::text) AND ((char_length(slug) >= 1) AND (char_length(slug) <= 160)))),
    CONSTRAINT chk_commerce_products_status CHECK ((status = ANY (ARRAY['DRAFT'::text, 'ACTIVE'::text, 'INACTIVE'::text, 'ARCHIVED'::text]))),
    CONSTRAINT chk_commerce_products_tax_bps CHECK (((tax_rate_bps >= 0) AND (tax_rate_bps <= 10000))),
    CONSTRAINT chk_commerce_products_type CHECK ((product_type = ANY (ARRAY['PHYSICAL'::text, 'DIGITAL'::text, 'BUNDLE'::text]))),
    CONSTRAINT chk_commerce_products_version_pos CHECK ((version >= 1)),
    CONSTRAINT commerce_products_pkey PRIMARY KEY (id)
);
ALTER TABLE public.commerce_products ADD CONSTRAINT commerce_products_brand_id_fkey FOREIGN KEY (brand_id) REFERENCES commerce_brands(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_products ADD CONSTRAINT commerce_products_category_id_fkey FOREIGN KEY (category_id) REFERENCES commerce_categories(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_products ADD CONSTRAINT commerce_products_category_request_id_fkey FOREIGN KEY (category_request_id) REFERENCES commerce_category_requests(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_products ADD CONSTRAINT commerce_products_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_products ADD CONSTRAINT commerce_products_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_products ADD CONSTRAINT commerce_products_owner_seller_id_fkey FOREIGN KEY (owner_seller_id) REFERENCES commerce_sellers(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_products ADD CONSTRAINT commerce_products_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_products ADD CONSTRAINT commerce_products_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX commerce_products_pkey ON public.commerce_products USING btree (id);
CREATE INDEX idx_commerce_products_attributes_gin ON public.commerce_products USING gin (attributes_json);
CREATE INDEX idx_commerce_products_brand_status ON public.commerce_products USING btree (brand_id, status) WHERE ((deleted_at IS NULL) AND (brand_id IS NOT NULL));
CREATE INDEX idx_commerce_products_cat_status ON public.commerce_products USING btree (category_id, status, created_at DESC) WHERE (deleted_at IS NULL);
CREATE INDEX idx_commerce_products_category_request ON public.commerce_products USING btree (category_request_id) WHERE ((deleted_at IS NULL) AND (category_request_id IS NOT NULL));
CREATE INDEX idx_commerce_products_owner_approval ON public.commerce_products USING btree (owner_seller_id, approval_status, updated_at DESC) WHERE ((deleted_at IS NULL) AND (owner_seller_id IS NOT NULL));
CREATE UNIQUE INDEX uq_commerce_products_slug_active ON public.commerce_products USING btree (lower(slug)) WHERE (deleted_at IS NULL);

CREATE TABLE public.commerce_seller_brands (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    seller_id uuid NOT NULL,
    brand_id uuid,
    brand_name text NOT NULL,
    application_id uuid,
    repeatable_item_id text,
    status text DEFAULT 'APPROVED'::text NOT NULL,
    approved_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    description text,
    logo_key text,
    review_note text,
    reviewed_by uuid,
    reviewed_at timestamp with time zone,
    submitted_by uuid,
    CONSTRAINT chk_commerce_seller_brands_status CHECK ((status = ANY (ARRAY['PENDING'::text, 'APPROVED'::text, 'REJECTED'::text, 'SUSPENDED'::text, 'REVOKED'::text]))),
    CONSTRAINT commerce_seller_brands_pkey PRIMARY KEY (id)
);
ALTER TABLE public.commerce_seller_brands ADD CONSTRAINT commerce_seller_brands_application_id_fkey FOREIGN KEY (application_id) REFERENCES seller_registration_applications(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_seller_brands ADD CONSTRAINT commerce_seller_brands_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_seller_brands ADD CONSTRAINT commerce_seller_brands_brand_id_fkey FOREIGN KEY (brand_id) REFERENCES commerce_brands(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_seller_brands ADD CONSTRAINT commerce_seller_brands_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_seller_brands ADD CONSTRAINT commerce_seller_brands_seller_id_fkey FOREIGN KEY (seller_id) REFERENCES commerce_sellers(id) ON DELETE CASCADE;
ALTER TABLE public.commerce_seller_brands ADD CONSTRAINT commerce_seller_brands_submitted_by_fkey FOREIGN KEY (submitted_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX commerce_seller_brands_pkey ON public.commerce_seller_brands USING btree (id);
CREATE INDEX idx_commerce_seller_brands_app ON public.commerce_seller_brands USING btree (application_id);
CREATE INDEX idx_commerce_seller_brands_status ON public.commerce_seller_brands USING btree (status, created_at DESC);
CREATE UNIQUE INDEX uq_commerce_seller_brands_item ON public.commerce_seller_brands USING btree (seller_id, repeatable_item_id) WHERE (repeatable_item_id IS NOT NULL);
CREATE UNIQUE INDEX uq_commerce_seller_brands_name ON public.commerce_seller_brands USING btree (seller_id, lower(brand_name));

CREATE TABLE public.commerce_seller_listings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    seller_id uuid NOT NULL,
    sku_id uuid NOT NULL,
    seller_sku_code text,
    mrp_paise bigint NOT NULL,
    selling_price_paise bigint NOT NULL,
    currency text DEFAULT 'INR'::text NOT NULL,
    is_coin_redeemable boolean DEFAULT false NOT NULL,
    max_coin_redemption_silver bigint DEFAULT 0 NOT NULL,
    inventory_authority text NOT NULL,
    fulfilment_mode text NOT NULL,
    lead_time_hours integer DEFAULT 24 NOT NULL,
    is_default_offer boolean DEFAULT false NOT NULL,
    listing_status text DEFAULT 'DRAFT'::text NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    created_by uuid,
    updated_by uuid,
    deleted_by uuid,
    deleted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_commerce_listings_coin_nonneg CHECK ((max_coin_redemption_silver >= 0)),
    CONSTRAINT chk_commerce_listings_currency CHECK ((currency = 'INR'::text)),
    CONSTRAINT chk_commerce_listings_deleted_archived CHECK (((deleted_at IS NULL) OR (listing_status = 'ARCHIVED'::text))),
    CONSTRAINT chk_commerce_listings_fulfil_mode CHECK ((fulfilment_mode = ANY (ARRAY['HEALTH_TRIBE'::text, 'PARTNER'::text]))),
    CONSTRAINT chk_commerce_listings_inv_auth CHECK ((inventory_authority = ANY (ARRAY['LOCAL'::text, 'EXTERNAL_ERP'::text, 'HYBRID'::text]))),
    CONSTRAINT chk_commerce_listings_lead_time_nonneg CHECK ((lead_time_hours >= 0)),
    CONSTRAINT chk_commerce_listings_mrp_nonneg CHECK ((mrp_paise >= 0)),
    CONSTRAINT chk_commerce_listings_selling_bounds CHECK (((selling_price_paise >= 0) AND (selling_price_paise <= mrp_paise))),
    CONSTRAINT chk_commerce_listings_status CHECK ((listing_status = ANY (ARRAY['DRAFT'::text, 'ACTIVE'::text, 'PAUSED'::text, 'OUT_OF_STOCK'::text, 'ARCHIVED'::text]))),
    CONSTRAINT chk_commerce_listings_version_pos CHECK ((version >= 1)),
    CONSTRAINT commerce_seller_listings_pkey PRIMARY KEY (id)
);
ALTER TABLE public.commerce_seller_listings ADD CONSTRAINT commerce_seller_listings_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_seller_listings ADD CONSTRAINT commerce_seller_listings_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_seller_listings ADD CONSTRAINT commerce_seller_listings_seller_id_fkey FOREIGN KEY (seller_id) REFERENCES commerce_sellers(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_seller_listings ADD CONSTRAINT commerce_seller_listings_sku_id_fkey FOREIGN KEY (sku_id) REFERENCES commerce_skus(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_seller_listings ADD CONSTRAINT commerce_seller_listings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX commerce_seller_listings_pkey ON public.commerce_seller_listings USING btree (id);
CREATE INDEX idx_commerce_listings_seller_status ON public.commerce_seller_listings USING btree (seller_id, listing_status) WHERE (deleted_at IS NULL);
CREATE INDEX idx_commerce_listings_sku_status ON public.commerce_seller_listings USING btree (sku_id, listing_status) WHERE (deleted_at IS NULL);
CREATE UNIQUE INDEX uq_commerce_listings_default_offer_per_sku ON public.commerce_seller_listings USING btree (sku_id) WHERE ((is_default_offer = true) AND (deleted_at IS NULL));
CREATE UNIQUE INDEX uq_commerce_listings_seller_sku_active ON public.commerce_seller_listings USING btree (seller_id, sku_id) WHERE (deleted_at IS NULL);

CREATE TABLE public.commerce_seller_members (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    seller_id uuid NOT NULL,
    user_id uuid NOT NULL,
    member_role text DEFAULT 'OWNER'::text NOT NULL,
    status text DEFAULT 'ACTIVE'::text NOT NULL,
    granted_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT commerce_seller_members_member_role_check CHECK ((member_role = ANY (ARRAY['OWNER'::text, 'MANAGER'::text, 'OPERATIONS'::text]))),
    CONSTRAINT commerce_seller_members_status_check CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'SUSPENDED'::text, 'REVOKED'::text]))),
    CONSTRAINT commerce_seller_members_pkey PRIMARY KEY (id),
    CONSTRAINT uq_commerce_seller_members_seller_user UNIQUE (seller_id, user_id)
);
ALTER TABLE public.commerce_seller_members ADD CONSTRAINT commerce_seller_members_granted_by_fkey FOREIGN KEY (granted_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_seller_members ADD CONSTRAINT commerce_seller_members_seller_id_fkey FOREIGN KEY (seller_id) REFERENCES commerce_sellers(id) ON DELETE CASCADE;
ALTER TABLE public.commerce_seller_members ADD CONSTRAINT commerce_seller_members_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX commerce_seller_members_pkey ON public.commerce_seller_members USING btree (id);
CREATE INDEX idx_commerce_seller_members_user ON public.commerce_seller_members USING btree (user_id, status);
CREATE UNIQUE INDEX uq_commerce_seller_members_seller_user ON public.commerce_seller_members USING btree (seller_id, user_id);

CREATE TABLE public.commerce_sellers (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    seller_code text NOT NULL,
    display_name text NOT NULL,
    seller_type text NOT NULL,
    default_inventory_authority text DEFAULT 'LOCAL'::text NOT NULL,
    default_fulfilment_mode text DEFAULT 'HEALTH_TRIBE'::text NOT NULL,
    status text DEFAULT 'ACTIVE'::text NOT NULL,
    metadata_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    created_by uuid,
    updated_by uuid,
    deleted_by uuid,
    deleted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    approved_application_id uuid,
    approved_at timestamp with time zone,
    delivery_policy_json jsonb,
    CONSTRAINT chk_commerce_sellers_code_format CHECK ((seller_code ~ '^[A-Za-z0-9._-]{2,64}$'::text)),
    CONSTRAINT chk_commerce_sellers_deleted_archived CHECK (((deleted_at IS NULL) OR (status = 'ARCHIVED'::text))),
    CONSTRAINT chk_commerce_sellers_fulfil_mode CHECK ((default_fulfilment_mode = ANY (ARRAY['HEALTH_TRIBE'::text, 'PARTNER'::text]))),
    CONSTRAINT chk_commerce_sellers_inv_auth CHECK ((default_inventory_authority = ANY (ARRAY['LOCAL'::text, 'EXTERNAL_ERP'::text, 'HYBRID'::text]))),
    CONSTRAINT chk_commerce_sellers_metadata_object CHECK ((jsonb_typeof(metadata_json) = 'object'::text)),
    CONSTRAINT chk_commerce_sellers_name_nonblank CHECK (((char_length(btrim(display_name)) >= 1) AND (char_length(btrim(display_name)) <= 160))),
    CONSTRAINT chk_commerce_sellers_status CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'SUSPENDED'::text, 'ARCHIVED'::text]))),
    CONSTRAINT chk_commerce_sellers_type CHECK ((seller_type = ANY (ARRAY['FIRST_PARTY'::text, 'THIRD_PARTY'::text]))),
    CONSTRAINT chk_commerce_sellers_version_pos CHECK ((version >= 1)),
    CONSTRAINT commerce_sellers_pkey PRIMARY KEY (id)
);
ALTER TABLE public.commerce_sellers ADD CONSTRAINT commerce_sellers_approved_application_id_fkey FOREIGN KEY (approved_application_id) REFERENCES seller_registration_applications(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_sellers ADD CONSTRAINT commerce_sellers_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_sellers ADD CONSTRAINT commerce_sellers_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_sellers ADD CONSTRAINT commerce_sellers_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX commerce_sellers_pkey ON public.commerce_sellers USING btree (id);
CREATE INDEX idx_commerce_sellers_status ON public.commerce_sellers USING btree (status, seller_type, display_name) WHERE (deleted_at IS NULL);
CREATE UNIQUE INDEX uq_commerce_sellers_approved_app ON public.commerce_sellers USING btree (approved_application_id) WHERE (approved_application_id IS NOT NULL);
CREATE UNIQUE INDEX uq_commerce_sellers_code_active ON public.commerce_sellers USING btree (lower(seller_code)) WHERE (deleted_at IS NULL);

CREATE TABLE public.commerce_shipments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    order_id uuid NOT NULL,
    seller_id uuid NOT NULL,
    status text DEFAULT 'PAID'::text NOT NULL,
    courier_name text,
    awb_number text,
    tracking_url text,
    packed_at timestamp with time zone,
    shipped_at timestamp with time zone,
    delivered_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_commerce_shipments_status CHECK ((status = ANY (ARRAY['PAID'::text, 'PACKED'::text, 'SHIPPED'::text, 'DELIVERED'::text, 'CANCELLED'::text]))),
    CONSTRAINT commerce_shipments_pkey PRIMARY KEY (id),
    CONSTRAINT uq_commerce_shipments_order_seller UNIQUE (order_id, seller_id)
);
ALTER TABLE public.commerce_shipments ADD CONSTRAINT commerce_shipments_order_id_fkey FOREIGN KEY (order_id) REFERENCES commerce_orders(id) ON DELETE CASCADE;
ALTER TABLE public.commerce_shipments ADD CONSTRAINT commerce_shipments_seller_id_fkey FOREIGN KEY (seller_id) REFERENCES commerce_sellers(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX commerce_shipments_pkey ON public.commerce_shipments USING btree (id);
CREATE INDEX idx_commerce_shipments_order_id ON public.commerce_shipments USING btree (order_id, seller_id);
CREATE INDEX idx_commerce_shipments_seller_status ON public.commerce_shipments USING btree (seller_id, status, created_at DESC);
CREATE UNIQUE INDEX uq_commerce_shipments_order_seller ON public.commerce_shipments USING btree (order_id, seller_id);

CREATE TABLE public.commerce_skus (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    product_id uuid NOT NULL,
    sku_code text NOT NULL,
    barcode text,
    variant_name text,
    variant_attributes_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    weight_grams integer,
    dimensions_json jsonb,
    is_default boolean DEFAULT false NOT NULL,
    status text DEFAULT 'DRAFT'::text NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    created_by uuid,
    updated_by uuid,
    deleted_by uuid,
    deleted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    sku_attributes_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    CONSTRAINT chk_commerce_skus_barcode_nonblank CHECK (((barcode IS NULL) OR ((char_length(btrim(barcode)) >= 2) AND (char_length(btrim(barcode)) <= 64)))),
    CONSTRAINT chk_commerce_skus_code_format CHECK ((sku_code ~ '^[A-Za-z0-9._-]{2,64}$'::text)),
    CONSTRAINT chk_commerce_skus_deleted_archived CHECK (((deleted_at IS NULL) OR (status = 'ARCHIVED'::text))),
    CONSTRAINT chk_commerce_skus_dimensions_object CHECK (((dimensions_json IS NULL) OR (jsonb_typeof(dimensions_json) = 'object'::text))),
    CONSTRAINT chk_commerce_skus_extra_attrs_object CHECK ((jsonb_typeof(sku_attributes_json) = 'object'::text)),
    CONSTRAINT chk_commerce_skus_status CHECK ((status = ANY (ARRAY['DRAFT'::text, 'ACTIVE'::text, 'INACTIVE'::text, 'ARCHIVED'::text]))),
    CONSTRAINT chk_commerce_skus_variant_attrs_object CHECK ((jsonb_typeof(variant_attributes_json) = 'object'::text)),
    CONSTRAINT chk_commerce_skus_version_pos CHECK ((version >= 1)),
    CONSTRAINT chk_commerce_skus_weight_pos CHECK (((weight_grams IS NULL) OR (weight_grams > 0))),
    CONSTRAINT commerce_skus_pkey PRIMARY KEY (id)
);
ALTER TABLE public.commerce_skus ADD CONSTRAINT commerce_skus_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_skus ADD CONSTRAINT commerce_skus_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.commerce_skus ADD CONSTRAINT commerce_skus_product_id_fkey FOREIGN KEY (product_id) REFERENCES commerce_products(id) ON DELETE RESTRICT;
ALTER TABLE public.commerce_skus ADD CONSTRAINT commerce_skus_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX commerce_skus_pkey ON public.commerce_skus USING btree (id);
CREATE INDEX idx_commerce_skus_product_status ON public.commerce_skus USING btree (product_id, status, created_at) WHERE (deleted_at IS NULL);
CREATE UNIQUE INDEX uq_commerce_skus_barcode_active ON public.commerce_skus USING btree (lower(barcode)) WHERE ((deleted_at IS NULL) AND (barcode IS NOT NULL));
CREATE UNIQUE INDEX uq_commerce_skus_code_active ON public.commerce_skus USING btree (lower(sku_code)) WHERE (deleted_at IS NULL);
CREATE UNIQUE INDEX uq_commerce_skus_default_per_product ON public.commerce_skus USING btree (product_id) WHERE ((is_default = true) AND (deleted_at IS NULL));
CREATE UNIQUE INDEX uq_commerce_skus_variant_combo ON public.commerce_skus USING btree (product_id, variant_attributes_json) WHERE (deleted_at IS NULL);

CREATE TABLE public.commerce_user_addresses (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    full_name text NOT NULL,
    mobile text NOT NULL,
    address_line text NOT NULL,
    house text DEFAULT ''::text NOT NULL,
    street text DEFAULT ''::text NOT NULL,
    landmark text DEFAULT ''::text NOT NULL,
    locality text DEFAULT ''::text NOT NULL,
    city text NOT NULL,
    state text NOT NULL,
    pin_code text NOT NULL,
    latitude double precision,
    longitude double precision,
    address_type text DEFAULT 'HOME'::text NOT NULL,
    is_default boolean DEFAULT false NOT NULL,
    is_selected boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    deleted_at timestamp with time zone,
    CONSTRAINT commerce_user_addresses_address_type_check CHECK ((address_type = ANY (ARRAY['HOME'::text, 'OFFICE'::text]))),
    CONSTRAINT commerce_user_addresses_pkey PRIMARY KEY (id)
);
CREATE UNIQUE INDEX commerce_user_addresses_pkey ON public.commerce_user_addresses USING btree (id);
CREATE INDEX idx_commerce_user_addresses_user_active ON public.commerce_user_addresses USING btree (user_id, updated_at DESC) WHERE (deleted_at IS NULL);
CREATE UNIQUE INDEX ux_commerce_user_addresses_user_default ON public.commerce_user_addresses USING btree (user_id) WHERE ((is_default = true) AND (deleted_at IS NULL));
CREATE UNIQUE INDEX ux_commerce_user_addresses_user_selected ON public.commerce_user_addresses USING btree (user_id) WHERE ((is_selected = true) AND (deleted_at IS NULL));

CREATE TABLE public.consultation_requests (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    program_id uuid,
    full_name text NOT NULL,
    email text NOT NULL,
    phone text,
    message text,
    status text DEFAULT 'new'::text NOT NULL,
    user_id uuid,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT consultation_requests_pkey PRIMARY KEY (id)
);
ALTER TABLE public.consultation_requests ADD CONSTRAINT consultation_requests_program_id_fkey FOREIGN KEY (program_id) REFERENCES programs(id);
CREATE UNIQUE INDEX consultation_requests_pkey ON public.consultation_requests USING btree (id);
CREATE INDEX idx_consultation_requests_created_at ON public.consultation_requests USING btree (created_at);
CREATE INDEX idx_consultation_requests_status ON public.consultation_requests USING btree (status);
CREATE INDEX idx_consultation_requests_user_id ON public.consultation_requests USING btree (user_id);

CREATE TABLE public.currency_configuration_audit_log (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    currency_config_id uuid,
    actor_user_id uuid NOT NULL,
    action text NOT NULL,
    previous_silver_per_gold integer,
    new_silver_per_gold integer NOT NULL,
    reason text NOT NULL,
    details jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    previous_paise_per_gold bigint,
    new_paise_per_gold bigint,
    CONSTRAINT currency_configuration_audit_log_pkey PRIMARY KEY (id)
);
ALTER TABLE public.currency_configuration_audit_log ADD CONSTRAINT currency_configuration_audit_log_currency_config_id_fkey FOREIGN KEY (currency_config_id) REFERENCES currency_configurations(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX currency_configuration_audit_log_pkey ON public.currency_configuration_audit_log USING btree (id);
CREATE INDEX idx_currency_audit_created ON public.currency_configuration_audit_log USING btree (created_at DESC);

CREATE TABLE public.currency_configurations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    version_number integer NOT NULL,
    silver_per_gold integer NOT NULL,
    effective_from timestamp with time zone DEFAULT now() NOT NULL,
    effective_until timestamp with time zone,
    is_active boolean DEFAULT false NOT NULL,
    reason text,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    status text DEFAULT 'HISTORICAL'::text NOT NULL,
    paise_per_gold bigint DEFAULT 100 NOT NULL,
    CONSTRAINT chk_currency_configurations_paise_per_gold_pos CHECK ((paise_per_gold >= 1)),
    CONSTRAINT chk_currency_configurations_status CHECK ((status = ANY (ARRAY['EFFECTIVE'::text, 'SCHEDULED'::text, 'HISTORICAL'::text, 'CANCELLED'::text]))),
    CONSTRAINT currency_configurations_silver_per_gold_check CHECK ((silver_per_gold >= 1)),
    CONSTRAINT currency_configurations_version_number_check CHECK ((version_number >= 1)),
    CONSTRAINT currency_configurations_pkey PRIMARY KEY (id),
    CONSTRAINT currency_configurations_version_number_key UNIQUE (version_number),
    CONSTRAINT uq_currency_configurations_version_snapshot UNIQUE (version_number, silver_per_gold, paise_per_gold)
);
CREATE UNIQUE INDEX currency_configurations_pkey ON public.currency_configurations USING btree (id);
CREATE UNIQUE INDEX currency_configurations_version_number_key ON public.currency_configurations USING btree (version_number);
CREATE UNIQUE INDEX idx_currency_config_effective_from_active ON public.currency_configurations USING btree (effective_from) WHERE (status = ANY (ARRAY['EFFECTIVE'::text, 'SCHEDULED'::text]));
CREATE UNIQUE INDEX idx_currency_config_single_active ON public.currency_configurations USING btree (is_active) WHERE (is_active = true);
CREATE UNIQUE INDEX uq_currency_configurations_version_snapshot ON public.currency_configurations USING btree (version_number, silver_per_gold, paise_per_gold);

CREATE TABLE public.discount_codes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    code text NOT NULL,
    discount_type text DEFAULT 'percent'::text NOT NULL,
    discount_value numeric DEFAULT 0 NOT NULL,
    scope text DEFAULT 'global'::text NOT NULL,
    program_id uuid,
    user_id uuid,
    max_uses integer,
    used_count integer DEFAULT 0 NOT NULL,
    valid_from timestamp with time zone,
    valid_until timestamp with time zone,
    is_active boolean DEFAULT true NOT NULL,
    created_by uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT discount_codes_pkey PRIMARY KEY (id),
    CONSTRAINT discount_codes_code_unique UNIQUE (code)
);
ALTER TABLE public.discount_codes ADD CONSTRAINT discount_codes_program_id_fkey FOREIGN KEY (program_id) REFERENCES programs(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX discount_codes_code_unique ON public.discount_codes USING btree (code);
CREATE UNIQUE INDEX discount_codes_pkey ON public.discount_codes USING btree (id);
CREATE INDEX idx_discount_codes_created_at ON public.discount_codes USING btree (created_at);
CREATE INDEX idx_discount_codes_user_id ON public.discount_codes USING btree (user_id);

CREATE TABLE public.discover_offers (
    id text NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    title text NOT NULL,
    subtitle text DEFAULT ''::text NOT NULL,
    brand text DEFAULT 'HealthTribe'::text NOT NULL,
    product_image_url text DEFAULT ''::text NOT NULL,
    gallery_images jsonb DEFAULT '[]'::jsonb NOT NULL,
    currency_symbol text DEFAULT '₹'::text NOT NULL,
    offer_price numeric(12,2) DEFAULT 0 NOT NULL,
    original_price numeric(12,2) DEFAULT 0 NOT NULL,
    discount_label text DEFAULT ''::text NOT NULL,
    gold_coins integer DEFAULT 200 NOT NULL,
    silver_coins integer DEFAULT 0 NOT NULL,
    is_coin_redeemable boolean DEFAULT true NOT NULL,
    allowed_coin_type text DEFAULT 'BOTH'::text NOT NULL,
    max_coin_discount_bps integer DEFAULT 2000 NOT NULL,
    member_badge text DEFAULT 'Fit+'::text NOT NULL,
    rating numeric(3,2) DEFAULT 4.5 NOT NULL,
    rating_count integer DEFAULT 0 NOT NULL,
    default_qty integer DEFAULT 1 NOT NULL,
    max_qty integer DEFAULT 5 NOT NULL,
    qty_options jsonb DEFAULT '[]'::jsonb NOT NULL,
    action_type text DEFAULT 'detail_page'::text NOT NULL,
    action_url text DEFAULT ''::text NOT NULL,
    cta_text text DEFAULT 'Add to cart'::text NOT NULL,
    details jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    linked_product_ids jsonb DEFAULT '[]'::jsonb NOT NULL,
    card_image_key text,
    starts_at timestamp with time zone,
    ends_at timestamp with time zone,
    CONSTRAINT chk_discover_offers_linked_products_array CHECK ((jsonb_typeof(linked_product_ids) = 'array'::text)),
    CONSTRAINT chk_discover_offers_schedule_order CHECK (((starts_at IS NULL) OR (ends_at IS NULL) OR (ends_at > starts_at))),
    CONSTRAINT discover_offers_pkey PRIMARY KEY (id)
);
CREATE UNIQUE INDEX discover_offers_pkey ON public.discover_offers USING btree (id);
CREATE INDEX idx_discover_offers_active_schedule ON public.discover_offers USING btree (is_active, sort_order, created_at DESC);

CREATE TABLE public.discovery_filter_audit_log (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    filter_id uuid NOT NULL,
    actor_user_id uuid,
    action text NOT NULL,
    old_values jsonb,
    new_values jsonb,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_discovery_audit_action CHECK ((action = ANY (ARRAY['CREATE'::text, 'UPDATE'::text, 'ACTIVATE'::text, 'DEACTIVATE'::text, 'REORDER'::text, 'SOFT_DELETE'::text, 'ITEM_ADD'::text, 'ITEM_UPDATE'::text, 'ITEM_REMOVE'::text, 'SEED'::text]))),
    CONSTRAINT chk_discovery_audit_new_no_pii CHECK (((new_values IS NULL) OR (NOT (new_values ?| ARRAY['email'::text, 'mobile_no'::text, 'phone'::text, 'full_name'::text, 'ip_address'::text, 'user_agent'::text])))),
    CONSTRAINT chk_discovery_audit_new_object CHECK (((new_values IS NULL) OR (jsonb_typeof(new_values) = 'object'::text))),
    CONSTRAINT chk_discovery_audit_old_no_pii CHECK (((old_values IS NULL) OR (NOT (old_values ?| ARRAY['email'::text, 'mobile_no'::text, 'phone'::text, 'full_name'::text, 'ip_address'::text, 'user_agent'::text])))),
    CONSTRAINT chk_discovery_audit_old_object CHECK (((old_values IS NULL) OR (jsonb_typeof(old_values) = 'object'::text))),
    CONSTRAINT discovery_filter_audit_log_pkey PRIMARY KEY (id)
);
ALTER TABLE public.discovery_filter_audit_log ADD CONSTRAINT discovery_filter_audit_log_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.discovery_filter_audit_log ADD CONSTRAINT discovery_filter_audit_log_filter_id_fkey FOREIGN KEY (filter_id) REFERENCES discovery_filters(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX discovery_filter_audit_log_pkey ON public.discovery_filter_audit_log USING btree (id);
CREATE INDEX idx_discovery_audit_actor ON public.discovery_filter_audit_log USING btree (actor_user_id) WHERE (actor_user_id IS NOT NULL);
CREATE INDEX idx_discovery_audit_created ON public.discovery_filter_audit_log USING btree (created_at DESC, id DESC);
CREATE INDEX idx_discovery_audit_filter_created ON public.discovery_filter_audit_log USING btree (filter_id, created_at DESC, id DESC);

CREATE TABLE public.discovery_filter_items (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    filter_id uuid NOT NULL,
    entity_type text NOT NULL,
    entity_id uuid NOT NULL,
    profile_id uuid,
    story_id uuid,
    challenge_id uuid,
    item_action text NOT NULL,
    pin_order integer,
    added_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_discovery_filter_items_action CHECK ((item_action = ANY (ARRAY['INCLUDE'::text, 'EXCLUDE'::text, 'PIN'::text]))),
    CONSTRAINT chk_discovery_filter_items_entity_type CHECK ((entity_type = ANY (ARRAY['PROFILE'::text, 'STORY'::text, 'CHALLENGE'::text]))),
    CONSTRAINT chk_discovery_filter_items_pin_order CHECK ((((item_action = 'PIN'::text) AND (pin_order IS NOT NULL) AND (pin_order >= 0)) OR ((item_action <> 'PIN'::text) AND (pin_order IS NULL)))),
    CONSTRAINT chk_discovery_filter_items_typed_fk CHECK ((((entity_type = 'PROFILE'::text) AND (profile_id IS NOT NULL) AND (profile_id = entity_id) AND (story_id IS NULL) AND (challenge_id IS NULL)) OR ((entity_type = 'STORY'::text) AND (story_id IS NOT NULL) AND (story_id = entity_id) AND (profile_id IS NULL) AND (challenge_id IS NULL)) OR ((entity_type = 'CHALLENGE'::text) AND (challenge_id IS NOT NULL) AND (challenge_id = entity_id) AND (profile_id IS NULL) AND (story_id IS NULL)))),
    CONSTRAINT discovery_filter_items_pkey PRIMARY KEY (id),
    CONSTRAINT uq_discovery_filter_items_filter_entity UNIQUE (filter_id, entity_type, entity_id)
);
ALTER TABLE public.discovery_filter_items ADD CONSTRAINT discovery_filter_items_added_by_fkey FOREIGN KEY (added_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.discovery_filter_items ADD CONSTRAINT discovery_filter_items_challenge_id_fkey FOREIGN KEY (challenge_id) REFERENCES challenges(id) ON DELETE CASCADE;
ALTER TABLE public.discovery_filter_items ADD CONSTRAINT discovery_filter_items_profile_id_fkey FOREIGN KEY (profile_id) REFERENCES profiles(id) ON DELETE CASCADE;
ALTER TABLE public.discovery_filter_items ADD CONSTRAINT discovery_filter_items_story_id_fkey FOREIGN KEY (story_id) REFERENCES stories(id) ON DELETE CASCADE;
ALTER TABLE public.discovery_filter_items ADD CONSTRAINT fk_discovery_filter_items_filter_type FOREIGN KEY (filter_id, entity_type) REFERENCES discovery_filters(id, content_type) ON DELETE CASCADE;
CREATE UNIQUE INDEX discovery_filter_items_pkey ON public.discovery_filter_items USING btree (id);
CREATE INDEX idx_discovery_filter_items_added_by ON public.discovery_filter_items USING btree (added_by) WHERE (added_by IS NOT NULL);
CREATE INDEX idx_discovery_filter_items_challenge_id ON public.discovery_filter_items USING btree (challenge_id) WHERE (challenge_id IS NOT NULL);
CREATE INDEX idx_discovery_filter_items_lookup ON public.discovery_filter_items USING btree (filter_id, item_action, pin_order, entity_id);
CREATE INDEX idx_discovery_filter_items_profile_id ON public.discovery_filter_items USING btree (profile_id) WHERE (profile_id IS NOT NULL);
CREATE INDEX idx_discovery_filter_items_story_id ON public.discovery_filter_items USING btree (story_id) WHERE (story_id IS NOT NULL);
CREATE UNIQUE INDEX uq_discovery_filter_items_filter_entity ON public.discovery_filter_items USING btree (filter_id, entity_type, entity_id);
CREATE UNIQUE INDEX uq_discovery_filter_items_pin_order ON public.discovery_filter_items USING btree (filter_id, pin_order) WHERE (item_action = 'PIN'::text);

CREATE TABLE public.discovery_filters (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    seed_key text,
    name text NOT NULL,
    description text,
    content_type text NOT NULL,
    selection_mode text NOT NULL,
    rules_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    sort_config jsonb DEFAULT '{}'::jsonb NOT NULL,
    display_order integer DEFAULT 0 NOT NULL,
    is_active boolean DEFAULT false NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    created_by uuid,
    updated_by uuid,
    deleted_by uuid,
    deleted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_discovery_filters_content_type CHECK ((content_type = ANY (ARRAY['PROFILE'::text, 'STORY'::text, 'CHALLENGE'::text]))),
    CONSTRAINT chk_discovery_filters_deleted_inactive CHECK (((deleted_at IS NULL) OR (is_active = false))),
    CONSTRAINT chk_discovery_filters_display_order_nonneg CHECK ((display_order >= 0)),
    CONSTRAINT chk_discovery_filters_manual_empty_rules CHECK (((selection_mode <> 'MANUAL'::text) OR (rules_json = '{}'::jsonb))),
    CONSTRAINT chk_discovery_filters_name_nonblank CHECK (((char_length(btrim(name)) >= 1) AND (char_length(btrim(name)) <= 80))),
    CONSTRAINT chk_discovery_filters_rules_object CHECK ((jsonb_typeof(rules_json) = 'object'::text)),
    CONSTRAINT chk_discovery_filters_seed_key_format CHECK (((seed_key IS NULL) OR (seed_key ~ '^[a-z0-9_]{2,50}$'::text))),
    CONSTRAINT chk_discovery_filters_selection_mode CHECK ((selection_mode = ANY (ARRAY['MANUAL'::text, 'AUTOMATIC'::text, 'HYBRID'::text]))),
    CONSTRAINT chk_discovery_filters_sort_object CHECK ((jsonb_typeof(sort_config) = 'object'::text)),
    CONSTRAINT chk_discovery_filters_version_pos CHECK ((version >= 1)),
    CONSTRAINT discovery_filters_pkey PRIMARY KEY (id),
    CONSTRAINT uq_discovery_filters_id_type UNIQUE (id, content_type)
);
ALTER TABLE public.discovery_filters ADD CONSTRAINT discovery_filters_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.discovery_filters ADD CONSTRAINT discovery_filters_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.discovery_filters ADD CONSTRAINT discovery_filters_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX discovery_filters_pkey ON public.discovery_filters USING btree (id);
CREATE INDEX idx_discovery_filters_admin_list ON public.discovery_filters USING btree (display_order, id) WHERE (deleted_at IS NULL);
CREATE INDEX idx_discovery_filters_created_by ON public.discovery_filters USING btree (created_by) WHERE (created_by IS NOT NULL);
CREATE INDEX idx_discovery_filters_deleted_by ON public.discovery_filters USING btree (deleted_by) WHERE (deleted_by IS NOT NULL);
CREATE INDEX idx_discovery_filters_updated_by ON public.discovery_filters USING btree (updated_by) WHERE (updated_by IS NOT NULL);
CREATE INDEX idx_discovery_filters_visible_tabs ON public.discovery_filters USING btree (display_order, id) WHERE ((deleted_at IS NULL) AND (is_active = true));
CREATE UNIQUE INDEX uq_discovery_filters_active_name ON public.discovery_filters USING btree (lower(btrim(name))) WHERE (deleted_at IS NULL);
CREATE UNIQUE INDEX uq_discovery_filters_id_type ON public.discovery_filters USING btree (id, content_type);
CREATE UNIQUE INDEX uq_discovery_filters_seed_key ON public.discovery_filters USING btree (seed_key) WHERE (seed_key IS NOT NULL);

CREATE TABLE public.disease_profiles (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    time_range text DEFAULT '30d'::text NOT NULL,
    diagnosed_conditions jsonb DEFAULT '[]'::jsonb NOT NULL,
    nutrition_deficiencies jsonb DEFAULT '[]'::jsonb NOT NULL,
    risk_factors jsonb DEFAULT '[]'::jsonb NOT NULL,
    summary text,
    reports_analyzed integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    processed_insight_ids jsonb DEFAULT '[]'::jsonb NOT NULL,
    processed_vital_hash text,
    CONSTRAINT disease_profiles_pkey PRIMARY KEY (id)
);
CREATE UNIQUE INDEX disease_profiles_pkey ON public.disease_profiles USING btree (id);
CREATE INDEX idx_disease_profiles_created_at ON public.disease_profiles USING btree (created_at);
CREATE INDEX idx_disease_profiles_user_id ON public.disease_profiles USING btree (user_id);

CREATE TABLE public.document_sharing (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    document_id uuid NOT NULL,
    expert_id uuid NOT NULL,
    shared_by_user_id uuid NOT NULL,
    shared_at timestamp with time zone DEFAULT now() NOT NULL,
    revoked_at timestamp with time zone,
    CONSTRAINT document_sharing_pkey PRIMARY KEY (id)
);
ALTER TABLE public.document_sharing ADD CONSTRAINT document_sharing_document_id_fkey FOREIGN KEY (document_id) REFERENCES user_documents(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX document_sharing_pkey ON public.document_sharing USING btree (id);
CREATE INDEX idx_document_sharing_user ON public.document_sharing USING btree (shared_by_user_id);
CREATE TRIGGER trg_document_sharing_audit AFTER INSERT OR UPDATE ON public.document_sharing FOR EACH ROW EXECUTE FUNCTION log_document_sharing_change();

CREATE TABLE public.error_pages (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title varchar(255),
    message text NOT NULL,
    image_url text NOT NULL,
    action_label varchar(80) DEFAULT 'Retry'::character varying,
    is_active boolean DEFAULT true,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    CONSTRAINT error_pages_pkey PRIMARY KEY (id)
);
CREATE UNIQUE INDEX error_pages_pkey ON public.error_pages USING btree (id);
CREATE INDEX idx_error_pages_active ON public.error_pages USING btree (is_active);
CREATE INDEX idx_error_pages_created ON public.error_pages USING btree (created_at DESC);

CREATE TABLE public.event_rsvps (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    event_slug text NOT NULL,
    name text NOT NULL,
    mobile text NOT NULL,
    flat_no text NOT NULL,
    members jsonb DEFAULT '[]'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    user_agent text,
    ip_address text,
    CONSTRAINT event_rsvps_pkey PRIMARY KEY (id)
);
CREATE UNIQUE INDEX event_rsvps_pkey ON public.event_rsvps USING btree (id);
CREATE INDEX idx_event_rsvps_created ON public.event_rsvps USING btree (created_at DESC);
CREATE INDEX idx_event_rsvps_created_at ON public.event_rsvps USING btree (created_at);
CREATE INDEX idx_event_rsvps_slug ON public.event_rsvps USING btree (event_slug);
CREATE INDEX idx_event_rsvps_slug_created ON public.event_rsvps USING btree (event_slug, created_at DESC);

CREATE TABLE public.expert_availability (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    expert_id uuid NOT NULL,
    day_of_week smallint,
    start_time time without time zone NOT NULL,
    end_time time without time zone NOT NULL,
    is_recurring boolean DEFAULT true NOT NULL,
    specific_date date,
    is_blocked boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT expert_availability_day_of_week_check CHECK (((day_of_week >= 0) AND (day_of_week <= 6))),
    CONSTRAINT expert_availability_pkey PRIMARY KEY (id)
);
ALTER TABLE public.expert_availability ADD CONSTRAINT expert_availability_expert_id_fkey FOREIGN KEY (expert_id) REFERENCES expert_profiles(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX expert_availability_pkey ON public.expert_availability USING btree (id);
CREATE INDEX idx_expert_availability_created_at ON public.expert_availability USING btree (created_at);

CREATE TABLE public.expert_categories (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    icon text DEFAULT 'user'::text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT expert_categories_pkey PRIMARY KEY (id),
    CONSTRAINT expert_categories_name_key UNIQUE (name)
);
CREATE UNIQUE INDEX expert_categories_name_key ON public.expert_categories USING btree (name);
CREATE UNIQUE INDEX expert_categories_pkey ON public.expert_categories USING btree (id);
CREATE INDEX idx_expert_categories_created_at ON public.expert_categories USING btree (created_at);

CREATE TABLE public.expert_data_permissions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    expert_id uuid NOT NULL,
    data_field text NOT NULL,
    can_view boolean DEFAULT false NOT NULL,
    CONSTRAINT expert_data_permissions_pkey PRIMARY KEY (id),
    CONSTRAINT expert_data_permissions_expert_id_data_field_key UNIQUE (expert_id, data_field)
);
ALTER TABLE public.expert_data_permissions ADD CONSTRAINT expert_data_permissions_expert_id_fkey FOREIGN KEY (expert_id) REFERENCES expert_profiles(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX expert_data_permissions_expert_id_data_field_key ON public.expert_data_permissions USING btree (expert_id, data_field);
CREATE UNIQUE INDEX expert_data_permissions_pkey ON public.expert_data_permissions USING btree (id);
CREATE INDEX idx_expert_data_permissions_expert ON public.expert_data_permissions USING btree (expert_id);

CREATE TABLE public.expert_profiles (
    id uuid NOT NULL,
    category_id uuid NOT NULL,
    bio text,
    certifications jsonb DEFAULT '[]'::jsonb,
    specializations jsonb DEFAULT '[]'::jsonb,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    medical_titles jsonb DEFAULT '[]'::jsonb,
    registration_number text,
    CONSTRAINT expert_profiles_pkey PRIMARY KEY (id)
);
ALTER TABLE public.expert_profiles ADD CONSTRAINT expert_profiles_category_id_fkey FOREIGN KEY (category_id) REFERENCES expert_categories(id);
CREATE UNIQUE INDEX expert_profiles_pkey ON public.expert_profiles USING btree (id);
CREATE INDEX idx_expert_profiles_category ON public.expert_profiles USING btree (category_id);
CREATE INDEX idx_expert_profiles_created_at ON public.expert_profiles USING btree (created_at);

CREATE TABLE public.food_items_cache (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    calories double precision DEFAULT 0,
    protein double precision DEFAULT 0,
    carbs double precision DEFAULT 0,
    fat double precision DEFAULT 0,
    fiber double precision DEFAULT 0,
    icon text,
    serving_description text,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT food_items_cache_pkey PRIMARY KEY (id),
    CONSTRAINT food_items_cache_name_key UNIQUE (name)
);
CREATE UNIQUE INDEX food_items_cache_name_key ON public.food_items_cache USING btree (name);
CREATE UNIQUE INDEX food_items_cache_pkey ON public.food_items_cache USING btree (id);
CREATE INDEX idx_food_items_cache_created_at ON public.food_items_cache USING btree (created_at);

CREATE TABLE public.food_recommendations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    insight_id uuid,
    category text DEFAULT 'recommended'::text NOT NULL,
    food_name text NOT NULL,
    reason text,
    severity text DEFAULT 'info'::text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    emoji text DEFAULT '???'::text,
    image_url text,
    CONSTRAINT food_recommendations_pkey PRIMARY KEY (id)
);
ALTER TABLE public.food_recommendations ADD CONSTRAINT food_recommendations_insight_id_fkey FOREIGN KEY (insight_id) REFERENCES health_insights(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX food_recommendations_pkey ON public.food_recommendations USING btree (id);
CREATE INDEX idx_food_recommendations_created_at ON public.food_recommendations USING btree (created_at);
CREATE INDEX idx_food_recommendations_user_id ON public.food_recommendations USING btree (user_id);

CREATE TABLE public.health_comments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    expert_id uuid,
    author_id uuid NOT NULL,
    content text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    vital_id uuid,
    CONSTRAINT health_comments_pkey PRIMARY KEY (id)
);
ALTER TABLE public.health_comments ADD CONSTRAINT health_comments_vital_id_fkey FOREIGN KEY (vital_id) REFERENCES user_vitals(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX health_comments_pkey ON public.health_comments USING btree (id);
CREATE INDEX idx_health_comments_created_at ON public.health_comments USING btree (created_at);
CREATE INDEX idx_health_comments_user_id ON public.health_comments USING btree (user_id);
CREATE INDEX idx_health_comments_vital_id ON public.health_comments USING btree (vital_id) WHERE (vital_id IS NOT NULL);

CREATE TABLE public.health_insights (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    document_id uuid,
    summary text,
    other_findings jsonb DEFAULT '[]'::jsonb,
    report_date date,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    label text,
    CONSTRAINT health_insights_pkey PRIMARY KEY (id)
);
ALTER TABLE public.health_insights ADD CONSTRAINT health_insights_document_id_fkey FOREIGN KEY (document_id) REFERENCES user_documents(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX health_insights_pkey ON public.health_insights USING btree (id);
CREATE INDEX idx_health_insights_created_at ON public.health_insights USING btree (created_at);
CREATE INDEX idx_health_insights_user_id ON public.health_insights USING btree (user_id);

CREATE TABLE public.ht_moderation_schema_versions (
    version text NOT NULL,
    checksum_hint text NOT NULL,
    applied_at timestamp with time zone DEFAULT transaction_timestamp() NOT NULL,
    applied_by name DEFAULT CURRENT_USER NOT NULL,
    CONSTRAINT ht_moderation_schema_versions_pkey PRIMARY KEY (version)
);
CREATE UNIQUE INDEX ht_moderation_schema_versions_pkey ON public.ht_moderation_schema_versions USING btree (version);

CREATE TABLE public.invitations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    email text NOT NULL,
    mobile_no text,
    role app_role DEFAULT 'user'::app_role NOT NULL,
    invited_by uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT valid_role CHECK ((role = ANY (ARRAY['user'::app_role, 'admin'::app_role]))),
    CONSTRAINT invitations_pkey PRIMARY KEY (id)
);
CREATE INDEX idx_invitations_created_at ON public.invitations USING btree (created_at);
CREATE UNIQUE INDEX invitations_pkey ON public.invitations USING btree (id);

CREATE TABLE public.job_applications (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    job_posting_id uuid NOT NULL,
    applicant_name text NOT NULL,
    email text NOT NULL,
    contact_number text,
    address text,
    education jsonb DEFAULT '[]'::jsonb,
    job_location text,
    experience text,
    skills text,
    projects text,
    certifications text,
    cv_url text,
    why_apply text,
    status text DEFAULT 'submitted'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT job_applications_status_check CHECK ((status = ANY (ARRAY['submitted'::text, 'reviewed'::text, 'shortlisted'::text, 'rejected'::text]))),
    CONSTRAINT job_applications_pkey PRIMARY KEY (id)
);
ALTER TABLE public.job_applications ADD CONSTRAINT job_applications_job_posting_id_fkey FOREIGN KEY (job_posting_id) REFERENCES job_postings(id) ON DELETE CASCADE;
CREATE INDEX idx_job_applications_created_at ON public.job_applications USING btree (created_at);
CREATE INDEX idx_job_applications_posting ON public.job_applications USING btree (job_posting_id);
CREATE INDEX idx_job_applications_status ON public.job_applications USING btree (status);
CREATE UNIQUE INDEX job_applications_pkey ON public.job_applications USING btree (id);

CREATE TABLE public.job_postings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title text NOT NULL,
    job_description text,
    requirements text,
    job_location text,
    experience text,
    skills text,
    is_published boolean DEFAULT false NOT NULL,
    enabled_fields jsonb DEFAULT '["applicant_name", "email", "contact_number", "address", "education", "job_description", "requirements", "experience", "skills", "projects", "certifications", "cv", "why_apply"]'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    number_of_openings integer DEFAULT 1,
    opening_type text DEFAULT 'full_time'::text NOT NULL,
    intern_type text,
    intern_duration text,
    social_links jsonb DEFAULT '[]'::jsonb,
    CONSTRAINT job_postings_pkey PRIMARY KEY (id)
);
CREATE INDEX idx_job_postings_created_at ON public.job_postings USING btree (created_at);
CREATE UNIQUE INDEX job_postings_pkey ON public.job_postings USING btree (id);

CREATE TABLE public.lead_activities (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    lead_id uuid NOT NULL,
    action text NOT NULL,
    detail text,
    performed_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT lead_activities_pkey PRIMARY KEY (id)
);
ALTER TABLE public.lead_activities ADD CONSTRAINT lead_activities_lead_id_fkey FOREIGN KEY (lead_id) REFERENCES leads(id) ON DELETE CASCADE;
CREATE INDEX idx_lead_activities_created_at ON public.lead_activities USING btree (created_at);
CREATE UNIQUE INDEX lead_activities_pkey ON public.lead_activities USING btree (id);

CREATE TABLE public.lead_notes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    lead_id uuid NOT NULL,
    author_id uuid NOT NULL,
    content text NOT NULL,
    note_type text DEFAULT 'general'::text,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT lead_notes_pkey PRIMARY KEY (id)
);
ALTER TABLE public.lead_notes ADD CONSTRAINT lead_notes_lead_id_fkey FOREIGN KEY (lead_id) REFERENCES leads(id) ON DELETE CASCADE;
CREATE INDEX idx_lead_notes_created_at ON public.lead_notes USING btree (created_at);
CREATE UNIQUE INDEX lead_notes_pkey ON public.lead_notes USING btree (id);

CREATE TABLE public.leaderboard_definitions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    code text NOT NULL,
    name text NOT NULL,
    description text,
    scope text NOT NULL,
    challenge_id uuid,
    config_version_id uuid,
    metric_type text NOT NULL,
    source_type text,
    period_type text NOT NULL,
    sort_order text DEFAULT 'DESC'::text NOT NULL,
    tie_breaker text DEFAULT 'EARLIEST_ACHIEVED'::text NOT NULL,
    normalization_policy text DEFAULT 'NONE'::text NOT NULL,
    eligibility_rules jsonb DEFAULT '{}'::jsonb NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    is_visible boolean DEFAULT true NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT leaderboard_definitions_metric_type_check CHECK ((metric_type = ANY (ARRAY['STEPS'::text, 'NUTRITION'::text, 'WORKOUTS'::text, 'COMPLETED_ACTIVITIES'::text, 'COMPLETED_CHALLENGES'::text, 'ACTUAL_STREAK'::text, 'PROTECTED_STREAK'::text, 'XP'::text, 'CUSTOM_ACTIVITY'::text]))),
    CONSTRAINT leaderboard_definitions_normalization_policy_check CHECK ((normalization_policy = ANY (ARRAY['NONE'::text, 'PERCENT_OF_TARGET'::text]))),
    CONSTRAINT leaderboard_definitions_period_type_check CHECK ((period_type = ANY (ARRAY['DAILY'::text, 'WEEKLY'::text, 'MONTHLY'::text, 'LIFETIME'::text, 'CHALLENGE_WINDOW'::text]))),
    CONSTRAINT leaderboard_definitions_scope_check CHECK ((scope = ANY (ARRAY['PLATFORM'::text, 'CHALLENGE'::text]))),
    CONSTRAINT leaderboard_definitions_sort_order_check CHECK ((sort_order = ANY (ARRAY['DESC'::text, 'ASC'::text]))),
    CONSTRAINT leaderboard_definitions_tie_breaker_check CHECK ((tie_breaker = ANY (ARRAY['EARLIEST_ACHIEVED'::text, 'COMPLETED_CHALLENGES'::text, 'XP'::text, 'USER_ID'::text]))),
    CONSTRAINT leaderboard_definitions_pkey PRIMARY KEY (id),
    CONSTRAINT leaderboard_definitions_code_key UNIQUE (code)
);
ALTER TABLE public.leaderboard_definitions ADD CONSTRAINT leaderboard_definitions_challenge_id_fkey FOREIGN KEY (challenge_id) REFERENCES challenges(id) ON DELETE CASCADE;
ALTER TABLE public.leaderboard_definitions ADD CONSTRAINT leaderboard_definitions_config_version_id_fkey FOREIGN KEY (config_version_id) REFERENCES challenge_config_versions(id) ON DELETE SET NULL;
CREATE INDEX idx_leaderboard_defs_challenge ON public.leaderboard_definitions USING btree (challenge_id) WHERE (challenge_id IS NOT NULL);
CREATE INDEX idx_leaderboard_defs_scope_active ON public.leaderboard_definitions USING btree (scope, is_active, is_visible);
CREATE UNIQUE INDEX leaderboard_definitions_code_key ON public.leaderboard_definitions USING btree (code);
CREATE UNIQUE INDEX leaderboard_definitions_pkey ON public.leaderboard_definitions USING btree (id);

CREATE TABLE public.leads (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    full_name text,
    email text,
    phone text,
    source text DEFAULT 'website'::text,
    program_id uuid,
    user_id uuid,
    survey_responses jsonb DEFAULT '[]'::jsonb,
    survey_completed boolean DEFAULT false,
    stage text DEFAULT 'new_lead'::text NOT NULL,
    assigned_to uuid,
    interview_scheduled_at timestamp with time zone,
    key_findings text,
    conversation_summary text,
    is_probable_lead boolean,
    lost_reason text,
    what_would_convert text,
    phone_verified boolean DEFAULT false,
    CONSTRAINT leads_pkey PRIMARY KEY (id)
);
ALTER TABLE public.leads ADD CONSTRAINT leads_program_id_fkey FOREIGN KEY (program_id) REFERENCES programs(id) ON DELETE SET NULL;
CREATE INDEX idx_leads_created_at ON public.leads USING btree (created_at);
CREATE INDEX idx_leads_user_id ON public.leads USING btree (user_id);
CREATE UNIQUE INDEX leads_pkey ON public.leads USING btree (id);

CREATE TABLE public.mandatory_data_flags (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    category_id uuid NOT NULL,
    data_field text NOT NULL,
    is_required boolean DEFAULT true NOT NULL,
    CONSTRAINT mandatory_data_flags_pkey PRIMARY KEY (id),
    CONSTRAINT mandatory_data_flags_category_id_data_field_key UNIQUE (category_id, data_field)
);
ALTER TABLE public.mandatory_data_flags ADD CONSTRAINT mandatory_data_flags_category_id_fkey FOREIGN KEY (category_id) REFERENCES expert_categories(id) ON DELETE CASCADE;
CREATE INDEX idx_mandatory_data_flags_category ON public.mandatory_data_flags USING btree (category_id);
CREATE UNIQUE INDEX mandatory_data_flags_category_id_data_field_key ON public.mandatory_data_flags USING btree (category_id, data_field);
CREATE UNIQUE INDEX mandatory_data_flags_pkey ON public.mandatory_data_flags USING btree (id);

CREATE TABLE public.masterclasses (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title text NOT NULL,
    description text,
    thumbnail_url text,
    is_published boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT masterclasses_pkey PRIMARY KEY (id)
);
CREATE INDEX idx_masterclasses_created_at ON public.masterclasses USING btree (created_at);
CREATE UNIQUE INDEX masterclasses_pkey ON public.masterclasses USING btree (id);

CREATE TABLE public.media_erasure_outbox (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    canonical_user_id uuid NOT NULL,
    domain text NOT NULL,
    source_bucket text NOT NULL,
    object_path text NOT NULL,
    is_private boolean DEFAULT true NOT NULL,
    status text DEFAULT 'pending'::text NOT NULL,
    attempts integer DEFAULT 0 NOT NULL,
    last_error text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT media_erasure_outbox_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'deleted'::text, 'skipped_referenced'::text, 'failed'::text]))),
    CONSTRAINT media_erasure_outbox_pkey PRIMARY KEY (id),
    CONSTRAINT media_erasure_outbox_source_bucket_object_path_key UNIQUE (source_bucket, object_path)
);
CREATE INDEX idx_media_erasure_outbox_status ON public.media_erasure_outbox USING btree (status, canonical_user_id);
CREATE UNIQUE INDEX media_erasure_outbox_pkey ON public.media_erasure_outbox USING btree (id);
CREATE UNIQUE INDEX media_erasure_outbox_source_bucket_object_path_key ON public.media_erasure_outbox USING btree (source_bucket, object_path);

CREATE TABLE public.mm_player_themes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    theme_name varchar(100) NOT NULL,
    bg_color varchar(50) NOT NULL,
    accent_color varchar(50) NOT NULL,
    is_dark_mode boolean DEFAULT true,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT mm_player_themes_pkey PRIMARY KEY (id),
    CONSTRAINT mm_player_themes_theme_name_key UNIQUE (theme_name)
);
CREATE INDEX idx_mm_player_themes_created_at ON public.mm_player_themes USING btree (created_at);
CREATE UNIQUE INDEX mm_player_themes_pkey ON public.mm_player_themes USING btree (id);
CREATE UNIQUE INDEX mm_player_themes_theme_name_key ON public.mm_player_themes USING btree (theme_name);

CREATE TABLE public.mm_sessions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title varchar(255) NOT NULL,
    description text,
    audio_url varchar(1024) NOT NULL,
    image_url varchar(1024),
    duration_seconds integer NOT NULL,
    author varchar(255),
    rating real DEFAULT 0.0,
    rating_count integer DEFAULT 0,
    filter_tag filter_tag_type NOT NULL,
    level_type level_type_enum NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    video_url character varying,
    video_mute video_mute_type DEFAULT 'MUTE'::video_mute_type,
    blur_cutain boolean DEFAULT false NOT NULL,
    CONSTRAINT mm_sessions_pkey PRIMARY KEY (id)
);
CREATE INDEX idx_mm_sessions_created_at ON public.mm_sessions USING btree (created_at);
CREATE UNIQUE INDEX mm_sessions_pkey ON public.mm_sessions USING btree (id);

CREATE TABLE public.mm_user_history (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    session_id uuid NOT NULL,
    progress_seconds integer DEFAULT 0,
    completed boolean DEFAULT false,
    last_played_at timestamp with time zone DEFAULT now(),
    CONSTRAINT mm_user_history_pkey PRIMARY KEY (id),
    CONSTRAINT mm_user_history_user_id_session_id_key UNIQUE (user_id, session_id)
);
ALTER TABLE public.mm_user_history ADD CONSTRAINT mm_user_history_session_id_fkey FOREIGN KEY (session_id) REFERENCES mm_sessions(id) ON DELETE CASCADE;
CREATE INDEX idx_mm_user_history_user ON public.mm_user_history USING btree (user_id, last_played_at DESC);
CREATE INDEX idx_mm_user_history_user_id ON public.mm_user_history USING btree (user_id);
CREATE UNIQUE INDEX mm_user_history_pkey ON public.mm_user_history USING btree (id);
CREATE UNIQUE INDEX mm_user_history_user_id_session_id_key ON public.mm_user_history USING btree (user_id, session_id);

CREATE TABLE public.moderation_actions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    case_id uuid,
    subject_user_id uuid NOT NULL,
    actor_user_id uuid,
    action_type text NOT NULL,
    reason_code text,
    client_request_id uuid,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    occurred_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_actions_action_type_check CHECK ((action_type = ANY (ARRAY['REPORT_RECEIVED'::text, 'CONTENT_HIDDEN'::text, 'CONTENT_RESTORED'::text, 'CASE_ESCALATED'::text, 'CASE_ASSIGNED'::text, 'CASE_DECIDED'::text, 'WARNING_SENT'::text, 'STRIKE_ISSUED'::text, 'STRIKE_OVERTURNED'::text, 'RESTRICTION_APPLIED'::text, 'RESTRICTION_REVOKED'::text, 'USER_BLOCKED'::text, 'USER_UNBLOCKED'::text, 'USER_MUTED'::text, 'USER_UNMUTED'::text, 'APPEAL_DECIDED'::text, 'EVIDENCE_RETAINED'::text, 'OTHER'::text]))),
    CONSTRAINT moderation_actions_metadata_check CHECK ((jsonb_typeof(metadata) = 'object'::text)),
    CONSTRAINT moderation_actions_pkey PRIMARY KEY (id)
);
ALTER TABLE public.moderation_actions ADD CONSTRAINT moderation_actions_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.moderation_actions ADD CONSTRAINT moderation_actions_case_id_fkey FOREIGN KEY (case_id) REFERENCES moderation_cases(id) ON DELETE RESTRICT;
ALTER TABLE public.moderation_actions ADD CONSTRAINT moderation_actions_subject_user_id_fkey FOREIGN KEY (subject_user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE INDEX ix_mod_actions_case ON public.moderation_actions USING btree (case_id, occurred_at DESC);
CREATE INDEX ix_mod_actions_subject ON public.moderation_actions USING btree (subject_user_id, occurred_at DESC);
CREATE UNIQUE INDEX moderation_actions_pkey ON public.moderation_actions USING btree (id);
CREATE UNIQUE INDEX ux_mod_action_idempotency ON public.moderation_actions USING btree (subject_user_id, action_type, client_request_id) WHERE (client_request_id IS NOT NULL);

CREATE TABLE public.moderation_appeal_messages (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    appeal_id uuid NOT NULL,
    author_user_id uuid NOT NULL,
    author_role text NOT NULL,
    message text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_appeal_messages_author_role_check CHECK ((author_role = ANY (ARRAY['APPELLANT'::text, 'MODERATOR'::text, 'ADMIN'::text]))),
    CONSTRAINT moderation_appeal_messages_message_check CHECK (((length(btrim(message)) >= 1) AND (length(btrim(message)) <= 4000))),
    CONSTRAINT moderation_appeal_messages_pkey PRIMARY KEY (id)
);
ALTER TABLE public.moderation_appeal_messages ADD CONSTRAINT moderation_appeal_messages_appeal_id_fkey FOREIGN KEY (appeal_id) REFERENCES moderation_appeals(id) ON DELETE RESTRICT;
ALTER TABLE public.moderation_appeal_messages ADD CONSTRAINT moderation_appeal_messages_author_user_id_fkey FOREIGN KEY (author_user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE INDEX ix_mod_appeal_messages ON public.moderation_appeal_messages USING btree (appeal_id, created_at);
CREATE UNIQUE INDEX moderation_appeal_messages_pkey ON public.moderation_appeal_messages USING btree (id);

CREATE TABLE public.moderation_appeals (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    appellant_user_id uuid NOT NULL,
    case_id uuid,
    strike_id uuid,
    restriction_id uuid,
    action_id uuid,
    appeal_reason text NOT NULL,
    status text DEFAULT 'PENDING'::text NOT NULL,
    reviewer_user_id uuid,
    decision_notes text,
    decided_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_appeals_appeal_reason_check CHECK (((length(btrim(appeal_reason)) >= 5) AND (length(btrim(appeal_reason)) <= 4000))),
    CONSTRAINT moderation_appeals_check CHECK ((num_nonnulls(case_id, strike_id, restriction_id, action_id) = 1)),
    CONSTRAINT moderation_appeals_check1 CHECK (((status <> ALL (ARRAY['APPROVED'::text, 'REJECTED'::text])) OR ((decided_at IS NOT NULL) AND (reviewer_user_id IS NOT NULL)))),
    CONSTRAINT moderation_appeals_decision_notes_check CHECK (((decision_notes IS NULL) OR (length(decision_notes) <= 4000))),
    CONSTRAINT moderation_appeals_status_check CHECK ((status = ANY (ARRAY['PENDING'::text, 'UNDER_REVIEW'::text, 'APPROVED'::text, 'REJECTED'::text, 'WITHDRAWN'::text]))),
    CONSTRAINT moderation_appeals_pkey PRIMARY KEY (id)
);
ALTER TABLE public.moderation_appeals ADD CONSTRAINT moderation_appeals_action_id_fkey FOREIGN KEY (action_id) REFERENCES moderation_actions(id) ON DELETE RESTRICT;
ALTER TABLE public.moderation_appeals ADD CONSTRAINT moderation_appeals_appellant_user_id_fkey FOREIGN KEY (appellant_user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
ALTER TABLE public.moderation_appeals ADD CONSTRAINT moderation_appeals_case_id_fkey FOREIGN KEY (case_id) REFERENCES moderation_cases(id) ON DELETE RESTRICT;
ALTER TABLE public.moderation_appeals ADD CONSTRAINT moderation_appeals_restriction_id_fkey FOREIGN KEY (restriction_id) REFERENCES moderation_restrictions(id) ON DELETE RESTRICT;
ALTER TABLE public.moderation_appeals ADD CONSTRAINT moderation_appeals_reviewer_user_id_fkey FOREIGN KEY (reviewer_user_id) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.moderation_appeals ADD CONSTRAINT moderation_appeals_strike_id_fkey FOREIGN KEY (strike_id) REFERENCES moderation_strikes(id) ON DELETE RESTRICT;
CREATE INDEX ix_mod_appeals_queue ON public.moderation_appeals USING btree (status, created_at);
CREATE INDEX ix_mod_appeals_user ON public.moderation_appeals USING btree (appellant_user_id, created_at DESC);
CREATE UNIQUE INDEX moderation_appeals_pkey ON public.moderation_appeals USING btree (id);
CREATE UNIQUE INDEX ux_mod_one_pending_appeal_restriction ON public.moderation_appeals USING btree (appellant_user_id, restriction_id) WHERE ((restriction_id IS NOT NULL) AND (status = ANY (ARRAY['PENDING'::text, 'UNDER_REVIEW'::text])));
CREATE UNIQUE INDEX ux_mod_one_pending_appeal_strike ON public.moderation_appeals USING btree (appellant_user_id, strike_id) WHERE ((strike_id IS NOT NULL) AND (status = ANY (ARRAY['PENDING'::text, 'UNDER_REVIEW'::text])));

CREATE TABLE public.moderation_audit_log (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    case_id uuid,
    actor_user_id uuid,
    subject_user_id uuid,
    entity_type text NOT NULL,
    entity_id uuid,
    event_type text NOT NULL,
    old_values jsonb,
    new_values jsonb,
    context jsonb DEFAULT '{}'::jsonb NOT NULL,
    request_id uuid,
    occurred_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_audit_log_context_check CHECK ((jsonb_typeof(context) = 'object'::text)),
    CONSTRAINT moderation_audit_log_entity_type_check CHECK (((length(btrim(entity_type)) >= 2) AND (length(btrim(entity_type)) <= 80))),
    CONSTRAINT moderation_audit_log_event_type_check CHECK (((length(btrim(event_type)) >= 2) AND (length(btrim(event_type)) <= 120))),
    CONSTRAINT moderation_audit_log_new_values_check CHECK (((new_values IS NULL) OR (jsonb_typeof(new_values) = 'object'::text))),
    CONSTRAINT moderation_audit_log_old_values_check CHECK (((old_values IS NULL) OR (jsonb_typeof(old_values) = 'object'::text))),
    CONSTRAINT moderation_audit_log_pkey PRIMARY KEY (id)
);
ALTER TABLE public.moderation_audit_log ADD CONSTRAINT moderation_audit_log_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.moderation_audit_log ADD CONSTRAINT moderation_audit_log_case_id_fkey FOREIGN KEY (case_id) REFERENCES moderation_cases(id) ON DELETE SET NULL;
ALTER TABLE public.moderation_audit_log ADD CONSTRAINT moderation_audit_log_subject_user_id_fkey FOREIGN KEY (subject_user_id) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE INDEX ix_mod_audit_case ON public.moderation_audit_log USING btree (case_id, occurred_at DESC);
CREATE INDEX ix_mod_audit_entity ON public.moderation_audit_log USING btree (entity_type, entity_id, occurred_at DESC);
CREATE INDEX ix_mod_audit_subject ON public.moderation_audit_log USING btree (subject_user_id, occurred_at DESC);
CREATE UNIQUE INDEX moderation_audit_log_pkey ON public.moderation_audit_log USING btree (id);
CREATE TRIGGER trg_mod_audit_immutable BEFORE DELETE OR UPDATE ON public.moderation_audit_log FOR EACH ROW EXECUTE FUNCTION ht_moderation_audit_immutable();

CREATE TABLE public.moderation_cases (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    target_type text NOT NULL,
    target_id uuid NOT NULL,
    subject_user_id uuid NOT NULL,
    status text DEFAULT 'OPEN'::text NOT NULL,
    priority text DEFAULT 'NORMAL'::text NOT NULL,
    opened_reason text NOT NULL,
    review_due_at timestamp with time zone,
    assigned_to uuid,
    decision text,
    decision_reason text,
    decided_by uuid,
    decided_at timestamp with time zone,
    resolved_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_cases_check CHECK ((((decision IS NULL) AND (decided_at IS NULL)) OR ((decision IS NOT NULL) AND (decided_at IS NOT NULL)))),
    CONSTRAINT moderation_cases_check1 CHECK (((status <> ALL (ARRAY['RESOLVED'::text, 'CLOSED'::text])) OR (resolved_at IS NOT NULL))),
    CONSTRAINT moderation_cases_check2 CHECK (((decision IS NULL) OR (decided_by IS NOT NULL))),
    CONSTRAINT moderation_cases_check3 CHECK (((review_due_at IS NULL) OR (review_due_at >= created_at))),
    CONSTRAINT moderation_cases_decision_check CHECK ((decision = ANY (ARRAY['CONFIRMED'::text, 'DISMISSED'::text, 'PARTIALLY_CONFIRMED'::text, 'NO_ACTION'::text]))),
    CONSTRAINT moderation_cases_opened_reason_check CHECK (((length(btrim(opened_reason)) >= 2) AND (length(btrim(opened_reason)) <= 120))),
    CONSTRAINT moderation_cases_priority_check CHECK ((priority = ANY (ARRAY['NORMAL'::text, 'HIGH'::text, 'CRITICAL'::text]))),
    CONSTRAINT moderation_cases_status_check CHECK ((status = ANY (ARRAY['OPEN'::text, 'PRIORITY'::text, 'CRITICAL'::text, 'UNDER_REVIEW'::text, 'RESOLVED'::text, 'CLOSED'::text]))),
    CONSTRAINT moderation_cases_target_type_check CHECK ((target_type = ANY (ARRAY['USER'::text, 'STORY'::text, 'TRIBE_POST'::text, 'BOARD_POST'::text, 'STORY_COMMENT'::text, 'TRIBE_COMMENT'::text, 'BOARD_COMMENT'::text, 'THOUGHT'::text, 'SNAPSHOT'::text, 'SNAPSHOT_COMMENT'::text, 'REVIEW'::text, 'USER_PROFILE'::text, 'OTHER_CONTENT'::text]))),
    CONSTRAINT moderation_cases_pkey PRIMARY KEY (id)
);
ALTER TABLE public.moderation_cases ADD CONSTRAINT moderation_cases_assigned_to_fkey FOREIGN KEY (assigned_to) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.moderation_cases ADD CONSTRAINT moderation_cases_decided_by_fkey FOREIGN KEY (decided_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.moderation_cases ADD CONSTRAINT moderation_cases_subject_user_id_fkey FOREIGN KEY (subject_user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE INDEX ix_mod_cases_queue ON public.moderation_cases USING btree (status, priority, review_due_at, created_at);
CREATE INDEX ix_mod_cases_subject ON public.moderation_cases USING btree (subject_user_id, created_at DESC);
CREATE UNIQUE INDEX moderation_cases_pkey ON public.moderation_cases USING btree (id);
CREATE UNIQUE INDEX ux_mod_open_case_per_target ON public.moderation_cases USING btree (target_type, target_id) WHERE (status = ANY (ARRAY['OPEN'::text, 'PRIORITY'::text, 'CRITICAL'::text, 'UNDER_REVIEW'::text]));

CREATE TABLE public.moderation_categories (
    code text NOT NULL,
    display_name text NOT NULL,
    severity text NOT NULL,
    requires_priority_review boolean DEFAULT false NOT NULL,
    is_enabled boolean DEFAULT true NOT NULL,
    public_reporting_enabled boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_categories_code_check CHECK ((code ~ '^[A-Z][A-Z0-9_]{1,63}$'::text)),
    CONSTRAINT moderation_categories_display_name_check CHECK (((length(btrim(display_name)) >= 2) AND (length(btrim(display_name)) <= 120))),
    CONSTRAINT moderation_categories_severity_check CHECK ((severity = ANY (ARRAY['MINOR'::text, 'STANDARD'::text, 'HIGH'::text, 'CRITICAL'::text]))),
    CONSTRAINT moderation_categories_pkey PRIMARY KEY (code)
);
CREATE UNIQUE INDEX moderation_categories_pkey ON public.moderation_categories USING btree (code);

CREATE TABLE public.moderation_content_state (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    target_type text NOT NULL,
    target_id uuid NOT NULL,
    owner_user_id uuid NOT NULL,
    state text DEFAULT 'VISIBLE'::text NOT NULL,
    reason_code text,
    changed_at timestamp with time zone DEFAULT now() NOT NULL,
    changed_by_user_id uuid,
    version bigint DEFAULT 1 NOT NULL,
    CONSTRAINT moderation_content_state_check CHECK (((state = ANY (ARRAY['VISIBLE'::text, 'RESTORED'::text])) OR (reason_code IS NOT NULL))),
    CONSTRAINT moderation_content_state_state_check CHECK ((state = ANY (ARRAY['VISIBLE'::text, 'SOFT_HIDDEN'::text, 'BLOCKED'::text, 'RESTORED'::text]))),
    CONSTRAINT moderation_content_state_target_type_check CHECK ((target_type = ANY (ARRAY['STORY'::text, 'TRIBE_POST'::text, 'BOARD_POST'::text, 'STORY_COMMENT'::text, 'TRIBE_COMMENT'::text, 'BOARD_COMMENT'::text, 'THOUGHT'::text, 'SNAPSHOT'::text, 'SNAPSHOT_COMMENT'::text, 'REVIEW'::text, 'USER_PROFILE'::text, 'OTHER_CONTENT'::text]))),
    CONSTRAINT moderation_content_state_version_check CHECK ((version > 0)),
    CONSTRAINT moderation_content_state_pkey PRIMARY KEY (id),
    CONSTRAINT moderation_content_state_target_type_target_id_key UNIQUE (target_type, target_id)
);
ALTER TABLE public.moderation_content_state ADD CONSTRAINT moderation_content_state_changed_by_user_id_fkey FOREIGN KEY (changed_by_user_id) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.moderation_content_state ADD CONSTRAINT moderation_content_state_owner_user_id_fkey FOREIGN KEY (owner_user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE INDEX ix_mcs_hidden ON public.moderation_content_state USING btree (target_type, state, changed_at DESC) WHERE (state = ANY (ARRAY['SOFT_HIDDEN'::text, 'BLOCKED'::text]));
CREATE INDEX ix_mcs_owner_state ON public.moderation_content_state USING btree (owner_user_id, state);
CREATE UNIQUE INDEX moderation_content_state_pkey ON public.moderation_content_state USING btree (id);
CREATE UNIQUE INDEX moderation_content_state_target_type_target_id_key ON public.moderation_content_state USING btree (target_type, target_id);

CREATE TABLE public.moderation_evidence (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    case_id uuid NOT NULL,
    report_id uuid,
    submitted_by uuid,
    evidence_kind text NOT NULL,
    storage_key text,
    sha256_hex text,
    content_type text,
    byte_size bigint,
    description text,
    retention_until timestamp with time zone,
    legal_hold boolean DEFAULT false NOT NULL,
    redacted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_evidence_byte_size_check CHECK (((byte_size IS NULL) OR (byte_size >= 0))),
    CONSTRAINT moderation_evidence_content_type_check CHECK (((content_type IS NULL) OR (length(content_type) <= 128))),
    CONSTRAINT moderation_evidence_description_check CHECK (((description IS NULL) OR (length(description) <= 2000))),
    CONSTRAINT moderation_evidence_evidence_kind_check CHECK ((evidence_kind = ANY (ARRAY['CONTENT_SNAPSHOT'::text, 'SCREENSHOT'::text, 'MEDIA'::text, 'TEXT'::text, 'METADATA'::text, 'EXTERNAL_REFERENCE'::text]))),
    CONSTRAINT moderation_evidence_sha256_hex_check CHECK (((sha256_hex IS NULL) OR (sha256_hex ~ '^[0-9a-f]{64}$'::text))),
    CONSTRAINT moderation_evidence_storage_key_check CHECK (((storage_key IS NULL) OR ((length(storage_key) >= 1) AND (length(storage_key) <= 1024) AND (storage_key !~ '^https?://'::text)))),
    CONSTRAINT moderation_evidence_pkey PRIMARY KEY (id)
);
ALTER TABLE public.moderation_evidence ADD CONSTRAINT moderation_evidence_case_id_fkey FOREIGN KEY (case_id) REFERENCES moderation_cases(id) ON DELETE RESTRICT;
ALTER TABLE public.moderation_evidence ADD CONSTRAINT moderation_evidence_report_id_fkey FOREIGN KEY (report_id) REFERENCES moderation_reports(id) ON DELETE RESTRICT;
ALTER TABLE public.moderation_evidence ADD CONSTRAINT moderation_evidence_submitted_by_fkey FOREIGN KEY (submitted_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE INDEX ix_mod_evidence_case ON public.moderation_evidence USING btree (case_id, created_at DESC);
CREATE INDEX ix_mod_evidence_retention ON public.moderation_evidence USING btree (retention_until) WHERE (legal_hold = false);
CREATE UNIQUE INDEX moderation_evidence_pkey ON public.moderation_evidence USING btree (id);

CREATE TABLE public.moderation_legacy_media_attachments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    content_type text DEFAULT 'STORY'::text NOT NULL,
    story_id uuid NOT NULL,
    owner_user_id uuid NOT NULL,
    bucket_name text NOT NULL,
    object_key text NOT NULL,
    source_reference_fingerprint text NOT NULL,
    object_verified_at timestamp with time zone,
    owner_verified_at timestamp with time zone,
    verification_note text,
    recorded_at timestamp with time zone DEFAULT now() NOT NULL,
    recorded_by text NOT NULL,
    retention_policy_code text,
    retention_until timestamp with time zone,
    deletion_requested_at timestamp with time zone,
    deletion_reason text,
    purged_at timestamp with time zone,
    CONSTRAINT moderation_legacy_media_attachment_object_check CHECK (((length(TRIM(BOTH FROM bucket_name)) > 0) AND (length(TRIM(BOTH FROM object_key)) > 0))),
    CONSTRAINT moderation_legacy_media_attachment_provenance_check CHECK ((length(TRIM(BOTH FROM source_reference_fingerprint)) = 64)),
    CONSTRAINT moderation_legacy_media_attachment_retention_check CHECK ((((deletion_requested_at IS NULL) AND (deletion_reason IS NULL) AND (purged_at IS NULL) AND (retention_policy_code IS NULL) AND (retention_until IS NULL)) OR ((deletion_requested_at IS NOT NULL) AND (length(TRIM(BOTH FROM deletion_reason)) > 0) AND ((purged_at IS NULL) OR ((retention_policy_code IS NOT NULL) AND (retention_until IS NOT NULL) AND (purged_at >= retention_until)))))),
    CONSTRAINT moderation_legacy_media_attachments_content_type_check CHECK ((content_type = 'STORY'::text)),
    CONSTRAINT moderation_legacy_media_attachments_pkey PRIMARY KEY (id)
);
ALTER TABLE public.moderation_legacy_media_attachments ADD CONSTRAINT moderation_legacy_media_attachments_owner_user_id_fkey FOREIGN KEY (owner_user_id) REFERENCES profiles(id);
CREATE UNIQUE INDEX moderation_legacy_media_attachments_pkey ON public.moderation_legacy_media_attachments USING btree (id);
CREATE UNIQUE INDEX moderation_legacy_media_object_unique ON public.moderation_legacy_media_attachments USING btree (bucket_name, object_key);
CREATE INDEX moderation_legacy_media_story_idx ON public.moderation_legacy_media_attachments USING btree (story_id);
CREATE UNIQUE INDEX moderation_legacy_media_story_object_unique ON public.moderation_legacy_media_attachments USING btree (story_id, bucket_name, object_key);

CREATE TABLE public.moderation_media_upload_intents (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    uploader_user_id uuid NOT NULL,
    bucket_name text NOT NULL,
    object_key text NOT NULL,
    purpose text NOT NULL,
    destination_type text,
    destination_id uuid,
    status text DEFAULT 'ISSUED'::text NOT NULL,
    content_type text,
    expected_byte_size bigint,
    sha256_hex text,
    issued_at timestamp with time zone DEFAULT now() NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    uploaded_at timestamp with time zone,
    attached_at timestamp with time zone,
    attached_target_type text,
    attached_target_id uuid,
    revoked_at timestamp with time zone,
    request_id uuid,
    CONSTRAINT moderation_media_upload_intents_bucket_name_check CHECK (((length(btrim(bucket_name)) >= 3) AND (length(btrim(bucket_name)) <= 255))),
    CONSTRAINT moderation_media_upload_intents_check CHECK ((expires_at > issued_at)),
    CONSTRAINT moderation_media_upload_intents_check1 CHECK (((destination_type = 'TRIBE'::text) OR (destination_id IS NULL))),
    CONSTRAINT moderation_media_upload_intents_check2 CHECK (((destination_type <> 'TRIBE'::text) OR (destination_id IS NOT NULL))),
    CONSTRAINT moderation_media_upload_intents_check3 CHECK (((status <> 'ATTACHED'::text) OR ((attached_at IS NOT NULL) AND (attached_target_type IS NOT NULL) AND (attached_target_id IS NOT NULL)))),
    CONSTRAINT moderation_media_upload_intents_check4 CHECK (((status <> 'UPLOADED'::text) OR (uploaded_at IS NOT NULL))),
    CONSTRAINT moderation_media_upload_intents_check5 CHECK (((status <> 'REVOKED'::text) OR (revoked_at IS NOT NULL))),
    CONSTRAINT moderation_media_upload_intents_content_type_check CHECK (((content_type IS NULL) OR (length(content_type) <= 128))),
    CONSTRAINT moderation_media_upload_intents_destination_type_check CHECK ((destination_type = ANY (ARRAY['PERSONAL'::text, 'COMMUNITY'::text, 'TRIBE'::text, 'PROFILE'::text]))),
    CONSTRAINT moderation_media_upload_intents_expected_byte_size_check CHECK (((expected_byte_size IS NULL) OR ((expected_byte_size >= 0) AND (expected_byte_size <= 104857600)))),
    CONSTRAINT moderation_media_upload_intents_object_key_check CHECK (((length(btrim(object_key)) >= 1) AND (length(btrim(object_key)) <= 1024) AND (object_key !~ '^https?://'::text))),
    CONSTRAINT moderation_media_upload_intents_purpose_check CHECK ((purpose = ANY (ARRAY['STORY'::text, 'BOARD_POST'::text, 'SNAPSHOT'::text, 'TRIBE_POST'::text, 'PROFILE'::text, 'OTHER'::text]))),
    CONSTRAINT moderation_media_upload_intents_sha256_hex_check CHECK (((sha256_hex IS NULL) OR (sha256_hex ~ '^[0-9a-f]{64}$'::text))),
    CONSTRAINT moderation_media_upload_intents_status_check CHECK ((status = ANY (ARRAY['ISSUED'::text, 'UPLOADED'::text, 'ATTACHED'::text, 'EXPIRED'::text, 'REVOKED'::text]))),
    CONSTRAINT moderation_media_upload_intents_pkey PRIMARY KEY (id),
    CONSTRAINT moderation_media_upload_intents_bucket_name_object_key_key UNIQUE (bucket_name, object_key),
    CONSTRAINT moderation_media_upload_intents_uploader_user_id_request_id_key UNIQUE (uploader_user_id, request_id)
);
ALTER TABLE public.moderation_media_upload_intents ADD CONSTRAINT moderation_media_upload_intents_uploader_user_id_fkey FOREIGN KEY (uploader_user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE INDEX ix_mod_media_intent_cleanup ON public.moderation_media_upload_intents USING btree (status, expires_at) WHERE (status = ANY (ARRAY['ISSUED'::text, 'UPLOADED'::text]));
CREATE INDEX ix_mod_media_intent_user ON public.moderation_media_upload_intents USING btree (uploader_user_id, issued_at DESC);
CREATE UNIQUE INDEX moderation_media_upload_intents_bucket_name_object_key_key ON public.moderation_media_upload_intents USING btree (bucket_name, object_key);
CREATE UNIQUE INDEX moderation_media_upload_intents_pkey ON public.moderation_media_upload_intents USING btree (id);
CREATE UNIQUE INDEX moderation_media_upload_intents_uploader_user_id_request_id_key ON public.moderation_media_upload_intents USING btree (uploader_user_id, request_id);
CREATE TRIGGER trg_ht_story_media_intent_transition BEFORE UPDATE ON public.moderation_media_upload_intents FOR EACH ROW EXECUTE FUNCTION ht_moderation_media_intent_transition();

CREATE TABLE public.moderation_outbox (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    event_type text NOT NULL,
    aggregate_type text NOT NULL,
    aggregate_id uuid NOT NULL,
    idempotency_key text NOT NULL,
    payload jsonb NOT NULL,
    status text DEFAULT 'PENDING'::text NOT NULL,
    attempt_count integer DEFAULT 0 NOT NULL,
    available_at timestamp with time zone DEFAULT now() NOT NULL,
    locked_until timestamp with time zone,
    last_error_code text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    delivered_at timestamp with time zone,
    CONSTRAINT moderation_outbox_aggregate_type_check CHECK (((length(btrim(aggregate_type)) >= 2) AND (length(btrim(aggregate_type)) <= 80))),
    CONSTRAINT moderation_outbox_attempt_count_check CHECK ((attempt_count >= 0)),
    CONSTRAINT moderation_outbox_event_type_check CHECK (((length(btrim(event_type)) >= 2) AND (length(btrim(event_type)) <= 120))),
    CONSTRAINT moderation_outbox_idempotency_key_check CHECK (((length(btrim(idempotency_key)) >= 4) AND (length(btrim(idempotency_key)) <= 200))),
    CONSTRAINT moderation_outbox_payload_check CHECK ((jsonb_typeof(payload) = 'object'::text)),
    CONSTRAINT moderation_outbox_status_check CHECK ((status = ANY (ARRAY['PENDING'::text, 'PROCESSING'::text, 'DELIVERED'::text, 'FAILED'::text, 'DEAD_LETTER'::text]))),
    CONSTRAINT moderation_outbox_pkey PRIMARY KEY (id),
    CONSTRAINT moderation_outbox_idempotency_key_key UNIQUE (idempotency_key)
);
CREATE INDEX ix_mod_outbox_lease ON public.moderation_outbox USING btree (locked_until) WHERE (status = 'PROCESSING'::text);
CREATE INDEX ix_mod_outbox_ready ON public.moderation_outbox USING btree (status, available_at) WHERE (status = ANY (ARRAY['PENDING'::text, 'FAILED'::text]));
CREATE UNIQUE INDEX moderation_outbox_idempotency_key_key ON public.moderation_outbox USING btree (idempotency_key);
CREATE UNIQUE INDEX moderation_outbox_pkey ON public.moderation_outbox USING btree (id);

CREATE TABLE public.moderation_policy_versions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    policy_kind text NOT NULL,
    version text NOT NULL,
    effective_at timestamp with time zone NOT NULL,
    retired_at timestamp with time zone,
    document_url text,
    sha256_hex text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_policy_versions_check CHECK (((retired_at IS NULL) OR (retired_at > effective_at))),
    CONSTRAINT moderation_policy_versions_document_url_check CHECK (((document_url IS NULL) OR (length(document_url) <= 2048))),
    CONSTRAINT moderation_policy_versions_policy_kind_check CHECK ((policy_kind = ANY (ARRAY['TERMS_OF_SERVICE'::text, 'COMMUNITY_GUIDELINES'::text, 'MODERATION_POLICY'::text]))),
    CONSTRAINT moderation_policy_versions_sha256_hex_check CHECK (((sha256_hex IS NULL) OR (sha256_hex ~ '^[0-9a-f]{64}$'::text))),
    CONSTRAINT moderation_policy_versions_version_check CHECK (((length(btrim(version)) >= 1) AND (length(btrim(version)) <= 64))),
    CONSTRAINT moderation_policy_versions_pkey PRIMARY KEY (id),
    CONSTRAINT moderation_policy_versions_policy_kind_version_key UNIQUE (policy_kind, version)
);
CREATE INDEX ix_mpv_active ON public.moderation_policy_versions USING btree (policy_kind, effective_at DESC);
CREATE UNIQUE INDEX moderation_policy_versions_pkey ON public.moderation_policy_versions USING btree (id);
CREATE UNIQUE INDEX moderation_policy_versions_policy_kind_version_key ON public.moderation_policy_versions USING btree (policy_kind, version);

CREATE TABLE public.moderation_reports (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    case_id uuid,
    reporter_user_id uuid NOT NULL,
    subject_user_id uuid NOT NULL,
    target_type text NOT NULL,
    target_id uuid NOT NULL,
    category_code text NOT NULL,
    severity_snapshot text NOT NULL,
    details text,
    status text DEFAULT 'OPEN'::text NOT NULL,
    submitted_at timestamp with time zone DEFAULT now() NOT NULL,
    resolved_at timestamp with time zone,
    reviewed_by uuid,
    client_request_id uuid,
    CONSTRAINT moderation_reports_check CHECK ((reporter_user_id <> subject_user_id)),
    CONSTRAINT moderation_reports_check1 CHECK (((case_id IS NOT NULL) OR (status = 'OPEN'::text))),
    CONSTRAINT moderation_reports_check2 CHECK (((status <> ALL (ARRAY['CONFIRMED'::text, 'DISMISSED'::text, 'WITHDRAWN'::text])) OR (resolved_at IS NOT NULL))),
    CONSTRAINT moderation_reports_details_check CHECK (((details IS NULL) OR (length(details) <= 4000))),
    CONSTRAINT moderation_reports_severity_snapshot_check CHECK ((severity_snapshot = ANY (ARRAY['MINOR'::text, 'STANDARD'::text, 'HIGH'::text, 'CRITICAL'::text]))),
    CONSTRAINT moderation_reports_status_check CHECK ((status = ANY (ARRAY['OPEN'::text, 'UNDER_REVIEW'::text, 'CONFIRMED'::text, 'DISMISSED'::text, 'WITHDRAWN'::text]))),
    CONSTRAINT moderation_reports_target_type_check CHECK ((target_type = ANY (ARRAY['USER'::text, 'STORY'::text, 'TRIBE_POST'::text, 'BOARD_POST'::text, 'STORY_COMMENT'::text, 'TRIBE_COMMENT'::text, 'BOARD_COMMENT'::text, 'THOUGHT'::text, 'SNAPSHOT'::text, 'SNAPSHOT_COMMENT'::text, 'REVIEW'::text, 'USER_PROFILE'::text, 'OTHER_CONTENT'::text]))),
    CONSTRAINT moderation_reports_pkey PRIMARY KEY (id)
);
ALTER TABLE public.moderation_reports ADD CONSTRAINT moderation_reports_case_id_fkey FOREIGN KEY (case_id) REFERENCES moderation_cases(id) ON DELETE RESTRICT;
ALTER TABLE public.moderation_reports ADD CONSTRAINT moderation_reports_category_code_fkey FOREIGN KEY (category_code) REFERENCES moderation_categories(code) ON DELETE RESTRICT;
ALTER TABLE public.moderation_reports ADD CONSTRAINT moderation_reports_reporter_user_id_fkey FOREIGN KEY (reporter_user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
ALTER TABLE public.moderation_reports ADD CONSTRAINT moderation_reports_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.moderation_reports ADD CONSTRAINT moderation_reports_subject_user_id_fkey FOREIGN KEY (subject_user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE INDEX ix_mod_reports_case ON public.moderation_reports USING btree (case_id);
CREATE INDEX ix_mod_reports_target ON public.moderation_reports USING btree (target_type, target_id, submitted_at DESC);
CREATE INDEX ix_mod_reports_window ON public.moderation_reports USING btree (subject_user_id, submitted_at DESC, target_type, target_id);
CREATE UNIQUE INDEX moderation_reports_pkey ON public.moderation_reports USING btree (id);
CREATE UNIQUE INDEX ux_mod_reports_client_request ON public.moderation_reports USING btree (reporter_user_id, client_request_id) WHERE (client_request_id IS NOT NULL);
CREATE UNIQUE INDEX ux_mod_reports_reporter_target ON public.moderation_reports USING btree (reporter_user_id, target_type, target_id);

CREATE TABLE public.moderation_restrictions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    case_id uuid,
    strike_id uuid,
    restriction_type text NOT NULL,
    status text DEFAULT 'ACTIVE'::text NOT NULL,
    source_rule text NOT NULL,
    reason_code text NOT NULL,
    starts_at timestamp with time zone DEFAULT now() NOT NULL,
    expires_at timestamp with time zone,
    revoked_at timestamp with time zone,
    revoked_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_restrictions_check CHECK (((expires_at IS NULL) OR (expires_at > starts_at))),
    CONSTRAINT moderation_restrictions_check1 CHECK (((restriction_type = ANY (ARRAY['PROVISIONAL_SOCIAL_SUSPENSION'::text, 'SOCIAL_DISABLED'::text])) OR (expires_at IS NOT NULL))),
    CONSTRAINT moderation_restrictions_check2 CHECK (((status <> 'REVOKED'::text) OR (revoked_at IS NOT NULL))),
    CONSTRAINT moderation_restrictions_check3 CHECK (((status <> 'COMPLETED'::text) OR (expires_at IS NOT NULL))),
    CONSTRAINT moderation_restrictions_check4 CHECK (((restriction_type <> 'SOCIAL_DISABLED'::text) OR (expires_at IS NULL))),
    CONSTRAINT moderation_restrictions_reason_code_check CHECK (((length(btrim(reason_code)) >= 2) AND (length(btrim(reason_code)) <= 120))),
    CONSTRAINT moderation_restrictions_restriction_type_check CHECK ((restriction_type = ANY (ARRAY['POSTING_FREEZE'::text, 'POSTING_RESTRICTED'::text, 'PROVISIONAL_SOCIAL_SUSPENSION'::text, 'SOCIAL_DISABLED'::text, 'COMMENT_RESTRICTED'::text, 'MESSAGING_RESTRICTED'::text]))),
    CONSTRAINT moderation_restrictions_source_rule_check CHECK ((source_rule = ANY (ARRAY['RULE_B'::text, 'CRITICAL_BYPASS'::text, 'STRIKE_7'::text, 'STRIKE_8'::text, 'STRIKE_9'::text, 'STRIKE_10_PLUS'::text, 'POST_PROBATION'::text, 'MANUAL'::text, 'APPEAL_REVIEW'::text]))),
    CONSTRAINT moderation_restrictions_status_check CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'REVOKED'::text, 'COMPLETED'::text]))),
    CONSTRAINT moderation_restrictions_pkey PRIMARY KEY (id)
);
ALTER TABLE public.moderation_restrictions ADD CONSTRAINT moderation_restrictions_case_id_fkey FOREIGN KEY (case_id) REFERENCES moderation_cases(id) ON DELETE RESTRICT;
ALTER TABLE public.moderation_restrictions ADD CONSTRAINT moderation_restrictions_revoked_by_fkey FOREIGN KEY (revoked_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.moderation_restrictions ADD CONSTRAINT moderation_restrictions_strike_id_fkey FOREIGN KEY (strike_id) REFERENCES moderation_strikes(id) ON DELETE RESTRICT;
ALTER TABLE public.moderation_restrictions ADD CONSTRAINT moderation_restrictions_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE INDEX ix_mod_restrictions_active ON public.moderation_restrictions USING btree (user_id, starts_at, expires_at) WHERE (status = 'ACTIVE'::text);
CREATE INDEX ix_mod_restrictions_case ON public.moderation_restrictions USING btree (case_id);
CREATE UNIQUE INDEX moderation_restrictions_pkey ON public.moderation_restrictions USING btree (id);

CREATE TABLE public.moderation_rule_firings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    rule_code text NOT NULL,
    subject_user_id uuid NOT NULL,
    target_type text,
    target_id uuid,
    window_start timestamp with time zone,
    window_end timestamp with time zone,
    case_id uuid,
    restriction_id uuid,
    decision_key text NOT NULL,
    fired_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_rule_firings_check CHECK (((window_end IS NULL) OR ((window_start IS NOT NULL) AND (window_end > window_start)))),
    CONSTRAINT moderation_rule_firings_check1 CHECK (((target_type IS NULL) = (target_id IS NULL))),
    CONSTRAINT moderation_rule_firings_decision_key_check CHECK (((length(btrim(decision_key)) >= 8) AND (length(btrim(decision_key)) <= 200))),
    CONSTRAINT moderation_rule_firings_rule_code_check CHECK ((rule_code = ANY (ARRAY['CONTENT_SPIKE'::text, 'USER_SPREE'::text, 'CRITICAL_BYPASS'::text, 'STRIKE_ESCALATION'::text, 'PROBATION_VIOLATION'::text]))),
    CONSTRAINT moderation_rule_firings_pkey PRIMARY KEY (id),
    CONSTRAINT moderation_rule_firings_decision_key_key UNIQUE (decision_key)
);
ALTER TABLE public.moderation_rule_firings ADD CONSTRAINT moderation_rule_firings_case_id_fkey FOREIGN KEY (case_id) REFERENCES moderation_cases(id) ON DELETE RESTRICT;
ALTER TABLE public.moderation_rule_firings ADD CONSTRAINT moderation_rule_firings_restriction_id_fkey FOREIGN KEY (restriction_id) REFERENCES moderation_restrictions(id) ON DELETE RESTRICT;
ALTER TABLE public.moderation_rule_firings ADD CONSTRAINT moderation_rule_firings_subject_user_id_fkey FOREIGN KEY (subject_user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE INDEX ix_mod_rule_firings_subject ON public.moderation_rule_firings USING btree (subject_user_id, fired_at DESC);
CREATE UNIQUE INDEX moderation_rule_firings_decision_key_key ON public.moderation_rule_firings USING btree (decision_key);
CREATE UNIQUE INDEX moderation_rule_firings_pkey ON public.moderation_rule_firings USING btree (id);

CREATE TABLE public.moderation_strike_batches (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    batch_type text NOT NULL,
    warning_notification_id uuid,
    warning_delivered_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_strike_batches_batch_type_check CHECK ((batch_type = ANY (ARRAY['PRE_FIRST_WARNING'::text, 'INDIVIDUAL'::text]))),
    CONSTRAINT moderation_strike_batches_check CHECK (((batch_type = 'PRE_FIRST_WARNING'::text) OR (warning_notification_id IS NULL))),
    CONSTRAINT moderation_strike_batches_pkey PRIMARY KEY (id)
);
ALTER TABLE public.moderation_strike_batches ADD CONSTRAINT moderation_strike_batches_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE INDEX ix_mod_batches_user ON public.moderation_strike_batches USING btree (user_id, created_at DESC);
CREATE UNIQUE INDEX moderation_strike_batches_pkey ON public.moderation_strike_batches USING btree (id);
CREATE UNIQUE INDEX ux_mod_pre_warning_batch ON public.moderation_strike_batches USING btree (user_id) WHERE (batch_type = 'PRE_FIRST_WARNING'::text);

CREATE TABLE public.moderation_strike_content (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    strike_id uuid NOT NULL,
    target_type text NOT NULL,
    target_id uuid NOT NULL,
    content_published_at timestamp with time zone,
    linked_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_strike_content_target_type_check CHECK ((target_type = ANY (ARRAY['STORY'::text, 'TRIBE_POST'::text, 'BOARD_POST'::text, 'STORY_COMMENT'::text, 'TRIBE_COMMENT'::text, 'BOARD_COMMENT'::text, 'THOUGHT'::text, 'SNAPSHOT'::text, 'SNAPSHOT_COMMENT'::text, 'REVIEW'::text, 'USER_PROFILE'::text, 'OTHER_CONTENT'::text]))),
    CONSTRAINT moderation_strike_content_pkey PRIMARY KEY (id),
    CONSTRAINT moderation_strike_content_target_type_target_id_key UNIQUE (target_type, target_id)
);
ALTER TABLE public.moderation_strike_content ADD CONSTRAINT moderation_strike_content_strike_id_fkey FOREIGN KEY (strike_id) REFERENCES moderation_strikes(id) ON DELETE RESTRICT;
CREATE INDEX ix_mod_strike_content_strike ON public.moderation_strike_content USING btree (strike_id);
CREATE UNIQUE INDEX moderation_strike_content_pkey ON public.moderation_strike_content USING btree (id);
CREATE UNIQUE INDEX moderation_strike_content_target_type_target_id_key ON public.moderation_strike_content USING btree (target_type, target_id);

CREATE TABLE public.moderation_strikes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    batch_id uuid NOT NULL,
    case_id uuid NOT NULL,
    reason_code text NOT NULL,
    status text DEFAULT 'ACTIVE'::text NOT NULL,
    issued_at timestamp with time zone DEFAULT now() NOT NULL,
    expires_at timestamp with time zone DEFAULT (now() + '365 days'::interval) NOT NULL,
    overturned_at timestamp with time zone,
    overturned_by uuid,
    CONSTRAINT moderation_strikes_check CHECK ((expires_at > issued_at)),
    CONSTRAINT moderation_strikes_check1 CHECK (((status <> 'OVERTURNED'::text) OR ((overturned_at IS NOT NULL) AND (overturned_by IS NOT NULL)))),
    CONSTRAINT moderation_strikes_reason_code_check CHECK (((length(btrim(reason_code)) >= 2) AND (length(btrim(reason_code)) <= 120))),
    CONSTRAINT moderation_strikes_status_check CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'OVERTURNED'::text, 'VOIDED'::text]))),
    CONSTRAINT moderation_strikes_pkey PRIMARY KEY (id),
    CONSTRAINT moderation_strikes_batch_id_key UNIQUE (batch_id)
);
ALTER TABLE public.moderation_strikes ADD CONSTRAINT moderation_strikes_batch_id_fkey FOREIGN KEY (batch_id) REFERENCES moderation_strike_batches(id) ON DELETE RESTRICT;
ALTER TABLE public.moderation_strikes ADD CONSTRAINT moderation_strikes_case_id_fkey FOREIGN KEY (case_id) REFERENCES moderation_cases(id) ON DELETE RESTRICT;
ALTER TABLE public.moderation_strikes ADD CONSTRAINT moderation_strikes_overturned_by_fkey FOREIGN KEY (overturned_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.moderation_strikes ADD CONSTRAINT moderation_strikes_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE INDEX ix_mod_strikes_case ON public.moderation_strikes USING btree (case_id);
CREATE INDEX ix_mod_strikes_user_active ON public.moderation_strikes USING btree (user_id, expires_at DESC) WHERE (status = 'ACTIVE'::text);
CREATE UNIQUE INDEX moderation_strikes_batch_id_key ON public.moderation_strikes USING btree (batch_id);
CREATE UNIQUE INDEX moderation_strikes_pkey ON public.moderation_strikes USING btree (id);

CREATE TABLE public.moderation_target_types (
    code text NOT NULL,
    is_user_generated boolean DEFAULT true NOT NULL,
    is_enabled boolean DEFAULT false NOT NULL,
    reportable boolean DEFAULT false NOT NULL,
    posting_restriction_applies boolean DEFAULT false NOT NULL,
    note text,
    CONSTRAINT moderation_target_types_code_check CHECK ((code ~ '^[A-Z][A-Z0-9_]{1,63}$'::text)),
    CONSTRAINT moderation_target_types_pkey PRIMARY KEY (code)
);
CREATE UNIQUE INDEX moderation_target_types_pkey ON public.moderation_target_types USING btree (code);

CREATE TABLE public.moderation_user_state (
    user_id uuid NOT NULL,
    first_warning_delivered_at timestamp with time zone,
    last_30_day_restriction_ended_at timestamp with time zone,
    probation_expires_at timestamp with time zone,
    last_review_at timestamp with time zone,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_user_state_check CHECK (((probation_expires_at IS NULL) OR (last_30_day_restriction_ended_at IS NOT NULL))),
    CONSTRAINT moderation_user_state_check1 CHECK (((probation_expires_at IS NULL) OR (probation_expires_at > last_30_day_restriction_ended_at))),
    CONSTRAINT moderation_user_state_pkey PRIMARY KEY (user_id)
);
ALTER TABLE public.moderation_user_state ADD CONSTRAINT moderation_user_state_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX moderation_user_state_pkey ON public.moderation_user_state USING btree (user_id);

CREATE TABLE public.modules (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    masterclass_id uuid NOT NULL,
    title text NOT NULL,
    order_index integer DEFAULT 0 NOT NULL,
    content jsonb DEFAULT '[]'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    is_bonus boolean DEFAULT false NOT NULL,
    CONSTRAINT modules_pkey PRIMARY KEY (id)
);
ALTER TABLE public.modules ADD CONSTRAINT modules_masterclass_id_fkey FOREIGN KEY (masterclass_id) REFERENCES masterclasses(id) ON DELETE CASCADE;
CREATE INDEX idx_modules_created_at ON public.modules USING btree (created_at);
CREATE UNIQUE INDEX modules_pkey ON public.modules USING btree (id);

CREATE TABLE public.msg91_webhook_events (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    uuid text,
    crqid text,
    requested_at text,
    request_id text,
    tel_num text,
    country_name text,
    status text,
    event_name text,
    event text,
    sender_id text,
    delivery_time text,
    credit numeric,
    sms_length integer,
    pause_reason text,
    voice_retry_count integer,
    otp_retry integer,
    verified boolean,
    otp_ver_count integer,
    failure_reason text,
    user_ip text,
    flow_id text,
    dlt_te_id text,
    campaign_name text,
    telecom_circle text,
    circle_description text,
    ts text,
    raw_payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT msg91_webhook_events_pkey PRIMARY KEY (id)
);
CREATE UNIQUE INDEX msg91_webhook_events_pkey ON public.msg91_webhook_events USING btree (id);

CREATE TABLE public.notifications (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    type text NOT NULL,
    title text NOT NULL,
    body text NOT NULL,
    read boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT notifications_pkey PRIMARY KEY (id)
);
CREATE INDEX idx_notifications_created_at ON public.notifications USING btree (created_at);
CREATE INDEX idx_notifications_user_created ON public.notifications USING btree (user_id, created_at DESC);
CREATE INDEX idx_notifications_user_id ON public.notifications USING btree (user_id);
CREATE UNIQUE INDEX notifications_pkey ON public.notifications USING btree (id);

CREATE TABLE public.nutrition_diary (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    date date DEFAULT CURRENT_DATE NOT NULL,
    meal_type text NOT NULL,
    name text NOT NULL,
    calories double precision DEFAULT 0,
    protein double precision DEFAULT 0,
    carbs double precision DEFAULT 0,
    fat double precision DEFAULT 0,
    fiber double precision DEFAULT 0,
    icon text,
    source text DEFAULT 'manual'::text,
    image_url text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    CONSTRAINT nutrition_diary_meal_type_check CHECK ((meal_type = ANY (ARRAY['breakfast'::text, 'lunch'::text, 'dinner'::text, 'snacks'::text]))),
    CONSTRAINT nutrition_diary_pkey PRIMARY KEY (id)
);
ALTER TABLE public.nutrition_diary ADD CONSTRAINT nutrition_diary_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX idx_nutrition_diary_created_at ON public.nutrition_diary USING btree (created_at);
CREATE INDEX idx_nutrition_diary_user_date ON public.nutrition_diary USING btree (user_id, date);
CREATE INDEX idx_nutrition_diary_user_id ON public.nutrition_diary USING btree (user_id);
CREATE UNIQUE INDEX nutrition_diary_pkey ON public.nutrition_diary USING btree (id);

CREATE TABLE public.nutrition_goals (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    daily_calories double precision DEFAULT 2500,
    daily_protein double precision,
    daily_carbs double precision,
    daily_fat double precision,
    daily_fiber double precision,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    CONSTRAINT nutrition_goals_pkey PRIMARY KEY (id),
    CONSTRAINT nutrition_goals_user_id_key UNIQUE (user_id)
);
ALTER TABLE public.nutrition_goals ADD CONSTRAINT nutrition_goals_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX idx_nutrition_goals_created_at ON public.nutrition_goals USING btree (created_at);
CREATE INDEX idx_nutrition_goals_user_id ON public.nutrition_goals USING btree (user_id);
CREATE UNIQUE INDEX nutrition_goals_pkey ON public.nutrition_goals USING btree (id);
CREATE UNIQUE INDEX nutrition_goals_user_id_key ON public.nutrition_goals USING btree (user_id);

CREATE TABLE public.otp_auth_challenges (
    id uuid NOT NULL,
    pool_id text NOT NULL,
    client_id text NOT NULL,
    cognito_username text NOT NULL,
    cognito_sub text NOT NULL,
    nonce_digest character NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    CONSTRAINT otp_auth_challenges_check CHECK ((expires_at > created_at)),
    CONSTRAINT otp_auth_challenges_pkey PRIMARY KEY (id)
);
CREATE INDEX otp_auth_challenges_expiry_idx ON public.otp_auth_challenges USING btree (expires_at);
CREATE UNIQUE INDEX otp_auth_challenges_pkey ON public.otp_auth_challenges USING btree (id);

CREATE TABLE public.otp_auth_grants (
    id uuid NOT NULL,
    challenge_id uuid NOT NULL,
    canonical_user_id uuid NOT NULL,
    verified_attempt_id uuid NOT NULL,
    cognito_sub text NOT NULL,
    pool_id text NOT NULL,
    client_id text NOT NULL,
    secret_digest character NOT NULL,
    purpose text DEFAULT 'mobile_login'::text NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    consumed_at timestamp with time zone,
    CONSTRAINT otp_auth_grants_check CHECK ((expires_at > created_at)),
    CONSTRAINT otp_auth_grants_purpose_check CHECK ((purpose = 'mobile_login'::text)),
    CONSTRAINT otp_auth_grants_pkey PRIMARY KEY (id),
    CONSTRAINT otp_auth_grants_challenge_id_key UNIQUE (challenge_id),
    CONSTRAINT otp_auth_grants_verified_attempt_id_key UNIQUE (verified_attempt_id)
);
ALTER TABLE public.otp_auth_grants ADD CONSTRAINT otp_auth_grants_challenge_id_fkey FOREIGN KEY (challenge_id) REFERENCES otp_auth_challenges(id);
ALTER TABLE public.otp_auth_grants ADD CONSTRAINT otp_auth_grants_verified_attempt_id_fkey FOREIGN KEY (verified_attempt_id) REFERENCES otp_auth_verified_attempts(id);
CREATE UNIQUE INDEX otp_auth_grants_challenge_id_key ON public.otp_auth_grants USING btree (challenge_id);
CREATE INDEX otp_auth_grants_expiry_idx ON public.otp_auth_grants USING btree (expires_at);
CREATE UNIQUE INDEX otp_auth_grants_pkey ON public.otp_auth_grants USING btree (id);
CREATE UNIQUE INDEX otp_auth_grants_verified_attempt_id_key ON public.otp_auth_grants USING btree (verified_attempt_id);
CREATE TRIGGER chia_reject_rotation_login_grant_trigger BEFORE INSERT ON public.otp_auth_grants FOR EACH ROW EXECUTE FUNCTION chia_reject_rotation_login_grant();

CREATE TABLE public.otp_auth_login_sends (
    id uuid NOT NULL,
    mobile_digest character NOT NULL,
    purpose text DEFAULT 'mobile_login'::text NOT NULL,
    state text NOT NULL,
    code_digest character,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    CONSTRAINT otp_auth_login_sends_check CHECK ((expires_at > created_at)),
    CONSTRAINT otp_auth_login_sends_check1 CHECK (((state <> ALL (ARRAY['verifying'::text, 'verified'::text])) OR (code_digest IS NOT NULL))),
    CONSTRAINT otp_auth_login_sends_purpose_check CHECK ((purpose = ANY (ARRAY['mobile_login'::text, 'mobile_link'::text, 'password_recovery'::text, 'account_deactivation'::text, 'account_deletion'::text]))),
    CONSTRAINT otp_auth_login_sends_state_check CHECK ((state = ANY (ARRAY['sending'::text, 'sent'::text, 'verifying'::text, 'verified'::text, 'failed'::text, 'uncertain'::text, 'expired'::text]))),
    CONSTRAINT otp_auth_login_sends_pkey PRIMARY KEY (id)
);
CREATE INDEX otp_auth_login_sends_expiry ON public.otp_auth_login_sends USING btree (expires_at);
CREATE UNIQUE INDEX otp_auth_login_sends_pkey ON public.otp_auth_login_sends USING btree (id);
CREATE UNIQUE INDEX otp_auth_one_active_generation ON public.otp_auth_login_sends USING btree (mobile_digest) WHERE (state = ANY (ARRAY['sending'::text, 'sent'::text, 'verifying'::text]));
CREATE UNIQUE INDEX otp_auth_verified_code_once ON public.otp_auth_login_sends USING btree (mobile_digest, code_digest) WHERE ((state = 'verified'::text) AND (code_digest IS NOT NULL));
CREATE TRIGGER otp_auth_guard_verified_send_delete_trigger BEFORE DELETE ON public.otp_auth_login_sends FOR EACH ROW EXECUTE FUNCTION otp_auth_guard_verified_delete();
CREATE TRIGGER otp_auth_guard_verified_send_trigger BEFORE UPDATE ON public.otp_auth_login_sends FOR EACH ROW EXECUTE FUNCTION otp_auth_guard_verified_send();

CREATE TABLE public.otp_auth_verified_attempts (
    id uuid NOT NULL,
    mobile_digest character NOT NULL,
    canonical_user_id uuid NOT NULL,
    cognito_sub text NOT NULL,
    purpose text DEFAULT 'mobile_login'::text NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    consumed_at timestamp with time zone,
    send_id uuid,
    code_digest character,
    CONSTRAINT otp_auth_verified_attempts_check CHECK ((expires_at > created_at)),
    CONSTRAINT otp_auth_verified_attempts_purpose_check CHECK ((purpose = 'mobile_login'::text)),
    CONSTRAINT verified_attempt_send_required CHECK (((send_id IS NOT NULL) AND (code_digest IS NOT NULL))),
    CONSTRAINT otp_auth_verified_attempts_pkey PRIMARY KEY (id),
    CONSTRAINT otp_auth_verified_attempts_send_id_key UNIQUE (send_id)
);
ALTER TABLE public.otp_auth_verified_attempts ADD CONSTRAINT otp_auth_verified_attempts_canonical_user_id_fkey FOREIGN KEY (canonical_user_id) REFERENCES profiles(id);
ALTER TABLE public.otp_auth_verified_attempts ADD CONSTRAINT otp_auth_verified_attempts_send_id_fkey FOREIGN KEY (send_id) REFERENCES otp_auth_login_sends(id);
CREATE UNIQUE INDEX otp_auth_one_code_per_phone ON public.otp_auth_verified_attempts USING btree (mobile_digest, code_digest);
CREATE INDEX otp_auth_verified_attempts_expiry_idx ON public.otp_auth_verified_attempts USING btree (expires_at);
CREATE UNIQUE INDEX otp_auth_verified_attempts_pkey ON public.otp_auth_verified_attempts USING btree (id);
CREATE UNIQUE INDEX otp_auth_verified_attempts_send_id_key ON public.otp_auth_verified_attempts USING btree (send_id);
CREATE TRIGGER otp_auth_guard_consumed_attempt_trigger BEFORE DELETE OR UPDATE ON public.otp_auth_verified_attempts FOR EACH ROW EXECUTE FUNCTION otp_auth_guard_consumed_attempt();

CREATE TABLE public.otp_mobile_provisioning (
    id uuid NOT NULL,
    mobile_digest character NOT NULL,
    canonical_user_id uuid NOT NULL,
    username text NOT NULL,
    cognito_sub text,
    state text NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    lease_expires_at timestamp with time zone,
    retry_count integer DEFAULT 0 NOT NULL,
    last_error_code text,
    CONSTRAINT otp_mobile_provisioning_check CHECK (((state <> 'complete'::text) OR (cognito_sub IS NOT NULL))),
    CONSTRAINT otp_mobile_provisioning_retry_count_check CHECK (((retry_count >= 0) AND (retry_count <= 10))),
    CONSTRAINT otp_mobile_provisioning_state_check CHECK ((state = ANY (ARRAY['reserved'::text, 'creating'::text, 'complete'::text, 'uncertain'::text, 'failed'::text]))),
    CONSTRAINT otp_mobile_provisioning_pkey PRIMARY KEY (id),
    CONSTRAINT otp_mobile_provisioning_canonical_user_id_key UNIQUE (canonical_user_id),
    CONSTRAINT otp_mobile_provisioning_cognito_sub_key UNIQUE (cognito_sub),
    CONSTRAINT otp_mobile_provisioning_mobile_digest_key UNIQUE (mobile_digest),
    CONSTRAINT otp_mobile_provisioning_username_key UNIQUE (username)
);
ALTER TABLE public.otp_mobile_provisioning ADD CONSTRAINT otp_mobile_provisioning_canonical_user_id_fkey FOREIGN KEY (canonical_user_id) REFERENCES profiles(id);
CREATE UNIQUE INDEX otp_mobile_provisioning_canonical_user_id_key ON public.otp_mobile_provisioning USING btree (canonical_user_id);
CREATE UNIQUE INDEX otp_mobile_provisioning_cognito_sub_key ON public.otp_mobile_provisioning USING btree (cognito_sub);
CREATE INDEX otp_mobile_provisioning_lease_idx ON public.otp_mobile_provisioning USING btree (lease_expires_at) WHERE (state = ANY (ARRAY['creating'::text, 'uncertain'::text]));
CREATE UNIQUE INDEX otp_mobile_provisioning_mobile_digest_key ON public.otp_mobile_provisioning USING btree (mobile_digest);
CREATE UNIQUE INDEX otp_mobile_provisioning_pkey ON public.otp_mobile_provisioning USING btree (id);
CREATE UNIQUE INDEX otp_mobile_provisioning_username_key ON public.otp_mobile_provisioning USING btree (username);
CREATE TRIGGER otp_mobile_provisioning_guard_trigger BEFORE UPDATE ON public.otp_mobile_provisioning FOR EACH ROW EXECUTE FUNCTION otp_mobile_provisioning_guard();

CREATE TABLE public.password_reset_otps (
    user_id uuid NOT NULL,
    otp_hash text NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    attempts integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT password_reset_otps_pkey PRIMARY KEY (user_id)
);
ALTER TABLE public.password_reset_otps ADD CONSTRAINT password_reset_otps_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX idx_password_reset_otps_created_at ON public.password_reset_otps USING btree (created_at);
CREATE INDEX idx_password_reset_otps_expires ON public.password_reset_otps USING btree (expires_at);
CREATE INDEX idx_password_reset_otps_user_id ON public.password_reset_otps USING btree (user_id);
CREATE UNIQUE INDEX password_reset_otps_pkey ON public.password_reset_otps USING btree (user_id);

CREATE TABLE public.pb_dialogs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    plot_id integer,
    npc_id uuid,
    category varchar(100),
    messages jsonb DEFAULT '[]'::jsonb,
    options jsonb DEFAULT '[]'::jsonb,
    resolved boolean DEFAULT false,
    has_selected_category boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT pb_dialogs_pkey PRIMARY KEY (id)
);
ALTER TABLE public.pb_dialogs ADD CONSTRAINT pb_dialogs_npc_id_fkey FOREIGN KEY (npc_id) REFERENCES pb_npc_types(id) ON DELETE SET NULL;
ALTER TABLE public.pb_dialogs ADD CONSTRAINT pb_dialogs_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX idx_pb_dialogs_created_at ON public.pb_dialogs USING btree (created_at);
CREATE INDEX idx_pb_dialogs_user ON public.pb_dialogs USING btree (user_id);
CREATE INDEX idx_pb_dialogs_user_id ON public.pb_dialogs USING btree (user_id);
CREATE UNIQUE INDEX pb_dialogs_pkey ON public.pb_dialogs USING btree (id);

CREATE TABLE public.pb_game_state (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    zen numeric DEFAULT 50,
    influence integer DEFAULT 0,
    score integer DEFAULT 0,
    day_count integer DEFAULT 1,
    is_on_break boolean DEFAULT false,
    active_tool varchar(50) DEFAULT 'observe'::character varying,
    game_state varchar(50) DEFAULT 'playing'::character varying,
    updated_at timestamp with time zone DEFAULT now(),
    CONSTRAINT pb_game_state_pkey PRIMARY KEY (id),
    CONSTRAINT pb_game_state_user_id_key UNIQUE (user_id)
);
ALTER TABLE public.pb_game_state ADD CONSTRAINT pb_game_state_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX idx_pb_game_state_user_id ON public.pb_game_state USING btree (user_id);
CREATE UNIQUE INDEX pb_game_state_pkey ON public.pb_game_state USING btree (id);
CREATE UNIQUE INDEX pb_game_state_user_id_key ON public.pb_game_state USING btree (user_id);

CREATE TABLE public.pb_grid_plots (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    plot_id integer DEFAULT nextval('pb_grid_plots_plot_id_seq'::regclass) NOT NULL,
    type varchar(50) NOT NULL,
    subtype varchar(50) NOT NULL,
    has_event boolean DEFAULT false,
    is_working boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT pb_grid_plots_pkey PRIMARY KEY (id)
);
ALTER TABLE public.pb_grid_plots ADD CONSTRAINT pb_grid_plots_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX idx_pb_grid_plots_created_at ON public.pb_grid_plots USING btree (created_at);
CREATE INDEX idx_pb_grid_plots_user_id ON public.pb_grid_plots USING btree (user_id);
CREATE INDEX idx_pb_grid_user ON public.pb_grid_plots USING btree (user_id);
CREATE UNIQUE INDEX pb_grid_plots_pkey ON public.pb_grid_plots USING btree (id);

CREATE TABLE public.pb_npc_types (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name varchar(100) NOT NULL,
    trait varchar(255) NOT NULL,
    color varchar(20) NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT pb_npc_types_pkey PRIMARY KEY (id)
);
CREATE INDEX idx_pb_npc_types_created_at ON public.pb_npc_types USING btree (created_at);
CREATE UNIQUE INDEX pb_npc_types_pkey ON public.pb_npc_types USING btree (id);

CREATE TABLE public.pb_scenarios (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title varchar(255) NOT NULL,
    description text,
    category varchar(100) NOT NULL,
    npc_id uuid,
    script jsonb DEFAULT '[]'::jsonb,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT pb_scenarios_pkey PRIMARY KEY (id)
);
ALTER TABLE public.pb_scenarios ADD CONSTRAINT pb_scenarios_npc_id_fkey FOREIGN KEY (npc_id) REFERENCES pb_npc_types(id) ON DELETE SET NULL;
CREATE INDEX idx_pb_scenarios_created_at ON public.pb_scenarios USING btree (created_at);
CREATE UNIQUE INDEX pb_scenarios_pkey ON public.pb_scenarios USING btree (id);

CREATE TABLE public.platform_settings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    key text NOT NULL,
    value text,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_settings_pkey PRIMARY KEY (id),
    CONSTRAINT platform_settings_key_key UNIQUE (key)
);
CREATE UNIQUE INDEX platform_settings_key_key ON public.platform_settings USING btree (key);
CREATE UNIQUE INDEX platform_settings_pkey ON public.platform_settings USING btree (id);

CREATE TABLE public.profiles (
    id uuid NOT NULL,
    email text,
    full_name text,
    avatar_url text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    mobile_no text,
    metadata jsonb DEFAULT '{}'::jsonb,
    weight_kg numeric,
    height_cm numeric,
    fitness_goal text,
    date_of_birth date,
    gender text,
    followers_count integer DEFAULT 0 NOT NULL,
    following_count integer DEFAULT 0 NOT NULL,
    username text,
    location text,
    is_private boolean DEFAULT false NOT NULL,
    is_hidden_from_search boolean DEFAULT false NOT NULL,
    is_deactivated boolean DEFAULT false NOT NULL,
    deactivated_at timestamp with time zone,
    is_deleted boolean DEFAULT false NOT NULL,
    deletion_requested_at timestamp with time zone,
    purge_scheduled_at timestamp with time zone,
    CONSTRAINT profiles_fitness_goal_check CHECK (((fitness_goal IS NULL) OR (fitness_goal = ANY (ARRAY['weight_loss'::text, 'muscle_gain'::text, 'maintenance'::text, 'endurance'::text, 'weight_gain'::text, 'improve_nutrition'::text, 'other'::text])) OR (("left"(fitness_goal, 6) = 'other:'::text) AND ((char_length(btrim(SUBSTRING(fitness_goal FROM 7))) >= 1) AND (char_length(btrim(SUBSTRING(fitness_goal FROM 7))) <= 500))))),
    CONSTRAINT profiles_gender_check CHECK (((gender IS NULL) OR (gender = ANY (ARRAY['male'::text, 'female'::text, 'other'::text])))),
    CONSTRAINT profiles_pkey PRIMARY KEY (id)
);
CREATE INDEX idx_profiles_created_at ON public.profiles USING btree (created_at);
CREATE INDEX idx_profiles_email ON public.profiles USING btree (email);
CREATE UNIQUE INDEX idx_profiles_mobile_no_unique ON public.profiles USING btree (mobile_no) WHERE ((mobile_no IS NOT NULL) AND (mobile_no <> ''::text));
CREATE UNIQUE INDEX profiles_pkey ON public.profiles USING btree (id);

CREATE TABLE public.program_enrollments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    program_id uuid NOT NULL,
    user_id uuid NOT NULL,
    is_paid boolean DEFAULT false,
    payment_method text DEFAULT 'admin_granted'::text,
    enrolled_at timestamp with time zone DEFAULT now(),
    discount_code_id uuid,
    access_until timestamp with time zone,
    CONSTRAINT program_enrollments_pkey PRIMARY KEY (id),
    CONSTRAINT program_enrollments_program_id_user_id_key UNIQUE (program_id, user_id)
);
ALTER TABLE public.program_enrollments ADD CONSTRAINT program_enrollments_discount_code_id_fkey FOREIGN KEY (discount_code_id) REFERENCES discount_codes(id);
ALTER TABLE public.program_enrollments ADD CONSTRAINT program_enrollments_program_id_fkey FOREIGN KEY (program_id) REFERENCES programs(id) ON DELETE CASCADE;
CREATE INDEX idx_program_enrollments_user ON public.program_enrollments USING btree (user_id);
CREATE INDEX idx_program_enrollments_user_id ON public.program_enrollments USING btree (user_id);
CREATE UNIQUE INDEX idx_program_enrollments_user_program ON public.program_enrollments USING btree (program_id, user_id);
CREATE UNIQUE INDEX program_enrollments_pkey ON public.program_enrollments USING btree (id);
CREATE UNIQUE INDEX program_enrollments_program_id_user_id_key ON public.program_enrollments USING btree (program_id, user_id);
CREATE TRIGGER trg_payment_success AFTER UPDATE ON public.program_enrollments FOR EACH ROW EXECUTE FUNCTION notify_payment_success();

CREATE TABLE public.program_expert_mappings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    program_id uuid NOT NULL,
    milestone_id uuid,
    expert_id uuid NOT NULL,
    mapped_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    phase_id uuid,
    CONSTRAINT program_expert_mappings_pkey PRIMARY KEY (id)
);
ALTER TABLE public.program_expert_mappings ADD CONSTRAINT program_expert_mappings_expert_id_fkey FOREIGN KEY (expert_id) REFERENCES expert_profiles(id);
ALTER TABLE public.program_expert_mappings ADD CONSTRAINT program_expert_mappings_milestone_id_fkey FOREIGN KEY (milestone_id) REFERENCES program_milestones(id) ON DELETE CASCADE;
ALTER TABLE public.program_expert_mappings ADD CONSTRAINT program_expert_mappings_phase_id_fkey FOREIGN KEY (phase_id) REFERENCES program_phases(id) ON DELETE SET NULL;
ALTER TABLE public.program_expert_mappings ADD CONSTRAINT program_expert_mappings_program_id_fkey FOREIGN KEY (program_id) REFERENCES programs(id) ON DELETE CASCADE;
CREATE INDEX idx_program_expert_mappings_created_at ON public.program_expert_mappings USING btree (created_at);
CREATE UNIQUE INDEX program_expert_mappings_pkey ON public.program_expert_mappings USING btree (id);

CREATE TABLE public.program_expert_requests (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    program_id uuid NOT NULL,
    milestone_id uuid,
    user_id uuid NOT NULL,
    status text DEFAULT 'pending'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT program_expert_requests_pkey PRIMARY KEY (id)
);
ALTER TABLE public.program_expert_requests ADD CONSTRAINT program_expert_requests_milestone_id_fkey FOREIGN KEY (milestone_id) REFERENCES program_milestones(id);
ALTER TABLE public.program_expert_requests ADD CONSTRAINT program_expert_requests_program_id_fkey FOREIGN KEY (program_id) REFERENCES programs(id) ON DELETE CASCADE;
CREATE INDEX idx_program_expert_requests_created_at ON public.program_expert_requests USING btree (created_at);
CREATE INDEX idx_program_expert_requests_status ON public.program_expert_requests USING btree (status);
CREATE INDEX idx_program_expert_requests_user_id ON public.program_expert_requests USING btree (user_id);
CREATE UNIQUE INDEX program_expert_requests_pkey ON public.program_expert_requests USING btree (id);

CREATE TABLE public.program_milestones (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    phase_id uuid NOT NULL,
    program_id uuid NOT NULL,
    title text NOT NULL,
    description text,
    session_type text DEFAULT 'one_on_one'::text NOT NULL,
    order_index integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT program_milestones_pkey PRIMARY KEY (id)
);
ALTER TABLE public.program_milestones ADD CONSTRAINT program_milestones_phase_id_fkey FOREIGN KEY (phase_id) REFERENCES program_phases(id) ON DELETE CASCADE;
ALTER TABLE public.program_milestones ADD CONSTRAINT program_milestones_program_id_fkey FOREIGN KEY (program_id) REFERENCES programs(id) ON DELETE CASCADE;
CREATE INDEX idx_program_milestones_created_at ON public.program_milestones USING btree (created_at);
CREATE UNIQUE INDEX program_milestones_pkey ON public.program_milestones USING btree (id);

CREATE TABLE public.program_phases (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    program_id uuid NOT NULL,
    title text NOT NULL,
    description text,
    week_number integer DEFAULT 1 NOT NULL,
    order_index integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    week_end integer DEFAULT 1 NOT NULL,
    schedule_days jsonb DEFAULT '[]'::jsonb,
    schedule_dates jsonb DEFAULT '[]'::jsonb,
    CONSTRAINT program_phases_pkey PRIMARY KEY (id)
);
ALTER TABLE public.program_phases ADD CONSTRAINT program_phases_program_id_fkey FOREIGN KEY (program_id) REFERENCES programs(id) ON DELETE CASCADE;
CREATE INDEX idx_program_phases_created_at ON public.program_phases USING btree (created_at);
CREATE UNIQUE INDEX program_phases_pkey ON public.program_phases USING btree (id);

CREATE TABLE public.program_pricing_tiers (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    program_id uuid NOT NULL,
    label text NOT NULL,
    duration_months integer DEFAULT 3 NOT NULL,
    price numeric DEFAULT 0 NOT NULL,
    is_popular boolean DEFAULT false NOT NULL,
    order_index integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT program_pricing_tiers_pkey PRIMARY KEY (id)
);
ALTER TABLE public.program_pricing_tiers ADD CONSTRAINT program_pricing_tiers_program_id_fkey FOREIGN KEY (program_id) REFERENCES programs(id) ON DELETE CASCADE;
CREATE INDEX idx_program_pricing_tiers_created_at ON public.program_pricing_tiers USING btree (created_at);
CREATE UNIQUE INDEX program_pricing_tiers_pkey ON public.program_pricing_tiers USING btree (id);

CREATE TABLE public.program_session_participants (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    session_id uuid NOT NULL,
    user_id uuid NOT NULL,
    status text DEFAULT 'enrolled'::text NOT NULL,
    completed_at timestamp with time zone,
    marked_by uuid,
    completion_requested boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT program_session_participants_pkey PRIMARY KEY (id),
    CONSTRAINT program_session_participants_session_id_user_id_key UNIQUE (session_id, user_id)
);
ALTER TABLE public.program_session_participants ADD CONSTRAINT program_session_participants_session_id_fkey FOREIGN KEY (session_id) REFERENCES program_sessions(id) ON DELETE CASCADE;
CREATE INDEX idx_program_session_participants_created_at ON public.program_session_participants USING btree (created_at);
CREATE INDEX idx_program_session_participants_status ON public.program_session_participants USING btree (status);
CREATE INDEX idx_program_session_participants_user_id ON public.program_session_participants USING btree (user_id);
CREATE UNIQUE INDEX program_session_participants_pkey ON public.program_session_participants USING btree (id);
CREATE UNIQUE INDEX program_session_participants_session_id_user_id_key ON public.program_session_participants USING btree (session_id, user_id);
CREATE TRIGGER trg_session_completed AFTER UPDATE ON public.program_session_participants FOR EACH ROW EXECUTE FUNCTION notify_session_completed();

CREATE TABLE public.program_sessions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    milestone_id uuid,
    program_id uuid,
    title text NOT NULL,
    session_type text DEFAULT 'one_on_one'::text NOT NULL,
    expert_id uuid,
    scheduled_at timestamp with time zone,
    max_participants integer DEFAULT 1,
    is_open_to_all boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT now(),
    phase_id uuid,
    CONSTRAINT program_sessions_pkey PRIMARY KEY (id)
);
ALTER TABLE public.program_sessions ADD CONSTRAINT program_sessions_expert_id_fkey FOREIGN KEY (expert_id) REFERENCES expert_profiles(id);
ALTER TABLE public.program_sessions ADD CONSTRAINT program_sessions_milestone_id_fkey FOREIGN KEY (milestone_id) REFERENCES program_milestones(id) ON DELETE SET NULL;
ALTER TABLE public.program_sessions ADD CONSTRAINT program_sessions_phase_id_fkey FOREIGN KEY (phase_id) REFERENCES program_phases(id) ON DELETE SET NULL;
ALTER TABLE public.program_sessions ADD CONSTRAINT program_sessions_program_id_fkey FOREIGN KEY (program_id) REFERENCES programs(id) ON DELETE CASCADE;
CREATE INDEX idx_program_sessions_created_at ON public.program_sessions USING btree (created_at);
CREATE UNIQUE INDEX program_sessions_pkey ON public.program_sessions USING btree (id);

CREATE TABLE public.programs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title text NOT NULL,
    description text,
    image_url text,
    highlights jsonb DEFAULT '[]'::jsonb,
    features jsonb DEFAULT '[]'::jsonb,
    is_published boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT now(),
    price numeric,
    gst_percent numeric DEFAULT 0,
    pain_points jsonb DEFAULT '[]'::jsonb,
    why_it_works jsonb DEFAULT '[]'::jsonb,
    faqs jsonb DEFAULT '[]'::jsonb,
    subtitle text,
    badge_text text,
    CONSTRAINT programs_pkey PRIMARY KEY (id)
);
CREATE INDEX idx_programs_created_at ON public.programs USING btree (created_at);
CREATE UNIQUE INDEX programs_pkey ON public.programs USING btree (id);

CREATE TABLE public.rank_definitions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    rank_code text NOT NULL,
    rank_name text NOT NULL,
    rank_level integer NOT NULL,
    display_order integer DEFAULT 0 NOT NULL,
    min_xp bigint NOT NULL,
    description text,
    icon_key text,
    badge_key text,
    image_url text,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_rank_code_format CHECK ((rank_code ~ '^[A-Z][A-Z0-9_]*$'::text)),
    CONSTRAINT rank_definitions_min_xp_check CHECK ((min_xp >= 0)),
    CONSTRAINT rank_definitions_rank_level_check CHECK ((rank_level > 0)),
    CONSTRAINT rank_definitions_pkey PRIMARY KEY (id),
    CONSTRAINT rank_definitions_rank_code_key UNIQUE (rank_code),
    CONSTRAINT rank_definitions_rank_level_key UNIQUE (rank_level)
);
CREATE UNIQUE INDEX rank_definitions_pkey ON public.rank_definitions USING btree (id);
CREATE UNIQUE INDEX rank_definitions_rank_code_key ON public.rank_definitions USING btree (rank_code);
CREATE UNIQUE INDEX rank_definitions_rank_level_key ON public.rank_definitions USING btree (rank_level);

CREATE TABLE public.registration_campaigns (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    masterclass_id uuid NOT NULL,
    slug text NOT NULL,
    title text NOT NULL,
    description text,
    price numeric(10,2),
    discount_percent numeric(5,2) DEFAULT 0,
    discounted_price numeric(10,2),
    payment_link text,
    start_date date,
    end_date date,
    is_active boolean DEFAULT true NOT NULL,
    created_by uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT registration_campaigns_pkey PRIMARY KEY (id),
    CONSTRAINT registration_campaigns_slug_key UNIQUE (slug)
);
ALTER TABLE public.registration_campaigns ADD CONSTRAINT registration_campaigns_masterclass_id_fkey FOREIGN KEY (masterclass_id) REFERENCES masterclasses(id) ON DELETE CASCADE;
CREATE INDEX idx_registration_campaigns_created_at ON public.registration_campaigns USING btree (created_at);
CREATE UNIQUE INDEX registration_campaigns_pkey ON public.registration_campaigns USING btree (id);
CREATE UNIQUE INDEX registration_campaigns_slug_key ON public.registration_campaigns USING btree (slug);

CREATE TABLE public.reminder_preferences (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    daily_reminder_enabled boolean DEFAULT false NOT NULL,
    daily_reminder_time time without time zone DEFAULT '09:00:00'::time without time zone NOT NULL,
    timezone text DEFAULT 'UTC'::text NOT NULL,
    inactivity_nudge_enabled boolean DEFAULT true NOT NULL,
    inactivity_nudge_days integer DEFAULT 3 NOT NULL,
    deadline_reminder_enabled boolean DEFAULT true NOT NULL,
    milestone_reminder_enabled boolean DEFAULT true NOT NULL,
    push_token text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT reminder_preferences_pkey PRIMARY KEY (id),
    CONSTRAINT reminder_preferences_user_id_key UNIQUE (user_id)
);
CREATE INDEX idx_reminder_preferences_created_at ON public.reminder_preferences USING btree (created_at);
CREATE INDEX idx_reminder_preferences_user_id ON public.reminder_preferences USING btree (user_id);
CREATE UNIQUE INDEX reminder_preferences_pkey ON public.reminder_preferences USING btree (id);
CREATE UNIQUE INDEX reminder_preferences_user_id_key ON public.reminder_preferences USING btree (user_id);

CREATE TABLE public.reviews (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid,
    reviewer_name text NOT NULL,
    review_text text NOT NULL,
    rating integer DEFAULT 5 NOT NULL,
    is_verified boolean DEFAULT false NOT NULL,
    is_approved boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT reviews_rating_check CHECK (((rating >= 1) AND (rating <= 5))),
    CONSTRAINT reviews_pkey PRIMARY KEY (id)
);
CREATE INDEX idx_reviews_created_at ON public.reviews USING btree (created_at);
CREATE INDEX idx_reviews_user_id ON public.reviews USING btree (user_id);
CREATE UNIQUE INDEX reviews_pkey ON public.reviews USING btree (id);

CREATE TABLE public.running_session_points (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    session_id uuid NOT NULL,
    sequence_number integer NOT NULL,
    segment_index integer DEFAULT 0 NOT NULL,
    latitude double precision NOT NULL,
    longitude double precision NOT NULL,
    accuracy_metres numeric(10,2) NOT NULL,
    altitude_metres numeric(10,2),
    recorded_at timestamp with time zone NOT NULL,
    is_accepted boolean DEFAULT false NOT NULL,
    rejection_reason text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_running_accuracy CHECK (((accuracy_metres >= (0)::numeric) AND (accuracy_metres <= 99999999.99))),
    CONSTRAINT chk_running_latitude CHECK (((latitude >= ('-90'::integer)::double precision) AND (latitude <= (90)::double precision))),
    CONSTRAINT chk_running_longitude CHECK (((longitude >= ('-180'::integer)::double precision) AND (longitude <= (180)::double precision))),
    CONSTRAINT chk_running_point_segment CHECK ((segment_index >= 0)),
    CONSTRAINT chk_running_point_sequence CHECK ((sequence_number >= 0)),
    CONSTRAINT running_session_points_pkey PRIMARY KEY (id),
    CONSTRAINT uq_running_point_sequence UNIQUE (session_id, sequence_number)
);
ALTER TABLE public.running_session_points ADD CONSTRAINT running_session_points_session_id_fkey FOREIGN KEY (session_id) REFERENCES running_sessions(id) ON DELETE CASCADE;
CREATE INDEX idx_running_points_session_time ON public.running_session_points USING btree (session_id, recorded_at);
CREATE UNIQUE INDEX running_session_points_pkey ON public.running_session_points USING btree (id);
CREATE UNIQUE INDEX uq_running_point_sequence ON public.running_session_points USING btree (session_id, sequence_number);

CREATE TABLE public.running_sessions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    client_session_id uuid NOT NULL,
    started_at timestamp with time zone NOT NULL,
    ended_at timestamp with time zone,
    distance_metres numeric(14,2) DEFAULT 0 NOT NULL,
    duration_seconds integer,
    total_paused_seconds integer DEFAULT 0 NOT NULL,
    status text DEFAULT 'ACTIVE'::text NOT NULL,
    validation_status text DEFAULT 'PENDING'::text NOT NULL,
    submission_hash text,
    validation_details jsonb DEFAULT '{}'::jsonb NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    route_fingerprint text,
    challenge_sync_status text DEFAULT 'PENDING'::text NOT NULL,
    challenge_sync_attempts integer DEFAULT 0 NOT NULL,
    challenge_sync_last_error text,
    challenge_synced_at timestamp with time zone,
    CONSTRAINT chk_running_accepted_session CHECK (((validation_status <> 'ACCEPTED'::text) OR ((status = 'COMPLETED'::text) AND (distance_metres > (0)::numeric) AND (duration_seconds IS NOT NULL) AND (duration_seconds > 0) AND (submission_hash IS NOT NULL)))),
    CONSTRAINT chk_running_challenge_sync_attempts CHECK ((challenge_sync_attempts >= 0)),
    CONSTRAINT chk_running_challenge_sync_status CHECK ((challenge_sync_status = ANY (ARRAY['PENDING'::text, 'SYNCED'::text, 'FAILED'::text]))),
    CONSTRAINT chk_running_distance CHECK (((distance_metres >= (0)::numeric) AND (distance_metres <= 999999999999.99))),
    CONSTRAINT chk_running_duration CHECK ((duration_seconds >= 0)),
    CONSTRAINT chk_running_lifecycle CHECK ((((status = 'ACTIVE'::text) AND (ended_at IS NULL)) OR ((status = ANY (ARRAY['COMPLETED'::text, 'ABORTED'::text])) AND (ended_at IS NOT NULL)))),
    CONSTRAINT chk_running_metadata CHECK ((jsonb_typeof(metadata) = 'object'::text)),
    CONSTRAINT chk_running_paused_duration CHECK ((total_paused_seconds >= 0)),
    CONSTRAINT chk_running_status CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'COMPLETED'::text, 'ABORTED'::text]))),
    CONSTRAINT chk_running_timestamps CHECK (((ended_at IS NULL) OR (ended_at > started_at))),
    CONSTRAINT chk_running_validation_details CHECK ((jsonb_typeof(validation_details) = 'object'::text)),
    CONSTRAINT chk_running_validation_status CHECK ((validation_status = ANY (ARRAY['PENDING'::text, 'ACCEPTED'::text, 'REJECTED'::text]))),
    CONSTRAINT running_sessions_pkey PRIMARY KEY (id),
    CONSTRAINT uq_running_client_session UNIQUE (user_id, client_session_id)
);
ALTER TABLE public.running_sessions ADD CONSTRAINT running_sessions_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX idx_running_sessions_pending_challenge_sync ON public.running_sessions USING btree (user_id, ended_at) WHERE ((status = 'COMPLETED'::text) AND (validation_status = 'ACCEPTED'::text) AND (challenge_sync_status = ANY (ARRAY['PENDING'::text, 'FAILED'::text])));
CREATE INDEX idx_running_sessions_user_accepted_window ON public.running_sessions USING btree (user_id, started_at, ended_at) WHERE ((status = 'COMPLETED'::text) AND (validation_status = 'ACCEPTED'::text));
CREATE INDEX idx_running_sessions_user_history ON public.running_sessions USING btree (user_id, started_at DESC);
CREATE INDEX idx_running_sessions_user_status ON public.running_sessions USING btree (user_id, status);
CREATE UNIQUE INDEX running_sessions_pkey ON public.running_sessions USING btree (id);
CREATE UNIQUE INDEX uq_running_client_session ON public.running_sessions USING btree (user_id, client_session_id);
CREATE UNIQUE INDEX uq_running_user_route_fingerprint ON public.running_sessions USING btree (user_id, route_fingerprint) WHERE ((status = 'COMPLETED'::text) AND (validation_status = 'ACCEPTED'::text) AND (route_fingerprint IS NOT NULL));

CREATE TABLE public.sd_pathways (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    l0_id varchar(100) NOT NULL,
    l0_label varchar(255) NOT NULL,
    l1_id varchar(100) NOT NULL,
    l1_label varchar(255) NOT NULL,
    thought_id varchar(100) NOT NULL,
    text text NOT NULL,
    ground text NOT NULL,
    reframe text NOT NULL,
    release text NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    CONSTRAINT sd_pathways_pkey PRIMARY KEY (id),
    CONSTRAINT sd_pathways_thought_id_key UNIQUE (thought_id)
);
CREATE INDEX idx_sd_pathways_created_at ON public.sd_pathways USING btree (created_at);
CREATE INDEX idx_sd_pathways_l0 ON public.sd_pathways USING btree (l0_id);
CREATE INDEX idx_sd_pathways_l1 ON public.sd_pathways USING btree (l1_id);
CREATE UNIQUE INDEX sd_pathways_pkey ON public.sd_pathways USING btree (id);
CREATE UNIQUE INDEX sd_pathways_thought_id_key ON public.sd_pathways USING btree (thought_id);

CREATE TABLE public.seller_registration_application_audit_log (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    application_id uuid NOT NULL,
    actor_user_id uuid,
    action text NOT NULL,
    old_status text,
    new_status text,
    changed_field_paths jsonb DEFAULT '[]'::jsonb NOT NULL,
    details_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_seller_reg_app_audit_action CHECK ((action = ANY (ARRAY['CREATE'::text, 'DRAFT_SAVE'::text, 'VALIDATION_CHECK'::text, 'SUBMIT_BLOCKED'::text, 'SUBMITTED'::text, 'STATUS_CHANGE'::text, 'ACCOUNT_ERASED'::text, 'DOCUMENT_UPLOAD'::text, 'DOCUMENT_REPLACE'::text, 'DOCUMENT_DELETE'::text, 'DOCUMENT_INFECTED'::text, 'DOCUMENT_DOWNLOAD'::text, 'DOCUMENT_POLICY_REEVALUATED'::text, 'SENSITIVE_FIELD_REVEAL'::text, 'VERIFICATION_UPDATE'::text, 'VERIFICATION_INVALIDATED'::text, 'CORRECTION_REQUESTED'::text, 'RESUBMITTED'::text, 'ADMIN_DOCUMENT_DOWNLOAD'::text, 'APPROVED'::text, 'SELLER_ACTIVATED'::text]))),
    CONSTRAINT chk_seller_reg_app_audit_details_obj CHECK ((jsonb_typeof(details_json) = 'object'::text)),
    CONSTRAINT chk_seller_reg_app_audit_paths_arr CHECK ((jsonb_typeof(changed_field_paths) = 'array'::text)),
    CONSTRAINT seller_registration_application_audit_log_pkey PRIMARY KEY (id)
);
ALTER TABLE public.seller_registration_application_audit_log ADD CONSTRAINT seller_registration_application_audit_log_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.seller_registration_application_audit_log ADD CONSTRAINT seller_registration_application_audit_log_application_id_fkey FOREIGN KEY (application_id) REFERENCES seller_registration_applications(id) ON DELETE RESTRICT;
CREATE INDEX idx_seller_reg_app_audit_app_time ON public.seller_registration_application_audit_log USING btree (application_id, created_at DESC, id DESC);
CREATE UNIQUE INDEX seller_registration_application_audit_log_pkey ON public.seller_registration_application_audit_log USING btree (id);
CREATE TRIGGER trg_seller_reg_app_audit_immutable BEFORE DELETE OR UPDATE ON public.seller_registration_application_audit_log FOR EACH ROW EXECUTE FUNCTION fn_seller_reg_app_audit_immutable();

CREATE TABLE public.seller_registration_application_documents (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    application_id uuid NOT NULL,
    applicant_user_id uuid,
    field_code text NOT NULL,
    group_code text,
    repeatable_item_id text,
    field_type text NOT NULL,
    sensitivity text DEFAULT 'RESTRICTED'::text NOT NULL,
    version_number integer DEFAULT 1 NOT NULL,
    is_current boolean DEFAULT true NOT NULL,
    replaced_by_document_id uuid,
    status text DEFAULT 'ACTIVE'::text NOT NULL,
    storage_bucket text DEFAULT 'seller-documents'::text NOT NULL,
    storage_object_path text,
    original_filename text NOT NULL,
    mime_type text NOT NULL,
    size_bytes bigint NOT NULL,
    sha256_hex text NOT NULL,
    expiry_date date,
    scan_status text DEFAULT 'PENDING_SCAN'::text NOT NULL,
    scan_engine text,
    scanned_at timestamp with time zone,
    scan_detail text,
    erased_at timestamp with time zone,
    deleted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_seller_reg_app_docs_bucket CHECK ((storage_bucket = 'seller-documents'::text)),
    CONSTRAINT chk_seller_reg_app_docs_erasure_state CHECK ((((status <> 'ERASED'::text) AND (erased_at IS NULL)) OR ((status = 'ERASED'::text) AND (erased_at IS NOT NULL) AND (applicant_user_id IS NULL) AND (storage_object_path IS NULL)))),
    CONSTRAINT chk_seller_reg_app_docs_field_code CHECK ((field_code ~ '^[a-z0-9_]{2,64}$'::text)),
    CONSTRAINT chk_seller_reg_app_docs_field_type CHECK ((field_type = ANY (ARRAY['DOCUMENT'::text, 'IMAGE'::text]))),
    CONSTRAINT chk_seller_reg_app_docs_group_code CHECK (((group_code IS NULL) OR (group_code ~ '^[a-z0-9_]{2,64}$'::text))),
    CONSTRAINT chk_seller_reg_app_docs_group_pair CHECK ((((group_code IS NULL) AND (repeatable_item_id IS NULL)) OR ((group_code IS NOT NULL) AND (repeatable_item_id IS NOT NULL)))),
    CONSTRAINT chk_seller_reg_app_docs_item_id CHECK (((repeatable_item_id IS NULL) OR (repeatable_item_id ~ '^[A-Za-z0-9_-]{1,64}$'::text))),
    CONSTRAINT chk_seller_reg_app_docs_mime CHECK ((mime_type = ANY (ARRAY['application/pdf'::text, 'image/jpeg'::text, 'image/png'::text, 'image/webp'::text]))),
    CONSTRAINT chk_seller_reg_app_docs_scan_status CHECK ((scan_status = ANY (ARRAY['PENDING_SCAN'::text, 'CLEAN'::text, 'INFECTED'::text, 'SCAN_FAILED'::text, 'SCAN_UNAVAILABLE'::text, 'NOT_SCANNED'::text, 'SKIPPED_BY_POLICY'::text]))),
    CONSTRAINT chk_seller_reg_app_docs_sensitivity CHECK ((sensitivity = ANY (ARRAY['BUSINESS'::text, 'PERSONAL'::text, 'RESTRICTED'::text]))),
    CONSTRAINT chk_seller_reg_app_docs_sha256 CHECK ((sha256_hex ~ '^[0-9a-f]{64}$'::text)),
    CONSTRAINT chk_seller_reg_app_docs_size CHECK (((size_bytes > 0) AND (size_bytes <= 10485760))),
    CONSTRAINT chk_seller_reg_app_docs_status CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'REPLACED'::text, 'DELETED'::text, 'QUARANTINED'::text, 'ERASED'::text]))),
    CONSTRAINT chk_seller_reg_app_docs_ver_pos CHECK ((version_number >= 1)),
    CONSTRAINT seller_registration_application_documents_pkey PRIMARY KEY (id)
);
ALTER TABLE public.seller_registration_application_documents ADD CONSTRAINT seller_registration_application_do_replaced_by_document_id_fkey FOREIGN KEY (replaced_by_document_id) REFERENCES seller_registration_application_documents(id) ON DELETE SET NULL;
ALTER TABLE public.seller_registration_application_documents ADD CONSTRAINT seller_registration_application_document_applicant_user_id_fkey FOREIGN KEY (applicant_user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
ALTER TABLE public.seller_registration_application_documents ADD CONSTRAINT seller_registration_application_documents_application_id_fkey FOREIGN KEY (application_id) REFERENCES seller_registration_applications(id) ON DELETE RESTRICT;
CREATE INDEX idx_seller_reg_app_docs_app ON public.seller_registration_application_documents USING btree (application_id, status, created_at DESC);
CREATE INDEX idx_seller_reg_app_docs_applicant ON public.seller_registration_application_documents USING btree (applicant_user_id) WHERE (applicant_user_id IS NOT NULL);
CREATE UNIQUE INDEX seller_registration_application_documents_pkey ON public.seller_registration_application_documents USING btree (id);
CREATE UNIQUE INDEX uq_seller_reg_app_docs_current ON public.seller_registration_application_documents USING btree (application_id, COALESCE(group_code, ''::text), COALESCE(repeatable_item_id, ''::text), field_code) WHERE (is_current = true);
CREATE TRIGGER trg_seller_reg_app_docs_immutability BEFORE INSERT OR UPDATE ON public.seller_registration_application_documents FOR EACH ROW EXECUTE FUNCTION fn_seller_reg_app_docs_immutability();

CREATE TABLE public.seller_registration_application_sensitive_values (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    application_id uuid NOT NULL,
    field_path text NOT NULL,
    field_code text NOT NULL,
    sensitivity text DEFAULT 'RESTRICTED'::text NOT NULL,
    key_version text NOT NULL,
    algorithm text DEFAULT 'AES-256-GCM'::text NOT NULL,
    nonce_b64 text NOT NULL,
    ciphertext_b64 text NOT NULL,
    masked_preview text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_seller_reg_app_sensitive_alg CHECK ((algorithm = 'AES-256-GCM'::text)),
    CONSTRAINT chk_seller_reg_app_sensitive_code CHECK ((field_code ~ '^[a-z0-9_]{2,64}$'::text)),
    CONSTRAINT chk_seller_reg_app_sensitive_ct_nonblank CHECK ((char_length(btrim(ciphertext_b64)) >= 16)),
    CONSTRAINT chk_seller_reg_app_sensitive_key_ver CHECK ((key_version ~ '^[A-Za-z0-9._-]{1,32}$'::text)),
    CONSTRAINT chk_seller_reg_app_sensitive_level CHECK ((sensitivity = ANY (ARRAY['PERSONAL'::text, 'RESTRICTED'::text]))),
    CONSTRAINT chk_seller_reg_app_sensitive_mask_len CHECK (((char_length(btrim(masked_preview)) >= 1) AND (char_length(btrim(masked_preview)) <= 64))),
    CONSTRAINT chk_seller_reg_app_sensitive_nonce_nonblank CHECK ((char_length(btrim(nonce_b64)) >= 12)),
    CONSTRAINT chk_seller_reg_app_sensitive_path CHECK ((field_path ~ '^[a-z0-9_]{2,64}(\[[0-9]+\]\.[a-z0-9_]{2,64})?$'::text)),
    CONSTRAINT seller_registration_application_sensitive_values_pkey PRIMARY KEY (id),
    CONSTRAINT uq_seller_reg_app_sensitive_path UNIQUE (application_id, field_path)
);
ALTER TABLE public.seller_registration_application_sensitive_values ADD CONSTRAINT seller_registration_application_sensitive_v_application_id_fkey FOREIGN KEY (application_id) REFERENCES seller_registration_applications(id) ON DELETE CASCADE;
CREATE INDEX idx_seller_reg_app_sensitive_app ON public.seller_registration_application_sensitive_values USING btree (application_id);
CREATE UNIQUE INDEX seller_registration_application_sensitive_values_pkey ON public.seller_registration_application_sensitive_values USING btree (id);
CREATE UNIQUE INDEX uq_seller_reg_app_sensitive_path ON public.seller_registration_application_sensitive_values USING btree (application_id, field_path);

CREATE TABLE public.seller_registration_application_verifications (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    application_id uuid NOT NULL,
    target_type text NOT NULL,
    field_path text NOT NULL,
    document_id uuid,
    status text DEFAULT 'PENDING'::text NOT NULL,
    verified_value_sha256 text,
    notes text,
    reviewed_by uuid,
    reviewed_at timestamp with time zone,
    invalidated_at timestamp with time zone,
    invalidation_reason text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    fingerprint_key_version text,
    CONSTRAINT chk_seller_reg_app_verif_path CHECK ((field_path ~ '^[a-z0-9_]{2,64}(\[[A-Za-z0-9_-]{1,64}\]\.[a-z0-9_]{2,64})?$'::text)),
    CONSTRAINT chk_seller_reg_app_verif_sha CHECK (((verified_value_sha256 IS NULL) OR (verified_value_sha256 ~ '^[0-9a-f]{64}$'::text))),
    CONSTRAINT chk_seller_reg_app_verif_status CHECK ((status = ANY (ARRAY['PENDING'::text, 'VERIFIED'::text, 'REJECTED'::text, 'CORRECTION_REQUIRED'::text, 'NOT_APPLICABLE'::text]))),
    CONSTRAINT chk_seller_reg_app_verif_target_type CHECK ((target_type = ANY (ARRAY['FIELD'::text, 'DOCUMENT'::text]))),
    CONSTRAINT seller_registration_application_verifications_pkey PRIMARY KEY (id),
    CONSTRAINT uq_seller_reg_app_verif_target UNIQUE (application_id, target_type, field_path)
);
ALTER TABLE public.seller_registration_application_verifications ADD CONSTRAINT seller_registration_application_verificatio_application_id_fkey FOREIGN KEY (application_id) REFERENCES seller_registration_applications(id) ON DELETE RESTRICT;
ALTER TABLE public.seller_registration_application_verifications ADD CONSTRAINT seller_registration_application_verifications_document_id_fkey FOREIGN KEY (document_id) REFERENCES seller_registration_application_documents(id) ON DELETE SET NULL;
ALTER TABLE public.seller_registration_application_verifications ADD CONSTRAINT seller_registration_application_verifications_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE INDEX idx_seller_reg_app_verif_app ON public.seller_registration_application_verifications USING btree (application_id, status);
CREATE UNIQUE INDEX seller_registration_application_verifications_pkey ON public.seller_registration_application_verifications USING btree (id);
CREATE UNIQUE INDEX uq_seller_reg_app_verif_target ON public.seller_registration_application_verifications USING btree (application_id, target_type, field_path);

CREATE TABLE public.seller_registration_applications (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    applicant_user_id uuid,
    form_code text DEFAULT 'seller_registration'::text NOT NULL,
    form_version_id uuid NOT NULL,
    form_version_number integer NOT NULL,
    form_schema_sha256 text NOT NULL,
    status text DEFAULT 'DRAFT'::text NOT NULL,
    answers_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    completeness_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    submitted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    erased_at timestamp with time zone,
    CONSTRAINT chk_seller_reg_apps_answers_obj CHECK ((jsonb_typeof(answers_json) = 'object'::text)),
    CONSTRAINT chk_seller_reg_apps_completeness_obj CHECK ((jsonb_typeof(completeness_json) = 'object'::text)),
    CONSTRAINT chk_seller_reg_apps_erasure_state CHECK ((((applicant_user_id IS NOT NULL) AND (erased_at IS NULL)) OR ((applicant_user_id IS NULL) AND (erased_at IS NOT NULL) AND (answers_json = '{}'::jsonb)))),
    CONSTRAINT chk_seller_reg_apps_form_code CHECK ((form_code ~ '^[a-z0-9_]{2,64}$'::text)),
    CONSTRAINT chk_seller_reg_apps_sha256 CHECK ((form_schema_sha256 ~ '^[0-9a-f]{64}$'::text)),
    CONSTRAINT chk_seller_reg_apps_status CHECK ((status = ANY (ARRAY['DRAFT'::text, 'SUBMITTED'::text, 'UNDER_REVIEW'::text, 'CHANGES_REQUESTED'::text, 'APPROVED'::text, 'REJECTED'::text, 'WITHDRAWN'::text]))),
    CONSTRAINT chk_seller_reg_apps_submitted_at CHECK ((((status = 'DRAFT'::text) AND (submitted_at IS NULL)) OR (status <> 'DRAFT'::text))),
    CONSTRAINT chk_seller_reg_apps_ver_num_pos CHECK ((form_version_number >= 1)),
    CONSTRAINT chk_seller_reg_apps_version_pos CHECK ((version >= 1)),
    CONSTRAINT seller_registration_applications_pkey PRIMARY KEY (id)
);
ALTER TABLE public.seller_registration_applications ADD CONSTRAINT seller_registration_applications_applicant_user_id_fkey FOREIGN KEY (applicant_user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
ALTER TABLE public.seller_registration_applications ADD CONSTRAINT seller_registration_applications_form_version_id_fkey FOREIGN KEY (form_version_id) REFERENCES seller_registration_form_versions(id) ON DELETE RESTRICT;
CREATE INDEX idx_seller_reg_apps_applicant ON public.seller_registration_applications USING btree (applicant_user_id, created_at DESC, id DESC);
CREATE INDEX idx_seller_reg_apps_form_version ON public.seller_registration_applications USING btree (form_version_id, status);
CREATE UNIQUE INDEX seller_registration_applications_pkey ON public.seller_registration_applications USING btree (id);
CREATE UNIQUE INDEX uq_seller_reg_apps_single_open ON public.seller_registration_applications USING btree (applicant_user_id, form_code) WHERE (status = ANY (ARRAY['DRAFT'::text, 'SUBMITTED'::text, 'UNDER_REVIEW'::text, 'CHANGES_REQUESTED'::text]));
CREATE TRIGGER trg_seller_reg_apps_pin_guard BEFORE INSERT OR UPDATE ON public.seller_registration_applications FOR EACH ROW EXECUTE FUNCTION fn_seller_reg_apps_pin_guard();

CREATE TABLE public.seller_registration_approval_snapshots (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    application_id uuid NOT NULL,
    seller_id uuid NOT NULL,
    form_version_id uuid NOT NULL,
    form_version_number integer NOT NULL,
    form_schema_sha256 text NOT NULL,
    masked_answers_json jsonb NOT NULL,
    documents_snapshot_json jsonb NOT NULL,
    verifications_snapshot_json jsonb NOT NULL,
    approved_brands_json jsonb DEFAULT '[]'::jsonb NOT NULL,
    snapshot_sha256 text NOT NULL,
    approved_by uuid,
    approved_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT seller_registration_approval_snapshots_pkey PRIMARY KEY (id),
    CONSTRAINT seller_registration_approval_snapshots_application_id_key UNIQUE (application_id),
    CONSTRAINT seller_registration_approval_snapshots_seller_id_key UNIQUE (seller_id)
);
ALTER TABLE public.seller_registration_approval_snapshots ADD CONSTRAINT seller_registration_approval_snapshots_application_id_fkey FOREIGN KEY (application_id) REFERENCES seller_registration_applications(id) ON DELETE RESTRICT;
ALTER TABLE public.seller_registration_approval_snapshots ADD CONSTRAINT seller_registration_approval_snapshots_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.seller_registration_approval_snapshots ADD CONSTRAINT seller_registration_approval_snapshots_form_version_id_fkey FOREIGN KEY (form_version_id) REFERENCES seller_registration_form_versions(id) ON DELETE RESTRICT;
ALTER TABLE public.seller_registration_approval_snapshots ADD CONSTRAINT seller_registration_approval_snapshots_seller_id_fkey FOREIGN KEY (seller_id) REFERENCES commerce_sellers(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX seller_registration_approval_snapshots_application_id_key ON public.seller_registration_approval_snapshots USING btree (application_id);
CREATE UNIQUE INDEX seller_registration_approval_snapshots_pkey ON public.seller_registration_approval_snapshots USING btree (id);
CREATE UNIQUE INDEX seller_registration_approval_snapshots_seller_id_key ON public.seller_registration_approval_snapshots USING btree (seller_id);
CREATE TRIGGER trg_seller_reg_approval_snapshots_immutable BEFORE DELETE OR UPDATE ON public.seller_registration_approval_snapshots FOR EACH ROW EXECUTE FUNCTION fn_seller_reg_approval_snapshots_immutable();

CREATE TABLE public.seller_registration_form_audit_log (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    form_version_id uuid,
    entity_type text NOT NULL,
    entity_id uuid NOT NULL,
    actor_user_id uuid,
    action text NOT NULL,
    old_values jsonb,
    new_values jsonb,
    reason text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_seller_form_audit_action CHECK ((action = ANY (ARRAY['CREATE'::text, 'UPDATE'::text, 'DELETE'::text, 'REORDER'::text, 'CLONE'::text, 'PUBLISH'::text, 'ARCHIVE'::text]))),
    CONSTRAINT chk_seller_form_audit_entity_type CHECK ((entity_type = ANY (ARRAY['FORM_VERSION'::text, 'SECTION'::text, 'FIELD'::text]))),
    CONSTRAINT chk_seller_form_audit_reason_len CHECK (((reason IS NULL) OR (char_length(reason) <= 500))),
    CONSTRAINT seller_registration_form_audit_log_pkey PRIMARY KEY (id)
);
ALTER TABLE public.seller_registration_form_audit_log ADD CONSTRAINT seller_registration_form_audit_log_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.seller_registration_form_audit_log ADD CONSTRAINT seller_registration_form_audit_log_form_version_id_fkey FOREIGN KEY (form_version_id) REFERENCES seller_registration_form_versions(id) ON DELETE SET NULL;
CREATE INDEX idx_seller_form_audit_entity ON public.seller_registration_form_audit_log USING btree (entity_type, entity_id, created_at DESC);
CREATE INDEX idx_seller_form_audit_version_time ON public.seller_registration_form_audit_log USING btree (form_version_id, created_at DESC, id DESC);
CREATE UNIQUE INDEX seller_registration_form_audit_log_pkey ON public.seller_registration_form_audit_log USING btree (id);
CREATE TRIGGER trg_seller_form_audit_immutable BEFORE DELETE OR UPDATE ON public.seller_registration_form_audit_log FOR EACH ROW EXECUTE FUNCTION fn_seller_form_audit_immutable();

CREATE TABLE public.seller_registration_form_fields (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    form_version_id uuid NOT NULL,
    section_id uuid NOT NULL,
    parent_field_id uuid,
    field_code text NOT NULL,
    field_label text NOT NULL,
    field_type text NOT NULL,
    requirement_mode text DEFAULT 'OPTIONAL'::text NOT NULL,
    required_rule_json jsonb,
    visibility_rule_json jsonb,
    is_enabled boolean DEFAULT true NOT NULL,
    display_order integer DEFAULT 0 NOT NULL,
    help_text text,
    placeholder text,
    options_json jsonb DEFAULT '[]'::jsonb NOT NULL,
    min_length integer,
    max_length integer,
    min_value numeric,
    max_value numeric,
    regex_pattern text,
    validation_rules_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    allowed_mime_types jsonb DEFAULT '[]'::jsonb NOT NULL,
    max_file_size_bytes bigint,
    requires_expiry_date boolean DEFAULT false NOT NULL,
    requires_manual_verification boolean DEFAULT false NOT NULL,
    verification_instructions text,
    sensitivity text DEFAULT 'BUSINESS'::text NOT NULL,
    system_protected boolean DEFAULT false NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_seller_form_fields_child_not_group CHECK (((parent_field_id IS NULL) OR (field_type <> 'REPEATABLE_GROUP'::text))),
    CONSTRAINT chk_seller_form_fields_code_format CHECK ((field_code ~ '^[a-z0-9_]{2,64}$'::text)),
    CONSTRAINT chk_seller_form_fields_group_bounds CHECK (((field_type <> 'REPEATABLE_GROUP'::text) OR ((validation_rules_json ? 'min_items'::text) AND (validation_rules_json ? 'max_items'::text) AND (jsonb_typeof((validation_rules_json -> 'min_items'::text)) = 'number'::text) AND (jsonb_typeof((validation_rules_json -> 'max_items'::text)) = 'number'::text)))),
    CONSTRAINT chk_seller_form_fields_group_min_items CHECK (((field_type <> 'REPEATABLE_GROUP'::text) OR ((requirement_mode = 'OPTIONAL'::text) AND (system_protected = false)) OR (((validation_rules_json ->> 'min_items'::text))::integer >= 1))),
    CONSTRAINT chk_seller_form_fields_help_len CHECK (((help_text IS NULL) OR (char_length(help_text) <= 1000))),
    CONSTRAINT chk_seller_form_fields_label_nonblank CHECK (((char_length(btrim(field_label)) >= 1) AND (char_length(btrim(field_label)) <= 160))),
    CONSTRAINT chk_seller_form_fields_length_bounds CHECK ((((min_length IS NULL) OR (min_length >= 0)) AND ((max_length IS NULL) OR (max_length >= 1)) AND ((min_length IS NULL) OR (max_length IS NULL) OR (min_length <= max_length)))),
    CONSTRAINT chk_seller_form_fields_length_types CHECK ((((min_length IS NULL) AND (max_length IS NULL)) OR (field_type = ANY (ARRAY['TEXT'::text, 'TEXTAREA'::text, 'EMAIL'::text, 'PHONE'::text, 'URL'::text, 'SECURE_TEXT'::text])))),
    CONSTRAINT chk_seller_form_fields_no_self_parent CHECK (((parent_field_id IS NULL) OR (parent_field_id <> id))),
    CONSTRAINT chk_seller_form_fields_options_by_type CHECK (((jsonb_typeof(options_json) = 'array'::text) AND (((field_type = ANY (ARRAY['DROPDOWN'::text, 'MULTI_SELECT'::text])) AND (jsonb_array_length(options_json) >= 1)) OR ((field_type <> ALL (ARRAY['DROPDOWN'::text, 'MULTI_SELECT'::text])) AND (jsonb_array_length(options_json) = 0))))),
    CONSTRAINT chk_seller_form_fields_order_nonneg CHECK ((display_order >= 0)),
    CONSTRAINT chk_seller_form_fields_placeholder_len CHECK (((placeholder IS NULL) OR (char_length(placeholder) <= 160))),
    CONSTRAINT chk_seller_form_fields_protected_enabled CHECK (((system_protected = false) OR (is_enabled = true))),
    CONSTRAINT chk_seller_form_fields_regex_types CHECK (((regex_pattern IS NULL) OR ((char_length(regex_pattern) >= 1) AND (char_length(regex_pattern) <= 256) AND (field_type = ANY (ARRAY['TEXT'::text, 'TEXTAREA'::text, 'EMAIL'::text, 'PHONE'::text, 'URL'::text, 'SECURE_TEXT'::text]))))),
    CONSTRAINT chk_seller_form_fields_req_mode CHECK ((requirement_mode = ANY (ARRAY['MANDATORY'::text, 'OPTIONAL'::text, 'CONDITIONAL'::text]))),
    CONSTRAINT chk_seller_form_fields_req_rule_consistency CHECK ((((requirement_mode = 'CONDITIONAL'::text) AND (required_rule_json IS NOT NULL) AND (jsonb_typeof(required_rule_json) = 'object'::text)) OR ((requirement_mode = ANY (ARRAY['MANDATORY'::text, 'OPTIONAL'::text])) AND (required_rule_json IS NULL)))),
    CONSTRAINT chk_seller_form_fields_restricted_types CHECK (((field_type <> ALL (ARRAY['DOCUMENT'::text, 'SECURE_TEXT'::text])) OR (sensitivity = 'RESTRICTED'::text))),
    CONSTRAINT chk_seller_form_fields_sensitivity CHECK ((sensitivity = ANY (ARRAY['BUSINESS'::text, 'PERSONAL'::text, 'RESTRICTED'::text]))),
    CONSTRAINT chk_seller_form_fields_type CHECK ((field_type = ANY (ARRAY['TEXT'::text, 'TEXTAREA'::text, 'NUMBER'::text, 'BOOLEAN'::text, 'DROPDOWN'::text, 'MULTI_SELECT'::text, 'EMAIL'::text, 'PHONE'::text, 'URL'::text, 'DATE'::text, 'CHECKBOX'::text, 'DOCUMENT'::text, 'IMAGE'::text, 'SECURE_TEXT'::text, 'REPEATABLE_GROUP'::text]))),
    CONSTRAINT chk_seller_form_fields_upload_types CHECK (((jsonb_typeof(allowed_mime_types) = 'array'::text) AND (((field_type = ANY (ARRAY['DOCUMENT'::text, 'IMAGE'::text])) AND (jsonb_array_length(allowed_mime_types) >= 1) AND (max_file_size_bytes IS NOT NULL) AND (max_file_size_bytes > 0)) OR ((field_type <> ALL (ARRAY['DOCUMENT'::text, 'IMAGE'::text])) AND (jsonb_array_length(allowed_mime_types) = 0) AND (max_file_size_bytes IS NULL) AND (requires_expiry_date = false))))),
    CONSTRAINT chk_seller_form_fields_validation_object CHECK ((jsonb_typeof(validation_rules_json) = 'object'::text)),
    CONSTRAINT chk_seller_form_fields_value_bounds CHECK (((min_value IS NULL) OR (max_value IS NULL) OR (min_value <= max_value))),
    CONSTRAINT chk_seller_form_fields_value_types CHECK ((((min_value IS NULL) AND (max_value IS NULL)) OR (field_type = 'NUMBER'::text))),
    CONSTRAINT chk_seller_form_fields_verif_instr_len CHECK (((verification_instructions IS NULL) OR (char_length(verification_instructions) <= 2000))),
    CONSTRAINT chk_seller_form_fields_vis_rule_object CHECK (((visibility_rule_json IS NULL) OR (jsonb_typeof(visibility_rule_json) = 'object'::text))),
    CONSTRAINT seller_registration_form_fields_pkey PRIMARY KEY (id),
    CONSTRAINT uq_seller_form_fields_ver_sec_id UNIQUE (form_version_id, section_id, id)
);
ALTER TABLE public.seller_registration_form_fields ADD CONSTRAINT fk_seller_form_fields_parent FOREIGN KEY (form_version_id, section_id, parent_field_id) REFERENCES seller_registration_form_fields(form_version_id, section_id, id) ON DELETE CASCADE;
ALTER TABLE public.seller_registration_form_fields ADD CONSTRAINT fk_seller_form_fields_section FOREIGN KEY (form_version_id, section_id) REFERENCES seller_registration_form_sections(form_version_id, id) ON DELETE CASCADE;
ALTER TABLE public.seller_registration_form_fields ADD CONSTRAINT seller_registration_form_fields_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.seller_registration_form_fields ADD CONSTRAINT seller_registration_form_fields_form_version_id_fkey FOREIGN KEY (form_version_id) REFERENCES seller_registration_form_versions(id) ON DELETE CASCADE;
ALTER TABLE public.seller_registration_form_fields ADD CONSTRAINT seller_registration_form_fields_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE INDEX idx_seller_form_fields_parent ON public.seller_registration_form_fields USING btree (parent_field_id, display_order, id) WHERE (parent_field_id IS NOT NULL);
CREATE INDEX idx_seller_form_fields_section_order ON public.seller_registration_form_fields USING btree (form_version_id, section_id, parent_field_id, display_order, id);
CREATE UNIQUE INDEX seller_registration_form_fields_pkey ON public.seller_registration_form_fields USING btree (id);
CREATE UNIQUE INDEX uq_seller_form_fields_child_code ON public.seller_registration_form_fields USING btree (form_version_id, parent_field_id, lower(field_code)) WHERE (parent_field_id IS NOT NULL);
CREATE UNIQUE INDEX uq_seller_form_fields_top_code ON public.seller_registration_form_fields USING btree (form_version_id, lower(field_code)) WHERE (parent_field_id IS NULL);
CREATE UNIQUE INDEX uq_seller_form_fields_ver_sec_id ON public.seller_registration_form_fields USING btree (form_version_id, section_id, id);
CREATE TRIGGER trg_seller_form_fields_guard BEFORE INSERT OR DELETE OR UPDATE ON public.seller_registration_form_fields FOR EACH ROW EXECUTE FUNCTION fn_seller_form_fields_guard();

CREATE TABLE public.seller_registration_form_sections (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    form_version_id uuid NOT NULL,
    section_code text NOT NULL,
    title text NOT NULL,
    description text,
    display_order integer DEFAULT 0 NOT NULL,
    is_enabled boolean DEFAULT true NOT NULL,
    visibility_rule_json jsonb,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_seller_form_sections_code_format CHECK ((section_code ~ '^[a-z0-9_]{2,64}$'::text)),
    CONSTRAINT chk_seller_form_sections_desc_len CHECK (((description IS NULL) OR (char_length(description) <= 2000))),
    CONSTRAINT chk_seller_form_sections_order_nonneg CHECK ((display_order >= 0)),
    CONSTRAINT chk_seller_form_sections_title_nonblank CHECK (((char_length(btrim(title)) >= 1) AND (char_length(btrim(title)) <= 120))),
    CONSTRAINT chk_seller_form_sections_vis_rule_object CHECK (((visibility_rule_json IS NULL) OR (jsonb_typeof(visibility_rule_json) = 'object'::text))),
    CONSTRAINT seller_registration_form_sections_pkey PRIMARY KEY (id),
    CONSTRAINT uq_seller_form_sections_ver_id UNIQUE (form_version_id, id)
);
ALTER TABLE public.seller_registration_form_sections ADD CONSTRAINT seller_registration_form_sections_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.seller_registration_form_sections ADD CONSTRAINT seller_registration_form_sections_form_version_id_fkey FOREIGN KEY (form_version_id) REFERENCES seller_registration_form_versions(id) ON DELETE CASCADE;
ALTER TABLE public.seller_registration_form_sections ADD CONSTRAINT seller_registration_form_sections_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE INDEX idx_seller_form_sections_order ON public.seller_registration_form_sections USING btree (form_version_id, display_order, id);
CREATE UNIQUE INDEX seller_registration_form_sections_pkey ON public.seller_registration_form_sections USING btree (id);
CREATE UNIQUE INDEX uq_seller_form_sections_code ON public.seller_registration_form_sections USING btree (form_version_id, lower(section_code));
CREATE UNIQUE INDEX uq_seller_form_sections_ver_id ON public.seller_registration_form_sections USING btree (form_version_id, id);
CREATE TRIGGER trg_seller_form_sections_draft_only BEFORE INSERT OR DELETE OR UPDATE ON public.seller_registration_form_sections FOR EACH ROW EXECUTE FUNCTION fn_seller_form_sections_draft_only();

CREATE TABLE public.seller_registration_form_versions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    form_code text DEFAULT 'seller_registration'::text NOT NULL,
    version_number integer NOT NULL,
    title text NOT NULL,
    description text,
    status text DEFAULT 'DRAFT'::text NOT NULL,
    is_active boolean DEFAULT false NOT NULL,
    cloned_from_version_id uuid,
    schema_sha256 text,
    version_lock integer DEFAULT 1 NOT NULL,
    created_by uuid,
    updated_by uuid,
    published_by uuid,
    published_at timestamp with time zone,
    archived_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_seller_form_versions_code_format CHECK ((form_code ~ '^[a-z0-9_]{2,64}$'::text)),
    CONSTRAINT chk_seller_form_versions_desc_len CHECK (((description IS NULL) OR (char_length(description) <= 2000))),
    CONSTRAINT chk_seller_form_versions_lifecycle CHECK ((((status = 'DRAFT'::text) AND (is_active = false) AND (published_at IS NULL) AND (archived_at IS NULL)) OR ((status = 'PUBLISHED'::text) AND (published_at IS NOT NULL) AND (archived_at IS NULL)) OR ((status = 'ARCHIVED'::text) AND (is_active = false) AND (archived_at IS NOT NULL)))),
    CONSTRAINT chk_seller_form_versions_lock_pos CHECK ((version_lock >= 1)),
    CONSTRAINT chk_seller_form_versions_num_pos CHECK ((version_number >= 1)),
    CONSTRAINT chk_seller_form_versions_sha256 CHECK (((schema_sha256 IS NULL) OR (schema_sha256 ~ '^[0-9a-f]{64}$'::text))),
    CONSTRAINT chk_seller_form_versions_status CHECK ((status = ANY (ARRAY['DRAFT'::text, 'PUBLISHED'::text, 'ARCHIVED'::text]))),
    CONSTRAINT chk_seller_form_versions_title_nonblank CHECK (((char_length(btrim(title)) >= 1) AND (char_length(btrim(title)) <= 160))),
    CONSTRAINT seller_registration_form_versions_pkey PRIMARY KEY (id),
    CONSTRAINT uq_seller_form_versions_code_num UNIQUE (form_code, version_number)
);
ALTER TABLE public.seller_registration_form_versions ADD CONSTRAINT seller_registration_form_versions_cloned_from_version_id_fkey FOREIGN KEY (cloned_from_version_id) REFERENCES seller_registration_form_versions(id) ON DELETE RESTRICT;
ALTER TABLE public.seller_registration_form_versions ADD CONSTRAINT seller_registration_form_versions_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.seller_registration_form_versions ADD CONSTRAINT seller_registration_form_versions_published_by_fkey FOREIGN KEY (published_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.seller_registration_form_versions ADD CONSTRAINT seller_registration_form_versions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE INDEX idx_seller_form_versions_code_status ON public.seller_registration_form_versions USING btree (form_code, status, version_number DESC);
CREATE UNIQUE INDEX seller_registration_form_versions_pkey ON public.seller_registration_form_versions USING btree (id);
CREATE UNIQUE INDEX uq_seller_form_versions_code_num ON public.seller_registration_form_versions USING btree (form_code, version_number);
CREATE UNIQUE INDEX uq_seller_form_versions_single_active ON public.seller_registration_form_versions USING btree (form_code) WHERE ((status = 'PUBLISHED'::text) AND (is_active = true));
CREATE UNIQUE INDEX uq_seller_form_versions_single_draft ON public.seller_registration_form_versions USING btree (form_code) WHERE (status = 'DRAFT'::text);
CREATE TRIGGER trg_seller_form_versions_immutability BEFORE DELETE OR UPDATE ON public.seller_registration_form_versions FOR EACH ROW EXECUTE FUNCTION fn_seller_form_versions_immutability();

CREATE TABLE public.seller_registration_verification_history (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    application_id uuid NOT NULL,
    verification_id uuid,
    target_type text NOT NULL,
    field_path text NOT NULL,
    document_id uuid,
    actor_user_id uuid,
    event_type text NOT NULL,
    old_status text,
    new_status text NOT NULL,
    verified_value_sha256 text,
    notes text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    fingerprint_key_version text,
    CONSTRAINT chk_seller_reg_verif_hist_event CHECK ((event_type = ANY (ARRAY['REVIEW_DECISION'::text, 'AUTO_INVALIDATED'::text, 'CORRECTION_REQUESTED'::text]))),
    CONSTRAINT chk_seller_reg_verif_hist_new_st CHECK ((new_status = ANY (ARRAY['PENDING'::text, 'VERIFIED'::text, 'REJECTED'::text, 'CORRECTION_REQUIRED'::text, 'NOT_APPLICABLE'::text]))),
    CONSTRAINT chk_seller_reg_verif_hist_target CHECK ((target_type = ANY (ARRAY['FIELD'::text, 'DOCUMENT'::text]))),
    CONSTRAINT seller_registration_verification_history_pkey PRIMARY KEY (id)
);
ALTER TABLE public.seller_registration_verification_history ADD CONSTRAINT seller_registration_verification_history_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.seller_registration_verification_history ADD CONSTRAINT seller_registration_verification_history_application_id_fkey FOREIGN KEY (application_id) REFERENCES seller_registration_applications(id) ON DELETE RESTRICT;
ALTER TABLE public.seller_registration_verification_history ADD CONSTRAINT seller_registration_verification_history_document_id_fkey FOREIGN KEY (document_id) REFERENCES seller_registration_application_documents(id) ON DELETE SET NULL;
ALTER TABLE public.seller_registration_verification_history ADD CONSTRAINT seller_registration_verification_history_verification_id_fkey FOREIGN KEY (verification_id) REFERENCES seller_registration_application_verifications(id) ON DELETE SET NULL;
CREATE INDEX idx_seller_reg_verif_hist_app_time ON public.seller_registration_verification_history USING btree (application_id, created_at DESC, id DESC);
CREATE UNIQUE INDEX seller_registration_verification_history_pkey ON public.seller_registration_verification_history USING btree (id);
CREATE TRIGGER trg_seller_reg_verif_hist_immutable BEFORE DELETE OR UPDATE ON public.seller_registration_verification_history FOR EACH ROW EXECUTE FUNCTION fn_seller_reg_verif_hist_immutable();

CREATE TABLE public.series_activities (
    id text NOT NULL,
    day_id text NOT NULL,
    name text NOT NULL,
    duration_minutes integer,
    exercise_id text,
    exercise_name text,
    exercise_thumbnail_url text,
    sets integer,
    reps integer,
    muscle_group text,
    sort_order integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    CONSTRAINT series_activities_pkey PRIMARY KEY (id)
);
ALTER TABLE public.series_activities ADD CONSTRAINT series_activities_day_id_fkey FOREIGN KEY (day_id) REFERENCES series_days(id) ON DELETE CASCADE;
CREATE INDEX idx_series_activities_day ON public.series_activities USING btree (day_id);
CREATE UNIQUE INDEX series_activities_pkey ON public.series_activities USING btree (id);

CREATE TABLE public.series_days (
    id text NOT NULL,
    week_id text NOT NULL,
    day_number integer NOT NULL,
    total_duration_minutes integer,
    is_unlocked_by_default boolean DEFAULT false NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    CONSTRAINT series_days_pkey PRIMARY KEY (id)
);
ALTER TABLE public.series_days ADD CONSTRAINT series_days_week_id_fkey FOREIGN KEY (week_id) REFERENCES series_weeks(id) ON DELETE CASCADE;
CREATE INDEX idx_series_days_week ON public.series_days USING btree (week_id);
CREATE UNIQUE INDEX series_days_pkey ON public.series_days USING btree (id);

CREATE TABLE public.series_programs (
    id text NOT NULL,
    title text NOT NULL,
    difficulty text,
    total_weeks integer,
    description text,
    icon_url text,
    is_active boolean DEFAULT true NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    metadata jsonb,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    CONSTRAINT series_programs_pkey PRIMARY KEY (id)
);
CREATE INDEX idx_series_programs_active_sort ON public.series_programs USING btree (is_active, sort_order);
CREATE UNIQUE INDEX series_programs_pkey ON public.series_programs USING btree (id);

CREATE TABLE public.series_weeks (
    id text NOT NULL,
    program_id text NOT NULL,
    week_number integer NOT NULL,
    difficulty text,
    days_count integer,
    duration_range text,
    sort_order integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    CONSTRAINT series_weeks_pkey PRIMARY KEY (id)
);
ALTER TABLE public.series_weeks ADD CONSTRAINT series_weeks_program_id_fkey FOREIGN KEY (program_id) REFERENCES series_programs(id) ON DELETE CASCADE;
CREATE INDEX idx_series_weeks_program ON public.series_weeks USING btree (program_id);
CREATE UNIQUE INDEX series_weeks_pkey ON public.series_weeks USING btree (id);

CREATE TABLE public.sharing_audit_log (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    expert_id uuid NOT NULL,
    action text NOT NULL,
    detail text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT sharing_audit_log_pkey PRIMARY KEY (id)
);
CREATE INDEX idx_sharing_audit_log_created_at ON public.sharing_audit_log USING btree (created_at);
CREATE INDEX idx_sharing_audit_log_user_id ON public.sharing_audit_log USING btree (user_id);
CREATE UNIQUE INDEX sharing_audit_log_pkey ON public.sharing_audit_log USING btree (id);

CREATE TABLE public.silver_club_memberships (
    user_id uuid NOT NULL,
    claimed_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT silver_club_memberships_pkey PRIMARY KEY (user_id)
);
ALTER TABLE public.silver_club_memberships ADD CONSTRAINT silver_club_memberships_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX silver_club_memberships_pkey ON public.silver_club_memberships USING btree (user_id);

CREATE TABLE public.snapshots (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    author_id uuid NOT NULL,
    image_url text NOT NULL,
    caption text DEFAULT ''::text,
    target text NOT NULL,
    target_id uuid,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT snapshots_target_check CHECK ((target = ANY (ARRAY['TRIBE'::text, 'COMMUNITY'::text, 'PERSONAL'::text]))),
    CONSTRAINT snapshots_pkey PRIMARY KEY (id)
);
CREATE INDEX idx_snapshots_author ON public.snapshots USING btree (author_id);
CREATE INDEX idx_snapshots_author_created ON public.snapshots USING btree (author_id, created_at DESC);
CREATE INDEX idx_snapshots_created ON public.snapshots USING btree (created_at DESC);
CREATE INDEX idx_snapshots_created_at ON public.snapshots USING btree (created_at);
CREATE INDEX idx_snapshots_target ON public.snapshots USING btree (target, target_id);
CREATE INDEX idx_snapshots_target_created ON public.snapshots USING btree (target, created_at DESC);
CREATE INDEX idx_snapshots_target_id ON public.snapshots USING btree (target, target_id, created_at DESC);
CREATE UNIQUE INDEX snapshots_pkey ON public.snapshots USING btree (id);

CREATE TABLE public.stories (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    caption text DEFAULT ''::text NOT NULL,
    audience text NOT NULL,
    image_urls jsonb DEFAULT '[]'::jsonb NOT NULL,
    location text,
    likes_count integer DEFAULT 0 NOT NULL,
    fire_count integer DEFAULT 0 NOT NULL,
    comments_count integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    expires_at timestamp with time zone,
    deleted_at timestamp with time zone,
    comments_disabled boolean DEFAULT false NOT NULL,
    hide_likes boolean DEFAULT false NOT NULL,
    CONSTRAINT stories_audience_check CHECK ((audience = ANY (ARRAY['friends'::text, 'discover'::text, 'challenges'::text]))),
    CONSTRAINT stories_comments_count_check CHECK ((comments_count >= 0)),
    CONSTRAINT stories_fire_count_check CHECK ((fire_count >= 0)),
    CONSTRAINT stories_likes_count_check CHECK ((likes_count >= 0)),
    CONSTRAINT stories_pkey PRIMARY KEY (id)
);
ALTER TABLE public.stories ADD CONSTRAINT stories_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX idx_stories_audience_created ON public.stories USING btree (audience, created_at DESC) WHERE (deleted_at IS NULL);
CREATE INDEX idx_stories_comments_disabled ON public.stories USING btree (id) WHERE (comments_disabled = true);
CREATE INDEX idx_stories_created_at ON public.stories USING btree (created_at);
CREATE INDEX idx_stories_discovery_active_created ON public.stories USING btree (created_at DESC, id DESC) INCLUDE (audience, expires_at, likes_count, fire_count, comments_count) WHERE ((deleted_at IS NULL) AND (audience = ANY (ARRAY['discover'::text, 'challenges'::text])));
CREATE INDEX idx_stories_user_created ON public.stories USING btree (user_id, created_at DESC) WHERE (deleted_at IS NULL);
CREATE INDEX idx_stories_user_id ON public.stories USING btree (user_id);
CREATE INDEX idx_stories_user_latest_active ON public.stories USING btree (user_id, created_at DESC, id DESC) INCLUDE (expires_at, audience) WHERE (deleted_at IS NULL);
CREATE UNIQUE INDEX stories_pkey ON public.stories USING btree (id);
CREATE TRIGGER trg_stories_updated BEFORE UPDATE ON public.stories FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

CREATE TABLE public.story_comments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    story_id uuid NOT NULL,
    user_id uuid NOT NULL,
    text text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT story_comments_text_check CHECK ((length(TRIM(BOTH FROM text)) > 0)),
    CONSTRAINT story_comments_pkey PRIMARY KEY (id)
);
ALTER TABLE public.story_comments ADD CONSTRAINT story_comments_story_id_fkey FOREIGN KEY (story_id) REFERENCES stories(id) ON DELETE CASCADE;
ALTER TABLE public.story_comments ADD CONSTRAINT story_comments_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX idx_story_comments_created_at ON public.story_comments USING btree (created_at);
CREATE INDEX idx_story_comments_created_story ON public.story_comments USING btree (created_at DESC, story_id);
CREATE INDEX idx_story_comments_story_created ON public.story_comments USING btree (story_id, created_at);
CREATE INDEX idx_story_comments_user_id ON public.story_comments USING btree (user_id);
CREATE UNIQUE INDEX story_comments_pkey ON public.story_comments USING btree (id);

CREATE TABLE public.story_fires (
    story_id uuid NOT NULL,
    user_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT story_fires_pkey PRIMARY KEY (story_id, user_id)
);
ALTER TABLE public.story_fires ADD CONSTRAINT story_fires_story_id_fkey FOREIGN KEY (story_id) REFERENCES stories(id) ON DELETE CASCADE;
ALTER TABLE public.story_fires ADD CONSTRAINT story_fires_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX idx_story_fires_created_at ON public.story_fires USING btree (created_at);
CREATE INDEX idx_story_fires_created_story ON public.story_fires USING btree (created_at DESC, story_id);
CREATE INDEX idx_story_fires_user ON public.story_fires USING btree (user_id);
CREATE INDEX idx_story_fires_user_id ON public.story_fires USING btree (user_id);
CREATE UNIQUE INDEX story_fires_pkey ON public.story_fires USING btree (story_id, user_id);

CREATE TABLE public.story_likes (
    story_id uuid NOT NULL,
    user_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT story_likes_pkey PRIMARY KEY (story_id, user_id)
);
ALTER TABLE public.story_likes ADD CONSTRAINT story_likes_story_id_fkey FOREIGN KEY (story_id) REFERENCES stories(id) ON DELETE CASCADE;
ALTER TABLE public.story_likes ADD CONSTRAINT story_likes_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX idx_story_likes_created_at ON public.story_likes USING btree (created_at);
CREATE INDEX idx_story_likes_created_story ON public.story_likes USING btree (created_at DESC, story_id);
CREATE INDEX idx_story_likes_user ON public.story_likes USING btree (user_id);
CREATE INDEX idx_story_likes_user_id ON public.story_likes USING btree (user_id);
CREATE UNIQUE INDEX story_likes_pkey ON public.story_likes USING btree (story_id, user_id);

CREATE TABLE public.tf_browse_items (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    title varchar(255) NOT NULL,
    description text,
    duration_mins integer NOT NULL,
    intensity_level intensity_level_type NOT NULL,
    tag item_tag_type NOT NULL,
    workout_type workout_type_tab,
    hero_image_url varchar(1024),
    is_featured boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT now(),
    plan_id uuid,
    CONSTRAINT tf_browse_items_pkey PRIMARY KEY (id)
);
ALTER TABLE public.tf_browse_items ADD CONSTRAINT tf_browse_items_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES tf_workout_plans(id) ON DELETE SET NULL;
CREATE INDEX idx_tf_browse_items_created_at ON public.tf_browse_items USING btree (created_at);
CREATE UNIQUE INDEX tf_browse_items_pkey ON public.tf_browse_items USING btree (id);

CREATE TABLE public.tf_day_exercises (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    day_id uuid NOT NULL,
    exercise_id uuid NOT NULL,
    sort_order integer DEFAULT 0,
    reps_override integer,
    sets_override integer,
    CONSTRAINT tf_day_exercises_pkey PRIMARY KEY (id)
);
ALTER TABLE public.tf_day_exercises ADD CONSTRAINT tf_day_exercises_day_id_fkey FOREIGN KEY (day_id) REFERENCES tf_workout_days(id) ON DELETE CASCADE;
ALTER TABLE public.tf_day_exercises ADD CONSTRAINT tf_day_exercises_exercise_id_fkey FOREIGN KEY (exercise_id) REFERENCES tf_exercises(id) ON DELETE CASCADE;
CREATE INDEX idx_tf_day_exercises_day_id ON public.tf_day_exercises USING btree (day_id);
CREATE UNIQUE INDEX tf_day_exercises_pkey ON public.tf_day_exercises USING btree (id);

CREATE TABLE public.tf_exercises (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    name varchar(255) NOT NULL,
    description text,
    reps integer DEFAULT 12 NOT NULL,
    sets integer DEFAULT 3 NOT NULL,
    thumbnail_uri varchar(1024),
    muscle_group muscle_group_type,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT tf_exercises_pkey PRIMARY KEY (id)
);
CREATE INDEX idx_tf_exercises_created_at ON public.tf_exercises USING btree (created_at);
CREATE UNIQUE INDEX tf_exercises_pkey ON public.tf_exercises USING btree (id);

CREATE TABLE public.tf_user_favorites (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    user_id uuid NOT NULL,
    item_id uuid NOT NULL,
    item_type varchar(20) NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT tf_user_favorites_pkey PRIMARY KEY (id),
    CONSTRAINT tf_user_favorites_user_id_item_id_item_type_key UNIQUE (user_id, item_id, item_type)
);
CREATE INDEX idx_tf_user_favorites_created_at ON public.tf_user_favorites USING btree (created_at);
CREATE INDEX idx_tf_user_favorites_user_id ON public.tf_user_favorites USING btree (user_id);
CREATE UNIQUE INDEX tf_user_favorites_pkey ON public.tf_user_favorites USING btree (id);
CREATE UNIQUE INDEX tf_user_favorites_user_id_item_id_item_type_key ON public.tf_user_favorites USING btree (user_id, item_id, item_type);

CREATE TABLE public.tf_workout_days (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    plan_id uuid NOT NULL,
    day_number integer NOT NULL,
    label varchar(100) NOT NULL,
    muscle_group muscle_group_type,
    is_rest_day boolean DEFAULT false,
    CONSTRAINT tf_workout_days_pkey PRIMARY KEY (id)
);
ALTER TABLE public.tf_workout_days ADD CONSTRAINT tf_workout_days_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES tf_workout_plans(id) ON DELETE CASCADE;
CREATE INDEX idx_tf_workout_days_plan_id ON public.tf_workout_days USING btree (plan_id);
CREATE UNIQUE INDEX tf_workout_days_pkey ON public.tf_workout_days USING btree (id);

CREATE TABLE public.tf_workout_plans (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    title varchar(255) NOT NULL,
    split_type split_type_enum NOT NULL,
    hero_image_uri varchar(1024),
    created_at timestamp with time zone DEFAULT now(),
    user_id uuid,
    CONSTRAINT tf_workout_plans_pkey PRIMARY KEY (id)
);
ALTER TABLE public.tf_workout_plans ADD CONSTRAINT tf_workout_plans_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX idx_tf_workout_plans_created_at ON public.tf_workout_plans USING btree (created_at);
CREATE INDEX idx_tf_workout_plans_user_id ON public.tf_workout_plans USING btree (user_id);
CREATE UNIQUE INDEX tf_workout_plans_pkey ON public.tf_workout_plans USING btree (id);

CREATE TABLE public.thought_assets (
    asset_code text NOT NULL,
    category_id text NOT NULL,
    signal_id text NOT NULL,
    sequence_number integer NOT NULL,
    asset_url text NOT NULL,
    asset_format text NOT NULL,
    description text,
    linked_thought_id text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT thought_assets_code_check CHECK ((asset_code ~ '^[A-Z]{2,8}[0-9]{3}$'::text)),
    CONSTRAINT thought_assets_format_check CHECK ((asset_format = ANY (ARRAY['svg'::text, 'lottie'::text]))),
    CONSTRAINT thought_assets_pkey PRIMARY KEY (asset_code)
);
ALTER TABLE public.thought_assets ADD CONSTRAINT thought_assets_linked_thought_fkey FOREIGN KEY (linked_thought_id) REFERENCES thoughts(thought_external_id) ON DELETE SET NULL;
CREATE INDEX idx_thought_assets_created_at ON public.thought_assets USING btree (created_at);
CREATE INDEX idx_thought_assets_linked ON public.thought_assets USING btree (linked_thought_id);
CREATE UNIQUE INDEX thought_assets_pkey ON public.thought_assets USING btree (asset_code);
CREATE TRIGGER trg_thought_assets_updated_at BEFORE UPDATE ON public.thought_assets FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE public.thought_categories (
    category_id text NOT NULL,
    category_name text NOT NULL,
    slug text NOT NULL,
    sort_order integer,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT thought_categories_category_id_check CHECK ((category_id ~ '^[A-Z]{1,4}$'::text)),
    CONSTRAINT thought_categories_pkey PRIMARY KEY (category_id)
);
CREATE INDEX idx_thought_categories_created_at ON public.thought_categories USING btree (created_at);
CREATE UNIQUE INDEX thought_categories_pkey ON public.thought_categories USING btree (category_id);
CREATE TRIGGER trg_thought_categories_updated_at BEFORE UPDATE ON public.thought_categories FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE public.thought_signals (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    category_id text NOT NULL,
    signal_id text NOT NULL,
    signal_name text NOT NULL,
    slug text NOT NULL,
    theme_color text,
    image_url text,
    image_format text,
    sort_order integer,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT thought_signals_image_format_check CHECK (((image_format IS NULL) OR (image_format = ANY (ARRAY['svg'::text, 'lottie'::text])))),
    CONSTRAINT thought_signals_signal_id_check CHECK ((signal_id ~ '^[A-Z]{1,4}$'::text)),
    CONSTRAINT thought_signals_pkey PRIMARY KEY (id),
    CONSTRAINT thought_signals_category_id_signal_id_key UNIQUE (category_id, signal_id)
);
ALTER TABLE public.thought_signals ADD CONSTRAINT thought_signals_category_id_fkey FOREIGN KEY (category_id) REFERENCES thought_categories(category_id) ON DELETE CASCADE;
CREATE INDEX idx_thought_signals_category ON public.thought_signals USING btree (category_id);
CREATE INDEX idx_thought_signals_created_at ON public.thought_signals USING btree (created_at);
CREATE UNIQUE INDEX thought_signals_category_id_signal_id_key ON public.thought_signals USING btree (category_id, signal_id);
CREATE UNIQUE INDEX thought_signals_pkey ON public.thought_signals USING btree (id);
CREATE TRIGGER trg_thought_signals_updated_at BEFORE UPDATE ON public.thought_signals FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE public.thoughts (
    thought_external_id text NOT NULL,
    category_id text NOT NULL,
    signal_id text NOT NULL,
    thought_title text NOT NULL,
    ground text NOT NULL,
    reframe text NOT NULL,
    release text NOT NULL,
    take_action text NOT NULL,
    take_action_shape text NOT NULL,
    take_action_light_color text NOT NULL,
    take_action_dark_color text NOT NULL,
    asset_code text NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT thoughts_dark_color_check CHECK ((take_action_dark_color ~ '^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$'::text)),
    CONSTRAINT thoughts_light_color_check CHECK ((take_action_light_color ~ '^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$'::text)),
    CONSTRAINT thoughts_take_action_shape_check CHECK ((take_action_shape = ANY (ARRAY['workspace_rectangle'::text, 'relationship_ellipse'::text]))),
    CONSTRAINT thoughts_pkey PRIMARY KEY (thought_external_id),
    CONSTRAINT thoughts_asset_code_key UNIQUE (asset_code)
);
ALTER TABLE public.thoughts ADD CONSTRAINT thoughts_category_id_fkey FOREIGN KEY (category_id) REFERENCES thought_categories(category_id) ON DELETE CASCADE;
ALTER TABLE public.thoughts ADD CONSTRAINT thoughts_category_id_signal_id_fkey FOREIGN KEY (category_id, signal_id) REFERENCES thought_signals(category_id, signal_id) ON DELETE CASCADE;
CREATE INDEX idx_thoughts_asset_code ON public.thoughts USING btree (asset_code);
CREATE INDEX idx_thoughts_category_signal ON public.thoughts USING btree (category_id, signal_id) WHERE is_active;
CREATE INDEX idx_thoughts_created_at ON public.thoughts USING btree (created_at);
CREATE UNIQUE INDEX thoughts_asset_code_key ON public.thoughts USING btree (asset_code);
CREATE UNIQUE INDEX thoughts_pkey ON public.thoughts USING btree (thought_external_id);
CREATE TRIGGER trg_thoughts_updated_at BEFORE UPDATE ON public.thoughts FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE public.tribe_access_policy (
    tribe_id uuid NOT NULL,
    discovery_visibility text DEFAULT 'LISTED'::text NOT NULL,
    content_visibility text DEFAULT 'MEMBERS_ONLY'::text NOT NULL,
    join_policy text DEFAULT 'FOLLOW_TRIBE_PRIVACY'::text NOT NULL,
    posting_policy text DEFAULT 'MEMBERS_ONLY'::text NOT NULL,
    comment_policy text DEFAULT 'MEMBERS_ONLY'::text NOT NULL,
    media_visibility text DEFAULT 'MEMBERS_ONLY'::text NOT NULL,
    status text DEFAULT 'ACTIVE'::text NOT NULL,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT tribe_access_policy_check CHECK (((content_visibility <> 'PUBLIC'::text) OR (media_visibility = 'PUBLIC'::text))),
    CONSTRAINT tribe_access_policy_check1 CHECK (((content_visibility <> 'MEMBERS_ONLY'::text) OR (media_visibility = 'MEMBERS_ONLY'::text))),
    CONSTRAINT tribe_access_policy_check2 CHECK (((status <> 'ARCHIVED'::text) OR (join_policy <> 'OPEN'::text))),
    CONSTRAINT tribe_access_policy_comment_policy_check CHECK ((comment_policy = ANY (ARRAY['MEMBERS_ONLY'::text, 'ADMINS_ONLY'::text, 'DISABLED'::text]))),
    CONSTRAINT tribe_access_policy_content_visibility_check CHECK ((content_visibility = ANY (ARRAY['PUBLIC'::text, 'MEMBERS_ONLY'::text]))),
    CONSTRAINT tribe_access_policy_discovery_visibility_check CHECK ((discovery_visibility = ANY (ARRAY['LISTED'::text, 'UNLISTED'::text, 'HIDDEN'::text]))),
    CONSTRAINT tribe_access_policy_join_policy_check CHECK ((join_policy = ANY (ARRAY['FOLLOW_TRIBE_PRIVACY'::text, 'OPEN'::text, 'APPROVAL'::text, 'INVITE_ONLY'::text]))),
    CONSTRAINT tribe_access_policy_media_visibility_check CHECK ((media_visibility = ANY (ARRAY['PUBLIC'::text, 'MEMBERS_ONLY'::text]))),
    CONSTRAINT tribe_access_policy_posting_policy_check CHECK ((posting_policy = ANY (ARRAY['MEMBERS_ONLY'::text, 'ADMINS_ONLY'::text, 'OWNER_ONLY'::text]))),
    CONSTRAINT tribe_access_policy_status_check CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'FROZEN'::text, 'SUSPENDED'::text, 'ARCHIVED'::text]))),
    CONSTRAINT tribe_access_policy_pkey PRIMARY KEY (tribe_id)
);
ALTER TABLE public.tribe_access_policy ADD CONSTRAINT tribe_access_policy_tribe_id_fkey FOREIGN KEY (tribe_id) REFERENCES tribes(id) ON DELETE CASCADE;
ALTER TABLE public.tribe_access_policy ADD CONSTRAINT tribe_access_policy_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES profiles(id) ON DELETE SET NULL;
CREATE INDEX ix_tribe_access_discover ON public.tribe_access_policy USING btree (discovery_visibility, status);
CREATE UNIQUE INDEX tribe_access_policy_pkey ON public.tribe_access_policy USING btree (tribe_id);

CREATE TABLE public.tribe_archetypes (
    archetype_key text NOT NULL,
    tribe_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT valid_archetype_key CHECK ((archetype_key = ANY (ARRAY['metabolic_rebuilder'::text, 'super_movers'::text, 'yoga_harmonizer'::text, 'recomp_rebel'::text, 'mystic_hybrids'::text]))),
    CONSTRAINT tribe_archetypes_pkey PRIMARY KEY (archetype_key),
    CONSTRAINT tribe_archetypes_tribe_id_key UNIQUE (tribe_id)
);
ALTER TABLE public.tribe_archetypes ADD CONSTRAINT tribe_archetypes_tribe_id_fkey FOREIGN KEY (tribe_id) REFERENCES tribes(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX tribe_archetypes_pkey ON public.tribe_archetypes USING btree (archetype_key);
CREATE UNIQUE INDEX tribe_archetypes_tribe_id_key ON public.tribe_archetypes USING btree (tribe_id);

CREATE TABLE public.tribe_member_moderation (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    tribe_id uuid NOT NULL,
    user_id uuid NOT NULL,
    action text NOT NULL,
    status text DEFAULT 'ACTIVE'::text NOT NULL,
    effective_at timestamp with time zone DEFAULT now() NOT NULL,
    expires_at timestamp with time zone,
    revoked_at timestamp with time zone,
    reason text NOT NULL,
    actor_user_id uuid NOT NULL,
    moderation_case_id uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT tribe_member_moderation_action_check CHECK ((action = ANY (ARRAY['MUTE_POSTING'::text, 'MUTE_COMMENTING'::text, 'REMOVE'::text, 'BAN'::text]))),
    CONSTRAINT tribe_member_moderation_check CHECK (((expires_at IS NULL) OR (expires_at > effective_at))),
    CONSTRAINT tribe_member_moderation_check1 CHECK (((status <> 'REVOKED'::text) OR (revoked_at IS NOT NULL))),
    CONSTRAINT tribe_member_moderation_reason_check CHECK (((length(btrim(reason)) >= 3) AND (length(btrim(reason)) <= 2000))),
    CONSTRAINT tribe_member_moderation_status_check CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'REVOKED'::text, 'EXPIRED'::text]))),
    CONSTRAINT tribe_member_moderation_pkey PRIMARY KEY (id)
);
ALTER TABLE public.tribe_member_moderation ADD CONSTRAINT tribe_member_moderation_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
ALTER TABLE public.tribe_member_moderation ADD CONSTRAINT tribe_member_moderation_moderation_case_id_fkey FOREIGN KEY (moderation_case_id) REFERENCES moderation_cases(id) ON DELETE SET NULL;
ALTER TABLE public.tribe_member_moderation ADD CONSTRAINT tribe_member_moderation_tribe_id_fkey FOREIGN KEY (tribe_id) REFERENCES tribes(id) ON DELETE CASCADE;
ALTER TABLE public.tribe_member_moderation ADD CONSTRAINT tribe_member_moderation_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE INDEX ix_tribe_member_sanctions ON public.tribe_member_moderation USING btree (tribe_id, user_id, status, expires_at);
CREATE UNIQUE INDEX tribe_member_moderation_pkey ON public.tribe_member_moderation USING btree (id);
CREATE UNIQUE INDEX ux_tribe_member_active_action ON public.tribe_member_moderation USING btree (tribe_id, user_id, action) WHERE (status = 'ACTIVE'::text);

CREATE TABLE public.tribe_members (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    tribe_id uuid NOT NULL,
    user_id uuid NOT NULL,
    role text DEFAULT 'MEMBER'::text NOT NULL,
    status text DEFAULT 'JOINED'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT tribe_members_role_check CHECK ((role = ANY (ARRAY['OWNER'::text, 'ADMIN'::text, 'MEMBER'::text]))),
    CONSTRAINT tribe_members_status_check CHECK ((status = ANY (ARRAY['JOINED'::text, 'REQUESTED'::text, 'INVITED'::text]))),
    CONSTRAINT tribe_members_pkey PRIMARY KEY (id),
    CONSTRAINT tribe_members_tribe_id_user_id_key UNIQUE (tribe_id, user_id)
);
ALTER TABLE public.tribe_members ADD CONSTRAINT tribe_members_tribe_id_fkey FOREIGN KEY (tribe_id) REFERENCES tribes(id) ON DELETE CASCADE;
CREATE INDEX idx_tribe_members_created_at ON public.tribe_members USING btree (created_at);
CREATE INDEX idx_tribe_members_status ON public.tribe_members USING btree (status);
CREATE INDEX idx_tribe_members_tribe ON public.tribe_members USING btree (tribe_id);
CREATE INDEX idx_tribe_members_tribe_id ON public.tribe_members USING btree (tribe_id);
CREATE INDEX idx_tribe_members_tribe_user ON public.tribe_members USING btree (tribe_id, user_id);
CREATE INDEX idx_tribe_members_user ON public.tribe_members USING btree (user_id);
CREATE INDEX idx_tribe_members_user_id ON public.tribe_members USING btree (user_id);
CREATE UNIQUE INDEX tribe_members_pkey ON public.tribe_members USING btree (id);
CREATE UNIQUE INDEX tribe_members_tribe_id_user_id_key ON public.tribe_members USING btree (tribe_id, user_id);

CREATE TABLE public.tribe_membership_audit (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    tribe_id uuid NOT NULL,
    user_id uuid NOT NULL,
    actor_user_id uuid,
    event_type text NOT NULL,
    previous_status text,
    new_status text,
    reason text,
    event_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT tribe_membership_audit_event_type_check CHECK ((event_type = ANY (ARRAY['REQUESTED'::text, 'INVITED'::text, 'APPROVED'::text, 'REJECTED'::text, 'JOINED'::text, 'LEFT'::text, 'REMOVED'::text, 'BANNED'::text, 'UNBANNED'::text, 'ROLE_CHANGED'::text]))),
    CONSTRAINT tribe_membership_audit_pkey PRIMARY KEY (id)
);
ALTER TABLE public.tribe_membership_audit ADD CONSTRAINT tribe_membership_audit_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.tribe_membership_audit ADD CONSTRAINT tribe_membership_audit_tribe_id_fkey FOREIGN KEY (tribe_id) REFERENCES tribes(id) ON DELETE CASCADE;
ALTER TABLE public.tribe_membership_audit ADD CONSTRAINT tribe_membership_audit_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE INDEX ix_tribe_membership_audit ON public.tribe_membership_audit USING btree (tribe_id, user_id, event_at DESC);
CREATE UNIQUE INDEX tribe_membership_audit_pkey ON public.tribe_membership_audit USING btree (id);

CREATE TABLE public.tribe_posts (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    tribe_id uuid NOT NULL,
    user_id uuid NOT NULL,
    content text NOT NULL,
    media_url text,
    media_type text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT tribe_posts_pkey PRIMARY KEY (id)
);
ALTER TABLE public.tribe_posts ADD CONSTRAINT tribe_posts_tribe_id_fkey FOREIGN KEY (tribe_id) REFERENCES tribes(id) ON DELETE CASCADE;
CREATE INDEX idx_tribe_posts_created_at ON public.tribe_posts USING btree (created_at);
CREATE INDEX idx_tribe_posts_tribe_id ON public.tribe_posts USING btree (tribe_id);
CREATE INDEX idx_tribe_posts_user_id ON public.tribe_posts USING btree (user_id);
CREATE UNIQUE INDEX tribe_posts_pkey ON public.tribe_posts USING btree (id);

CREATE TABLE public.tribes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    description text,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    guidelines jsonb DEFAULT '[]'::jsonb,
    cover_image text,
    avatar_image text,
    privacy text DEFAULT 'PUBLIC'::text NOT NULL,
    member_count integer DEFAULT 1 NOT NULL,
    location text,
    goals jsonb DEFAULT '[]'::jsonb,
    CONSTRAINT tribes_privacy_check CHECK ((privacy = ANY (ARRAY['PUBLIC'::text, 'PRIVATE'::text, 'INVITE_ONLY'::text]))),
    CONSTRAINT tribes_pkey PRIMARY KEY (id)
);
CREATE INDEX idx_tribes_created_at ON public.tribes USING btree (created_at DESC);
CREATE INDEX idx_tribes_privacy ON public.tribes USING btree (privacy);
CREATE UNIQUE INDEX tribes_pkey ON public.tribes USING btree (id);

CREATE TABLE public.user_achievements (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    achievement_id uuid NOT NULL,
    unlock_key text NOT NULL,
    status text DEFAULT 'UNLOCKED'::text NOT NULL,
    progress_value numeric DEFAULT 0 NOT NULL,
    target_value numeric DEFAULT 1 NOT NULL,
    progress_percentage numeric DEFAULT 0 NOT NULL,
    coins_awarded integer DEFAULT 0 NOT NULL,
    xp_awarded integer DEFAULT 0 NOT NULL,
    coin_transaction_id uuid,
    xp_transaction_id uuid,
    unlocked_at timestamp with time zone DEFAULT now() NOT NULL,
    revoked_at timestamp with time zone,
    revoke_reason text,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    CONSTRAINT user_achievements_status_check CHECK ((status = ANY (ARRAY['UNLOCKED'::text, 'REVOKED'::text]))),
    CONSTRAINT user_achievements_pkey PRIMARY KEY (id),
    CONSTRAINT user_achievements_user_id_achievement_id_unlock_key_key UNIQUE (user_id, achievement_id, unlock_key)
);
ALTER TABLE public.user_achievements ADD CONSTRAINT user_achievements_achievement_id_fkey FOREIGN KEY (achievement_id) REFERENCES achievement_definitions(id) ON DELETE CASCADE;
ALTER TABLE public.user_achievements ADD CONSTRAINT user_achievements_coin_transaction_id_fkey FOREIGN KEY (coin_transaction_id) REFERENCES coin_transactions(id) ON DELETE SET NULL;
ALTER TABLE public.user_achievements ADD CONSTRAINT user_achievements_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
ALTER TABLE public.user_achievements ADD CONSTRAINT user_achievements_xp_transaction_id_fkey FOREIGN KEY (xp_transaction_id) REFERENCES xp_transactions(id) ON DELETE SET NULL;
CREATE INDEX idx_user_achievements_ach_status ON public.user_achievements USING btree (achievement_id, status);
CREATE INDEX idx_user_achievements_user_status ON public.user_achievements USING btree (user_id, status, unlocked_at DESC);
CREATE UNIQUE INDEX user_achievements_pkey ON public.user_achievements USING btree (id);
CREATE UNIQUE INDEX user_achievements_user_id_achievement_id_unlock_key_key ON public.user_achievements USING btree (user_id, achievement_id, unlock_key);

CREATE TABLE public.user_activity_log (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    masterclass_id uuid,
    module_id uuid,
    activity_type text DEFAULT 'page_view'::text NOT NULL,
    page_path text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_activity_log_pkey PRIMARY KEY (id)
);
ALTER TABLE public.user_activity_log ADD CONSTRAINT user_activity_log_masterclass_id_fkey FOREIGN KEY (masterclass_id) REFERENCES masterclasses(id);
ALTER TABLE public.user_activity_log ADD CONSTRAINT user_activity_log_module_id_fkey FOREIGN KEY (module_id) REFERENCES modules(id);
CREATE INDEX idx_activity_log_created_at ON public.user_activity_log USING btree (created_at);
CREATE INDEX idx_activity_log_masterclass ON public.user_activity_log USING btree (masterclass_id) WHERE (masterclass_id IS NOT NULL);
CREATE INDEX idx_activity_log_user ON public.user_activity_log USING btree (user_id, created_at);
CREATE INDEX idx_user_activity_log_created_at ON public.user_activity_log USING btree (created_at);
CREATE INDEX idx_user_activity_log_user ON public.user_activity_log USING btree (user_id, created_at DESC);
CREATE INDEX idx_user_activity_log_user_id ON public.user_activity_log USING btree (user_id);
CREATE UNIQUE INDEX user_activity_log_pkey ON public.user_activity_log USING btree (id);

CREATE TABLE public.user_blocks (
    blocker_user_id uuid NOT NULL,
    blocked_user_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_blocks_check CHECK ((blocker_user_id <> blocked_user_id)),
    CONSTRAINT user_blocks_pkey PRIMARY KEY (blocker_user_id, blocked_user_id)
);
ALTER TABLE public.user_blocks ADD CONSTRAINT user_blocks_blocked_user_id_fkey FOREIGN KEY (blocked_user_id) REFERENCES profiles(id) ON DELETE CASCADE;
ALTER TABLE public.user_blocks ADD CONSTRAINT user_blocks_blocker_user_id_fkey FOREIGN KEY (blocker_user_id) REFERENCES profiles(id) ON DELETE CASCADE;
CREATE INDEX ix_blocks_target ON public.user_blocks USING btree (blocked_user_id, blocker_user_id);
CREATE UNIQUE INDEX user_blocks_pkey ON public.user_blocks USING btree (blocker_user_id, blocked_user_id);

CREATE TABLE public.user_coin_wallets (
    user_id uuid NOT NULL,
    balance bigint DEFAULT 0 NOT NULL,
    lifetime_earned bigint DEFAULT 0 NOT NULL,
    lifetime_spent bigint DEFAULT 0 NOT NULL,
    lifetime_reversed bigint DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    outstanding_recovery_balance bigint DEFAULT 0 NOT NULL,
    wallet_storage_version text DEFAULT 'LEGACY_COMBINED'::text NOT NULL,
    wallet_migrated_at timestamp with time zone,
    gold_balance bigint,
    silver_balance bigint,
    lifetime_gold_earned bigint,
    lifetime_silver_earned bigint,
    lifetime_gold_spent bigint,
    lifetime_silver_spent bigint,
    lifetime_gold_reversed bigint,
    lifetime_silver_reversed bigint,
    outstanding_gold_recovery bigint,
    outstanding_silver_recovery bigint,
    CONSTRAINT chk_wallet_gold_balance_nonneg CHECK (((gold_balance IS NULL) OR (gold_balance >= 0))),
    CONSTRAINT chk_wallet_lifetime_gold_earned_nonneg CHECK (((lifetime_gold_earned IS NULL) OR (lifetime_gold_earned >= 0))),
    CONSTRAINT chk_wallet_lifetime_gold_reversed_nonneg CHECK (((lifetime_gold_reversed IS NULL) OR (lifetime_gold_reversed >= 0))),
    CONSTRAINT chk_wallet_lifetime_gold_spent_nonneg CHECK (((lifetime_gold_spent IS NULL) OR (lifetime_gold_spent >= 0))),
    CONSTRAINT chk_wallet_lifetime_silver_earned_nonneg CHECK (((lifetime_silver_earned IS NULL) OR (lifetime_silver_earned >= 0))),
    CONSTRAINT chk_wallet_lifetime_silver_reversed_nonneg CHECK (((lifetime_silver_reversed IS NULL) OR (lifetime_silver_reversed >= 0))),
    CONSTRAINT chk_wallet_lifetime_silver_spent_nonneg CHECK (((lifetime_silver_spent IS NULL) OR (lifetime_silver_spent >= 0))),
    CONSTRAINT chk_wallet_outstanding_gold_rec_nonneg CHECK (((outstanding_gold_recovery IS NULL) OR (outstanding_gold_recovery >= 0))),
    CONSTRAINT chk_wallet_outstanding_recovery_nonnegative CHECK ((outstanding_recovery_balance >= 0)),
    CONSTRAINT chk_wallet_outstanding_silver_rec_nonneg CHECK (((outstanding_silver_recovery IS NULL) OR (outstanding_silver_recovery >= 0))),
    CONSTRAINT chk_wallet_silver_balance_nonneg CHECK (((silver_balance IS NULL) OR (silver_balance >= 0))),
    CONSTRAINT chk_wallet_storage_mode_consistency CHECK ((((wallet_storage_version = 'LEGACY_COMBINED'::text) AND (wallet_migrated_at IS NULL)) OR ((wallet_storage_version = 'DENOMINATION_SPLIT'::text) AND (wallet_migrated_at IS NOT NULL) AND (gold_balance IS NOT NULL) AND (silver_balance IS NOT NULL) AND (lifetime_gold_earned IS NOT NULL) AND (lifetime_silver_earned IS NOT NULL) AND (lifetime_gold_spent IS NOT NULL) AND (lifetime_silver_spent IS NOT NULL) AND (lifetime_gold_reversed IS NOT NULL) AND (lifetime_silver_reversed IS NOT NULL) AND (outstanding_gold_recovery IS NOT NULL) AND (outstanding_silver_recovery IS NOT NULL)))),
    CONSTRAINT chk_wallet_storage_version CHECK ((wallet_storage_version = ANY (ARRAY['LEGACY_COMBINED'::text, 'DENOMINATION_SPLIT'::text]))),
    CONSTRAINT user_coin_wallets_balance_check CHECK ((balance >= 0)),
    CONSTRAINT user_coin_wallets_lifetime_earned_check CHECK ((lifetime_earned >= 0)),
    CONSTRAINT user_coin_wallets_lifetime_reversed_check CHECK ((lifetime_reversed >= 0)),
    CONSTRAINT user_coin_wallets_lifetime_spent_check CHECK ((lifetime_spent >= 0)),
    CONSTRAINT user_coin_wallets_pkey PRIMARY KEY (user_id)
);
CREATE UNIQUE INDEX user_coin_wallets_pkey ON public.user_coin_wallets USING btree (user_id);

CREATE TABLE public.user_daily_steps (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    activity_date date NOT NULL,
    step_count integer NOT NULL,
    source varchar(64) NOT NULL,
    timezone varchar(100) NOT NULL,
    recorded_at timestamp with time zone NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_user_daily_steps_nonnegative CHECK ((step_count >= 0)),
    CONSTRAINT chk_user_daily_steps_source CHECK (((source)::text = ANY (ARRAY[('HEALTH_CONNECT'::character varying)::text, ('APPLE_HEALTHKIT'::character varying)::text]))),
    CONSTRAINT chk_user_daily_steps_timezone CHECK ((btrim((timezone)::text) <> ''::text)),
    CONSTRAINT user_daily_steps_pkey PRIMARY KEY (id),
    CONSTRAINT uq_user_daily_steps_user_date UNIQUE (user_id, activity_date)
);
ALTER TABLE public.user_daily_steps ADD CONSTRAINT user_daily_steps_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
CREATE INDEX idx_user_daily_steps_activity_date ON public.user_daily_steps USING btree (activity_date);
CREATE INDEX idx_user_daily_steps_user_recorded_at ON public.user_daily_steps USING btree (user_id, recorded_at DESC);
CREATE UNIQUE INDEX uq_user_daily_steps_user_date ON public.user_daily_steps USING btree (user_id, activity_date);
CREATE UNIQUE INDEX user_daily_steps_pkey ON public.user_daily_steps USING btree (id);

CREATE TABLE public.user_documents (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    file_url text NOT NULL,
    file_type text DEFAULT 'pdf'::text NOT NULL,
    title text DEFAULT 'Untitled'::text NOT NULL,
    uploaded_at timestamp with time zone DEFAULT now() NOT NULL,
    is_encrypted boolean DEFAULT false NOT NULL,
    is_parsed boolean DEFAULT false NOT NULL,
    category text DEFAULT 'other_reports'::text NOT NULL,
    document_date date,
    CONSTRAINT user_documents_pkey PRIMARY KEY (id)
);
CREATE INDEX idx_user_documents_user ON public.user_documents USING btree (user_id);
CREATE INDEX idx_user_documents_user_id ON public.user_documents USING btree (user_id);
CREATE UNIQUE INDEX user_documents_pkey ON public.user_documents USING btree (id);

CREATE TABLE public.user_events (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    session_id uuid,
    inference_id uuid,
    event_type text NOT NULL,
    entity_type text,
    entity_id text,
    event_data jsonb DEFAULT '{}'::jsonb NOT NULL,
    source text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_events_pkey PRIMARY KEY (id)
);
ALTER TABLE public.user_events ADD CONSTRAINT user_events_inference_id_fkey FOREIGN KEY (inference_id) REFERENCES ai_inferences(id) ON DELETE SET NULL;
CREATE INDEX idx_user_events_inference ON public.user_events USING btree (inference_id);
CREATE INDEX idx_user_events_session_created ON public.user_events USING btree (session_id, created_at DESC);
CREATE INDEX idx_user_events_type_created ON public.user_events USING btree (event_type, created_at DESC);
CREATE INDEX idx_user_events_user_created ON public.user_events USING btree (user_id, created_at DESC);
CREATE UNIQUE INDEX user_events_pkey ON public.user_events USING btree (id);

CREATE TABLE public.user_follows (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    follower_id uuid NOT NULL,
    following_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_follows_pkey PRIMARY KEY (id),
    CONSTRAINT user_follows_follower_id_following_id_key UNIQUE (follower_id, following_id)
);
ALTER TABLE public.user_follows ADD CONSTRAINT user_follows_follower_id_fkey FOREIGN KEY (follower_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE public.user_follows ADD CONSTRAINT user_follows_following_id_fkey FOREIGN KEY (following_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX idx_user_follows_follower ON public.user_follows USING btree (follower_id);
CREATE INDEX idx_user_follows_following ON public.user_follows USING btree (following_id);
CREATE INDEX idx_user_follows_pair ON public.user_follows USING btree (follower_id, following_id);
CREATE UNIQUE INDEX user_follows_follower_id_following_id_key ON public.user_follows USING btree (follower_id, following_id);
CREATE UNIQUE INDEX user_follows_pkey ON public.user_follows USING btree (id);

CREATE TABLE public.user_identity_links (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    auth_user_id uuid NOT NULL,
    canonical_user_id uuid NOT NULL,
    identity_type text NOT NULL,
    normalized_identifier text,
    is_verified boolean DEFAULT false NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_identity_links_identity_type_check CHECK ((identity_type = ANY (ARRAY['email'::text, 'mobile'::text, 'canonical'::text, 'other'::text]))),
    CONSTRAINT user_identity_links_pkey PRIMARY KEY (id),
    CONSTRAINT user_identity_links_auth_user_unique UNIQUE (auth_user_id)
);
ALTER TABLE public.user_identity_links ADD CONSTRAINT user_identity_links_canonical_fk FOREIGN KEY (canonical_user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE INDEX idx_user_identity_links_canonical_user_id ON public.user_identity_links USING btree (canonical_user_id);
CREATE UNIQUE INDEX uq_user_identity_links_verified_identifier ON public.user_identity_links USING btree (identity_type, normalized_identifier) WHERE ((normalized_identifier IS NOT NULL) AND (is_verified = true) AND (is_active = true));
CREATE UNIQUE INDEX user_identity_links_auth_user_unique ON public.user_identity_links USING btree (auth_user_id);
CREATE UNIQUE INDEX user_identity_links_pkey ON public.user_identity_links USING btree (id);

CREATE TABLE public.user_leaderboard_preferences (
    user_id uuid NOT NULL,
    is_opted_in boolean DEFAULT true NOT NULL,
    display_mode text DEFAULT 'PUBLIC'::text NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_leaderboard_preferences_display_mode_check CHECK ((display_mode = ANY (ARRAY['PUBLIC'::text, 'ANONYMOUS'::text, 'HIDDEN'::text]))),
    CONSTRAINT user_leaderboard_preferences_pkey PRIMARY KEY (user_id)
);
ALTER TABLE public.user_leaderboard_preferences ADD CONSTRAINT user_leaderboard_preferences_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX user_leaderboard_preferences_pkey ON public.user_leaderboard_preferences USING btree (user_id);

CREATE TABLE public.user_masterclass_access (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    masterclass_id uuid NOT NULL,
    granted_at timestamp with time zone DEFAULT now() NOT NULL,
    granted_by uuid,
    CONSTRAINT user_masterclass_access_pkey PRIMARY KEY (id),
    CONSTRAINT user_masterclass_access_user_id_masterclass_id_key UNIQUE (user_id, masterclass_id)
);
ALTER TABLE public.user_masterclass_access ADD CONSTRAINT user_masterclass_access_masterclass_id_fkey FOREIGN KEY (masterclass_id) REFERENCES masterclasses(id) ON DELETE CASCADE;
CREATE INDEX idx_user_masterclass_access_user ON public.user_masterclass_access USING btree (user_id);
CREATE INDEX idx_user_masterclass_access_user_id ON public.user_masterclass_access USING btree (user_id);
CREATE UNIQUE INDEX user_masterclass_access_pkey ON public.user_masterclass_access USING btree (id);
CREATE UNIQUE INDEX user_masterclass_access_user_id_masterclass_id_key ON public.user_masterclass_access USING btree (user_id, masterclass_id);

CREATE TABLE public.user_mutes (
    muter_user_id uuid NOT NULL,
    muted_user_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_mutes_check CHECK ((muter_user_id <> muted_user_id)),
    CONSTRAINT user_mutes_pkey PRIMARY KEY (muter_user_id, muted_user_id)
);
ALTER TABLE public.user_mutes ADD CONSTRAINT user_mutes_muted_user_id_fkey FOREIGN KEY (muted_user_id) REFERENCES profiles(id) ON DELETE CASCADE;
ALTER TABLE public.user_mutes ADD CONSTRAINT user_mutes_muter_user_id_fkey FOREIGN KEY (muter_user_id) REFERENCES profiles(id) ON DELETE CASCADE;
CREATE INDEX ix_mutes_target ON public.user_mutes USING btree (muted_user_id, muter_user_id);
CREATE UNIQUE INDEX user_mutes_pkey ON public.user_mutes USING btree (muter_user_id, muted_user_id);

CREATE TABLE public.user_onboarding (
    user_id uuid NOT NULL,
    age_cat text,
    busy_lvl text,
    work_pat text,
    sit_hrs numeric(4,2),
    slp_hrs numeric(4,2),
    stress_lvl text,
    routine_obs ARRAY,
    hlth_goals ARRAY,
    join_goals ARRAY,
    tgt_wt numeric(6,2),
    pri_goal text,
    success_ind ARRAY,
    acc_pref ARRAY,
    hlth_issues ARRAY,
    prev_pri ARRAY,
    ex_limits ARRAY,
    doc_limits text,
    med_notes text,
    wo_freq text,
    wo_pref ARRAY,
    train_exp text,
    wo_days integer,
    wo_mins integer,
    equip ARRAY,
    wo_locs ARRAY,
    wo_time text,
    food_pref text,
    food_alg ARRAY,
    food_intol ARRAY,
    meal_pat text,
    eatout_freq text,
    food_obs ARRAY,
    hlth_data boolean,
    cgm_data boolean,
    wearables ARRAY,
    ver integer DEFAULT 1 NOT NULL,
    skipped ARRAY DEFAULT ARRAY[]::text[] NOT NULL,
    done_at timestamp with time zone,
    c_at timestamp with time zone DEFAULT now() NOT NULL,
    u_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT uo_sit_hrs_chk CHECK (((sit_hrs >= (0)::numeric) AND (sit_hrs <= (24)::numeric))),
    CONSTRAINT uo_slp_hrs_chk CHECK (((slp_hrs >= (0)::numeric) AND (slp_hrs <= (24)::numeric))),
    CONSTRAINT uo_tgt_wt_chk CHECK (((tgt_wt > (0)::numeric) AND (tgt_wt < (1000)::numeric))),
    CONSTRAINT uo_ver_chk CHECK ((ver >= 1)),
    CONSTRAINT uo_wo_days_chk CHECK (((wo_days >= 0) AND (wo_days <= 7))),
    CONSTRAINT uo_wo_mins_chk CHECK (((wo_mins >= 1) AND (wo_mins <= 1440))),
    CONSTRAINT user_onboarding_pkey PRIMARY KEY (user_id)
);
ALTER TABLE public.user_onboarding ADD CONSTRAINT user_onboarding_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
CREATE UNIQUE INDEX user_onboarding_pkey ON public.user_onboarding USING btree (user_id);

CREATE TABLE public.user_policy_acceptances (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    policy_id uuid NOT NULL,
    accepted_at timestamp with time zone DEFAULT now() NOT NULL,
    source text NOT NULL,
    client_platform text,
    CONSTRAINT user_policy_acceptances_client_platform_check CHECK ((client_platform = ANY (ARRAY['IOS'::text, 'ANDROID'::text, 'WEB'::text, 'OTHER'::text]))),
    CONSTRAINT user_policy_acceptances_source_check CHECK ((source = ANY (ARRAY['SIGNUP'::text, 'LOGIN'::text, 'POSTING'::text, 'SETTINGS'::text, 'ADMIN_IMPORT'::text]))),
    CONSTRAINT user_policy_acceptances_pkey PRIMARY KEY (id),
    CONSTRAINT user_policy_acceptances_user_id_policy_id_key UNIQUE (user_id, policy_id)
);
ALTER TABLE public.user_policy_acceptances ADD CONSTRAINT user_policy_acceptances_policy_id_fkey FOREIGN KEY (policy_id) REFERENCES moderation_policy_versions(id) ON DELETE RESTRICT;
ALTER TABLE public.user_policy_acceptances ADD CONSTRAINT user_policy_acceptances_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE INDEX ix_policy_acceptance_user ON public.user_policy_acceptances USING btree (user_id, accepted_at DESC);
CREATE UNIQUE INDEX user_policy_acceptances_pkey ON public.user_policy_acceptances USING btree (id);
CREATE UNIQUE INDEX user_policy_acceptances_user_id_policy_id_key ON public.user_policy_acceptances USING btree (user_id, policy_id);

CREATE TABLE public.user_progress (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    module_id uuid NOT NULL,
    masterclass_id uuid NOT NULL,
    completed_at timestamp with time zone DEFAULT now(),
    CONSTRAINT user_progress_pkey PRIMARY KEY (id),
    CONSTRAINT user_progress_user_id_module_id_key UNIQUE (user_id, module_id)
);
ALTER TABLE public.user_progress ADD CONSTRAINT user_progress_masterclass_id_fkey FOREIGN KEY (masterclass_id) REFERENCES masterclasses(id) ON DELETE CASCADE;
ALTER TABLE public.user_progress ADD CONSTRAINT user_progress_module_id_fkey FOREIGN KEY (module_id) REFERENCES modules(id) ON DELETE CASCADE;
CREATE INDEX idx_user_progress_user ON public.user_progress USING btree (user_id);
CREATE INDEX idx_user_progress_user_id ON public.user_progress USING btree (user_id);
CREATE UNIQUE INDEX user_progress_pkey ON public.user_progress USING btree (id);
CREATE UNIQUE INDEX user_progress_user_id_module_id_key ON public.user_progress USING btree (user_id, module_id);

CREATE TABLE public.user_rank_history (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    from_rank_id uuid,
    to_rank_id uuid NOT NULL,
    rank_code text NOT NULL,
    rank_name text NOT NULL,
    rank_level integer NOT NULL,
    min_xp_snapshot bigint NOT NULL,
    user_xp_at_event bigint NOT NULL,
    event_type text NOT NULL,
    xp_transaction_id uuid,
    reason text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_rank_history_event_type_check CHECK ((event_type = ANY (ARRAY['INITIAL'::text, 'PROMOTION'::text, 'CORRECTION_DOWNGRADE'::text]))),
    CONSTRAINT user_rank_history_pkey PRIMARY KEY (id)
);
ALTER TABLE public.user_rank_history ADD CONSTRAINT user_rank_history_from_rank_id_fkey FOREIGN KEY (from_rank_id) REFERENCES rank_definitions(id) ON DELETE SET NULL;
ALTER TABLE public.user_rank_history ADD CONSTRAINT user_rank_history_to_rank_id_fkey FOREIGN KEY (to_rank_id) REFERENCES rank_definitions(id) ON DELETE RESTRICT;
ALTER TABLE public.user_rank_history ADD CONSTRAINT user_rank_history_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
ALTER TABLE public.user_rank_history ADD CONSTRAINT user_rank_history_xp_transaction_id_fkey FOREIGN KEY (xp_transaction_id) REFERENCES xp_transactions(id) ON DELETE RESTRICT;
CREATE INDEX idx_user_rank_history_user_created ON public.user_rank_history USING btree (user_id, created_at DESC, id DESC);
CREATE UNIQUE INDEX user_rank_history_pkey ON public.user_rank_history USING btree (id);

CREATE TABLE public.user_relationships (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    follower_id uuid NOT NULL,
    following_id uuid NOT NULL,
    status follow_status DEFAULT 'ACCEPTED'::follow_status NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_relationships_no_self_follow CHECK ((follower_id <> following_id)),
    CONSTRAINT user_relationships_pkey PRIMARY KEY (id),
    CONSTRAINT user_relationships_unique_pair UNIQUE (follower_id, following_id)
);
ALTER TABLE public.user_relationships ADD CONSTRAINT user_relationships_follower_id_fkey FOREIGN KEY (follower_id) REFERENCES profiles(id) ON DELETE CASCADE;
ALTER TABLE public.user_relationships ADD CONSTRAINT user_relationships_following_id_fkey FOREIGN KEY (following_id) REFERENCES profiles(id) ON DELETE CASCADE;
CREATE INDEX idx_user_relationships_follower ON public.user_relationships USING btree (follower_id, status);
CREATE INDEX idx_user_relationships_follower_status ON public.user_relationships USING btree (follower_id, status);
CREATE INDEX idx_user_relationships_following ON public.user_relationships USING btree (following_id, status);
CREATE INDEX idx_user_relationships_following_status ON public.user_relationships USING btree (following_id, status);
CREATE UNIQUE INDEX user_relationships_pkey ON public.user_relationships USING btree (id);
CREATE UNIQUE INDEX user_relationships_unique_pair ON public.user_relationships USING btree (follower_id, following_id);
CREATE TRIGGER on_follow_relationship_changed AFTER INSERT OR UPDATE OF status ON public.user_relationships FOR EACH ROW EXECUTE FUNCTION handle_new_follow_notification();

CREATE TABLE public.user_roles (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    role app_role DEFAULT 'user'::app_role NOT NULL,
    CONSTRAINT user_roles_pkey PRIMARY KEY (id),
    CONSTRAINT user_roles_user_id_role_key UNIQUE (user_id, role)
);
CREATE INDEX idx_user_roles_user_id ON public.user_roles USING btree (user_id);
CREATE UNIQUE INDEX user_roles_pkey ON public.user_roles USING btree (id);
CREATE UNIQUE INDEX user_roles_user_id_role_key ON public.user_roles USING btree (user_id, role);

CREATE TABLE public.user_tribe_matches (
    user_id uuid NOT NULL,
    archetype_key text NOT NULL,
    match_percentage numeric(5,2) NOT NULL,
    match_rank integer NOT NULL,
    algorithm_version text NOT NULL,
    onboarding_updated_at timestamp with time zone NOT NULL,
    calculated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_tribe_matches_match_percentage_check CHECK (((match_percentage >= (0)::numeric) AND (match_percentage <= (100)::numeric))),
    CONSTRAINT user_tribe_matches_match_rank_check CHECK (((match_rank >= 1) AND (match_rank <= 5))),
    CONSTRAINT user_tribe_matches_pkey PRIMARY KEY (user_id, archetype_key)
);
ALTER TABLE public.user_tribe_matches ADD CONSTRAINT user_tribe_matches_archetype_key_fkey FOREIGN KEY (archetype_key) REFERENCES tribe_archetypes(archetype_key) ON DELETE RESTRICT;
ALTER TABLE public.user_tribe_matches ADD CONSTRAINT user_tribe_matches_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
CREATE INDEX idx_user_tribe_matches_rank ON public.user_tribe_matches USING btree (user_id, match_rank);
CREATE UNIQUE INDEX user_tribe_matches_pkey ON public.user_tribe_matches USING btree (user_id, archetype_key);

CREATE TABLE public.user_vitals (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    metric_type text NOT NULL,
    value numeric NOT NULL,
    unit text DEFAULT ''::text NOT NULL,
    recorded_at timestamp with time zone DEFAULT now() NOT NULL,
    source text DEFAULT 'manual'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_vitals_pkey PRIMARY KEY (id)
);
CREATE INDEX idx_user_vitals_created_at ON public.user_vitals USING btree (created_at);
CREATE INDEX idx_user_vitals_recorded_at ON public.user_vitals USING btree (recorded_at);
CREATE INDEX idx_user_vitals_user ON public.user_vitals USING btree (user_id);
CREATE INDEX idx_user_vitals_user_id ON public.user_vitals USING btree (user_id);
CREATE UNIQUE INDEX user_vitals_pkey ON public.user_vitals USING btree (id);

CREATE TABLE public.user_xp_accounts (
    user_id uuid NOT NULL,
    total_xp bigint DEFAULT 0 NOT NULL,
    lifetime_xp bigint DEFAULT 0 NOT NULL,
    current_rank_id uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_xp_accounts_lifetime_xp_check CHECK ((lifetime_xp >= 0)),
    CONSTRAINT user_xp_accounts_total_xp_check CHECK ((total_xp >= 0)),
    CONSTRAINT user_xp_accounts_pkey PRIMARY KEY (user_id)
);
ALTER TABLE public.user_xp_accounts ADD CONSTRAINT user_xp_accounts_current_rank_id_fkey FOREIGN KEY (current_rank_id) REFERENCES rank_definitions(id) ON DELETE SET NULL;
ALTER TABLE public.user_xp_accounts ADD CONSTRAINT user_xp_accounts_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX user_xp_accounts_pkey ON public.user_xp_accounts USING btree (user_id);

CREATE TABLE public.vital_sharing (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    expert_id uuid NOT NULL,
    metric_type text NOT NULL,
    is_shared boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT vital_sharing_pkey PRIMARY KEY (id),
    CONSTRAINT vital_sharing_user_id_expert_id_metric_type_key UNIQUE (user_id, expert_id, metric_type)
);
CREATE INDEX idx_vital_sharing_created_at ON public.vital_sharing USING btree (created_at);
CREATE INDEX idx_vital_sharing_user ON public.vital_sharing USING btree (user_id);
CREATE INDEX idx_vital_sharing_user_id ON public.vital_sharing USING btree (user_id);
CREATE UNIQUE INDEX vital_sharing_pkey ON public.vital_sharing USING btree (id);
CREATE UNIQUE INDEX vital_sharing_user_id_expert_id_metric_type_key ON public.vital_sharing USING btree (user_id, expert_id, metric_type);
CREATE TRIGGER trg_vital_sharing_audit AFTER INSERT OR UPDATE ON public.vital_sharing FOR EACH ROW EXECUTE FUNCTION log_vital_sharing_change();

CREATE TABLE public.wellness_submissions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    event_slug text NOT NULL,
    name text,
    email text,
    mobile text,
    age integer,
    stage text,
    vitals jsonb DEFAULT '{}'::jsonb NOT NULL,
    extracted jsonb DEFAULT '{}'::jsonb NOT NULL,
    analysis jsonb,
    image_paths ARRAY DEFAULT ARRAY[]::text[],
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    user_agent text,
    ip_address text,
    CONSTRAINT wellness_submissions_pkey PRIMARY KEY (id)
);
CREATE INDEX idx_wellness_created ON public.wellness_submissions USING btree (created_at DESC);
CREATE INDEX idx_wellness_event ON public.wellness_submissions USING btree (event_slug);
CREATE INDEX idx_wellness_event_created ON public.wellness_submissions USING btree (event_slug, created_at DESC);
CREATE INDEX idx_wellness_submissions_created_at ON public.wellness_submissions USING btree (created_at);
CREATE UNIQUE INDEX wellness_submissions_pkey ON public.wellness_submissions USING btree (id);

CREATE TABLE public.workout_session_progress (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    session_id uuid NOT NULL,
    exercise_id uuid,
    step_index integer NOT NULL,
    reps_completed integer,
    sets_completed integer,
    weight_kg numeric,
    duration_seconds integer,
    calories numeric,
    recorded_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT workout_session_progress_pkey PRIMARY KEY (id)
);
ALTER TABLE public.workout_session_progress ADD CONSTRAINT workout_session_progress_exercise_id_fkey FOREIGN KEY (exercise_id) REFERENCES tf_exercises(id);
ALTER TABLE public.workout_session_progress ADD CONSTRAINT workout_session_progress_session_id_fkey FOREIGN KEY (session_id) REFERENCES workout_sessions(id) ON DELETE CASCADE;
CREATE INDEX idx_workout_session_progress_recorded_at ON public.workout_session_progress USING btree (recorded_at);
CREATE INDEX idx_wsp_session ON public.workout_session_progress USING btree (session_id);
CREATE UNIQUE INDEX workout_session_progress_pkey ON public.workout_session_progress USING btree (id);

CREATE TABLE public.workout_sessions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    plan_id uuid,
    day_id uuid,
    status text NOT NULL,
    started_at timestamp with time zone DEFAULT now() NOT NULL,
    paused_at timestamp with time zone,
    resumed_at timestamp with time zone,
    completed_at timestamp with time zone,
    total_paused_seconds integer DEFAULT 0 NOT NULL,
    duration_seconds integer,
    calories_burned numeric,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT workout_sessions_status_check CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'PAUSED'::text, 'COMPLETED'::text, 'ABORTED'::text]))),
    CONSTRAINT workout_sessions_pkey PRIMARY KEY (id)
);
ALTER TABLE public.workout_sessions ADD CONSTRAINT workout_sessions_day_id_fkey FOREIGN KEY (day_id) REFERENCES tf_workout_days(id);
ALTER TABLE public.workout_sessions ADD CONSTRAINT workout_sessions_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES tf_workout_plans(id);
ALTER TABLE public.workout_sessions ADD CONSTRAINT workout_sessions_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX idx_workout_sessions_created_at ON public.workout_sessions USING btree (created_at);
CREATE INDEX idx_workout_sessions_status ON public.workout_sessions USING btree (status);
CREATE INDEX idx_workout_sessions_user_id ON public.workout_sessions USING btree (user_id);
CREATE INDEX idx_ws_user_status ON public.workout_sessions USING btree (user_id, status);
CREATE UNIQUE INDEX workout_sessions_pkey ON public.workout_sessions USING btree (id);

CREATE TABLE public.xp_transactions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    transaction_type text NOT NULL,
    amount bigint NOT NULL,
    xp_before bigint NOT NULL,
    xp_after bigint NOT NULL,
    related_transaction_id uuid,
    source_type text NOT NULL,
    source_reference text,
    idempotency_key text NOT NULL,
    description text,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_xp_tx_amount CHECK ((((transaction_type = 'EARN'::text) AND (amount > 0)) OR ((transaction_type = 'REVERSAL'::text) AND (amount < 0)) OR ((transaction_type = 'ADJUSTMENT'::text) AND (amount <> 0)))),
    CONSTRAINT xp_transactions_idempotency_key_check CHECK ((length(btrim(idempotency_key)) > 0)),
    CONSTRAINT xp_transactions_metadata_check CHECK ((jsonb_typeof(metadata) = 'object'::text)),
    CONSTRAINT xp_transactions_transaction_type_check CHECK ((transaction_type = ANY (ARRAY['EARN'::text, 'REVERSAL'::text, 'ADJUSTMENT'::text]))),
    CONSTRAINT xp_transactions_xp_after_check CHECK ((xp_after >= 0)),
    CONSTRAINT xp_transactions_xp_before_check CHECK ((xp_before >= 0)),
    CONSTRAINT xp_transactions_pkey PRIMARY KEY (id),
    CONSTRAINT uq_xp_tx_idempotency UNIQUE (user_id, idempotency_key)
);
ALTER TABLE public.xp_transactions ADD CONSTRAINT xp_transactions_related_transaction_id_fkey FOREIGN KEY (related_transaction_id) REFERENCES xp_transactions(id) ON DELETE RESTRICT;
ALTER TABLE public.xp_transactions ADD CONSTRAINT xp_transactions_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
CREATE INDEX idx_xp_transactions_user_created ON public.xp_transactions USING btree (user_id, created_at DESC, id DESC);
CREATE UNIQUE INDEX uq_xp_tx_idempotency ON public.xp_transactions USING btree (user_id, idempotency_key);
CREATE UNIQUE INDEX xp_transactions_pkey ON public.xp_transactions USING btree (id);
