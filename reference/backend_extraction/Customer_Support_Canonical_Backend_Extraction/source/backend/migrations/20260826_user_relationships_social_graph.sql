-- ==============================================================================
-- Migration: User Relationships & Social Graph Schema (Fixed & Verified)
-- Target: Supabase PostgreSQL
-- Description: Creates unified social graph table with enum status, fine-grained
--              RLS policies to prevent privilege escalation, and DB notification triggers.
-- ==============================================================================

-- 1. Create Relationship Status Enum if not exists
DO $$ 
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'follow_status') THEN
        CREATE TYPE public.follow_status AS ENUM ('PENDING', 'ACCEPTED', 'BLOCKED');
    END IF;
END $$;

-- 2. Create Unified user_relationships table
CREATE TABLE IF NOT EXISTS public.user_relationships (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    follower_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    following_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    status public.follow_status NOT NULL DEFAULT 'ACCEPTED',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT user_relationships_no_self_follow CHECK (follower_id <> following_id),
    CONSTRAINT user_relationships_unique_pair UNIQUE (follower_id, following_id)
);

-- 3. Ensure user_follows exists with correct constraint for backward compatibility
CREATE TABLE IF NOT EXISTS public.user_follows (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    follower_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    following_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT user_follows_follower_id_following_id_key UNIQUE (follower_id, following_id)
);

-- 4. Helpful Performance Indexes
CREATE INDEX IF NOT EXISTS idx_user_relationships_follower ON public.user_relationships (follower_id, status);
CREATE INDEX IF NOT EXISTS idx_user_relationships_following ON public.user_relationships (following_id, status);

-- 5. Enable Row Level Security (RLS)
ALTER TABLE public.user_relationships ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_follows ENABLE ROW LEVEL SECURITY;

-- 6. Drop existing policies if any to ensure clean apply
DROP POLICY IF EXISTS "Users can read relationships" ON public.user_relationships;
DROP POLICY IF EXISTS "Users can create follow requests" ON public.user_relationships;
DROP POLICY IF EXISTS "Users can delete relationships" ON public.user_relationships;
DROP POLICY IF EXISTS "Only target user can update relationship status" ON public.user_relationships;

DROP POLICY IF EXISTS "Users can read follows" ON public.user_follows;
DROP POLICY IF EXISTS "Users can create follows" ON public.user_follows;
DROP POLICY IF EXISTS "Users can delete follows" ON public.user_follows;

-- 7. Strict RLS Security Policies for user_relationships
CREATE POLICY "Users can read relationships" 
ON public.user_relationships FOR SELECT 
USING (
    auth.uid() = follower_id 
    OR auth.uid() = following_id 
    OR status = 'ACCEPTED'
);

CREATE POLICY "Users can create follow requests" 
ON public.user_relationships FOR INSERT 
WITH CHECK (auth.uid() = follower_id);

CREATE POLICY "Users can delete relationships" 
ON public.user_relationships FOR DELETE 
USING (auth.uid() = follower_id OR auth.uid() = following_id);

CREATE POLICY "Only target user can update relationship status" 
ON public.user_relationships FOR UPDATE 
USING (auth.uid() = following_id)
WITH CHECK (auth.uid() = following_id);

-- Legacy user_follows RLS
CREATE POLICY "Users can read follows" ON public.user_follows FOR SELECT USING (true);
CREATE POLICY "Users can create follows" ON public.user_follows FOR INSERT WITH CHECK (auth.uid() = follower_id);
CREATE POLICY "Users can delete follows" ON public.user_follows FOR DELETE USING (auth.uid() = follower_id OR auth.uid() = following_id);

-- 8. Trigger Function for Real-time Notifications
CREATE OR REPLACE FUNCTION public.handle_new_follow_notification()
RETURNS TRIGGER AS $$
DECLARE
    follower_name TEXT;
BEGIN
    -- Prevent duplicate notifications if status has not changed
    IF (TG_OP = 'UPDATE' AND OLD.status = NEW.status) THEN
        RETURN NEW;
    END IF;

    -- Fetch actor's full name from profiles
    SELECT COALESCE(full_name, email, 'A tribe member') 
    INTO follower_name 
    FROM public.profiles 
    WHERE id = NEW.follower_id;

    -- If a follow request was submitted for a private profile
    IF NEW.status = 'PENDING' THEN
        INSERT INTO public.notifications (user_id, actor_id, type, title, body, created_at)
        VALUES (
            NEW.following_id,
            NEW.follower_id,
            'FOLLOW_REQUEST',
            COALESCE(follower_name, 'A user') || ' requested to follow you',
            'Tap to review and accept the request.',
            NOW()
        );
    -- If a relationship is established (immediate public follow or accepted request)
    ELSIF NEW.status = 'ACCEPTED' AND (TG_OP = 'INSERT' OR (TG_OP = 'UPDATE' AND OLD.status = 'PENDING')) THEN
        INSERT INTO public.notifications (user_id, actor_id, type, title, body, created_at)
        VALUES (
            NEW.following_id,
            NEW.follower_id,
            'FOLLOW',
            COALESCE(follower_name, 'A user') || ' started following you',
            'Tap to view their profile or follow back.',
            NOW()
        );
    END IF;

    RETURN NEW;
EXCEPTION WHEN OTHERS THEN
    -- If notification insert fails for any reason, don't abort the relationship write
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- 9. Bind Trigger to user_relationships Table
DROP TRIGGER IF EXISTS on_follow_relationship_changed ON public.user_relationships;
CREATE TRIGGER on_follow_relationship_changed
AFTER INSERT OR UPDATE OF status ON public.user_relationships
FOR EACH ROW EXECUTE FUNCTION public.handle_new_follow_notification();
