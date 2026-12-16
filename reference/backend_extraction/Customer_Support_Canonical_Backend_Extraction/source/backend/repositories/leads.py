import os

import psycopg2
from psycopg2.extras import RealDictCursor


def _get_connection():
    database_url = (
        os.environ.get("DATABASE_URL")
        or os.environ.get("DIRECT_URL")
    )

    if not database_url:
        raise RuntimeError(
            "DATABASE_URL or DIRECT_URL environment variable is required"
        )

    return psycopg2.connect(database_url)


def create_lead(
    *,
    full_name: str,
    email: str,
    phone: str,
    program_id: str,
    source: str = "program_checkout",
    stage: str = "new_lead",
) -> dict:
    conn = _get_connection()

    try:
        with conn.cursor(
            cursor_factory=RealDictCursor
        ) as cur:
            cur.execute(
                """
                INSERT INTO public.leads (
                    full_name,
                    email,
                    phone,
                    program_id,
                    source,
                    stage
                )
                VALUES (%s, %s, %s, %s, %s, %s)
                RETURNING *
                """,
                (
                    full_name,
                    email,
                    phone,
                    program_id,
                    source,
                    stage,
                ),
            )

            row = cur.fetchone()
            conn.commit()

            if row is None:
                raise RuntimeError(
                    "Lead insert returned no row"
                )

            return dict(row)

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()
