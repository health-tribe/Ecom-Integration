"""PostgreSQL Dynamic Discovery Filtering Engine (Phase 3).

Framework-independent repository compiling validated Discovery rules and manual
curation into bounded, single-connection parameterized SQL queries.
Never imports FastAPI routers or controllers.
"""
from __future__ import annotations

from datetime import datetime
from typing import Any, Literal, Optional
from uuid import UUID

from psycopg2 import sql
from psycopg2.extras import RealDictCursor

from repositories.challenges import OFFICIAL_CHALLENGE_DISCOVERABLE_WHERE, official_goal_sql, official_rewards_enabled_sql
from repositories.discovery import (
    DiscoveryFilterNotFound,
    DiscoveryValidationError,
)
from repositories.profiles import _get_connection
from schemas.discovery import validate_rules_json, validate_sort_config

EvaluationMode = Literal["PREVIEW", "USER"]

_BLOCKING_RESTRICTIONS = ("SOCIAL_DISABLED", "PROVISIONAL_SOCIAL_SUSPENSION")


def _configure_readonly_tx(cur) -> None:
    cur.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
    cur.execute("SET LOCAL statement_timeout = '5s'")


def _serialize_row(row: dict[str, Any]) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for key, value in row.items():
        if isinstance(value, UUID):
            out[key] = str(value)
        elif isinstance(value, datetime):
            out[key] = value.isoformat()
        else:
            out[key] = value
    return out


def _linked_ids_subquery(uuid_expr: sql.Composable) -> sql.Composable:
    """Return canonical + linked auth_user_ids for social relationship/block matching."""
    return sql.SQL(
        "(SELECT {id_expr} UNION SELECT l.auth_user_id FROM public.user_identity_links l WHERE l.canonical_user_id = {id_expr})"
    ).format(id_expr=uuid_expr)


def _block_and_mute_clause(
    owner_canonical_expr: sql.Composable,
    viewer_param: str = "viewer_id",
) -> sql.Composable:
    """Exclude blocked (bidirectional) and muted (viewer -> owner) accounts."""
    v_ph = sql.Placeholder(viewer_param)
    viewer_expr = sql.SQL("{v}::uuid").format(v=v_ph)
    viewer_links = _linked_ids_subquery(viewer_expr)
    owner_links = _linked_ids_subquery(owner_canonical_expr)
    return sql.SQL(
        """
        NOT EXISTS (
            SELECT 1 FROM public.user_blocks ub
            WHERE (ub.blocker_user_id IN {viewer_links} AND ub.blocked_user_id IN {owner_links})
               OR (ub.blocker_user_id IN {owner_links} AND ub.blocked_user_id IN {viewer_links})
        )
        AND NOT EXISTS (
            SELECT 1 FROM public.user_mutes um
            WHERE um.muter_user_id IN {viewer_links}
              AND um.muted_user_id IN {owner_links}
        )
        """
    ).format(viewer_links=viewer_links, owner_links=owner_links)


def _accepted_connection_clause(
    owner_canonical_expr: sql.Composable,
    viewer_param: str = "viewer_id",
) -> sql.Composable:
    """True when canonical viewer is an accepted buddy or follower of canonical owner."""
    viewer_expr = sql.SQL("{v}::uuid").format(v=sql.Placeholder(viewer_param))
    viewer_links = _linked_ids_subquery(viewer_expr)
    owner_links = _linked_ids_subquery(owner_canonical_expr)
    return sql.SQL(
        """
        (
            EXISTS (
                SELECT 1 FROM public.buddies b
                WHERE b.status = 'ACCEPTED'
                  AND (
                      (b.user_id IN {viewer_links} AND b.buddy_id IN {owner_links})
                      OR (b.buddy_id IN {viewer_links} AND b.user_id IN {owner_links})
                  )
            )
            OR EXISTS (
                SELECT 1 FROM public.user_relationships ur
                WHERE ur.status = 'ACCEPTED'
                  AND ur.follower_id IN {viewer_links}
                  AND ur.following_id IN {owner_links}
            )
            OR EXISTS (
                SELECT 1 FROM public.user_follows uf
                WHERE uf.follower_id IN {viewer_links}
                  AND uf.following_id IN {owner_links}
            )
        )
        """
    ).format(viewer_links=viewer_links, owner_links=owner_links)


def _active_owner_moderation_clause(profile_alias: str, lifecycle_alias: str) -> sql.Composable:
    p = sql.Identifier(profile_alias)
    al = sql.Identifier(lifecycle_alias)
    return sql.SQL(
        """
        NOT {p}.is_deleted
        AND NOT {p}.is_deactivated
        AND COALESCE({al}.status::text, 'active') = 'active'
        AND EXISTS (
            SELECT 1 FROM public.user_identity_links uil_act
            WHERE uil_act.canonical_user_id = {p}.id
              AND uil_act.is_active = TRUE
        )
        AND NOT EXISTS (
            SELECT 1 FROM public.moderation_content_state mcs_u
            WHERE mcs_u.target_id = {p}.id
              AND mcs_u.target_type IN ('USER_PROFILE', 'USER')
              AND mcs_u.state IN ('SOFT_HIDDEN', 'BLOCKED')
        )
        AND NOT EXISTS (
            SELECT 1 FROM public.moderation_restrictions mr_u
            WHERE mr_u.user_id = {p}.id
              AND mr_u.status = 'ACTIVE'
              AND mr_u.starts_at <= NOW()
              AND (mr_u.expires_at IS NULL OR mr_u.expires_at > NOW())
              AND mr_u.restriction_type = ANY(%(blocking_restrictions)s::text[])
        )
        """
    ).format(p=p, al=al)


