"""PostgreSQL repository for Phase O.5 — Admin Application Review & Verification.

Supports admin listing/search, permission-controlled audited sensitive-field reveal,
field-wise & document-wise manual verification, automatic invalidation on edits,
correction requests & applicant resubmission, approval readiness evaluation,
and immutable verification history. Does NOT activate commerce_sellers.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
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
    _write_audit as _write_catalog_audit,
)
from repositories.commerce_seller_applications import (
    _build_masked_answers,
    _compute_completeness,
    _hydrate_decrypted_answers,
    _is_sensitive_field,
    _ser_row,
    _write_app_audit,
)
from repositories.commerce_seller_form import _get_version_tree_in_cur
from repositories.profiles import _get_connection
from services.commerce_field_encryption import (
    DecryptionError,
    EncryptionUnavailableError,
    compute_sensitive_fingerprint_with_version,
    decrypt_sensitive_value,
    verify_sensitive_fingerprint,
)
from services.commerce_document_scanner import is_document_eligible_for_workflow
from services.commerce_field_validators import UPLOAD_FIELD_TYPES
from services.commerce_seller_form_rules import evaluate_form_submission


def _value_sha256(val: Any) -> str:
    canonical = json.dumps(val, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


def _resolve_field_spec_for_path(
    tree: dict[str, Any],
    field_path: str,
) -> tuple[dict[str, Any], Optional[str], Optional[str], str]:
    """Return (field_spec, group_code, item_id, leaf_field_code) for a FIELD/DOCUMENT path."""
    group_code: Optional[str] = None
    item_id: Optional[str] = None
    leaf_code = field_path
    if "[" in field_path and "]." in field_path:
        prefix, leaf_code = field_path.split("].", 1)
        group_code, item_id = prefix.split("[", 1)

    for sec in tree.get("sections") or []:
        if not sec.get("is_enabled", True):
            continue
        for fld in sec.get("fields") or []:
            if not fld.get("is_enabled", True):
                continue
            if group_code:
                if fld["field_code"] == group_code and fld["field_type"] == "REPEATABLE_GROUP":
                    for ch in fld.get("children") or []:
                        if ch.get("is_enabled", True) and ch["field_code"] == leaf_code:
                            return ch, group_code, item_id, leaf_code
            elif fld["field_code"] == leaf_code:
                return fld, None, None, leaf_code

    raise CommerceValidationError(
        "SELLER_REVIEW_VALIDATION_FAILED",
        f"Field path '{field_path}' does not exist in pinned form version",
    )


def _extract_hydrated_value(hydrated: dict[str, Any], group_code: Optional[str], item_id: Optional[str], leaf_code: str) -> Any:
    if not group_code:
        return hydrated.get(leaf_code)
    arr = hydrated.get(group_code)
    if not isinstance(arr, list):
        return None
    for idx, it in enumerate(arr):
        if isinstance(it, dict) and (it.get("_item_id") == item_id or str(idx) == item_id):
            return it.get(leaf_code)
    return None


def _collect_required_verification_targets(
    tree: dict[str, Any],
    evaluation: dict[str, Any],
    hydrated: dict[str, Any],
) -> list[dict[str, str]]:
    """Derive all visible FIELD (requires_manual_verification) and DOCUMENT/IMAGE targets."""
    visible_top = {f["field_code"] for f in (evaluation.get("fields") or []) if f.get("visible")}
    targets: list[dict[str, str]] = []
    for sec in tree.get("sections") or []:
        if not sec.get("is_enabled", True):
            continue
        for fld in sec.get("fields") or []:
            fc = fld["field_code"]
            if fc not in visible_top:
                continue
            if fld["field_type"] in UPLOAD_FIELD_TYPES:
                targets.append({"target_type": "DOCUMENT", "field_path": fc})
            elif fld["field_type"] == "REPEATABLE_GROUP":
                arr = hydrated.get(fc) if isinstance(hydrated.get(fc), list) else []
                for idx, it in enumerate(arr):
                    if not isinstance(it, dict):
                        continue
                    iid = str(it.get("_item_id") or idx)
                    for ch in fld.get("children") or []:
                        if not ch.get("is_enabled", True):
                            continue
                        cc = ch["field_code"]
                        fpath = f"{fc}[{iid}].{cc}"
                        if ch["field_type"] in UPLOAD_FIELD_TYPES:
                            targets.append({"target_type": "DOCUMENT", "field_path": fpath})
                        elif ch.get("requires_manual_verification"):
                            targets.append({"target_type": "FIELD", "field_path": fpath})
            elif fld.get("requires_manual_verification"):
                targets.append({"target_type": "FIELD", "field_path": fc})
    return targets


def _compute_verification_summary(
    app_row: dict[str, Any],
    completeness: dict[str, Any],
    targets: list[dict[str, str]],
    verif_rows: list[dict[str, Any]],
    current_docs: list[dict[str, Any]],
) -> dict[str, Any]:
    verif_map = {(r["target_type"], r["field_path"]): r for r in verif_rows}
    doc_by_path: dict[str, dict[str, Any]] = {}
    for d in current_docs:
        fpath = f"{d['group_code']}[{d['repeatable_item_id']}].{d['field_code']}" if d.get("group_code") else d["field_code"]
        doc_by_path[fpath] = d

    items: list[dict[str, Any]] = []
    counts = {"PENDING": 0, "VERIFIED": 0, "REJECTED": 0, "CORRECTION_REQUIRED": 0, "NOT_APPLICABLE": 0}
    seen_keys: set[tuple[str, str]] = set()

    for t in targets:
        key = (t["target_type"], t["field_path"])
        seen_keys.add(key)
        existing = verif_map.get(key)
        st = existing["status"] if existing else "PENDING"
        counts[st] = counts.get(st, 0) + 1
        items.append(
            _ser_row(existing)
            if existing
            else {
                "target_type": t["target_type"],
                "field_path": t["field_path"],
                "document_id": str(doc_by_path[t["field_path"]]["id"]) if t["field_path"] in doc_by_path else None,
                "status": "PENDING",
            }
        )

    for key, existing in verif_map.items():
        if key not in seen_keys:
            items.append(_ser_row(existing))

    blockers: list[str] = []
    if app_row["status"] != "UNDER_REVIEW":
        blockers.append(f"Application status must be UNDER_REVIEW (current: {app_row['status']})")
    if not completeness.get("is_complete"):
        blockers.append("Application completeness checks are not satisfied")
    if int(completeness.get("quarantined_count") or 0) > 0:
        blockers.append("Application has quarantined/unscanned documents")
    if counts["PENDING"] > 0:
        blockers.append(f"{counts['PENDING']} required verification(s) still PENDING")
    if counts["REJECTED"] > 0:
        blockers.append(f"{counts['REJECTED']} verification(s) REJECTED")
    if counts["CORRECTION_REQUIRED"] > 0:
        blockers.append(f"{counts['CORRECTION_REQUIRED']} verification(s) require correction")

    today = date.today()
    for t in targets:
        if t["target_type"] == "DOCUMENT":
            d = doc_by_path.get(t["field_path"])
            v = verif_map.get(("DOCUMENT", t["field_path"]))
            if v and v["status"] == "VERIFIED":
                if not d or not is_document_eligible_for_workflow(status=d["status"], scan_status=d["scan_status"]):
                    blockers.append(f"Document '{t['field_path']}' is not eligible ({d['status'] if d else 'MISSING'}/{d['scan_status'] if d else 'NONE'})")
                elif d.get("expiry_date") is not None:
                    exp = d["expiry_date"]
                    if isinstance(exp, str):
                        exp = date.fromisoformat(exp[:10])
                    elif isinstance(exp, datetime):
                        exp = exp.date()
                    if exp < today:
                        blockers.append(f"Document '{t['field_path']}' has expired ({exp.isoformat()})")
        if t.get("required"):
            v = verif_map.get((t["target_type"], t["field_path"]))
            if v and v["status"] == "NOT_APPLICABLE":
                blockers.append(f"Required target '{t['field_path']}' cannot be NOT_APPLICABLE")

    return {
        "items": items,
        "total_required_verifications": len(targets),
        "verified_count": counts["VERIFIED"],
        "pending_count": counts["PENDING"],
        "rejected_count": counts["REJECTED"],
        "correction_required_count": counts["CORRECTION_REQUIRED"],
        "not_applicable_count": counts["NOT_APPLICABLE"],
        "is_ready_for_approval": len(blockers) == 0,
        "approval_blockers": blockers,
    }


def _has_fingerprint_key_version_col(cur) -> bool:
    cur.execute(
        """
        SELECT EXISTS (
            SELECT 1 FROM information_schema.columns
             WHERE table_schema = 'public'
               AND table_name = 'seller_registration_application_verifications'
               AND column_name = 'fingerprint_key_version'
        )
        """
    )
    return bool(cur.fetchone()["exists"])


def _append_verif_history(
    cur,
    *,
    application_id: str,
    verification_id: Optional[str],
    target_type: str,
    field_path: str,
    document_id: Optional[str],
    actor_user_id: Optional[str],
    event_type: str,
    old_status: Optional[str],
    new_status: str,
    verified_value_sha256: Optional[str] = None,
    fingerprint_key_version: Optional[str] = None,
    notes: Optional[str] = None,
) -> None:
    if _has_fingerprint_key_version_col(cur):
        cur.execute(
            """
            INSERT INTO public.seller_registration_verification_history (
                application_id, verification_id, target_type, field_path, document_id,
                actor_user_id, event_type, old_status, new_status, verified_value_sha256,
                fingerprint_key_version, notes
            )
            VALUES (%s::uuid, %s::uuid, %s, %s, %s::uuid, %s::uuid, %s, %s, %s, %s, %s, %s)
            """,
            (
                application_id,
                verification_id,
                target_type,
                field_path,
                document_id,
                actor_user_id,
                event_type,
                old_status,
                new_status,
                verified_value_sha256,
                fingerprint_key_version,
                notes,
            ),
        )
        return
    cur.execute(
        """
        INSERT INTO public.seller_registration_verification_history (
            application_id, verification_id, target_type, field_path, document_id,
            actor_user_id, event_type, old_status, new_status, verified_value_sha256, notes
        )
        VALUES (%s::uuid, %s::uuid, %s, %s, %s::uuid, %s::uuid, %s, %s, %s, %s, %s)
        """,
        (
            application_id,
            verification_id,
            target_type,
            field_path,
            document_id,
            actor_user_id,
            event_type,
            old_status,
            new_status,
            verified_value_sha256,
            notes,
        ),
    )


def invalidate_verifications_for_changes_in_cur(
    cur,
    *,
    application_id: str,
    actor_user_id: Optional[str],
    changed_field_paths: list[str],
    reason: str,
) -> int:
    """Reset affected non-PENDING verifications to PENDING when answers or documents change."""
    if not changed_field_paths:
        return 0
    cur.execute(
        """
        SELECT EXISTS (
            SELECT 1 FROM information_schema.tables
             WHERE table_schema = 'public' AND table_name = 'seller_registration_application_verifications'
        )
        """
    )
    if not cur.fetchone()["exists"]:
        return 0

    cur.execute(
        """
        SELECT *
          FROM public.seller_registration_application_verifications
         WHERE application_id = %s::uuid
           AND field_path = ANY(%s)
           AND status <> 'PENDING'
         FOR UPDATE
        """,
        (application_id, list(set(changed_field_paths))),
    )
    rows = [dict(r) for r in cur.fetchall()]
    for row in rows:
        cur.execute(
            """
            UPDATE public.seller_registration_application_verifications
               SET status = 'PENDING',
                   invalidated_at = NOW(),
                   invalidation_reason = %s,
                   updated_at = NOW()
             WHERE id = %s::uuid
            """,
            (reason, row["id"]),
        )
        _append_verif_history(
            cur,
            application_id=application_id,
            verification_id=str(row["id"]),
            target_type=row["target_type"],
            field_path=row["field_path"],
            document_id=str(row["document_id"]) if row.get("document_id") else None,
            actor_user_id=actor_user_id,
            event_type="AUTO_INVALIDATED",
            old_status=row["status"],
            new_status="PENDING",
            notes=reason,
        )
    if rows:
        _write_app_audit(
            cur,
            application_id=application_id,
            actor_user_id=actor_user_id,
            action="VERIFICATION_INVALIDATED",
            changed_field_paths=[r["field_path"] for r in rows],
            details={"reason": reason, "invalidated_count": len(rows)},
        )
    return len(rows)


def list_admin_applications(
    *,
    status: Optional[str] = None,
    form_code: Optional[str] = None,
    form_version_number: Optional[int] = None,
    applicant_user_id: Optional[str] = None,
    q: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            clauses = ["a.erased_at IS NULL"]
            params: list[Any] = []
            if status:
                clauses.append("a.status = %s")
                params.append(status.strip().upper())
            if form_code:
                clauses.append("a.form_code = %s")
                params.append(form_code.strip().lower())
            if form_version_number is not None:
                clauses.append("a.form_version_number = %s")
                params.append(form_version_number)
            if applicant_user_id:
                clauses.append("a.applicant_user_id = %s::uuid")
                params.append(applicant_user_id)
            if q and q.strip():
                like = f"%{q.strip()}%"
                clauses.append("(a.id::text ILIKE %s OR COALESCE(p.email, '') ILIKE %s OR COALESCE(p.full_name, '') ILIKE %s)")
                params.extend([like, like, like])

            where_sql = " AND ".join(clauses)
            cur.execute(
                f"""
                SELECT COUNT(*) AS cnt
                  FROM public.seller_registration_applications a
                  LEFT JOIN public.profiles p ON p.id = a.applicant_user_id
                 WHERE {where_sql}
                """,
                params,
            )
            total = int(cur.fetchone()["cnt"])
            cur.execute(
                f"""
                SELECT a.id, a.applicant_user_id, a.form_code, a.form_version_id,
                       a.form_version_number, a.form_schema_sha256, a.status,
                       a.completeness_json, a.version, a.submitted_at, a.created_at, a.updated_at,
                       p.email AS applicant_email, p.full_name AS applicant_full_name
                  FROM public.seller_registration_applications a
                  LEFT JOIN public.profiles p ON p.id = a.applicant_user_id
                 WHERE {where_sql}
                 ORDER BY a.updated_at DESC, a.id DESC
                 LIMIT %s OFFSET %s
                """,
                [*params, limit, offset],
            )
            items = []
            for r in cur.fetchall():
                d = _ser_row(dict(r))
                d["completeness"] = d.pop("completeness_json", {})
                items.append(d)
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()


def get_admin_application_detail(application_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT * FROM public.seller_registration_applications WHERE id = %s::uuid",
                (application_id,),
            )
            row = cur.fetchone()
            if not row or row.get("erased_at") is not None:
                raise CommerceNotFound("SELLER_REVIEW_NOT_FOUND", "Seller registration application not found")
            app_row = dict(row)

            cur.execute(
                "SELECT * FROM public.seller_registration_application_sensitive_values WHERE application_id = %s::uuid ORDER BY field_path",
                (application_id,),
            )
            sens_rows = [dict(r) for r in cur.fetchall()]
            tree = _get_version_tree_in_cur(cur, str(app_row["form_version_id"]))
            hydrated = _hydrate_decrypted_answers(application_id, app_row.get("answers_json") or {}, sens_rows)
            evaluation = evaluate_form_submission(tree, hydrated, include_raw_normalized=False, stored_mode=True)
            completeness = _compute_completeness(evaluation)

            cur.execute(
                """
                SELECT id, application_id, field_code, group_code, repeatable_item_id,
                       field_type, sensitivity, version_number, is_current, status,
                       original_filename, mime_type, size_bytes, sha256_hex, expiry_date,
                       scan_status, scan_engine, scanned_at, created_at, updated_at
                  FROM public.seller_registration_application_documents
                 WHERE application_id = %s::uuid AND status <> 'ERASED'
                 ORDER BY created_at DESC, version_number DESC
                """,
                (application_id,),
            )
            docs = [_ser_row(dict(d)) for d in cur.fetchall()]
            current_docs = [d for d in docs if d.get("is_current")]

            cur.execute(
                "SELECT * FROM public.seller_registration_application_verifications WHERE application_id = %s::uuid ORDER BY target_type, field_path",
                (application_id,),
            )
            verifs = [dict(v) for v in cur.fetchall()]

            targets = _collect_required_verification_targets(tree, evaluation, hydrated)
            verif_summary = _compute_verification_summary(app_row, completeness, targets, verifs, current_docs)

            out = _ser_row(app_row)
            out.pop("answers_json", None)
            out.pop("completeness_json", None)
            out["answers"] = _build_masked_answers(app_row.get("answers_json") or {}, sens_rows)
            out["completeness"] = completeness
            out["documents"] = docs
            out["verification_summary"] = verif_summary
            if app_row["status"] == "APPROVED":
                cur.execute(
                    """
                    SELECT EXISTS (
                        SELECT 1 FROM information_schema.tables
                         WHERE table_schema = 'public' AND table_name = 'seller_registration_approval_snapshots'
                    )
                    """
                )
                if cur.fetchone()["exists"]:
                    cur.execute(
                        """
                        SELECT s.id AS snapshot_id, s.seller_id, s.snapshot_sha256, s.approved_at,
                               cs.seller_code, cs.status AS seller_status
                          FROM public.seller_registration_approval_snapshots s
                          JOIN public.commerce_sellers cs ON cs.id = s.seller_id
                         WHERE s.application_id = %s::uuid
                        """,
                        (application_id,),
                    )
                    snap = cur.fetchone()
                    if snap:
                        out["approval"] = _ser_row(dict(snap))
            return out
    finally:
        conn.close()


def reveal_sensitive_field(
    application_id: str,
    admin_user_id: str,
    *,
    field_path: str,
    reason: str,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT id, erased_at FROM public.seller_registration_applications WHERE id = %s::uuid",
                    (application_id,),
                )
                app_row = cur.fetchone()
                if not app_row or app_row.get("erased_at") is not None:
                    raise CommerceNotFound("SELLER_REVIEW_NOT_FOUND", "Seller registration application not found")

                cur.execute(
                    """
                    SELECT *
                      FROM public.seller_registration_application_sensitive_values
                     WHERE application_id = %s::uuid AND field_path = %s
                    """,
                    (application_id, field_path),
                )
                sens = cur.fetchone()
                if not sens:
                    raise CommerceNotFound("SELLER_REVIEW_NOT_FOUND", f"Sensitive field '{field_path}' not found")
                sens = dict(sens)
                try:
                    plaintext = decrypt_sensitive_value(sens, application_id=application_id, field_path=field_path)
                except (EncryptionUnavailableError, DecryptionError) as exc:
                    raise CommerceError("SELLER_APP_ENCRYPTION_UNAVAILABLE", str(exc), status_code=503) from exc

                _write_app_audit(
                    cur,
                    application_id=application_id,
                    actor_user_id=admin_user_id,
                    action="SENSITIVE_FIELD_REVEAL",
                    changed_field_paths=[field_path],
                    details={"reason": reason, "sensitivity": sens["sensitivity"]},
                )
                return {
                    "application_id": application_id,
                    "field_path": field_path,
                    "sensitivity": sens["sensitivity"],
                    "value": plaintext,
                }
    finally:
        conn.close()


def upsert_verification(
    application_id: str,
    admin_user_id: str,
    *,
    target_type: str,
    field_path: str,
    status: str,
    document_id: Optional[str] = None,
    notes: Optional[str] = None,
    expected_version: Optional[int] = None,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT * FROM public.seller_registration_applications WHERE id = %s::uuid FOR UPDATE",
                    (application_id,),
                )
                row = cur.fetchone()
                if not row or row.get("erased_at") is not None:
                    raise CommerceNotFound("SELLER_REVIEW_NOT_FOUND", "Seller registration application not found")
                app_row = dict(row)

                if expected_version is not None and int(app_row["version"]) != int(expected_version):
                    raise CommerceConflict(
                        "SELLER_APP_VERSION_CONFLICT",
                        f"Version mismatch: expected {expected_version}, current {app_row['version']}",
                    )

                tree = _get_version_tree_in_cur(cur, str(app_row["form_version_id"]))
                spec, group_code, item_id, leaf_code = _resolve_field_spec_for_path(tree, field_path)

                cur.execute(
                    "SELECT * FROM public.seller_registration_application_sensitive_values WHERE application_id = %s::uuid ORDER BY field_path",
                    (application_id,),
                )
                sens_rows = [dict(r) for r in cur.fetchall()]
                hydrated = _hydrate_decrypted_answers(application_id, app_row.get("answers_json") or {}, sens_rows)

                if status == "NOT_APPLICABLE":
                    evaluation = evaluate_form_submission(tree, hydrated, include_raw_normalized=False, stored_mode=True)
                    top_state = {f["field_code"]: f for f in (evaluation.get("fields") or [])}
                    is_mandatory_or_req = (
                        spec.get("requirement_mode") == "MANDATORY"
                        or bool(spec.get("system_protected"))
                        or (not group_code and bool(top_state.get(leaf_code, {}).get("visible")) and bool(top_state.get(leaf_code, {}).get("required")))
                    )
                    if is_mandatory_or_req:
                        raise CommerceValidationError(
                            "SELLER_REVIEW_VALIDATION_FAILED",
                            f"Field '{field_path}' is required/protected and cannot be marked NOT_APPLICABLE",
                        )

                val_sha: Optional[str] = None
                fp_key_ver: Optional[str] = None
                resolved_doc_id: Optional[str] = None
                if target_type == "DOCUMENT":
                    if spec["field_type"] not in UPLOAD_FIELD_TYPES:
                        raise CommerceValidationError("SELLER_REVIEW_VALIDATION_FAILED", f"'{field_path}' is not a DOCUMENT/IMAGE field")
                    if status != "NOT_APPLICABLE":
                        if not document_id:
                            raise CommerceValidationError("SELLER_REVIEW_VALIDATION_FAILED", "document_id is required for DOCUMENT verification")
                        cur.execute(
                            """
                            SELECT *
                              FROM public.seller_registration_application_documents
                             WHERE id = %s::uuid AND application_id = %s::uuid
                            """,
                            (document_id, application_id),
                        )
                        doc = cur.fetchone()
                        if not doc or doc["status"] in ("DELETED", "ERASED"):
                            raise CommerceNotFound("SELLER_DOC_NOT_FOUND", "Document not found")
                        if not doc["is_current"]:
                            raise CommerceConflict("SELLER_REVIEW_CONFLICT", "Only the current document version can be verified")
                        if status == "VERIFIED" and not is_document_eligible_for_workflow(status=doc["status"], scan_status=doc["scan_status"]):
                            raise CommerceConflict("SELLER_DOC_NOT_CLEAN", f"Cannot VERIFY document with status={doc['status']} scan_status='{doc['scan_status']}'")
                        resolved_doc_id = str(doc["id"])
                        val_sha = doc["sha256_hex"]
                else:
                    if spec["field_type"] in UPLOAD_FIELD_TYPES:
                        raise CommerceValidationError("SELLER_REVIEW_VALIDATION_FAILED", f"'{field_path}' must use target_type='DOCUMENT'")
                    cur_val = _extract_hydrated_value(hydrated, group_code, item_id, leaf_code)
                    if cur_val is not None:
                        if _is_sensitive_field(spec):
                            try:
                                fp_key_ver, val_sha = compute_sensitive_fingerprint_with_version(
                                    cur_val, application_id=application_id, field_path=field_path
                                )
                            except EncryptionUnavailableError as exc:
                                raise CommerceError("SELLER_APP_ENCRYPTION_UNAVAILABLE", str(exc), status_code=503) from exc
                        else:
                            val_sha = _value_sha256(cur_val)

                cur.execute(
                    """
                    SELECT *
                      FROM public.seller_registration_application_verifications
                     WHERE application_id = %s::uuid AND target_type = %s AND field_path = %s
                     FOR UPDATE
                    """,
                    (application_id, target_type, field_path),
                )
                prev = cur.fetchone()
                old_status = prev["status"] if prev else None

                if _has_fingerprint_key_version_col(cur):
                    cur.execute(
                        """
                        INSERT INTO public.seller_registration_application_verifications (
                            application_id, target_type, field_path, document_id, status,
                            verified_value_sha256, fingerprint_key_version, notes, reviewed_by, reviewed_at,
                            invalidated_at, invalidation_reason
                        )
                        VALUES (%s::uuid, %s, %s, %s::uuid, %s, %s, %s, %s, %s::uuid, NOW(), NULL, NULL)
                        ON CONFLICT (application_id, target_type, field_path) DO UPDATE
                           SET document_id = EXCLUDED.document_id,
                               status = EXCLUDED.status,
                               verified_value_sha256 = EXCLUDED.verified_value_sha256,
                               fingerprint_key_version = EXCLUDED.fingerprint_key_version,
                               notes = EXCLUDED.notes,
                               reviewed_by = EXCLUDED.reviewed_by,
                               reviewed_at = NOW(),
                               invalidated_at = NULL,
                               invalidation_reason = NULL,
                               updated_at = NOW()
                        RETURNING *
                        """,
                        (application_id, target_type, field_path, resolved_doc_id, status, val_sha, fp_key_ver, notes, admin_user_id),
                    )
                else:
                    cur.execute(
                        """
                        INSERT INTO public.seller_registration_application_verifications (
                            application_id, target_type, field_path, document_id, status,
                            verified_value_sha256, notes, reviewed_by, reviewed_at,
                            invalidated_at, invalidation_reason
                        )
                        VALUES (%s::uuid, %s, %s, %s::uuid, %s, %s, %s, %s::uuid, NOW(), NULL, NULL)
                        ON CONFLICT (application_id, target_type, field_path) DO UPDATE
                           SET document_id = EXCLUDED.document_id,
                               status = EXCLUDED.status,
                               verified_value_sha256 = EXCLUDED.verified_value_sha256,
                               notes = EXCLUDED.notes,
                               reviewed_by = EXCLUDED.reviewed_by,
                               reviewed_at = NOW(),
                               invalidated_at = NULL,
                               invalidation_reason = NULL,
                               updated_at = NOW()
                        RETURNING *
                        """,
                        (application_id, target_type, field_path, resolved_doc_id, status, val_sha, notes, admin_user_id),
                    )
                saved = dict(cur.fetchone())

                _append_verif_history(
                    cur,
                    application_id=application_id,
                    verification_id=str(saved["id"]),
                    target_type=target_type,
                    field_path=field_path,
                    document_id=resolved_doc_id,
                    actor_user_id=admin_user_id,
                    event_type="REVIEW_DECISION",
                    old_status=old_status,
                    new_status=status,
                    verified_value_sha256=val_sha,
                    fingerprint_key_version=fp_key_ver,
                    notes=notes,
                )
                _write_app_audit(
                    cur,
                    application_id=application_id,
                    actor_user_id=admin_user_id,
                    action="VERIFICATION_UPDATE",
                    changed_field_paths=[field_path],
                    details={"target_type": target_type, "old_status": old_status, "new_status": status},
                )
        return {"verification": _ser_row(saved)}
    finally:
        conn.close()


def list_verification_history(application_id: str, *, limit: int = 50, offset: int = 0) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT id, erased_at FROM public.seller_registration_applications WHERE id = %s::uuid",
                (application_id,),
            )
            row = cur.fetchone()
            if not row or row.get("erased_at") is not None:
                raise CommerceNotFound("SELLER_REVIEW_NOT_FOUND", "Seller registration application not found")

            cur.execute(
                "SELECT COUNT(*) AS cnt FROM public.seller_registration_verification_history WHERE application_id = %s::uuid",
                (application_id,),
            )
            total = int(cur.fetchone()["cnt"])
            cur.execute(
                """
                SELECT *
                  FROM public.seller_registration_verification_history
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


