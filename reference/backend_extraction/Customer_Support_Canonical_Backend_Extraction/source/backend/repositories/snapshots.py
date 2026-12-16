import os

import psycopg2
from psycopg2.extras import RealDictCursor


def _get_database_url() -> str:
    database_url = os.environ.get("DATABASE_URL") or os.environ.get("DIRECT_URL")
    if not database_url:
        raise RuntimeError("DATABASE_URL or DIRECT_URL is not configured")
    return database_url


def _serialize_timestamp(value):
    if value is None:
        return None

    text = value.isoformat()

    if "." in text:
        date_part, rest = text.split(".", 1)

        if "+" in rest:
            fraction, timezone = rest.split("+", 1)
            fraction = fraction.rstrip("0")
            return (
                f"{date_part}.{fraction}+{timezone}"
                if fraction
                else f"{date_part}+{timezone}"
            )

        if rest.endswith("Z"):
            fraction = rest[:-1].rstrip("0")
            return (
                f"{date_part}.{fraction}Z"
                if fraction
                else f"{date_part}Z"
            )

    return text


def _serialize_snapshot(row: dict) -> dict:
    result = dict(row)

    for key in ("id", "author_id", "target_id"):
        if result.get(key) is not None:
            result[key] = str(result[key])

    result["created_at"] = _serialize_timestamp(result.get("created_at"))
    return result


def list_snapshots(
    *,
    user_id: str,
    target: str | None = None,
    target_id: str | None = None,
    page: int = 1,
    limit: int = 20,
) -> list[dict]:
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            where = []
            params = []

            if target:
                where.append("s.target = %s")
                params.append(target)

                if target == "PERSONAL":
                    where.append("s.author_id = %s")
                    params.append(user_id)
            else:
                where.append("(s.target <> 'PERSONAL' OR s.author_id = %s)")
                params.append(user_id)

            if target_id:
                where.append("s.target_id = %s")
                params.append(target_id)

            offset = (page - 1) * limit
            params.extend([limit, offset])

            cursor.execute(
                f"""
                SELECT
                    s.id,
                    s.author_id,
                    s.image_url,
                    s.caption,
                    s.target,
                    s.target_id,
                    s.created_at,
                    p.full_name AS author_name,
                    p.avatar_url AS author_avatar
                FROM public.snapshots s
                LEFT JOIN public.profiles p
                  ON p.id = s.author_id
                WHERE {' AND '.join(where)}
                ORDER BY s.created_at DESC
                LIMIT %s OFFSET %s
                """,
                tuple(params),
            )

            return [_serialize_snapshot(dict(row)) for row in cursor.fetchall()]
    finally:
        conn.close()


def get_personal_feed(
    *,
    user_id: str,
    page: int = 1,
    limit: int = 20,
) -> list[dict]:
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            offset = (page - 1) * limit

            cursor.execute(
                """
                SELECT
                    s.id,
                    s.author_id,
                    s.image_url,
                    s.caption,
                    s.target,
                    s.target_id,
                    s.created_at,
                    p.full_name AS author_name,
                    p.avatar_url AS author_avatar
                FROM public.snapshots s
                LEFT JOIN public.profiles p
                  ON p.id = s.author_id
                WHERE s.author_id = %s
                  AND s.target = 'PERSONAL'
                ORDER BY s.created_at DESC
                LIMIT %s OFFSET %s
                """,
                (user_id, limit, offset),
            )

            return [_serialize_snapshot(dict(row)) for row in cursor.fetchall()]
    finally:
        conn.close()


def get_community_feed(
    *,
    page: int = 1,
    limit: int = 20,
) -> list[dict]:
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            offset = (page - 1) * limit

            cursor.execute(
                """
                SELECT
                    s.id,
                    s.author_id,
                    s.image_url,
                    s.caption,
                    s.target,
                    s.target_id,
                    s.created_at,
                    p.full_name AS author_name,
                    p.avatar_url AS author_avatar
                FROM public.snapshots s
                LEFT JOIN public.profiles p
                  ON p.id = s.author_id
                WHERE s.target = 'COMMUNITY'
                ORDER BY s.created_at DESC
                LIMIT %s OFFSET %s
                """,
                (limit, offset),
            )

            return [_serialize_snapshot(dict(row)) for row in cursor.fetchall()]
    finally:
        conn.close()



def get_community_snapshots_by_ids(ids: list[str]) -> list[dict]:
    """Rehydrate candidate IDs from PostgreSQL, never trusting cache visibility.

    A missing/deleted/re-targeted ID is omitted; the caller must fall back to
    canonical feed pagination when that occurs.
    """
    if not ids:
        return []
    conn = psycopg2.connect(_get_database_url())
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT s.id, s.author_id, s.image_url, s.caption,
                       s.target, s.target_id, s.created_at,
                       p.full_name AS author_name,
                       p.avatar_url AS author_avatar
                FROM public.snapshots s
                LEFT JOIN public.profiles p ON p.id = s.author_id
                WHERE s.target = 'COMMUNITY' AND s.id = ANY(%s::uuid[])
                """,
                (ids,),
            )
            rows = [_serialize_snapshot(dict(row)) for row in cursor.fetchall()]
            indexed = {row["id"]: row for row in rows}
            return [indexed[ident] for ident in ids if ident in indexed]
    finally:
        conn.close()


def get_tribe_feed(
    *,
    tribe_id: str,
    page: int = 1,
    limit: int = 20,
) -> list[dict]:
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            offset = (page - 1) * limit

            cursor.execute(
                """
                SELECT
                    s.id,
                    s.author_id,
                    s.image_url,
                    s.caption,
                    s.target,
                    s.target_id,
                    s.created_at,
                    p.full_name AS author_name,
                    p.avatar_url AS author_avatar
                FROM public.snapshots s
                LEFT JOIN public.profiles p
                  ON p.id = s.author_id
                WHERE s.target = 'TRIBE'
                  AND s.target_id = %s
                ORDER BY s.created_at DESC
                LIMIT %s OFFSET %s
                """,
                (tribe_id, limit, offset),
            )

            return [_serialize_snapshot(dict(row)) for row in cursor.fetchall()]
    finally:
        conn.close()


def get_snapshot_by_id(snapshot_id: str) -> dict | None:
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT
                    s.id,
                    s.author_id,
                    s.image_url,
                    s.caption,
                    s.target,
                    s.target_id,
                    s.created_at,
                    p.full_name AS author_name,
                    p.avatar_url AS author_avatar
                FROM public.snapshots s
                LEFT JOIN public.profiles p
                  ON p.id = s.author_id
                WHERE s.id = %s
                """,
                (snapshot_id,),
            )

            row = cursor.fetchone()
            if row is None:
                return None

            return _serialize_snapshot(dict(row))
    finally:
        conn.close()