def story_visibility_sql(
    *,
    story_alias: str = "s",
    identity_alias: str = "uil",
    profile_alias: str = "p",
    lifecycle_alias: str = "al",
    mode: EvaluationMode = "USER",
    viewer_id: Optional[str] = None,
    viewer_param: str = "viewer_id",
) -> sql.Composable:
    """Reusable story visibility predicate (Phase 3 Discovery & Phase 4 Latest Story).

    Enforces all 8 checks: non-deleted, non-expired, canonical active owner,
    account status, audience & profile privacy, block/mute, and moderation state.
    """
    s = sql.Identifier(story_alias)
    uil = sql.Identifier(identity_alias)
    p = sql.Identifier(profile_alias)
    owner_expr = sql.SQL("{p}.id").format(p=p)

    clauses: list[sql.Composable] = [
        sql.SQL("{s}.deleted_at IS NULL").format(s=s),
        sql.SQL("({s}.expires_at IS NULL OR {s}.expires_at > NOW())").format(s=s),
        sql.SQL("{uil}.is_active = TRUE AND {uil}.canonical_user_id = {p}.id").format(uil=uil, p=p),
        _active_owner_moderation_clause(profile_alias, lifecycle_alias),
        sql.SQL(
            """
            NOT EXISTS (
                SELECT 1 FROM public.moderation_content_state mcs_s
                WHERE mcs_s.target_type = 'STORY'
                  AND mcs_s.target_id = {s}.id
                  AND mcs_s.state IN ('SOFT_HIDDEN', 'BLOCKED')
            )
            """
        ).format(s=s),
    ]

    if mode == "PREVIEW" or not viewer_id:
        clauses.append(sql.SQL("{s}.audience IN ('discover', 'challenges')").format(s=s))
        clauses.append(sql.SQL("NOT {p}.is_private").format(p=p))
    else:
        viewer_expr = sql.SQL("{v}::uuid").format(v=sql.Placeholder(viewer_param))
        conn_expr = _accepted_connection_clause(owner_expr, viewer_param=viewer_param)
        clauses.append(_block_and_mute_clause(owner_expr, viewer_param=viewer_param))
        clauses.append(
            sql.SQL(
                """
                (
                    {p}.id = {viewer}
                    OR (
                        {s}.audience = 'friends'
                        AND {conn}
                    )
                    OR (
                        {s}.audience IN ('discover', 'challenges')
                        AND (NOT {p}.is_private OR {conn})
                    )
                )
                """
            ).format(p=p, s=s, viewer=viewer_expr, conn=conn_expr)
        )

    return sql.SQL("\nAND ").join(clauses)


def profile_visibility_sql(
    *,
    profile_alias: str = "p",
    lifecycle_alias: str = "al",
    mode: EvaluationMode = "USER",
    viewer_id: Optional[str] = None,
    viewer_param: str = "viewer_id",
) -> sql.Composable:
    """Reusable profile discovery eligibility and privacy predicate."""
    p = sql.Identifier(profile_alias)
    owner_expr = sql.SQL("{p}.id").format(p=p)
    clauses: list[sql.Composable] = [
        _active_owner_moderation_clause(profile_alias, lifecycle_alias),
        sql.SQL("NOT {p}.is_hidden_from_search").format(p=p),
    ]
    if mode == "PREVIEW" or not viewer_id:
        clauses.append(sql.SQL("NOT {p}.is_private").format(p=p))
    else:
        viewer_expr = sql.SQL("{v}::uuid").format(v=sql.Placeholder(viewer_param))
        clauses.append(_block_and_mute_clause(owner_expr, viewer_param=viewer_param))
        clauses.append(
            sql.SQL(
                "(NOT {p}.is_private OR {p}.id = {viewer} OR {conn})"
            ).format(
                p=p,
                viewer=viewer_expr,
                conn=_accepted_connection_clause(owner_expr, viewer_param=viewer_param),
            )
        )
    return sql.SQL("\nAND ").join(clauses)