def start_application_review(application_id: str, admin_user_id: str, *, expected_version: int) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT * FROM public.seller_registration_applications WHERE id = %s::uuid FOR UPDATE",
                    (application_id,),
                )
                row = cur.fetchone()
                if not row or row.get("erased_at") is not None:
                    raise CommerceNotFound("SELLER_REVIEW_NOT_FOUND", "Seller registration application not found")
                app_row = dict(row)
                if int(app_row["version"]) != int(expected_version):
                    raise CommerceConflict("SELLER_APP_VERSION_CONFLICT", f"Version mismatch: expected {expected_version}, current {app_row['version']}")
                if app_row["status"] != "SUBMITTED":
                    raise CommerceConflict("SELLER_APP_INVALID_STATE", f"Only SUBMITTED applications can start review (current: {app_row['status']})")

                cur.execute(
                    """
                    UPDATE public.seller_registration_applications
                       SET status = 'UNDER_REVIEW',
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING id, status, version, updated_at
                    """,
                    (application_id,),
                )
                upd = dict(cur.fetchone())
                _write_app_audit(
                    cur,
                    application_id=application_id,
                    actor_user_id=admin_user_id,
                    action="STATUS_CHANGE",
                    old_status="SUBMITTED",
                    new_status="UNDER_REVIEW",
                    details={"version": int(upd["version"])},
                )
                return _ser_row(upd)
    finally:
        conn.close()


