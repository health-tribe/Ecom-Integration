-- Migration: Add duration_days to tf_workout_plans
-- This column is required to dynamically store the user's custom plan duration.

ALTER TABLE public.tf_workout_plans 
ADD COLUMN IF NOT EXISTS duration_days INT DEFAULT 30;

-- Optional: If you want existing custom plans that are null to be explicitly 30
UPDATE public.tf_workout_plans 
SET duration_days = 30 
WHERE duration_days IS NULL;
