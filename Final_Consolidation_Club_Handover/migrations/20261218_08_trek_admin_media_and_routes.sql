-- 20261218_08_trek_admin_media_and_routes.sql
-- Additive, reversible extension for Admin Trek Place Photography & Optional GPS Route Builder.

ALTER TABLE public.treks
    ADD COLUMN IF NOT EXISTS photos JSONB NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS curated_route_waypoints JSONB NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS route_geometry JSONB NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS route_source_kind TEXT NOT NULL DEFAULT 'NONE',
    ADD COLUMN IF NOT EXISTS route_verified_for_navigation BOOLEAN NOT NULL DEFAULT false;

-- Preserve existing image_urls entries into structured photos[] when photos is empty.
UPDATE public.treks
SET photos = (
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', md5(id::text || ':' || idx::text || ':' || img.val),
                'storage_key', img.val,
                'caption', '',
                'is_cover', (idx = 1),
                'sort_order', (idx - 1)
            )
            ORDER BY idx
        ),
        '[]'::jsonb
    )
    FROM jsonb_array_elements_text(COALESCE(image_urls, '[]'::jsonb)) WITH ORDINALITY AS img(val, idx)
)
WHERE photos = '[]'::jsonb
  AND jsonb_array_length(COALESCE(image_urls, '[]'::jsonb)) > 0;

-- Classify existing treks that already had GPS coordinates or GPX flags without fabricating route verification.
UPDATE public.treks
SET route_source_kind = CASE
    WHEN gpx_available = true AND gpx_reference IS NOT NULL AND length(trim(gpx_reference)) > 0 THEN 'ADMIN_GPX'
    WHEN source_type = 'COMMUNITY_APPROVED' THEN 'USER_RECORDED_REVIEWED'
    WHEN trailhead_latitude IS NOT NULL AND trailhead_longitude IS NOT NULL THEN 'APPROXIMATE_AREA'
    ELSE 'NONE'
END,
route_verified_for_navigation = false
WHERE route_source_kind = 'NONE';