def request_application_corrections(
    application_id: str,
    admin_user_id: str,
    *,
    expected_version: int,
    reason: str,
    items: list[dict[str, Any]],
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT * FROM public.seller_registration_applications WHERE id = %s::uuid FOR UPDATE",
                    (application_id,),
                )
                row = cur.fetchone()
                if not row or row.get("erased_at") is not None:
                    raise CommerceNotFound("SELLER_REVIEW_NOT_FOUND", "Seller registration application not found")
                app_row = dict(row)
                if int(app_row["version"]) != int(expected_version):
                    raise CommerceConflict("SELLER_APP_VERSION_CONFLICT", f"Version mismatch: expected {expected_version}, current {app_row['version']}")
                if app_row["status"] not in ("SUBMITTED", "UNDER_REVIEW"):
                    raise CommerceConflict("SELLER_APP_INVALID_STATE", f"Cannot request corrections in status '{app_row['status']}'")

                tree = _get_version_tree_in_cur(cur, str(app_row["form_version_id"]))
                for it in items:
                    _resolve_field_spec_for_path(tree, it["field_path"])
                    cur.execute(
                        "SELECT status FROM public.seller_registration_application_verifications WHERE application_id = %s::uuid AND target_type = %s AND field_path = %s FOR UPDATE",
                        (application_id, it["target_type"], it["field_path"]),
                    )
                    prev = cur.fetchone()
                    old_st = prev["status"] if prev else None
                    cur.execute(
                        """
                        INSERT INTO public.seller_registration_application_verifications (
                            application_id, target_type, field_path, status, notes, reviewed_by, reviewed_at
                        )
                        VALUES (%s::uuid, %s, %s, 'CORRECTION_REQUIRED', %s, %s::uuid, NOW())
                        ON CONFLICT (application_id, target_type, field_path) DO UPDATE
                           SET status = 'CORRECTION_REQUIRED',
                               notes = EXCLUDED.notes,
                               reviewed_by = EXCLUDED.reviewed_by,
                               reviewed_at = NOW(),
                               invalidated_at = NULL,
                               invalidation_reason = NULL,
                               updated_at = NOW()
                        RETURNING id::text AS id
                        """,
                        (application_id, it["target_type"], it["field_path"], it["notes"], admin_user_id),
                    )
                    vid = cur.fetchone()["id"]
                    _append_verif_history(
                        cur,
                        application_id=application_id,
                        verification_id=vid,
                        target_type=it["target_type"],
                        field_path=it["field_path"],
                        document_id=None,
                        actor_user_id=admin_user_id,
                        event_type="CORRECTION_REQUESTED",
                        old_status=old_st,
                        new_status="CORRECTION_REQUIRED",
                        notes=it["notes"],
                    )

                cur.execute(
                    """
                    UPDATE public.seller_registration_applications
                       SET status = 'CHANGES_REQUESTED',
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING id, status, version, updated_at
                    """,
                    (application_id,),
                )
                upd = dict(cur.fetchone())
                _write_app_audit(
                    cur,
                    application_id=application_id,
                    actor_user_id=admin_user_id,
                    action="CORRECTION_REQUESTED",
                    old_status=app_row["status"],
                    new_status="CHANGES_REQUESTED",
                    changed_field_paths=[it["field_path"] for it in items],
                    details={"reason": reason, "version": int(upd["version"])},
                )
                return _ser_row(upd)
    finally:
        conn.close()