def compile_rules_to_sql(
    rules_json: dict[str, Any],
    *,
    content_type: str,
    selection_mode: str,
    mode: EvaluationMode,
    viewer_id: Optional[str],
) -> tuple[sql.Composable, dict[str, Any]]:
    """Compile validated rules_json into parameterized psycopg2 SQL and params."""
    try:
        validate_rules_json(rules_json, content_type, selection_mode)
    except ValueError as exc:
        raise DiscoveryValidationError(str(exc), status_code=422) from exc

    if selection_mode == "MANUAL" or not rules_json:
        return sql.SQL("FALSE"), {}

    params: dict[str, Any] = {}
    counter = 0

    def _p(value: Any) -> sql.Composable:
        nonlocal counter
        name = f"rule_p_{counter}"
        counter += 1
        params[name] = value
        return sql.Placeholder(name)

    def _scalar_op(col: sql.Composable, op: str, val: Any, cast: str = "") -> sql.Composable:
        ph = _p(val)
        if cast:
            ph = sql.SQL("{ph}{cast}").format(ph=ph, cast=sql.SQL(cast))
        if op == "eq":
            return sql.SQL("{c} = {ph}").format(c=col, ph=ph)
        if op == "neq":
            return sql.SQL("{c} IS DISTINCT FROM {ph}").format(c=col, ph=ph)
        if op == "in":
            return sql.SQL("{c} = ANY({ph}::text[])").format(c=col, ph=ph)
        if op == "not_in":
            return sql.SQL("({c} IS NULL OR NOT ({c} = ANY({ph}::text[])))").format(c=col, ph=ph)
        if op == "gt":
            return sql.SQL("{c} > {ph}").format(c=col, ph=ph)
        if op == "gte":
            return sql.SQL("{c} >= {ph}").format(c=col, ph=ph)
        if op == "lt":
            return sql.SQL("{c} < {ph}").format(c=col, ph=ph)
        if op == "lte":
            return sql.SQL("{c} <= {ph}").format(c=col, ph=ph)
        if op == "between":
            lo = _p(val[0])
            hi = _p(val[1])
            return sql.SQL("{c} BETWEEN {lo} AND {hi}").format(c=col, lo=lo, hi=hi)
        raise DiscoveryValidationError(f"Unsupported operator '{op}'", status_code=422)

    def _array_op(col: sql.Composable, op: str, val: list[str]) -> sql.Composable:
        ph = _p(val)
        if op == "contains_any":
            return sql.SQL("{c} && {ph}::text[]").format(c=col, ph=ph)
        if op == "contains_all":
            return sql.SQL("{c} @> {ph}::text[]").format(c=col, ph=ph)
        if op == "not_contains_any":
            return sql.SQL("({c} IS NULL OR NOT ({c} && {ph}::text[]))").format(c=col, ph=ph)
        raise DiscoveryValidationError(f"Unsupported array operator '{op}'", status_code=422)

    def _compile_leaf(leaf: dict[str, Any]) -> sql.Composable:
        field = leaf["field"]
        op = leaf["op"]
        val = leaf["value"]

        if content_type == "PROFILE":
            if field == "has_active_story":
                return sql.SQL("(ls.latest_story_id IS NOT NULL) = {val}::boolean").format(val=_p(val))
            if field == "viewer_interest_overlap":
                return sql.SQL("(NOT v_has_prefs OR (v_overlap_score > 0) = {val}::boolean)").format(
                    val=_p(val)
                )
            if field == "fitness_goal":
                return _scalar_op(sql.SQL("p.fitness_goal"), op, val)
            if field in ("food_pref", "wo_freq"):
                return _scalar_op(sql.SQL("uo.") + sql.Identifier(field), op, val)
            if field in ("wo_pref", "join_goals"):
                return _array_op(sql.SQL("uo.") + sql.Identifier(field), op, val)

        elif content_type == "STORY":
            if field == "audience":
                return _scalar_op(sql.SQL("s.audience::text"), op, val)
            if field == "created_at":
                return sql.SQL("s.created_at >= NOW() - ({hrs} * INTERVAL '1 hour')").format(
                    hrs=_p(val)
                )
            if field in ("likes_count", "fire_count", "comments_count"):
                return _scalar_op(sql.SQL("s.") + sql.Identifier(field), op, val)

        elif content_type == "CHALLENGE":
            if field in ("duration_days", "completion_mode"):
                col = (
                    sql.SQL("cv.completion_mode::text")
                    if field == "completion_mode"
                    else sql.SQL("cv.duration_days")
                )
                return _scalar_op(col, op, val)
            if field == "template_intensity":
                return _scalar_op(sql.SQL("ct.intensity::text"), op, val)
            if field == "is_reward_enabled":
                return _scalar_op(sql.SQL(official_rewards_enabled_sql("cv.id")), op, val, "::boolean")
            if field == "joined_count":
                return _scalar_op(sql.SQL("COALESCE(cc.current_joined_count, 0)"), op, val)
            if field == "activity_source_type":
                unique_vals = list(dict.fromkeys(val))
                ph = _p(unique_vals)
                if op == "contains_any":
                    return sql.SQL(
                        """
                        EXISTS (
                            SELECT 1 FROM public.challenge_activities ca
                            WHERE ca.config_version_id = cv.id
                              AND ca.is_active = TRUE
                              AND ca.source_type::text = ANY({ph}::text[])
                        )
                        """
                    ).format(ph=ph)
                if op == "contains_all":
                    return sql.SQL(
                        """
                        (
                            SELECT COUNT(DISTINCT ca.source_type::text)
                            FROM public.challenge_activities ca
                            WHERE ca.config_version_id = cv.id
                              AND ca.is_active = TRUE
                              AND ca.source_type::text = ANY({ph}::text[])
                        ) = {cnt}
                        """
                    ).format(ph=ph, cnt=_p(len(unique_vals)))
                if op == "not_contains_any":
                    return sql.SQL(
                        """
                        NOT EXISTS (
                            SELECT 1 FROM public.challenge_activities ca
                            WHERE ca.config_version_id = cv.id
                              AND ca.is_active = TRUE
                              AND ca.source_type::text = ANY({ph}::text[])
                        )
                        """
                    ).format(ph=ph)

        raise DiscoveryValidationError(f"Unsupported rule field '{field}'", status_code=422)

    def _compile_node(node: dict[str, Any]) -> sql.Composable:
        if "conditions" in node:
            joiner = sql.SQL(" AND ") if node["match"] == "ALL" else sql.SQL(" OR ")
            compiled = [_compile_node(child) for child in node["conditions"]]
            return sql.SQL("({})").format(joiner.join(compiled))
        return _compile_leaf(node)

    return _compile_node(rules_json), params


