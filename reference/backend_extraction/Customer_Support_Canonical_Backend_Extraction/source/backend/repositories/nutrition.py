from dataclasses import dataclass
import os
import uuid
from datetime import date, datetime
from decimal import Decimal
from typing import Any, Dict, List, Optional

import psycopg2
from psycopg2 import sql
from psycopg2.extras import Json, RealDictCursor


def _get_database_url() -> str:
    database_url = os.environ.get("DATABASE_URL") or os.environ.get("DIRECT_URL")
    if not database_url:
        raise RuntimeError("DATABASE_URL or DIRECT_URL is required")
    return database_url


def _serialize_value(value: Any) -> Any:
    if isinstance(value, datetime):
        if value.microsecond == 0:
            return value.isoformat(timespec="seconds")

        rendered = value.isoformat(timespec="microseconds")
        if value.utcoffset() is not None:
            core = rendered[:-6]
            timezone_suffix = rendered[-6:]
            return core.rstrip("0") + timezone_suffix

        return rendered.rstrip("0")

    if isinstance(value, date):
        return value.isoformat()

    if isinstance(value, uuid.UUID):
        return str(value)

    if isinstance(value, Decimal):
        return str(value)

    if isinstance(value, dict):
        return {k: _serialize_value(v) for k, v in value.items()}

    if isinstance(value, list):
        return [_serialize_value(v) for v in value]

    return value


def _serialize_row(row: Dict[str, Any]) -> Dict[str, Any]:
    return {key: _serialize_value(value) for key, value in row.items()}


def list_diary_entries(user_id: str, entry_date: str) -> List[Dict[str, Any]]:
    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.nutrition_diary
                WHERE user_id = %s
                  AND date = %s
                ORDER BY created_at ASC
                """,
                (user_id, entry_date),
            )
            rows = cur.fetchall()

    return [_serialize_row(dict(row)) for row in rows]


def get_nutrition_goals(user_id: str) -> Optional[Dict[str, Any]]:
    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.nutrition_goals
                WHERE user_id = %s
                LIMIT 1
                """,
                (user_id,),
            )
            row = cur.fetchone()

    return _serialize_row(dict(row)) if row else None

def list_conversations(
    user_id: str,
    page: int,
    limit: int,
) -> List[Dict[str, Any]]:
    offset = (page - 1) * limit

    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT
                    id,
                    title,
                    context_type,
                    created_at,
                    updated_at
                FROM public.ai_conversations
                WHERE user_id = %s
                ORDER BY updated_at DESC
                OFFSET %s
                LIMIT %s
                """,
                (user_id, offset, limit),
            )
            rows = cur.fetchall()

    return [_serialize_row(dict(row)) for row in rows]


def get_conversation(
    conversation_id: str,
) -> Optional[Dict[str, Any]]:
    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT
                    id,
                    user_id,
                    title,
                    context_type,
                    created_at
                FROM public.ai_conversations
                WHERE id = %s
                LIMIT 1
                """,
                (conversation_id,),
            )
            row = cur.fetchone()

    return _serialize_row(dict(row)) if row else None


