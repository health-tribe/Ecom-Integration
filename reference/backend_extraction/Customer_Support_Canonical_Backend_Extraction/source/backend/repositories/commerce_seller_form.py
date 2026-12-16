"""PostgreSQL repository for Phase O.3A — Dynamic Seller Registration Form Foundation.

Manages DRAFT form versions, sections, fields (including 1-level REPEATABLE_GROUP children),
optimistic version_lock checks, protected-field invariants, and atomic configuration audit logs.
Completely independent of product catalog tables.
"""
from __future__ import annotations

import re
from datetime import datetime
from decimal import Decimal
from typing import Any, Optional
from uuid import UUID

import psycopg2
from psycopg2.extras import Json, RealDictCursor

from repositories.commerce_catalog import (
    CommerceConflict,
    CommerceNotFound,
    CommerceValidationError,
)
from repositories.profiles import _get_connection
from schemas.commerce_seller_form import (
    _FIELD_NON_NULLABLE_PATCH_KEYS,
    validate_complete_field_config,
)
from services.commerce_field_validators import REQUIREMENT_MODE_RANK, SENSITIVITY_RANK
from services.commerce_seller_form_rules import (
    compute_form_schema_sha256,
    extract_rule_field_refs,
    validate_form_schema_for_publish,
)

_VERSION_AUDIT_FIELDS = (
    "form_code",
    "version_number",
    "title",
    "description",
    "status",
    "is_active",
    "cloned_from_version_id",
    "version_lock",
)
_SECTION_AUDIT_FIELDS = (
    "section_code",
    "title",
    "description",
    "display_order",
    "is_enabled",
    "visibility_rule_json",
)
_FIELD_AUDIT_FIELDS = (
    "section_id",
    "parent_field_id",
    "field_code",
    "field_label",
    "field_type",
    "requirement_mode",
    "required_rule_json",
    "visibility_rule_json",
    "is_enabled",
    "display_order",
    "help_text",
    "placeholder",
    "options_json",
    "min_length",
    "max_length",
    "min_value",
    "max_value",
    "regex_pattern",
    "validation_rules_json",
    "allowed_mime_types",
    "max_file_size_bytes",
    "requires_expiry_date",
    "requires_manual_verification",
    "verification_instructions",
    "sensitivity",
    "system_protected",
)


def _ser_val(v: Any) -> Any:
    if isinstance(v, UUID):
        return str(v)
    if isinstance(v, datetime):
        return v.isoformat()
    if isinstance(v, Decimal):
        return int(v) if v == v.to_integral_value() else float(v)
    return v


def _ser_row(row: dict[str, Any]) -> dict[str, Any]:
    return {k: _ser_val(v) for k, v in row.items()}


def _audit_snapshot(row: dict[str, Any], keys: tuple[str, ...]) -> dict[str, Any]:
    return {k: _ser_val(row.get(k)) for k in keys if k in row}


def _write_audit(
    cur,
    *,
    form_version_id: str,
    entity_type: str,
    entity_id: str,
    actor_user_id: Optional[str],
    action: str,
    old_values: Optional[dict[str, Any]] = None,
    new_values: Optional[dict[str, Any]] = None,
    reason: Optional[str] = None,
) -> None:
    cur.execute(
        """
        INSERT INTO public.seller_registration_form_audit_log (
            form_version_id, entity_type, entity_id, actor_user_id,
            action, old_values, new_values, reason
        )
        VALUES (%s::uuid, %s, %s::uuid, %s::uuid, %s, %s, %s, %s)
        """,
        (
            form_version_id,
            entity_type,
            entity_id,
            actor_user_id,
            action,
            Json(old_values) if old_values is not None else None,
            Json(new_values) if new_values is not None else None,
            reason,
        ),
    )


def _lock_draft_version(cur, version_id: str, expected_version_lock: int) -> dict[str, Any]:
    cur.execute(
        """
        SELECT *
          FROM public.seller_registration_form_versions
         WHERE id = %s::uuid
         FOR UPDATE
        """,
        (version_id,),
    )
    row = cur.fetchone()
    if not row:
        raise CommerceNotFound("SELLER_FORM_VERSION_NOT_FOUND", "Seller registration form version not found")
    version = dict(row)
    if version["status"] != "DRAFT":
        raise CommerceConflict(
            "SELLER_FORM_VERSION_IMMUTABLE",
            f"Form version is {version['status']}; only DRAFT versions can be modified",
        )
    if int(version["version_lock"]) != int(expected_version_lock):
        raise CommerceConflict(
            "SELLER_FORM_VERSION_CONFLICT",
            f"Version lock mismatch: expected {expected_version_lock}, current {version['version_lock']}",
        )
    return version


def _bump_version_lock(cur, version_id: str, actor_user_id: Optional[str]) -> int:
    cur.execute(
        """
        UPDATE public.seller_registration_form_versions
           SET version_lock = version_lock + 1,
               updated_by = %s::uuid,
               updated_at = NOW()
         WHERE id = %s::uuid
        RETURNING version_lock
        """,
        (actor_user_id, version_id),
    )
    return int(cur.fetchone()["version_lock"])


def _map_unique_violation(exc: psycopg2.errors.UniqueViolation) -> CommerceConflict:
    cname = getattr(getattr(exc, "diag", None), "constraint_name", "") or ""
    if cname == "uq_seller_form_versions_single_draft":
        return CommerceConflict(
            "SELLER_FORM_DRAFT_EXISTS",
            "An active DRAFT already exists for this form_code",
        )
    if cname == "uq_seller_form_sections_code":
        return CommerceConflict(
            "SELLER_FORM_DUPLICATE_CODE",
            "section_code already exists in this form version",
        )
    if cname in ("uq_seller_form_fields_top_code", "uq_seller_form_fields_child_code"):
        return CommerceConflict(
            "SELLER_FORM_DUPLICATE_CODE",
            "field_code already exists in this scope",
        )
    return CommerceConflict("SELLER_FORM_DUPLICATE_CODE", "Duplicate seller registration form configuration code")


# ---------------------------------------------------------------------------
# Draft Form Versions
# ---------------------------------------------------------------------------

