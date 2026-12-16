"""PostgreSQL repository for Admin Discovery Filtering (Phase 2).

Pure database/domain layer: never imports FastAPI routers or controllers.
"""
from __future__ import annotations

from datetime import datetime
import json
from typing import Any, Optional
from uuid import UUID

import psycopg2
from psycopg2.extras import RealDictCursor

from canonical_identity import CanonicalIdentityLookupError, resolve_many_to_canonical_strict
from repositories.profiles import _get_connection
from schemas.discovery import validate_rules_json, validate_sort_config


class DiscoveryError(Exception):
    def __init__(self, code: str, message: str, status_code: int = 400):
        super().__init__(message)
        self.code = code
        self.message = message
        self.status_code = status_code


class DiscoveryFilterNotFound(DiscoveryError):
    def __init__(self, message: str = "Discovery filter not found"):
        super().__init__("DISCOVERY_FILTER_NOT_FOUND", message, 404)


class DiscoveryItemNotFound(DiscoveryError):
    def __init__(self, message: str = "Discovery filter item not found"):
        super().__init__("DISCOVERY_ITEM_NOT_FOUND", message, 404)


class DiscoveryConflict(DiscoveryError):
    def __init__(self, message: str, code: str = "DISCOVERY_CONFLICT"):
        super().__init__(code, message, 409)


class DiscoveryValidationError(DiscoveryError):
    def __init__(self, message: str, status_code: int = 422):
        super().__init__("DISCOVERY_VALIDATION_ERROR", message, status_code)


class DiscoveryRuntimeNotReady(DiscoveryError):
    def __init__(self):
        super().__init__(
            "DISCOVERY_RUNTIME_NOT_READY",
            "Discovery runtime and user-facing APIs are not ready yet; filters cannot be activated.",
            409,
        )


_FILTER_AUDIT_FIELDS = (
    "name",
    "description",
    "content_type",
    "selection_mode",
    "rules_json",
    "sort_config",
    "display_order",
    "is_active",
    "version",
    "deleted_at",
)

_FORBIDDEN_PII_KEYS = frozenset({"email", "mobile_no", "phone", "full_name", "ip_address", "user_agent"})


def _serialize(row: Optional[dict]) -> Optional[dict]:
    if row is None:
        return None
    out: dict[str, Any] = {}
    for k, v in row.items():
        if isinstance(v, UUID):
            out[k] = str(v)
        elif isinstance(v, datetime):
            out[k] = v.isoformat()
        else:
            out[k] = v
    return out


def _filter_snapshot(row: dict[str, Any]) -> dict[str, Any]:
    snap: dict[str, Any] = {}
    for k in _FILTER_AUDIT_FIELDS:
        v = row.get(k)
        snap[k] = v.isoformat() if isinstance(v, datetime) else v
    return snap


def _item_snapshot(row: dict[str, Any]) -> dict[str, Any]:
    return {
        "item_id": str(row["id"]),
        "entity_type": row["entity_type"],
        "entity_id": str(row["entity_id"]),
        "item_action": row["item_action"],
        "pin_order": row["pin_order"],
    }


def _configure_tx(cur) -> None:
    cur.execute("SET LOCAL lock_timeout = '5s'")
    cur.execute("SET LOCAL statement_timeout = '15s'")


def _write_audit(
    cur,
    *,
    filter_id: str,
    actor_id: str,
    action: str,
    old_values: Optional[dict[str, Any]],
    new_values: Optional[dict[str, Any]],
) -> None:
    for payload in (old_values, new_values):
        if payload and (_FORBIDDEN_PII_KEYS & set(payload)):
            raise ValueError("Audit payload contains prohibited PII fields")
    cur.execute(
        """
        INSERT INTO public.discovery_filter_audit_log
            (filter_id, actor_user_id, action, old_values, new_values)
        VALUES (%s::uuid, %s::uuid, %s, %s::jsonb, %s::jsonb)
        """,
        (
            filter_id,
            actor_id,
            action,
            json.dumps(old_values) if old_values is not None else None,
            json.dumps(new_values) if new_values is not None else None,
        ),
    )


