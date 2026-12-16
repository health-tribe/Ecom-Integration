import os
from datetime import date, datetime, time
from decimal import Decimal
from uuid import UUID

import psycopg2
from psycopg2 import sql
from psycopg2.extras import RealDictCursor


def _get_connection():
    database_url = os.environ.get("DATABASE_URL") or os.environ.get("DIRECT_URL")
    if not database_url:
        try:
            from env_config import load_backend_env
            load_backend_env()
            database_url = os.environ.get("DATABASE_URL") or os.environ.get("DIRECT_URL")
        except ImportError:
            pass
    if not database_url:
        raise RuntimeError("DATABASE_URL or DIRECT_URL environment variable is required")
    return psycopg2.connect(database_url)


def _serialize_value(value):
    if isinstance(value, datetime):
        if value.microsecond == 0:
            return value.isoformat(timespec="seconds")

        rendered = value.isoformat(timespec="microseconds")

        if value.utcoffset() is not None:
            core = rendered[:-6]
            timezone_suffix = rendered[-6:]
            return core.rstrip("0") + timezone_suffix

        return rendered.rstrip("0")

    if isinstance(value, time):
        return value.isoformat()

    if isinstance(value, date):
        return value.isoformat()

    if isinstance(value, UUID):
        return str(value)

    if isinstance(value, Decimal):
        return str(value)

    if isinstance(value, dict):
        return {key: _serialize_value(item) for key, item in value.items()}

    if isinstance(value, list):
        return [_serialize_value(item) for item in value]

    return value


def _serialize_row(row):
    if row is None:
        return None
    return _serialize_value(dict(row))


def get_profile(user_id: str):
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.profiles
                WHERE id = %s
                LIMIT 1
                """,
                (user_id,),
            )
            return _serialize_row(cur.fetchone())
    finally:
        conn.close()


def get_profiles(user_ids: list[str]):
    if not user_ids:
        return []

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.profiles
                WHERE id = ANY(%s::uuid[])
                """,
                (user_ids,),
            )
            return [_serialize_row(row) for row in cur.fetchall()]
    finally:
        conn.close()


def list_profiles(
    limit: int | None = None,
    newest_first: bool = False,
):
    query = """
        SELECT *
        FROM public.profiles
    """

    if newest_first:
        query += " ORDER BY created_at DESC"

    params = []
    if limit is not None:
        query += " LIMIT %s"
        params.append(limit)

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(query, params)
            return [_serialize_row(row) for row in cur.fetchall()]
    finally:
        conn.close()


def list_profiles_with_email():
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.profiles
                WHERE email IS NOT NULL
                """
            )
            return [_serialize_row(row) for row in cur.fetchall()]
    finally:
        conn.close()


def find_profiles_by_mobile(mobile_values: list[str]):
    if not mobile_values:
        return []

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.profiles
                WHERE mobile_no = ANY(%s::text[])
                ORDER BY created_at ASC
                """,
                (mobile_values,),
            )
            return [_serialize_row(row) for row in cur.fetchall()]
    finally:
        conn.close()



# === LEARN HUB ADMIN PROFILE HELPERS ===

def find_profile_by_email(email: str):
    normalized = (email or "").strip()

    if not normalized:
        return None

    conn = _get_connection()

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.profiles
                WHERE lower(email) = lower(%s)
                LIMIT 1
                """,
                (normalized,),
            )

            row = cur.fetchone()

            return _serialize_row(row) if row else None

    finally:
        conn.close()


def delete_profile(user_id: str) -> bool:
    conn = _get_connection()

    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                DELETE FROM public.profiles
                WHERE id = %s
                """,
                (user_id,),
            )

            deleted = cur.rowcount > 0

        conn.commit()

        return deleted

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()

def count_profiles():
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute("SELECT COUNT(*) FROM public.profiles")
            return int(cur.fetchone()[0])
    finally:
        conn.close()


