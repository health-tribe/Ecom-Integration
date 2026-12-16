from dataclasses import dataclass
from datetime import datetime, timedelta
from decimal import Decimal
from typing import Any, Dict, List, Optional, Union
from psycopg2.extras import RealDictCursor
from psycopg2 import sql
from psycopg2.extras import Json, RealDictCursor

from canonical_identity import get_linked_user_ids
from repositories.profiles import _get_connection
import services.official_challenge_activity as _challenge_activity_svc
from services.official_challenge_activity import (
    _calc_step_pct,
    _effective_window,
    recover_pending_nutrition_challenges,
    recover_pending_step_challenges,
)
from services.universal_completion_rules import (
    evaluate_daily_condition,
    extract_daily_condition,
)
from services.universal_freeze_engine import calculate_protected_streak
from uuid import uuid4
_ALLOWED_TABLES = {
    "challenges",
    "challenge_participants",
    "challenge_templates",
    "ap_request_items",
    "ap_challenge_items",
}


@dataclass
class ChallengeResponse:
    data: List[Dict[str, Any]]
    count: Optional[int] = None


class ChallengeQuery:
    def __init__(self, table_name: str):
        if table_name not in _ALLOWED_TABLES:
            raise ValueError(
                f"Unsupported challenge table: {table_name}"
            )

        self.table_name = table_name
        self._operation = "select"
        self._columns = "*"
        self._count_requested = False
        self._include_draft_titles = False
        self._filters: List[tuple[str, str, Any]] = []
        self._order_column: Optional[str] = None
        self._order_desc = False
        self._range_start: Optional[int] = None
        self._range_end: Optional[int] = None
        self._payload: Any = None

    def select(self, columns: str = "*", count=None):
        self._operation = "select"
        self._columns = columns
        self._count_requested = count is not None
        return self

    def with_draft_titles(self):
        self._include_draft_titles = True
        return self

    def eq(self, column: str, value: Any):
        self._filters.append(("eq", column, value))
        return self

    def in_(self, column: str, values):
        self._filters.append(("in", column, list(values)))
        return self

    def is_(self, column: str, value: Any):
        self._filters.append(("is", column, value))
        return self

    def ilike(self, column: str, pattern: str):
        self._filters.append(("ilike", column, pattern))
        return self

    def order(self, column: str, desc: bool = False):
        self._order_column = column
        self._order_desc = bool(desc)
        return self

    def range(self, start: int, end: int):
        self._range_start = int(start)
        self._range_end = int(end)
        return self

    def insert(
        self,
        payload: Union[
            Dict[str, Any],
            List[Dict[str, Any]],
        ],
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

    def _where_clause(self):
        if not self._filters:
            return sql.SQL(""), []

        parts = []
        params = []

        for op, column, value in self._filters:
            if op == "eq":
                parts.append(
                    sql.SQL("{} = %s").format(
                        sql.Identifier(column)
                    )
                )
                params.append(value)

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
                            sql.Identifier(column),
                            placeholders,
                        )
                    )
                    params.extend(value)

            elif op == "ilike":
                parts.append(
                    sql.SQL("{} ILIKE %s").format(
                        sql.Identifier(column)
                    )
                )
                params.append(value)

            elif op == "is":
                normalized = str(value).strip().lower() if value is not None else "null"
                if normalized == "null":
                    parts.append(sql.SQL("{} IS NULL").format(sql.Identifier(column)))
                elif normalized in ("not.null", "not null"):
                    parts.append(sql.SQL("{} IS NOT NULL").format(sql.Identifier(column)))
                elif normalized == "true":
                    parts.append(sql.SQL("{} IS TRUE").format(sql.Identifier(column)))
                elif normalized == "false":
                    parts.append(sql.SQL("{} IS FALSE").format(sql.Identifier(column)))
                else:
                    raise ValueError(f"Unsupported IS filter value: {value}")

        return (
            sql.SQL(" WHERE ")
            + sql.SQL(" AND ").join(parts),
            params,
        )

    def _select_columns(self):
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

    def _execute_select(self, conn):
        where_sql, params = self._where_clause()

        source = sql.SQL("public.{}").format(sql.Identifier(self.table_name))
        if self._include_draft_titles:
            source = sql.SQL("""
                (
                    SELECT c.*, COALESCE(NULLIF(draft.title, ''), c.title) AS admin_title
                    FROM public.challenges c
                    LEFT JOIN LATERAL (
                        SELECT presentation->>'title' AS title
                        FROM public.challenge_config_versions
                        WHERE challenge_id = c.id AND c.published_at IS NULL
                        ORDER BY version_number DESC
                        LIMIT 1
                    ) draft ON TRUE
                ) AS challenge_list
            """)

        query = sql.SQL("SELECT {} FROM {}").format(self._select_columns(), source) + where_sql

        if self._order_column:
            direction = (
                sql.SQL("DESC")
                if self._order_desc
                else sql.SQL("ASC")
            )

            query += sql.SQL(
                " ORDER BY {} {}"
            ).format(
                sql.Identifier(self._order_column),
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

        result_count = None

        with conn.cursor(
            cursor_factory=RealDictCursor
        ) as cur:
            if self._count_requested:
                count_where_sql, count_params = self._where_clause()

                count_query = (
                    sql.SQL("SELECT COUNT(*) AS count FROM {}").format(source)
                    + count_where_sql
                )

                cur.execute(count_query, count_params)
                count_row = cur.fetchone()
                result_count = int(count_row["count"])

            cur.execute(query, params)
            rows = [
                dict(row)
                for row in cur.fetchall()
            ]

        return ChallengeResponse(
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
            row[column]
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

        return ChallengeResponse(data=output)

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
            if (
                isinstance(value, str)
                and value.lower() == "now()"
            ):
                set_parts.append(
                    sql.SQL("{} = NOW()").format(
                        sql.Identifier(column)
                    )
                )
            else:
                set_parts.append(
                    sql.SQL("{} = %s").format(
                        sql.Identifier(column)
                    )
                )
                params.append(value)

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

        return ChallengeResponse(data=rows)

    def _execute_delete(self, conn):
        if not self._filters:
            raise ValueError(
                "DELETE requires at least one filter"
            )
        where_sql, params = self._where_clause()
        query = (
            sql.SQL("DELETE FROM public.{}").format(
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
        return ChallengeResponse(data=rows)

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


def challenge_table(
    table_name: str,
) -> ChallengeQuery:
    return ChallengeQuery(table_name)


class ChallengeTemplateNotFound(Exception):
    """An optional template ID does not correspond to an existing template."""


def _replace_draft_rewards(cur, challenge_id: str, config_version_id: str, rewards: list[dict[str, Any]]) -> None:
    """Replace reward rows for this draft only."""
    from services.wallet_service import normalize_to_silver

    cur.execute(
        "DELETE FROM public.challenge_rewards WHERE config_version_id = %s::uuid",
        (str(config_version_id),),
    )
    if rewards:
        cur.execute(
            """
            SELECT id::text AS id, activity_code
              FROM public.challenge_activities
             WHERE config_version_id = %s::uuid
            """,
            (str(config_version_id),),
        )
        act_id_by_code = {row[1] if isinstance(row, tuple) else row["activity_code"]: row[0] if isinstance(row, tuple) else row["id"] for row in cur.fetchall()}

        for rw in rewards:
            coins_silver = normalize_to_silver(
                gold=int(rw.get("gold_amount") or 0),
                silver=int(rw.get("silver_amount") or 0),
                require_positive=False,
            )
            xp_val = int(rw.get("xp_amount") or 0)
            act_code = rw.get("activity_code")
            act_id = act_id_by_code.get(act_code) if act_code else None
            cur.execute(
                """
                INSERT INTO public.challenge_rewards
                    (config_version_id, challenge_id, activity_id, reward_code,
                     reward_name, description, trigger_type, trigger_value, coins,
                     xp_amount, reward_rule, evaluation_period, frequency,
                     stacking_mode, reward_group, tier_order, reversal_policy,
                     max_claims_per_day, max_claims_per_cycle, is_active)
                VALUES
                    (%s::uuid, %s::uuid, %s::uuid, %s, %s, %s, %s, %s, %s,
                     %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
                """,
                (
                    str(config_version_id), str(challenge_id), act_id,
                    rw["reward_code"], rw["reward_name"], rw.get("description"),
                    rw["trigger_type"], int(rw.get("trigger_value") or 0),
                    coins_silver, xp_val,
                    Json(rw["reward_rule"]) if rw.get("reward_rule") is not None else None,
                    rw.get("evaluation_period", "CHALLENGE"),
                    rw.get("frequency", "ONCE_PER_CYCLE"),
                    rw.get("stacking_mode", "STACKABLE"),
                    rw.get("reward_group"),
                    int(rw.get("tier_order") or 0),
                    rw.get("reversal_policy"),
                    rw.get("max_claims_per_day"),
                    rw.get("max_claims_per_cycle"),
                    bool(rw.get("is_active", True)),
                ),
            )

def official_rewards_enabled_sql(version_id: str) -> str:
    return (
        "EXISTS (SELECT 1 FROM public.challenge_rewards rw "
        f"WHERE rw.config_version_id = {version_id} AND rw.is_active)"
    )


def official_sources_sql(version_id: str) -> str:
    return (
        "ARRAY(SELECT DISTINCT a.source_type::text FROM public.challenge_activities a "
        f"WHERE a.config_version_id = {version_id} AND a.is_active)"
    )


def official_goal_sql(version_id: str) -> str:
    return (
        "(SELECT CASE WHEN count(*) = 1 THEN "
        "jsonb_build_object('goal_value', min(a.target_value)::text, "
        "'goal_unit', min(a.target_unit)) END "
        "FROM public.challenge_activities a "
        f"WHERE a.config_version_id = {version_id} AND a.is_active)"
    )


def official_experience(row: dict) -> dict:
    sources = set(row.get("activity_source_types") or ())
    return {
        "config_version_id": row.get("config_version_id"),
        "experience_hint": (
            "MEAL" if sources == {"NUTRITION_DIARY"}
            else "STEPS" if sources == {"STEP_COUNT"}
            else "RUNNING" if sources == {"RUNNING_DISTANCE"}
            else "STANDARD"
        ),
        "activity_source_types": sorted(sources),
        **(row.get("activity_goal") or {}),
    }


def create_official_challenge(
    definition: Dict[str, Any],
    admin_id: str,
    *,
    challenge_id: str | None = None,
    card_image_key: str | None = None,
) -> Dict[str, Any]:
    """Atomically create an unpublished OFFICIAL challenge, config and activities.

    Caller validates the request before calling this function. Any SQL failure
    rolls back all inserts. This function deliberately does not publish or run rules.
    """
    challenge_id = challenge_id or str(uuid4())
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor() as cur:
                template_id = definition.get("template_id")
                if template_id is not None:
                    cur.execute(
                        "SELECT 1 FROM public.challenge_templates WHERE id = %s",
                        (str(template_id),),
                    )
                    if cur.fetchone() is None:
                        raise ChallengeTemplateNotFound()

                cur.execute(
                    """
                    INSERT INTO public.challenges
                    (id, template_id, title, description, instructions,
                     progress_prompt_text, card_image_key, metadata,
                     max_participants, status, created_by, challenge_kind,
                     timezone, published_at, is_reward_enabled)
                    VALUES
                    (%s, %s, %s, %s, %s,
                     %s, %s, %s,
                     %s, 'ONGOING', %s, 'OFFICIAL',
                     %s, NULL, FALSE)
                    RETURNING id
                    """,
                    (
                        challenge_id,
                        str(template_id) if template_id is not None else None,
                        definition["title"],
                        definition.get("description"),
                        definition.get("instructions"),
                        definition.get("progress_prompt_text"),
                        card_image_key,
                        Json(definition.get("metadata") or {}),
                        definition.get("max_participants"),
                        str(admin_id),
                        definition["timezone"],
                    ),
                )

                challenge_id = cur.fetchone()[0]

                from services.wallet_service import get_silver_per_gold
                ratio_snap = get_silver_per_gold(cur=cur)

                cur.execute(
                    """
                    INSERT INTO public.challenge_config_versions
                        (challenge_id, version_number, status, duration_days,
                         completion_mode, rules, created_by, activity_reversal_policy,
                         reward_budget_silver, reward_budget_xp, enforce_reward_budget,
                         silver_per_gold_snapshot)
                    VALUES (%s, 1, 'DRAFT', %s, %s, %s, %s, %s, %s, %s, %s, %s)
                    RETURNING id
                    """,
                    (
                        str(challenge_id),
                        definition["duration_days"],
                        definition["completion_mode"],
                        Json(definition["rules"]),
                        str(admin_id),
                        definition["activity_reversal_policy"],
                        definition.get("reward_budget_silver"),
                        definition.get("reward_budget_xp"),
                        bool(definition.get("enforce_reward_budget", False)),
                        ratio_snap,
                    ),
                )
                config_version_id = cur.fetchone()[0]

                for activity in definition["activities"]:
                    cur.execute(
                        """
                        INSERT INTO public.challenge_activities
                            (challenge_id, config_version_id, activity_code,
                             activity_name, description, source_type, source_filter,
                             target_value, target_unit, aggregation, is_required,
                             is_active, sort_order)
                        VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
                        """,
                        (str(challenge_id), str(config_version_id),
                         activity["activity_code"], activity["activity_name"],
                         activity.get("description"), activity["source_type"],
                         Json(activity.get("source_filter", {})),
                         activity["target_value"], activity.get("target_unit", "count"),
                         activity.get("aggregation", "COUNT"),
                         activity.get("is_required", True),
                         activity.get("is_active", True),
                         activity.get("sort_order", 0)),
                    )

                _replace_draft_rewards(
                    cur,
                    str(challenge_id),
                    str(config_version_id),
                    definition.get("rewards") or [],
                )

        return {
            "success": True,
            "challenge_id": str(challenge_id),
            "config_version_id": str(config_version_id),
            "version_number": 1,
            "challenge_kind": "OFFICIAL",
            "config_status": "DRAFT",
            "activity_count": len(definition["activities"]),
        }
    finally:
        conn.close()

class OfficialChallengeNotFound(Exception):
    pass


class OfficialChallengeNotEditable(Exception):
    pass

class OfficialChallengeInvalidDraft(Exception):
    pass


class OfficialChallengeVersionConflict(Exception):
    pass


class ChallengeCapacityReached(Exception):
    pass


class ChallengeEligibilityNotMet(Exception):
    pass


def update_official_challenge(
    challenge_id: str,
    definition: Dict[str, Any],
    *,
    expected_version_lock: int | None = None,
    admin_id: str | None = None,
) -> Dict[str, Any]:
    """Atomically replace an unpublished official draft configuration."""
    conn = _get_connection()

    try:
        with conn:
            with conn.cursor() as cur:
                # Serialize edits and publication on the same challenge.
                cur.execute(
                    """
                    SELECT challenge_kind, status, archived_at, version_lock
                    FROM public.challenges
                    WHERE id = %s
                    FOR UPDATE
                    """,
                    (challenge_id,),
                )
                challenge = cur.fetchone()

                if challenge is None:
                    raise OfficialChallengeNotFound()

                kind, status, archived_at, version_lock = challenge

                if (
                    kind != "OFFICIAL"
                    or status != "ONGOING"
                    or archived_at is not None
                ):
                    raise OfficialChallengeNotEditable()

                if expected_version_lock is not None and int(version_lock) != int(expected_version_lock):
                    raise OfficialChallengeVersionConflict()

                cur.execute(
                    """
                    SELECT id, version_number, status, published_at
                    FROM public.challenge_config_versions
                    WHERE challenge_id = %s
                    ORDER BY version_number DESC
                    LIMIT 1
                    FOR UPDATE
                    """,
                    (challenge_id,),
                )
                config = cur.fetchone()

                if config is None:
                    raise OfficialChallengeNotEditable()

                config_id, version_number, config_status, config_published_at = config

                if config_status != "DRAFT" or config_published_at is not None:
                    raise OfficialChallengeNotEditable()

                # A configuration version attached to participants must not change.
                cur.execute(
                    """
                    SELECT 1
                    FROM public.challenge_participants
                    WHERE config_version_id = %s
                    LIMIT 1
                    """,
                    (str(config_id),),
                )

                if cur.fetchone() is not None:
                    raise OfficialChallengeNotEditable()

                template_id = definition.get("template_id")

                if template_id is not None:
                    cur.execute(
                        """
                        SELECT 1
                        FROM public.challenge_templates
                        WHERE id = %s
                        """,
                        (str(template_id),),
                    )

                    if cur.fetchone() is None:
                        raise ChallengeTemplateNotFound()

                presentation = {
                    key: definition.get(key) for key in (
                        "title", "description", "instructions", "progress_prompt_text",
                        "max_participants", "timezone",
                    )
                }
                if "template_id" in definition:
                    presentation["template_id"] = str(template_id) if template_id is not None else None
                presentation["metadata"] = definition.get("metadata") or {}
                cur.execute(
                    """
                    UPDATE public.challenges
                       SET version_lock = version_lock + 1, updated_at = NOW()
                     WHERE id = %s
                    """,
                    (challenge_id,),
                )

                from services.wallet_service import get_silver_per_gold
                ratio_snap = get_silver_per_gold(cur=cur)

                cur.execute(
                    """
                    UPDATE public.challenge_config_versions
                    SET duration_days = %s,
                        completion_mode = %s,
                        rules = %s,
                        activity_reversal_policy = %s,
                        reward_budget_silver = %s,
                        reward_budget_xp = %s,
                        enforce_reward_budget = %s,
                        silver_per_gold_snapshot = COALESCE(silver_per_gold_snapshot, %s),
                        presentation = COALESCE(presentation, '{}'::jsonb) || %s
                    WHERE id = %s
                    """,
                    (
                        definition["duration_days"],
                        definition["completion_mode"],
                        Json(definition["rules"]),
                        definition["activity_reversal_policy"],
                        definition.get("reward_budget_silver"),
                        definition.get("reward_budget_xp"),
                        bool(definition.get("enforce_reward_budget", False)),
                        ratio_snap,
                        Json(presentation),
                        str(config_id),
                    ),
                )

                # Delete child rewards before replacing activities to satisfy fk_reward_activity.
                cur.execute(
                    "DELETE FROM public.challenge_rewards WHERE config_version_id = %s::uuid",
                    (str(config_id),),
                )

                # Replace only this draft version's activity definitions.
                cur.execute(
                    """
                    DELETE FROM public.challenge_activities
                    WHERE config_version_id = %s
                    """,
                    (str(config_id),),
                )

                for activity in definition["activities"]:
                    cur.execute(
                        """
                        INSERT INTO public.challenge_activities
                            (
                                challenge_id,
                                config_version_id,
                                activity_code,
                                activity_name,
                                description,
                                source_type,
                                source_filter,
                                target_value,
                                target_unit,
                                aggregation,
                                is_required,
                                is_active,
                                sort_order
                            )
                        VALUES (
                            %s, %s, %s, %s, %s, %s, %s,
                            %s, %s, %s, %s, %s, %s
                        )
                        """,
                        (
                            challenge_id,
                            str(config_id),
                            activity["activity_code"],
                            activity["activity_name"],
                            activity.get("description"),
                            activity["source_type"],
                            Json(activity.get("source_filter", {})),
                            activity["target_value"],
                            activity.get("target_unit", "count"),
                            activity.get("aggregation", "COUNT"),
                            activity.get("is_required", True),
                            activity.get("is_active", True),
                            activity.get("sort_order", 0),
                        ),
                    )

                _replace_draft_rewards(
                    cur,
                    challenge_id,
                    str(config_id),
                    definition.get("rewards") or [],
                )

        return {
            "success": True,
            "challenge_id": challenge_id,
            "config_version_id": str(config_id),
            "version_number": version_number,
            "config_status": "DRAFT",
            "activity_count": len(definition["activities"]),
        }

    finally:
        conn.close()

def get_official_challenge_configuration(challenge_id: str) -> Dict[str, Any]:
    """Fetch the latest configuration and activities for an official challenge."""
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT *
                FROM public.challenge_config_versions
                WHERE challenge_id = %s
                ORDER BY version_number DESC
                LIMIT 1
                """,
                (challenge_id,),
            )

            row = cur.fetchone()
            if row is None:
                raise ValueError("Official challenge configuration not found")

            columns = [column[0] for column in cur.description]
            config = dict(zip(columns, row))

            cur.execute(
                """
                SELECT *
                FROM public.challenge_activities
                WHERE config_version_id = %s
                ORDER BY sort_order, activity_code
                """,
                (str(config["id"]),),
            )

            columns = [column[0] for column in cur.description]
            activities = [
                dict(zip(columns, row))
                for row in cur.fetchall()
            ]

            return {
                "config_version": config,
                "activities": activities,
            }
    finally:
        conn.close()


def publish_official_challenge(challenge_id: str, validate_definition) -> Dict[str, Any]:
    """Atomically publish an official draft configuration."""
    conn = _get_connection()

    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                # Same lock order as draft editing.
                cur.execute(
                    """
                    SELECT id, template_id, title, challenge_kind,
                           status, timezone, published_at, archived_at,
                           is_reward_enabled
                    FROM public.challenges
                    WHERE id = %s
                    FOR UPDATE
                    """,
                    (challenge_id,),
                )
                challenge = cur.fetchone()

                if challenge is None:
                    raise OfficialChallengeNotFound()

                if (
                    challenge["challenge_kind"] != "OFFICIAL"
                    or challenge["status"] != "ONGOING"
                    or challenge["archived_at"] is not None
                ):
                    raise OfficialChallengeNotEditable()

                cur.execute(
                    """
                    SELECT id, version_number, status, published_at,
                           duration_days, completion_mode, rules,
                           activity_reversal_policy, presentation
                    FROM public.challenge_config_versions
                    WHERE challenge_id = %s
                    ORDER BY version_number DESC
                    LIMIT 1
                    FOR UPDATE
                    """,
                    (challenge_id,),
                )
                config = cur.fetchone()

                if config is None:
                    raise OfficialChallengeInvalidDraft()

                if (
                    config["status"] != "DRAFT"
                    or config["published_at"] is not None
                ):
                    raise OfficialChallengeNotEditable()

                # Do not publish a configuration version already tied to users.
                cur.execute(
                    """
                    SELECT 1
                    FROM public.challenge_participants
                    WHERE config_version_id = %s
                    LIMIT 1
                    """,
                    (str(config["id"]),),
                )

                if cur.fetchone() is not None:
                    raise OfficialChallengeNotEditable()

                cur.execute(
                    """
                    SELECT activity_code, activity_name, description,
                           source_type, source_filter, target_value,
                           target_unit, aggregation, is_required,
                           is_active, sort_order
                    FROM public.challenge_activities
                    WHERE config_version_id = %s
                      AND challenge_id = %s
                    ORDER BY sort_order, activity_code
                    """,
                    (str(config["id"]), challenge_id),
                )
                activities = cur.fetchall()

                if not activities:
                    raise OfficialChallengeInvalidDraft()

                challenge.update(config.get("presentation") or {})
                cur.execute(
                    """
                    SELECT 1
                    FROM pg_timezone_names
                    WHERE name = %s
                    LIMIT 1
                    """,
                    (challenge["timezone"],),
                )

                if cur.fetchone() is None:
                    raise OfficialChallengeInvalidDraft()

                # Validate the persisted snapshot under the locks.
                has_running_activity = any(
                    a.get("source_type") == "RUNNING_DISTANCE" and a.get("is_active")
                    for a in activities
                )
                if has_running_activity:
                    from services.activity_adapters import is_running_rewards_enabled

                    if not is_running_rewards_enabled():
                        cur.execute(
                            """
                            SELECT 1
                            FROM public.challenge_rewards
                            WHERE challenge_id = %s
                              AND config_version_id = %s
                              AND is_active = TRUE
                            LIMIT 1
                            """,
                            (challenge_id, str(config["id"])),
                        )
                        if challenge.get("is_reward_enabled") or cur.fetchone() is not None:
                            raise ValueError(
                                "Publishing reward-bearing RUNNING_DISTANCE challenges is blocked until end-to-end reward verification is complete"
                            )

                validate_definition(
                    {
                        "template_id": challenge["template_id"],
                        "title": challenge["title"],
                        "timezone": challenge["timezone"],
                        "duration_days": config["duration_days"],
                        "completion_mode": config["completion_mode"],
                        "activity_reversal_policy": config[
                            "activity_reversal_policy"
                        ],
                        "rules": config["rules"],
                        "activities": [dict(a) for a in activities],
                    }
                )

                cur.execute(
                    """
                    UPDATE public.challenge_config_versions cv
                    SET status = 'PUBLISHED',
                        published_at = NOW(),
                        presentation = (
                            SELECT jsonb_build_object(
                                'title', c.title, 'description', c.description,
                                'instructions', c.instructions,
                                'progress_prompt_text', c.progress_prompt_text,
                                'card_image_key', c.card_image_key, 'metadata', c.metadata,
                                'template_id', c.template_id, 'timezone', c.timezone,
                                'max_participants', c.max_participants
                            ) || COALESCE(cv.presentation, '{}'::jsonb)
                            FROM public.challenges c WHERE c.id = cv.challenge_id
                        )
                    WHERE id = %s
                    RETURNING published_at
                    """,
                    (str(config["id"]),),
                )
                published_at = cur.fetchone()["published_at"]

                cur.execute(
                    f"""
                    UPDATE public.challenges c
                    SET published_at = COALESCE(c.published_at, %s),
                        title = v.title, description = v.description,
                        instructions = v.instructions, progress_prompt_text = v.progress_prompt_text,
                        card_image_key = v.card_image_key, metadata = v.metadata,
                        template_id = v.template_id, timezone = v.timezone,
                        max_participants = v.max_participants,
                        is_reward_enabled = {official_rewards_enabled_sql("cv.id")},
                        version_lock = c.version_lock + 1, updated_at = NOW()
                    FROM public.challenge_config_versions cv,
                         LATERAL jsonb_populate_record(NULL::public.challenges, cv.presentation) v
                    WHERE cv.id = %s AND c.id = cv.challenge_id
                    """,
                    (published_at, config["id"]),
                )

        return {
            "success": True,
            "challenge_id": challenge_id,
            "config_version_id": str(config["id"]),
            "version_number": config["version_number"],
            "config_status": "PUBLISHED",
            "published_at": published_at,
            "activity_count": len(activities),
        }

    finally:
        conn.close()




def delete_official_draft(challenge_id: str) -> Dict[str, Any]:
    """Atomically delete an unused DRAFT or PUBLISHED OFFICIAL challenge."""
    conn = _get_connection()

    try:
        with conn:
            with conn.cursor() as cur:
                # Lock the parent before inspecting dependencies.
                cur.execute(
                    """
                    SELECT challenge_kind, status, published_at
                    FROM public.challenges
                    WHERE id = %s
                    FOR UPDATE
                    """,
                    (challenge_id,),
                )
                challenge = cur.fetchone()

                if challenge is None:
                    raise OfficialChallengeNotFound()

                kind, status, published_at = challenge

                if kind != "OFFICIAL" or status != "ONGOING":
                    raise OfficialChallengeNotEditable()

                is_published = published_at is not None

                cur.execute(
                    """
                    SELECT id, status, published_at
                    FROM public.challenge_config_versions
                    WHERE challenge_id = %s
                    FOR UPDATE
                    """,
                    (challenge_id,),
                )
                configs = cur.fetchall()

                if not configs:
                    raise OfficialChallengeNotEditable()

                if not is_published:
                    # Preserve existing DRAFT deletion restrictions.
                    if len(configs) != 1:
                        raise OfficialChallengeNotEditable()

                    _, config_status, config_published_at = configs[0]

                    if (
                        config_status != "DRAFT"
                        or config_published_at is not None
                    ):
                        raise OfficialChallengeNotEditable()

                else:
                    # A published challenge must have a published config.
                    if not any(
                        s == "PUBLISHED" and p is not None
                        for _, s, p in configs
                    ):
                        raise OfficialChallengeNotEditable()

                    # Reject inconsistent configuration states.
                    for _, config_status, config_published_at in configs:
                        if config_status not in ("DRAFT", "PUBLISHED"):
                            raise OfficialChallengeNotEditable()

                        if (
                            config_status == "DRAFT"
                            and config_published_at is not None
                        ):
                            raise OfficialChallengeNotEditable()

                        if (
                            config_status == "PUBLISHED"
                            and config_published_at is None
                        ):
                            raise OfficialChallengeNotEditable()

                # Historical records always block hard deletion.
                cur.execute(
                    """
                    SELECT
                        EXISTS(
                            SELECT 1
                            FROM public.challenge_participants
                            WHERE challenge_id = %s
                        )
                        OR EXISTS(
                            SELECT 1
                            FROM public.challenge_activity_logs
                            WHERE challenge_id = %s
                        )
                        OR EXISTS(
                            SELECT 1
                            FROM public.challenge_daily_progress
                            WHERE challenge_id = %s
                        )
                        OR EXISTS(
                            SELECT 1
                            FROM public.challenge_reward_claims
                            WHERE challenge_id = %s
                        )
                        OR EXISTS(
                            SELECT 1
                            FROM public.ap_challenge_items
                            WHERE challenge_id = %s
                        )
                    """,
                    (challenge_id,) * 5,
                )

                if cur.fetchone()[0]:
                    raise OfficialChallengeNotEditable()

                # Reward definitions (draft or published) are configuration,
                # not claims (claims are checked above in challenge_reward_claims).
                # Delete them before activities because their foreign keys use
                # ON DELETE RESTRICT.
                cur.execute(
                    """
                    DELETE FROM public.challenge_rewards
                    WHERE challenge_id = %s
                    """,
                    (challenge_id,),
                )
                deleted_rewards = cur.rowcount

                cur.execute(
                    """
                    DELETE FROM public.challenge_activities
                    WHERE challenge_id = %s
                    """,
                    (challenge_id,),
                )
                deleted_activities = cur.rowcount

                cur.execute(
                    """
                    DELETE FROM public.challenge_config_versions
                    WHERE challenge_id = %s
                    """,
                    (challenge_id,),
                )
                deleted_configs = cur.rowcount

                if deleted_configs != len(configs):
                    raise OfficialChallengeNotEditable()

                cur.execute(
                    """
                    DELETE FROM public.challenges
                    WHERE id = %s
                      AND challenge_kind = 'OFFICIAL'
                    """,
                    (challenge_id,),
                )

                if cur.rowcount != 1:
                    raise OfficialChallengeNotFound()

        return {
            "success": True,
            "challenge_id": challenge_id,
            "deleted": True,
            "deleted_activities": deleted_activities,
            "deleted_rewards": deleted_rewards,
            "deleted_config_versions": deleted_configs,
        }

    finally:
        conn.close()


def delete_social_challenge(challenge_id: str) -> bool:
    """Atomically delete a SOCIAL challenge and its dependent records."""
    conn = _get_connection()

    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute(
                    """
                    SELECT id
                    FROM public.challenges
                    WHERE id = %s
                      AND challenge_kind = 'SOCIAL'
                    FOR UPDATE
                    """,
                    (challenge_id,),
                )

                if cur.fetchone() is None:
                    return False

                cur.execute(
                    """
                    DELETE FROM public.ap_challenge_items
                    WHERE challenge_id = %s
                    """,
                    (challenge_id,),
                )

                cur.execute(
                    """
                    DELETE FROM public.challenge_participants
                    WHERE challenge_id = %s
                    """,
                    (challenge_id,),
                )

                cur.execute(
                    """
                    DELETE FROM public.challenges
                    WHERE id = %s
                      AND challenge_kind = 'SOCIAL'
                    """,
                    (challenge_id,),
                )

                if cur.rowcount != 1:
                    raise RuntimeError(
                        "SOCIAL challenge deletion failed"
                    )

        return True

    finally:
        conn.close()

def withdraw_official_challenge(
    challenge_id: str,
    admin_id: str,
) -> Dict[str, Any]:
    """Withdraw a published OFFICIAL challenge without removing participants."""
    conn = _get_connection()

    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute(
                    """
                    SELECT challenge_kind, status, published_at,
                           withdrawn_at, withdrawn_by
                    FROM public.challenges
                    WHERE id = %s
                    FOR UPDATE
                    """,
                    (challenge_id,),
                )

                row = cur.fetchone()

                if row is None:
                    raise OfficialChallengeNotFound()

                kind, status, published_at, withdrawn_at, withdrawn_by = row

                if kind != "OFFICIAL" or published_at is None:
                    raise OfficialChallengeNotEditable()

                if withdrawn_at is None:
                    if status != "ONGOING":
                        raise OfficialChallengeNotEditable()

                    cur.execute(
                        """
                        UPDATE public.challenges
                        SET withdrawn_at = NOW(),
                            withdrawn_by = %s,
                            updated_at = NOW()
                        WHERE id = %s
                        RETURNING withdrawn_at, withdrawn_by
                        """,
                        (admin_id, challenge_id),
                    )

                    withdrawn_at, withdrawn_by = cur.fetchone()

        return {
            "success": True,
            "challenge_id": challenge_id,
            "withdrawn": True,
            "withdrawn_at": withdrawn_at.isoformat(),
            "withdrawn_by": str(withdrawn_by) if withdrawn_by else None,
        }

    finally:
        conn.close()
        
        
        

def set_official_draft_card_image(
    challenge_id: str,
    image_key: str,
) -> str | None:
    """Associate a card image with an editable OFFICIAL draft."""

    expected_prefix = (
        f"admin-uploads/challenges/{challenge_id}/card/"
    )

    if not image_key.startswith(expected_prefix):
        raise ValueError("Invalid challenge image key")

    conn = _get_connection()

    try:
        with conn:
            with conn.cursor() as cur:

                # Lock challenge to prevent concurrent publication/replacement.
                cur.execute(
                    """
                    SELECT challenge_kind, status, published_at,
                           card_image_key
                    FROM public.challenges
                    WHERE id = %s
                    FOR UPDATE
                    """,
                    (challenge_id,),
                )

                challenge = cur.fetchone()

                if challenge is None:
                    raise OfficialChallengeNotFound()

                kind, status, published_at, old_image_key = challenge

                if (
                    kind != "OFFICIAL"
                    or status != "ONGOING"
                    or published_at is not None
                ):
                    raise OfficialChallengeNotEditable()

                # Verify the latest configuration is still DRAFT.
                cur.execute(
                    """
                    SELECT status, published_at
                    FROM public.challenge_config_versions
                    WHERE challenge_id = %s
                    ORDER BY version_number DESC
                    LIMIT 1
                    FOR UPDATE
                    """,
                    (challenge_id,),
                )

                config = cur.fetchone()

                if (
                    config is None
                    or config[0] != "DRAFT"
                    or config[1] is not None
                ):
                    raise OfficialChallengeNotEditable()

                cur.execute(
                    """
                    UPDATE public.challenges
                    SET card_image_key = %s,
                        updated_at = NOW()
                    WHERE id = %s
                    """,
                    (image_key, challenge_id),
                )

        return old_image_key

    finally:
        conn.close()

OFFICIAL_CHALLENGE_DISCOVERABLE_WHERE = """
    c.challenge_kind = 'OFFICIAL'
    AND c.status = 'ONGOING'
    AND c.published_at IS NOT NULL
    AND c.withdrawn_at IS NULL
    AND c.archived_at IS NULL
    AND cv.status = 'PUBLISHED'
    AND cv.published_at IS NOT NULL
    AND (
        c.end_at IS NULL
        OR c.end_at > NOW()
    )
"""


def list_available_official_challenges(
    limit: int = 20,
    offset: int = 0,
) -> list[dict]:
    """List published, available OFFICIAL challenges for Discover."""

    conn = _get_connection()

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"""
                SELECT
                    c.id::text AS id,
                    c.title,
                    c.description,
                    c.card_image_key,
                    cv.duration_days, cv.id::text AS config_version_id,
                    {official_sources_sql("cv.id")} AS activity_source_types,
                    {official_goal_sql("cv.id")} AS activity_goal
                FROM public.challenges c
                JOIN LATERAL (
                    SELECT id, status, published_at, duration_days
                    FROM public.challenge_config_versions
                    WHERE challenge_id = c.id AND status = 'PUBLISHED' AND published_at IS NOT NULL
                    ORDER BY version_number DESC
                    LIMIT 1
                ) cv ON TRUE
                WHERE {OFFICIAL_CHALLENGE_DISCOVERABLE_WHERE}
                ORDER BY c.published_at DESC, c.id DESC
                LIMIT %s OFFSET %s
                """,
                (limit, offset),
            )

            return [dict(row) for row in cur.fetchall()]

    finally:
        conn.close()


def get_official_challenge_overview(
    challenge_id: str,
    user_id: Optional[str] = None,
) -> dict | None:
    """Get published OFFICIAL challenge overview and user enrollment status."""
    linked_ids = (
        list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(user_id)))
        if user_id
        else []
    )
    conn = _get_connection()

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"""
                SELECT
                    CASE WHEN cv.presentation ? 'title' THEN cv.presentation->>'title' ELSE c.title END AS title,
                    CASE WHEN cv.presentation ? 'description' THEN cv.presentation->>'description' ELSE c.description END AS description,
                    CASE WHEN cv.presentation ? 'card_image_key' THEN cv.presentation->>'card_image_key' ELSE c.card_image_key END AS card_image_key,
                    CASE WHEN cv.presentation ? 'progress_prompt_text' THEN cv.presentation->>'progress_prompt_text' ELSE c.progress_prompt_text END AS progress_prompt_text,
                    CASE WHEN cv.presentation ? 'instructions' THEN cv.presentation->>'instructions' ELSE c.instructions END AS instructions,
                    {official_rewards_enabled_sql("cv.id")} AS is_reward_enabled,
                    cv.duration_days, cv.id::text AS config_version_id,
                    {official_sources_sql("cv.id")} AS activity_source_types,
                    {official_goal_sql("cv.id")} AS activity_goal,
                    COALESCE(cc.current_joined_count, 0) AS joined_count,
                    p.id::text AS enrollment_id,
                    p.status AS enrollment_status,
                    COALESCE(p.status = 'ACTIVE', FALSE) AS is_joined

                FROM public.challenges c

                LEFT JOIN public.challenge_counter cc ON cc.challenge_id = c.id
                LEFT JOIN public.challenge_participants p
                    ON p.challenge_id = c.id AND p.user_id = ANY(%s::uuid[])
                JOIN LATERAL (
                    SELECT id, status, published_at, duration_days, presentation
                    FROM public.challenge_config_versions
                    WHERE challenge_id = c.id
                      AND status = 'PUBLISHED' AND published_at IS NOT NULL
                      AND (p.config_version_id IS NULL OR id = p.config_version_id)
                    ORDER BY version_number DESC
                    LIMIT 1
                ) cv ON TRUE

                WHERE c.id = %s::uuid
                  AND c.challenge_kind = 'OFFICIAL'
                  AND c.status = 'ONGOING'
                  AND c.published_at IS NOT NULL
                  AND c.withdrawn_at IS NULL
                  AND c.archived_at IS NULL
                  AND cv.status = 'PUBLISHED'
                  AND cv.published_at IS NOT NULL
                  AND (
                      c.end_at IS NULL
                      OR c.end_at > NOW()
                  )

                ORDER BY CASE WHEN p.user_id = %s::uuid THEN 0 ELSE 1 END,
                         p.joined_at DESC NULLS LAST
                LIMIT 1
                """,
                (linked_ids, challenge_id, user_id),
            )

            row = cur.fetchone()

            return dict(row) if row else None

    finally:
        conn.close()

def join_official_challenge(challenge_id: str, user_id: str) -> dict | None:
    """Enroll an authenticated user in a published OFFICIAL challenge."""

    from uuid import uuid4

    conn = _get_connection()

    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:

                now_utc = _challenge_activity_svc.current_utc_now()

                # Lock the challenge before checking for a retry or admitting a new participant.
                cur.execute(
                    f"""
                    SELECT
                        c.id,
                        c.timezone,
                        {official_rewards_enabled_sql("cv.id")} AS is_reward_enabled,
                        c.max_participants,
                        cv.id::text AS config_version_id,
                        cv.rules,
                        (
                            cv.id IS NOT NULL
                            AND c.status = 'ONGOING'
                            AND c.published_at IS NOT NULL
                            AND c.withdrawn_at IS NULL
                            AND c.archived_at IS NULL
                            AND (c.enrollment_start_at IS NULL OR c.enrollment_start_at <= %s)
                            AND (c.enrollment_end_at IS NULL OR c.enrollment_end_at >= %s)
                            AND (c.end_at IS NULL OR c.end_at > %s)
                        ) AS enrollment_open
                    FROM public.challenges c

                    LEFT JOIN LATERAL (
                        SELECT id, status, published_at, rules
                        FROM public.challenge_config_versions
                        WHERE challenge_id = c.id
                          AND status = 'PUBLISHED'
                          AND published_at IS NOT NULL
                        ORDER BY version_number DESC
                        LIMIT 1
                    ) cv ON TRUE

                    WHERE c.id = %s::uuid
                      AND c.challenge_kind = 'OFFICIAL'

                    FOR UPDATE OF c
                    """,
                    (now_utc, now_utc, now_utc, challenge_id),
                )

                challenge = cur.fetchone()

                if not challenge:
                    return None

                cur.execute(
                    """
                    SELECT id::text AS enrollment_id, status
                    FROM public.challenge_participants
                    WHERE challenge_id = %s::uuid
                      AND user_id = %s::uuid
                    FOR UPDATE
                    """,
                    (challenge_id, user_id),
                )
                existing_enrollment = cur.fetchone()
                if existing_enrollment:
                    return {
                        "success": existing_enrollment["status"] == "ACTIVE",
                        "challenge_id": challenge_id,
                        "enrollment_id": existing_enrollment["enrollment_id"],
                        "status": existing_enrollment["status"],
                        "already_joined": True,
                    }

                if not challenge["enrollment_open"]:
                    return None

                if challenge.get("max_participants") is not None:
                    cur.execute(
                        """
                        SELECT COUNT(*)::int AS active_count
                        FROM public.challenge_participants
                        WHERE challenge_id = %s::uuid
                          AND user_id <> %s::uuid
                          AND status != 'ABORTED'
                        """,
                        (challenge_id, user_id),
                    )
                    if int(cur.fetchone()["active_count"]) >= int(challenge["max_participants"]):
                        raise ChallengeCapacityReached()

                elig = (challenge.get("rules") or {}).get("eligibility") or {}
                if elig:
                    allowed_ids = elig.get("allowed_user_ids")
                    if allowed_ids is not None and str(user_id) not in {str(x) for x in allowed_ids}:
                        raise ChallengeEligibilityNotMet()
                    min_xp = elig.get("min_xp")
                    min_rank_order = elig.get("min_rank_order")
                    if min_xp is not None or min_rank_order is not None:
                        cur.execute(
                            """
                            SELECT COALESCE(uxa.total_xp, 0)::int AS total_xp,
                                   COALESCE(rd.rank_level, 0)::int AS rank_order
                            FROM public.user_xp_accounts uxa
                            LEFT JOIN public.rank_definitions rd ON rd.id = uxa.current_rank_id
                            WHERE uxa.user_id = %s::uuid
                            """,
                            (user_id,),
                        )
                        xp_row = cur.fetchone() or {"total_xp": 0, "rank_order": 0}
                        if min_xp is not None and int(xp_row["total_xp"]) < int(min_xp):
                            raise ChallengeEligibilityNotMet()
                        if min_rank_order is not None and int(xp_row["rank_order"]) < int(min_rank_order):
                            raise ChallengeEligibilityNotMet()

                sr_cfg = (challenge.get("rules") or {}).get("streak_recovery") or {}
                init_free = 0
                if sr_cfg.get("enabled") and int(sr_cfg.get("initial_free_freezes") or 0) > 0:
                    max_inv = int(sr_cfg.get("max_freeze_inventory") or 5)
                    init_free = min(max_inv, int(sr_cfg.get("initial_free_freezes") or 0))

                # 2. Insert participant.
                # Unique constraint prevents duplicate join.
                cur.execute(
                    """
                    INSERT INTO public.challenge_participants (
                        id,
                        challenge_id,
                        user_id,
                        status,
                        progress,
                        steps_logged,
                        joined_at,
                        config_version_id,
                        timezone,
                        free_frz_count
                    )
                    VALUES (
                        %s::uuid,
                        %s::uuid,
                        %s::uuid,
                        'ACTIVE',
                        0,
                        0,
                        %s,
                        %s::uuid,
                        %s,
                        %s
                    )
                    ON CONFLICT (challenge_id, user_id)
                    DO NOTHING

                    RETURNING
                        id::text AS enrollment_id,
                        status
                    """,
                    (
                        str(uuid4()),
                        challenge_id,
                        user_id,
                        now_utc,
                        challenge["config_version_id"],
                        challenge["timezone"],
                        init_free,
                    ),
                )

                inserted = cur.fetchone()

                if inserted:
                    if challenge.get("is_reward_enabled"):
                        from services.reward_engine import sync_participant_rewards
                        sync_participant_rewards(
                            cur,
                            participant={
                                "participant_id": inserted["enrollment_id"],
                                "user_id": user_id,
                                "challenge_id": challenge_id,
                                "config_version_id": challenge["config_version_id"],
                                "is_reward_enabled": True,
                            },
                            reversal_policy="RETAIN",
                        )
                    return {
                        "success": True,
                        "challenge_id": challenge_id,
                        "enrollment_id": inserted["enrollment_id"],
                        "status": "ACTIVE",
                        "already_joined": False,
                    }

                # 3. Duplicate join: read existing enrollment.
                cur.execute(
                    """
                    SELECT
                        id::text AS enrollment_id,
                        status
                    FROM public.challenge_participants
                    WHERE challenge_id = %s::uuid
                      AND user_id = %s::uuid
                    """,
                    (challenge_id, user_id),
                )

                existing = cur.fetchone()

                if not existing:
                    raise RuntimeError(
                        "Enrollment conflict without existing participant"
                    )

                return {
                    "success": existing["status"] == "ACTIVE",
                    "challenge_id": challenge_id,
                    "enrollment_id": existing["enrollment_id"],
                    "status": existing["status"],
                    "already_joined": True,
                }

    finally:
        conn.close()

def quit_official_challenge(challenge_id: str, user_id: str) -> dict | None:
    """Quit an Official Challenge without deleting enrollment history."""

    conn = _get_connection()

    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    UPDATE public.challenge_participants p
                    SET status = 'ABORTED'
                    FROM public.challenges c
                    WHERE p.challenge_id = c.id
                      AND c.id = %s::uuid
                      AND c.challenge_kind = 'OFFICIAL'
                      AND p.user_id = %s::uuid
                      AND p.status = 'ACTIVE'
                    RETURNING p.id::text AS enrollment_id
                    """,
                    (challenge_id, user_id),
                )

                updated = cur.fetchone()

                if updated:
                    return {
                        "success": True,
                        "challenge_id": challenge_id,
                        "enrollment_id": updated["enrollment_id"],
                        "status": "ABORTED",
                        "already_quit": False,
                    }

                cur.execute(
                    """
                    SELECT p.id::text AS enrollment_id, p.status
                    FROM public.challenge_participants p
                    JOIN public.challenges c ON c.id = p.challenge_id
                    WHERE c.id = %s::uuid
                      AND c.challenge_kind = 'OFFICIAL'
                      AND p.user_id = %s::uuid
                    """,
                    (challenge_id, user_id),
                )

                existing = cur.fetchone()

                if existing is None:
                    return None

                if existing["status"] == "COMPLETED":
                    return {
                        "success": False,
                        "challenge_id": challenge_id,
                        "status": "COMPLETED",
                        "already_quit": False,
                    }

                return {
                    "success": True,
                    "challenge_id": challenge_id,
                    "enrollment_id": existing["enrollment_id"],
                    "status": "ABORTED",
                    "already_quit": True,
                }

    finally:
        conn.close()


class OfficialChallengeEnrollmentRequired(Exception):
    pass


def _num_out(val: Decimal) -> int | float:
    return int(val) if val == val.to_integral_value() else float(val)


def get_official_challenge_progress(challenge_id: str, user_id: str) -> dict[str, Any] | None:
    """Return authoritative day-wise and activity-wise Official Challenge progress."""
    try:
        recover_pending_nutrition_challenges(user_id=user_id, challenge_id=challenge_id)
    except Exception:
        pass
    try:
        recover_pending_step_challenges(user_id=user_id, challenge_id=challenge_id)
    except Exception:
        pass
    try:
        from services.running_service import recover_pending_running_challenges

        recover_pending_running_challenges(user_id=user_id)
    except Exception:
        pass
    linked_ids = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(user_id)))
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT c.id::text AS challenge_id, c.title, c.description,
                       c.progress_prompt_text, c.challenge_kind,
                       c.timezone AS challenge_timezone,
                       c.start_at AS challenge_starts_at,
                       c.end_at AS challenge_ends_at
                  FROM public.challenges c
                 WHERE c.id = %s::uuid
                 LIMIT 1
                """,
                (challenge_id,),
            )
            challenge = cur.fetchone()
            if challenge is None or challenge["challenge_kind"] != "OFFICIAL":
                return None

            cur.execute(
                """
                SELECT p.id::text AS participant_id, p.user_id::text AS user_id,
                       p.challenge_id::text AS challenge_id,
                       p.config_version_id::text AS config_version_id,
                       p.status, p.progress, p.joined_at,
                       p.cycle_started_at, p.cycle_ends_at, p.timezone,
                       p.free_frz_count, p.strk_frz_count,
                       cv.duration_days, cv.completion_mode, cv.rules, cv.presentation
                  FROM public.challenge_participants p
                  JOIN public.challenge_config_versions cv
                    ON cv.id = p.config_version_id
                   AND cv.challenge_id = p.challenge_id
                 WHERE p.challenge_id = %s::uuid
                   AND p.user_id = ANY(%s::uuid[])
                 ORDER BY CASE WHEN p.user_id = %s::uuid THEN 0 ELSE 1 END,
                          p.joined_at DESC
                 LIMIT 1
                """,
                (challenge_id, linked_ids, user_id),
            )
            p = cur.fetchone()
            if p is None:
                raise OfficialChallengeEnrollmentRequired()

            presentation = p["presentation"] or {}
            challenge.update({key: presentation[key] for key in (
                "title", "description", "progress_prompt_text",
            ) if key in presentation})
            participant = {
                **dict(p),
                "challenge_timezone": presentation.get("timezone") or challenge["challenge_timezone"],
                "challenge_starts_at": challenge["challenge_starts_at"],
                "challenge_ends_at": challenge["challenge_ends_at"],
            }
            start, end, tz = _effective_window(participant)
            first_day = start.astimezone(tz).date()
            last_day = (end.astimezone(tz) - timedelta(microseconds=1)).date()
            today_local = _challenge_activity_svc.current_utc_now().astimezone(tz).date()
            duration_days = int(participant["duration_days"])

            cur.execute(
                """
                SELECT id::text AS id, activity_code, activity_name,
                       source_type, source_filter, target_value, target_unit, aggregation,
                       is_required, is_active, sort_order
                  FROM public.challenge_activities
                 WHERE challenge_id = %s::uuid
                   AND config_version_id = %s::uuid
                   AND is_active = TRUE
                 ORDER BY sort_order ASC, activity_code ASC
                """,
                (challenge_id, participant["config_version_id"]),
            )
            activities = [dict(row) for row in cur.fetchall()]
            has_step_activity = any(a["source_type"] == "STEP_COUNT" for a in activities)

            step_meta_by_date: dict[Any, dict[str, Any]] = {}
            latest_step_sync_ts = None
            if has_step_activity:
                cur.execute(
                    """
                    SELECT activity_date, step_count, source, timezone, recorded_at, updated_at
                      FROM public.user_daily_steps
                     WHERE user_id = ANY(%s::uuid[])
                       AND activity_date BETWEEN %s AND %s
                       AND timezone = %s
                     ORDER BY activity_date ASC,
                              CASE WHEN user_id = %s::uuid THEN 0 ELSE 1 END,
                              recorded_at DESC
                    """,
                    (linked_ids, first_day, last_day, str(tz), participant["user_id"]),
                )
                for srow in cur.fetchall():
                    adate = srow["activity_date"]
                    if adate not in step_meta_by_date:
                        step_meta_by_date[adate] = dict(srow)
                    upd = srow["updated_at"]
                    if latest_step_sync_ts is None or (upd is not None and upd > latest_step_sync_ts):
                        latest_step_sync_ts = upd

            cur.execute(
                """
                SELECT activity_id::text AS activity_id, activity_date, completed_value
                  FROM public.challenge_activity_logs
                 WHERE participant_id = %s::uuid
                   AND challenge_id = %s::uuid
                   AND config_version_id = %s::uuid
                   AND activity_date BETWEEN %s AND %s
                   AND status = 'COMPLETED'
                """,
                (participant["participant_id"], challenge_id, participant["config_version_id"], first_day, last_day),
            )
            logs_by_day_act: dict[tuple[Any, str], list[Decimal]] = {}
            for row in cur.fetchall():
                key = (row["activity_date"], row["activity_id"])
                logs_by_day_act.setdefault(key, []).append(Decimal(str(row["completed_value"])))

            cur.execute(
                """
                SELECT activity_date, is_completed
                  FROM public.challenge_daily_progress
                 WHERE participant_id = %s::uuid
                   AND challenge_id = %s::uuid
                   AND config_version_id = %s::uuid
                   AND activity_date BETWEEN %s AND %s
                """,
                (participant["participant_id"], challenge_id, participant["config_version_id"], first_day, last_day),
            )
            persisted_daily = {
                row["activity_date"].isoformat(): bool(row["is_completed"])
                for row in cur.fetchall()
            }

            cur.execute(
                """
                SELECT missed_period_start
                  FROM public.challenge_streak_recoveries
                 WHERE participant_id = %s::uuid
                   AND challenge_id = %s::uuid
                   AND period = 'DAY'
                   AND status = 'APPLIED'
                   AND missed_period_start BETWEEN %s AND %s
                """,
                (participant["participant_id"], challenge_id, first_day, last_day),
            )
            protected = {
                row["missed_period_start"].isoformat()
                for row in cur.fetchall()
                if not persisted_daily.get(row["missed_period_start"].isoformat(), False)
            }

            rules = participant["rules"] or {}
            daily_condition = extract_daily_condition(rules, activities)
            required_activities = [a for a in activities if a["is_required"]]
            total_required = len(required_activities)

            days_out: list[dict[str, Any]] = []
            completed_map: dict[str, bool] = {}
            total_days_in_window = (last_day - first_day).days + 1
            for day_idx in range(1, total_days_in_window + 1):
                day_date = first_day + timedelta(days=day_idx - 1)
                day_iso = day_date.isoformat()
                day_acts: list[dict[str, Any]] = []
                completed_req = 0
                day_snapshot: dict[str, bool] = {}

                for act in activities:
                    vals = logs_by_day_act.get((day_date, act["id"]), [])
                    agg = act["aggregation"]
                    if agg == "COUNT":
                        achieved = Decimal(len(vals))
                    elif agg == "SUM":
                        achieved = sum(vals, Decimal(0))
                    elif agg == "MAX":
                        achieved = max(vals, default=Decimal(0))
                    else:
                        achieved = Decimal(0)

                    target = Decimal(str(act["target_value"]))
                    act_done = achieved >= target
                    day_snapshot[act["activity_code"]] = bool(act_done)
                    if act["is_required"] and act_done:
                        completed_req += 1

                    remaining_val = max(Decimal(0), target - achieved)
                    act_status = (
                        "COMPLETED"
                        if act_done
                        else (
                            "IN_PROGRESS"
                            if act["source_type"] in ("STEP_COUNT", "RUNNING_DISTANCE") and achieved > 0
                            else "PENDING"
                        )
                    )
                    act_out: dict[str, Any] = {
                        "activity_code": act["activity_code"],
                        "display_name": act["activity_name"],
                        "activity_name": act["activity_name"],
                        "source_type": act["source_type"],
                        "target_value": _num_out(target),
                        "achieved_value": _num_out(achieved),
                        "current_value": _num_out(achieved),
                        "remaining_value": _num_out(remaining_val),
                        "target_unit": act["target_unit"],
                        "aggregation": act["aggregation"],
                        "action_parameters": {
                            "meal_slot": act["source_filter"]["meal_type"]
                        } if act["source_type"] == "NUTRITION_DIARY"
                            and (act["source_filter"] or {}).get("meal_type")
                            in ("breakfast", "lunch", "dinner", "snacks") else {},
                        "progress_percentage": _calc_step_pct(achieved, target),
                        "is_completed": bool(act_done),
                        "status": act_status,
                        "is_required": bool(act["is_required"]),
                    }
                    if act["source_type"] == "STEP_COUNT" and day_date in step_meta_by_date:
                        smeta = step_meta_by_date[day_date]
                        act_out["last_synced_at"] = smeta["updated_at"].isoformat()
                        act_out["source"] = smeta["source"]
                    day_acts.append(act_out)

                if daily_condition is not None:
                    cond_done, cond_comp, cond_req = evaluate_daily_condition(
                        daily_condition, day_snapshot, day_date
                    )
                    day_done = persisted_daily[day_iso] if day_iso in persisted_daily else cond_done
                    day_comp_count = cond_comp
                    day_req_count = cond_req
                else:
                    day_done = (
                        persisted_daily[day_iso]
                        if day_iso in persisted_daily
                        else (total_required > 0 and completed_req >= total_required)
                    )
                    day_comp_count = completed_req
                    day_req_count = total_required
                completed_map[day_iso] = day_done

                if day_done:
                    day_status = "COMPLETED"
                elif day_date < today_local:
                    day_status = "MISSED"
                elif day_date == today_local:
                    day_status = "CURRENT"
                else:
                    day_status = "UPCOMING"

                indiv_completed = sum(1 for a in day_acts if a["is_completed"])
                indiv_total = len(day_acts)
                day_entry: dict[str, Any] = {
                    "day": day_idx,
                    "date": day_iso,
                    "status": day_status,
                    "completed_activities": day_comp_count,
                    "total_activities": day_req_count,
                    "rule_completed_count": day_comp_count,
                    "rule_required_count": day_req_count,
                    "individual_completed_activities": indiv_completed,
                    "individual_total_activities": indiv_total,
                    "activities": day_acts,
                }
                if has_step_activity:
                    smeta = step_meta_by_date.get(day_date)
                    day_entry["last_synced_at"] = (
                        smeta["updated_at"].isoformat() if smeta is not None else None
                    )
                days_out.append(day_entry)

            resets_streak = bool(rules.get("resets_streak_on_miss", True))
            streak_stats = calculate_protected_streak(
                completed_map,
                protected,
                period="DAY",
                start_day=first_day,
                as_of_day=today_local,
                last_day=last_day,
                resets_streak_on_miss=resets_streak,
            )
            completed_days = streak_stats["completed_periods"]
            missed_days = streak_stats["missed_periods"]
            completion_mode = participant["completion_mode"]
            stored_progress = float(participant["progress"] or 0.0)
            target_days = (
                int(rules.get("required_streak_days") or duration_days)
                if completion_mode == "STREAK"
                else int(rules.get("minimum_completed_days") or duration_days)
            )
            current_day = (
                1
                if today_local < first_day
                else min(duration_days, (today_local - first_day).days + 1)
            )
            if participant["status"] == "COMPLETED":
                progress_pct = 100
                status_out = "COMPLETED"
                remaining_days = 0
            elif participant["status"] == "FAILED":
                progress_pct = min(99, round(stored_progress * 100)) if stored_progress > 0 else 0
                failed_by_rule = bool(rules.get("terminates_on_miss")) and missed_days > 0
                status_out = "FAILED" if (failed_by_rule or today_local <= last_day) else "EXPIRED"
                remaining_days = 0
            elif participant["status"] == "ABORTED":
                progress_pct = min(99, round(stored_progress * 100)) if stored_progress > 0 else (
                    round((completed_days / max(1, target_days)) * 100) if completed_days > 0 else 0
                )
                status_out = "ABORTED"
                remaining_days = 0
            else:
                progress_pct = (
                    min(99, round(stored_progress * 100))
                    if stored_progress > 0
                    else (min(99, round((completed_days / max(1, target_days)) * 100)) if completed_days > 0 else 0)
                )
                status_out = "EXPIRED" if today_local > last_day else "ONGOING"
                remaining_days = sum(
                    1
                    for d_item in days_out
                    if d_item["status"] in ("CURRENT", "UPCOMING")
                )

            response_out: dict[str, Any] = {
                "challenge_id": challenge["challenge_id"],
                **official_experience({
                    **participant,
                    "activity_source_types": [act["source_type"] for act in activities],
                }),
                "enrollment_id": participant["participant_id"],
                "title": challenge["title"],
                "description": challenge["description"],
                "progress_prompt_text": challenge["progress_prompt_text"],
                "timezone": str(tz),
                "completion_mode": completion_mode,
                "duration_days": duration_days,
                "current_day": current_day,
                "completed_days": completed_days,
                "missed_days": missed_days,
                "remaining_days": remaining_days,
                "current_streak": streak_stats["current_streak"],
                "longest_streak": streak_stats["longest_streak"],
                "progress_percentage": progress_pct,
                "status": status_out,
                "enrollment_status": participant["status"],
                "streak_protection": {
                    "enabled": bool((rules.get("streak_recovery") or {}).get("enabled", False)),
                    "free_frz_count": int(participant.get("free_frz_count") or 0),
                    "strk_frz_count": int(participant.get("strk_frz_count") or 0),
                    "protected_days": sorted(protected),
                },
                "days": days_out,
            }
            if has_step_activity:
                response_out["last_synced_at"] = (
                    latest_step_sync_ts.isoformat() if latest_step_sync_ts is not None else None
                )
            return response_out
    finally:
        conn.close()


def list_official_challenge_enrollments(
    user_id: str,
    status: str | None = None,
) -> list[dict[str, Any]]:
    """List authenticated user's Official Challenge enrollments with progress summary."""
    try:
        recover_pending_nutrition_challenges(user_id=user_id)
    except Exception:
        pass
    try:
        recover_pending_step_challenges(user_id=user_id)
    except Exception:
        pass
    try:
        from services.running_service import recover_pending_running_challenges

        recover_pending_running_challenges(user_id=user_id)
    except Exception:
        pass
    linked_ids = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(user_id)))
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            params: list[Any] = [linked_ids]
            status_clause = ""
            if status:
                status_clause = "AND p.status = %s"
                params.append(status)

            cur.execute(
                f"""
                SELECT p.id::text AS participant_id, p.user_id::text AS user_id,
                       p.challenge_id::text AS challenge_id,
                       p.config_version_id::text AS config_version_id,
                       p.status, p.progress, p.joined_at,
                       p.cycle_started_at, p.cycle_ends_at, p.timezone,
                       c.title, c.description, c.card_image_key,
                       c.progress_prompt_text,
                       COALESCE(cv.presentation->>'timezone', c.timezone) AS challenge_timezone,
                       c.start_at AS challenge_starts_at,
                       c.end_at AS challenge_ends_at,
                       cv.duration_days, cv.completion_mode, cv.rules, cv.presentation,
                       {official_sources_sql("cv.id")} AS activity_source_types,
                    {official_goal_sql("cv.id")} AS activity_goal
                  FROM public.challenge_participants p
                  JOIN public.challenges c ON c.id = p.challenge_id
                  JOIN public.challenge_config_versions cv
                    ON cv.id = p.config_version_id
                   AND cv.challenge_id = p.challenge_id
                 WHERE p.user_id = ANY(%s::uuid[])
                   AND c.challenge_kind = 'OFFICIAL'
                   {status_clause}
                 ORDER BY p.joined_at DESC, p.id DESC
                """,
                tuple(params),
            )
            rows = [dict(r) for r in cur.fetchall()]
            if not rows:
                return []

            participant_ids = [r["participant_id"] for r in rows]
            cur.execute(
                """
                SELECT participant_id::text AS participant_id, activity_date, is_completed
                  FROM public.challenge_daily_progress
                 WHERE participant_id = ANY(%s::uuid[])
                """,
                (participant_ids,),
            )
            daily_by_p: dict[str, dict[str, bool]] = {}
            for drow in cur.fetchall():
                daily_by_p.setdefault(drow["participant_id"], {})[
                    drow["activity_date"].isoformat()
                ] = bool(drow["is_completed"])

            cur.execute(
                """
                SELECT participant_id::text AS participant_id, missed_period_start
                  FROM public.challenge_streak_recoveries
                 WHERE participant_id = ANY(%s::uuid[])
                   AND period = 'DAY'
                """,
                (participant_ids,),
            )
            rec_by_p: dict[str, set[str]] = {}
            for rrow in cur.fetchall():
                pid = rrow["participant_id"]
                d_iso = rrow["missed_period_start"].isoformat()
                if not daily_by_p.get(pid, {}).get(d_iso, False):
                    rec_by_p.setdefault(pid, set()).add(d_iso)

            seen_challenges: set[str] = set()
            results: list[dict[str, Any]] = []
            for r in rows:
                cid = r["challenge_id"]
                if cid in seen_challenges:
                    continue
                seen_challenges.add(cid)

                start, end, tz = _effective_window(r)
                first_day = start.astimezone(tz).date()
                last_day = (end.astimezone(tz) - timedelta(microseconds=1)).date()
                today_local = _challenge_activity_svc.current_utc_now().astimezone(tz).date()
                duration_days = int(r["duration_days"])

                rules = r["rules"] or {}
                resets_streak = bool(rules.get("resets_streak_on_miss", True))
                streak_stats = calculate_protected_streak(
                    daily_by_p.get(r["participant_id"], {}),
                    rec_by_p.get(r["participant_id"], set()),
                    period="DAY",
                    start_day=first_day,
                    as_of_day=today_local,
                    last_day=last_day,
                    resets_streak_on_miss=resets_streak,
                )
                completed_days = streak_stats["completed_periods"]
                completion_mode = r["completion_mode"]
                stored_progress = float(r["progress"] or 0.0)
                target_days = (
                    int(rules.get("required_streak_days") or duration_days)
                    if completion_mode == "STREAK"
                    else int(rules.get("minimum_completed_days") or duration_days)
                )
                current_day = (
                    1
                    if today_local < first_day
                    else min(duration_days, (today_local - first_day).days + 1)
                )
                if r["status"] == "COMPLETED":
                    progress_pct = 100
                    status_out = "COMPLETED"
                elif r["status"] == "FAILED":
                    progress_pct = min(99, round(stored_progress * 100)) if stored_progress > 0 else 0
                    failed_by_rule = bool(rules.get("terminates_on_miss")) and streak_stats["missed_periods"] > 0
                    status_out = "FAILED" if (failed_by_rule or today_local <= last_day) else "EXPIRED"
                elif r["status"] == "ABORTED":
                    progress_pct = min(99, round(stored_progress * 100)) if stored_progress > 0 else (
                        round((completed_days / max(1, target_days)) * 100) if completed_days > 0 else 0
                    )
                    status_out = "ABORTED"
                else:
                    progress_pct = (
                        min(99, round(stored_progress * 100))
                        if stored_progress > 0
                        else (min(99, round((completed_days / max(1, target_days)) * 100)) if completed_days > 0 else 0)
                    )
                    status_out = "EXPIRED" if today_local > last_day else "ONGOING"

                results.append(
                    {
                        "enrollment_id": r["participant_id"],
                        "challenge_id": cid,
                        **official_experience(r),
                        "title": (r["presentation"] or {}).get("title", r["title"]),
                        "description": (r["presentation"] or {}).get("description", r["description"]),
                        "card_image_key": (r["presentation"] or {}).get("card_image_key", r["card_image_key"]),
                        "progress_prompt_text": (r["presentation"] or {}).get("progress_prompt_text", r["progress_prompt_text"]),
                        "duration_days": duration_days,
                        "completion_mode": completion_mode,
                        "timezone": str(tz),
                        "status": status_out,
                        "enrollment_status": r["status"],
                        "joined_at": r["joined_at"].isoformat() if r["joined_at"] else None,
                        "current_day": current_day,
                        "completed_days": completed_days,
                        "current_streak": streak_stats["current_streak"],
                        "longest_streak": streak_stats["longest_streak"],
                        "progress_percentage": progress_pct,
                    }
                )
            return results
    finally:
        conn.close()


