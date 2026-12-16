"""PostgreSQL repository for Phase O.3C — Seller Registration Application Foundation.

Pins each applicant's draft application immutably to the active PUBLISHED form version,
encrypts all RESTRICTED / SECURE_TEXT answers with versioned AES-256-GCM in a dedicated table,
enforces strict applicant ownership + optimistic locking, and blocks final submission until
Phase O.4 document storage and identity verification are integrated.
"""
from __future__ import annotations

import os
from datetime import date, datetime
from typing import Any, Optional
from uuid import UUID

import psycopg2
from psycopg2.extras import Json, RealDictCursor

from repositories.commerce_catalog import (
    CommerceConflict,
    CommerceError,
    CommerceNotFound,
    CommerceValidationError,
)
from repositories.commerce_seller_form import _get_version_tree_in_cur
from repositories.profiles import _get_connection
from services.commerce_document_scanner import is_document_eligible_for_workflow
from services.commerce_field_encryption import (
    DecryptionError,
    EncryptionUnavailableError,
    decrypt_sensitive_value,
    encrypt_sensitive_value,
)
from services.commerce_seller_form_rules import evaluate_form_submission

SUBMISSION_BLOCKED_REASON = (
    "Final submission is blocked until mandatory document upload and identity-verification "
    "integration (Phase O.4) are enabled."
)
_EDITABLE_STATUSES = frozenset({"DRAFT", "CHANGES_REQUESTED"})


def _ser_val(v: Any) -> Any:
    if isinstance(v, UUID):
        return str(v)
    if isinstance(v, datetime):
        return v.isoformat()
    return v


def _ser_row(row: dict[str, Any]) -> dict[str, Any]:
    return {k: _ser_val(v) for k, v in row.items()}


def _is_sensitive_field(fld: dict[str, Any]) -> bool:
    return fld["field_type"] == "SECURE_TEXT" or fld.get("sensitivity") in ("PERSONAL", "RESTRICTED")


def _effective_sensitivity(fld: dict[str, Any]) -> str:
    if fld["field_type"] == "SECURE_TEXT" or fld.get("sensitivity") == "RESTRICTED":
        return "RESTRICTED"
    return "PERSONAL"


def _is_transient_field(fld: dict[str, Any]) -> bool:
    return bool((fld.get("validation_rules_json") or {}).get("is_transient", False))


def _is_masked_placeholder(val: Any) -> bool:
    return isinstance(val, str) and (
        val == "***REDACTED***" or val.startswith("****") or val.startswith("***RESTRICTED_")
    )


def _reject_or_restore_masked_inputs(
    version_tree: dict[str, Any],
    partial_answers: dict[str, Any],
    *,
    hydrated: Optional[dict[str, Any]] = None,
    existing_masked: Optional[dict[str, str]] = None,
) -> dict[str, Any]:
    """Prevent masked placeholders from overwriting encrypted secrets or being saved as new secrets."""
    top_specs = {
        f["field_code"]: f
        for s in (version_tree.get("sections") or [])
        for f in (s.get("fields") or [])
    }
    cleaned = dict(partial_answers)
    for k, v in partial_answers.items():
        if v is None:
            continue
        spec = top_specs.get(k)
        if not spec:
            continue
        if spec["field_type"] == "REPEATABLE_GROUP" and isinstance(v, list):
            child_specs = {c["field_code"]: c for c in (spec.get("children") or [])}
            hyd_list = (hydrated or {}).get(k) if isinstance((hydrated or {}).get(k), list) else []
            new_list = []
            for idx, item in enumerate(v):
                if not isinstance(item, dict):
                    new_list.append(item)
                    continue
                new_item = dict(item)
                hyd_item = hyd_list[idx] if idx < len(hyd_list) and isinstance(hyd_list[idx], dict) else {}
                for ccode, cval in item.items():
                    cspec = child_specs.get(ccode)
                    if not cspec or not _is_sensitive_field(cspec):
                        continue
                    fpath = f"{k}[{idx}].{ccode}"
                    if existing_masked and cval == existing_masked.get(fpath) and ccode in hyd_item:
                        new_item[ccode] = hyd_item[ccode]
                    elif _is_masked_placeholder(cval):
                        raise CommerceValidationError(
                            "SELLER_APP_VALIDATION_FAILED",
                            f"Sensitive field '{fpath}' cannot be set to a masked placeholder",
                        )
                new_list.append(new_item)
            cleaned[k] = new_list
        elif _is_sensitive_field(spec):
            if existing_masked and v == existing_masked.get(k) and hydrated and k in hydrated:
                cleaned[k] = hydrated[k]
            elif _is_masked_placeholder(v):
                raise CommerceValidationError(
                    "SELLER_APP_VALIDATION_FAILED",
                    f"Sensitive field '{k}' cannot be set to a masked placeholder",
                )
    return cleaned


def _sanitize_form_for_applicant(version_tree: dict[str, Any]) -> dict[str, Any]:
    """Expose only active published schema fields needed by applicants (strip admin-only metadata)."""

    def _clean_field(f: dict[str, Any]) -> dict[str, Any]:
        out: dict[str, Any] = {
            "field_code": f["field_code"],
            "field_label": f["field_label"],
            "field_type": f["field_type"],
            "requirement_mode": f["requirement_mode"],
            "required_rule_json": f.get("required_rule_json"),
            "visibility_rule_json": f.get("visibility_rule_json"),
            "display_order": f["display_order"],
            "help_text": f.get("help_text"),
            "placeholder": f.get("placeholder"),
            "options_json": [o for o in (f.get("options_json") or []) if o.get("is_enabled", True)],
            "min_length": f.get("min_length"),
            "max_length": f.get("max_length"),
            "min_value": f.get("min_value"),
            "max_value": f.get("max_value"),
            "regex_pattern": f.get("regex_pattern"),
            "validation_rules_json": f.get("validation_rules_json") or {},
            "allowed_mime_types": f.get("allowed_mime_types") or [],
            "max_file_size_bytes": f.get("max_file_size_bytes"),
            "requires_expiry_date": bool(f.get("requires_expiry_date", False)),
            "sensitivity": f["sensitivity"],
        }
        if f["field_type"] == "REPEATABLE_GROUP":
            out["children"] = [_clean_field(c) for c in (f.get("children") or []) if c.get("is_enabled", True)]
        return out

    sections = []
    for s in version_tree.get("sections") or []:
        if not s.get("is_enabled", True):
            continue
        sections.append(
            {
                "section_code": s["section_code"],
                "title": s["title"],
                "description": s.get("description"),
                "display_order": s["display_order"],
                "visibility_rule_json": s.get("visibility_rule_json"),
                "fields": [_clean_field(f) for f in (s.get("fields") or []) if f.get("is_enabled", True)],
            }
        )

    return {
        "form_version_id": version_tree["id"],
        "form_code": version_tree["form_code"],
        "version_number": version_tree["version_number"],
        "title": version_tree["title"],
        "description": version_tree.get("description"),
        "schema_sha256": version_tree["schema_sha256"],
        "published_at": version_tree.get("published_at"),
        "sections": sections,
    }


