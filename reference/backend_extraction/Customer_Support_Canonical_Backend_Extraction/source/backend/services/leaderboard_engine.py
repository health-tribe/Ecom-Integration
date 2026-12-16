"""UCGE Phase 8 — Universal Leaderboard Engine."""

from __future__ import annotations

from collections import defaultdict
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal
import logging
from typing import Any

from psycopg2.extras import Json, RealDictCursor

from canonical_identity import resolve_canonical_user_id as get_canonical_user_id
from repositories.profiles import _get_connection

logger = logging.getLogger(__name__)

METRIC_TO_SOURCE_TYPE = {
    "STEPS": "STEP_COUNT",
    "NUTRITION": "NUTRITION_DIARY",
    "WORKOUTS": "WORKOUT_SESSION",
}


class LeaderboardNotFound(Exception):
    pass


class LeaderboardValidationError(Exception):
    pass


def _period_bounds(period_type: str, now_utc: datetime | None = None) -> tuple[datetime | None, datetime | None]:
    now = now_utc or datetime.now(timezone.utc)
    if period_type == "DAILY":
        start = now.replace(hour=0, minute=0, second=0, microsecond=0)
        return start, start + timedelta(days=1)
    if period_type == "WEEKLY":
        start = (now - timedelta(days=now.weekday())).replace(hour=0, minute=0, second=0, microsecond=0)
        return start, start + timedelta(days=7)
    if period_type == "MONTHLY":
        start = now.replace(day=1, hour=0, minute=0, second=0, microsecond=0)
        if start.month == 12:
            end = start.replace(year=start.year + 1, month=1)
        else:
            end = start.replace(month=start.month + 1)
        return start, end
    return None, None


def validate_leaderboard_config(payload: dict[str, Any], cur=None) -> dict[str, Any]:
    errors: list[str] = []
    scope = payload.get("scope")
    challenge_id = payload.get("challenge_id")
    config_version_id = payload.get("config_version_id")
    period_type = payload.get("period_type")
    metric_type = payload.get("metric_type")
    norm = payload.get("normalization_policy") or "NONE"

    if scope == "CHALLENGE" and not challenge_id:
        errors.append("challenge_id is required when scope is CHALLENGE")
    if scope == "PLATFORM" and challenge_id:
        errors.append("challenge_id must be null when scope is PLATFORM")
    if period_type == "CHALLENGE_WINDOW" and scope != "CHALLENGE":
        errors.append("CHALLENGE_WINDOW period requires scope CHALLENGE")
    if metric_type == "CUSTOM_ACTIVITY" and not payload.get("source_type"):
        errors.append("source_type is required for CUSTOM_ACTIVITY metric")

    own_conn = None
    if cur is None and challenge_id:
        own_conn = _get_connection()
        cur = own_conn.cursor(cursor_factory=RealDictCursor)

    try:
        if cur is not None and challenge_id:
            cur.execute("SELECT 1 FROM public.challenges WHERE id = %s::uuid", (str(challenge_id),))
            if cur.fetchone() is None:
                errors.append("Referenced challenge_id does not exist")
            elif config_version_id is None and norm == "NONE" and metric_type in (
                "STEPS", "NUTRITION", "WORKOUTS", "CUSTOM_ACTIVITY"
            ):
                target_src = payload.get("source_type") or METRIC_TO_SOURCE_TYPE.get(metric_type)
                query = """
                    SELECT COUNT(DISTINCT ca.target_value)::int AS distinct_targets
                      FROM public.challenge_activities ca
                      JOIN public.challenge_config_versions cv ON cv.id = ca.config_version_id
                     WHERE cv.challenge_id = %s::uuid
                       AND ca.is_active = TRUE
                """
                q_params: list[Any] = [str(challenge_id)]
                if target_src:
                    query += " AND ca.source_type = %s"
                    q_params.append(target_src)
                cur.execute(query, q_params)
                row = cur.fetchone()
                if row and int(row["distinct_targets"]) > 1:
                    errors.append(
                        "Multiple config versions have different targets; pin config_version_id or set normalization_policy='PERCENT_OF_TARGET'"
                    )
    finally:
        if own_conn is not None:
            own_conn.close()

    return {"valid": len(errors) == 0, "errors": errors}