def create_draft_version(
    *,
    form_code: str,
    title: str,
    description: Optional[str],
    clone_from_version_id: Optional[str],
    actor_user_id: Optional[str],
    reason: Optional[str] = None,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT pg_advisory_xact_lock(hashtext(%s))",
                    (f"seller_form:{form_code}",),
                )

                cur.execute(
                    """
                    SELECT id
                      FROM public.seller_registration_form_versions
                     WHERE form_code = %s AND status = 'DRAFT'
                     LIMIT 1
                    """,
                    (form_code,),
                )
                if cur.fetchone():
                    raise CommerceConflict(
                        "SELLER_FORM_DRAFT_EXISTS",
                        f"An active DRAFT already exists for form_code '{form_code}'",
                    )

                source_version: Optional[dict[str, Any]] = None
                if clone_from_version_id is not None:
                    cur.execute(
                        """
                        SELECT *
                          FROM public.seller_registration_form_versions
                         WHERE id = %s::uuid
                        """,
                        (clone_from_version_id,),
                    )
                    src = cur.fetchone()
                    if not src:
                        raise CommerceNotFound(
                            "SELLER_FORM_VERSION_NOT_FOUND",
                            "Source form version to clone was not found",
                        )
                    source_version = dict(src)
                    if source_version["form_code"] != form_code:
                        raise CommerceValidationError(
                            "SELLER_FORM_VALIDATION_ERROR",
                            "clone_from_version_id belongs to a different form_code",
                        )

                cur.execute(
                    """
                    SELECT COALESCE(MAX(version_number), 0) + 1 AS next_num
                      FROM public.seller_registration_form_versions
                     WHERE form_code = %s
                    """,
                    (form_code,),
                )
                next_version_number = int(cur.fetchone()["next_num"])

                try:
                    clean_title = re.sub(r"(?:\s*\(v\d+(?:\s+Draft)?\))+$", "", (title or "").strip(), flags=re.IGNORECASE).strip() or (title or "").strip()
                    cur.execute(
                        """
                        INSERT INTO public.seller_registration_form_versions (
                            form_code, version_number, title, description,
                            status, is_active, cloned_from_version_id,
                            version_lock, created_by, updated_by
                        )
                        VALUES (%s, %s, %s, %s, 'DRAFT', false, %s::uuid, 1, %s::uuid, %s::uuid)
                        RETURNING *
                        """,
                        (
                            form_code,
                            next_version_number,
                            clean_title,
                            description,
                            clone_from_version_id,
                            actor_user_id,
                            actor_user_id,
                        ),
                    )
                except psycopg2.errors.UniqueViolation as exc:
                    raise _map_unique_violation(exc) from exc

                created = dict(cur.fetchone())
                new_vid = str(created["id"])

                sections_cloned = 0
                fields_cloned = 0
                if source_version is not None:
                    sec_id_map: dict[str, str] = {}
                    cur.execute(
                        """
                        SELECT *
                          FROM public.seller_registration_form_sections
                         WHERE form_version_id = %s::uuid
                         ORDER BY display_order ASC, id ASC
                        """,
                        (clone_from_version_id,),
                    )
                    for sec in [dict(r) for r in cur.fetchall()]:
                        cur.execute(
                            """
                            INSERT INTO public.seller_registration_form_sections (
                                form_version_id, section_code, title, description,
                                display_order, is_enabled, visibility_rule_json,
                                created_by, updated_by
                            )
                            VALUES (%s::uuid, %s, %s, %s, %s, %s, %s, %s::uuid, %s::uuid)
                            RETURNING id
                            """,
                            (
                                new_vid,
                                sec["section_code"],
                                sec["title"],
                                sec["description"],
                                sec["display_order"],
                                sec["is_enabled"],
                                Json(sec["visibility_rule_json"]) if sec["visibility_rule_json"] is not None else None,
                                actor_user_id,
                                actor_user_id,
                            ),
                        )
                        sec_id_map[str(sec["id"])] = str(cur.fetchone()["id"])
                        sections_cloned += 1

                    # Clone top-level fields first, then child fields of REPEATABLE_GROUPs
                    field_id_map: dict[str, str] = {}
                    cur.execute(
                        """
                        SELECT *
                          FROM public.seller_registration_form_fields
                         WHERE form_version_id = %s::uuid
                         ORDER BY (parent_field_id IS NOT NULL) ASC, display_order ASC, id ASC
                        """,
                        (clone_from_version_id,),
                    )
                    for fld in [dict(r) for r in cur.fetchall()]:
                        new_sec_id = sec_id_map[str(fld["section_id"])]
                        new_parent_id = (
                            field_id_map[str(fld["parent_field_id"])]
                            if fld["parent_field_id"] is not None
                            else None
                        )
                        cur.execute(
                            """
                            INSERT INTO public.seller_registration_form_fields (
                                form_version_id, section_id, parent_field_id,
                                field_code, field_label, field_type, requirement_mode,
                                required_rule_json, visibility_rule_json,
                                is_enabled, display_order, help_text, placeholder,
                                options_json, min_length, max_length, min_value, max_value,
                                regex_pattern, validation_rules_json,
                                allowed_mime_types, max_file_size_bytes,
                                requires_expiry_date, requires_manual_verification,
                                verification_instructions, sensitivity, system_protected,
                                created_by, updated_by
                            )
                            VALUES (
                                %s::uuid, %s::uuid, %s::uuid,
                                %s, %s, %s, %s,
                                %s, %s,
                                %s, %s, %s, %s,
                                %s, %s, %s, %s, %s,
                                %s, %s,
                                %s, %s,
                                %s, %s,
                                %s, %s, %s,
                                %s::uuid, %s::uuid
                            )
                            RETURNING id
                            """,
                            (
                                new_vid,
                                new_sec_id,
                                new_parent_id,
                                fld["field_code"],
                                fld["field_label"],
                                fld["field_type"],
                                fld["requirement_mode"],
                                Json(fld["required_rule_json"]) if fld["required_rule_json"] is not None else None,
                                Json(fld["visibility_rule_json"]) if fld["visibility_rule_json"] is not None else None,
                                fld["is_enabled"],
                                fld["display_order"],
                                fld["help_text"],
                                fld["placeholder"],
                                Json(fld["options_json"]),
                                fld["min_length"],
                                fld["max_length"],
                                fld["min_value"],
                                fld["max_value"],
                                fld["regex_pattern"],
                                Json(fld["validation_rules_json"]),
                                Json(fld["allowed_mime_types"]),
                                fld["max_file_size_bytes"],
                                fld["requires_expiry_date"],
                                fld["requires_manual_verification"],
                                fld["verification_instructions"],
                                fld["sensitivity"],
                                fld["system_protected"],
                                actor_user_id,
                                actor_user_id,
                            ),
                        )
                        field_id_map[str(fld["id"])] = str(cur.fetchone()["id"])
                        fields_cloned += 1

                audit_new = _audit_snapshot(created, _VERSION_AUDIT_FIELDS)
                if source_version is not None:
                    audit_new["sections_cloned"] = sections_cloned
                    audit_new["fields_cloned"] = fields_cloned

                _write_audit(
                    cur,
                    form_version_id=new_vid,
                    entity_type="FORM_VERSION",
                    entity_id=new_vid,
                    actor_user_id=actor_user_id,
                    action="CLONE" if source_version is not None else "CREATE",
                    old_values=None,
                    new_values=audit_new,
                    reason=reason,
                )

                return _get_version_tree_in_cur(cur, new_vid)
    finally:
        conn.close()


