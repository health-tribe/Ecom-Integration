from dataclasses import dataclass
from datetime import date, datetime
from decimal import Decimal
from enum import Enum
from typing import Any, Optional
import uuid

import psycopg2
from psycopg2 import sql
from psycopg2.extras import Json, RealDictCursor

from repositories.profiles import _get_connection


_ALLOWED_TABLES = {
    "tribes",
    "tribe_members",
    "stories",
    "story_comments",
    "story_comment_likes",
    "story_fires",
    "story_likes",
    "board_posts",
    "board_configs",
    "board_profiles",
    "health_comments",
    "mm_user_history",
    "ai_inferences",
    "user_events",

    # Batch 2 residual migration
    "mm_sessions",
    "mm_player_themes",
    "tf_browse_items",
    "tf_user_favorites",
    "sd_pathways",
    "pb_game_state",
    "pb_dialogs",
    "pb_npc_types",
    "pb_scenarios",
    "pb_grid_plots",
    "thoughts",
    "thought_assets",
    "thought_categories",
    "thought_signals",
    "ap_challenge_items",
    "ap_invite_items",
    "user_roles",
    "msg91_webhook_events",
    "program_pricing",
    "program_pricing_tiers",
    "program_expert_requests",
    "chat_history",
    "program_milestones",
    "sharing_audit_log",
    "program_phases",
    "certificates",
    "programs",
    "discount_codes",
    "user_masterclass_access",
    "event_rsvps",
    "appointment_remarks",
    "snapshots",
    "program_sessions",
    "program_expert_mappings",
    "disease_profiles",
    "program_session_participants",
    "wellness_submissions",
    "error_pages",
    "vital_sharing",
    "health_insights",
    "expert_availability",
    "program_enrollments",
    "ai_chat_messages",
    "password_reset_otps",
    "ai_conversations",
    "expert_profiles",
    "appointments",
    "bug_reports",

    # Learn Hub final AWS migration
    "registration_campaigns",
    "masterclasses",
    "modules",
    "expert_categories",
    "expert_data_permissions",
    "mandatory_data_flags",
    "platform_settings",
    "leads",
    "lead_notes",
    "lead_activities",
    "consultation_requests",
    "reviews",
    "user_progress",
    "job_postings",
    "job_applications",
    "user_activity_log",

}


@dataclass
class CommunityResponse:
    data: list
    count: Optional[int] = None


def _adapt_value(value: Any):
    if isinstance(value, Enum):
        return value.value

    if isinstance(value, (dict, list)):
        return Json(value)

    return value


def _serialize_value(value: Any):
    if isinstance(value, datetime):
        return value.isoformat()

    if isinstance(value, date):
        return value.isoformat()

    if isinstance(value, uuid.UUID):
        return str(value)

    if isinstance(value, Decimal):
        return float(value)

    return value


def _serialize_row(row):
    return {
        key: _serialize_value(value)
        for key, value in dict(row).items()
    }