def list_conversation_messages(
    conversation_id: str,
    page: int,
    limit: int,
) -> List[Dict[str, Any]]:
    offset = (page - 1) * limit

    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT
                    id,
                    role,
                    content,
                    image_url,
                    image_analysis,
                    created_at
                FROM public.ai_chat_messages
                WHERE conversation_id = %s
                ORDER BY created_at ASC
                OFFSET %s
                LIMIT %s
                """,
                (conversation_id, offset, limit),
            )
            rows = cur.fetchall()

    return [_serialize_row(dict(row)) for row in rows]


# ============================================================
# Supabase-compatible Nutrition table adapter
# ============================================================

_ALLOWED_TABLES = {
    "nutrition_diary",
    "nutrition_goals",
    "food_items_cache",
    "food_recommendations",
}


@dataclass
class NutritionResponse:
    data: list
    count: Optional[int] = None


def _adapt_value(value: Any):
    if isinstance(value, (dict, list)):
        return Json(value)
    return value


class NutritionQuery:
    def __init__(self, table_name: str):
        if table_name not in _ALLOWED_TABLES:
            raise ValueError(f"Unsupported nutrition table: {table_name}")

        self.table_name = table_name
        self._operation = "select"
        self._columns = "*"
        self._filters = []
        self._limit = None
        self._order = None
        self._payload = None
        self._on_conflict = None

    def select(self, columns="*", count=None):
        self._operation = "select"
        self._columns = columns
        return self

    def eq(self, column, value):
        self._filters.append(("eq", column, value))
        return self

    def gte(self, column, value):
        self._filters.append(("gte", column, value))
        return self

    def lte(self, column, value):
        self._filters.append(("lte", column, value))
        return self

    def ilike(self, column, value):
        self._filters.append(("ilike", column, value))
        return self

    def limit(self, value):
        self._limit = int(value)
        return self

    def order(self, column, desc=False):
        self._order = (column, bool(desc))
        return self

    def insert(self, payload):
        self._operation = "insert"
        self._payload = payload
        return self

    def update(self, payload):
        self._operation = "update"
        self._payload = payload
        return self

    def delete(self):
        self._operation = "delete"
        return self

    def upsert(self, payload, on_conflict=None):
        self._operation = "upsert"
        self._payload = payload
        self._on_conflict = on_conflict
        return self

    def _where_clause(self):
        if not self._filters:
            return sql.SQL(""), []

        clauses = []
        values = []

        op_map = {
            "eq": "=",
            "gte": ">=",
            "lte": "<=",
            "ilike": "ILIKE",
        }

        for op, column, value in self._filters:
            clauses.append(
                sql.SQL("{} {} %s").format(
                    sql.Identifier(column),
                    sql.SQL(op_map[op]),
                )
            )
            values.append(_adapt_value(value))

        return (
            sql.SQL(" WHERE ") + sql.SQL(" AND ").join(clauses),
            values,
        )

    def _select_columns(self):
        if self._columns.strip() == "*":
            return sql.SQL("*")

        columns = [
            col.strip()
            for col in self._columns.split(",")
            if col.strip()
        ]

        return sql.SQL(", ").join(
            sql.Identifier(column)
            for column in columns
        )

    def _execute_select(self, cur):
        where_sql, values = self._where_clause()

        query = (
            sql.SQL("SELECT {} FROM public.{}").format(
                self._select_columns(),
                sql.Identifier(self.table_name),
            )
            + where_sql
        )

        if self._order is not None:
            order_column, descending = self._order

            query += sql.SQL(" ORDER BY {} {}").format(
                sql.Identifier(order_column),
                sql.SQL("DESC" if descending else "ASC"),
            )

        if self._limit is not None:
            query += sql.SQL(" LIMIT %s")
            values.append(self._limit)

        cur.execute(query, values)
        return NutritionResponse(data=[_serialize_row(dict(row)) for row in cur.fetchall()])

    def _execute_insert(self, cur):
        rows = self._payload if isinstance(self._payload, list) else [self._payload]

        if not rows:
            return NutritionResponse(data=[])

        columns = list(rows[0].keys())

        query = sql.SQL(
            "INSERT INTO public.{} ({}) VALUES ({}) RETURNING *"
        ).format(
            sql.Identifier(self.table_name),
            sql.SQL(", ").join(map(sql.Identifier, columns)),
            sql.SQL(", ").join(sql.Placeholder() for _ in columns),
        )

        result = []

        for row in rows:
            values = [_adapt_value(row[column]) for column in columns]
            cur.execute(query, values)
            result.append(_serialize_row(dict(cur.fetchone())))

        return NutritionResponse(data=result)

    def _execute_update(self, cur):
        payload = self._payload or {}

        if not payload:
            return NutritionResponse(data=[])

        assignments = []
        values = []

        for column, value in payload.items():
            assignments.append(
                sql.SQL("{} = %s").format(sql.Identifier(column))
            )
            values.append(_adapt_value(value))

        where_sql, where_values = self._where_clause()
        values.extend(where_values)

        query = (
            sql.SQL("UPDATE public.{} SET {}").format(
                sql.Identifier(self.table_name),
                sql.SQL(", ").join(assignments),
            )
            + where_sql
            + sql.SQL(" RETURNING *")
        )

        cur.execute(query, values)
        return NutritionResponse(data=[_serialize_row(dict(row)) for row in cur.fetchall()])

    def _execute_delete(self, cur):
        where_sql, values = self._where_clause()

        query = (
            sql.SQL("DELETE FROM public.{}").format(
                sql.Identifier(self.table_name)
            )
            + where_sql
            + sql.SQL(" RETURNING *")
        )

        cur.execute(query, values)
        return NutritionResponse(data=[_serialize_row(dict(row)) for row in cur.fetchall()])

    def _execute_upsert(self, cur):
        if not isinstance(self._payload, dict):
            raise ValueError("Nutrition upsert currently requires a dict payload")

        if not self._on_conflict:
            raise ValueError("on_conflict is required for nutrition upsert")

        columns = list(self._payload.keys())
        values = [_adapt_value(self._payload[column]) for column in columns]

        update_columns = [
            column
            for column in columns
            if column != self._on_conflict
        ]

        if not update_columns:
            raise ValueError("No update columns available for upsert")

        assignments = sql.SQL(", ").join(
            sql.SQL("{} = EXCLUDED.{}").format(
                sql.Identifier(column),
                sql.Identifier(column),
            )
            for column in update_columns
        )

        query = sql.SQL(
            """
            INSERT INTO public.{} ({})
            VALUES ({})
            ON CONFLICT ({})
            DO UPDATE SET {}
            RETURNING *
            """
        ).format(
            sql.Identifier(self.table_name),
            sql.SQL(", ").join(map(sql.Identifier, columns)),
            sql.SQL(", ").join(sql.Placeholder() for _ in columns),
            sql.Identifier(self._on_conflict),
            assignments,
        )

        cur.execute(query, values)
        return NutritionResponse(data=[_serialize_row(dict(row)) for row in cur.fetchall()])

    def execute(self):
        conn = psycopg2.connect(_get_database_url())

        try:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                if self._operation == "select":
                    response = self._execute_select(cur)

                elif self._operation == "insert":
                    response = self._execute_insert(cur)

                elif self._operation == "update":
                    response = self._execute_update(cur)

                elif self._operation == "delete":
                    response = self._execute_delete(cur)

                elif self._operation == "upsert":
                    response = self._execute_upsert(cur)

                else:
                    raise ValueError(
                        f"Unsupported operation: {self._operation}"
                    )

            conn.commit()
            return response

        except Exception:
            conn.rollback()
            raise

        finally:
            conn.close()


def nutrition_table(table_name: str):
    return NutritionQuery(table_name)