def list_form_versions(
    *,
    form_code: Optional[str] = None,
    status: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            clauses: list[str] = []
            params: list[Any] = []
            if form_code is not None:
                clauses.append("v.form_code = %s")
                params.append(form_code.strip().lower())
            if status is not None:
                clauses.append("v.status = %s")
                params.append(status)
            where_sql = f"WHERE {' AND '.join(clauses)}" if clauses else ""

            cur.execute(
                f"SELECT COUNT(*) AS cnt FROM public.seller_registration_form_versions v {where_sql}",
                params,
            )
            total = int(cur.fetchone()["cnt"])

            cur.execute(
                f"""
                SELECT v.*,
                       (SELECT COUNT(*) FROM public.seller_registration_form_sections s WHERE s.form_version_id = v.id) AS section_count,
                       (SELECT COUNT(*) FROM public.seller_registration_form_fields f WHERE f.form_version_id = v.id) AS field_count
                  FROM public.seller_registration_form_versions v
                  {where_sql}
                 ORDER BY v.form_code ASC, v.version_number DESC
                 LIMIT %s OFFSET %s
                """,
                [*params, limit, offset],
            )
            items = [_ser_row(dict(r)) for r in cur.fetchall()]
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()


def _get_version_tree_in_cur(cur, version_id: str) -> dict[str, Any]:
    cur.execute(
        "SELECT * FROM public.seller_registration_form_versions WHERE id = %s::uuid",
        (version_id,),
    )
    ver_row = cur.fetchone()
    if not ver_row:
        raise CommerceNotFound("SELLER_FORM_VERSION_NOT_FOUND", "Seller registration form version not found")
    version = _ser_row(dict(ver_row))

    cur.execute(
        """
        SELECT *
          FROM public.seller_registration_form_sections
         WHERE form_version_id = %s::uuid
         ORDER BY display_order ASC, id ASC
        """,
        (version_id,),
    )
    sections = [_ser_row(dict(r)) for r in cur.fetchall()]

    cur.execute(
        """
        SELECT *
          FROM public.seller_registration_form_fields
         WHERE form_version_id = %s::uuid
         ORDER BY display_order ASC, id ASC
        """,
        (version_id,),
    )
    all_fields = [_ser_row(dict(r)) for r in cur.fetchall()]

    children_by_parent: dict[str, list[dict[str, Any]]] = {}
    top_by_section: dict[str, list[dict[str, Any]]] = {}

    for fld in all_fields:
        parent_id = fld.get("parent_field_id")
        if parent_id is not None:
            children_by_parent.setdefault(parent_id, []).append(fld)
        else:
            top_by_section.setdefault(fld["section_id"], []).append(fld)

    for fld in all_fields:
        if fld["field_type"] == "REPEATABLE_GROUP":
            fld["children"] = children_by_parent.get(fld["id"], [])

    for sec in sections:
        sec["fields"] = top_by_section.get(sec["id"], [])

    version["sections"] = sections
    return version


def get_form_version(version_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            return _get_version_tree_in_cur(cur, version_id)
    finally:
        conn.close()


def update_draft_version(
    version_id: str,
    *,
    expected_version_lock: int,
    patch: dict[str, Any],
    actor_user_id: Optional[str],
    reason: Optional[str] = None,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                current = _lock_draft_version(cur, version_id, expected_version_lock)

                if "title" in patch and patch["title"] is None:
                    raise CommerceValidationError("SELLER_FORM_VALIDATION_ERROR", "title cannot be null")

                new_title = patch["title"] if "title" in patch else current["title"]
                new_desc = patch["description"] if "description" in patch else current["description"]

                cur.execute(
                    """
                    UPDATE public.seller_registration_form_versions
                       SET title = %s,
                           description = %s,
                           version_lock = version_lock + 1,
                           updated_by = %s::uuid,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (new_title, new_desc, actor_user_id, version_id),
                )
                updated = dict(cur.fetchone())

                _write_audit(
                    cur,
                    form_version_id=version_id,
                    entity_type="FORM_VERSION",
                    entity_id=version_id,
                    actor_user_id=actor_user_id,
                    action="UPDATE",
                    old_values=_audit_snapshot(current, _VERSION_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _VERSION_AUDIT_FIELDS),
                    reason=reason,
                )

                return _get_version_tree_in_cur(cur, version_id)
    finally:
        conn.close()


# ---------------------------------------------------------------------------
# Draft Sections CRUD & Reorder
# ---------------------------------------------------------------------------

def create_section(
    version_id: str,
    *,
    expected_version_lock: int,
    section_code: str,
    title: str,
    description: Optional[str],
    display_order: int,
    is_enabled: bool,
    visibility_rule_json: Optional[dict[str, Any]],
    actor_user_id: Optional[str],
    reason: Optional[str] = None,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _lock_draft_version(cur, version_id, expected_version_lock)

                try:
                    cur.execute(
                        """
                        INSERT INTO public.seller_registration_form_sections (
                            form_version_id, section_code, title, description,
                            display_order, is_enabled, visibility_rule_json,
                            created_by, updated_by
                        )
                        VALUES (%s::uuid, %s, %s, %s, %s, %s, %s, %s::uuid, %s::uuid)
                        RETURNING *
                        """,
                        (
                            version_id,
                            section_code,
                            title,
                            description,
                            display_order,
                            is_enabled,
                            Json(visibility_rule_json) if visibility_rule_json is not None else None,
                            actor_user_id,
                            actor_user_id,
                        ),
                    )
                except psycopg2.errors.UniqueViolation as exc:
                    raise _map_unique_violation(exc) from exc

                created = dict(cur.fetchone())
                new_lock = _bump_version_lock(cur, version_id, actor_user_id)

                _write_audit(
                    cur,
                    form_version_id=version_id,
                    entity_type="SECTION",
                    entity_id=str(created["id"]),
                    actor_user_id=actor_user_id,
                    action="CREATE",
                    old_values=None,
                    new_values=_audit_snapshot(created, _SECTION_AUDIT_FIELDS),
                    reason=reason,
                )

                out = _ser_row(created)
                out["version_lock"] = new_lock
                out["fields"] = []
                return out
    finally:
        conn.close()


def update_section(
    version_id: str,
    section_id: str,
    *,
    expected_version_lock: int,
    patch: dict[str, Any],
    actor_user_id: Optional[str],
    reason: Optional[str] = None,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _lock_draft_version(cur, version_id, expected_version_lock)

                cur.execute(
                    """
                    SELECT *
                      FROM public.seller_registration_form_sections
                     WHERE id = %s::uuid AND form_version_id = %s::uuid
                     FOR UPDATE
                    """,
                    (section_id, version_id),
                )
                row = cur.fetchone()
                if not row:
                    raise CommerceNotFound("SELLER_FORM_SECTION_NOT_FOUND", "Form section not found in draft version")
                current = dict(row)

                for key in ("section_code", "title", "display_order", "is_enabled"):
                    if key in patch and patch[key] is None:
                        raise CommerceValidationError("SELLER_FORM_VALIDATION_ERROR", f"{key} cannot be null")

                new_code = patch["section_code"] if "section_code" in patch else current["section_code"]
                new_title = patch["title"] if "title" in patch else current["title"]
                new_desc = patch["description"] if "description" in patch else current["description"]
                new_order = patch["display_order"] if "display_order" in patch else current["display_order"]
                new_enabled = patch["is_enabled"] if "is_enabled" in patch else current["is_enabled"]
                new_vis = patch["visibility_rule_json"] if "visibility_rule_json" in patch else current["visibility_rule_json"]

                if new_enabled is False:
                    cur.execute(
                        """
                        SELECT field_code, parent_field_id::text AS parent_field_id, system_protected
                          FROM public.seller_registration_form_fields
                         WHERE form_version_id = %s::uuid
                           AND section_id = %s::uuid
                        """,
                        (version_id, section_id),
                    )
                    sec_fields = [dict(r) for r in cur.fetchall()]
                    if any(r["system_protected"] for r in sec_fields):
                        raise CommerceConflict(
                            "SELLER_FORM_PROTECTED_FIELD",
                            "Cannot disable a section containing system-protected fields",
                        )
                    _assert_not_breaking_protected_dependency(
                        cur,
                        version_id=version_id,
                        target_field_codes={r["field_code"] for r in sec_fields if r["parent_field_id"] is None},
                        target_parent_field_id=None,
                    )

                if new_vis is not None:
                    cur.execute(
                        """
                        SELECT 1
                          FROM public.seller_registration_form_fields
                         WHERE form_version_id = %s::uuid
                           AND section_id = %s::uuid
                           AND parent_field_id IS NULL
                           AND system_protected = true
                           AND requirement_mode = 'MANDATORY'
                         LIMIT 1
                        """,
                        (version_id, section_id),
                    )
                    if cur.fetchone():
                        raise CommerceConflict(
                            "SELLER_FORM_PROTECTED_FIELD",
                            "Cannot attach visibility_rule_json to a section containing top-level system-protected MANDATORY fields",
                        )

                try:
                    cur.execute(
                        """
                        UPDATE public.seller_registration_form_sections
                           SET section_code = %s,
                               title = %s,
                               description = %s,
                               display_order = %s,
                               is_enabled = %s,
                               visibility_rule_json = %s,
                               updated_by = %s::uuid,
                               updated_at = NOW()
                         WHERE id = %s::uuid AND form_version_id = %s::uuid
                        RETURNING *
                        """,
                        (
                            new_code,
                            new_title,
                            new_desc,
                            new_order,
                            new_enabled,
                            Json(new_vis) if new_vis is not None else None,
                            actor_user_id,
                            section_id,
                            version_id,
                        ),
                    )
                except psycopg2.errors.UniqueViolation as exc:
                    raise _map_unique_violation(exc) from exc

                updated = dict(cur.fetchone())
                new_lock = _bump_version_lock(cur, version_id, actor_user_id)

                _write_audit(
                    cur,
                    form_version_id=version_id,
                    entity_type="SECTION",
                    entity_id=section_id,
                    actor_user_id=actor_user_id,
                    action="UPDATE",
                    old_values=_audit_snapshot(current, _SECTION_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _SECTION_AUDIT_FIELDS),
                    reason=reason,
                )

                out = _ser_row(updated)
                out["version_lock"] = new_lock
                return out
    finally:
        conn.close()


def reorder_sections(
    version_id: str,
    *,
    expected_version_lock: int,
    section_ids: list[str],
    actor_user_id: Optional[str],
    reason: Optional[str] = None,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _lock_draft_version(cur, version_id, expected_version_lock)

                cur.execute(
                    """
                    SELECT id, display_order
                      FROM public.seller_registration_form_sections
                     WHERE form_version_id = %s::uuid
                     ORDER BY display_order ASC, id ASC
                     FOR UPDATE
                    """,
                    (version_id,),
                )
                existing = [dict(r) for r in cur.fetchall()]
                existing_ids = [str(r["id"]) for r in existing]
                if set(existing_ids) != set(section_ids) or len(existing_ids) != len(section_ids):
                    raise CommerceConflict(
                        "SELLER_FORM_FIELD_CONFLICT",
                        "section_ids must match the exact set of sections in this draft version",
                    )

                for idx, sid in enumerate(section_ids):
                    cur.execute(
                        """
                        UPDATE public.seller_registration_form_sections
                           SET display_order = %s,
                               updated_by = %s::uuid,
                               updated_at = NOW()
                         WHERE id = %s::uuid AND form_version_id = %s::uuid
                        """,
                        (idx, actor_user_id, sid, version_id),
                    )

                new_lock = _bump_version_lock(cur, version_id, actor_user_id)

                _write_audit(
                    cur,
                    form_version_id=version_id,
                    entity_type="FORM_VERSION",
                    entity_id=version_id,
                    actor_user_id=actor_user_id,
                    action="REORDER",
                    old_values={"section_ids": existing_ids},
                    new_values={"section_ids": section_ids, "version_lock": new_lock},
                    reason=reason,
                )

                return _get_version_tree_in_cur(cur, version_id)
    finally:
        conn.close()


def delete_section(
    version_id: str,
    section_id: str,
    *,
    expected_version_lock: int,
    actor_user_id: Optional[str],
    reason: Optional[str] = None,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _lock_draft_version(cur, version_id, expected_version_lock)

                cur.execute(
                    """
                    SELECT *
                      FROM public.seller_registration_form_sections
                     WHERE id = %s::uuid AND form_version_id = %s::uuid
                     FOR UPDATE
                    """,
                    (section_id, version_id),
                )
                row = cur.fetchone()
                if not row:
                    raise CommerceNotFound("SELLER_FORM_SECTION_NOT_FOUND", "Form section not found in draft version")
                current = dict(row)

                cur.execute(
                    """
                    SELECT field_code, parent_field_id::text AS parent_field_id, system_protected
                      FROM public.seller_registration_form_fields
                     WHERE form_version_id = %s::uuid
                       AND section_id = %s::uuid
                    """,
                    (version_id, section_id),
                )
                sec_fields = [dict(r) for r in cur.fetchall()]
                if any(r["system_protected"] for r in sec_fields):
                    raise CommerceConflict(
                        "SELLER_FORM_PROTECTED_FIELD",
                        "Cannot delete a section containing system-protected fields",
                    )
                _assert_not_breaking_protected_dependency(
                    cur,
                    version_id=version_id,
                    target_field_codes={r["field_code"] for r in sec_fields if r["parent_field_id"] is None},
                    target_parent_field_id=None,
                )

                cur.execute(
                    """
                    DELETE FROM public.seller_registration_form_sections
                     WHERE id = %s::uuid AND form_version_id = %s::uuid
                    """,
                    (section_id, version_id),
                )
                new_lock = _bump_version_lock(cur, version_id, actor_user_id)

                _write_audit(
                    cur,
                    form_version_id=version_id,
                    entity_type="SECTION",
                    entity_id=section_id,
                    actor_user_id=actor_user_id,
                    action="DELETE",
                    old_values=_audit_snapshot(current, _SECTION_AUDIT_FIELDS),
                    new_values=None,
                    reason=reason,
                )

                return {"deleted": True, "section_id": section_id, "version_lock": new_lock}
    finally:
        conn.close()


# ---------------------------------------------------------------------------
# Draft Fields CRUD & Reorder
# ---------------------------------------------------------------------------

def _assert_not_breaking_protected_dependency(
    cur,
    *,
    version_id: str,
    target_field_codes: set[str],
    target_parent_field_id: Optional[str] = None,
) -> None:
    if not target_field_codes:
        return
    cur.execute(
        """
        SELECT field_code, parent_field_id::text AS parent_field_id, required_rule_json, visibility_rule_json
          FROM public.seller_registration_form_fields
         WHERE form_version_id = %s::uuid
           AND system_protected = true
           AND (required_rule_json IS NOT NULL OR visibility_rule_json IS NOT NULL)
        """,
        (version_id,),
    )
    for row in cur.fetchall():
        pfid = row["parent_field_id"]
        # Top-level targets can be referenced by any field; child targets only by siblings in same group
        if target_parent_field_id is not None and pfid != str(target_parent_field_id):
            continue
        refs = set(extract_rule_field_refs(row["required_rule_json"])) | set(
            extract_rule_field_refs(row["visibility_rule_json"])
        )
        hit = refs & target_field_codes
        if hit:
            dep_code = sorted(hit)[0]
            raise CommerceConflict(
                "SELLER_FORM_PROTECTED_FIELD",
                f"Cannot disable, delete, rename, or alter type of '{dep_code}' because system-protected field '{row['field_code']}' depends on it",
            )


def _assert_section_and_parent(
    cur,
    *,
    version_id: str,
    section_id: str,
    parent_field_id: Optional[str],
    field_id: Optional[str] = None,
    require_enabled_ancestors: bool = False,
    require_unconditional_section: bool = False,
) -> None:
    cur.execute(
        """
        SELECT id, is_enabled, visibility_rule_json
          FROM public.seller_registration_form_sections
         WHERE id = %s::uuid AND form_version_id = %s::uuid
        """,
        (section_id, version_id),
    )
    sec = cur.fetchone()
    if not sec:
        raise CommerceNotFound("SELLER_FORM_SECTION_NOT_FOUND", "Form section not found in draft version")
    if require_enabled_ancestors and not sec["is_enabled"]:
        raise CommerceConflict(
            "SELLER_FORM_PROTECTED_FIELD",
            "System-protected fields cannot be placed inside a disabled section",
        )
    if require_unconditional_section and sec["visibility_rule_json"] is not None:
        raise CommerceConflict(
            "SELLER_FORM_PROTECTED_FIELD",
            "Top-level system-protected MANDATORY fields cannot be placed in a conditionally hidden section",
        )

    if parent_field_id is not None:
        if field_id is not None and str(parent_field_id) == str(field_id):
            raise CommerceValidationError(
                "SELLER_FORM_VALIDATION_ERROR",
                "Field cannot be its own parent_field_id",
            )
        cur.execute(
            """
            SELECT id, section_id::text AS section_id, field_type, parent_field_id, is_enabled
              FROM public.seller_registration_form_fields
             WHERE id = %s::uuid AND form_version_id = %s::uuid
            """,
            (parent_field_id, version_id),
        )
        parent = cur.fetchone()
        if not parent:
            raise CommerceNotFound("SELLER_FORM_FIELD_NOT_FOUND", "Parent REPEATABLE_GROUP field not found in draft version")
        if parent["section_id"] != str(section_id):
            raise CommerceConflict(
                "SELLER_FORM_FIELD_CONFLICT",
                "Child field must belong to the same section_id as its parent REPEATABLE_GROUP",
            )
        if parent["field_type"] != "REPEATABLE_GROUP" or parent["parent_field_id"] is not None:
            raise CommerceConflict(
                "SELLER_FORM_FIELD_CONFLICT",
                "parent_field_id must reference a top-level REPEATABLE_GROUP field",
            )
        if require_enabled_ancestors and not parent["is_enabled"]:
            raise CommerceConflict(
                "SELLER_FORM_PROTECTED_FIELD",
                "System-protected fields cannot be placed inside a disabled REPEATABLE_GROUP",
            )


def create_field(
    version_id: str,
    *,
    expected_version_lock: int,
    payload: dict[str, Any],
    actor_user_id: Optional[str],
    reason: Optional[str] = None,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _lock_draft_version(cur, version_id, expected_version_lock)

                section_id = str(payload["section_id"])
                parent_field_id = str(payload["parent_field_id"]) if payload.get("parent_field_id") is not None else None
                _assert_section_and_parent(
                    cur,
                    version_id=version_id,
                    section_id=section_id,
                    parent_field_id=parent_field_id,
                    require_enabled_ancestors=bool(payload.get("system_protected", False)),
                    require_unconditional_section=(
                        bool(payload.get("system_protected", False))
                        and payload.get("requirement_mode") == "MANDATORY"
                        and parent_field_id is None
                    ),
                )

                try:
                    cur.execute(
                        """
                        INSERT INTO public.seller_registration_form_fields (
                            form_version_id, section_id, parent_field_id,
                            field_code, field_label, field_type, requirement_mode,
                            required_rule_json, visibility_rule_json,
                            is_enabled, display_order, help_text, placeholder,
                            options_json, min_length, max_length, min_value, max_value,
                            regex_pattern, validation_rules_json,
                            allowed_mime_types, max_file_size_bytes,
                            requires_expiry_date, requires_manual_verification,
                            verification_instructions, sensitivity, system_protected,
                            created_by, updated_by
                        )
                        VALUES (
                            %s::uuid, %s::uuid, %s::uuid,
                            %s, %s, %s, %s,
                            %s, %s,
                            %s, %s, %s, %s,
                            %s, %s, %s, %s, %s,
                            %s, %s,
                            %s, %s,
                            %s, %s,
                            %s, %s, %s,
                            %s::uuid, %s::uuid
                        )
                        RETURNING *
                        """,
                        (
                            version_id,
                            section_id,
                            parent_field_id,
                            payload["field_code"],
                            payload["field_label"],
                            payload["field_type"],
                            payload["requirement_mode"],
                            Json(payload["required_rule_json"]) if payload.get("required_rule_json") is not None else None,
                            Json(payload["visibility_rule_json"]) if payload.get("visibility_rule_json") is not None else None,
                            payload["is_enabled"],
                            payload["display_order"],
                            payload.get("help_text"),
                            payload.get("placeholder"),
                            Json(payload["options_json"]),
                            payload.get("min_length"),
                            payload.get("max_length"),
                            payload.get("min_value"),
                            payload.get("max_value"),
                            payload.get("regex_pattern"),
                            Json(payload["validation_rules_json"]),
                            Json(payload["allowed_mime_types"]),
                            payload.get("max_file_size_bytes"),
                            payload["requires_expiry_date"],
                            payload["requires_manual_verification"],
                            payload.get("verification_instructions"),
                            payload["sensitivity"],
                            payload["system_protected"],
                            actor_user_id,
                            actor_user_id,
                        ),
                    )
                except psycopg2.errors.UniqueViolation as exc:
                    raise _map_unique_violation(exc) from exc

                created = dict(cur.fetchone())
                new_lock = _bump_version_lock(cur, version_id, actor_user_id)

                _write_audit(
                    cur,
                    form_version_id=version_id,
                    entity_type="FIELD",
                    entity_id=str(created["id"]),
                    actor_user_id=actor_user_id,
                    action="CREATE",
                    old_values=None,
                    new_values=_audit_snapshot(created, _FIELD_AUDIT_FIELDS),
                    reason=reason,
                )

                out = _ser_row(created)
                out["version_lock"] = new_lock
                if out["field_type"] == "REPEATABLE_GROUP":
                    out["children"] = []
                return out
    finally:
        conn.close()


def update_field(
    version_id: str,
    field_id: str,
    *,
    expected_version_lock: int,
    patch: dict[str, Any],
    actor_user_id: Optional[str],
    reason: Optional[str] = None,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _lock_draft_version(cur, version_id, expected_version_lock)

                cur.execute(
                    """
                    SELECT *
                      FROM public.seller_registration_form_fields
                     WHERE id = %s::uuid AND form_version_id = %s::uuid
                     FOR UPDATE
                    """,
                    (field_id, version_id),
                )
                row = cur.fetchone()
                if not row:
                    raise CommerceNotFound("SELLER_FORM_FIELD_NOT_FOUND", "Form field not found in draft version")
                current = dict(row)

                for key in _FIELD_NON_NULLABLE_PATCH_KEYS:
                    if key in patch and patch[key] is None:
                        raise CommerceValidationError("SELLER_FORM_VALIDATION_ERROR", f"{key} cannot be null")

                merged = _ser_row(current)
                for k, v in patch.items():
                    if k in ("section_id", "parent_field_id") and v is not None:
                        merged[k] = str(v)
                    else:
                        merged[k] = v

                # Guard non-protected fields referenced by system_protected conditional rules
                if (
                    not merged["is_enabled"]
                    or merged["field_code"] != current["field_code"]
                    or merged["field_type"] != current["field_type"]
                ):
                    _assert_not_breaking_protected_dependency(
                        cur,
                        version_id=version_id,
                        target_field_codes={current["field_code"]},
                        target_parent_field_id=str(current["parent_field_id"]) if current["parent_field_id"] is not None else None,
                    )

                # Enforce protected-field invariants before full shape validation
                if current["system_protected"]:
                    if not merged["system_protected"]:
                        raise CommerceConflict(
                            "SELLER_FORM_PROTECTED_FIELD",
                            "Cannot remove system_protected flag from a protected field",
                        )
                    if not merged["is_enabled"]:
                        raise CommerceConflict(
                            "SELLER_FORM_PROTECTED_FIELD",
                            "Cannot disable a system-protected field",
                        )
                    if merged["field_code"] != current["field_code"]:
                        raise CommerceConflict(
                            "SELLER_FORM_PROTECTED_FIELD",
                            "Cannot rename field_code on a system-protected field",
                        )
                    if merged["field_type"] != current["field_type"]:
                        raise CommerceConflict(
                            "SELLER_FORM_PROTECTED_FIELD",
                            "Cannot change field_type on a system-protected field",
                        )
                    if current["requires_manual_verification"] and not merged["requires_manual_verification"]:
                        raise CommerceConflict(
                            "SELLER_FORM_PROTECTED_FIELD",
                            "Cannot disable manual verification on a system-protected field",
                        )
                    if SENSITIVITY_RANK[merged["sensitivity"]] < SENSITIVITY_RANK[current["sensitivity"]]:
                        raise CommerceConflict(
                            "SELLER_FORM_PROTECTED_FIELD",
                            "Cannot downgrade sensitivity classification on a system-protected field",
                        )
                    if REQUIREMENT_MODE_RANK[merged["requirement_mode"]] < REQUIREMENT_MODE_RANK[current["requirement_mode"]]:
                        raise CommerceConflict(
                            "SELLER_FORM_PROTECTED_FIELD",
                            "Cannot weaken requirement_mode on a system-protected field",
                        )
                    if (
                        current["requirement_mode"] == "CONDITIONAL"
                        and merged["requirement_mode"] == "CONDITIONAL"
                        and merged.get("required_rule_json") != current.get("required_rule_json")
                    ):
                        raise CommerceConflict(
                            "SELLER_FORM_PROTECTED_FIELD",
                            "Cannot modify required_rule_json on a system-protected CONDITIONAL field",
                        )
                    if (
                        merged.get("visibility_rule_json") is not None
                        and merged.get("visibility_rule_json") != current.get("visibility_rule_json")
                    ):
                        raise CommerceConflict(
                            "SELLER_FORM_PROTECTED_FIELD",
                            "Cannot add or weaken visibility_rule_json on a system-protected field",
                        )

                # Guard REPEATABLE_GROUP with children against breaking type/section/parent/disable/cardinality/visibility changes
                if current["field_type"] == "REPEATABLE_GROUP":
                    cur.execute(
                        """
                        SELECT COUNT(*) AS total_children,
                               COUNT(*) FILTER (WHERE system_protected = true) AS protected_children
                          FROM public.seller_registration_form_fields
                         WHERE parent_field_id = %s::uuid
                        """,
                        (field_id,),
                    )
                    c_stats = cur.fetchone()
                    has_children = int(c_stats["total_children"]) > 0
                    has_protected_children = int(c_stats["protected_children"]) > 0
                    if has_protected_children:
                        if not merged["is_enabled"]:
                            raise CommerceConflict(
                                "SELLER_FORM_PROTECTED_FIELD",
                                "Cannot disable a REPEATABLE_GROUP containing system-protected child fields",
                            )
                        if merged["requirement_mode"] == "OPTIONAL":
                            raise CommerceConflict(
                                "SELLER_FORM_PROTECTED_FIELD",
                                "Cannot set requirement_mode to OPTIONAL on a REPEATABLE_GROUP containing system-protected child fields",
                            )
                        if int((merged.get("validation_rules_json") or {}).get("min_items", 0)) < 1:
                            raise CommerceConflict(
                                "SELLER_FORM_PROTECTED_FIELD",
                                "Cannot set min_items < 1 on a REPEATABLE_GROUP containing system-protected child fields",
                            )
                        if merged["requirement_mode"] == "MANDATORY" and merged.get("visibility_rule_json") is not None:
                            raise CommerceConflict(
                                "SELLER_FORM_PROTECTED_FIELD",
                                "Cannot attach visibility_rule_json to a MANDATORY REPEATABLE_GROUP containing system-protected child fields",
                            )
                    if has_children and (
                        merged["field_type"] != "REPEATABLE_GROUP"
                        or str(merged["section_id"]) != str(current["section_id"])
                        or merged.get("parent_field_id") is not None
                    ):
                        raise CommerceConflict(
                            "SELLER_FORM_FIELD_CONFLICT",
                            "Cannot change field_type, section_id, or parent_field_id of a REPEATABLE_GROUP that has child fields",
                        )

                _assert_section_and_parent(
                    cur,
                    version_id=version_id,
                    section_id=str(merged["section_id"]),
                    parent_field_id=str(merged["parent_field_id"]) if merged.get("parent_field_id") is not None else None,
                    field_id=field_id,
                    require_enabled_ancestors=bool(merged.get("system_protected", False)),
                    require_unconditional_section=(
                        bool(merged.get("system_protected", False))
                        and merged.get("requirement_mode") == "MANDATORY"
                        and merged.get("parent_field_id") is None
                    ),
                )

                try:
                    validated = validate_complete_field_config(merged)
                except ValueError as exc:
                    raise CommerceValidationError("SELLER_FORM_VALIDATION_ERROR", str(exc)) from exc

                try:
                    cur.execute(
                        """
                        UPDATE public.seller_registration_form_fields
                           SET section_id = %s::uuid,
                               parent_field_id = %s::uuid,
                               field_code = %s,
                               field_label = %s,
                               field_type = %s,
                               requirement_mode = %s,
                               required_rule_json = %s,
                               visibility_rule_json = %s,
                               is_enabled = %s,
                               display_order = %s,
                               help_text = %s,
                               placeholder = %s,
                               options_json = %s,
                               min_length = %s,
                               max_length = %s,
                               min_value = %s,
                               max_value = %s,
                               regex_pattern = %s,
                               validation_rules_json = %s,
                               allowed_mime_types = %s,
                               max_file_size_bytes = %s,
                               requires_expiry_date = %s,
                               requires_manual_verification = %s,
                               verification_instructions = %s,
                               sensitivity = %s,
                               system_protected = %s,
                               updated_by = %s::uuid,
                               updated_at = NOW()
                         WHERE id = %s::uuid AND form_version_id = %s::uuid
                        RETURNING *
                        """,
                        (
                            str(validated["section_id"]),
                            str(validated["parent_field_id"]) if validated.get("parent_field_id") is not None else None,
                            validated["field_code"],
                            validated["field_label"],
                            validated["field_type"],
                            validated["requirement_mode"],
                            Json(validated["required_rule_json"]) if validated.get("required_rule_json") is not None else None,
                            Json(validated["visibility_rule_json"]) if validated.get("visibility_rule_json") is not None else None,
                            validated["is_enabled"],
                            validated["display_order"],
                            validated.get("help_text"),
                            validated.get("placeholder"),
                            Json(validated["options_json"]),
                            validated.get("min_length"),
                            validated.get("max_length"),
                            validated.get("min_value"),
                            validated.get("max_value"),
                            validated.get("regex_pattern"),
                            Json(validated["validation_rules_json"]),
                            Json(validated["allowed_mime_types"]),
                            validated.get("max_file_size_bytes"),
                            validated["requires_expiry_date"],
                            validated["requires_manual_verification"],
                            validated.get("verification_instructions"),
                            validated["sensitivity"],
                            validated["system_protected"],
                            actor_user_id,
                            field_id,
                            version_id,
                        ),
                    )
                except psycopg2.errors.UniqueViolation as exc:
                    raise _map_unique_violation(exc) from exc

                updated = dict(cur.fetchone())
                new_lock = _bump_version_lock(cur, version_id, actor_user_id)

                _write_audit(
                    cur,
                    form_version_id=version_id,
                    entity_type="FIELD",
                    entity_id=field_id,
                    actor_user_id=actor_user_id,
                    action="UPDATE",
                    old_values=_audit_snapshot(current, _FIELD_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _FIELD_AUDIT_FIELDS),
                    reason=reason,
                )

                out = _ser_row(updated)
                out["version_lock"] = new_lock
                return out
    finally:
        conn.close()


def reorder_fields(
    version_id: str,
    section_id: str,
    *,
    expected_version_lock: int,
    parent_field_id: Optional[str],
    field_ids: list[str],
    actor_user_id: Optional[str],
    reason: Optional[str] = None,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _lock_draft_version(cur, version_id, expected_version_lock)
                _assert_section_and_parent(
                    cur,
                    version_id=version_id,
                    section_id=section_id,
                    parent_field_id=parent_field_id,
                )

                if parent_field_id is None:
                    cur.execute(
                        """
                        SELECT id
                          FROM public.seller_registration_form_fields
                         WHERE form_version_id = %s::uuid
                           AND section_id = %s::uuid
                           AND parent_field_id IS NULL
                         ORDER BY display_order ASC, id ASC
                         FOR UPDATE
                        """,
                        (version_id, section_id),
                    )
                else:
                    cur.execute(
                        """
                        SELECT id
                          FROM public.seller_registration_form_fields
                         WHERE form_version_id = %s::uuid
                           AND section_id = %s::uuid
                           AND parent_field_id = %s::uuid
                         ORDER BY display_order ASC, id ASC
                         FOR UPDATE
                        """,
                        (version_id, section_id, parent_field_id),
                    )

                existing_ids = [str(r["id"]) for r in cur.fetchall()]
                if set(existing_ids) != set(field_ids) or len(existing_ids) != len(field_ids):
                    raise CommerceConflict(
                        "SELLER_FORM_FIELD_CONFLICT",
                        "field_ids must match the exact set of fields in this section/group scope",
                    )

                for idx, fid in enumerate(field_ids):
                    cur.execute(
                        """
                        UPDATE public.seller_registration_form_fields
                           SET display_order = %s,
                               updated_by = %s::uuid,
                               updated_at = NOW()
                         WHERE id = %s::uuid AND form_version_id = %s::uuid
                        """,
                        (idx, actor_user_id, fid, version_id),
                    )

                new_lock = _bump_version_lock(cur, version_id, actor_user_id)

                _write_audit(
                    cur,
                    form_version_id=version_id,
                    entity_type="SECTION",
                    entity_id=section_id,
                    actor_user_id=actor_user_id,
                    action="REORDER",
                    old_values={"parent_field_id": parent_field_id, "field_ids": existing_ids},
                    new_values={"parent_field_id": parent_field_id, "field_ids": field_ids, "version_lock": new_lock},
                    reason=reason,
                )

                return _get_version_tree_in_cur(cur, version_id)
    finally:
        conn.close()


def delete_field(
    version_id: str,
    field_id: str,
    *,
    expected_version_lock: int,
    actor_user_id: Optional[str],
    reason: Optional[str] = None,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _lock_draft_version(cur, version_id, expected_version_lock)

                cur.execute(
                    """
                    SELECT *
                      FROM public.seller_registration_form_fields
                     WHERE id = %s::uuid AND form_version_id = %s::uuid
                     FOR UPDATE
                    """,
                    (field_id, version_id),
                )
                row = cur.fetchone()
                if not row:
                    raise CommerceNotFound("SELLER_FORM_FIELD_NOT_FOUND", "Form field not found in draft version")
                current = dict(row)

                if current["system_protected"]:
                    raise CommerceConflict(
                        "SELLER_FORM_PROTECTED_FIELD",
                        "System-protected fields cannot be deleted",
                    )

                _assert_not_breaking_protected_dependency(
                    cur,
                    version_id=version_id,
                    target_field_codes={current["field_code"]},
                    target_parent_field_id=str(current["parent_field_id"]) if current["parent_field_id"] is not None else None,
                )

                if current["field_type"] == "REPEATABLE_GROUP":
                    cur.execute(
                        """
                        SELECT 1
                          FROM public.seller_registration_form_fields
                         WHERE parent_field_id = %s::uuid AND system_protected = true
                         LIMIT 1
                        """,
                        (field_id,),
                    )
                    if cur.fetchone():
                        raise CommerceConflict(
                            "SELLER_FORM_PROTECTED_FIELD",
                            "Cannot delete REPEATABLE_GROUP containing system-protected child fields",
                        )

                cur.execute(
                    """
                    DELETE FROM public.seller_registration_form_fields
                     WHERE id = %s::uuid AND form_version_id = %s::uuid
                    """,
                    (field_id, version_id),
                )
                new_lock = _bump_version_lock(cur, version_id, actor_user_id)

                _write_audit(
                    cur,
                    form_version_id=version_id,
                    entity_type="FIELD",
                    entity_id=field_id,
                    actor_user_id=actor_user_id,
                    action="DELETE",
                    old_values=_audit_snapshot(current, _FIELD_AUDIT_FIELDS),
                    new_values=None,
                    reason=reason,
                )

                return {"deleted": True, "field_id": field_id, "version_lock": new_lock}
    finally:
        conn.close()


# ---------------------------------------------------------------------------
# Audit Log Listing
# ---------------------------------------------------------------------------

def list_audit_logs(
    version_id: str,
    *,
    entity_type: Optional[str] = None,
    entity_id: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT 1 FROM public.seller_registration_form_versions WHERE id = %s::uuid",
                (version_id,),
            )
            if not cur.fetchone():
                raise CommerceNotFound("SELLER_FORM_VERSION_NOT_FOUND", "Seller registration form version not found")

            clauses = ["form_version_id = %s::uuid"]
            params: list[Any] = [version_id]
            if entity_type is not None:
                clauses.append("entity_type = %s")
                params.append(entity_type)
            if entity_id is not None:
                clauses.append("entity_id = %s::uuid")
                params.append(entity_id)

            where_sql = " AND ".join(clauses)
            cur.execute(
                f"SELECT COUNT(*) AS cnt FROM public.seller_registration_form_audit_log WHERE {where_sql}",
                params,
            )
            total = int(cur.fetchone()["cnt"])

            cur.execute(
                f"""
                SELECT *
                  FROM public.seller_registration_form_audit_log
                 WHERE {where_sql}
                 ORDER BY created_at DESC, id DESC
                 LIMIT %s OFFSET %s
                """,
                [*params, limit, offset],
            )
            items = [_ser_row(dict(r)) for r in cur.fetchall()]
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()


# ---------------------------------------------------------------------------
# Phase O.3B Atomic Publication & Previous-Version Archival
# ---------------------------------------------------------------------------

def publish_draft_version(
    version_id: str,
    *,
    expected_version_lock: int,
    actor_user_id: Optional[str],
    reason: Optional[str] = None,
) -> dict[str, Any]:
    """Validate and atomically publish a DRAFT version, archiving any previous PUBLISHED active version."""
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                # Deterministic lock order matching create_draft_version:
                # 1) read form_code (non-locking) -> 2) pg_advisory_xact_lock -> 3) row FOR UPDATE locks
                cur.execute(
                    "SELECT form_code FROM public.seller_registration_form_versions WHERE id = %s::uuid",
                    (version_id,),
                )
                fc_row = cur.fetchone()
                if not fc_row:
                    raise CommerceNotFound("SELLER_FORM_VERSION_NOT_FOUND", "Seller registration form version not found")
                form_code = fc_row["form_code"]

                cur.execute(
                    "SELECT pg_advisory_xact_lock(hashtext(%s))",
                    (f"seller_form:{form_code}",),
                )

                current = _lock_draft_version(cur, version_id, expected_version_lock)

                tree = _get_version_tree_in_cur(cur, version_id)
                validation = validate_form_schema_for_publish(tree)
                if not validation["is_publishable"]:
                    summary = "; ".join(e["message"] for e in validation["errors"][:5])
                    raise CommerceValidationError(
                        "SELLER_FORM_PUBLISH_VALIDATION_FAILED",
                        f"Form version failed publish validation ({len(validation['errors'])} error(s)): {summary}",
                    )

                schema_sha256 = compute_form_schema_sha256(tree)

                # Archive any currently active PUBLISHED version for this form_code atomically
                cur.execute(
                    """
                    SELECT *
                      FROM public.seller_registration_form_versions
                     WHERE form_code = %s
                       AND status = 'PUBLISHED'
                       AND is_active = true
                     ORDER BY id ASC
                     FOR UPDATE
                    """,
                    (form_code,),
                )
                prev_rows = [dict(r) for r in cur.fetchall()]
                archived_prev_ids: list[str] = []
                for prev in prev_rows:
                    prev_id = str(prev["id"])
                    cur.execute(
                        """
                        UPDATE public.seller_registration_form_versions
                           SET status = 'ARCHIVED',
                               is_active = false,
                               archived_at = NOW(),
                               version_lock = version_lock + 1,
                               updated_by = %s::uuid,
                               updated_at = NOW()
                         WHERE id = %s::uuid
                        RETURNING *
                        """,
                        (actor_user_id, prev_id),
                    )
                    archived_prev = dict(cur.fetchone())
                    archived_prev_ids.append(prev_id)
                    _write_audit(
                        cur,
                        form_version_id=prev_id,
                        entity_type="FORM_VERSION",
                        entity_id=prev_id,
                        actor_user_id=actor_user_id,
                        action="ARCHIVE",
                        old_values=_audit_snapshot(prev, _VERSION_AUDIT_FIELDS),
                        new_values={
                            **_audit_snapshot(archived_prev, _VERSION_AUDIT_FIELDS),
                            "superseded_by_version_id": version_id,
                        },
                        reason=reason or f"Superseded by v{current['version_number']}",
                    )

                # Promote target DRAFT -> PUBLISHED (is_active = true, immutable schema_sha256)
                cur.execute(
                    """
                    UPDATE public.seller_registration_form_versions
                       SET status = 'PUBLISHED',
                           is_active = true,
                           schema_sha256 = %s,
                           published_by = %s::uuid,
                           published_at = NOW(),
                           version_lock = version_lock + 1,
                           updated_by = %s::uuid,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (schema_sha256, actor_user_id, actor_user_id, version_id),
                )
                published = dict(cur.fetchone())

                section_count = len(tree.get("sections") or [])
                field_count = sum(
                    len(s.get("fields") or [])
                    + sum(len(f.get("children") or []) for f in (s.get("fields") or []))
                    for s in (tree.get("sections") or [])
                )

                _write_audit(
                    cur,
                    form_version_id=version_id,
                    entity_type="FORM_VERSION",
                    entity_id=version_id,
                    actor_user_id=actor_user_id,
                    action="PUBLISH",
                    old_values=_audit_snapshot(current, _VERSION_AUDIT_FIELDS),
                    new_values={
                        **_audit_snapshot(published, _VERSION_AUDIT_FIELDS),
                        "schema_sha256": schema_sha256,
                        "archived_previous_version_ids": archived_prev_ids,
                        "section_count": section_count,
                        "field_count": field_count,
                    },
                    reason=reason,
                )

                out = _get_version_tree_in_cur(cur, version_id)
                out["archived_previous_version_ids"] = archived_prev_ids
                return out
    finally:
        conn.close()