def create_leaderboard(payload: dict[str, Any], admin_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                val = validate_leaderboard_config(payload, cur=cur)
                if not val["valid"]:
                    raise LeaderboardValidationError("; ".join(val["errors"]))
                cur.execute(
                    """
                    INSERT INTO public.leaderboard_definitions (
                        code, name, description, scope, challenge_id, config_version_id,
                        metric_type, source_type, period_type, sort_order, tie_breaker,
                        normalization_policy, eligibility_rules, is_active, is_visible, created_by
                    )
                    VALUES (
                        %s, %s, %s, %s, %s::uuid, %s::uuid,
                        %s, %s, %s, %s, %s,
                        %s, %s, %s, %s, %s::uuid
                    )
                    RETURNING id::text AS id, code, name, description, scope,
                              challenge_id::text AS challenge_id,
                              config_version_id::text AS config_version_id,
                              metric_type, source_type, period_type, sort_order, tie_breaker,
                              normalization_policy, eligibility_rules, is_active, is_visible,
                              created_at, updated_at
                    """,
                    (
                        payload["code"],
                        payload["name"],
                        payload.get("description"),
                        payload["scope"],
                        str(payload["challenge_id"]) if payload.get("challenge_id") else None,
                        str(payload["config_version_id"]) if payload.get("config_version_id") else None,
                        payload["metric_type"],
                        payload.get("source_type"),
                        payload["period_type"],
                        payload.get("sort_order", "DESC"),
                        payload.get("tie_breaker", "EARLIEST_ACHIEVED"),
                        payload.get("normalization_policy", "NONE"),
                        Json(payload.get("eligibility_rules") or {}),
                        bool(payload.get("is_active", True)),
                        bool(payload.get("is_visible", True)),
                        admin_id,
                    ),
                )
                return dict(cur.fetchone())
    finally:
        conn.close()


def update_leaderboard(leaderboard_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute("SELECT 1 FROM public.leaderboard_definitions WHERE id = %s::uuid FOR UPDATE", (leaderboard_id,))
                if cur.fetchone() is None:
                    raise LeaderboardNotFound("Leaderboard not found")
                val = validate_leaderboard_config(payload, cur=cur)
                if not val["valid"]:
                    raise LeaderboardValidationError("; ".join(val["errors"]))
                cur.execute(
                    """
                    UPDATE public.leaderboard_definitions
                       SET code = %s,
                           name = %s,
                           description = %s,
                           scope = %s,
                           challenge_id = %s::uuid,
                           config_version_id = %s::uuid,
                           metric_type = %s,
                           source_type = %s,
                           period_type = %s,
                           sort_order = %s,
                           tie_breaker = %s,
                           normalization_policy = %s,
                           eligibility_rules = %s,
                           is_active = %s,
                           is_visible = %s,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING id::text AS id, code, name, description, scope,
                              challenge_id::text AS challenge_id,
                              config_version_id::text AS config_version_id,
                              metric_type, source_type, period_type, sort_order, tie_breaker,
                              normalization_policy, eligibility_rules, is_active, is_visible,
                              created_at, updated_at
                    """,
                    (
                        payload["code"],
                        payload["name"],
                        payload.get("description"),
                        payload["scope"],
                        str(payload["challenge_id"]) if payload.get("challenge_id") else None,
                        str(payload["config_version_id"]) if payload.get("config_version_id") else None,
                        payload["metric_type"],
                        payload.get("source_type"),
                        payload["period_type"],
                        payload.get("sort_order", "DESC"),
                        payload.get("tie_breaker", "EARLIEST_ACHIEVED"),
                        payload.get("normalization_policy", "NONE"),
                        Json(payload.get("eligibility_rules") or {}),
                        bool(payload.get("is_active", True)),
                        bool(payload.get("is_visible", True)),
                        leaderboard_id,
                    ),
                )
                return dict(cur.fetchone())
    finally:
        conn.close()


def set_leaderboard_active(leaderboard_id: str, is_active: bool) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    UPDATE public.leaderboard_definitions
                       SET is_active = %s, updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING id::text AS id, code, name, is_active, updated_at
                    """,
                    (is_active, leaderboard_id),
                )
                row = cur.fetchone()
                if row is None:
                    raise LeaderboardNotFound("Leaderboard not found")
                return dict(row)
    finally:
        conn.close()


def list_leaderboards(*, active_only: bool = True, challenge_id: str | None = None) -> list[dict[str, Any]]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            where = ["1=1"]
            params: list[Any] = []
            if active_only:
                where.append("is_active = TRUE AND is_visible = TRUE")
            if challenge_id:
                where.append("challenge_id = %s::uuid")
                params.append(challenge_id)
            cur.execute(
                f"""
                SELECT id::text AS id, code, name, description, scope,
                       challenge_id::text AS challenge_id,
                       config_version_id::text AS config_version_id,
                       metric_type, source_type, period_type, sort_order, tie_breaker,
                       normalization_policy, eligibility_rules, is_active, is_visible,
                       created_at, updated_at
                  FROM public.leaderboard_definitions
                 WHERE {' AND '.join(where)}
                 ORDER BY created_at DESC
                """,
                params,
            )
            return [dict(r) for r in cur.fetchall()]
    finally:
        conn.close()


def get_user_leaderboard_preference(user_id: str) -> dict[str, Any]:
    canonical = str(get_canonical_user_id(user_id))
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT user_id::text AS user_id, is_opted_in, display_mode, updated_at
                  FROM public.user_leaderboard_preferences
                 WHERE user_id = %s::uuid
                """,
                (canonical,),
            )
            row = cur.fetchone()
            if row is None:
                return {"user_id": canonical, "is_opted_in": True, "display_mode": "PUBLIC", "updated_at": None}
            return dict(row)
    finally:
        conn.close()


def upsert_user_leaderboard_preference(user_id: str, *, is_opted_in: bool, display_mode: str) -> dict[str, Any]:
    canonical = str(get_canonical_user_id(user_id))
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    INSERT INTO public.user_leaderboard_preferences (user_id, is_opted_in, display_mode, updated_at)
                    VALUES (%s::uuid, %s, %s, NOW())
                    ON CONFLICT (user_id) DO UPDATE
                       SET is_opted_in = EXCLUDED.is_opted_in,
                           display_mode = EXCLUDED.display_mode,
                           updated_at = NOW()
                    RETURNING user_id::text AS user_id, is_opted_in, display_mode, updated_at
                    """,
                    (canonical, is_opted_in, display_mode),
                )
                return dict(cur.fetchone())
    finally:
        conn.close()


def _fetch_raw_scores(cur, lb: dict[str, Any], start_dt: datetime | None, end_dt: datetime | None) -> list[dict[str, Any]]:
    metric = lb["metric_type"]
    scope = lb["scope"]
    cid = lb.get("challenge_id")
    cv_id = lb.get("config_version_id")
    norm = lb.get("normalization_policy") or "NONE"

    time_filter_log = ""
    params: list[Any] = []
    if start_dt is not None and end_dt is not None:
        time_filter_log = " AND cal.logged_at >= %s AND cal.logged_at < %s"

    if metric == "XP":
        if start_dt is not None and end_dt is not None:
            cur.execute(
                """
                SELECT xt.user_id::text AS user_id,
                       COALESCE(SUM(xt.xp_delta), 0)::numeric AS score,
                       MIN(xt.created_at) AS earliest_at
                  FROM public.xp_transactions xt
                 WHERE xt.created_at >= %s AND xt.created_at < %s
                 GROUP BY xt.user_id
                HAVING SUM(xt.xp_delta) > 0
                """,
                (start_dt, end_dt),
            )
        else:
            cur.execute(
                """
                SELECT uxa.user_id::text AS user_id,
                       uxa.total_xp::numeric AS score,
                       uxa.updated_at AS earliest_at
                  FROM public.user_xp_accounts uxa
                 WHERE uxa.total_xp > 0
                """
            )
        return [dict(r) for r in cur.fetchall()]

    if metric == "COMPLETED_CHALLENGES":
        where = ["p.status = 'COMPLETED'"]
        if scope == "CHALLENGE" and cid:
            where.append("p.challenge_id = %s::uuid")
            params.append(cid)
        if start_dt is not None and end_dt is not None:
            where.append("p.joined_at >= %s AND p.joined_at < %s")
            params.extend([start_dt, end_dt])
        cur.execute(
            f"""
            SELECT p.user_id::text AS user_id,
                   COUNT(*)::numeric AS score,
                   MIN(p.joined_at) AS earliest_at
              FROM public.challenge_participants p
             WHERE {' AND '.join(where)}
             GROUP BY p.user_id
            """,
            params,
        )
        return [dict(r) for r in cur.fetchall()]

    if metric in ("COMPLETED_ACTIVITIES", "ACTUAL_STREAK", "PROTECTED_STREAK"):
        where = ["1=1"]
        if scope == "CHALLENGE" and cid:
            where.append("cdp.challenge_id = %s::uuid")
            params.append(cid)
        if cv_id:
            where.append("cdp.config_version_id = %s::uuid")
            params.append(cv_id)
        if start_dt is not None and end_dt is not None:
            where.append("cdp.activity_date >= %s::date AND cdp.activity_date < %s::date")
            params.extend([start_dt.date(), end_dt.date()])

        if metric == "COMPLETED_ACTIVITIES":
            cur.execute(
                f"""
                SELECT p.user_id::text AS user_id,
                       COALESCE(SUM(cdp.completed_activities), 0)::numeric AS score,
                       MIN(cdp.updated_at) AS earliest_at
                  FROM public.challenge_daily_progress cdp
                  JOIN public.challenge_participants p ON p.id = cdp.participant_id
                 WHERE {' AND '.join(where)}
                 GROUP BY p.user_id
                HAVING SUM(cdp.completed_activities) > 0
                """,
                params,
            )
            return [dict(r) for r in cur.fetchall()]

        if metric == "ACTUAL_STREAK":
            cur.execute(
                f"""
                SELECT p.user_id::text AS user_id,
                       COALESCE(MAX(cdp.longest_streak), 0)::numeric AS score,
                       MIN(cdp.updated_at) AS earliest_at
                  FROM public.challenge_daily_progress cdp
                  JOIN public.challenge_participants p ON p.id = cdp.participant_id
                 WHERE {' AND '.join(where)}
                 GROUP BY p.user_id
                HAVING MAX(cdp.longest_streak) > 0
                """,
                params,
            )
            return [dict(r) for r in cur.fetchall()]

        # PROTECTED_STREAK: longest actual streak + applied freeze/repair days
        cur.execute(
            f"""
            SELECT p.user_id::text AS user_id,
                   (
                       COALESCE(MAX(cdp.longest_streak), 0)
                       + COALESCE((
                           SELECT COUNT(*)
                             FROM public.challenge_streak_recoveries csr
                            WHERE csr.participant_id = p.id
                              AND csr.status = 'APPLIED'
                       ), 0)
                   )::numeric AS score,
                   MIN(cdp.updated_at) AS earliest_at
              FROM public.challenge_daily_progress cdp
              JOIN public.challenge_participants p ON p.id = cdp.participant_id
             WHERE {' AND '.join(where)}
             GROUP BY p.id, p.user_id
            """,
            params,
        )
        return [dict(r) for r in cur.fetchall()]

    # Activity-log backed metrics: STEPS, NUTRITION, WORKOUTS, CUSTOM_ACTIVITY
    src = lb.get("source_type") or METRIC_TO_SOURCE_TYPE.get(metric)
    where = ["cal.status = 'COMPLETED'"]
    if src:
        where.append("ca.source_type = %s")
        params.append(src)
    if scope == "CHALLENGE" and cid:
        where.append("cal.challenge_id = %s::uuid")
        params.append(cid)
    if cv_id:
        where.append("ca.config_version_id = %s::uuid")
        params.append(cv_id)
    if start_dt is not None and end_dt is not None:
        where.append("cal.event_at >= %s AND cal.event_at < %s")
        params.extend([start_dt, end_dt])

    expr = (
        "SUM((cal.completed_value / NULLIF(ca.target_value, 0)) * 100.0)"
        if norm == "PERCENT_OF_TARGET"
        else "SUM(cal.completed_value)"
    )
    cur.execute(
        f"""
        SELECT p.user_id::text AS user_id,
               COALESCE({expr}, 0)::numeric AS score,
               MIN(cal.event_at) AS earliest_at
          FROM public.challenge_activity_logs cal
          JOIN public.challenge_activities ca ON ca.id = cal.activity_id
          JOIN public.challenge_participants p ON p.id = cal.participant_id
         WHERE {' AND '.join(where)}
         GROUP BY p.user_id
        HAVING SUM(cal.completed_value) > 0
        """,
        params,
    )
    return [dict(r) for r in cur.fetchall()]


def compute_leaderboard_rankings(
    leaderboard_id: str,
    *,
    viewer_user_id: str | None = None,
    page: int = 1,
    limit: int = 50,
    nearby_window: int = 2,
    include_inactive: bool = False,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id::text AS id, code, name, description, scope,
                       challenge_id::text AS challenge_id,
                       config_version_id::text AS config_version_id,
                       metric_type, source_type, period_type, sort_order, tie_breaker,
                       normalization_policy, eligibility_rules, is_active, is_visible
                  FROM public.leaderboard_definitions
                 WHERE id = %s::uuid
                """,
                (leaderboard_id,),
            )
            lb = cur.fetchone()
            if lb is None or (not include_inactive and not lb["is_active"]):
                raise LeaderboardNotFound("Leaderboard not found")
            lb = dict(lb)

            start_dt, end_dt = _period_bounds(lb["period_type"])
            raw_rows = _fetch_raw_scores(cur, lb, start_dt, end_dt)

            # Collapse aliases into canonical user IDs
            agg_scores: dict[str, Decimal] = defaultdict(lambda: Decimal("0"))
            earliest_map: dict[str, datetime] = {}
            for r in raw_rows:
                canon = str(get_canonical_user_id(r["user_id"]))
                if lb["metric_type"] in ("ACTUAL_STREAK", "PROTECTED_STREAK"):
                    agg_scores[canon] = max(agg_scores[canon], Decimal(str(r["score"])))
                else:
                    agg_scores[canon] += Decimal(str(r["score"]))
                ts = r.get("earliest_at")
                if ts is not None and (canon not in earliest_map or ts < earliest_map[canon]):
                    earliest_map[canon] = ts

            if not agg_scores:
                return {
                    "leaderboard": lb,
                    "total_participants": 0,
                    "page": page,
                    "limit": limit,
                    "entries": [],
                    "my_entry": None,
                    "nearby": [],
                }

            user_ids = list(agg_scores.keys())
            cur.execute(
                """
                SELECT pr.id::text AS user_id, pr.full_name, pr.username, pr.avatar_url,
                       pr.is_private, pr.is_deactivated, pr.is_deleted,
                       COALESCE(ulp.is_opted_in, TRUE) AS is_opted_in,
                       COALESCE(ulp.display_mode, 'PUBLIC') AS display_mode,
                       COALESCE(uxa.total_xp, 0)::int AS total_xp,
                       COALESCE(rd.rank_level, 0)::int AS rank_order,
                       COALESCE((
                           SELECT COUNT(*)::int
                             FROM public.challenge_participants cp
                            WHERE cp.user_id = pr.id AND cp.status = 'COMPLETED'
                       ), 0) AS completed_challenges
                  FROM public.profiles pr
                  LEFT JOIN public.user_leaderboard_preferences ulp ON ulp.user_id = pr.id
                  LEFT JOIN public.user_xp_accounts uxa ON uxa.user_id = pr.id
                  LEFT JOIN public.rank_definitions rd ON rd.id = uxa.current_rank_id
                 WHERE pr.id = ANY(%s::uuid[])
                """,
                (user_ids,),
            )
            meta_map = {r["user_id"]: dict(r) for r in cur.fetchall()}

            elig = lb.get("eligibility_rules") or {}
            min_xp = elig.get("min_xp")
            min_rank_order = elig.get("min_rank_order")
            allowed_ids = {str(x) for x in elig["allowed_user_ids"]} if elig.get("allowed_user_ids") is not None else None

            candidates: list[dict[str, Any]] = []
            for uid, score in agg_scores.items():
                m = meta_map.get(uid)
                if not m:
                    continue
                if m["is_deactivated"] or m["is_deleted"] or m["is_private"]:
                    continue
                if not m["is_opted_in"] or m["display_mode"] == "HIDDEN":
                    continue
                if allowed_ids is not None and uid not in allowed_ids:
                    continue
                if min_xp is not None and m["total_xp"] < int(min_xp):
                    continue
                if min_rank_order is not None and m["rank_order"] < int(min_rank_order):
                    continue

                is_anon = m["display_mode"] == "ANONYMOUS"
                candidates.append(
                    {
                        "user_id": uid,
                        "display_name": "Anonymous Athlete" if is_anon else (m["full_name"] or m["username"] or "Athlete"),
                        "username": None if is_anon else m["username"],
                        "avatar_url": None if is_anon else m["avatar_url"],
                        "is_anonymous": is_anon,
                        "score": float(round(score, 2)),
                        "earliest_at": earliest_map.get(uid) or datetime.max.replace(tzinfo=timezone.utc),
                        "total_xp": m["total_xp"],
                        "completed_challenges": m["completed_challenges"],
                    }
                )

            reverse_score = (lb["sort_order"] or "DESC") == "DESC"
            tie_breaker = lb.get("tie_breaker") or "EARLIEST_ACHIEVED"

            def _sort_key(item: dict[str, Any]):
                s = -item["score"] if reverse_score else item["score"]
                if tie_breaker == "XP":
                    tb = -item["total_xp"]
                elif tie_breaker == "COMPLETED_CHALLENGES":
                    tb = -item["completed_challenges"]
                elif tie_breaker == "USER_ID":
                    tb = item["user_id"]
                else:
                    tb = item["earliest_at"].timestamp() if item["earliest_at"].year < 9999 else float("inf")
                return (s, tb, item["user_id"])

            candidates.sort(key=_sort_key)

            ranked: list[dict[str, Any]] = []
            prev_score = None
            current_rank = 0
            for idx, item in enumerate(candidates, start=1):
                if prev_score is None or item["score"] != prev_score:
                    current_rank = idx
                    prev_score = item["score"]
                ranked.append(
                    {
                        "rank": current_rank,
                        "position": idx,
                        "user_id": None if item["is_anonymous"] else item["user_id"],
                        "_canon_uid": item["user_id"],
                        "display_name": item["display_name"],
                        "username": item["username"],
                        "avatar_url": item["avatar_url"],
                        "is_anonymous": item["is_anonymous"],
                        "score": item["score"],
                    }
                )

            viewer_canon = str(get_canonical_user_id(viewer_user_id)) if viewer_user_id else None
            my_entry = None
            nearby: list[dict[str, Any]] = []
            if viewer_canon:
                for i, entry in enumerate(ranked):
                    if entry["_canon_uid"] == viewer_canon:
                        my_entry = {k: v for k, v in entry.items() if k != "_canon_uid"}
                        lo = max(0, i - nearby_window)
                        hi = min(len(ranked), i + nearby_window + 1)
                        nearby = [{k: v for k, v in e.items() if k != "_canon_uid"} for e in ranked[lo:hi]]
                        break

            offset = (page - 1) * limit
            page_entries = [
                {k: v for k, v in e.items() if k != "_canon_uid"}
                for e in ranked[offset : offset + limit]
            ]

            return {
                "leaderboard": lb,
                "total_participants": len(ranked),
                "page": page,
                "limit": limit,
                "entries": page_entries,
                "my_entry": my_entry,
                "nearby": nearby,
            }
    finally:
        conn.close()


def get_leaderboard_analytics(leaderboard_id: str) -> dict[str, Any]:
    res = compute_leaderboard_rankings(leaderboard_id, page=1, limit=10, include_inactive=True)
    scores = [e["score"] for e in res["entries"]]
    return {
        "leaderboard_id": leaderboard_id,
        "code": res["leaderboard"]["code"],
        "is_active": res["leaderboard"]["is_active"],
        "total_ranked_participants": res["total_participants"],
        "top_score": max(scores) if scores else 0.0,
        "top_entries": res["entries"],
    }