def _format_reward_row(row: dict[str, Any]) -> dict[str, Any]:
    from services.wallet_service import split_silver_balance
    coins = int(row["coins"])
    denom = split_silver_balance(coins)
    return {
        "id": str(row["id"]),
        "reward_code": row["reward_code"],
        "reward_name": row["reward_name"],
        "description": row.get("description"),
        "trigger_type": row["trigger_type"],
        "trigger_value": int(row["trigger_value"] or 0),
        "activity_code": row.get("activity_code"),
        "coins_silver": coins,
        "gold_amount": denom["gold"],
        "silver_amount": denom["silver"],
        "xp_amount": int(row.get("xp_amount") or 0),
        "reward_rule": row.get("reward_rule"),
        "evaluation_period": row.get("evaluation_period"),
        "frequency": row.get("frequency"),
        "stacking_mode": row.get("stacking_mode"),
        "reward_group": row.get("reward_group"),
        "tier_order": int(row.get("tier_order") or 0),
        "reversal_policy": row.get("reversal_policy"),
        "max_claims_per_day": row.get("max_claims_per_day"),
        "max_claims_per_cycle": row.get("max_claims_per_cycle"),
        "is_active": bool(row.get("is_active", True)),
    }


def get_admin_challenge_rewards(challenge_id: str) -> dict[str, Any] | None:
    from services.reward_engine import estimate_max_issuance

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"""
                SELECT c.id::text AS challenge_id,
                       {official_rewards_enabled_sql("cv.id")} AS is_reward_enabled,
                       cv.id::text AS config_version_id, cv.duration_days, cv.status AS config_status
                  FROM public.challenges c
                  JOIN public.challenge_config_versions cv ON cv.challenge_id = c.id
                 WHERE c.id = %s::uuid
                 ORDER BY cv.version_number DESC
                 LIMIT 1
                """,
                (challenge_id,),
            )
            hdr = cur.fetchone()
            if hdr is None:
                return None

            cur.execute(
                """
                SELECT r.*, ca.activity_code
                  FROM public.challenge_rewards r
                  LEFT JOIN public.challenge_activities ca ON ca.id = r.activity_id
                 WHERE r.challenge_id = %s::uuid
                   AND r.config_version_id = %s::uuid
                 ORDER BY r.tier_order ASC, r.created_at ASC
                """,
                (challenge_id, hdr["config_version_id"]),
            )
            raw = [dict(r) for r in cur.fetchall()]
            formatted = [_format_reward_row(r) for r in raw]
            est = estimate_max_issuance(raw, int(hdr["duration_days"]))
            return {
                "challenge_id": hdr["challenge_id"],
                "config_version_id": hdr["config_version_id"],
                "config_status": hdr["config_status"],
                "is_reward_enabled": bool(hdr["is_reward_enabled"]),
                "rewards": formatted,
                "estimated_max_issuance": est,
            }
    finally:
        conn.close()