def update_profile(
    user_id: str,
    updates: dict,
):
    if not updates:
        return get_profile(user_id)

    allowed_columns = {
        "full_name",
        "email",
        "mobile_no",
        "avatar_url",
        "date_of_birth",
        "gender",
        "weight_kg",
        "height_cm",
        "fitness_goal",
        "is_private",
        "is_hidden_from_search",
        "is_deactivated",
        "deactivated_at",
        "is_deleted",
        "deletion_requested_at",
        "purge_scheduled_at",
        "metadata",
    }

    unexpected = set(updates) - allowed_columns
    if unexpected:
        raise ValueError(
            f"Unexpected profiles columns: {sorted(unexpected)}"
        )

    assignments = [
        sql.SQL("{} = %s").format(sql.Identifier(column))
        for column in updates
    ]

    values = list(updates.values()) + [user_id]

    query = sql.SQL(
        """
        UPDATE public.profiles
        SET {assignments}
        WHERE id = %s
        RETURNING *
        """
    ).format(
        assignments=sql.SQL(", ").join(assignments)
    )

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(query, values)
            row = cur.fetchone()
            conn.commit()
            return _serialize_row(row)
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def update_profile_field_if_null(
    user_id: str,
    field: str,
    value,
):
    allowed_fields = {
        "date_of_birth",
        "gender",
    }

    if field not in allowed_fields:
        raise ValueError(f"Unsupported conditional profile field: {field}")

    query = sql.SQL(
        """
        UPDATE public.profiles
        SET {field} = %s
        WHERE id = %s
          AND {field} IS NULL
        RETURNING *
        """
    ).format(
        field=sql.Identifier(field)
    )

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(query, (value, user_id))
            row = cur.fetchone()
            conn.commit()
            return _serialize_row(row)
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def upsert_profile(data: dict):
    if "id" not in data:
        raise ValueError("profiles upsert requires id")

    allowed_columns = {
        "id",
        "full_name",
        "email",
        "mobile_no",
        "avatar_url",
        "created_at",
        "date_of_birth",
        "gender",
        "weight_kg",
        "height_cm",
        "fitness_goal",
        "is_private",
        "is_hidden_from_search",
        "is_deactivated",
        "deactivated_at",
        "is_deleted",
        "deletion_requested_at",
        "purge_scheduled_at",
        "metadata",
    }

    unexpected = set(data) - allowed_columns
    if unexpected:
        raise ValueError(
            f"Unexpected profiles columns: {sorted(unexpected)}"
        )

    columns = list(data.keys())
    values = [data[column] for column in columns]

    insert_columns = sql.SQL(", ").join(
        sql.Identifier(column) for column in columns
    )
    placeholders = sql.SQL(", ").join(
        sql.Placeholder() for _ in columns
    )

    update_columns = [
        column for column in columns
        if column != "id"
    ]

    if update_columns:
        conflict_action = sql.SQL("DO UPDATE SET {}").format(
            sql.SQL(", ").join(
                sql.SQL("{col} = EXCLUDED.{col}").format(
                    col=sql.Identifier(column)
                )
                for column in update_columns
            )
        )
    else:
        conflict_action = sql.SQL("DO NOTHING")

    query = sql.SQL(
        """
        INSERT INTO public.profiles ({columns})
        VALUES ({values})
        ON CONFLICT (id)
        {conflict_action}
        RETURNING *
        """
    ).format(
        columns=insert_columns,
        values=placeholders,
        conflict_action=conflict_action,
    )

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(query, values)
            row = cur.fetchone()

            if row is None:
                cur.execute(
                    """
                    SELECT *
                    FROM public.profiles
                    WHERE id = %s
                    LIMIT 1
                    """,
                    (data["id"],),
                )
                row = cur.fetchone()

            conn.commit()
            return _serialize_row(row)
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
# ============================================================
# PostgreSQL compatibility adapter for legacy profiles queries.
# This intentionally mirrors the small subset of the Supabase
# query-builder API used by HealthTribe runtime code.
# ============================================================

import re as _re
from psycopg2.extras import Json as _Json


_IDENTIFIER_RE = _re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")


def _safe_identifier(value: str) -> str:
    value = str(value).strip()
    if not _IDENTIFIER_RE.match(value):
        raise ValueError(f"Unsafe SQL identifier: {value}")
    return value


def _db_value(value):
    if isinstance(value, (dict, list)):
        return _Json(value)
    return value


class _ProfileResponse:
    def __init__(self, data=None, count=None):
        self.data = data if data is not None else []
        self.count = count


