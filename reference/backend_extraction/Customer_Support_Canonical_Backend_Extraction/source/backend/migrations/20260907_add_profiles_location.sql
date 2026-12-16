-- ==============================================================================
-- Migration: Add location column to public.profiles
-- Target: Supabase PostgreSQL
-- ==============================================================================

ALTER TABLE public.profiles 
ADD COLUMN IF NOT EXISTS location TEXT;
