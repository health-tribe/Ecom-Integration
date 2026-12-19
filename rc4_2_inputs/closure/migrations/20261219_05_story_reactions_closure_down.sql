-- 20261219_05_story_reactions_closure_down.sql
-- Safe rollback for 20261219_05_story_reactions_closure.sql.

BEGIN;

DROP TABLE IF EXISTS public.story_reactions CASCADE;

ALTER TABLE public.stories
    DROP COLUMN IF EXISTS clap_count,
    DROP COLUMN IF EXISTS biceps_count;

COMMIT;