def _lock_filter(cur, filter_id: str, expected_version: Optional[int] = None) -> dict[str, Any]:
    cur.execute(
        """
        SELECT *
        FROM public.discovery_filters
        WHERE id = %s::uuid
        FOR UPDATE
        """,
        (filter_id,),
    )
    row = cur.fetchone()
    if row is None or row["deleted_at"] is not None:
        raise DiscoveryFilterNotFound()
    if expected_version is not None and int(row["version"]) != expected_version:
        raise DiscoveryConflict(
            f"Stale filter version: expected {expected_version}, current {row['version']}",
            code="DISCOVERY_VERSION_CONFLICT",
        )
    return dict(row)


def _bump_filter_version(cur, filter_id: str, actor_id: str) -> dict[str, Any]:
    cur.execute(
        """
        UPDATE public.discovery_filters
        SET version = version + 1,
            updated_by = %s::uuid,
            updated_at = NOW()
        WHERE id = %s::uuid
        RETURNING *
        """,
        (actor_id, filter_id),
    )
    return dict(cur.fetchone())


def _resolve_target_entity(cur, entity_type: str, entity_id: str, item_action: str) -> str:
    """Validate target exists and is eligible for INCLUDE/PIN; return canonical entity_id."""
    if entity_type == "PROFILE":
        try:
            canonical = resolve_many_to_canonical_strict([entity_id])[entity_id]
        except CanonicalIdentityLookupError as exc:
            raise DiscoveryValidationError(
                "Target profile has no active canonical identity mapping",
                status_code=422,
            ) from exc

        cur.execute(
            """
            SELECT p.id::text AS id, p.is_deleted, p.is_deactivated,
                   COALESCE(al.status::text, 'active') AS lifecycle_status
            FROM public.profiles p
            LEFT JOIN public.account_lifecycle al ON al.user_id = p.id
            WHERE p.id = %s::uuid
            LIMIT 1
            """,
            (canonical,),
        )
        prof = cur.fetchone()
        if prof is None:
            raise DiscoveryValidationError("Target profile does not exist", status_code=404)
        if item_action in ("INCLUDE", "PIN") and (
            prof["is_deleted"] or prof["is_deactivated"] or prof["lifecycle_status"] != "active"
        ):
            raise DiscoveryValidationError("Deleted or deactivated profiles cannot be included or pinned", status_code=422)
        return str(prof["id"])

    if entity_type == "STORY":
        cur.execute(
            """
            SELECT s.id::text AS id, s.deleted_at, s.expires_at,
                   uil.canonical_user_id::text AS canonical_owner_id,
                   uil.is_active AS identity_active,
                   p.is_deleted AS owner_deleted, p.is_deactivated AS owner_deactivated,
                   COALESCE(al.status::text, 'active') AS owner_lifecycle
            FROM public.stories s
            LEFT JOIN public.user_identity_links uil ON uil.auth_user_id = s.user_id
            LEFT JOIN public.profiles p ON p.id = uil.canonical_user_id
            LEFT JOIN public.account_lifecycle al ON al.user_id = p.id
            WHERE s.id = %s::uuid
            LIMIT 1
            """,
            (entity_id,),
        )
        story = cur.fetchone()
        if story is None:
            raise DiscoveryValidationError("Target story does not exist", status_code=404)
        if item_action in ("INCLUDE", "PIN"):
            if story["deleted_at"] is not None:
                raise DiscoveryValidationError("Deleted stories cannot be included or pinned", status_code=422)
            cur.execute("SELECT (%s IS NOT NULL AND %s <= NOW()) AS is_expired", (story["expires_at"], story["expires_at"]))
            if cur.fetchone()["is_expired"]:
                raise DiscoveryValidationError("Expired stories cannot be included or pinned", status_code=422)
            if not story["canonical_owner_id"] or not story["identity_active"]:
                raise DiscoveryValidationError("Story owner has no active canonical identity mapping", status_code=422)
            if story["owner_deleted"] or story["owner_deactivated"] or story["owner_lifecycle"] != "active":
                raise DiscoveryValidationError("Stories from unavailable accounts cannot be included or pinned", status_code=422)
            cur.execute(
                """
                SELECT 1 FROM public.moderation_content_state
                WHERE target_type = 'STORY' AND target_id = %s::uuid
                  AND state IN ('SOFT_HIDDEN', 'BLOCKED')
                LIMIT 1
                """,
                (entity_id,),
            )
            if cur.fetchone() is not None:
                raise DiscoveryValidationError("Moderated stories cannot be included or pinned", status_code=422)
        return str(story["id"])

    # CHALLENGE
    cur.execute(
        """
        SELECT c.id::text AS id, c.challenge_kind, c.status, c.published_at,
               c.withdrawn_at, c.end_at, cv.status AS config_status,
               cv.published_at AS config_published_at
        FROM public.challenges c
        LEFT JOIN LATERAL (
            SELECT status, published_at
            FROM public.challenge_config_versions
            WHERE challenge_id = c.id AND status = 'PUBLISHED' AND published_at IS NOT NULL
            ORDER BY version_number DESC
            LIMIT 1
        ) cv ON TRUE
        WHERE c.id = %s::uuid
        LIMIT 1
        """,
        (entity_id,),
    )
    ch = cur.fetchone()
    if ch is None:
        raise DiscoveryValidationError("Target challenge does not exist", status_code=404)
    if item_action in ("INCLUDE", "PIN"):
        cur.execute("SELECT (%s IS NOT NULL AND %s <= NOW()) AS is_ended", (ch["end_at"], ch["end_at"]))
        is_ended = cur.fetchone()["is_ended"]
        eligible = (
            ch["challenge_kind"] == "OFFICIAL"
            and ch["status"] == "ONGOING"
            and ch["published_at"] is not None
            and ch["withdrawn_at"] is None
            and ch["config_status"] == "PUBLISHED"
            and ch["config_published_at"] is not None
            and not is_ended
        )
        if not eligible:
            raise DiscoveryValidationError(
                "Only active, published OFFICIAL challenges can be included or pinned",
                status_code=422,
            )
    return str(ch["id"])