def _compute_completeness(evaluation: dict[str, Any]) -> dict[str, Any]:
    req_fields = [f for f in evaluation.get("fields") or [] if f.get("visible") and f.get("required")]
    missing_top = {
        m["field_code"]
        for m in (evaluation.get("missing_fields") or [])
        if "[" not in m["field_code"]
    }
    quarantined_top = {
        q["field_code"]
        for q in (evaluation.get("quarantined_fields") or [])
        if "[" not in q["field_code"]
    }
    total_req = len(req_fields)
    completed_req = sum(
        1 for f in req_fields if f["field_code"] not in missing_top and f["field_code"] not in quarantined_top
    )
    pct = 100 if total_req == 0 else int((completed_req * 100) // total_req)
    return {
        "is_complete": bool(evaluation.get("is_valid", False)),
        "total_required_fields": total_req,
        "completed_required_fields": completed_req,
        "completion_percent": pct,
        "missing_count": len(evaluation.get("missing_fields") or []),
        "invalid_count": len(evaluation.get("invalid_fields") or []),
        "hidden_count": len(evaluation.get("hidden_fields") or []),
        "quarantined_count": len(evaluation.get("quarantined_fields") or []),
        "unknown_count": len(evaluation.get("unknown_fields") or []),
    }


def _enforce_document_field_boundaries(
    version_tree: dict[str, Any],
    partial_answers: dict[str, Any],
    *,
    hydrated: Optional[dict[str, Any]] = None,
    existing_masked: Optional[dict[str, str]] = None,
) -> dict[str, Any]:
    """Prevent generic POST/PATCH from injecting, spoofing, or clearing DOCUMENT/IMAGE references."""
    top_specs = {
        f["field_code"]: f
        for s in (version_tree.get("sections") or [])
        for f in (s.get("fields") or [])
    }
    cleaned = dict(partial_answers)
    for k, v in partial_answers.items():
        spec = top_specs.get(k)
        if not spec:
            continue
        if spec["field_type"] in ("DOCUMENT", "IMAGE"):
            if hydrated is None:
                if v is not None:
                    raise CommerceValidationError(
                        "SELLER_APP_VALIDATION_FAILED",
                        f"Document field '{k}' must be uploaded via document endpoints",
                    )
            else:
                if k in hydrated and (v == hydrated[k] or (existing_masked and v == existing_masked.get(k))):
                    cleaned[k] = hydrated[k]
                elif k not in hydrated and v is None:
                    continue
                else:
                    raise CommerceValidationError(
                        "SELLER_APP_VALIDATION_FAILED",
                        f"Document field '{k}' must be managed via document endpoints",
                    )
        elif spec["field_type"] == "REPEATABLE_GROUP" and isinstance(v, list):
            child_specs = {c["field_code"]: c for c in (spec.get("children") or [])}
            doc_children = {cc for cc, cs in child_specs.items() if cs["field_type"] in ("DOCUMENT", "IMAGE")}
            if not doc_children:
                continue
            hyd_by_iid: dict[str, dict[str, Any]] = {}
            if hydrated and isinstance(hydrated.get(k), list):
                for hitem in hydrated[k]:
                    if isinstance(hitem, dict) and hitem.get("_item_id"):
                        hyd_by_iid[hitem["_item_id"]] = hitem
            new_list = []
            for idx, item in enumerate(v):
                if not isinstance(item, dict):
                    new_list.append(item)
                    continue
                new_item = dict(item)
                iid = item.get("_item_id")
                hitem = hyd_by_iid.get(iid, {}) if isinstance(iid, str) else {}
                for cc in doc_children:
                    if cc in item:
                        cval = item[cc]
                        if hydrated is None:
                            if cval is not None:
                                raise CommerceValidationError(
                                    "SELLER_APP_VALIDATION_FAILED",
                                    f"Document field '{k}[{idx}].{cc}' must be uploaded via document endpoints",
                                )
                        else:
                            if cc in hitem and (
                                cval == hitem[cc]
                                or (
                                    isinstance(cval, str)
                                    and cval in ("***REDACTED***", "***RESTRICTED_OBJECT***")
                                )
                            ):
                                new_item[cc] = hitem[cc]
                            elif cc not in hitem and cval is None:
                                new_item.pop(cc, None)
                            else:
                                raise CommerceValidationError(
                                    "SELLER_APP_VALIDATION_FAILED",
                                    f"Document field '{k}[{idx}].{cc}' must be managed via document endpoints",
                                )
                    elif cc in hitem:
                        new_item[cc] = hitem[cc]
                new_list.append(new_item)
            cleaned[k] = new_list
    return cleaned


def _split_and_encrypt_answers(
    application_id: str,
    version_tree: dict[str, Any],
    raw_normalized: dict[str, Any],
) -> tuple[dict[str, Any], list[tuple[str, str, str, dict[str, str]]]]:
    """Split normalized answers into plaintext non-sensitive JSON and AES-256-GCM encrypted rows."""
    top_specs: dict[str, dict[str, Any]] = {}
    for s in version_tree.get("sections") or []:
        for f in s.get("fields") or []:
            top_specs[f["field_code"]] = f

    plain_json: dict[str, Any] = {}
    encrypted_rows: list[tuple[str, str, str, dict[str, str]]] = []

    try:
        for fcode, val in raw_normalized.items():
            spec = top_specs.get(fcode)
            if not spec or _is_transient_field(spec):
                continue

            if spec["field_type"] == "REPEATABLE_GROUP" and isinstance(val, list):
                child_specs = {c["field_code"]: c for c in (spec.get("children") or [])}
                plain_items: list[dict[str, Any]] = []
                for idx, item in enumerate(val):
                    if not isinstance(item, dict):
                        continue
                    plain_item: dict[str, Any] = {}
                    for ccode, cval in item.items():
                        if ccode == "_item_id":
                            plain_item["_item_id"] = cval
                            continue
                        cspec = child_specs.get(ccode)
                        if not cspec or _is_transient_field(cspec):
                            continue
                        if _is_sensitive_field(cspec):
                            fpath = f"{fcode}[{idx}].{ccode}"
                            env = encrypt_sensitive_value(
                                cval,
                                application_id=application_id,
                                field_path=fpath,
                                field_type=cspec["field_type"],
                            )
                            encrypted_rows.append((fpath, ccode, _effective_sensitivity(cspec), env))
                        else:
                            plain_item[ccode] = cval
                    plain_items.append(plain_item)
                plain_json[fcode] = plain_items
                continue

            if _is_sensitive_field(spec):
                env = encrypt_sensitive_value(
                    val,
                    application_id=application_id,
                    field_path=fcode,
                    field_type=spec["field_type"],
                )
                encrypted_rows.append((fcode, fcode, _effective_sensitivity(spec), env))
            else:
                plain_json[fcode] = val
    except EncryptionUnavailableError as exc:
        raise CommerceError("SELLER_APP_ENCRYPTION_UNAVAILABLE", str(exc), status_code=503) from exc

    return plain_json, encrypted_rows


def _hydrate_decrypted_answers(
    application_id: str,
    plain_answers: dict[str, Any],
    sensitive_rows: list[dict[str, Any]],
) -> dict[str, Any]:
    """Reconstruct complete in-memory answers (for evaluation/merge only; never returned directly)."""
    merged = {
        k: ([dict(i) for i in v] if isinstance(v, list) else v)
        for k, v in (plain_answers or {}).items()
    }
    try:
        for row in sensitive_rows:
            fpath = row["field_path"]
            val = decrypt_sensitive_value(row, application_id=application_id, field_path=fpath)
            if "[" in fpath and "]." in fpath:
                prefix, ccode = fpath.split("].", 1)
                gcode, idx_str = prefix.split("[", 1)
                idx = int(idx_str)
                arr = merged.setdefault(gcode, [])
                while len(arr) <= idx:
                    arr.append({})
                arr[idx][ccode] = val
            else:
                merged[fpath] = val
    except (EncryptionUnavailableError, DecryptionError) as exc:
        raise CommerceError("SELLER_APP_ENCRYPTION_UNAVAILABLE", str(exc), status_code=503) from exc
    return merged


def _extract_nested_path(answers: Optional[dict[str, Any]], fpath: str) -> tuple[bool, Any]:
    if not answers:
        return False, None
    if "[" in fpath and "]." in fpath:
        prefix, ccode = fpath.split("].", 1)
        gcode, idx_str = prefix.split("[", 1)
        try:
            idx = int(idx_str)
        except ValueError:
            return False, None
        arr = answers.get(gcode)
        if isinstance(arr, list) and 0 <= idx < len(arr) and isinstance(arr[idx], dict) and ccode in arr[idx]:
            return True, arr[idx][ccode]
        return False, None
    if fpath in answers:
        return True, answers[fpath]
    return False, None


def _build_masked_answers(
    plain_answers: dict[str, Any],
    sensitive_rows: list[dict[str, Any]],
    *,
    decrypted_answers: Optional[dict[str, Any]] = None,
    unmask_personal: bool = False,
) -> dict[str, Any]:
    """Return non-restricted values + masked_preview for restricted fields (owner PERSONAL plaintext when requested)."""
    masked = {
        k: ([dict(i) for i in v] if isinstance(v, list) else v)
        for k, v in (plain_answers or {}).items()
    }
    for row in sensitive_rows:
        fpath = row["field_path"]
        preview = row["masked_preview"]
        if unmask_personal and row.get("sensitivity") == "PERSONAL" and decrypted_answers is not None:
            found, real_val = _extract_nested_path(decrypted_answers, fpath)
            if found:
                preview = real_val
        if "[" in fpath and "]." in fpath:
            prefix, ccode = fpath.split("].", 1)
            gcode, idx_str = prefix.split("[", 1)
            idx = int(idx_str)
            arr = masked.setdefault(gcode, [])
            while len(arr) <= idx:
                arr.append({})
            arr[idx][ccode] = preview
        else:
            masked[fpath] = preview
    return masked


def _write_app_audit(
    cur,
    *,
    application_id: str,
    actor_user_id: Optional[str],
    action: str,
    old_status: Optional[str] = None,
    new_status: Optional[str] = None,
    changed_field_paths: Optional[list[str]] = None,
    details: Optional[dict[str, Any]] = None,
) -> None:
    cur.execute(
        """
        INSERT INTO public.seller_registration_application_audit_log (
            application_id, actor_user_id, action, old_status, new_status,
            changed_field_paths, details_json
        )
        VALUES (%s::uuid, %s::uuid, %s, %s, %s, %s, %s)
        """,
        (
            application_id,
            actor_user_id,
            action,
            old_status,
            new_status,
            Json(sorted(set(changed_field_paths or []))),
            Json(details or {}),
        ),
    )


def _changed_answer_paths(before: dict[str, Any], after: dict[str, Any]) -> list[str]:
    changed: list[str] = []
    for k in set(before.keys()) | set(after.keys()):
        bval, aval = before.get(k), after.get(k)
        if isinstance(bval, list) or isinstance(aval, list):
            b_by_id = {it.get("_item_id"): it for it in (bval or []) if isinstance(it, dict) and it.get("_item_id")}
            a_by_id = {it.get("_item_id"): it for it in (aval or []) if isinstance(it, dict) and it.get("_item_id")}
            for iid in set(b_by_id.keys()) | set(a_by_id.keys()):
                bi, ai = b_by_id.get(iid, {}), a_by_id.get(iid, {})
                for ck in set(bi.keys()) | set(ai.keys()):
                    if ck != "_item_id" and bi.get(ck) != ai.get(ck):
                        changed.append(f"{k}[{iid}].{ck}")
            if bval != aval:
                changed.append(k)
        elif bval != aval:
            changed.append(k)
    return sorted(set(changed))


def _fetch_applicant_corrections(
    cur,
    *,
    application_id: str,
    status: str,
) -> tuple[list[dict[str, Any]], Optional[str]]:
    """Return applicant-safe field/document correction items and overall correction reason."""
    cur.execute(
        """
        SELECT EXISTS (
            SELECT 1 FROM information_schema.tables
             WHERE table_schema = 'public' AND table_name = 'seller_registration_application_verifications'
        )
        """
    )
    if not cur.fetchone()["exists"]:
        return [], None

    cur.execute(
        """
        SELECT target_type, field_path, document_id, status, notes, reviewed_at
          FROM public.seller_registration_application_verifications
         WHERE application_id = %s::uuid
           AND status = 'CORRECTION_REQUIRED'
         ORDER BY target_type ASC, field_path ASC
        """,
        (application_id,),
    )
    corrections = [_ser_row(dict(r)) for r in cur.fetchall()]

    correction_reason: Optional[str] = None
    if status == "CHANGES_REQUESTED":
        cur.execute(
            """
            SELECT details_json->>'reason' AS reason
              FROM public.seller_registration_application_audit_log
             WHERE application_id = %s::uuid
               AND action = 'CORRECTION_REQUESTED'
             ORDER BY created_at DESC, id DESC
             LIMIT 1
            """,
            (application_id,),
        )
        r_row = cur.fetchone()
        if r_row and r_row.get("reason"):
            correction_reason = str(r_row["reason"])

    return corrections, correction_reason


def _compute_submission_readiness(
    cur,
    *,
    application_id: str,
    applicant_user_id: str,
    status: str,
    is_valid: bool,
    is_complete: bool,
    evaluation: Optional[dict[str, Any]] = None,
    corrections: Optional[list[dict[str, Any]]] = None,
) -> tuple[bool, Optional[str]]:
    if status not in _EDITABLE_STATUSES:
        return False, None

    if not is_valid or not is_complete:
        if evaluation is not None:
            all_errs = (
                (evaluation.get("missing_fields") or [])
                + (evaluation.get("invalid_fields") or [])
                + (evaluation.get("hidden_fields") or [])
                + (evaluation.get("quarantined_fields") or [])
                + [{"message": f"Unknown field '{u}'"} for u in (evaluation.get("unknown_fields") or [])]
            )
            if all_errs:
                return False, "; ".join(e["message"] for e in all_errs[:5])
        return False, "Application validation and completeness checks must pass before submission"

    doc_issues = _check_active_documents_ready(cur, application_id)
    if doc_issues:
        return False, doc_issues[0]

    if status == "CHANGES_REQUESTED":
        if corrections is None:
            corrections, _ = _fetch_applicant_corrections(cur, application_id=application_id, status=status)
        if corrections:
            paths = [c["field_path"] for c in corrections[:5]]
            return False, f"Corrections still required for: {', '.join(paths)}"
        return True, None

    prereq_blockers = _evaluate_submission_prerequisites(cur, applicant_user_id)
    if prereq_blockers:
        return False, prereq_blockers[0]
    return True, None


def _format_application_response(
    app_row: dict[str, Any],
    sensitive_rows: list[dict[str, Any]],
    evaluation: dict[str, Any],
    completeness: dict[str, Any],
    *,
    can_submit: bool = False,
    submission_blocked_reason: Optional[str] = None,
    corrections: Optional[list[dict[str, Any]]] = None,
    correction_reason: Optional[str] = None,
    decrypted_answers: Optional[dict[str, Any]] = None,
    unmask_personal: bool = False,
) -> dict[str, Any]:
    out = _ser_row(app_row)
    out.pop("answers_json", None)
    out.pop("completeness_json", None)
    out["answers"] = _build_masked_answers(
        app_row.get("answers_json") or {},
        sensitive_rows,
        decrypted_answers=decrypted_answers,
        unmask_personal=unmask_personal,
    )
    out["completeness"] = completeness
    out["validation"] = {
        "is_valid": evaluation["is_valid"],
        "missing_fields": evaluation["missing_fields"],
        "invalid_fields": evaluation["invalid_fields"],
        "hidden_fields": evaluation["hidden_fields"],
        "quarantined_fields": evaluation.get("quarantined_fields") or [],
        "unknown_fields": evaluation["unknown_fields"],
    }
    out["corrections"] = corrections if corrections is not None else []
    out["correction_reason"] = correction_reason
    out["can_submit"] = can_submit
    out["submission_blocked_reason"] = submission_blocked_reason
    return out


# ---------------------------------------------------------------------------
# Public / Applicant Operations
# ---------------------------------------------------------------------------

def get_active_published_form(form_code: str = "seller_registration") -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id::text AS id
                  FROM public.seller_registration_form_versions
                 WHERE form_code = %s
                   AND status = 'PUBLISHED'
                   AND is_active = true
                 LIMIT 1
                """,
                (form_code.strip().lower(),),
            )
            row = cur.fetchone()
            if not row:
                raise CommerceNotFound(
                    "SELLER_APP_FORM_UNAVAILABLE",
                    f"No active published registration form is available for '{form_code}'",
                )
            tree = _get_version_tree_in_cur(cur, row["id"])
            return _sanitize_form_for_applicant(tree)
    finally:
        conn.close()


def get_pinned_application_form(application_id: str, applicant_user_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT form_version_id::text AS form_version_id
                  FROM public.seller_registration_applications
                 WHERE id = %s::uuid AND applicant_user_id = %s::uuid
                """,
                (application_id, applicant_user_id),
            )
            row = cur.fetchone()
            if not row:
                raise CommerceNotFound("SELLER_APP_NOT_FOUND", "Seller registration application not found")
            tree = _get_version_tree_in_cur(cur, str(row["form_version_id"]))
            return _sanitize_form_for_applicant(tree)
    finally:
        conn.close()


