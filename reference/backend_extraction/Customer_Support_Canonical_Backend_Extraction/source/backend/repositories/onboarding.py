"""PostgreSQL storage for the 11-input onboarding flow."""

from contextlib import closing
from datetime import datetime, timezone

from psycopg2 import sql
from psycopg2.extras import RealDictCursor
from pydantic import ValidationError

from core.database import get_connection
from schemas.onboarding import (
    ALL_FIELDS,
    CATEGORY_MODELS,
    FIELD_CATEGORY,
    QUESTIONNAIRE_VERSION,
    REQUIRED_FIELDS,
    OnboardingUpdate,
)


PROFILE_FIELDS = {
    "gen": "gender",
    "wt": "weight_kg",
    "ht": "height_cm",
    "fit_goal": "fitness_goal",
}


class OnboardingError(Exception):
    def __init__(
        self,
        code,
        message,
        fields=None,
        status_code=422,
    ):
        super().__init__(message)
        self.code = code
        self.message = message
        self.fields = fields or []
        self.status_code = status_code


def _configure(cur):
    cur.execute("SET LOCAL lock_timeout = '5s'")
    cur.execute("SET LOCAL statement_timeout = '15s'")


def _is_missing(value):
    if value is None:
        return True

    if isinstance(value, str):
        return not value.strip()

    if isinstance(value, list):
        return not value

    # False is an explicit answer.
    return False


def _evaluate(data):
    """Check saved answers against the current questionnaire."""

    missing = []
    invalid = []

    for field in REQUIRED_FIELDS:
        category = FIELD_CATEGORY[field]
        value = data[category][field]

        if _is_missing(value):
            missing.append(field)
            continue

        model = CATEGORY_MODELS[category]

        try:
            model.model_validate({field: value})
        except ValidationError:
            invalid.append(field)

    return missing, invalid


def _read(cur, user_id):
    selections = []

    for field in ALL_FIELDS:
        table_alias = "p" if field in PROFILE_FIELDS else "o"
        column = PROFILE_FIELDS.get(field, field)

        selections.append(
            sql.SQL("{}.{} AS {}").format(
                sql.Identifier(table_alias),
                sql.Identifier(column),
                sql.Identifier(field),
            )
        )

    query = sql.SQL("""
        SELECT
            {fields},
            o.ver,
            o.done_at,
            o.c_at,
            o.u_at
        FROM public.profiles p
        LEFT JOIN public.user_onboarding o
            ON o.user_id = p.id
        WHERE p.id = %s
          AND p.is_deleted = false
          AND p.is_deactivated = false
    """).format(
        fields=sql.SQL(", ").join(selections)
    )

    cur.execute(query, (user_id,))
    row = cur.fetchone()

    if row is None:
        raise OnboardingError(
            "ONBOARDING_PROFILE_NOT_FOUND",
            "Active profile not found",
            status_code=404,
        )

    data = {
        category: {
            field: row[field]
            for field in model.model_fields
        }
        for category, model in CATEGORY_MODELS.items()
    }

    missing, invalid = _evaluate(data)
    remaining = [
        field
        for field in ALL_FIELDS
        if field in missing or field in invalid
    ]

    completed = (
        row["ver"] == QUESTIONNAIRE_VERSION
        and row["done_at"] is not None
        and not remaining
    )

    return {
        "data": data,
        "progress": {
            "ver": QUESTIONNAIRE_VERSION,
            "answered_count": (
                len(REQUIRED_FIELDS) - len(remaining)
            ),
            "total_count": len(REQUIRED_FIELDS),
            "optional_fields": ["hlth_data"],
            "missing_fields": missing,
            "invalid_fields": invalid,
            "remaining_fields": remaining,
            "completed": completed,
            # Old questionnaire timestamps do not establish
            # completion for the new 11-input flow.
            "done_at": row["done_at"] if completed else None,
            "c_at": row["c_at"],
            "u_at": row["u_at"],
        },
    }


def get_onboarding(user_id):
    with closing(get_connection()) as conn:
        with conn:
            with conn.cursor(
                cursor_factory=RealDictCursor
            ) as cur:
                _configure(cur)
                result = _read(cur, user_id)

    return result


