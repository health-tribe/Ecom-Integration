from dataclasses import dataclass
from typing import Any, Dict, List, Optional, Union

from psycopg2 import sql
from psycopg2.extras import Json, RealDictCursor

from repositories.profiles import _get_connection


_ALLOWED_TABLES = {
    "tf_workout_plans",
    "tf_exercises",
    "workout_sessions",
    "tf_workout_days",
    "tf_day_exercises",
    "workout_session_progress",
}


@dataclass
class FitnessResponse:
    data: List[Dict[str, Any]]
    count: Optional[int] = None


def _adapt_value(value: Any):
    if isinstance(value, (dict, list)):
        return Json(value)
    return value


class FitnessQuery:
    def __init__(self, table_name: str):
        if table_name not in _ALLOWED_TABLES:
            raise ValueError(f"Unsupported fitness table: {table_name}")

        self.table_name = table_name
        self._operation = "select"
        self._columns = "*"
        self._count_requested = False

        self._filters: List[tuple[str, str, Any]] = []

        self._order_column: Optional[str] = None
        self._order_desc = False

        self._limit: Optional[int] = None
        self._range_start: Optional[int] = None
        self._range_end: Optional[int] = None

        self._payload: Any = None

    def select(self, columns: str = "*", count=None):
        self._operation = "select"
        self._columns = columns
        self._count_requested = count is not None
        return self

    def eq(self, column: str, value: Any):
        self._filters.append(("eq", column, value))
        return self

    def in_(self, column: str, values):
        self._filters.append(("in", column, list(values)))
        return self

    def gte(self, column: str, value: Any):
        self._filters.append(("gte", column, value))
        return self

    def lt(self, column: str, value: Any):
        self._filters.append(("lt", column, value))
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

    def insert(
        self,
        payload: Union[Dict[str, Any], List[Dict[str, Any]]],
    ):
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

    def _is_nested_exercise_select(self) -> bool:
        normalized = self._columns.replace(" ", "")
        return (
            self.table_name == "tf_day_exercises"
            and normalized == "*,tf_exercises(*)"
        )

    def _column_sql(self, column: str, alias: Optional[str] = None):
        if alias:
            return sql.SQL("{}.{}").format(
                sql.Identifier(alias),
                sql.Identifier(column),
            )

        return sql.Identifier(column)

    def _where_clause(self, alias: Optional[str] = None):
        if not self._filters:
            return sql.SQL(""), []

        parts = []
        params = []

        for op, column, value in self._filters:
            col = self._column_sql(column, alias)

            if op == "eq":
                parts.append(
                    sql.SQL("{} = %s").format(col)
                )
                params.append(_adapt_value(value))

            elif op == "gte":
                parts.append(
                    sql.SQL("{} >= %s").format(col)
                )
                params.append(_adapt_value(value))

            elif op == "lt":
                parts.append(
                    sql.SQL("{} < %s").format(col)
                )
                params.append(_adapt_value(value))

            elif op == "in":
                if not value:
                    parts.append(sql.SQL("FALSE"))
                else:
                    placeholders = sql.SQL(", ").join(
                        sql.Placeholder()
                        for _ in value
                    )

                    parts.append(
                        sql.SQL("{} IN ({})").format(
                            col,
                            placeholders,
                        )
                    )

                    params.extend(
                        _adapt_value(item)
                        for item in value
                    )

        return (
            sql.SQL(" WHERE ")
            + sql.SQL(" AND ").join(parts),
            params,
        )

    def _simple_select_columns(self):
        if self._columns.strip() == "*":
            return sql.SQL("*")

        names = [
            name.strip()
            for name in self._columns.split(",")
        ]

        return sql.SQL(", ").join(
            sql.Identifier(name)
            for name in names
        )

    def _build_select_query(self):
        nested = self._is_nested_exercise_select()

        if nested:
            alias = "de"

            query = sql.SQL("""
                SELECT
                    de.*,
                    row_to_json(ex.*) AS tf_exercises
                FROM public.tf_day_exercises AS de
                LEFT JOIN public.tf_exercises AS ex
                  ON ex.id = de.exercise_id
            """)

            where_sql, params = self._where_clause(alias)

        else:
            alias = None

            query = sql.SQL(
                "SELECT {} FROM public.{}"
            ).format(
                self._simple_select_columns(),
                sql.Identifier(self.table_name),
            )

            where_sql, params = self._where_clause()

        query += where_sql

        if self._order_column:
            direction = (
                sql.SQL("DESC")
                if self._order_desc
                else sql.SQL("ASC")
            )

            order_col = self._column_sql(
                self._order_column,
                alias,
            )

            query += sql.SQL(
                " ORDER BY {} {}"
            ).format(
                order_col,
                direction,
            )

        if (
            self._range_start is not None
            and self._range_end is not None
        ):
            limit = (
                self._range_end
                - self._range_start
                + 1
            )

            query += sql.SQL(
                " LIMIT %s OFFSET %s"
            )

            params.extend([
                limit,
                self._range_start,
            ])

        elif self._limit is not None:
            query += sql.SQL(" LIMIT %s")
            params.append(self._limit)

        return query, params

    def _execute_select(self, conn):
        result_count = None

        if self._count_requested:
            count_where, count_params = self._where_clause()

            count_query = (
                sql.SQL(
                    "SELECT COUNT(*) AS count "
                    "FROM public.{}"
                ).format(
                    sql.Identifier(self.table_name)
                )
                + count_where
            )

        query, params = self._build_select_query()

        with conn.cursor(
            cursor_factory=RealDictCursor
        ) as cur:
            if self._count_requested:
                cur.execute(
                    count_query,
                    count_params,
                )

                count_row = cur.fetchone()
                result_count = int(
                    count_row["count"]
                )

            cur.execute(query, params)

            rows = [
                dict(row)
                for row in cur.fetchall()
            ]

        return FitnessResponse(
            data=rows,
            count=result_count,
        )

    def _insert_one(
        self,
        cur,
        row: Dict[str, Any],
    ):
        if not row:
            raise ValueError(
                "Insert payload cannot be empty"
            )

        columns = list(row.keys())

        values = [
            _adapt_value(row[column])
            for column in columns
        ]

        query = sql.SQL(
            "INSERT INTO public.{} ({}) "
            "VALUES ({}) RETURNING *"
        ).format(
            sql.Identifier(self.table_name),
            sql.SQL(", ").join(
                sql.Identifier(column)
                for column in columns
            ),
            sql.SQL(", ").join(
                sql.Placeholder()
                for _ in columns
            ),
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
            raise ValueError(
                "Insert payload must be dict "
                "or list of dicts"
            )

        output = []

        with conn.cursor(
            cursor_factory=RealDictCursor
        ) as cur:
            for row in rows:
                output.append(
                    self._insert_one(cur, row)
                )

        conn.commit()

        return FitnessResponse(data=output)

    def _execute_update(self, conn):
        if (
            not isinstance(self._payload, dict)
            or not self._payload
        ):
            raise ValueError(
                "Update payload must be "
                "a non-empty dict"
            )

        set_parts = []
        params = []

        for column, value in self._payload.items():
            set_parts.append(
                sql.SQL("{} = %s").format(
                    sql.Identifier(column)
                )
            )

            params.append(
                _adapt_value(value)
            )

        where_sql, where_params = (
            self._where_clause()
        )

        params.extend(where_params)

        query = (
            sql.SQL(
                "UPDATE public.{} SET {}"
            ).format(
                sql.Identifier(self.table_name),
                sql.SQL(", ").join(set_parts),
            )
            + where_sql
            + sql.SQL(" RETURNING *")
        )

        with conn.cursor(
            cursor_factory=RealDictCursor
        ) as cur:
            cur.execute(query, params)

            rows = [
                dict(row)
                for row in cur.fetchall()
            ]

        conn.commit()

        return FitnessResponse(data=rows)

    def _execute_delete(self, conn):
        where_sql, params = self._where_clause()

        query = (
            sql.SQL(
                "DELETE FROM public.{}"
            ).format(
                sql.Identifier(self.table_name)
            )
            + where_sql
            + sql.SQL(" RETURNING *")
        )

        with conn.cursor(
            cursor_factory=RealDictCursor
        ) as cur:
            cur.execute(query, params)

            rows = [
                dict(row)
                for row in cur.fetchall()
            ]

        conn.commit()

        return FitnessResponse(data=rows)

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

            raise ValueError(
                f"Unsupported operation: "
                f"{self._operation}"
            )

        except Exception:
            conn.rollback()
            raise

        finally:
            conn.close()


def fitness_table(
    table_name: str,
) -> FitnessQuery:
    return FitnessQuery(table_name)