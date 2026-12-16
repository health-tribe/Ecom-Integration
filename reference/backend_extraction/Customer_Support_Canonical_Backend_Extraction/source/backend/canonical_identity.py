from __future__ import annotations

import logging
from typing import Iterable

from repositories.profiles import _get_connection


logger = logging.getLogger(__name__)


def resolve_canonical_user_id(user_id: str) -> str:
    """
    Resolve an authenticated/historical HealthTribe UUID to the canonical
    application UUID.

    Backward compatible:
    if no active mapping exists, or mapping lookup is unavailable,
    return the supplied UUID unchanged.
    """
    value = str(user_id or "").strip()

    if not value:
        return value

    conn = None

    try:
        conn = _get_connection()

        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT canonical_user_id
                FROM public.user_identity_links
                WHERE auth_user_id = %s::uuid
                  AND is_active = true
                LIMIT 1
                """,
                (value,),
            )

            row = cur.fetchone()

            return str(row[0]) if row else value

    except Exception as exc:
        logger.warning(
            "Canonical identity resolution unavailable for %s: %s",
            value,
            exc,
        )
        return value

    finally:
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass



def ensure_canonical_login_identity(auth_user_id: str) -> str:
    """Provision an explicit self-mapping only for genuinely unmapped auth UUIDs.

    Existing active links win, including historical aliases. An inactive link
    blocks login; a database error never creates a new identity by fallback.
    Requires the application profile to exist before mapping creation.
    """
    from uuid import UUID

    auth_id = str(UUID(str(auth_user_id)))
    conn = None
    try:
        conn = _get_connection()
        conn.autocommit = False
        with conn.cursor() as cur:
            cur.execute("SET LOCAL statement_timeout = '10000ms'")
            # Lock a stable transaction-scoped key to serialize first login
            # for one auth principal across concurrent requests.
            cur.execute(
                "SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))",
                (auth_id,),
            )
            cur.execute(
                """SELECT canonical_user_id, is_active
                   FROM public.user_identity_links
                   WHERE auth_user_id = %s::uuid
                   FOR UPDATE""",
                (auth_id,),
            )
            row = cur.fetchone()
            if row is not None:
                if not row[1]:
                    raise CanonicalIdentityLookupError("Inactive identity")
                canonical = str(row[0])
            else:
                cur.execute(
                    "SELECT 1 FROM public.profiles WHERE id = %s::uuid",
                    (auth_id,),
                )
                if cur.fetchone() is None:
                    raise CanonicalIdentityLookupError("Application profile missing")
                cur.execute(
                    """INSERT INTO public.user_identity_links
                       (auth_user_id, canonical_user_id, identity_type, is_verified, is_active)
                       VALUES (%s::uuid, %s::uuid, 'canonical', false, true)
                       ON CONFLICT (auth_user_id) DO NOTHING""",
                    (auth_id, auth_id),
                )
                cur.execute(
                    """SELECT canonical_user_id, is_active
                       FROM public.user_identity_links
                       WHERE auth_user_id = %s::uuid""",
                    (auth_id,),
                )
                created = cur.fetchone()
                if created is None or not created[1]:
                    raise CanonicalIdentityLookupError("Identity could not be provisioned")
                canonical = str(created[0])
        conn.commit()
        return canonical
    except Exception as exc:
        if conn is not None:
            conn.rollback()
        if isinstance(exc, CanonicalIdentityLookupError):
            raise
        logger.error("Canonical provisioning failure: %s", type(exc).__name__)
        raise CanonicalIdentityLookupError("Canonical provisioning unavailable") from exc
    finally:
        if conn is not None:
            conn.close()

def get_linked_user_ids(user_id: str) -> list[str]:
    """
    Return all active UUID aliases belonging to the same canonical user.

    The canonical UUID is always included.

    If identity mapping is unavailable, safely return only the supplied /
    resolved UUID so existing application behaviour continues unchanged.
    """
    original_user_id = str(user_id or "").strip()

    if not original_user_id:
        return []

    canonical_user_id = resolve_canonical_user_id(
        original_user_id
    )

    if not canonical_user_id:
        return []

    conn = None

    try:
        conn = _get_connection()

        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT auth_user_id
                FROM public.user_identity_links
                WHERE canonical_user_id = %s::uuid
                  AND is_active = true
                ORDER BY
                    CASE
                        WHEN auth_user_id = canonical_user_id THEN 0
                        ELSE 1
                    END,
                    created_at,
                    auth_user_id
                """,
                (canonical_user_id,),
            )

            linked = [
                str(row[0])
                for row in cur.fetchall()
            ]

    except Exception as exc:
        logger.warning(
            "Linked identity lookup unavailable for %s: %s",
            canonical_user_id,
            exc,
        )
        linked = []

    finally:
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass

    result: list[str] = []

    for candidate in [
        canonical_user_id,
        original_user_id,
        *linked,
    ]:
        if candidate and candidate not in result:
            result.append(candidate)

    return result