def _handle_integrity_error(exc: psycopg2.IntegrityError) -> None:
    msg = str(exc)
    if "uq_discovery_filters_active_name" in msg:
        raise DiscoveryConflict("A discovery filter with this name already exists", code="DISCOVERY_DUPLICATE_NAME") from exc
    if "uq_discovery_filter_items_filter_entity" in msg:
        raise DiscoveryConflict("This entity is already mapped in the filter", code="DISCOVERY_DUPLICATE_ITEM") from exc
    if "uq_discovery_filter_items_pin_order" in msg:
        raise DiscoveryConflict("This pin_order is already assigned in the filter", code="DISCOVERY_DUPLICATE_PIN_ORDER") from exc
    raise DiscoveryValidationError(f"Database constraint violation: {exc.pgerror or msg}", status_code=422) from exc


def create_filter(actor_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _configure_tx(cur)
                cur.execute("SELECT pg_advisory_xact_lock(hashtext('discovery_filters_set'))")
                cur.execute(
                    """
                    INSERT INTO public.discovery_filters
                        (name, description, content_type, selection_mode,
                         rules_json, sort_config, display_order, is_active,
                         created_by, updated_by)
                    VALUES (%s, %s, %s, %s, %s::jsonb, %s::jsonb, %s, FALSE, %s::uuid, %s::uuid)
                    RETURNING *
                    """,
                    (
                        payload["name"],
                        payload.get("description"),
                        payload["content_type"],
                        payload["selection_mode"],
                        json.dumps(payload.get("rules_json", {})),
                        json.dumps(payload.get("sort_config", {})),
                        payload.get("display_order", 0),
                        actor_id,
                        actor_id,
                    ),
                )
                row = dict(cur.fetchone())
                _write_audit(
                    cur,
                    filter_id=str(row["id"]),
                    actor_id=actor_id,
                    action="CREATE",
                    old_values=None,
                    new_values=_filter_snapshot(row),
                )
                return _serialize(row)
    except psycopg2.IntegrityError as exc:
        _handle_integrity_error(exc)
    finally:
        conn.close()


def list_filters(*, include_deleted: bool = False) -> list[dict[str, Any]]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            where = "" if include_deleted else "WHERE deleted_at IS NULL"
            cur.execute(
                f"""
                SELECT *
                FROM public.discovery_filters
                {where}
                ORDER BY display_order ASC, id ASC
                """
            )
            return [_serialize(dict(r)) for r in cur.fetchall()]
    finally:
        conn.close()


def list_active_filters() -> list[dict[str, Any]]:
    """Return active, non-deleted discovery filter tab metadata in deterministic order."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id, name, description, content_type, display_order
                FROM public.discovery_filters
                WHERE is_active = TRUE
                  AND deleted_at IS NULL
                ORDER BY display_order ASC, id ASC
                """
            )
            return [_serialize(dict(r)) for r in cur.fetchall()]
    finally:
        conn.close()