def _compile_sort_sql(sort_config: dict[str, Any], content_type: str) -> tuple[sql.Composable, int]:
    """Return validated ORDER BY suffix (after priority_bucket/pin_order) and trend window_hours."""
    try:
        validate_sort_config(sort_config, content_type)
    except ValueError as exc:
        raise DiscoveryValidationError(str(exc), status_code=422) from exc

    window_hours = int(sort_config.get("window_hours", 24))
    field = sort_config.get("field")
    direction = sql.SQL("ASC") if sort_config.get("direction") == "ASC" else sql.SQL("DESC")

    if content_type == "PROFILE":
        if not field or field == "interest_match":
            expr = sql.SQL(
                "v_overlap_score {dir} NULLS LAST, followers_count DESC NULLS LAST, created_at DESC NULLS LAST, entity_id ASC"
            ).format(dir=direction if field else sql.SQL("DESC"))
        else:
            col = sql.Identifier(field)
            expr = sql.SQL("{col} {dir} NULLS LAST, created_at DESC NULLS LAST, entity_id ASC").format(
                col=col, dir=direction
            )
        return expr, window_hours

    if content_type == "STORY":
        if not field or field == "trending_engagement":
            expr = sql.SQL(
                "trending_score {dir} NULLS LAST, created_at DESC NULLS LAST, entity_id ASC"
            ).format(dir=direction if field else sql.SQL("DESC"))
        else:
            col = sql.Identifier(field)
            expr = sql.SQL("{col} {dir} NULLS LAST, created_at DESC NULLS LAST, entity_id ASC").format(
                col=col, dir=direction
            )
        return expr, window_hours

    # CHALLENGE
    if not field:
        expr = sql.SQL("published_at DESC NULLS LAST, created_at DESC NULLS LAST, entity_id ASC")
    else:
        col = sql.Identifier(field)
        expr = sql.SQL("{col} {dir} NULLS LAST, published_at DESC NULLS LAST, entity_id ASC").format(
            col=col, dir=direction
        )
    return expr, window_hours