def create_application(
    applicant_user_id: str,
    *,
    form_code: str = "seller_registration",
    initial_answers: Optional[dict[str, Any]] = None,
) -> dict[str, Any]:
    answers_in = dict(initial_answers or {})
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT pg_advisory_xact_lock(hashtext(%s))",
                    (f"seller_app:{applicant_user_id}:{form_code}",),
                )

                cur.execute(
                    """
                    SELECT id::text AS id, version_number, schema_sha256
                      FROM public.seller_registration_form_versions
                     WHERE form_code = %s
                       AND status = 'PUBLISHED'
                       AND is_active = true
                     LIMIT 1
                    """,
                    (form_code,),
                )
                ver = cur.fetchone()
                if not ver:
                    raise CommerceNotFound(
                        "SELLER_APP_FORM_UNAVAILABLE",
                        f"No active published registration form is available for '{form_code}'",
                    )

                tree = _get_version_tree_in_cur(cur, ver["id"])
                answers_in = _enforce_document_field_boundaries(tree, answers_in)
                answers_in = _reject_or_restore_masked_inputs(tree, answers_in)
                evaluation = evaluate_form_submission(tree, answers_in, include_raw_normalized=True)
                draft_errors = (
                    evaluation["invalid_fields"]
                    + evaluation["hidden_fields"]
                    + [{"field_code": u, "message": f"Unknown field '{u}'"} for u in evaluation["unknown_fields"]]
                )
                if draft_errors:
                    summary = "; ".join(e["message"] for e in draft_errors[:5])
                    raise CommerceValidationError("SELLER_APP_VALIDATION_FAILED", summary)

                completeness = _compute_completeness(evaluation)

                try:
                    cur.execute(
                        """
                        INSERT INTO public.seller_registration_applications (
                            applicant_user_id, form_code, form_version_id,
                            form_version_number, form_schema_sha256,
                            status, answers_json, completeness_json, version
                        )
                        VALUES (%s::uuid, %s, %s::uuid, %s, %s, 'DRAFT', '{}'::jsonb, %s, 1)
                        RETURNING *
                        """,
                        (
                            applicant_user_id,
                            form_code,
                            ver["id"],
                            ver["version_number"],
                            ver["schema_sha256"],
                            Json(completeness),
                        ),
                    )
                except psycopg2.errors.UniqueViolation as exc:
                    raise CommerceConflict(
                        "SELLER_APP_ALREADY_OPEN",
                        "An open seller registration application already exists for this user",
                    ) from exc

                app_row = dict(cur.fetchone())
                app_id = str(app_row["id"])

                raw_norm = evaluation.get("_internal_normalized_answers") or {}
                plain_json, enc_rows = _split_and_encrypt_answers(app_id, tree, raw_norm)

                cur.execute(
                    """
                    UPDATE public.seller_registration_applications
                       SET answers_json = %s,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (Json(plain_json), app_id),
                )
                app_row = dict(cur.fetchone())

                sensitive_saved: list[dict[str, Any]] = []
                for fpath, fcode, sens_level, env in enc_rows:
                    cur.execute(
                        """
                        INSERT INTO public.seller_registration_application_sensitive_values (
                            application_id, field_path, field_code, sensitivity,
                            key_version, algorithm, nonce_b64, ciphertext_b64, masked_preview
                        )
                        VALUES (%s::uuid, %s, %s, %s, %s, %s, %s, %s, %s)
                        RETURNING *
                        """,
                        (
                            app_id,
                            fpath,
                            fcode,
                            sens_level,
                            env["key_version"],
                            env["algorithm"],
                            env["nonce_b64"],
                            env["ciphertext_b64"],
                            env["masked_preview"],
                        ),
                    )
                    sensitive_saved.append(dict(cur.fetchone()))

                changed_paths = sorted(set(plain_json.keys()) | {r[0] for r in enc_rows})
                _write_app_audit(
                    cur,
                    application_id=app_id,
                    actor_user_id=applicant_user_id,
                    action="CREATE",
                    old_status=None,
                    new_status="DRAFT",
                    changed_field_paths=changed_paths,
                    details={
                        "form_code": form_code,
                        "form_version_id": ver["id"],
                        "form_version_number": ver["version_number"],
                        "encrypted_field_count": len(enc_rows),
                    },
                )

                can_submit, blocked_reason = _compute_submission_readiness(
                    cur,
                    application_id=app_id,
                    applicant_user_id=applicant_user_id,
                    status=app_row["status"],
                    is_valid=bool(evaluation["is_valid"]),
                    is_complete=bool(completeness.get("is_complete")),
                    evaluation=evaluation,
                    corrections=[],
                )
                return _format_application_response(
                    app_row,
                    sensitive_saved,
                    evaluation,
                    completeness,
                    can_submit=can_submit,
                    submission_blocked_reason=blocked_reason,
                    decrypted_answers=raw_norm,
                    unmask_personal=True,
                )
    finally:
        conn.close()


def list_applicant_applications(
    applicant_user_id: str,
    *,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT COUNT(*) AS cnt FROM public.seller_registration_applications WHERE applicant_user_id = %s::uuid",
                (applicant_user_id,),
            )
            total = int(cur.fetchone()["cnt"])
            cur.execute(
                """
                SELECT id, applicant_user_id, form_code, form_version_id,
                       form_version_number, form_schema_sha256, status,
                       completeness_json, version, submitted_at, created_at, updated_at
                  FROM public.seller_registration_applications
                 WHERE applicant_user_id = %s::uuid
                 ORDER BY created_at DESC, id DESC
                 LIMIT %s OFFSET %s
                """,
                (applicant_user_id, limit, offset),
            )
            items = []
            for r in cur.fetchall():
                d = _ser_row(dict(r))
                comp = d.pop("completeness_json", {}) or {}
                d["completeness"] = comp
                can_sub, blocked = _compute_submission_readiness(
                    cur,
                    application_id=d["id"],
                    applicant_user_id=applicant_user_id,
                    status=d["status"],
                    is_valid=bool(comp.get("is_complete")),
                    is_complete=bool(comp.get("is_complete")),
                )
                d["can_submit"] = can_sub
                d["submission_blocked_reason"] = blocked
                items.append(d)
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()


def get_applicant_application(application_id: str, applicant_user_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                  FROM public.seller_registration_applications
                 WHERE id = %s::uuid AND applicant_user_id = %s::uuid
                """,
                (application_id, applicant_user_id),
            )
            row = cur.fetchone()
            if not row:
                raise CommerceNotFound("SELLER_APP_NOT_FOUND", "Seller registration application not found")
            app_row = dict(row)

            cur.execute(
                """
                SELECT *
                  FROM public.seller_registration_application_sensitive_values
                 WHERE application_id = %s::uuid
                 ORDER BY field_path ASC
                """,
                (application_id,),
            )
            sensitive_rows = [dict(r) for r in cur.fetchall()]
            tree = _get_version_tree_in_cur(cur, str(app_row["form_version_id"]))
            hydrated = _hydrate_decrypted_answers(application_id, app_row.get("answers_json") or {}, sensitive_rows)
            evaluation = evaluate_form_submission(tree, hydrated, include_raw_normalized=False, stored_mode=True)
            completeness = _compute_completeness(evaluation)
            corrections, correction_reason = _fetch_applicant_corrections(
                cur, application_id=application_id, status=app_row["status"]
            )
            can_submit, blocked_reason = _compute_submission_readiness(
                cur,
                application_id=application_id,
                applicant_user_id=applicant_user_id,
                status=app_row["status"],
                is_valid=bool(evaluation["is_valid"]),
                is_complete=bool(completeness.get("is_complete")),
                evaluation=evaluation,
                corrections=corrections,
            )
            return _format_application_response(
                app_row,
                sensitive_rows,
                evaluation,
                completeness,
                can_submit=can_submit,
                submission_blocked_reason=blocked_reason,
                corrections=corrections,
                correction_reason=correction_reason,
                decrypted_answers=hydrated,
                unmask_personal=True,
            )
    finally:
        conn.close()