def get_active_filter_for_evaluation(filter_id: str) -> dict[str, Any]:
    """Load an active, non-deleted filter configuration; 404 if missing/inactive/deleted."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id, name, description, content_type, selection_mode,
                       rules_json, sort_config, display_order, version
                FROM public.discovery_filters
                WHERE id = %s::uuid
                  AND is_active = TRUE
                  AND deleted_at IS NULL
                LIMIT 1
                """,
                (filter_id,),
            )
            row = cur.fetchone()
            if row is None:
                raise DiscoveryFilterNotFound()
            return _serialize(dict(row))
    finally:
        conn.close()


def get_filter(filter_id: str, *, include_deleted: bool = False) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("SELECT * FROM public.discovery_filters WHERE id = %s::uuid LIMIT 1", (filter_id,))
            row = cur.fetchone()
            if row is None or (not include_deleted and row["deleted_at"] is not None):
                raise DiscoveryFilterNotFound()
            return _serialize(dict(row))
    finally:
        conn.close()


def update_filter(filter_id: str, actor_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    expected_version = payload["expected_version"]
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _configure_tx(cur)
                current = _lock_filter(cur, filter_id, expected_version)
                old_snap = _filter_snapshot(current)

                new_content_type = payload.get("content_type", current["content_type"])
                new_mode = payload.get("selection_mode", current["selection_mode"])
                new_rules = payload.get("rules_json", current["rules_json"])
                new_sort = payload.get("sort_config", current["sort_config"])

                if new_content_type != current["content_type"]:
                    cur.execute("SELECT 1 FROM public.discovery_filter_items WHERE filter_id = %s::uuid LIMIT 1", (filter_id,))
                    if cur.fetchone() is not None:
                        raise DiscoveryConflict(
                            "Cannot change content_type while mapped items exist",
                            code="DISCOVERY_CONTENT_TYPE_LOCKED",
                        )

                if new_mode == "AUTOMATIC" and new_mode != current["selection_mode"]:
                    cur.execute(
                        """
                        SELECT 1 FROM public.discovery_filter_items
                        WHERE filter_id = %s::uuid AND item_action IN ('INCLUDE', 'PIN')
                        LIMIT 1
                        """,
                        (filter_id,),
                    )
                    if cur.fetchone() is not None:
                        raise DiscoveryConflict(
                            "Cannot switch to AUTOMATIC while INCLUDE or PIN items exist",
                            code="DISCOVERY_SELECTION_MODE_INCOMPATIBLE",
                        )

                try:
                    validate_rules_json(new_rules, new_content_type, new_mode)
                    validate_sort_config(new_sort, new_content_type)
                except ValueError as exc:
                    raise DiscoveryValidationError(str(exc), status_code=422) from exc

                cur.execute(
                    """
                    UPDATE public.discovery_filters
                    SET name = %s,
                        description = %s,
                        content_type = %s,
                        selection_mode = %s,
                        rules_json = %s::jsonb,
                        sort_config = %s::jsonb,
                        display_order = %s,
                        version = version + 1,
                        updated_by = %s::uuid,
                        updated_at = NOW()
                    WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (
                        payload.get("name", current["name"]),
                        payload["description"] if "description" in payload else current["description"],
                        new_content_type,
                        new_mode,
                        json.dumps(new_rules),
                        json.dumps(new_sort),
                        payload.get("display_order", current["display_order"]),
                        actor_id,
                        filter_id,
                    ),
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    filter_id=filter_id,
                    actor_id=actor_id,
                    action="UPDATE",
                    old_values=old_snap,
                    new_values=_filter_snapshot(updated),
                )
                return _serialize(updated)
    except psycopg2.IntegrityError as exc:
        _handle_integrity_error(exc)
    finally:
        conn.close()


def soft_delete_filter(filter_id: str, actor_id: str, expected_version: int) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _configure_tx(cur)
                current = _lock_filter(cur, filter_id, expected_version)
                old_snap = _filter_snapshot(current)
                cur.execute(
                    """
                    UPDATE public.discovery_filters
                    SET is_active = FALSE,
                        deleted_at = NOW(),
                        deleted_by = %s::uuid,
                        updated_by = %s::uuid,
                        updated_at = NOW(),
                        version = version + 1
                    WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (actor_id, actor_id, filter_id),
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    filter_id=filter_id,
                    actor_id=actor_id,
                    action="SOFT_DELETE",
                    old_values=old_snap,
                    new_values=_filter_snapshot(updated),
                )
                return _serialize(updated)
    finally:
        conn.close()


def activate_filter(filter_id: str, actor_id: str, expected_version: int, *, runtime_ready: bool) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _configure_tx(cur)
                current = _lock_filter(cur, filter_id, expected_version)
                if not runtime_ready:
                    raise DiscoveryRuntimeNotReady()
                old_snap = _filter_snapshot(current)
                cur.execute(
                    """
                    UPDATE public.discovery_filters
                    SET is_active = TRUE,
                        updated_by = %s::uuid,
                        updated_at = NOW(),
                        version = version + 1
                    WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (actor_id, filter_id),
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    filter_id=filter_id,
                    actor_id=actor_id,
                    action="ACTIVATE",
                    old_values=old_snap,
                    new_values=_filter_snapshot(updated),
                )
                return _serialize(updated)
    finally:
        conn.close()


def deactivate_filter(filter_id: str, actor_id: str, expected_version: int) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _configure_tx(cur)
                current = _lock_filter(cur, filter_id, expected_version)
                old_snap = _filter_snapshot(current)
                cur.execute(
                    """
                    UPDATE public.discovery_filters
                    SET is_active = FALSE,
                        updated_by = %s::uuid,
                        updated_at = NOW(),
                        version = version + 1
                    WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (actor_id, filter_id),
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    filter_id=filter_id,
                    actor_id=actor_id,
                    action="DEACTIVATE",
                    old_values=old_snap,
                    new_values=_filter_snapshot(updated),
                )
                return _serialize(updated)
    finally:
        conn.close()


def reorder_filters(actor_id: str, ordered_items: list[dict[str, Any]]) -> list[dict[str, Any]]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _configure_tx(cur)
                cur.execute("SELECT pg_advisory_xact_lock(hashtext('discovery_filters_set'))")
                # Lock all non-deleted rows in ascending UUID order to avoid deadlocks.
                cur.execute(
                    """
                    SELECT *
                    FROM public.discovery_filters
                    WHERE deleted_at IS NULL
                    ORDER BY id ASC
                    FOR UPDATE
                    """
                )
                current_rows = {str(r["id"]): dict(r) for r in cur.fetchall()}
                submitted_ids = [str(item["filter_id"]) for item in ordered_items]

                if set(submitted_ids) != set(current_rows):
                    raise DiscoveryConflict(
                        "Reorder payload must include all active and inactive non-deleted filters exactly once",
                        code="DISCOVERY_REORDER_STALE_SET",
                    )

                for item in ordered_items:
                    fid = str(item["filter_id"])
                    if int(current_rows[fid]["version"]) != int(item["expected_version"]):
                        raise DiscoveryConflict(
                            f"Stale version for filter {fid}: expected {item['expected_version']}, current {current_rows[fid]['version']}",
                            code="DISCOVERY_VERSION_CONFLICT",
                        )

                for new_order, item in enumerate(ordered_items):
                    fid = str(item["filter_id"])
                    old_row = current_rows[fid]
                    cur.execute(
                        """
                        UPDATE public.discovery_filters
                        SET display_order = %s,
                            version = version + 1,
                            updated_by = %s::uuid,
                            updated_at = NOW()
                        WHERE id = %s::uuid
                        RETURNING *
                        """,
                        (new_order, actor_id, fid),
                    )
                    updated = dict(cur.fetchone())
                    _write_audit(
                        cur,
                        filter_id=fid,
                        actor_id=actor_id,
                        action="REORDER",
                        old_values={"display_order": old_row["display_order"], "version": old_row["version"]},
                        new_values={"display_order": updated["display_order"], "version": updated["version"]},
                    )

                cur.execute(
                    """
                    SELECT *
                    FROM public.discovery_filters
                    WHERE deleted_at IS NULL
                    ORDER BY display_order ASC, id ASC
                    """
                )
                return [_serialize(dict(r)) for r in cur.fetchall()]
    finally:
        conn.close()


def list_active_filters() -> list[dict[str, Any]]:
    """Return active, non-deleted discovery filter tab metadata in deterministic order."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id, name, description, content_type, display_order
                FROM public.discovery_filters
                WHERE is_active = TRUE
                  AND deleted_at IS NULL
                ORDER BY display_order ASC, id ASC
                """
            )
            return [_serialize(dict(r)) for r in cur.fetchall()]
    finally:
        conn.close()


