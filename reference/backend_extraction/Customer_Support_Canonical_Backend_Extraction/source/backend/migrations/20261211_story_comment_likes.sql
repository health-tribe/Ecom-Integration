BEGIN;

CREATE TABLE IF NOT EXISTS public.story_comment_likes (
    comment_id uuid NOT NULL REFERENCES public.story_comments(id) ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    PRIMARY KEY (comment_id, user_id)
);

ALTER TABLE public.story_comment_likes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.story_comment_likes FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.story_comment_likes TO service_role;

COMMIT;