def update_draft_application(
    application_id: str,
    applicant_user_id: str,
    *,
    expected_version: int,
    partial_answers: dict[str, Any],
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT *
                      FROM public.seller_registration_applications
                     WHERE id = %s::uuid AND applicant_user_id = %s::uuid
                     FOR UPDATE
                    """,
                    (application_id, applicant_user_id),
                )
                row = cur.fetchone()
                if not row:
                    raise CommerceNotFound("SELLER_APP_NOT_FOUND", "Seller registration application not found")
                app_row = dict(row)

                if app_row["status"] not in _EDITABLE_STATUSES:
                    raise CommerceConflict(
                        "SELLER_APP_INVALID_STATE",
                        f"Application in status '{app_row['status']}' cannot be edited",
                    )
                if int(app_row["version"]) != int(expected_version):
                    raise CommerceConflict(
                        "SELLER_APP_VERSION_CONFLICT",
                        f"Version mismatch: expected {expected_version}, current {app_row['version']}",
                    )

                cur.execute(
                    """
                    SELECT *
                      FROM public.seller_registration_application_sensitive_values
                     WHERE application_id = %s::uuid
                     ORDER BY field_path ASC
                     FOR UPDATE
                    """,
                    (application_id,),
                )
                existing_sensitive = [dict(r) for r in cur.fetchall()]
                tree = _get_version_tree_in_cur(cur, str(app_row["form_version_id"]))
                hydrated = _hydrate_decrypted_answers(
                    application_id, app_row.get("answers_json") or {}, existing_sensitive
                )

                existing_masked = {r["field_path"]: r["masked_preview"] for r in existing_sensitive}
                sanitized_partial = _enforce_document_field_boundaries(
                    tree,
                    partial_answers,
                    hydrated=hydrated,
                    existing_masked=existing_masked,
                )
                sanitized_partial = _reject_or_restore_masked_inputs(
                    tree,
                    sanitized_partial,
                    hydrated=hydrated,
                    existing_masked=existing_masked,
                )

                # Merge partial answers: None clears key; omitted keys preserve prior saved values
                merged_answers = dict(hydrated)
                for k, v in sanitized_partial.items():
                    if v is None:
                        merged_answers.pop(k, None)
                    else:
                        merged_answers[k] = v

                # If a field targeted by a transient confirmation field is modified, require confirmation in partial_answers
                for s in tree.get("sections") or []:
                    for f in s.get("fields") or []:
                        vrules = f.get("validation_rules_json") or {}
                        match_ref = vrules.get("match_field_code")
                        if vrules.get("is_transient") and match_ref and match_ref in sanitized_partial:
                            if sanitized_partial[match_ref] is not None and merged_answers.get(match_ref) != hydrated.get(match_ref):
                                conf_val = sanitized_partial.get(f["field_code"])
                                if conf_val is None or (isinstance(conf_val, str) and not conf_val.strip()):
                                    raise CommerceValidationError(
                                        "SELLER_APP_VALIDATION_FAILED",
                                        f"Field '{f['field_code']}' is required when updating '{match_ref}'",
                                    )

                evaluation = evaluate_form_submission(tree, merged_answers, include_raw_normalized=True, stored_mode=True)
                draft_errors = (
                    evaluation["invalid_fields"]
                    + evaluation["hidden_fields"]
                    + [{"field_code": u, "message": f"Unknown field '{u}'"} for u in evaluation["unknown_fields"]]
                )
                if draft_errors:
                    summary = "; ".join(e["message"] for e in draft_errors[:5])
                    raise CommerceValidationError("SELLER_APP_VALIDATION_FAILED", summary)

                completeness = _compute_completeness(evaluation)
                raw_norm = evaluation.get("_internal_normalized_answers") or {}
                plain_json, enc_rows = _split_and_encrypt_answers(application_id, tree, raw_norm)

                cur.execute(
                    """
                    UPDATE public.seller_registration_applications
                       SET answers_json = %s,
                           completeness_json = %s,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (Json(plain_json), Json(completeness), application_id),
                )
                updated_row = dict(cur.fetchone())

                # Sync encrypted rows cleanly (delete removed paths, upsert current paths)
                cur.execute(
                    "DELETE FROM public.seller_registration_application_sensitive_values WHERE application_id = %s::uuid",
                    (application_id,),
                )
                sensitive_saved: list[dict[str, Any]] = []
                for fpath, fcode, sens_level, env in enc_rows:
                    cur.execute(
                        """
                        INSERT INTO public.seller_registration_application_sensitive_values (
                            application_id, field_path, field_code, sensitivity,
                            key_version, algorithm, nonce_b64, ciphertext_b64, masked_preview
                        )
                        VALUES (%s::uuid, %s, %s, %s, %s, %s, %s, %s, %s)
                        RETURNING *
                        """,
                        (
                            application_id,
                            fpath,
                            fcode,
                            sens_level,
                            env["key_version"],
                            env["algorithm"],
                            env["nonce_b64"],
                            env["ciphertext_b64"],
                            env["masked_preview"],
                        ),
                    )
                    sensitive_saved.append(dict(cur.fetchone()))

                _write_app_audit(
                    cur,
                    application_id=application_id,
                    actor_user_id=applicant_user_id,
                    action="DRAFT_SAVE",
                    old_status=app_row["status"],
                    new_status=updated_row["status"],
                    changed_field_paths=list(partial_answers.keys()),
                    details={
                        "version": int(updated_row["version"]),
                        "completion_percent": completeness["completion_percent"],
                        "encrypted_field_count": len(enc_rows),
                    },
                )

                # Clean up documents bound to repeatable-group items removed in this PATCH
                removed_doc_paths: list[str] = []
                cur.execute(
                    """
                    SELECT EXISTS (
                        SELECT 1 FROM information_schema.tables
                         WHERE table_schema = 'public' AND table_name = 'seller_registration_application_documents'
                    )
                    """
                )
                if cur.fetchone()["exists"]:
                    kept_pairs: set[tuple[str, str]] = set()
                    for s in tree.get("sections") or []:
                        for f in s.get("fields") or []:
                            if f["field_type"] == "REPEATABLE_GROUP":
                                gcode = f["field_code"]
                                for it in (merged_answers.get(gcode) or []):
                                    if isinstance(it, dict) and it.get("_item_id"):
                                        kept_pairs.add((gcode, str(it["_item_id"])))
                    cur.execute(
                        """
                        SELECT id::text AS id, group_code, repeatable_item_id, storage_bucket, storage_object_path
                          FROM public.seller_registration_application_documents
                         WHERE application_id = %s::uuid
                           AND group_code IS NOT NULL
                           AND repeatable_item_id IS NOT NULL
                           AND status IN ('ACTIVE', 'QUARANTINED')
                         FOR UPDATE
                        """,
                        (application_id,),
                    )
                    for drow in cur.fetchall():
                        if (drow["group_code"], drow["repeatable_item_id"]) not in kept_pairs:
                            cur.execute(
                                """
                                UPDATE public.seller_registration_application_documents
                                   SET is_current = false,
                                       status = 'DELETED',
                                       storage_object_path = NULL,
                                       deleted_at = NOW(),
                                       updated_at = NOW()
                                 WHERE id = %s::uuid
                                """,
                                (drow["id"],),
                            )
                            if drow.get("storage_object_path"):
                                cur.execute(
                                    """
                                    INSERT INTO public.media_erasure_outbox (
                                        canonical_user_id, domain, source_bucket, object_path, is_private, status
                                    )
                                    VALUES (%s::uuid, 'support', %s, %s, true, 'pending')
                                    """,
                                    (applicant_user_id, drow["storage_bucket"], drow["storage_object_path"]),
                                )
                                removed_doc_paths.append(drow["storage_object_path"])

                changed_paths = _changed_answer_paths(hydrated, merged_answers)
                if changed_paths:
                    from repositories.commerce_seller_review import invalidate_verifications_for_changes_in_cur
                    invalidate_verifications_for_changes_in_cur(
                        cur,
                        application_id=application_id,
                        actor_user_id=applicant_user_id,
                        changed_field_paths=changed_paths,
                        reason="ANSWER_CHANGED",
                    )
                corrections, correction_reason = _fetch_applicant_corrections(
                    cur, application_id=application_id, status=updated_row["status"]
                )
                can_submit, blocked_reason = _compute_submission_readiness(
                    cur,
                    application_id=application_id,
                    applicant_user_id=applicant_user_id,
                    status=updated_row["status"],
                    is_valid=bool(evaluation["is_valid"]),
                    is_complete=bool(completeness.get("is_complete")),
                    evaluation=evaluation,
                    corrections=corrections,
                )
                result_resp = _format_application_response(
                    updated_row,
                    sensitive_saved,
                    evaluation,
                    completeness,
                    can_submit=can_submit,
                    submission_blocked_reason=blocked_reason,
                    corrections=corrections,
                    correction_reason=correction_reason,
                    decrypted_answers=raw_norm,
                    unmask_personal=True,
                )
        if removed_doc_paths:
            try:
                from services.account_erasure_service import process_pending_media_erasures
                process_pending_media_erasures(canonical_user_id=applicant_user_id, domain="support")
            except Exception:
                pass
        return result_resp
    finally:
        conn.close()