def get_active_filter_for_evaluation(filter_id: str) -> dict[str, Any]:
    """Load an active, non-deleted filter configuration; 404 if missing/inactive/deleted."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id, name, description, content_type, selection_mode,
                       rules_json, sort_config, display_order, version
                FROM public.discovery_filters
                WHERE id = %s::uuid
                  AND is_active = TRUE
                  AND deleted_at IS NULL
                LIMIT 1
                """,
                (filter_id,),
            )
            row = cur.fetchone()
            if row is None:
                raise DiscoveryFilterNotFound()
            return _serialize(dict(row))
    finally:
        conn.close()


def list_filter_items(filter_id: str) -> list[dict[str, Any]]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("SELECT id, deleted_at FROM public.discovery_filters WHERE id = %s::uuid LIMIT 1", (filter_id,))
            flt = cur.fetchone()
            if flt is None or flt["deleted_at"] is not None:
                raise DiscoveryFilterNotFound()
            cur.execute(
                """
                SELECT id, filter_id, entity_type, entity_id, item_action, pin_order, added_by, created_at, updated_at
                FROM public.discovery_filter_items
                WHERE filter_id = %s::uuid
                ORDER BY
                    CASE item_action WHEN 'PIN' THEN 0 WHEN 'INCLUDE' THEN 1 ELSE 2 END,
                    pin_order ASC NULLS LAST,
                    created_at ASC,
                    id ASC
                """,
                (filter_id,),
            )
            return [_serialize(dict(r)) for r in cur.fetchall()]
    finally:
        conn.close()