class _ProfileNotProxy:
    def __init__(self, query):
        self._query = query

    def is_(self, column: str, value):
        column = _safe_identifier(column)

        if value is None or str(value).lower() == "null":
            self._query._filters.append(("not_null", column, None))
        else:
            self._query._filters.append(("not_equal", column, value))

        return self._query


class _ProfileQuery:
    def __init__(self):
        self._operation = None
        self._select_columns = "*"
        self._count_mode = None

        self._filters = []
        self._order_column = None
        self._order_desc = False
        self._limit = None
        self._offset = None

        self._update_data = None
        self._upsert_data = None
        self._on_conflict = "id"

    @property
    def not_(self):
        return _ProfileNotProxy(self)

    def select(self, columns="*", count=None):
        self._operation = "select"
        self._select_columns = columns or "*"
        self._count_mode = count
        return self

    def eq(self, column: str, value):
        self._filters.append(
            ("eq", _safe_identifier(column), value)
        )
        return self

    def in_(self, column: str, values):
        self._filters.append(
            ("in", _safe_identifier(column), list(values or []))
        )
        return self

    def is_(self, column: str, value):
        column = _safe_identifier(column)

        if value is None or str(value).lower() == "null":
            self._filters.append(("is_null", column, None))
        else:
            self._filters.append(("eq", column, value))

        return self

    def order(self, column: str, desc=False):
        self._order_column = _safe_identifier(column)
        self._order_desc = bool(desc)
        return self

    def limit(self, value: int):
        self._limit = int(value)
        return self

    def range(self, start: int, end: int):
        start = int(start)
        end = int(end)
        if start < 0 or end < start:
            raise ValueError("Invalid profiles range")
        self._offset = start
        self._limit = end - start + 1
        return self

    def update(self, data: dict):
        self._operation = "update"
        self._update_data = dict(data or {})
        return self

    def upsert(self, data: dict, on_conflict="id"):
        self._operation = "upsert"
        self._upsert_data = dict(data or {})
        self._on_conflict = on_conflict or "id"
        return self

    def _where_sql(self):
        clauses = []
        params = []

        for kind, column, value in self._filters:
            identifier = sql.Identifier(column)

            if kind == "eq":
                clauses.append(
                    sql.SQL("{} = %s").format(identifier)
                )
                params.append(_db_value(value))

            elif kind == "not_equal":
                clauses.append(
                    sql.SQL("{} IS DISTINCT FROM %s").format(identifier)
                )
                params.append(_db_value(value))

            elif kind == "is_null":
                clauses.append(
                    sql.SQL("{} IS NULL").format(identifier)
                )

            elif kind == "not_null":
                clauses.append(
                    sql.SQL("{} IS NOT NULL").format(identifier)
                )

            elif kind == "in":
                values = list(value or [])

                if not values:
                    clauses.append(sql.SQL("FALSE"))
                else:
                    placeholders = sql.SQL(", ").join(
                        sql.Placeholder() for _ in values
                    )
                    clauses.append(
                        sql.SQL("{} IN ({})").format(
                            identifier,
                            placeholders,
                        )
                    )
                    params.extend(_db_value(v) for v in values)

            else:
                raise ValueError(f"Unsupported profiles filter: {kind}")

        if not clauses:
            return sql.SQL(""), params

        return (
            sql.SQL(" WHERE ") + sql.SQL(" AND ").join(clauses),
            params,
        )

    def _select_sql(self):
        raw = str(self._select_columns or "*").strip()

        if raw == "*":
            return sql.SQL("*")

        columns = [
            _safe_identifier(part.strip())
            for part in raw.split(",")
            if part.strip()
        ]

        if not columns:
            return sql.SQL("*")

        return sql.SQL(", ").join(
            sql.Identifier(column)
            for column in columns
        )

    def _execute_select(self):
        where_sql, params = self._where_sql()

        query = (
            sql.SQL("SELECT ")
            + self._select_sql()
            + sql.SQL(" FROM public.profiles")
            + where_sql
        )

        if self._order_column:
            query += sql.SQL(" ORDER BY {} {}").format(
                sql.Identifier(self._order_column),
                sql.SQL("DESC" if self._order_desc else "ASC"),
            )

        query_params = list(params)

        if self._limit is not None:
            query += sql.SQL(" LIMIT %s")
            query_params.append(self._limit)

        if self._offset is not None:
            query += sql.SQL(" OFFSET %s")
            query_params.append(self._offset)

        conn = _get_connection()
        try:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(query, query_params)
                rows = [
                    _serialize_row(row)
                    for row in cur.fetchall()
                ]

                exact_count = None

                if self._count_mode == "exact":
                    count_query = (
                        sql.SQL(
                            "SELECT COUNT(*) "
                            "FROM public.profiles"
                        )
                        + where_sql
                    )
                    cur.execute(count_query, params)
                    exact_count = int(cur.fetchone()["count"])

                return _ProfileResponse(
                    data=rows,
                    count=exact_count,
                )
        finally:
            conn.close()

    def _execute_update(self):
        data = dict(self._update_data or {})

        if not data:
            return _ProfileResponse(data=[])

        assignments = []
        values = []

        for column, value in data.items():
            column = _safe_identifier(column)
            assignments.append(
                sql.SQL("{} = %s").format(
                    sql.Identifier(column)
                )
            )
            values.append(_db_value(value))

        where_sql, where_params = self._where_sql()

        query = (
            sql.SQL("UPDATE public.profiles SET ")
            + sql.SQL(", ").join(assignments)
            + where_sql
            + sql.SQL(" RETURNING *")
        )

        conn = _get_connection()
        try:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(query, values + where_params)
                rows = [
                    _serialize_row(row)
                    for row in cur.fetchall()
                ]
                conn.commit()
                return _ProfileResponse(data=rows)
        except Exception:
            conn.rollback()
            raise
        finally:
            conn.close()

    def _execute_upsert(self):
        data = dict(self._upsert_data or {})

        if not data:
            return _ProfileResponse(data=[])

        columns = [
            _safe_identifier(column)
            for column in data.keys()
        ]

        values = [
            _db_value(data[column])
            for column in data.keys()
        ]

        conflict_columns = [
            _safe_identifier(part.strip())
            for part in str(self._on_conflict).split(",")
            if part.strip()
        ]

        if not conflict_columns:
            conflict_columns = ["id"]

        insert_columns = sql.SQL(", ").join(
            sql.Identifier(column)
            for column in columns
        )

        placeholders = sql.SQL(", ").join(
            sql.Placeholder()
            for _ in columns
        )

        conflict_sql = sql.SQL(", ").join(
            sql.Identifier(column)
            for column in conflict_columns
        )

        update_columns = [
            column
            for column in columns
            if column not in conflict_columns
        ]

        if update_columns:
            action = sql.SQL("DO UPDATE SET {}").format(
                sql.SQL(", ").join(
                    sql.SQL("{0} = EXCLUDED.{0}").format(
                        sql.Identifier(column)
                    )
                    for column in update_columns
                )
            )
        else:
            action = sql.SQL("DO NOTHING")

        query = sql.SQL(
            """
            INSERT INTO public.profiles ({columns})
            VALUES ({values})
            ON CONFLICT ({conflict})
            {action}
            RETURNING *
            """
        ).format(
            columns=insert_columns,
            values=placeholders,
            conflict=conflict_sql,
            action=action,
        )

        conn = _get_connection()
        try:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(query, values)
                rows = [
                    _serialize_row(row)
                    for row in cur.fetchall()
                ]

                # DO NOTHING can yield no returned row.
                if not rows and "id" in data:
                    cur.execute(
                        """
                        SELECT *
                        FROM public.profiles
                        WHERE id = %s
                        LIMIT 1
                        """,
                        (data["id"],),
                    )
                    row = cur.fetchone()
                    if row is not None:
                        rows = [_serialize_row(row)]

                conn.commit()
                return _ProfileResponse(data=rows)
        except Exception:
            conn.rollback()
            raise
        finally:
            conn.close()

    def execute(self):
        if self._operation == "select":
            return self._execute_select()

        if self._operation == "update":
            return self._execute_update()

        if self._operation == "upsert":
            return self._execute_upsert()

        raise RuntimeError(
            "No profiles query operation selected"
        )


def profile_table():
    """Return an RDS-backed query builder for public.profiles."""
    return _ProfileQuery()
