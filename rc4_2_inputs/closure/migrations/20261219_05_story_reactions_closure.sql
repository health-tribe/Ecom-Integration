-- 20261219_05_story_reactions_closure.sql
-- Additive, idempotent migration supporting typed Story reactions
-- ('like', 'fire', 'clap', 'biceps') aligned with Figma 10464:35745/35601/35673/35527
-- while keeping legacy story_likes / story_fires tables and columns synchronized.

BEGIN;

ALTER TABLE public.stories
    ADD COLUMN IF NOT EXISTS clap_count integer NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS biceps_count integer NOT NULL DEFAULT 0;

CREATE TABLE IF NOT EXISTS public.story_reactions (
    story_id uuid NOT NULL REFERENCES public.stories(id) ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    reaction_type text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT story_reactions_pkey PRIMARY KEY (story_id, user_id, reaction_type),
    CONSTRAINT chk_story_reactions_type
        CHECK (reaction_type IN ('like', 'fire', 'clap', 'biceps'))
);

CREATE INDEX IF NOT EXISTS idx_story_reactions_story_type
    ON public.story_reactions (story_id, reaction_type);

CREATE INDEX IF NOT EXISTS idx_story_reactions_user
    ON public.story_reactions (user_id);

-- Backfill existing likes and fires into story_reactions without data loss.
INSERT INTO public.story_reactions (story_id, user_id, reaction_type, created_at)
SELECT sl.story_id, sl.user_id, 'like', sl.created_at
FROM public.story_likes sl
JOIN public.stories s ON s.id = sl.story_id
JOIN public.profiles p ON p.id = sl.user_id
ON CONFLICT (story_id, user_id, reaction_type) DO NOTHING;

INSERT INTO public.story_reactions (story_id, user_id, reaction_type, created_at)
SELECT sf.story_id, sf.user_id, 'fire', sf.created_at
FROM public.story_fires sf
JOIN public.stories s ON s.id = sf.story_id
JOIN public.profiles p ON p.id = sf.user_id
ON CONFLICT (story_id, user_id, reaction_type) DO NOTHING;

COMMIT;