def list_active_filters() -> list[dict[str, Any]]:
    """Return active, non-deleted discovery filter tab metadata in deterministic order."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id, name, description, content_type, display_order
                FROM public.discovery_filters
                WHERE is_active = TRUE
                  AND deleted_at IS NULL
                ORDER BY display_order ASC, id ASC
                """
            )
            return [_serialize(dict(r)) for r in cur.fetchall()]
    finally:
        conn.close()


def list_active_filters() -> list[dict[str, Any]]:
    """Return active, non-deleted discovery filter tab metadata in deterministic order."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id, name, description, content_type, display_order
                FROM public.discovery_filters
                WHERE is_active = TRUE
                  AND deleted_at IS NULL
                ORDER BY display_order ASC, id ASC
                """
            )
            return [_serialize(dict(r)) for r in cur.fetchall()]
    finally:
        conn.close()


def get_active_filter_for_evaluation(filter_id: str) -> dict[str, Any]:
    """Load an active, non-deleted filter configuration; 404 if missing/inactive/deleted."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id, name, description, content_type, selection_mode,
                       rules_json, sort_config, display_order, version
                FROM public.discovery_filters
                WHERE id = %s::uuid
                  AND is_active = TRUE
                  AND deleted_at IS NULL
                LIMIT 1
                """,
                (filter_id,),
            )
            row = cur.fetchone()
            if row is None:
                raise DiscoveryFilterNotFound()
            return _serialize(dict(row))
    finally:
        conn.close()