def _write(user_id, body, *, complete):
    if body is not None and not isinstance(
        body, OnboardingUpdate
    ):
        raise TypeError(
            "body must be a validated OnboardingUpdate"
        )

    if body is None and not complete:
        raise ValueError("An update body is required")

    submitted = (
        body.model_dump(exclude_unset=True)
        if body is not None
        else {}
    )

    flat = {
        field: value
        for answers in submitted.values()
        for field, value in answers.items()
    }

    profile_updates = {
        PROFILE_FIELDS[field]: value
        for field, value in flat.items()
        if field in PROFILE_FIELDS
    }

    onboarding_updates = {
        field: value
        for field, value in flat.items()
        if field not in PROFILE_FIELDS
    }

    with closing(get_connection()) as conn:
        with conn:
            with conn.cursor(
                cursor_factory=RealDictCursor
            ) as cur:
                _configure(cur)

                # Serialize onboarding writes for this user.
                cur.execute(
                    """
                    SELECT id
                    FROM public.profiles
                    WHERE id = %s
                      AND is_deleted = false
                      AND is_deactivated = false
                    FOR UPDATE
                    """,
                    (user_id,),
                )

                if cur.fetchone() is None:
                    raise OnboardingError(
                        "ONBOARDING_PROFILE_NOT_FOUND",
                        "Active profile not found",
                        status_code=404,
                    )

                current = _read(cur, user_id)

                merged = {
                    category: dict(answers)
                    for category, answers
                    in current["data"].items()
                }

                for field, value in flat.items():
                    category = FIELD_CATEGORY[field]
                    merged[category][field] = value

                missing, invalid = _evaluate(merged)

                remaining = [
                    field
                    for field in ALL_FIELDS
                    if field in missing or field in invalid
                ]

                if complete and remaining:
                    raise OnboardingError(
                        "ONBOARDING_INCOMPLETE",
                        "Provide valid answers for all 10 inputs",
                        fields=remaining,
                        status_code=409,
                    )

                # Preserve completion only while all answers
                # remain valid under the current version.
                done_at = None

                if (
                    current["progress"]["completed"]
                    and not remaining
                ):
                    done_at = current["progress"]["done_at"]

                if complete and done_at is None:
                    done_at = datetime.now(timezone.utc)

                if profile_updates:
                    assignments = sql.SQL(", ").join(
                        sql.SQL("{} = %s").format(
                            sql.Identifier(column)
                        )
                        for column in profile_updates
                    )

                    query = sql.SQL("""
                        UPDATE public.profiles
                        SET {assignments}
                        WHERE id = %s
                    """).format(
                        assignments=assignments
                    )

                    cur.execute(
                        query,
                        list(profile_updates.values())
                        + [user_id],
                    )

                onboarding_updates.update({
                    "ver": QUESTIONNAIRE_VERSION,
                    # Skips do not satisfy this required flow.
                    "skipped": [],
                    "done_at": done_at,
                })

                columns = [
                    "user_id",
                    *onboarding_updates,
                ]

                values = [
                    user_id,
                    *onboarding_updates.values(),
                ]

                assignments = [
                    sql.SQL("{0} = EXCLUDED.{0}").format(
                        sql.Identifier(column)
                    )
                    for column in onboarding_updates
                ]
                assignments.append(
                    sql.SQL("u_at = now()")
                )

                query = sql.SQL("""
                    INSERT INTO public.user_onboarding (
                        {columns}
                    )
                    VALUES ({placeholders})
                    ON CONFLICT (user_id)
                    DO UPDATE SET {assignments}
                """).format(
                    columns=sql.SQL(", ").join(
                        sql.Identifier(column)
                        for column in columns
                    ),
                    placeholders=sql.SQL(", ").join(
                        sql.Placeholder()
                        for _ in columns
                    ),
                    assignments=sql.SQL(", ").join(
                        assignments
                    ),
                )

                cur.execute(query, values)
                result = _read(cur, user_id)

        # Transaction committed before returning.

    return result


def save_onboarding(user_id, body):
    return _write(
        user_id,
        body,
        complete=False,
    )


def complete_onboarding(user_id, body=None):
    return _write(
        user_id,
        body,
        complete=True,
    )