def _evaluate_submission_prerequisites(cur, applicant_user_id: str) -> list[str]:
    """Check configurable Phase O.6 initial submission & identity prerequisites."""
    if (os.environ.get("SELLER_APP_SUBMISSION_ENABLED") or "false").strip().lower() != "true":
        return [SUBMISSION_BLOCKED_REASON]

    raw_reqs = os.environ.get("SELLER_APP_IDENTITY_PREREQUISITES")
    reqs = (
        [r.strip().lower() for r in raw_reqs.split(",") if r.strip()]
        if raw_reqs is not None
        else ["canonical_identity"]
    )
    blockers: list[str] = []
    if not reqs:
        return blockers

    for req in reqs:
        if req == "canonical_identity":
            cur.execute(
                """
                SELECT 1
                  FROM public.user_identity_links
                 WHERE canonical_user_id = %s::uuid AND is_active = true
                 LIMIT 1
                """,
                (applicant_user_id,),
            )
            if not cur.fetchone():
                blockers.append("Active canonical identity link is required before submission")
        elif req == "email_present":
            cur.execute("SELECT email FROM public.profiles WHERE id = %s::uuid", (applicant_user_id,))
            prof = cur.fetchone() or {}
            if not (prof.get("email") or "").strip():
                blockers.append("Verified account email is required before submission")
        elif req == "phone_present":
            cur.execute(
                """
                SELECT column_name FROM information_schema.columns
                 WHERE table_schema = 'public' AND table_name = 'profiles'
                   AND column_name IN ('phone', 'phone_number')
                 LIMIT 1
                """
            )
            col_row = cur.fetchone()
            if not col_row:
                blockers.append("Verified account phone is not configured on profiles")
            else:
                col_name = col_row["column_name"]
                cur.execute(f"SELECT {col_name} FROM public.profiles WHERE id = %s::uuid", (applicant_user_id,))
                prof = cur.fetchone() or {}
                if not (prof.get(col_name) or "").strip():
                    blockers.append("Verified account phone is required before submission")
        elif req == "external_kyc":
            blockers.append("External KYC verification prerequisite is not configured (deferred)")
        else:
            blockers.append(f"Unsupported identity prerequisite '{req}'")
    return blockers