class CommunityQuery:
    def __init__(self, table_name: str):
        if table_name not in _ALLOWED_TABLES:
            raise ValueError(
                f"Unsupported community table: {table_name}"
            )

        self.table_name = table_name

        self._operation = "select"
        self._columns = "*"
        self._filters = []

        self._count_requested = False

        self._order = None
        self._limit = None
        self._range = None

        self._payload = None
        self._on_conflict = None

    # ---------------------------------------------------------
    # Query construction
    # ---------------------------------------------------------

    def select(self, columns="*", count=None):
        self._operation = "select"
        self._columns = columns
        self._count_requested = count is not None
        return self

    def eq(self, column, value):
        self._filters.append(("eq", column, value))
        return self

    def neq(self, column, value):
        self._filters.append(("neq", column, value))
        return self

    def in_(self, column, values):
        self._filters.append(("in", column, list(values)))
        return self

    def ilike(self, column, value):
        self._filters.append(("ilike", column, value))
        return self

    def is_(self, column, value):
        self._filters.append(("is", column, value))
        return self

    def match(self, values):
        for column, value in values.items():
            self.eq(column, value)
        return self

    def order(self, column, desc=False):
        self._order = (column, bool(desc))
        return self

    def limit(self, value):
        self._limit = int(value)
        return self

    def range(self, start, end):
        start = int(start)
        end = int(end)

        if start < 0 or end < start:
            raise ValueError(
                f"Invalid range: start={start}, end={end}"
            )

        self._range = (start, end)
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

    # ---------------------------------------------------------
    # SQL helpers
    # ---------------------------------------------------------

    def _where_clause(self):
        if not self._filters:
            return sql.SQL(""), []

        clauses = []
        values = []

        for op, column, value in self._filters:
            ident = sql.Identifier(column)

            if op == "eq":
                if value is None:
                    clauses.append(
                        sql.SQL("{} IS NULL").format(ident)
                    )
                else:
                    clauses.append(
                        sql.SQL("{} = %s").format(ident)
                    )
                    values.append(_adapt_value(value))

            elif op == "neq":
                if value is None:
                    clauses.append(
                        sql.SQL("{} IS NOT NULL").format(ident)
                    )
                else:
                    clauses.append(
                        sql.SQL("{} <> %s").format(ident)
                    )
                    values.append(_adapt_value(value))

            elif op == "ilike":
                clauses.append(
                    sql.SQL("{} ILIKE %s").format(ident)
                )
                values.append(_adapt_value(value))

            elif op == "in":
                if not value:
                    clauses.append(sql.SQL("FALSE"))
                else:
                    placeholders = sql.SQL(", ").join(
                        sql.Placeholder()
                        for _ in value
                    )

                    clauses.append(
                        sql.SQL("{} IN ({})").format(
                            ident,
                            placeholders,
                        )
                    )

                    values.extend(
                        _adapt_value(item)
                        for item in value
                    )

            elif op == "is":
                normalized = (
                    str(value).strip().lower()
                    if value is not None
                    else "null"
                )

                if normalized == "null":
                    clauses.append(
                        sql.SQL("{} IS NULL").format(ident)
                    )
                elif normalized in ("not.null", "not null"):
                    clauses.append(
                        sql.SQL("{} IS NOT NULL").format(ident)
                    )
                elif normalized == "true":
                    clauses.append(
                        sql.SQL("{} IS TRUE").format(ident)
                    )
                elif normalized == "false":
                    clauses.append(
                        sql.SQL("{} IS FALSE").format(ident)
                    )
                else:
                    raise ValueError(
                        f"Unsupported is_() value: {value!r}"
                    )

            else:
                raise ValueError(
                    f"Unsupported filter operation: {op}"
                )

        return (
            sql.SQL(" WHERE ") +
            sql.SQL(" AND ").join(clauses),
            values,
        )

    def _select_columns(self):
        if self._columns.strip() == "*":
            return sql.SQL("*")

        columns = [
            value.strip()
            for value in self._columns.split(",")
            if value.strip()
        ]

        return sql.SQL(", ").join(
            sql.Identifier(column)
            for column in columns
        )

    # ---------------------------------------------------------
    # SELECT
    # ---------------------------------------------------------

    def _execute_select(self, cur):
        where_sql, values = self._where_clause()

        count_value = None

        if self._count_requested:
            count_query = (
                sql.SQL("SELECT COUNT(*) FROM public.{}").format(
                    sql.Identifier(self.table_name)
                )
                + where_sql
            )

            cur.execute(count_query, list(values))
            count_value = cur.fetchone()["count"]

        query = (
            sql.SQL("SELECT {} FROM public.{}").format(
                self._select_columns(),
                sql.Identifier(self.table_name),
            )
            + where_sql
        )

        query_values = list(values)

        if self._order is not None:
            order_column, descending = self._order

            query += sql.SQL(" ORDER BY {} {}").format(
                sql.Identifier(order_column),
                sql.SQL("DESC" if descending else "ASC"),
            )

        if self._range is not None:
            start, end = self._range

            query += sql.SQL(" LIMIT %s OFFSET %s")
            query_values.extend([
                end - start + 1,
                start,
            ])

        elif self._limit is not None:
            query += sql.SQL(" LIMIT %s")
            query_values.append(self._limit)

        cur.execute(query, query_values)

        data = [
            _serialize_row(row)
            for row in cur.fetchall()
        ]

        return CommunityResponse(
            data=data,
            count=count_value,
        )

    # ---------------------------------------------------------
    # INSERT
    # ---------------------------------------------------------

    def _execute_insert(self, cur):
        rows = (
            self._payload
            if isinstance(self._payload, list)
            else [self._payload]
        )

        if not rows:
            return CommunityResponse(data=[])

        columns = list(rows[0].keys())

        for row in rows:
            if list(row.keys()) != columns:
                raise ValueError(
                    "All batch insert rows must have identical keys"
                )

        query = sql.SQL(
            "INSERT INTO public.{} ({}) VALUES ({}) RETURNING *"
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

        result = []

        for row in rows:
            values = [
                _adapt_value(row[column])
                for column in columns
            ]

            cur.execute(query, values)

            result.append(
                _serialize_row(cur.fetchone())
            )

        return CommunityResponse(data=result)

    # ---------------------------------------------------------
    # UPDATE
    # ---------------------------------------------------------

    def _execute_update(self, cur):
        payload = self._payload or {}

        if not payload:
            return CommunityResponse(data=[])

        assignments = []
        values = []

        for column, value in payload.items():
            assignments.append(
                sql.SQL("{} = %s").format(
                    sql.Identifier(column)
                )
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

        return CommunityResponse(
            data=[
                _serialize_row(row)
                for row in cur.fetchall()
            ]
        )

    # ---------------------------------------------------------
    # DELETE
    # ---------------------------------------------------------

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

        return CommunityResponse(
            data=[
                _serialize_row(row)
                for row in cur.fetchall()
            ]
        )

    # ---------------------------------------------------------
    # UPSERT
    # ---------------------------------------------------------

    def _execute_upsert(self, cur):
        rows = (
            self._payload
            if isinstance(self._payload, list)
            else [self._payload]
        )

        if not rows:
            return CommunityResponse(data=[])

        if not self._on_conflict:
            raise ValueError(
                "on_conflict is required for upsert"
            )

        conflict_columns = [
            value.strip()
            for value in self._on_conflict.split(",")
            if value.strip()
        ]

        if not conflict_columns:
            raise ValueError(
                "No valid on_conflict columns supplied"
            )

        columns = list(rows[0].keys())

        update_columns = [
            column
            for column in columns
            if column not in conflict_columns
        ]

        if update_columns:
            conflict_action = (
                sql.SQL("DO UPDATE SET ") +
                sql.SQL(", ").join(
                    sql.SQL("{} = EXCLUDED.{}").format(
                        sql.Identifier(column),
                        sql.Identifier(column),
                    )
                    for column in update_columns
                )
            )
        else:
            conflict_action = sql.SQL("DO NOTHING")

        query = sql.SQL(
            """
            INSERT INTO public.{} ({})
            VALUES ({})
            ON CONFLICT ({})
            {}
            RETURNING *
            """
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

            sql.SQL(", ").join(
                sql.Identifier(column)
                for column in conflict_columns
            ),

            conflict_action,
        )

        result = []

        for row in rows:
            values = [
                _adapt_value(row[column])
                for column in columns
            ]

            cur.execute(query, values)

            returned = cur.fetchone()

            if returned is not None:
                result.append(
                    _serialize_row(returned)
                )

        return CommunityResponse(data=result)

    # ---------------------------------------------------------
    # Execute
    # ---------------------------------------------------------

    def execute(self):
        conn = _get_connection()

        try:
            with conn.cursor(
                cursor_factory=RealDictCursor
            ) as cur:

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
                        f"Unsupported operation: "
                        f"{self._operation}"
                    )

            conn.commit()
            return response

        except Exception:
            conn.rollback()
            raise

        finally:
            conn.close()


def community_table(table_name: str):
    return CommunityQuery(table_name)

def batch2_table(table_name: str):
    return CommunityQuery(table_name)
def final_db_table(table_name: str):
    return CommunityQuery(table_name)