def _build_content_cte(
    *,
    content_type: str,
    rule_sql: sql.Composable,
    mode: EvaluationMode,
    viewer_id: Optional[str],
) -> sql.Composable:
    """Build eligible_entities CTE selecting safe card fields + rule_match + sort fields."""
    if content_type == "PROFILE":
        vis_sql = profile_visibility_sql(
            profile_alias="p",
            lifecycle_alias="al",
            mode=mode,
            viewer_id=viewer_id,
        )
        has_story_vis = story_visibility_sql(
            story_alias="hs",
            identity_alias="hs_uil",
            profile_alias="hs_p",
            lifecycle_alias="hs_al",
            mode=mode,
            viewer_id=viewer_id,
        )
        if mode == "USER" and viewer_id:
            viewer_cte_join = sql.SQL(
                """
                CROSS JOIN LATERAL (
                    SELECT
                        vp.fitness_goal,
                        vuo.food_pref,
                        vuo.wo_pref,
                        vuo.join_goals,
                        (
                            vp.fitness_goal IS NOT NULL
                            OR vuo.food_pref IS NOT NULL
                            OR COALESCE(array_length(vuo.wo_pref, 1), 0) > 0
                            OR COALESCE(array_length(vuo.join_goals, 1), 0) > 0
                        ) AS has_prefs
                    FROM public.profiles vp
                    LEFT JOIN public.user_onboarding vuo ON vuo.user_id = vp.id
                    WHERE vp.id = %(viewer_id)s::uuid
                ) vw
                CROSS JOIN LATERAL (
                    SELECT
                        vw.has_prefs AS v_has_prefs,
                        (
                            CASE WHEN p.fitness_goal IS NOT NULL AND p.fitness_goal = vw.fitness_goal THEN 1 ELSE 0 END +
                            CASE WHEN uo.food_pref IS NOT NULL AND uo.food_pref = vw.food_pref THEN 1 ELSE 0 END +
                            CASE WHEN uo.wo_pref IS NOT NULL AND vw.wo_pref IS NOT NULL AND uo.wo_pref && vw.wo_pref THEN 1 ELSE 0 END +
                            CASE WHEN uo.join_goals IS NOT NULL AND vw.join_goals IS NOT NULL AND uo.join_goals && vw.join_goals THEN 1 ELSE 0 END
                        ) AS v_overlap_score
                ) v_ctx
                """
            )
        else:
            viewer_cte_join = sql.SQL(
                """
                CROSS JOIN (SELECT FALSE AS v_has_prefs, 0 AS v_overlap_score) v_ctx
                """
            )

        return sql.SQL(
            """
            eligible_entities AS (
                SELECT
                    p.id AS entity_id,
                    p.id::text AS id,
                    COALESCE(NULLIF(BTRIM(p.full_name), ''), 'Tribe Member') AS full_name,
                    p.avatar_url,
                    p.fitness_goal,
                    p.is_private,
                    COALESCE(p.followers_count, 0) AS followers_count,
                    p.created_at,
                    COALESCE(
                        ARRAY(
                            SELECT l_own.auth_user_id::text
                            FROM public.user_identity_links l_own
                            WHERE l_own.canonical_user_id = p.id
                        ),
                        ARRAY[p.id::text]
                    ) AS owner_ids,
                    (ls.latest_story_id IS NOT NULL) AS has_active_story,
                    ls.latest_story_id,
                    v_ctx.v_overlap_score,
                    ({rule_sql}) AS rule_match
                FROM public.profiles p
                LEFT JOIN public.user_onboarding uo ON uo.user_id = p.id
                LEFT JOIN public.account_lifecycle al ON al.user_id = p.id
                LEFT JOIN LATERAL (
                    SELECT hs.id::text AS latest_story_id
                    FROM public.stories hs
                    JOIN public.user_identity_links hs_uil ON hs_uil.auth_user_id = hs.user_id
                    JOIN public.profiles hs_p ON hs_p.id = hs_uil.canonical_user_id
                    LEFT JOIN public.account_lifecycle hs_al ON hs_al.user_id = hs_p.id
                    WHERE hs_uil.canonical_user_id = p.id
                      AND {has_story_vis}
                    ORDER BY hs.created_at DESC, hs.id DESC
                    LIMIT 1
                ) ls ON TRUE
                {viewer_join}
                WHERE {vis}
                  AND NOT EXISTS (SELECT 1 FROM excluded_ids ex WHERE ex.entity_id = p.id)
            )
            """
        ).format(
            has_story_vis=has_story_vis,
            rule_sql=rule_sql,
            viewer_join=viewer_cte_join,
            vis=vis_sql,
        )

    if content_type == "STORY":
        vis_sql = story_visibility_sql(
            story_alias="s",
            identity_alias="uil",
            profile_alias="p",
            lifecycle_alias="al",
            mode=mode,
            viewer_id=viewer_id,
        )
        return sql.SQL(
            """
            eligible_entities AS (
                SELECT
                    s.id AS entity_id,
                    s.id::text AS id,
                    p.id::text AS author_id,
                    COALESCE(
                        ARRAY(
                            SELECT l_own.auth_user_id::text
                            FROM public.user_identity_links l_own
                            WHERE l_own.canonical_user_id = p.id
                        ),
                        ARRAY[p.id::text]
                    ) AS owner_ids,
                    COALESCE(NULLIF(BTRIM(p.full_name), ''), 'Tribe Member') AS author_name,
                    p.avatar_url AS author_avatar_url,
                    s.caption,
                    s.audience::text AS audience,
                    s.image_urls,
                    s.location,
                    COALESCE(s.likes_count, 0) AS likes_count,
                    COALESCE(s.fire_count, 0) AS fire_count,
                    COALESCE(s.comments_count, 0) AS comments_count,
                    COALESCE(s.comments_disabled, FALSE) AS comments_disabled,
                    COALESCE(s.hide_likes, FALSE) AS hide_likes,
                    s.created_at,
                    s.expires_at,
                    (
                        (SELECT COUNT(*) FROM public.story_likes sl WHERE sl.story_id = s.id AND sl.created_at >= NOW() - (%(trend_hours)s * INTERVAL '1 hour')) +
                        (SELECT COUNT(*) FROM public.story_fires sf WHERE sf.story_id = s.id AND sf.created_at >= NOW() - (%(trend_hours)s * INTERVAL '1 hour')) * 2 +
                        (SELECT COUNT(*) FROM public.story_comments sc WHERE sc.story_id = s.id AND sc.created_at >= NOW() - (%(trend_hours)s * INTERVAL '1 hour')) * 3
                    ) AS trending_score,
                    ({rule_sql}) AS rule_match
                FROM public.stories s
                JOIN public.user_identity_links uil ON uil.auth_user_id = s.user_id
                JOIN public.profiles p ON p.id = uil.canonical_user_id
                LEFT JOIN public.account_lifecycle al ON al.user_id = p.id
                WHERE {vis}
                  AND NOT EXISTS (SELECT 1 FROM excluded_ids ex WHERE ex.entity_id = s.id)
            )
            """
        ).format(rule_sql=rule_sql, vis=vis_sql)

    # CHALLENGE
    return sql.SQL(
        """
        eligible_entities AS (
            SELECT
                c.id AS entity_id,
                c.id::text AS id,
                c.title,
                c.description,
                c.progress_prompt_text,
                c.card_image_key,
                c.status::text AS status,
                c.challenge_kind::text AS challenge_kind,
                c.published_at,
                c.end_at,
                {rewards_enabled} AS is_reward_enabled,
                c.created_at,
                cv.id::text AS config_version_id,
                cv.duration_days,
                cv.completion_mode::text AS completion_mode,
                ct.intensity::text AS template_intensity,
                COALESCE(cc.current_joined_count, 0) AS joined_count,
                COALESCE(
                    (
                        SELECT ARRAY_AGG(DISTINCT ca.source_type::text ORDER BY ca.source_type::text)
                        FROM public.challenge_activities ca
                        WHERE ca.config_version_id = cv.id
                          AND ca.is_active = TRUE
                    ),
                    ARRAY[]::text[]
                ) AS activity_source_types,
                {activity_goal} AS activity_goal,
                ({rule_sql}) AS rule_match
            FROM public.challenges c
            JOIN LATERAL (
                SELECT id, duration_days, completion_mode, status, published_at
                FROM public.challenge_config_versions
                WHERE challenge_id = c.id AND status = 'PUBLISHED' AND published_at IS NOT NULL
                ORDER BY version_number DESC
                LIMIT 1
            ) cv ON TRUE
            LEFT JOIN public.challenge_templates ct ON ct.id = c.template_id
            LEFT JOIN public.challenge_counter cc ON cc.challenge_id = c.id
            WHERE {official_where}
              AND NOT EXISTS (SELECT 1 FROM excluded_ids ex WHERE ex.entity_id = c.id)
        )
        """
    ).format(
        rule_sql=rule_sql,
        official_where=sql.SQL(OFFICIAL_CHALLENGE_DISCOVERABLE_WHERE),
        rewards_enabled=sql.SQL(official_rewards_enabled_sql("cv.id")),
        activity_goal=sql.SQL(official_goal_sql("cv.id")),
    )


