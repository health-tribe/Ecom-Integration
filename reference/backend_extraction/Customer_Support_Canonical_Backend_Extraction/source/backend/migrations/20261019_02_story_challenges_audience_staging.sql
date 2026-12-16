-- HealthTribe: Expand Story audience to include challenges.
-- Staging first. No existing Story rows are modified.

BEGIN;

DO $$
DECLARE
    current_definition TEXT;
BEGIN
    SELECT pg_get_constraintdef(oid)
    INTO current_definition
    FROM pg_constraint
    WHERE conrelid = 'public.stories'::regclass
      AND conname = 'stories_audience_check';

    IF current_definition IS NULL THEN
        RAISE EXCEPTION 'stories_audience_check is missing';
    END IF;

    IF current_definition NOT LIKE '%friends%'
       OR current_definition NOT LIKE '%discover%' THEN
        RAISE EXCEPTION
            'Unexpected existing Story audience constraint: %',
            current_definition;
    END IF;
END;
$$;

ALTER TABLE public.stories
    DROP CONSTRAINT stories_audience_check;

ALTER TABLE public.stories
    ADD CONSTRAINT stories_audience_check
    CHECK (audience IN ('friends', 'discover', 'challenges'));

COMMIT;