def get_active_filter_for_evaluation(filter_id: str) -> dict[str, Any]:
    """Load an active, non-deleted filter configuration; 404 if missing/inactive/deleted."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id, name, description, content_type, selection_mode,
                       rules_json, sort_config, display_order, version
                FROM public.discovery_filters
                WHERE id = %s::uuid
                  AND is_active = TRUE
                  AND deleted_at IS NULL
                LIMIT 1
                """,
                (filter_id,),
            )
            row = cur.fetchone()
            if row is None:
                raise DiscoveryFilterNotFound()
            return _serialize(dict(row))
    finally:
        conn.close()


def add_filter_item(filter_id: str, actor_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _configure_tx(cur)
                flt = _lock_filter(cur, filter_id, payload["expected_version"])

                entity_type = payload["entity_type"]
                if entity_type != flt["content_type"]:
                    raise DiscoveryValidationError(
                        f"entity_type '{entity_type}' does not match filter content_type '{flt['content_type']}'",
                        status_code=422,
                    )

                item_action = payload["item_action"]
                if flt["selection_mode"] == "AUTOMATIC" and item_action in ("INCLUDE", "PIN"):
                    raise DiscoveryValidationError(
                        "AUTOMATIC filters do not support INCLUDE or PIN items; only EXCLUDE is permitted",
                        status_code=422,
                    )

                canonical_entity_id = _resolve_target_entity(cur, entity_type, str(payload["entity_id"]), item_action)
                typed_cols = {
                    "profile_id": canonical_entity_id if entity_type == "PROFILE" else None,
                    "story_id": canonical_entity_id if entity_type == "STORY" else None,
                    "challenge_id": canonical_entity_id if entity_type == "CHALLENGE" else None,
                }

                cur.execute(
                    """
                    INSERT INTO public.discovery_filter_items
                        (filter_id, entity_type, entity_id, profile_id, story_id, challenge_id,
                         item_action, pin_order, added_by)
                    VALUES (%s::uuid, %s, %s::uuid, %s, %s, %s, %s, %s, %s::uuid)
                    RETURNING id, filter_id, entity_type, entity_id, item_action, pin_order, added_by, created_at, updated_at
                    """,
                    (
                        filter_id,
                        entity_type,
                        canonical_entity_id,
                        typed_cols["profile_id"],
                        typed_cols["story_id"],
                        typed_cols["challenge_id"],
                        item_action,
                        payload.get("pin_order"),
                        actor_id,
                    ),
                )
                item_row = dict(cur.fetchone())
                bumped = _bump_filter_version(cur, filter_id, actor_id)
                _write_audit(
                    cur,
                    filter_id=filter_id,
                    actor_id=actor_id,
                    action="ITEM_ADD",
                    old_values={"filter_version": flt["version"]},
                    new_values={**_item_snapshot(item_row), "filter_version": bumped["version"]},
                )
                result = _serialize(item_row)
                result["filter_version"] = bumped["version"]
                return result
    except psycopg2.IntegrityError as exc:
        _handle_integrity_error(exc)
    finally:
        conn.close()


def update_filter_item(filter_id: str, item_id: str, actor_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _configure_tx(cur)
                flt = _lock_filter(cur, filter_id, payload["expected_version"])

                cur.execute(
                    """
                    SELECT * FROM public.discovery_filter_items
                    WHERE id = %s::uuid AND filter_id = %s::uuid
                    FOR UPDATE
                    """,
                    (item_id, filter_id),
                )
                current_item = cur.fetchone()
                if current_item is None:
                    raise DiscoveryItemNotFound()
                current_item = dict(current_item)

                new_action = payload["item_action"]
                if flt["selection_mode"] == "AUTOMATIC" and new_action in ("INCLUDE", "PIN"):
                    raise DiscoveryValidationError(
                        "AUTOMATIC filters do not support INCLUDE or PIN items",
                        status_code=422,
                    )

                # Re-validate target availability if transitioning into INCLUDE/PIN.
                if new_action in ("INCLUDE", "PIN"):
                    _resolve_target_entity(cur, current_item["entity_type"], str(current_item["entity_id"]), new_action)

                cur.execute(
                    """
                    UPDATE public.discovery_filter_items
                    SET item_action = %s,
                        pin_order = %s,
                        updated_at = NOW()
                    WHERE id = %s::uuid
                    RETURNING id, filter_id, entity_type, entity_id, item_action, pin_order, added_by, created_at, updated_at
                    """,
                    (new_action, payload.get("pin_order"), item_id),
                )
                updated_item = dict(cur.fetchone())
                bumped = _bump_filter_version(cur, filter_id, actor_id)
                _write_audit(
                    cur,
                    filter_id=filter_id,
                    actor_id=actor_id,
                    action="ITEM_UPDATE",
                    old_values={**_item_snapshot(current_item), "filter_version": flt["version"]},
                    new_values={**_item_snapshot(updated_item), "filter_version": bumped["version"]},
                )
                result = _serialize(updated_item)
                result["filter_version"] = bumped["version"]
                return result
    except psycopg2.IntegrityError as exc:
        _handle_integrity_error(exc)
    finally:
        conn.close()


def remove_filter_item(filter_id: str, item_id: str, actor_id: str, expected_version: int) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _configure_tx(cur)
                flt = _lock_filter(cur, filter_id, expected_version)
                cur.execute(
                    """
                    DELETE FROM public.discovery_filter_items
                    WHERE id = %s::uuid AND filter_id = %s::uuid
                    RETURNING *
                    """,
                    (item_id, filter_id),
                )
                deleted = cur.fetchone()
                if deleted is None:
                    raise DiscoveryItemNotFound()
                deleted = dict(deleted)
                bumped = _bump_filter_version(cur, filter_id, actor_id)
                _write_audit(
                    cur,
                    filter_id=filter_id,
                    actor_id=actor_id,
                    action="ITEM_REMOVE",
                    old_values={**_item_snapshot(deleted), "filter_version": flt["version"]},
                    new_values={"filter_version": bumped["version"]},
                )
                return {"deleted": True, "item_id": str(deleted["id"]), "filter_id": filter_id, "filter_version": bumped["version"]}
    finally:
        conn.close()


def list_audit_logs(*, filter_id: Optional[str] = None, limit: int = 50, offset: int = 0) -> list[dict[str, Any]]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            params: list[Any] = []
            where = ""
            if filter_id is not None:
                where = "WHERE filter_id = %s::uuid"
                params.append(filter_id)
            params.extend([limit, offset])
            cur.execute(
                f"""
                SELECT id, filter_id, actor_user_id, action, old_values, new_values, created_at
                FROM public.discovery_filter_audit_log
                {where}
                ORDER BY created_at DESC, id DESC
                LIMIT %s OFFSET %s
                """,
                params,
            )
            return [_serialize(dict(r)) for r in cur.fetchall()]
    finally:
        conn.close()


def list_active_filters() -> list[dict[str, Any]]:
    """Return active, non-deleted discovery filter tab metadata in deterministic order."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id, name, description, content_type, display_order
                FROM public.discovery_filters
                WHERE is_active = TRUE
                  AND deleted_at IS NULL
                ORDER BY display_order ASC, id ASC
                """
            )
            return [_serialize(dict(r)) for r in cur.fetchall()]
    finally:
        conn.close()


def get_active_filter_for_evaluation(filter_id: str) -> dict[str, Any]:
    """Load an active, non-deleted filter configuration; 404 if missing/inactive/deleted."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id, name, description, content_type, selection_mode,
                       rules_json, sort_config, display_order, version
                FROM public.discovery_filters
                WHERE id = %s::uuid
                  AND is_active = TRUE
                  AND deleted_at IS NULL
                LIMIT 1
                """,
                (filter_id,),
            )
            row = cur.fetchone()
            if row is None:
                raise DiscoveryFilterNotFound()
            return _serialize(dict(row))
    finally:
        conn.close()
