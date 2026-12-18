-- 20261218_09_club_ecosystem_admin_config_down.sql
-- Safe reversible rollback for Club Ecosystem Admin Configurator tables.
-- Leaves silver_club_memberships, wallets, and coin_transactions completely untouched.

BEGIN;

DROP TABLE IF EXISTS public.club_ecosystem_snapshots;
DROP TABLE IF EXISTS public.club_visual_assets;
DROP TABLE IF EXISTS public.club_qualification_tasks;
DROP TABLE IF EXISTS public.club_membership_tiers;

COMMIT;