def evaluate_filter_content(
    *,
    content_type: str,
    selection_mode: str,
    rules_json: dict[str, Any],
    sort_config: dict[str, Any],
    filter_id: Optional[str] = None,
    viewer_id: Optional[str] = None,
    mode: EvaluationMode = "PREVIEW",
    page: int = 1,
    limit: int = 20,
    conn=None,
) -> dict[str, Any]:
    """Evaluate a Discovery filter configuration in one bounded read-only SQL query."""
    if mode == "USER" and not viewer_id:
        raise DiscoveryValidationError("viewer_id is required for USER evaluation", status_code=422)

    rule_sql, rule_params = compile_rules_to_sql(
        rules_json,
        content_type=content_type,
        selection_mode=selection_mode,
        mode=mode,
        viewer_id=viewer_id,
    )
    sort_sql, trend_hours = _compile_sort_sql(sort_config, content_type)
    content_cte = _build_content_cte(
        content_type=content_type,
        rule_sql=rule_sql,
        mode=mode,
        viewer_id=viewer_id,
    )

    if filter_id is not None:
        items_cte = sql.SQL(
            """
            filter_items AS (
                SELECT entity_id, item_action, pin_order
                FROM public.discovery_filter_items
                WHERE filter_id = %(filter_id)s::uuid
                  AND entity_type = %(content_type)s
            )
            """
        )
    else:
        items_cte = sql.SQL(
            """
            filter_items AS (
                SELECT NULL::uuid AS entity_id, NULL::text AS item_action, NULL::int AS pin_order
                WHERE FALSE
            )
            """
        )

    if selection_mode == "MANUAL":
        mode_predicate = sql.SQL("fi.item_action IN ('PIN', 'INCLUDE')")
        pin_priority = sql.SQL("CASE WHEN fi.item_action = 'PIN' THEN 0 ELSE 1 END")
        pin_order_expr = sql.SQL("CASE WHEN fi.item_action = 'PIN' THEN fi.pin_order ELSE NULL END")
        source_expr = sql.SQL("fi.item_action")
    elif selection_mode == "AUTOMATIC":
        mode_predicate = sql.SQL("e.rule_match = TRUE")
        pin_priority = sql.SQL("1")
        pin_order_expr = sql.SQL("NULL::int")
        source_expr = sql.SQL("'RULE'")
    else:  # HYBRID
        mode_predicate = sql.SQL("(fi.item_action IN ('PIN', 'INCLUDE') OR e.rule_match = TRUE)")
        pin_priority = sql.SQL("CASE WHEN fi.item_action = 'PIN' THEN 0 ELSE 1 END")
        pin_order_expr = sql.SQL("CASE WHEN fi.item_action = 'PIN' THEN fi.pin_order ELSE NULL END")
        source_expr = sql.SQL("COALESCE(fi.item_action, 'RULE')")

    query = sql.SQL(
        """
        WITH
        {items_cte},
        excluded_ids AS (
            SELECT entity_id FROM filter_items WHERE item_action = 'EXCLUDE'
        ),
        {content_cte},
        ranked_candidates AS (
            SELECT
                e.*,
                {pin_priority} AS priority_bucket,
                {pin_order_expr} AS pin_order,
                {source_expr} AS selection_source
            FROM eligible_entities e
            LEFT JOIN filter_items fi ON fi.entity_id = e.entity_id
            WHERE {mode_predicate}
        )
        SELECT *
        FROM ranked_candidates
        ORDER BY
            priority_bucket ASC,
            CASE WHEN priority_bucket = 0 THEN pin_order END ASC NULLS LAST,
            {sort_sql}
        LIMIT %(limit_plus_one)s OFFSET %(offset)s
        """
    ).format(
        items_cte=items_cte,
        content_cte=content_cte,
        pin_priority=pin_priority,
        pin_order_expr=pin_order_expr,
        source_expr=source_expr,
        mode_predicate=mode_predicate,
        sort_sql=sort_sql,
    )

    params: dict[str, Any] = {
        "filter_id": filter_id,
        "content_type": content_type,
        "viewer_id": viewer_id,
        "blocking_restrictions": list(_BLOCKING_RESTRICTIONS),
        "trend_hours": trend_hours,
        "limit_plus_one": limit + 1,
        "offset": (page - 1) * limit,
        **rule_params,
    }

    owns_conn = conn is None
    if owns_conn:
        conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            if owns_conn:
                _configure_readonly_tx(cur)
            cur.execute(query, params)
            rows = cur.fetchall()
    finally:
        if owns_conn:
            conn.rollback()
            conn.close()

    has_more = len(rows) > limit
    items = [_serialize_row(dict(row)) for row in rows[:limit]]
    return {
        "items": items,
        "page": page,
        "limit": limit,
        "has_more": has_more,
    }