def get_linked_user_ids_map(canonical_ids: Iterable[str]) -> dict[str, set[str]]:
    """Batch-load canonical + active/historical auth_user_ids for many profiles (1 SQL query)."""
    cleaned = [str(uid).strip() for uid in canonical_ids if str(uid or "").strip()]
    out: dict[str, set[str]] = {uid: {uid} for uid in cleaned}
    if not cleaned:
        return out
    conn = None
    try:
        conn = _get_connection()
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT canonical_user_id::text, auth_user_id::text
                FROM public.user_identity_links
                WHERE canonical_user_id = ANY(%s::uuid[])
                """,
                (cleaned,),
            )
            for canonical_id, auth_id in cur.fetchall():
                if canonical_id and auth_id:
                    out.setdefault(canonical_id, {canonical_id}).add(auth_id)
    except Exception as exc:
        logger.warning("Batch linked identity lookup unavailable: %s", exc)
    finally:
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass
    return out


def normalize_identity_identifier(
    identity_type: str,
    identifier: str,
) -> str:
    kind = str(identity_type or "").strip().lower()
    value = str(identifier or "").strip()

    if kind == "email":
        return value.lower()

    if kind == "mobile":
        digits = "".join(ch for ch in value if ch.isdigit())

        if len(digits) == 12 and digits.startswith("91"):
            digits = digits[-10:]

        if len(digits) != 10:
            raise ValueError(
                "mobile identity must contain a 10-digit Indian number"
            )

        return f"+91{digits}"

    return value


def link_verified_identity(
    *,
    current_user_id: str,
    auth_user_id: str,
    identity_type: str,
    normalized_identifier: str,
) -> str:
    """
    Attach a verified authentication UUID to the currently authenticated
    canonical application identity.

    The current user's canonical UUID always survives. Historical business
    rows are not rewritten; their UUIDs remain aliases of the surviving
    canonical UUID.
    """
    current_user_id = str(current_user_id or "").strip()
    auth_user_id = str(auth_user_id or "").strip()
    identity_type = str(identity_type or "").strip().lower()
    normalized_identifier = normalize_identity_identifier(
        identity_type,
        normalized_identifier,
    )

    if not current_user_id or not auth_user_id:
        raise ValueError("current_user_id and auth_user_id are required")

    if identity_type not in {"email", "mobile"}:
        raise ValueError("identity_type must be email or mobile")

    conn = _get_connection()

    try:
        with conn.cursor() as cur:
            # Lock and resolve the current user's canonical identity.
            cur.execute(
                """
                SELECT canonical_user_id
                FROM public.user_identity_links
                WHERE auth_user_id = %s::uuid
                  AND is_active = true
                FOR UPDATE
                """,
                (current_user_id,),
            )

            row = cur.fetchone()
            canonical_user_id = (
                str(row[0])
                if row
                else current_user_id
            )

            # The surviving canonical UUID must refer to a real profile.
            cur.execute(
                """
                SELECT 1
                FROM public.profiles
                WHERE id = %s::uuid
                LIMIT 1
                """,
                (canonical_user_id,),
            )

            if not cur.fetchone():
                raise ValueError(
                    f"canonical profile does not exist: "
                    f"{canonical_user_id}"
                )

            # Lock target auth identity if it is already mapped.
            cur.execute(
                """
                SELECT canonical_user_id
                FROM public.user_identity_links
                WHERE auth_user_id = %s::uuid
                  AND is_active = true
                FOR UPDATE
                """,
                (auth_user_id,),
            )

            target_row = cur.fetchone()

            absorbed_canonical_ids = set()

            if target_row:
                target_canonical = str(target_row[0])

                if target_canonical != canonical_user_id:
                    absorbed_canonical_ids.add(target_canonical)

            # Also protect against the same verified identifier already being
            # attached through a different historical auth UUID.
            cur.execute(
                """
                SELECT auth_user_id, canonical_user_id
                FROM public.user_identity_links
                WHERE identity_type = %s
                  AND normalized_identifier = %s
                  AND is_verified = true
                  AND is_active = true
                FOR UPDATE
                """,
                (
                    identity_type,
                    normalized_identifier,
                ),
            )

            identifier_rows = cur.fetchall()

            for existing_auth_id, existing_canonical_id in identifier_rows:
                existing_canonical_id = str(existing_canonical_id)

                if existing_canonical_id != canonical_user_id:
                    absorbed_canonical_ids.add(
                        existing_canonical_id
                    )

            # Current authenticated canonical identity wins.
            for absorbed_id in absorbed_canonical_ids:
                cur.execute(
                    """
                    UPDATE public.user_identity_links
                    SET canonical_user_id = %s::uuid,
                        updated_at = NOW()
                    WHERE canonical_user_id = %s::uuid
                    """,
                    (
                        canonical_user_id,
                        absorbed_id,
                    ),
                )

            # Ensure the canonical UUID itself is represented.
            cur.execute(
                """
                INSERT INTO public.user_identity_links (
                    auth_user_id,
                    canonical_user_id,
                    identity_type,
                    normalized_identifier,
                    is_verified,
                    is_active
                )
                VALUES (
                    %s::uuid,
                    %s::uuid,
                    'canonical',
                    NULL,
                    true,
                    true
                )
                ON CONFLICT (auth_user_id) DO NOTHING
                """,
                (
                    canonical_user_id,
                    canonical_user_id,
                ),
            )

            # If another auth UUID already owns this normalized identifier,
            # keep the identifier on that existing row. The newly verified
            # auth UUID is still attached to the same canonical identity.
            identifier_auth_ids = {
                str(row[0])
                for row in identifier_rows
            }

            identifier_for_target = (
                normalized_identifier
                if not identifier_auth_ids
                or auth_user_id in identifier_auth_ids
                else None
            )

            cur.execute(
                """
                INSERT INTO public.user_identity_links (
                    auth_user_id,
                    canonical_user_id,
                    identity_type,
                    normalized_identifier,
                    is_verified,
                    is_active
                )
                VALUES (
                    %s::uuid,
                    %s::uuid,
                    %s,
                    %s,
                    true,
                    true
                )
                ON CONFLICT (auth_user_id)
                DO UPDATE SET
                    canonical_user_id =
                        EXCLUDED.canonical_user_id,
                    identity_type =
                        EXCLUDED.identity_type,
                    normalized_identifier =
                        COALESCE(
                            EXCLUDED.normalized_identifier,
                            public.user_identity_links.normalized_identifier
                        ),
                    is_verified = true,
                    is_active = true,
                    updated_at = NOW()
                """,
                (
                    auth_user_id,
                    canonical_user_id,
                    identity_type,
                    identifier_for_target,
                ),
            )

        conn.commit()
        return canonical_user_id

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()



def resolve_many_to_canonical(
    user_ids: Iterable[str],
) -> dict[str, str]:
    """
    Convenience helper for batch-oriented code.
    """
    return {
        str(user_id): resolve_canonical_user_id(
            str(user_id)
        )
        for user_id in user_ids
        if user_id
    }


class CanonicalIdentityLookupError(RuntimeError):
    """Identity lookup failed; never interpret aliases as unique identities."""


def resolve_many_to_canonical_strict(user_ids: Iterable[str]) -> dict[str, str]:
    """Return UUID-to-canonical map in one DB query; fail on lookup errors."""
    from uuid import UUID

    keys = list(dict.fromkeys(str(v).strip() for v in user_ids if v))
    if not keys:
        return {}
    # Validate before entering DB: malformed identifiers are caller errors.
    for key in keys:
        UUID(key)
    conn = None
    try:
        conn = _get_connection()
        with conn.cursor() as cur:
            cur.execute(
                """SELECT auth_user_id, canonical_user_id
                   FROM public.user_identity_links
                   WHERE auth_user_id = ANY(%s::uuid[])
                     AND is_active = true""",
                (keys,),
            )
            mappings = cur.fetchall()
        result = {str(alias): str(canonical) for alias, canonical in mappings}
        # A verified session must never treat a missing or inactive identity
        # as a new logical user. Account provisioning is a separate operation.
        missing = set(keys).difference(result)
        if missing:
            raise CanonicalIdentityLookupError("Canonical mapping missing or inactive")
        return {key: result[key] for key in keys}
    except Exception as exc:
        logger.error("Strict canonical lookup unavailable: %s", type(exc).__name__)
        raise CanonicalIdentityLookupError("Canonical identity lookup unavailable") from exc
    finally:
        if conn is not None:
            conn.close()