def reject_application(
    application_id: str,
    admin_user_id: str,
    *,
    expected_version: int,
    reason: str,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT * FROM public.seller_registration_applications WHERE id = %s::uuid FOR UPDATE",
                    (application_id,),
                )
                row = cur.fetchone()
                if not row or row.get("erased_at") is not None:
                    raise CommerceNotFound("SELLER_REVIEW_NOT_FOUND", "Seller registration application not found")
                app_row = dict(row)
                if int(app_row["version"]) != int(expected_version):
                    raise CommerceConflict("SELLER_APP_VERSION_CONFLICT", f"Version mismatch: expected {expected_version}, current {app_row['version']}")
                if app_row["status"] not in ("SUBMITTED", "UNDER_REVIEW", "CHANGES_REQUESTED"):
                    raise CommerceConflict("SELLER_APP_INVALID_STATE", f"Cannot reject application in status '{app_row['status']}'")

                cur.execute(
                    """
                    UPDATE public.seller_registration_applications
                       SET status = 'REJECTED',
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING id, status, version, updated_at
                    """,
                    (application_id,),
                )
                upd = dict(cur.fetchone())
                _write_app_audit(
                    cur,
                    application_id=application_id,
                    actor_user_id=admin_user_id,
                    action="STATUS_CHANGE",
                    old_status=app_row["status"],
                    new_status="REJECTED",
                    details={"reason": reason, "version": int(upd["version"])},
                )
                return _ser_row(upd)
    finally:
        conn.close()


