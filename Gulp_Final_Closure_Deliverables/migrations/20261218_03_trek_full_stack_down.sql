-- =============================================================================
-- Health Tribe TREK Full-Stack Implementation — Reversible Migration (DOWN)
-- Migration: 20261218_03_trek_full_stack_down.sql
-- Cleanly drops only Trek-owned tables in dependency order without affecting
-- running_sessions, user_roles, buddies, profiles, wallets, or UCGE tables.
-- =============================================================================

DROP TABLE IF EXISTS public.trek_admin_audit_logs CASCADE;
DROP TABLE IF EXISTS public.trek_feature_flags CASCADE;
DROP TABLE IF EXISTS public.trek_content_reports CASCADE;
DROP TABLE IF EXISTS public.trek_submissions CASCADE;
DROP TABLE IF EXISTS public.trek_invitations CASCADE;
DROP TABLE IF EXISTS public.trek_pin_buddies CASCADE;
DROP TABLE IF EXISTS public.trek_pin_media CASCADE;
DROP TABLE IF EXISTS public.trek_pins CASCADE;
DROP TABLE IF EXISTS public.trek_gps_points CASCADE;
DROP TABLE IF EXISTS public.trek_sessions CASCADE;
DROP TABLE IF EXISTS public.trek_recently_viewed CASCADE;
DROP TABLE IF EXISTS public.trek_user_saved_treks CASCADE;
DROP TABLE IF EXISTS public.treks CASCADE;