def get_user_official_challenge_rewards(challenge_id: str, user_id: str) -> dict[str, Any] | None:
    linked_ids = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(user_id)))
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"""
                SELECT p.id::text AS participant_id, p.config_version_id::text AS config_version_id,
                       {official_rewards_enabled_sql("p.config_version_id")} AS is_reward_enabled
                  FROM public.challenge_participants p
                  JOIN public.challenges c ON c.id = p.challenge_id
                 WHERE p.challenge_id = %s::uuid
                   AND p.user_id = ANY(%s::uuid[])
                 LIMIT 1
                """,
                (challenge_id, linked_ids),
            )
            p = cur.fetchone()
            if p is None:
                return None

            cur.execute(
                """
                SELECT r.*, ca.activity_code
                  FROM public.challenge_rewards r
                  LEFT JOIN public.challenge_activities ca ON ca.id = r.activity_id
                 WHERE r.challenge_id = %s::uuid
                   AND r.config_version_id = %s::uuid
                   AND r.is_active = TRUE
                 ORDER BY r.tier_order ASC, r.created_at ASC
                """,
                (challenge_id, p["config_version_id"]),
            )
            configured = [_format_reward_row(dict(r)) for r in cur.fetchall()]

            cur.execute(
                """
                SELECT c.id::text AS claim_id, c.reward_id::text AS reward_id,
                       r.reward_code, r.reward_name, c.claim_key,
                       c.coins_awarded, c.xp_awarded, c.reversal_status,
                       c.reversed_coins, c.reversed_xp, c.awarded_at
                  FROM public.challenge_reward_claims c
                  JOIN public.challenge_rewards r ON r.id = c.reward_id
                 WHERE c.participant_id = %s::uuid
                   AND c.challenge_id = %s::uuid
                 ORDER BY c.awarded_at DESC, c.id DESC
                """,
                (p["participant_id"], challenge_id),
            )
            claims = [
                {
                    **dict(row),
                    "coins_awarded": int(row["coins_awarded"]),
                    "xp_awarded": int(row["xp_awarded"]),
                    "reversed_coins": int(row["reversed_coins"]),
                    "reversed_xp": int(row["reversed_xp"]),
                    "awarded_at": row["awarded_at"].isoformat() if row["awarded_at"] else None,
                }
                for row in cur.fetchall()
            ]
            claimed_ids = {c["reward_id"] for c in claims if c["reversal_status"] == "NONE"}
            upcoming = [r for r in configured if r["id"] not in claimed_ids]
            return {
                "challenge_id": challenge_id,
                "is_reward_enabled": bool(p["is_reward_enabled"]),
                "earned_claims": claims,
                "upcoming_rewards": upcoming,
                "total_earned_silver": sum(c["coins_awarded"] - c["reversed_coins"] for c in claims),
                "total_earned_xp": sum(c["xp_awarded"] - c["reversed_xp"] for c in claims),
            }
    finally:
        conn.close()