def authorize_admin_document_download(application_id: str, document_id: str, admin_user_id: str) -> dict[str, str]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT d.*
                      FROM public.seller_registration_application_documents d
                      JOIN public.seller_registration_applications a ON a.id = d.application_id
                     WHERE d.id = %s::uuid AND d.application_id = %s::uuid AND a.erased_at IS NULL
                    """,
                    (document_id, application_id),
                )
                row = cur.fetchone()
                if not row or row["status"] in ("DELETED", "ERASED"):
                    raise CommerceNotFound("SELLER_DOC_NOT_FOUND", "Seller document not found")
                if not is_document_eligible_for_workflow(status=row["status"], scan_status=row["scan_status"]):
                    raise CommerceConflict("SELLER_DOC_NOT_CLEAN", f"Admin download blocked while status={row['status']} scan_status='{row['scan_status']}'")
                if not row.get("storage_object_path"):
                    raise CommerceNotFound("SELLER_DOC_NOT_FOUND", "Document file unavailable")

                _write_app_audit(
                    cur,
                    application_id=application_id,
                    actor_user_id=admin_user_id,
                    action="ADMIN_DOCUMENT_DOWNLOAD",
                    changed_field_paths=[row["field_code"]],
                    details={"document_id": document_id, "version_number": int(row["version_number"])},
                )
                return {
                    "storage_bucket": row["storage_bucket"],
                    "storage_object_path": row["storage_object_path"],
                    "mime_type": row["mime_type"],
                    "original_filename": row["original_filename"],
                }
    finally:
        conn.close()


def _extract_brand_candidates(hydrated: dict[str, Any]) -> list[dict[str, Optional[str]]]:
    """Extract candidate brand items from repeatable 'brands' group items."""
    items = hydrated.get("brands")
    if not isinstance(items, list):
        return []
    out: list[dict[str, Optional[str]]] = []
    for idx, it in enumerate(items):
        if not isinstance(it, dict):
            continue
        raw_id = it.get("brand_id")
        raw_slug = it.get("brand_slug") or it.get("slug") or ""
        raw_name = (
            it.get("brand_name")
            or it.get("name")
            or it.get("brand")
            or it.get("title")
            or ""
        )
        bid = str(raw_id).strip() if raw_id is not None and str(raw_id).strip() else None
        bslug = str(raw_slug).strip().lower() or None
        bname = str(raw_name).strip() or None
        if not bid and not bslug and not bname:
            continue
        out.append(
            {
                "brand_id": bid,
                "brand_slug": bslug,
                "brand_name": bname,
                "repeatable_item_id": str(it.get("_item_id") or idx),
            }
        )
    return out


def _resolve_brand_candidates(cur, hydrated: dict[str, Any]) -> list[dict[str, Any]]:
    """Resolve and disambiguate repeatable brand items against public.commerce_brands."""
    candidates = _extract_brand_candidates(hydrated)
    require_existing = (os.environ.get("SELLER_APPROVAL_REQUIRE_EXISTING_BRAND") or "false").strip().lower() == "true"
    resolved: list[dict[str, Any]] = []
    seen_names: set[str] = set()
    seen_ids: set[str] = set()

    for bc in candidates:
        bid = bc["brand_id"]
        bslug = bc["brand_slug"]
        bname = bc["brand_name"]
        item_id = bc["repeatable_item_id"]

        matched_id: Optional[str] = None
        final_name = bname or ""
        resolution_status = "UNMAPPED"

        if bid:
            try:
                UUID(bid)
            except ValueError as exc:
                raise CommerceValidationError(
                    "SELLER_APPROVAL_BRAND_INVALID",
                    f"Invalid brand_id UUID '{bid}'",
                ) from exc
            cur.execute(
                """
                SELECT id, name, slug, is_active
                  FROM public.commerce_brands
                 WHERE id = %s::uuid AND deleted_at IS NULL
                """,
                (bid,),
            )
            row = cur.fetchone()
            if not row or not row["is_active"]:
                raise CommerceConflict(
                    "SELLER_APPROVAL_BRAND_UNRESOLVED",
                    f"Catalog brand '{bid}' does not exist or is inactive",
                )
            if bname and bname.strip().lower() != str(row["name"]).strip().lower():
                raise CommerceConflict(
                    "SELLER_APPROVAL_BRAND_AMBIGUOUS",
                    f"Brand name '{bname}' conflicts with catalog brand '{row['name']}'",
                )
            matched_id = str(row["id"])
            final_name = str(row["name"]).strip()
            resolution_status = "MATCHED_BY_ID"
        else:
            matches: list[dict[str, Any]] = []
            if bslug and bname:
                cur.execute(
                    """
                    SELECT id, name, slug
                      FROM public.commerce_brands
                     WHERE deleted_at IS NULL AND is_active = true
                       AND (LOWER(slug) = LOWER(%s) OR LOWER(name) = LOWER(%s))
                    """,
                    (bslug, bname),
                )
                matches = [dict(r) for r in cur.fetchall()]
            elif bslug:
                cur.execute(
                    """
                    SELECT id, name, slug
                      FROM public.commerce_brands
                     WHERE deleted_at IS NULL AND is_active = true
                       AND LOWER(slug) = LOWER(%s)
                    """,
                    (bslug,),
                )
                matches = [dict(r) for r in cur.fetchall()]
            elif bname:
                cur.execute(
                    """
                    SELECT id, name, slug
                      FROM public.commerce_brands
                     WHERE deleted_at IS NULL AND is_active = true
                       AND LOWER(name) = LOWER(%s)
                    """,
                    (bname,),
                )
                matches = [dict(r) for r in cur.fetchall()]

            if len(matches) > 1:
                raise CommerceConflict(
                    "SELLER_APPROVAL_BRAND_AMBIGUOUS",
                    f"Brand '{bname or bslug}' matches multiple catalog brands",
                )
            if len(matches) == 1:
                matched_id = str(matches[0]["id"])
                final_name = str(matches[0]["name"]).strip()
                resolution_status = "MATCHED_BY_SLUG" if bslug and not bname else "MATCHED_BY_NAME"
            elif require_existing:
                raise CommerceValidationError(
                    "SELLER_APPROVAL_BRAND_UNRESOLVED",
                    f"Brand '{bname or bslug}' could not be resolved to an existing catalog brand",
                )
            else:
                final_name = bname or bslug or ""

        if not final_name:
            raise CommerceValidationError("SELLER_APPROVAL_BRAND_INVALID", "Brand entry must include a valid brand name")

        name_key = final_name.lower()
        if name_key in seen_names:
            raise CommerceConflict(
                "SELLER_APPROVAL_BRAND_AMBIGUOUS",
                f"Duplicate brand '{final_name}' within seller application",
            )
        seen_names.add(name_key)

        if matched_id:
            if matched_id in seen_ids:
                raise CommerceConflict(
                    "SELLER_APPROVAL_BRAND_AMBIGUOUS",
                    f"Catalog brand '{matched_id}' referenced more than once in seller application",
                )
            seen_ids.add(matched_id)

        resolved.append(
            {
                "brand_id": matched_id,
                "brand_name": final_name,
                "repeatable_item_id": item_id,
                "resolution_status": resolution_status,
            }
        )

    return resolved


def _extract_normalized_entity_values(hydrated: dict[str, Any]) -> dict[str, str]:
    out: dict[str, str] = {}
    for key in ("gstin", "pan", "pan_number", "cin", "tax_id", "legal_name", "business_name"):
        raw = hydrated.get(key)
        if not isinstance(raw, str):
            continue
        cleaned = re.sub(r"\s+", " ", raw.strip()).lower()
        if not cleaned:
            continue
        if key in ("gstin", "pan", "pan_number", "cin", "tax_id"):
            cleaned = cleaned.replace(" ", "").upper()
        out[key] = cleaned
    return out


def _compute_legal_entity_fingerprints(hydrated: dict[str, Any]) -> tuple[Optional[str], dict[str, str]]:
    """Compute keyed HMAC-SHA256 entity fingerprints (zero raw PII persisted)."""
    norm = _extract_normalized_entity_values(hydrated)
    fingerprints: dict[str, str] = {}
    fp_ver: Optional[str] = None
    for key, cleaned in norm.items():
        ver, digest = compute_sensitive_fingerprint_with_version(
            cleaned,
            application_id="legal_entity_registry",
            field_path=key,
        )
        fp_ver = ver
        fingerprints[key] = digest
    return fp_ver, fingerprints


def _enforce_no_duplicate_legal_entity(
    cur,
    *,
    applicant_user_id: str,
    normalized_values: dict[str, str],
) -> None:
    allow_multi = (os.environ.get("SELLER_APPROVAL_ALLOW_MULTI_SELLER_OWNER") or "false").strip().lower() == "true"
    if not allow_multi:
        cur.execute(
            """
            SELECT s.id, s.seller_code
              FROM public.commerce_seller_members m
              JOIN public.commerce_sellers s ON s.id = m.seller_id
             WHERE m.user_id = %s::uuid
               AND m.member_role = 'OWNER'
               AND m.status = 'ACTIVE'
               AND s.deleted_at IS NULL
               AND s.status <> 'ARCHIVED'
               AND s.seller_type = 'THIRD_PARTY'
             LIMIT 1
            """,
            (applicant_user_id,),
        )
        existing_owner = cur.fetchone()
        if existing_owner:
            raise CommerceConflict(
                "SELLER_APPROVAL_DUPLICATE_LEGAL_ENTITY",
                f"Applicant already owns active THIRD_PARTY seller '{existing_owner['seller_code']}'",
            )

    strong_keys = ("gstin", "pan", "pan_number", "cin", "tax_id")
    has_strong = any(k in normalized_values for k in strong_keys)
    check_keys = [k for k in strong_keys if k in normalized_values] if has_strong else [
        k for k in ("legal_name", "business_name") if k in normalized_values
    ]
    if not check_keys:
        return

    cur.execute(
        """
        SELECT id, seller_code, metadata_json
          FROM public.commerce_sellers
         WHERE deleted_at IS NULL
           AND status <> 'ARCHIVED'
           AND seller_type = 'THIRD_PARTY'
        """
    )
    for row in cur.fetchall():
        meta = row.get("metadata_json") or {}
        if not isinstance(meta, dict):
            continue
        existing_fp = meta.get("entity_fingerprints")
        existing_ver = meta.get("entity_fingerprint_key_version")
        if not isinstance(existing_fp, dict):
            continue
        for k in check_keys:
            expected_digest = existing_fp.get(k)
            if expected_digest and verify_sensitive_fingerprint(
                normalized_values[k],
                expected_digest,
                application_id="legal_entity_registry",
                field_path=k,
                key_version=existing_ver,
            ):
                raise CommerceConflict(
                    "SELLER_APPROVAL_DUPLICATE_LEGAL_ENTITY",
                    f"Legal entity identifier '{k}' is already registered under seller '{row['seller_code']}'",
                )


def _derive_seller_code(application_id: str, requested: Optional[str]) -> str:
    if requested:
        return requested
    compact = re.sub(r"[^A-Z0-9]", "", application_id.upper())[:10]
    return f"SLR_{compact}"


def _derive_display_name(hydrated: dict[str, Any], requested: Optional[str], fallback_code: str) -> str:
    if requested:
        return requested
    for key in ("business_name", "legal_name", "company_name", "store_name", "display_name", "full_name"):
        val = hydrated.get(key)
        if isinstance(val, str) and val.strip():
            return val.strip()[:160]
    return fallback_code


def approve_application(
    application_id: str,
    admin_user_id: str,
    *,
    expected_version: int,
    seller_code: Optional[str] = None,
    display_name: Optional[str] = None,
    default_inventory_authority: str = "LOCAL",
    default_fulfilment_mode: str = "PARTNER",
    notes: Optional[str] = None,
) -> dict[str, Any]:
    """Atomically approve an UNDER_REVIEW application and activate THIRD_PARTY seller."""
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT pg_advisory_xact_lock(hashtext('seller_app_approve:' || %s))",
                    (application_id,),
                )
                cur.execute(
                    "SELECT * FROM public.seller_registration_applications WHERE id = %s::uuid FOR UPDATE",
                    (application_id,),
                )
                row = cur.fetchone()
                if not row or row.get("erased_at") is not None:
                    raise CommerceNotFound("SELLER_REVIEW_NOT_FOUND", "Seller registration application not found")
                app_row = dict(row)

                # Idempotent repeat approval check
                if app_row["status"] == "APPROVED":
                    cur.execute(
                        "SELECT * FROM public.commerce_sellers WHERE approved_application_id = %s::uuid AND deleted_at IS NULL",
                        (application_id,),
                    )
                    seller_row = cur.fetchone()
                    if not seller_row:
                        raise CommerceConflict("SELLER_APPROVAL_STATE_INCONSISTENT", "Approved application missing linked seller")
                    seller_dict = _ser_row(dict(seller_row))
                    cur.execute(
                        "SELECT * FROM public.commerce_seller_members WHERE seller_id = %s::uuid ORDER BY created_at ASC",
                        (seller_dict["id"],),
                    )
                    members = [_ser_row(dict(m)) for m in cur.fetchall()]
                    cur.execute(
                        "SELECT * FROM public.commerce_seller_brands WHERE seller_id = %s::uuid ORDER BY created_at ASC",
                        (seller_dict["id"],),
                    )
                    brands = [_ser_row(dict(b)) for b in cur.fetchall()]
                    cur.execute(
                        "SELECT * FROM public.seller_registration_approval_snapshots WHERE application_id = %s::uuid",
                        (application_id,),
                    )
                    snap = cur.fetchone()
                    return {
                        "duplicate": True,
                        "application": {
                            "id": str(app_row["id"]),
                            "status": app_row["status"],
                            "version": int(app_row["version"]),
                        },
                        "seller": seller_dict,
                        "memberships": members,
                        "brands": brands,
                        "snapshot": _ser_row(dict(snap)) if snap else None,
                    }

                if int(app_row["version"]) != int(expected_version):
                    raise CommerceConflict(
                        "SELLER_APP_VERSION_CONFLICT",
                        f"Version mismatch: expected {expected_version}, current {app_row['version']}",
                    )
                if app_row["status"] != "UNDER_REVIEW":
                    raise CommerceConflict(
                        "SELLER_APP_INVALID_STATE",
                        f"Application in status '{app_row['status']}' cannot be approved (must be UNDER_REVIEW)",
                    )

                cur.execute(
                    "SELECT * FROM public.seller_registration_application_sensitive_values WHERE application_id = %s::uuid ORDER BY field_path",
                    (application_id,),
                )
                sens_rows = [dict(r) for r in cur.fetchall()]
                tree = _get_version_tree_in_cur(cur, str(app_row["form_version_id"]))
                hydrated = _hydrate_decrypted_answers(application_id, app_row.get("answers_json") or {}, sens_rows)
                evaluation = evaluate_form_submission(tree, hydrated, include_raw_normalized=False, stored_mode=True)
                completeness = _compute_completeness(evaluation)
                if not evaluation["is_valid"] or not completeness.get("is_complete"):
                    raise CommerceConflict(
                        "SELLER_APPROVAL_PREREQUISITES_UNMET",
                        "Application completeness and validation checks must pass before approval",
                    )

                cur.execute(
                    """
                    SELECT *
                      FROM public.seller_registration_application_documents
                     WHERE application_id = %s::uuid AND is_current = true AND status <> 'ERASED' AND status <> 'DELETED'
                     ORDER BY field_code, repeatable_item_id NULLS FIRST
                     FOR UPDATE
                    """,
                    (application_id,),
                )
                current_docs = [dict(d) for d in cur.fetchall()]
                today = date.today()
                for d in current_docs:
                    if not is_document_eligible_for_workflow(status=d["status"], scan_status=d["scan_status"]):
                        raise CommerceConflict(
                            "SELLER_DOC_NOT_CLEAN",
                            f"Document '{d['field_code']}' is not eligible for approval ({d['status']}/{d['scan_status']})",
                        )
                    if d.get("expiry_date") is not None and d["expiry_date"] < today:
                        raise CommerceConflict(
                            "SELLER_APPROVAL_DOCUMENT_EXPIRED",
                            f"Document '{d['field_code']}' expired on {d['expiry_date'].isoformat()}",
                        )

                cur.execute(
                    """
                    SELECT *
                      FROM public.seller_registration_application_verifications
                     WHERE application_id = %s::uuid
                     ORDER BY target_type, field_path
                     FOR UPDATE
                    """,
                    (application_id,),
                )
                verifs = [dict(v) for v in cur.fetchall()]
                targets = _collect_required_verification_targets(tree, evaluation, hydrated)
                verif_summary = _compute_verification_summary(app_row, completeness, targets, verifs, current_docs)
                if not verif_summary["is_ready_for_approval"]:
                    raise CommerceConflict(
                        "SELLER_APPROVAL_NOT_READY",
                        "; ".join(verif_summary["approval_blockers"][:5]),
                    )

                # Re-verify every VERIFIED target against live values / documents (key-rotation aware)
                doc_by_path: dict[str, dict[str, Any]] = {}
                for d in current_docs:
                    fpath = f"{d['group_code']}[{d['repeatable_item_id']}].{d['field_code']}" if d.get("group_code") else d["field_code"]
                    doc_by_path[fpath] = d

                for v in verifs:
                    if v["status"] != "VERIFIED":
                        continue
                    if v["target_type"] == "DOCUMENT":
                        d = doc_by_path.get(v["field_path"])
                        if not d or str(d["id"]) != str(v.get("document_id")) or d["sha256_hex"] != v.get("verified_value_sha256"):
                            raise CommerceConflict(
                                "SELLER_APPROVAL_VERIFICATION_STALE",
                                f"Document verification for '{v['field_path']}' does not match current file",
                            )
                    else:
                        spec, gcode, iid, lcode = _resolve_field_spec_for_path(tree, v["field_path"])
                        cur_val = _extract_hydrated_value(hydrated, gcode, iid, lcode)
                        if cur_val is not None:
                            if _is_sensitive_field(spec):
                                try:
                                    ok = verify_sensitive_fingerprint(
                                        cur_val,
                                        v.get("verified_value_sha256") or "",
                                        application_id=application_id,
                                        field_path=v["field_path"],
                                        key_version=v.get("fingerprint_key_version"),
                                    )
                                except EncryptionUnavailableError as exc:
                                    raise CommerceError("SELLER_APP_ENCRYPTION_UNAVAILABLE", str(exc), status_code=503) from exc
                                if not ok:
                                    raise CommerceConflict(
                                        "SELLER_APPROVAL_VERIFICATION_STALE",
                                        f"Sensitive verification fingerprint mismatch for '{v['field_path']}'",
                                    )
                            elif _value_sha256(cur_val) != v.get("verified_value_sha256"):
                                raise CommerceConflict(
                                    "SELLER_APPROVAL_VERIFICATION_STALE",
                                    f"Field verification digest mismatch for '{v['field_path']}'",
                                )

                resolved_brands = _resolve_brand_candidates(cur, hydrated)
                try:
                    entity_fp_ver, entity_fingerprints = _compute_legal_entity_fingerprints(hydrated)
                except EncryptionUnavailableError as exc:
                    raise CommerceError("SELLER_APP_ENCRYPTION_UNAVAILABLE", str(exc), status_code=503) from exc
                _enforce_no_duplicate_legal_entity(
                    cur,
                    applicant_user_id=str(app_row["applicant_user_id"]),
                    normalized_values=_extract_normalized_entity_values(hydrated),
                )

                final_code = _derive_seller_code(application_id, seller_code)
                final_name = _derive_display_name(hydrated, display_name, final_code)

                try:
                    cur.execute(
                        """
                        INSERT INTO public.commerce_sellers (
                            seller_code, display_name, seller_type,
                            default_inventory_authority, default_fulfilment_mode,
                            status, metadata_json, approved_application_id, approved_at,
                            created_by, updated_by
                        )
                        VALUES (%s, %s, 'THIRD_PARTY', %s, %s, 'ACTIVE', %s, %s::uuid, NOW(), %s::uuid, %s::uuid)
                        RETURNING *
                        """,
                        (
                            final_code,
                            final_name,
                            default_inventory_authority,
                            default_fulfilment_mode,
                            Json({
                                "application_id": application_id,
                                "form_code": app_row["form_code"],
                                "entity_fingerprint_key_version": entity_fp_ver,
                                "entity_fingerprints": entity_fingerprints,
                            }),
                            application_id,
                            admin_user_id,
                            admin_user_id,
                        ),
                    )
                except psycopg2.errors.UniqueViolation as exc:
                    raise CommerceConflict("COMMERCE_DUPLICATE_SELLER", "Seller code already exists") from exc
                seller_row = dict(cur.fetchone())
                seller_id = str(seller_row["id"])

                _write_catalog_audit(
                    cur,
                    entity_type="SELLER",
                    entity_id=seller_id,
                    actor_user_id=admin_user_id,
                    action="CREATE",
                    old_values=None,
                    new_values={
                        "seller_code": final_code,
                        "seller_type": "THIRD_PARTY",
                        "status": "ACTIVE",
                        "approved_application_id": application_id,
                    },
                    reason="seller_registration_approved",
                )

                cur.execute(
                    """
                    INSERT INTO public.commerce_seller_members (
                        seller_id, user_id, member_role, status, granted_by
                    )
                    VALUES (%s::uuid, %s::uuid, 'OWNER', 'ACTIVE', %s::uuid)
                    RETURNING *
                    """,
                    (seller_id, str(app_row["applicant_user_id"]), admin_user_id),
                )
                membership_row = dict(cur.fetchone())

                created_brands: list[dict[str, Any]] = []
                for bc in resolved_brands:
                    cur.execute(
                        """
                        INSERT INTO public.commerce_seller_brands (
                            seller_id, brand_id, brand_name, application_id,
                            repeatable_item_id, status, approved_by
                        )
                        VALUES (%s::uuid, %s::uuid, %s, %s::uuid, %s, 'APPROVED', %s::uuid)
                        RETURNING *
                        """,
                        (seller_id, bc["brand_id"], bc["brand_name"], application_id, bc["repeatable_item_id"], admin_user_id),
                    )
                    row_b = dict(cur.fetchone())
                    row_b["resolution_status"] = bc["resolution_status"]
                    created_brands.append(row_b)

                masked_answers = _build_masked_answers(app_row.get("answers_json") or {}, sens_rows)
                docs_snap = [
                    {
                        "id": str(d["id"]),
                        "field_code": d["field_code"],
                        "group_code": d.get("group_code"),
                        "repeatable_item_id": d.get("repeatable_item_id"),
                        "version_number": int(d["version_number"]),
                        "sha256_hex": d["sha256_hex"],
                        "expiry_date": d["expiry_date"].isoformat() if d.get("expiry_date") else None,
                        "scan_status": d["scan_status"],
                    }
                    for d in current_docs
                ]
                verifs_snap = [
                    {
                        "target_type": v["target_type"],
                        "field_path": v["field_path"],
                        "status": v["status"],
                        "document_id": str(v["document_id"]) if v.get("document_id") else None,
                        "verified_value_sha256": v.get("verified_value_sha256"),
                        "fingerprint_key_version": v.get("fingerprint_key_version"),
                        "reviewed_at": v["reviewed_at"].isoformat() if v.get("reviewed_at") else None,
                    }
                    for v in verifs
                ]
                brands_snap = [
                    {
                        "brand_name": b["brand_name"],
                        "brand_id": str(b["brand_id"]) if b.get("brand_id") else None,
                        "resolution_status": b.get("resolution_status"),
                    }
                    for b in created_brands
                ]
                snap_payload = {
                    "application_id": application_id,
                    "seller_id": seller_id,
                    "form_version_id": str(app_row["form_version_id"]),
                    "form_version_number": int(app_row["form_version_number"]),
                    "form_schema_sha256": app_row["form_schema_sha256"],
                    "masked_answers": masked_answers,
                    "documents": docs_snap,
                    "verifications": verifs_snap,
                    "approved_brands": brands_snap,
                }
                snap_sha = hashlib.sha256(
                    json.dumps(snap_payload, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
                ).hexdigest()

                cur.execute(
                    """
                    INSERT INTO public.seller_registration_approval_snapshots (
                        application_id, seller_id, form_version_id, form_version_number,
                        form_schema_sha256, masked_answers_json, documents_snapshot_json,
                        verifications_snapshot_json, approved_brands_json, snapshot_sha256, approved_by
                    )
                    VALUES (%s::uuid, %s::uuid, %s::uuid, %s, %s, %s, %s, %s, %s, %s, %s::uuid)
                    RETURNING *
                    """,
                    (
                        application_id,
                        seller_id,
                        str(app_row["form_version_id"]),
                        int(app_row["form_version_number"]),
                        app_row["form_schema_sha256"],
                        Json(masked_answers),
                        Json(docs_snap),
                        Json(verifs_snap),
                        Json(brands_snap),
                        snap_sha,
                        admin_user_id,
                    ),
                )
                snapshot_row = dict(cur.fetchone())

                cur.execute(
                    """
                    UPDATE public.seller_registration_applications
                       SET status = 'APPROVED',
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING id, status, version, updated_at
                    """,
                    (application_id,),
                )
                upd_app = dict(cur.fetchone())

                _write_app_audit(
                    cur,
                    application_id=application_id,
                    actor_user_id=admin_user_id,
                    action="APPROVED",
                    old_status="UNDER_REVIEW",
                    new_status="APPROVED",
                    details={"seller_id": seller_id, "snapshot_id": str(snapshot_row["id"]), "notes": notes},
                )
                _write_app_audit(
                    cur,
                    application_id=application_id,
                    actor_user_id=admin_user_id,
                    action="SELLER_ACTIVATED",
                    old_status="APPROVED",
                    new_status="APPROVED",
                    details={"seller_id": seller_id, "seller_code": final_code, "brand_count": len(created_brands)},
                )
                return {
                    "duplicate": False,
                    "application": _ser_row(upd_app),
                    "seller": _ser_row(seller_row),
                    "memberships": [_ser_row(membership_row)],
                    "brands": [_ser_row(b) for b in created_brands],
                    "snapshot": _ser_row(snapshot_row),
                }
    finally:
        conn.close()
