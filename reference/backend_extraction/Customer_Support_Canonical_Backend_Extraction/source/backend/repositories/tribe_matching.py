"""Database operations for tribe matching."""

from contextlib import closing

from psycopg2.extras import RealDictCursor

from core.database import get_connection


ALGORITHM_VERSION = "v1_points"


def get_matching_inputs(user_id: str) -> dict:
    """Read only the onboarding fields used for tribe matching."""

    query = """
        SELECT
            p.fitness_goal AS fit_goal,
            o.hlth_issues,
            o.wo_pref,
            o.wo_freq,
            o.join_goals,
            o.u_at AS onboarding_updated_at
        FROM public.profiles p
        JOIN public.user_onboarding o
            ON o.user_id = p.id
        WHERE p.id = %s
          AND o.done_at IS NOT NULL
          AND p.is_deleted = false
          AND p.is_deactivated = false
        LIMIT 1
    """

    with closing(get_connection()) as conn:
        with conn.cursor(
            cursor_factory=RealDictCursor
        ) as cur:
            cur.execute(query, (user_id,))
            row = cur.fetchone()

    return dict(row) if row else {}


def save_tribe_matches(
    user_id: str,
    matches: list[dict],
    onboarding_updated_at,
) -> None:
    """Store all five calculated tribe matches."""

    if not matches:
        return

    query = """
        INSERT INTO public.user_tribe_matches (
            user_id,
            archetype_key,
            match_percentage,
            match_rank,
            algorithm_version,
            onboarding_updated_at,
            calculated_at
        )
        VALUES (
            %s, %s, %s, %s, %s, %s, NOW()
        )
        ON CONFLICT (user_id, archetype_key)
        DO UPDATE SET
            match_percentage = EXCLUDED.match_percentage,
            match_rank = EXCLUDED.match_rank,
            algorithm_version = EXCLUDED.algorithm_version,
            onboarding_updated_at = EXCLUDED.onboarding_updated_at,
            calculated_at = NOW()
    """

    rows = [
        (
            user_id,
            item["archetype_key"],
            item["match_percentage"],
            item["rank"],
            ALGORITHM_VERSION,
            onboarding_updated_at,
        )
        for item in matches
    ]

    with closing(get_connection()) as conn:
        with conn:
            with conn.cursor() as cur:
                cur.executemany(query, rows)


def get_user_tribe_matches(user_id: str) -> list[dict]:
    """Return saved tribe matches ordered by rank."""

    query = """
    SELECT
        m.archetype_key,
        a.tribe_id,
        t.name AS tribe_name,
        m.match_percentage,
        m.match_rank,
        m.algorithm_version,
        m.calculated_at
    FROM public.user_tribe_matches m
    JOIN public.tribe_archetypes a
        ON a.archetype_key = m.archetype_key
    JOIN public.tribes t
        ON t.id = a.tribe_id
    WHERE m.user_id = %s
    ORDER BY m.match_rank
"""

    with closing(get_connection()) as conn:
        with conn.cursor(
            cursor_factory=RealDictCursor
        ) as cur:
            cur.execute(query, (user_id,))
            rows = cur.fetchall()

    return [dict(row) for row in rows]

def get_top_tribe_match(user_id: str) -> dict:
    """Return the user's highest-ranked tribe recommendation."""

    query = """
        SELECT
            m.archetype_key,
            a.tribe_id,
            t.name AS tribe_name,
            m.match_rank
        FROM public.user_tribe_matches m
        JOIN public.tribe_archetypes a
            ON a.archetype_key = m.archetype_key
        JOIN public.tribes t
            ON t.id = a.tribe_id
        WHERE m.user_id = %s
        ORDER BY m.match_rank
        LIMIT 1
    """

    with closing(get_connection()) as conn:
        with conn.cursor(
            cursor_factory=RealDictCursor
        ) as cur:
            cur.execute(query, (user_id,))
            row = cur.fetchone()

    return dict(row) if row else {}

def get_archetype_by_tribe_id(
    tribe_id: str,
) -> dict:
    """Return archetype mapping for an official Health Tribe."""

    query = """
        SELECT
            a.archetype_key,
            a.tribe_id,
            t.name AS tribe_name
        FROM public.tribe_archetypes a
        JOIN public.tribes t
            ON t.id = a.tribe_id
        WHERE a.tribe_id = %s
        LIMIT 1
    """

    with closing(get_connection()) as conn:
        with conn.cursor(
            cursor_factory=RealDictCursor
        ) as cur:
            cur.execute(query, (tribe_id,))
            row = cur.fetchone()

    return dict(row) if row else {}


def get_joined_archetype_tribe(
    user_id: str,
) -> dict:
    """Return the official Health Tribe the user already joined."""

    query = """
        SELECT
            tm.tribe_id,
            a.archetype_key,
            t.name AS tribe_name
        FROM public.tribe_members tm
        JOIN public.tribe_archetypes a
            ON a.tribe_id = tm.tribe_id
        JOIN public.tribes t
            ON t.id = tm.tribe_id
        WHERE tm.user_id = %s
          AND tm.status = 'JOINED'
        LIMIT 1
    """

    with closing(get_connection()) as conn:
        with conn.cursor(
            cursor_factory=RealDictCursor
        ) as cur:
            cur.execute(query, (user_id,))
            row = cur.fetchone()

    return dict(row) if row else {}