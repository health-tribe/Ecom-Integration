from dataclasses import dataclass
from datetime import date, datetime
from decimal import Decimal
from uuid import UUID

from psycopg2 import sql
from psycopg2.extras import Json, RealDictCursor

from repositories.profiles import _get_connection


_ALLOWED_TABLES = {
    "user_relationships",
    "user_follows",
}


@dataclass
class _Response:
    data: list
    count: int | None = None


def _serialize_value(value):
    if isinstance(value, (datetime, date)):
        return value.isoformat()
    if isinstance(value, UUID):
        return str(value)
    if isinstance(value, Decimal):
        return str(value)
    if isinstance(value, dict):
        return {k: _serialize_value(v) for k, v in value.items()}
    if isinstance(value, list):
        return [_serialize_value(v) for v in value]
    return value


def _serialize_row(row):
    return {k: _serialize_value(v) for k, v in dict(row).items()}


def _db_value(value):
    if isinstance(value, (dict, list)):
        return Json(value)
    return value


class _SocialGraphQuery:
    def __init__(self, table_name: str):
        if table_name not in _ALLOWED_TABLES:
            raise ValueError(f"Unsupported social graph table: {table_name}")

        self._table = table_name
        self._operation = "select"
        self._columns = ["*"]
        self._filters = []
        self._order_column = None
        self._order_desc = False
        self._limit = None
        self._payload = None
        self._on_conflict = None

    def select(self, columns="*"):
        self._operation = "select"

        if columns == "*":
            self._columns = ["*"]
        else:
            self._columns = [
                col.strip()
                for col in columns.split(",")
                if col.strip()
            ]

        return self

    def eq(self, column, value):
        self._filters.append(("eq", column, value))
        return self

    def in_(self, column, values):
        self._filters.append(("in", column, list(values)))
        return self

    def match(self, values: dict):
        for column, value in values.items():
            self.eq(column, value)
        return self

    def order(self, column, desc=False):
        self._order_column = column
        self._order_desc = bool(desc)
        return self

    def limit(self, value):
        self._limit = int(value)
        return self

    def update(self, payload: dict):
        self._operation = "update"
        self._payload = dict(payload)
        return self

    def delete(self):
        self._operation = "delete"
        return self

    def upsert(self, payload: dict, on_conflict=None):
        self._operation = "upsert"
        self._payload = dict(payload)
        self._on_conflict = on_conflict
        return self

    def _where_sql(self):
        parts = []
        params = []

        for op, column, value in self._filters:
            ident = sql.Identifier(column)

            if op == "eq":
                if value is None:
                    parts.append(
                        sql.SQL("{} IS NULL").format(ident)
                    )
                else:
                    parts.append(
                        sql.SQL("{} = %s").format(ident)
                    )
                    params.append(_db_value(value))

            elif op == "in":
                values = list(value)

                if not values:
                    parts.append(sql.SQL("FALSE"))
                else:
                    placeholders = sql.SQL(", ").join(
                        sql.Placeholder() for _ in values
                    )
                    parts.append(
                        sql.SQL("{} IN ({})").format(
                            ident,
                            placeholders,
                        )
                    )
                    params.extend(_db_value(v) for v in values)

        if not parts:
            return sql.SQL(""), params

        return (
            sql.SQL(" WHERE ") + sql.SQL(" AND ").join(parts),
            params,
        )

    def _returning_all(self):
        return sql.SQL(" RETURNING *")

    def execute(self):
        conn = _get_connection()

        try:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                table_ident = sql.Identifier("public", self._table)

                if self._operation == "select":
                    if self._columns == ["*"]:
                        columns_sql = sql.SQL("*")
                    else:
                        columns_sql = sql.SQL(", ").join(
                            sql.Identifier(col)
                            for col in self._columns
                        )

                    query = sql.SQL("SELECT {} FROM {}").format(
                        columns_sql,
                        table_ident,
                    )

                    where_sql, params = self._where_sql()
                    query += where_sql

                    if self._order_column:
                        query += sql.SQL(" ORDER BY {} {}").format(
                            sql.Identifier(self._order_column),
                            sql.SQL(
                                "DESC"
                                if self._order_desc
                                else "ASC"
                            ),
                        )

                    if self._limit is not None:
                        query += sql.SQL(" LIMIT %s")
                        params.append(self._limit)

                    cur.execute(query, params)
                    rows = cur.fetchall()

                    return _Response(
                        data=[_serialize_row(row) for row in rows]
                    )

                if self._operation == "update":
                    if not self._payload:
                        return _Response(data=[])

                    assignments = []
                    params = []

                    for column, value in self._payload.items():
                        assignments.append(
                            sql.SQL("{} = %s").format(
                                sql.Identifier(column)
                            )
                        )
                        params.append(_db_value(value))

                    query = sql.SQL("UPDATE {} SET {}").format(
                        table_ident,
                        sql.SQL(", ").join(assignments),
                    )

                    where_sql, where_params = self._where_sql()
                    query += where_sql
                    params.extend(where_params)
                    query += self._returning_all()

                    cur.execute(query, params)
                    rows = cur.fetchall()
                    conn.commit()

                    return _Response(
                        data=[_serialize_row(row) for row in rows]
                    )

                if self._operation == "delete":
                    query = sql.SQL("DELETE FROM {}").format(
                        table_ident
                    )

                    where_sql, params = self._where_sql()
                    query += where_sql
                    query += self._returning_all()

                    cur.execute(query, params)
                    rows = cur.fetchall()
                    conn.commit()

                    return _Response(
                        data=[_serialize_row(row) for row in rows]
                    )

                if self._operation == "upsert":
                    if not self._payload:
                        return _Response(data=[])

                    columns = list(self._payload.keys())
                    values = [
                        _db_value(self._payload[col])
                        for col in columns
                    ]

                    query = sql.SQL(
                        "INSERT INTO {} ({}) VALUES ({})"
                    ).format(
                        table_ident,
                        sql.SQL(", ").join(
                            sql.Identifier(col)
                            for col in columns
                        ),
                        sql.SQL(", ").join(
                            sql.Placeholder()
                            for _ in columns
                        ),
                    )

                    if self._on_conflict:
                        conflict_columns = [
                            col.strip()
                            for col in self._on_conflict.split(",")
                            if col.strip()
                        ]

                        update_columns = [
                            col
                            for col in columns
                            if col not in conflict_columns
                        ]

                        if update_columns:
                            updates = sql.SQL(", ").join(
                                sql.SQL("{} = EXCLUDED.{}").format(
                                    sql.Identifier(col),
                                    sql.Identifier(col),
                                )
                                for col in update_columns
                            )

                            query += sql.SQL(
                                " ON CONFLICT ({}) DO UPDATE SET {}"
                            ).format(
                                sql.SQL(", ").join(
                                    sql.Identifier(col)
                                    for col in conflict_columns
                                ),
                                updates,
                            )
                        else:
                            query += sql.SQL(
                                " ON CONFLICT ({}) DO NOTHING"
                            ).format(
                                sql.SQL(", ").join(
                                    sql.Identifier(col)
                                    for col in conflict_columns
                                )
                            )

                    query += self._returning_all()

                    cur.execute(query, values)
                    rows = cur.fetchall()
                    conn.commit()

                    return _Response(
                        data=[_serialize_row(row) for row in rows]
                    )

                raise ValueError(
                    f"Unsupported operation: {self._operation}"
                )

        except Exception:
            conn.rollback()
            raise
        finally:
            conn.close()


def social_graph_table(table_name: str):
    return _SocialGraphQuery(table_name)