from dataclasses import dataclass
from typing import Any, Dict, List, Optional, Union

from psycopg2 import sql
from psycopg2.extras import RealDictCursor

from repositories.profiles import _get_connection


_ALLOWED_TABLES = {
    "notifications",
    "ap_notifications",
    "ap_push_tokens",
}


@dataclass
class NotificationResponse:
    data: List[Dict[str, Any]]
    count: Optional[int] = None


class NotificationQuery:
    def __init__(self, table_name: str):
        if table_name not in _ALLOWED_TABLES:
            raise ValueError(f"Unsupported notification table: {table_name}")

        self.table_name = table_name
        self._operation = "select"
        self._columns = "*"
        self._count_requested = False

        self._filters: List[tuple[str, Any]] = []
        self._in_filters: List[tuple[str, List[Any]]] = []
        self._order_column: Optional[str] = None
        self._order_desc = False
        self._limit: Optional[int] = None
        self._range_start: Optional[int] = None
        self._range_end: Optional[int] = None

        self._payload: Any = None

    def select(self, columns: str = "*", count: Any = None):
        self._operation = "select"
        self._columns = columns
        self._count_requested = count is not None
        return self

    def eq(self, column: str, value: Any):
        self._filters.append((column, value))
        return self

    def in_(self, column: str, values):
        values = list(values or [])
        self._in_filters.append((column, values))
        return self

    def match(self, values: Dict[str, Any]):
        for column, value in values.items():
            self._filters.append((column, value))
        return self

    def order(self, column: str, desc: bool = False):
        self._order_column = column
        self._order_desc = bool(desc)
        return self

    def limit(self, value: int):
        self._limit = int(value)
        return self

    def range(self, start: int, end: int):
        self._range_start = int(start)
        self._range_end = int(end)
        return self

    def insert(self, payload: Union[Dict[str, Any], List[Dict[str, Any]]]):
        self._operation = "insert"
        self._payload = payload
        return self

    def update(self, payload: Dict[str, Any]):
        self._operation = "update"
        self._payload = payload
        return self

    def delete(self):
        self._operation = "delete"
        return self

    def _where_clause(self):
        if not self._filters and not self._in_filters:
            return sql.SQL(""), []

        pieces = []
        params = []

        for column, value in self._filters:
            pieces.append(
                sql.SQL("{} = %s").format(sql.Identifier(column))
            )
            params.append(value)

        for column, values in self._in_filters:
            if not values:
                pieces.append(sql.SQL("FALSE"))
                continue

            placeholders = sql.SQL(", ").join(
                sql.Placeholder()
                for _ in values
            )

            pieces.append(
                sql.SQL("{} IN ({})").format(
                    sql.Identifier(column),
                    placeholders,
                )
            )
            params.extend(values)

        return (
            sql.SQL(" WHERE ") + sql.SQL(" AND ").join(pieces),
            params,
        )

    def _select_columns(self):
        if self._columns.strip() == "*":
            return sql.SQL("*")

        names = [name.strip() for name in self._columns.split(",")]
        return sql.SQL(", ").join(sql.Identifier(name) for name in names)

    def _execute_select(self, conn):
        where_sql, params = self._where_clause()

        query = (
            sql.SQL("SELECT {} FROM public.{}")
            .format(
                self._select_columns(),
                sql.Identifier(self.table_name),
            )
            + where_sql
        )

        if self._order_column:
            direction = sql.SQL("DESC") if self._order_desc else sql.SQL("ASC")
            query += sql.SQL(" ORDER BY {} {}").format(
                sql.Identifier(self._order_column),
                direction,
            )

        if self._range_start is not None and self._range_end is not None:
            row_limit = self._range_end - self._range_start + 1
            query += sql.SQL(" LIMIT %s OFFSET %s")
            params.extend([row_limit, self._range_start])
        elif self._limit is not None:
            query += sql.SQL(" LIMIT %s")
            params.append(self._limit)

        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(query, params)
            rows = [dict(row) for row in cur.fetchall()]

        exact_count = None

        if self._count_requested:
            count_where_sql, count_params = self._where_clause()

            count_query = (
                sql.SQL("SELECT COUNT(*) AS total FROM public.{}")
                .format(sql.Identifier(self.table_name))
                + count_where_sql
            )

            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(count_query, count_params)
                exact_count = int(cur.fetchone()["total"])

        return NotificationResponse(data=rows, count=exact_count)

    def _insert_one(self, cur, row: Dict[str, Any]):
        if not row:
            raise ValueError("Insert payload cannot be empty")

        columns = list(row.keys())
        values = [row[column] for column in columns]

        query = sql.SQL(
            "INSERT INTO public.{} ({}) VALUES ({}) RETURNING *"
        ).format(
            sql.Identifier(self.table_name),
            sql.SQL(", ").join(sql.Identifier(column) for column in columns),
            sql.SQL(", ").join(sql.Placeholder() for _ in columns),
        )

        cur.execute(query, values)
        return dict(cur.fetchone())

    def _execute_insert(self, conn):
        payload = self._payload

        if isinstance(payload, dict):
            rows = [payload]
        elif isinstance(payload, list):
            rows = payload
        else:
            raise ValueError("Insert payload must be dict or list of dicts")

        output = []

        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            for row in rows:
                output.append(self._insert_one(cur, row))

        conn.commit()
        return NotificationResponse(data=output)

    def _execute_update(self, conn):
        if not isinstance(self._payload, dict) or not self._payload:
            raise ValueError("Update payload must be a non-empty dict")

        set_parts = []
        params = []

        for column, value in self._payload.items():
            set_parts.append(
                sql.SQL("{} = %s").format(sql.Identifier(column))
            )
            params.append(value)

        where_sql, where_params = self._where_clause()
        params.extend(where_params)

        query = (
            sql.SQL("UPDATE public.{} SET {}")
            .format(
                sql.Identifier(self.table_name),
                sql.SQL(", ").join(set_parts),
            )
            + where_sql
            + sql.SQL(" RETURNING *")
        )

        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(query, params)
            rows = [dict(row) for row in cur.fetchall()]

        conn.commit()
        return NotificationResponse(data=rows)

    def _execute_delete(self, conn):
        where_sql, params = self._where_clause()

        query = (
            sql.SQL("DELETE FROM public.{}")
            .format(sql.Identifier(self.table_name))
            + where_sql
            + sql.SQL(" RETURNING *")
        )

        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(query, params)
            rows = [dict(row) for row in cur.fetchall()]

        conn.commit()
        return NotificationResponse(data=rows)

    def execute(self):
        conn = _get_connection()

        try:
            if self._operation == "select":
                return self._execute_select(conn)

            if self._operation == "insert":
                return self._execute_insert(conn)

            if self._operation == "update":
                return self._execute_update(conn)

            if self._operation == "delete":
                return self._execute_delete(conn)

            raise ValueError(f"Unsupported operation: {self._operation}")

        except Exception:
            conn.rollback()
            raise
        finally:
            conn.close()


def notification_table(table_name: str) -> NotificationQuery:
    return NotificationQuery(table_name)