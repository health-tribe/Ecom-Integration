BEGIN;

CREATE OR REPLACE FUNCTION public.handle_new_follow_notification()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    actor_name text;
BEGIN
    IF current_setting(
        'healthtribe.social_relationship_reconciliation',
        true
    ) = 'on' THEN
        RETURN NEW;
    END IF;

    IF TG_OP = 'UPDATE' THEN
        IF OLD.status IS NOT DISTINCT FROM NEW.status THEN
            RETURN NEW;
        END IF;
    END IF;

    IF TG_OP = 'INSERT' AND NEW.status = 'PENDING' THEN
        SELECT COALESCE(full_name, username, 'Someone')
        INTO actor_name
        FROM public.profiles
        WHERE id = NEW.follower_id;

        INSERT INTO public.notifications (
            user_id, type, title, body, created_at
        )
        VALUES (
            NEW.following_id,
            'FOLLOW_REQUEST',
            COALESCE(actor_name, 'Someone') || ' requested to follow you',
            'Tap to review and accept the request.',
            NOW()
        );

    ELSIF TG_OP = 'INSERT' AND NEW.status = 'ACCEPTED' THEN
        SELECT COALESCE(full_name, username, 'Someone')
        INTO actor_name
        FROM public.profiles
        WHERE id = NEW.follower_id;

        INSERT INTO public.notifications (
            user_id, type, title, body, created_at
        )
        VALUES (
            NEW.following_id,
            'FOLLOW',
            COALESCE(actor_name, 'Someone') || ' started following you',
            'Tap to view their profile or follow back.',
            NOW()
        );

    ELSIF TG_OP = 'UPDATE'
      AND OLD.status = 'PENDING'
      AND NEW.status = 'ACCEPTED'
    THEN
        SELECT COALESCE(full_name, username, 'Someone')
        INTO actor_name
        FROM public.profiles
        WHERE id = NEW.following_id;

        INSERT INTO public.notifications (
            user_id, type, title, body, created_at
        )
        VALUES (
            NEW.follower_id,
            'FOLLOW_ACCEPT',
            'Follow Request Accepted',
            COALESCE(actor_name, 'Someone') ||
                ' accepted your follow request.',
            NOW()
        );
    END IF;

    RETURN NEW;
END;
$function$;

COMMIT;