def get_user_rewards_summary(user_id: str) -> dict[str, Any]:
    linked_ids = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(user_id)))
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT c.id::text AS claim_id, c.challenge_id::text AS challenge_id,
                       ch.title AS challenge_title, r.reward_code, r.reward_name,
                       c.claim_key, c.coins_awarded, c.xp_awarded,
                       c.reversal_status, c.reversed_coins, c.reversed_xp, c.awarded_at
                  FROM public.challenge_reward_claims c
                  JOIN public.challenge_rewards r ON r.id = c.reward_id
                  JOIN public.challenges ch ON ch.id = c.challenge_id
                 WHERE c.user_id = ANY(%s::uuid[])
                 ORDER BY c.awarded_at DESC, c.id DESC
                """,
                (linked_ids,),
            )
            claims = [
                {
                    **dict(row),
                    "coins_awarded": int(row["coins_awarded"]),
                    "xp_awarded": int(row["xp_awarded"]),
                    "reversed_coins": int(row["reversed_coins"]),
                    "reversed_xp": int(row["reversed_xp"]),
                    "awarded_at": row["awarded_at"].isoformat() if row["awarded_at"] else None,
                }
                for row in cur.fetchall()
            ]
            from services.wallet_service import split_silver_balance
            net_silver = sum(c["coins_awarded"] - c["reversed_coins"] for c in claims)
            net_xp = sum(c["xp_awarded"] - c["reversed_xp"] for c in claims)
            return {
                "total_claims": len(claims),
                "net_silver": net_silver,
                "net_denomination": split_silver_balance(max(0, net_silver)),
                "net_xp": net_xp,
                "claims": claims,
            }
    finally:
        conn.close()