def evaluate_saved_filter_preview(
    filter_id: str,
    *,
    page: int = 1,
    limit: int = 20,
) -> dict[str, Any]:
    """Load and evaluate a saved filter inside a single REPEATABLE READ snapshot."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            _configure_readonly_tx(cur)
            cur.execute(
                """
                SELECT id, name, description, content_type, selection_mode,
                       rules_json, sort_config, display_order, is_active, version
                FROM public.discovery_filters
                WHERE id = %s::uuid AND deleted_at IS NULL
                LIMIT 1
                """,
                (filter_id,),
            )
            row = cur.fetchone()
            if row is None:
                raise DiscoveryFilterNotFound()
            flt = _serialize_row(dict(row))
        res = evaluate_filter_content(
            content_type=flt["content_type"],
            selection_mode=flt["selection_mode"],
            rules_json=flt.get("rules_json") or {},
            sort_config=flt.get("sort_config") or {},
            filter_id=flt["id"],
            viewer_id=None,
            mode="PREVIEW",
            page=page,
            limit=limit,
            conn=conn,
        )
        return {"filter": flt, **res}
    finally:
        conn.rollback()
        conn.close()


def load_filter_for_preview(filter_id: str) -> dict[str, Any]:
    """Load non-deleted filter metadata for read-only admin preview."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            _configure_readonly_tx(cur)
            cur.execute(
                """
                SELECT id, name, description, content_type, selection_mode,
                       rules_json, sort_config, display_order, is_active, version
                FROM public.discovery_filters
                WHERE id = %s::uuid AND deleted_at IS NULL
                LIMIT 1
                """,
                (filter_id,),
            )
            row = cur.fetchone()
            if row is None:
                raise DiscoveryFilterNotFound()
            return _serialize_row(dict(row))
    finally:
        conn.rollback()
        conn.close()


def get_latest_accessible_story_for_profile(
    *,
    target_user_id: str,
    viewer_id: str,
    expected_story_id: Optional[str] = None,
) -> Optional[dict[str, Any]]:
    """Revalidate viewer-specific access and return latest eligible story for a profile."""
    vis_sql = story_visibility_sql(
        story_alias="s",
        identity_alias="uil",
        profile_alias="p",
        lifecycle_alias="al",
        mode="USER",
        viewer_id=viewer_id,
    )
    story_filter = (
        sql.SQL("AND s.id = %(expected_story_id)s::uuid")
        if expected_story_id
        else sql.SQL("")
    )
    query = sql.SQL(
        """
        SELECT
            s.id::text AS id,
            p.id::text AS author_id,
            COALESCE(
                ARRAY(
                    SELECT l_own.auth_user_id::text
                    FROM public.user_identity_links l_own
                    WHERE l_own.canonical_user_id = p.id
                ),
                ARRAY[p.id::text]
            ) AS owner_ids,
            COALESCE(NULLIF(BTRIM(p.full_name), ''), 'Tribe Member') AS author_name,
            p.avatar_url AS author_avatar_url,
            s.caption,
            s.audience::text AS audience,
            s.image_urls,
            s.location,
            COALESCE(s.likes_count, 0) AS likes_count,
            COALESCE(s.fire_count, 0) AS fire_count,
            COALESCE(s.comments_count, 0) AS comments_count,
            COALESCE(s.comments_disabled, FALSE) AS comments_disabled,
            COALESCE(s.hide_likes, FALSE) AS hide_likes,
            s.created_at,
            s.expires_at
        FROM public.stories s
        JOIN public.user_identity_links uil ON uil.auth_user_id = s.user_id
        JOIN public.profiles p ON p.id = uil.canonical_user_id
        LEFT JOIN public.account_lifecycle al ON al.user_id = p.id
        WHERE uil.canonical_user_id = %(target_user_id)s::uuid
          AND {vis}
          {story_filter}
        ORDER BY s.created_at DESC, s.id DESC
        LIMIT 1
        """
    ).format(vis=vis_sql, story_filter=story_filter)

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            _configure_readonly_tx(cur)
            cur.execute(
                query,
                {
                    "target_user_id": target_user_id,
                    "viewer_id": viewer_id,
                    "expected_story_id": expected_story_id,
                    "blocking_restrictions": list(_BLOCKING_RESTRICTIONS),
                },
            )
            row = cur.fetchone()
            return _serialize_row(dict(row)) if row else None
    finally:
        conn.rollback()
        conn.close()


