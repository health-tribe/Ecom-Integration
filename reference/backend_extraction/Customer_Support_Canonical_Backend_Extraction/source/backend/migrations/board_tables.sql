-- Board Feature: Profile, Config, and Posts tables
-- Run this in Supabase SQL Editor

-- 1. Board Profiles
CREATE TABLE IF NOT EXISTS board_profiles (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL UNIQUE REFERENCES auth.users(id) ON DELETE CASCADE,
    profile_name TEXT NOT NULL DEFAULT 'User',
    user_year INTEGER NOT NULL DEFAULT EXTRACT(YEAR FROM NOW()),
    progress_tracker INTEGER NOT NULL DEFAULT 0 CHECK (progress_tracker >= 0 AND progress_tracker <= 100),
    achievement_badge TEXT NOT NULL DEFAULT 'none' CHECK (achievement_badge IN ('runner', 'challenger', 'discipliner', 'legend', 'none')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 2. Board Configs
CREATE TABLE IF NOT EXISTS board_configs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL UNIQUE REFERENCES auth.users(id) ON DELETE CASCADE,
    theme TEXT NOT NULL DEFAULT 'blue' CHECK (theme IN ('blue', 'purple', 'rose', 'green', 'orange', 'dark')),
    header_bg_image_url TEXT,
    card_shape TEXT NOT NULL DEFAULT 'rounded' CHECK (card_shape IN ('waves', 'fluid', 'rounded', 'sharp', 'circle', 'hexagon')),
    profile_shape TEXT NOT NULL DEFAULT 'circle' CHECK (profile_shape IN ('waves', 'fluid', 'rounded', 'sharp', 'circle', 'hexagon')),
    name_font TEXT NOT NULL DEFAULT 'sans' CHECK (name_font IN ('sans', 'serif', 'mono', 'display', 'handwriting')),
    name_effect TEXT NOT NULL DEFAULT 'none' CHECK (name_effect IN ('none', 'glow', 'shadow', 'neon', 'gradient', 'sparkle', 'float', 'pulse', 'bounce')),
    floating_effect TEXT NOT NULL DEFAULT 'none' CHECK (floating_effect IN ('none', 'glow', 'shadow', 'neon', 'gradient', 'sparkle', 'float', 'pulse', 'bounce')),
    effect_color TEXT NOT NULL DEFAULT '#FFFFFF',
    interactive_fx TEXT NOT NULL DEFAULT 'none' CHECK (interactive_fx IN ('none', 'glow', 'shadow', 'neon', 'gradient', 'sparkle', 'float', 'pulse', 'bounce')),
    active_badge TEXT NOT NULL DEFAULT 'none' CHECK (active_badge IN ('star', 'fire', 'trophy', 'crown', 'none')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 3. Board Posts (Carousel Memories)
CREATE TABLE IF NOT EXISTS board_posts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    title TEXT NOT NULL DEFAULT '',
    caption TEXT NOT NULL DEFAULT '',
    image_url TEXT NOT NULL,
    display_order INTEGER NOT NULL DEFAULT 0,
    likes_count INTEGER NOT NULL DEFAULT 0,
    comments_count INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Indexes
CREATE INDEX IF NOT EXISTS idx_board_profiles_user_id ON board_profiles(user_id);
CREATE INDEX IF NOT EXISTS idx_board_configs_user_id ON board_configs(user_id);
CREATE INDEX IF NOT EXISTS idx_board_posts_user_id ON board_posts(user_id);
CREATE INDEX IF NOT EXISTS idx_board_posts_order ON board_posts(user_id, display_order);

-- Auto-update updated_at
CREATE OR REPLACE FUNCTION update_updated_at_column()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_board_profiles_updated ON board_profiles;
CREATE TRIGGER trg_board_profiles_updated
    BEFORE UPDATE ON board_profiles
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_board_configs_updated ON board_configs;
CREATE TRIGGER trg_board_configs_updated
    BEFORE UPDATE ON board_configs
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_board_posts_updated ON board_posts;
CREATE TRIGGER trg_board_posts_updated
    BEFORE UPDATE ON board_posts
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

-- Create storage bucket for board assets (run in Supabase Dashboard > Storage)
-- Bucket name: board-assets
-- Public: Yes