def _check_active_documents_ready(cur, application_id: str) -> list[str]:
    """Ensure all current application documents are ACTIVE, CLEAN, and not expired."""
    cur.execute(
        """
        SELECT EXISTS (
            SELECT 1 FROM information_schema.tables
             WHERE table_schema = 'public' AND table_name = 'seller_registration_application_documents'
        )
        """
    )
    if not cur.fetchone()["exists"]:
        return []
    cur.execute(
        """
        SELECT field_code, group_code, repeatable_item_id, status, scan_status, expiry_date
          FROM public.seller_registration_application_documents
         WHERE application_id = %s::uuid
           AND is_current = true
           AND status NOT IN ('DELETED', 'ERASED')
        """,
        (application_id,),
    )
    issues: list[str] = []
    today = date.today()
    for d in cur.fetchall():
        fpath = (
            f"{d['group_code']}[{d['repeatable_item_id']}].{d['field_code']}"
            if d.get("group_code")
            else d["field_code"]
        )
        if not is_document_eligible_for_workflow(status=d["status"], scan_status=d["scan_status"]):
            issues.append(f"Document '{fpath}' is not eligible ({d['status']}/{d['scan_status']})")
        elif d.get("expiry_date") is not None and d["expiry_date"] < today:
            issues.append(f"Document '{fpath}' has expired ({d['expiry_date'].isoformat()})")
    return issues