def get_profile_story_access_state(
    *,
    target_user_id: str,
    viewer_id: str,
) -> dict[str, Any]:
    """Check target profile existence/privacy/block and return latest eligible story atomically."""
    owner_expr = sql.SQL("p.id")
    active_owner = _active_owner_moderation_clause("p", "al")
    block_check = _block_and_mute_clause(owner_expr, viewer_param="viewer_id")
    # Note: directional mute hides stories in story_visibility_sql, NOT 403 on profile click.
    # For 403 vs 200 we check bidirectional block + private non-connection explicitly.
    viewer_expr = sql.SQL("{v}::uuid").format(v=sql.Placeholder("viewer_id"))
    viewer_links = _linked_ids_subquery(viewer_expr)
    owner_links = _linked_ids_subquery(owner_expr)
    conn_expr = _accepted_connection_clause(owner_expr, viewer_param="viewer_id")

    profile_query = sql.SQL(
        """
        SELECT
            (
                {active_owner}
            ) AS owner_available,
            EXISTS (
                SELECT 1 FROM public.user_blocks ub
                WHERE (ub.blocker_user_id IN {viewer_links} AND ub.blocked_user_id IN {owner_links})
                   OR (ub.blocker_user_id IN {owner_links} AND ub.blocked_user_id IN {viewer_links})
            ) AS is_blocked,
            (
                p.is_private
                AND p.id <> {viewer_expr}
                AND NOT ({conn_expr})
            ) AS is_private_denied
        FROM public.profiles p
        LEFT JOIN public.account_lifecycle al ON al.user_id = p.id
        WHERE p.id = %(target_user_id)s::uuid
        LIMIT 1
        """
    ).format(
        active_owner=active_owner,
        viewer_links=viewer_links,
        owner_links=owner_links,
        viewer_expr=viewer_expr,
        conn_expr=conn_expr,
    )

    vis_sql = story_visibility_sql(
        story_alias="s",
        identity_alias="uil",
        profile_alias="p",
        lifecycle_alias="al",
        mode="USER",
        viewer_id=viewer_id,
    )
    story_query = sql.SQL(
        """
        SELECT
            s.id::text AS id,
            p.id::text AS author_id,
            COALESCE(
                ARRAY(
                    SELECT l_own.auth_user_id::text
                    FROM public.user_identity_links l_own
                    WHERE l_own.canonical_user_id = p.id
                ),
                ARRAY[p.id::text]
            ) AS owner_ids,
            COALESCE(NULLIF(BTRIM(p.full_name), ''), 'Tribe Member') AS author_name,
            p.avatar_url AS author_avatar_url,
            s.caption,
            s.audience::text AS audience,
            s.image_urls,
            s.location,
            COALESCE(s.likes_count, 0) AS likes_count,
            COALESCE(s.fire_count, 0) AS fire_count,
            COALESCE(s.comments_count, 0) AS comments_count,
            COALESCE(s.comments_disabled, FALSE) AS comments_disabled,
            COALESCE(s.hide_likes, FALSE) AS hide_likes,
            s.created_at,
            s.expires_at
        FROM public.stories s
        JOIN public.user_identity_links uil ON uil.auth_user_id = s.user_id
        JOIN public.profiles p ON p.id = uil.canonical_user_id
        LEFT JOIN public.account_lifecycle al ON al.user_id = p.id
        WHERE uil.canonical_user_id = %(target_user_id)s::uuid
          AND {vis}
        ORDER BY s.created_at DESC, s.id DESC
        LIMIT 1
        """
    ).format(vis=vis_sql)

    params = {
        "target_user_id": target_user_id,
        "viewer_id": viewer_id,
        "blocking_restrictions": list(_BLOCKING_RESTRICTIONS),
    }
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            _configure_readonly_tx(cur)
            cur.execute(profile_query, params)
            p_row = cur.fetchone()
            if p_row is None or not p_row["owner_available"]:
                return {"status": "NOT_FOUND", "story": None}
            if p_row["is_blocked"] or p_row["is_private_denied"]:
                return {"status": "FORBIDDEN", "story": None}
            cur.execute(story_query, params)
            s_row = cur.fetchone()
            return {
                "status": "OK",
                "story": _serialize_row(dict(s_row)) if s_row else None,
            }
    finally:
        conn.rollback()
        conn.close()
