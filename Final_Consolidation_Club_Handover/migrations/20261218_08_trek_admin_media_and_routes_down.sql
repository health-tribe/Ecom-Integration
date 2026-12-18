-- 20261218_08_trek_admin_media_and_routes_down.sql
-- Safe rollback of Admin Trek Place Photography & Optional GPS Route Builder columns.

ALTER TABLE public.treks
    DROP COLUMN IF EXISTS route_verified_for_navigation,
    DROP COLUMN IF EXISTS route_source_kind,
    DROP COLUMN IF EXISTS route_geometry,
    DROP COLUMN IF EXISTS curated_route_waypoints,
    DROP COLUMN IF EXISTS photos;