def validate_application(application_id: str, applicant_user_id: str) -> dict[str, Any]:
    detail = get_applicant_application(application_id, applicant_user_id)
    return {
        "application_id": detail["id"],
        "form_version_id": detail["form_version_id"],
        "status": detail["status"],
        "version": detail["version"],
        "completeness": detail["completeness"],
        "validation": detail["validation"],
        "corrections": detail["corrections"],
        "correction_reason": detail["correction_reason"],
        "can_submit": detail["can_submit"],
        "submission_blocked_reason": detail["submission_blocked_reason"],
    }


def submit_application(
    application_id: str,
    applicant_user_id: str,
    *,
    expected_version: int,
) -> dict[str, Any]:
    """Validate submission readiness, then explicitly block final submission until Phase O.4."""
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT *
                      FROM public.seller_registration_applications
                     WHERE id = %s::uuid AND applicant_user_id = %s::uuid
                     FOR UPDATE
                    """,
                    (application_id, applicant_user_id),
                )
                row = cur.fetchone()
                if not row:
                    raise CommerceNotFound("SELLER_APP_NOT_FOUND", "Seller registration application not found")
                app_row = dict(row)

                if app_row["status"] not in _EDITABLE_STATUSES:
                    raise CommerceConflict(
                        "SELLER_APP_INVALID_STATE",
                        f"Application in status '{app_row['status']}' cannot be submitted",
                    )
                if int(app_row["version"]) != int(expected_version):
                    raise CommerceConflict(
                        "SELLER_APP_VERSION_CONFLICT",
                        f"Version mismatch: expected {expected_version}, current {app_row['version']}",
                    )

                cur.execute(
                    """
                    SELECT *
                      FROM public.seller_registration_application_sensitive_values
                     WHERE application_id = %s::uuid
                     ORDER BY field_path ASC
                    """,
                    (application_id,),
                )
                sensitive_rows = [dict(r) for r in cur.fetchall()]
                tree = _get_version_tree_in_cur(cur, str(app_row["form_version_id"]))
                hydrated = _hydrate_decrypted_answers(
                    application_id, app_row.get("answers_json") or {}, sensitive_rows
                )
                evaluation = evaluate_form_submission(tree, hydrated, include_raw_normalized=False, stored_mode=True)
                if not evaluation["is_valid"]:
                    all_errs = (
                        evaluation["missing_fields"]
                        + evaluation["invalid_fields"]
                        + evaluation["hidden_fields"]
                        + (evaluation.get("quarantined_fields") or [])
                        + [{"message": f"Unknown field '{u}'"} for u in evaluation["unknown_fields"]]
                    )
                    summary = "; ".join(e["message"] for e in all_errs[:5])
                    raise CommerceValidationError("SELLER_APP_VALIDATION_FAILED", summary)

                if app_row["status"] == "CHANGES_REQUESTED":
                    doc_issues = _check_active_documents_ready(cur, application_id)
                    if doc_issues:
                        raise CommerceValidationError("SELLER_APP_VALIDATION_FAILED", "; ".join(doc_issues[:5]))
                    cur.execute(
                        """
                        SELECT EXISTS (
                            SELECT 1 FROM information_schema.tables
                             WHERE table_schema = 'public' AND table_name = 'seller_registration_application_verifications'
                        )
                        """
                    )
                    if cur.fetchone()["exists"]:
                        cur.execute(
                            """
                            SELECT field_path
                              FROM public.seller_registration_application_verifications
                             WHERE application_id = %s::uuid
                               AND status = 'CORRECTION_REQUIRED'
                            """,
                            (application_id,),
                        )
                        unaddressed = [r["field_path"] for r in cur.fetchall()]
                        if unaddressed:
                            raise CommerceValidationError(
                                "SELLER_APP_VALIDATION_FAILED",
                                f"Corrections still required for: {', '.join(unaddressed[:5])}",
                            )
                    cur.execute(
                        """
                        UPDATE public.seller_registration_applications
                           SET status = 'SUBMITTED',
                               version = version + 1,
                               submitted_at = COALESCE(submitted_at, NOW()),
                               updated_at = NOW()
                         WHERE id = %s::uuid
                        RETURNING *
                        """,
                        (application_id,),
                    )
                    resub_row = dict(cur.fetchone())
                    completeness = _compute_completeness(evaluation)
                    _write_app_audit(
                        cur,
                        application_id=application_id,
                        actor_user_id=applicant_user_id,
                        action="RESUBMITTED",
                        old_status="CHANGES_REQUESTED",
                        new_status="SUBMITTED",
                        changed_field_paths=[],
                        details={"version": int(resub_row["version"])},
                    )
                    return _format_application_response(
                        resub_row,
                        sensitive_rows,
                        evaluation,
                        completeness,
                        decrypted_answers=hydrated,
                        unmask_personal=True,
                    )

                prereq_blockers = _evaluate_submission_prerequisites(cur, applicant_user_id)
                if not prereq_blockers:
                    doc_issues = _check_active_documents_ready(cur, application_id)
                    if doc_issues:
                        raise CommerceValidationError("SELLER_APP_VALIDATION_FAILED", "; ".join(doc_issues[:5]))
                    cur.execute(
                        """
                        UPDATE public.seller_registration_applications
                           SET status = 'SUBMITTED',
                               version = version + 1,
                               submitted_at = COALESCE(submitted_at, NOW()),
                               updated_at = NOW()
                         WHERE id = %s::uuid
                        RETURNING *
                        """,
                        (application_id,),
                    )
                    sub_row = dict(cur.fetchone())
                    completeness = _compute_completeness(evaluation)
                    _write_app_audit(
                        cur,
                        application_id=application_id,
                        actor_user_id=applicant_user_id,
                        action="SUBMITTED",
                        old_status="DRAFT",
                        new_status="SUBMITTED",
                        changed_field_paths=[],
                        details={"version": int(sub_row["version"])},
                    )
                    return _format_application_response(
                        sub_row,
                        sensitive_rows,
                        evaluation,
                        completeness,
                        decrypted_answers=hydrated,
                        unmask_personal=True,
                    )

                # Gate active: record PII-free SUBMIT_BLOCKED audit, commit, then raise 409
                _write_app_audit(
                    cur,
                    application_id=application_id,
                    actor_user_id=applicant_user_id,
                    action="SUBMIT_BLOCKED",
                    old_status=app_row["status"],
                    new_status=app_row["status"],
                    changed_field_paths=[],
                    details={
                        "reason_code": "SUBMISSION_PREREQUISITES_UNMET",
                        "version": int(app_row["version"]),
                    },
                )
        raise CommerceConflict("SELLER_APP_SUBMISSION_BLOCKED", "; ".join(prereq_blockers))
    finally:
        conn.close()


def list_application_audit_logs(
    application_id: str,
    applicant_user_id: str,
    *,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT 1
                  FROM public.seller_registration_applications
                 WHERE id = %s::uuid AND applicant_user_id = %s::uuid
                """,
                (application_id, applicant_user_id),
            )
            if not cur.fetchone():
                raise CommerceNotFound("SELLER_APP_NOT_FOUND", "Seller registration application not found")

            cur.execute(
                "SELECT COUNT(*) AS cnt FROM public.seller_registration_application_audit_log WHERE application_id = %s::uuid",
                (application_id,),
            )
            total = int(cur.fetchone()["cnt"])
            cur.execute(
                """
                SELECT *
                  FROM public.seller_registration_application_audit_log
                 WHERE application_id = %s::uuid
                 ORDER BY created_at DESC, id DESC
                 LIMIT %s OFFSET %s
                """,
                (application_id, limit, offset),
            )
            items = [_ser_row(dict(r)) for r in cur.fetchall()]
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()
