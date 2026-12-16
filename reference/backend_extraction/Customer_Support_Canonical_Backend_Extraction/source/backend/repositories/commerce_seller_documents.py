"""PostgreSQL repository for Phase O.4 — Secure Seller Document Management."""
from __future__ import annotations

import datetime
import hashlib
import mimetypes
import re
from typing import Any, Optional
from uuid import uuid4

from psycopg2.extras import Json, RealDictCursor

from integrations.storage import delete_object, local_object_path, local_storage_enabled, put_object_bytes
from repositories.commerce_catalog import (
    CommerceConflict,
    CommerceError,
    CommerceNotFound,
    CommerceValidationError,
)
from repositories.commerce_seller_applications import (
    _EDITABLE_STATUSES,
    _compute_completeness,
    _hydrate_decrypted_answers,
    _ser_row,
    _split_and_encrypt_answers,
    _write_app_audit,
)
from repositories.commerce_seller_form import _get_version_tree_in_cur
from repositories.profiles import _get_connection
from services.account_erasure_service import process_pending_media_erasures
from services.commerce_document_scanner import (
    _contains_eicar_signature,
    is_document_eligible_for_workflow,
    is_local_manual_review_policy_enabled,
    sanitize_filename,
    scan_bytes,
    validate_document_bytes,
)
from services.commerce_field_validators import SERVER_MAX_FILE_SIZE_BYTES, UPLOAD_FIELD_TYPES
from services.commerce_seller_form_rules import evaluate_form_submission

SELLER_DOCUMENTS_BUCKET = "seller-documents"
_ITEM_ID_RE = re.compile(r"^[A-Za-z0-9_-]{1,64}$")
_ISO_DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")


def _find_upload_field_spec(
    tree: dict[str, Any],
    *,
    field_code: str,
    group_code: Optional[str] = None,
) -> dict[str, Any]:
    for sec in tree.get("sections") or []:
        if not sec.get("is_enabled", True):
            continue
        for fld in sec.get("fields") or []:
            if not fld.get("is_enabled", True):
                continue
            if group_code:
                if fld["field_code"] == group_code and fld["field_type"] == "REPEATABLE_GROUP":
                    for ch in fld.get("children") or []:
                        if ch.get("is_enabled", True) and ch["field_code"] == field_code:
                            if ch["field_type"] not in UPLOAD_FIELD_TYPES:
                                raise CommerceValidationError(
                                    "SELLER_DOC_VALIDATION_FAILED",
                                    f"Field '{group_code}.{field_code}' is not a DOCUMENT or IMAGE field",
                                )
                            return ch
            elif fld["field_code"] == field_code:
                if fld["field_type"] not in UPLOAD_FIELD_TYPES:
                    raise CommerceValidationError(
                        "SELLER_DOC_VALIDATION_FAILED",
                        f"Field '{field_code}' is not a DOCUMENT or IMAGE field",
                    )
                return fld
    raise CommerceValidationError(
        "SELLER_DOC_VALIDATION_FAILED",
        f"Enabled upload field '{f'{group_code}.{field_code}' if group_code else field_code}' not found in pinned form",
    )


def _format_doc_row(row: dict[str, Any]) -> dict[str, Any]:
    out = _ser_row(row)
    out.pop("storage_object_path", None)
    out.pop("storage_bucket", None)
    return out


def _enqueue_doc_outbox(cur, canonical_user_id: Optional[str], object_path: Optional[str]) -> None:
    if not object_path or not canonical_user_id:
        return
    cur.execute(
        """
        SELECT EXISTS (
            SELECT 1 FROM information_schema.tables
             WHERE table_schema = 'public' AND table_name = 'media_erasure_outbox'
        )
        """
    )
    if not cur.fetchone()["exists"]:
        return
    cur.execute(
        """
        INSERT INTO public.media_erasure_outbox (
            canonical_user_id, domain, source_bucket, object_path, is_private, status
        )
        VALUES (%s::uuid, 'support', %s, %s, true, 'pending')
        """,
        (canonical_user_id, SELLER_DOCUMENTS_BUCKET, object_path),
    )


def _persist_answers_in_cur(
    cur,
    *,
    app_id: str,
    tree: dict[str, Any],
    merged_answers: dict[str, Any],
) -> dict[str, Any]:
    evaluation = evaluate_form_submission(tree, merged_answers, include_raw_normalized=True, stored_mode=True)
    completeness = _compute_completeness(evaluation)
    raw_norm = evaluation.get("_internal_normalized_answers") or {}
    plain_json, enc_rows = _split_and_encrypt_answers(app_id, tree, raw_norm)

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
        (Json(plain_json), Json(completeness), app_id),
    )
    updated_app = dict(cur.fetchone())

    cur.execute(
        "DELETE FROM public.seller_registration_application_sensitive_values WHERE application_id = %s::uuid",
        (app_id,),
    )
    for fpath, fcode, sens_level, env in enc_rows:
        cur.execute(
            """
            INSERT INTO public.seller_registration_application_sensitive_values (
                application_id, field_path, field_code, sensitivity,
                key_version, algorithm, nonce_b64, ciphertext_b64, masked_preview
            )
            VALUES (%s::uuid, %s, %s, %s, %s, %s, %s, %s, %s)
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
    return updated_app


def _validate_expiry_date(spec: dict[str, Any], expiry_date: Optional[str]) -> Optional[str]:
    if expiry_date is None or not str(expiry_date).strip():
        if spec.get("requires_expiry_date"):
            raise CommerceValidationError(
                "SELLER_DOC_VALIDATION_FAILED",
                f"Field '{spec['field_code']}' requires an ISO expiry_date (YYYY-MM-DD)",
            )
        return None
    cleaned = str(expiry_date).strip()
    if not _ISO_DATE_RE.fullmatch(cleaned):
        raise CommerceValidationError("SELLER_DOC_VALIDATION_FAILED", "expiry_date must be YYYY-MM-DD")
    try:
        datetime.date.fromisoformat(cleaned)
    except ValueError as exc:
        raise CommerceValidationError("SELLER_DOC_VALIDATION_FAILED", "expiry_date is not a valid date") from exc
    return cleaned


def _attach_doc_ref_to_answers(
    hydrated: dict[str, Any],
    *,
    field_code: str,
    group_code: Optional[str],
    repeatable_item_id: Optional[str],
    doc_ref: Optional[dict[str, Any]],
) -> None:
    if not group_code:
        if doc_ref is None:
            hydrated.pop(field_code, None)
        else:
            hydrated[field_code] = doc_ref
        return

    arr = hydrated.get(group_code)
    if not isinstance(arr, list):
        if doc_ref is None:
            return
        raise CommerceValidationError(
            "SELLER_DOC_VALIDATION_FAILED",
            f"Repeatable group '{group_code}' item '{repeatable_item_id}' does not exist in application answers",
        )
    for item in arr:
        if isinstance(item, dict) and item.get("_item_id") == repeatable_item_id:
            if doc_ref is None:
                item.pop(field_code, None)
            else:
                item[field_code] = doc_ref
            return
    if doc_ref is not None:
        raise CommerceValidationError(
            "SELLER_DOC_VALIDATION_FAILED",
            f"Repeatable group '{group_code}' item '{repeatable_item_id}' not found; save item with _item_id first",
        )


def upload_or_replace_document(
    application_id: str,
    applicant_user_id: str,
    *,
    field_code: str,
    expected_version: int,
    filename: Optional[str],
    mime_type: Optional[str],
    contents: bytes,
    group_code: Optional[str] = None,
    repeatable_item_id: Optional[str] = None,
    expiry_date: Optional[str] = None,
    replace_document_id: Optional[str] = None,
) -> dict[str, Any]:
    if bool(group_code) != bool(repeatable_item_id):
        raise CommerceValidationError(
            "SELLER_DOC_VALIDATION_FAILED",
            "group_code and repeatable_item_id must both be provided together",
        )
    if repeatable_item_id and not _ITEM_ID_RE.fullmatch(repeatable_item_id):
        raise CommerceValidationError(
            "SELLER_DOC_VALIDATION_FAILED",
            "repeatable_item_id must match ^[A-Za-z0-9_-]{1,64}$",
        )

    cleaned_mime = (mime_type or "").strip().lower()
    if not contents:
        raise CommerceValidationError("SELLER_DOC_VALIDATION_FAILED", "Uploaded file is empty")

    sha256_hex = hashlib.sha256(contents).hexdigest()
    safe_name = sanitize_filename(filename)

    conn = _get_connection()
    written_object_path: Optional[str] = None
    old_object_path: Optional[str] = None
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
                app_row = cur.fetchone()
                if not app_row:
                    raise CommerceNotFound("SELLER_APP_NOT_FOUND", "Seller registration application not found")
                app_row = dict(app_row)

                if app_row["status"] not in _EDITABLE_STATUSES:
                    raise CommerceConflict(
                        "SELLER_APP_INVALID_STATE",
                        f"Application in status '{app_row['status']}' cannot upload documents",
                    )
                if int(app_row["version"]) != int(expected_version):
                    raise CommerceConflict(
                        "SELLER_APP_VERSION_CONFLICT",
                        f"Version mismatch: expected {expected_version}, current {app_row['version']}",
                    )

                tree = _get_version_tree_in_cur(cur, str(app_row["form_version_id"]))
                spec = _find_upload_field_spec(tree, field_code=field_code, group_code=group_code)

                allowed_mimes = {m.lower() for m in (spec.get("allowed_mime_types") or [])}
                if cleaned_mime not in allowed_mimes:
                    raise CommerceValidationError(
                        "SELLER_DOC_VALIDATION_FAILED",
                        f"MIME type '{cleaned_mime}' is not allowed for '{field_code}'",
                    )
                max_bytes = min(int(spec.get("max_file_size_bytes") or SERVER_MAX_FILE_SIZE_BYTES), SERVER_MAX_FILE_SIZE_BYTES)
                if len(contents) > max_bytes:
                    raise CommerceValidationError(
                        "SELLER_DOC_TOO_LARGE",
                        f"File exceeds maximum size of {max_bytes} bytes",
                    )

                sig_ok, sig_err = validate_document_bytes(contents, cleaned_mime)
                if not sig_ok:
                    raise CommerceValidationError("SELLER_DOC_VALIDATION_FAILED", sig_err or "Invalid file signature")

                valid_expiry = _validate_expiry_date(spec, expiry_date)

                scan_res = scan_bytes(contents)
                if scan_res["scan_status"] == "INFECTED":
                    _write_app_audit(
                        cur,
                        application_id=application_id,
                        actor_user_id=applicant_user_id,
                        action="DOCUMENT_INFECTED",
                        old_status=app_row["status"],
                        new_status=app_row["status"],
                        changed_field_paths=[f"{group_code}[{repeatable_item_id}].{field_code}" if group_code else field_code],
                        details={"field_code": field_code, "sha256_hex": sha256_hex, "scan_engine": scan_res["scan_engine"]},
                    )
                    conn.commit()
                    raise CommerceValidationError("SELLER_DOC_INFECTED", "Uploaded file failed malware scan")

                # Check existing current document (or explicit replace target)
                if replace_document_id:
                    cur.execute(
                        """
                        SELECT *
                          FROM public.seller_registration_application_documents
                         WHERE id = %s::uuid AND application_id = %s::uuid AND applicant_user_id = %s::uuid
                         FOR UPDATE
                        """,
                        (replace_document_id, application_id, applicant_user_id),
                    )
                    prev_doc = cur.fetchone()
                    if not prev_doc:
                        raise CommerceNotFound("SELLER_DOC_NOT_FOUND", "Document to replace not found")
                    prev_doc = dict(prev_doc)
                    if prev_doc["field_code"] != field_code or prev_doc.get("group_code") != group_code or prev_doc.get("repeatable_item_id") != repeatable_item_id:
                        raise CommerceConflict("SELLER_DOC_CONFLICT", "Replacement target does not match document field slot")
                    if not prev_doc["is_current"] or prev_doc["status"] in ("DELETED", "ERASED", "REPLACED"):
                        raise CommerceConflict("SELLER_DOC_CONFLICT", "Only the current document can be replaced")
                else:
                    cur.execute(
                        """
                        SELECT *
                          FROM public.seller_registration_application_documents
                         WHERE application_id = %s::uuid
                           AND COALESCE(group_code, '') = COALESCE(%s, '')
                           AND COALESCE(repeatable_item_id, '') = COALESCE(%s, '')
                           AND field_code = %s
                           AND is_current = true
                         FOR UPDATE
                        """,
                        (application_id, group_code, repeatable_item_id, field_code),
                    )
                    prev_doc = cur.fetchone()
                    prev_doc = dict(prev_doc) if prev_doc else None

                cur.execute(
                    """
                    SELECT COALESCE(MAX(version_number), 0) AS max_ver
                      FROM public.seller_registration_application_documents
                     WHERE application_id = %s::uuid
                       AND COALESCE(group_code, '') = COALESCE(%s, '')
                       AND COALESCE(repeatable_item_id, '') = COALESCE(%s, '')
                       AND field_code = %s
                    """,
                    (application_id, group_code, repeatable_item_id, field_code),
                )
                next_ver = int(cur.fetchone()["max_ver"]) + 1
                new_doc_id = str(uuid4())
                ext = mimetypes.guess_extension(cleaned_mime) or ".bin"
                object_path = f"applications/{application_id}/{field_code}/{new_doc_id}{ext}"

                put_object_bytes(SELLER_DOCUMENTS_BUCKET, object_path, contents, cleaned_mime, private=True)
                written_object_path = object_path

                if scan_res["scan_status"] == "CLEAN":
                    doc_status = "ACTIVE"
                elif scan_res["scan_status"] in ("SKIPPED_BY_POLICY", "NOT_SCANNED") and is_local_manual_review_policy_enabled():
                    # Preserve honest SKIPPED_BY_POLICY scan_status; never falsely mark CLEAN.
                    doc_status = "ACTIVE"
                else:
                    doc_status = "QUARANTINED"

                if prev_doc:
                    old_object_path = prev_doc.get("storage_object_path")
                    cur.execute(
                        """
                        UPDATE public.seller_registration_application_documents
                           SET is_current = false,
                               status = 'REPLACED',
                               storage_object_path = NULL,
                               updated_at = NOW()
                         WHERE id = %s::uuid
                        """,
                        (prev_doc["id"],),
                    )
                    _enqueue_doc_outbox(cur, applicant_user_id, old_object_path)

                cur.execute(
                    """
                    INSERT INTO public.seller_registration_application_documents (
                        id, application_id, applicant_user_id, field_code, group_code,
                        repeatable_item_id, field_type, sensitivity, version_number,
                        is_current, status, storage_bucket, storage_object_path,
                        original_filename, mime_type, size_bytes, sha256_hex, expiry_date,
                        scan_status, scan_engine, scanned_at, scan_detail
                    )
                    VALUES (
                        %s::uuid, %s::uuid, %s::uuid, %s, %s,
                        %s, %s, %s, %s,
                        true, %s, %s, %s,
                        %s, %s, %s, %s, %s::date,
                        %s, %s, NOW(), %s
                    )
                    RETURNING *
                    """,
                    (
                        new_doc_id,
                        application_id,
                        applicant_user_id,
                        field_code,
                        group_code,
                        repeatable_item_id,
                        spec["field_type"],
                        spec["sensitivity"],
                        next_ver,
                        doc_status,
                        SELLER_DOCUMENTS_BUCKET,
                        object_path,
                        safe_name,
                        cleaned_mime,
                        len(contents),
                        sha256_hex,
                        valid_expiry,
                        scan_res["scan_status"],
                        scan_res["scan_engine"],
                        scan_res["scan_detail"],
                    ),
                )
                saved_doc = dict(cur.fetchone())

                if prev_doc:
                    cur.execute(
                        """
                        UPDATE public.seller_registration_application_documents
                           SET replaced_by_document_id = %s::uuid
                         WHERE id = %s::uuid
                        """,
                        (new_doc_id, prev_doc["id"]),
                    )

                # Hydrate existing answers, attach portable document reference (no public URL), re-encrypt & save
                cur.execute(
                    "SELECT * FROM public.seller_registration_application_sensitive_values WHERE application_id = %s::uuid ORDER BY field_path",
                    (application_id,),
                )
                sens_rows = [dict(r) for r in cur.fetchall()]
                hydrated = _hydrate_decrypted_answers(application_id, app_row.get("answers_json") or {}, sens_rows)
                doc_ref: dict[str, Any] = {
                    "document_id": new_doc_id,
                    "mime_type": cleaned_mime,
                    "size_bytes": len(contents),
                    "sha256": sha256_hex,
                    "status": doc_status,
                    "scan_status": scan_res["scan_status"],
                    "version_number": next_ver,
                }
                if valid_expiry:
                    doc_ref["expiry_date"] = valid_expiry
                _attach_doc_ref_to_answers(
                    hydrated,
                    field_code=field_code,
                    group_code=group_code,
                    repeatable_item_id=repeatable_item_id,
                    doc_ref=doc_ref,
                )
                updated_app = _persist_answers_in_cur(cur, app_id=application_id, tree=tree, merged_answers=hydrated)

                _write_app_audit(
                    cur,
                    application_id=application_id,
                    actor_user_id=applicant_user_id,
                    action="DOCUMENT_REPLACE" if prev_doc else "DOCUMENT_UPLOAD",
                    old_status=app_row["status"],
                    new_status=app_row["status"],
                    changed_field_paths=[f"{group_code}[{repeatable_item_id}].{field_code}" if group_code else field_code],
                    details={
                        "document_id": new_doc_id,
                        "version_number": next_ver,
                        "scan_status": scan_res["scan_status"],
                        "application_version": int(updated_app["version"]),
                    },
                )
                doc_path_key = f"{group_code}[{repeatable_item_id}].{field_code}" if group_code else field_code
                from repositories.commerce_seller_review import invalidate_verifications_for_changes_in_cur
                invalidate_verifications_for_changes_in_cur(
                    cur,
                    application_id=application_id,
                    actor_user_id=applicant_user_id,
                    changed_field_paths=[doc_path_key],
                    reason="DOCUMENT_CHANGED",
                )

        if old_object_path:
            try:
                process_pending_media_erasures(canonical_user_id=applicant_user_id, domain="support")
            except Exception:
                pass

        return {
            "document": _format_doc_row(saved_doc),
            "application_version": int(updated_app["version"]),
            "completeness": updated_app["completeness_json"],
        }
    except Exception:
        if written_object_path:
            try:
                delete_object(SELLER_DOCUMENTS_BUCKET, written_object_path, private=True)
            except Exception:
                pass
        raise
    finally:
        conn.close()


def list_application_documents(
    application_id: str,
    applicant_user_id: str,
    *,
    include_history: bool = False,
    field_code: Optional[str] = None,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT 1 FROM public.seller_registration_applications WHERE id = %s::uuid AND applicant_user_id = %s::uuid",
                (application_id, applicant_user_id),
            )
            if not cur.fetchone():
                raise CommerceNotFound("SELLER_APP_NOT_FOUND", "Seller registration application not found")

            clauses = ["application_id = %s::uuid", "status <> 'ERASED'"]
            params: list[Any] = [application_id]
            if not include_history:
                clauses.append("is_current = true")
            if field_code:
                clauses.append("field_code = %s")
                params.append(field_code)

            cur.execute(
                f"""
                SELECT *
                  FROM public.seller_registration_application_documents
                 WHERE {' AND '.join(clauses)}
                 ORDER BY created_at DESC, version_number DESC
                """,
                params,
            )
            items = [_format_doc_row(dict(r)) for r in cur.fetchall()]
            return {"items": items, "total": len(items)}
    finally:
        conn.close()


def get_application_document(application_id: str, document_id: str, applicant_user_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT d.*
                  FROM public.seller_registration_application_documents d
                  JOIN public.seller_registration_applications a ON a.id = d.application_id
                 WHERE d.id = %s::uuid
                   AND d.application_id = %s::uuid
                   AND a.applicant_user_id = %s::uuid
                   AND d.status <> 'ERASED'
                """,
                (document_id, application_id, applicant_user_id),
            )
            row = cur.fetchone()
            if not row:
                raise CommerceNotFound("SELLER_DOC_NOT_FOUND", "Seller document not found")
            return _format_doc_row(dict(row))
    finally:
        conn.close()


def authorize_document_download(application_id: str, document_id: str, applicant_user_id: str) -> dict[str, str]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT d.*
                      FROM public.seller_registration_application_documents d
                      JOIN public.seller_registration_applications a ON a.id = d.application_id
                     WHERE d.id = %s::uuid
                       AND d.application_id = %s::uuid
                       AND a.applicant_user_id = %s::uuid
                    """,
                    (document_id, application_id, applicant_user_id),
                )
                row = cur.fetchone()
                if not row or row["status"] in ("DELETED", "ERASED"):
                    raise CommerceNotFound("SELLER_DOC_NOT_FOUND", "Seller document not found")
                if not is_document_eligible_for_workflow(status=row["status"], scan_status=row["scan_status"]):
                    raise CommerceConflict(
                        "SELLER_DOC_NOT_CLEAN",
                        f"Document download blocked while status={row['status']} scan_status='{row['scan_status']}'",
                    )
                if not row.get("storage_object_path"):
                    raise CommerceNotFound("SELLER_DOC_NOT_FOUND", "Document file unavailable")

                _write_app_audit(
                    cur,
                    application_id=application_id,
                    actor_user_id=applicant_user_id,
                    action="DOCUMENT_DOWNLOAD",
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


def delete_application_document(
    application_id: str,
    document_id: str,
    applicant_user_id: str,
    *,
    expected_version: int,
) -> dict[str, Any]:
    conn = _get_connection()
    deleted_path: Optional[str] = None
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
                app_row = cur.fetchone()
                if not app_row:
                    raise CommerceNotFound("SELLER_APP_NOT_FOUND", "Seller registration application not found")
                app_row = dict(app_row)

                if app_row["status"] not in _EDITABLE_STATUSES:
                    raise CommerceConflict(
                        "SELLER_APP_INVALID_STATE",
                        f"Application in status '{app_row['status']}' cannot delete documents",
                    )
                if int(app_row["version"]) != int(expected_version):
                    raise CommerceConflict(
                        "SELLER_APP_VERSION_CONFLICT",
                        f"Version mismatch: expected {expected_version}, current {app_row['version']}",
                    )

                cur.execute(
                    """
                    SELECT *
                      FROM public.seller_registration_application_documents
                     WHERE id = %s::uuid AND application_id = %s::uuid AND applicant_user_id = %s::uuid
                     FOR UPDATE
                    """,
                    (document_id, application_id, applicant_user_id),
                )
                doc = cur.fetchone()
                if not doc or doc["status"] in ("DELETED", "ERASED"):
                    raise CommerceNotFound("SELLER_DOC_NOT_FOUND", "Seller document not found")
                doc = dict(doc)
                deleted_path = doc.get("storage_object_path")

                cur.execute(
                    """
                    UPDATE public.seller_registration_application_documents
                       SET is_current = false,
                           status = 'DELETED',
                           storage_object_path = NULL,
                           deleted_at = NOW(),
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (document_id,),
                )
                deleted_doc = dict(cur.fetchone())
                _enqueue_doc_outbox(cur, applicant_user_id, deleted_path)

                tree = _get_version_tree_in_cur(cur, str(app_row["form_version_id"]))
                cur.execute(
                    "SELECT * FROM public.seller_registration_application_sensitive_values WHERE application_id = %s::uuid ORDER BY field_path",
                    (application_id,),
                )
                sens_rows = [dict(r) for r in cur.fetchall()]
                hydrated = _hydrate_decrypted_answers(application_id, app_row.get("answers_json") or {}, sens_rows)
                _attach_doc_ref_to_answers(
                    hydrated,
                    field_code=doc["field_code"],
                    group_code=doc.get("group_code"),
                    repeatable_item_id=doc.get("repeatable_item_id"),
                    doc_ref=None,
                )
                updated_app = _persist_answers_in_cur(cur, app_id=application_id, tree=tree, merged_answers=hydrated)

                _write_app_audit(
                    cur,
                    application_id=application_id,
                    actor_user_id=applicant_user_id,
                    action="DOCUMENT_DELETE",
                    old_status=app_row["status"],
                    new_status=app_row["status"],
                    changed_field_paths=[doc["field_code"]],
                    details={"document_id": document_id, "application_version": int(updated_app["version"])},
                )
                doc_path_key = f"{doc['group_code']}[{doc['repeatable_item_id']}].{doc['field_code']}" if doc.get("group_code") else doc["field_code"]
                from repositories.commerce_seller_review import invalidate_verifications_for_changes_in_cur
                invalidate_verifications_for_changes_in_cur(
                    cur,
                    application_id=application_id,
                    actor_user_id=applicant_user_id,
                    changed_field_paths=[doc_path_key],
                    reason="DOCUMENT_DELETED",
                )

        if deleted_path:
            try:
                process_pending_media_erasures(canonical_user_id=applicant_user_id, domain="support")
            except Exception:
                pass

        return {
            "document": _format_doc_row(deleted_doc),
            "application_version": int(updated_app["version"]),
            "completeness": updated_app["completeness_json"],
        }
    finally:
        conn.close()


def rescan_application_document(
    application_id: str,
    document_id: str,
    applicant_user_id: str,
) -> dict[str, Any]:
    """Re-run malware scan on a stored QUARANTINED/SCAN_FAILED/SCAN_UNAVAILABLE document."""
    conn = _get_connection()
    infected_path: Optional[str] = None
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
                app_row = cur.fetchone()
                if not app_row:
                    raise CommerceNotFound("SELLER_APP_NOT_FOUND", "Seller registration application not found")
                app_row = dict(app_row)

                cur.execute(
                    """
                    SELECT *
                      FROM public.seller_registration_application_documents
                     WHERE id = %s::uuid AND application_id = %s::uuid AND applicant_user_id = %s::uuid
                     FOR UPDATE
                    """,
                    (document_id, application_id, applicant_user_id),
                )
                doc = cur.fetchone()
                if not doc or doc["status"] in ("DELETED", "ERASED", "REPLACED"):
                    raise CommerceNotFound("SELLER_DOC_NOT_FOUND", "Seller document not found")
                doc = dict(doc)
                if doc["status"] != "QUARANTINED":
                    raise CommerceConflict("SELLER_DOC_CONFLICT", f"Only QUARANTINED documents can be rescanned (current status: {doc['status']})")

                if not doc.get("storage_object_path") or not local_storage_enabled():
                    raise CommerceConflict("SELLER_DOC_CONFLICT", "Document bytes unavailable for local rescan")
                target = local_object_path(doc["storage_bucket"], doc["storage_object_path"])
                if not target.is_file():
                    raise CommerceNotFound("SELLER_DOC_NOT_FOUND", "Stored document file missing")
                contents = target.read_bytes()
                actual_sha = hashlib.sha256(contents).hexdigest()
                if actual_sha != doc["sha256_hex"]:
                    cur.execute(
                        """
                        UPDATE public.seller_registration_application_documents
                           SET scan_status = 'SCAN_FAILED',
                               scan_detail = 'Stored file SHA-256 integrity mismatch',
                               scanned_at = NOW(),
                               updated_at = NOW()
                         WHERE id = %s::uuid
                        """,
                        (document_id,),
                    )
                    conn.commit()
                    raise CommerceConflict("SELLER_DOC_CONFLICT", "Stored document failed SHA-256 integrity verification")

                scan_res = scan_bytes(contents)
                if scan_res["scan_status"] == "INFECTED":
                    infected_path = doc["storage_object_path"]
                    cur.execute(
                        """
                        UPDATE public.seller_registration_application_documents
                           SET is_current = false,
                               status = 'DELETED',
                               scan_status = 'INFECTED',
                               scan_engine = %s,
                               scanned_at = NOW(),
                               scan_detail = %s,
                               storage_object_path = NULL,
                               deleted_at = NOW(),
                               updated_at = NOW()
                         WHERE id = %s::uuid
                        RETURNING *
                        """,
                        (scan_res["scan_engine"], scan_res["scan_detail"], document_id),
                    )
                    updated_doc = dict(cur.fetchone())
                    _enqueue_doc_outbox(cur, applicant_user_id, infected_path)
                    tree = _get_version_tree_in_cur(cur, str(app_row["form_version_id"]))
                    cur.execute(
                        "SELECT * FROM public.seller_registration_application_sensitive_values WHERE application_id = %s::uuid ORDER BY field_path",
                        (application_id,),
                    )
                    sens_rows = [dict(r) for r in cur.fetchall()]
                    hydrated = _hydrate_decrypted_answers(application_id, app_row.get("answers_json") or {}, sens_rows)
                    _attach_doc_ref_to_answers(
                        hydrated,
                        field_code=doc["field_code"],
                        group_code=doc.get("group_code"),
                        repeatable_item_id=doc.get("repeatable_item_id"),
                        doc_ref=None,
                    )
                    updated_app = _persist_answers_in_cur(cur, app_id=application_id, tree=tree, merged_answers=hydrated)
                    _write_app_audit(
                        cur,
                        application_id=application_id,
                        actor_user_id=applicant_user_id,
                        action="DOCUMENT_INFECTED",
                        old_status=app_row["status"],
                        new_status=app_row["status"],
                        changed_field_paths=[doc["field_code"]],
                        details={"document_id": document_id, "rescan": True},
                    )
                else:
                    if scan_res["scan_status"] == "CLEAN":
                        new_status = "ACTIVE"
                    elif scan_res["scan_status"] in ("SKIPPED_BY_POLICY", "NOT_SCANNED") and is_local_manual_review_policy_enabled():
                        new_status = "ACTIVE"
                    else:
                        new_status = "QUARANTINED"
                    cur.execute(
                        """
                        UPDATE public.seller_registration_application_documents
                           SET status = %s,
                               scan_status = %s,
                               scan_engine = %s,
                               scanned_at = NOW(),
                               scan_detail = %s,
                               updated_at = NOW()
                         WHERE id = %s::uuid
                        RETURNING *
                        """,
                        (new_status, scan_res["scan_status"], scan_res["scan_engine"], scan_res["scan_detail"], document_id),
                    )
                    updated_doc = dict(cur.fetchone())
                    tree = _get_version_tree_in_cur(cur, str(app_row["form_version_id"]))
                    cur.execute(
                        "SELECT * FROM public.seller_registration_application_sensitive_values WHERE application_id = %s::uuid ORDER BY field_path",
                        (application_id,),
                    )
                    sens_rows = [dict(r) for r in cur.fetchall()]
                    hydrated = _hydrate_decrypted_answers(application_id, app_row.get("answers_json") or {}, sens_rows)
                    doc_ref: dict[str, Any] = {
                        "document_id": document_id,
                        "mime_type": doc["mime_type"],
                        "size_bytes": int(doc["size_bytes"]),
                        "sha256": doc["sha256_hex"],
                        "status": new_status,
                        "scan_status": scan_res["scan_status"],
                        "version_number": int(doc["version_number"]),
                    }
                    if doc.get("expiry_date"):
                        doc_ref["expiry_date"] = str(doc["expiry_date"])
                    _attach_doc_ref_to_answers(
                        hydrated,
                        field_code=doc["field_code"],
                        group_code=doc.get("group_code"),
                        repeatable_item_id=doc.get("repeatable_item_id"),
                        doc_ref=doc_ref,
                    )
                    updated_app = _persist_answers_in_cur(cur, app_id=application_id, tree=tree, merged_answers=hydrated)

        if infected_path:
            try:
                process_pending_media_erasures(canonical_user_id=applicant_user_id, domain="support")
            except Exception:
                pass

        return {
            "document": _format_doc_row(updated_doc),
            "application_version": int(updated_app["version"]),
            "completeness": updated_app["completeness_json"],
        }
    finally:
        conn.close()


def reevaluate_quarantined_documents_for_local_manual_review() -> list[dict[str, Any]]:
    """Safely re-evaluate existing QUARANTINED/SCAN_UNAVAILABLE docs under local MANUAL_REVIEW policy.

    Verifies stored file presence, SHA-256 checksum, magic-byte signature, and EICAR absence
    before promoting status='ACTIVE' with scan_status='SKIPPED_BY_POLICY' and emitting audit logs.
    """
    if not is_local_manual_review_policy_enabled() or not local_storage_enabled():
        return []

    conn = _get_connection()
    results: list[dict[str, Any]] = []
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT d.*, a.status AS app_status, a.form_version_id
                      FROM public.seller_registration_application_documents d
                      JOIN public.seller_registration_applications a ON a.id = d.application_id
                     WHERE d.is_current = true
                       AND d.status = 'QUARANTINED'
                       AND d.scan_status IN ('SCAN_UNAVAILABLE', 'NOT_SCANNED')
                       AND a.erased_at IS NULL
                     ORDER BY d.created_at ASC
                     FOR UPDATE OF d
                    """
                )
                candidates = [dict(r) for r in cur.fetchall()]
                for doc in candidates:
                    doc_id = str(doc["id"])
                    app_id = str(doc["application_id"])
                    obj_path = doc.get("storage_object_path")
                    target = local_object_path(doc["storage_bucket"], obj_path) if obj_path else None
                    if not target or not target.is_file():
                        results.append({"document_id": doc_id, "outcome": "SKIPPED_MISSING_FILE"})
                        continue
                    contents = target.read_bytes()
                    actual_sha = hashlib.sha256(contents).hexdigest()
                    if actual_sha != doc["sha256_hex"]:
                        cur.execute(
                            """
                            UPDATE public.seller_registration_application_documents
                               SET scan_status = 'SCAN_FAILED',
                                   scan_detail = 'Stored file SHA-256 integrity mismatch during re-evaluation',
                                   updated_at = NOW()
                             WHERE id = %s::uuid
                            """,
                            (doc_id,),
                        )
                        results.append({"document_id": doc_id, "outcome": "INTEGRITY_MISMATCH"})
                        continue
                    sig_ok, _ = validate_document_bytes(contents, doc["mime_type"])
                    if not sig_ok or _contains_eicar_signature(contents):
                        results.append({"document_id": doc_id, "outcome": "SIGNATURE_OR_MALWARE_BLOCKED"})
                        continue

                    cur.execute(
                        """
                        UPDATE public.seller_registration_application_documents
                           SET status = 'ACTIVE',
                               scan_status = 'SKIPPED_BY_POLICY',
                               scan_engine = 'manual_review_policy',
                               scanned_at = NOW(),
                               scan_detail = 'Re-evaluated under local MANUAL_REVIEW policy; pending manual admin verification',
                               updated_at = NOW()
                         WHERE id = %s::uuid
                        """,
                        (doc_id,),
                    )
                    cur.execute(
                        "SELECT answers_json FROM public.seller_registration_applications WHERE id = %s::uuid FOR UPDATE",
                        (app_id,),
                    )
                    app_json = (cur.fetchone() or {}).get("answers_json") or {}
                    cur.execute(
                        "SELECT * FROM public.seller_registration_application_sensitive_values WHERE application_id = %s::uuid ORDER BY field_path",
                        (app_id,),
                    )
                    sens_rows = [dict(r) for r in cur.fetchall()]
                    tree = _get_version_tree_in_cur(cur, str(doc["form_version_id"]))
                    hydrated = _hydrate_decrypted_answers(app_id, app_json, sens_rows)
                    doc_ref: dict[str, Any] = {
                        "document_id": doc_id,
                        "mime_type": doc["mime_type"],
                        "size_bytes": int(doc["size_bytes"]),
                        "sha256": doc["sha256_hex"],
                        "status": "ACTIVE",
                        "scan_status": "SKIPPED_BY_POLICY",
                        "version_number": int(doc["version_number"]),
                    }
                    if doc.get("expiry_date"):
                        doc_ref["expiry_date"] = str(doc["expiry_date"])
                    _attach_doc_ref_to_answers(
                        hydrated,
                        field_code=doc["field_code"],
                        group_code=doc.get("group_code"),
                        repeatable_item_id=doc.get("repeatable_item_id"),
                        doc_ref=doc_ref,
                    )
                    updated_app = _persist_answers_in_cur(cur, app_id=app_id, tree=tree, merged_answers=hydrated)
                    _write_app_audit(
                        cur,
                        application_id=app_id,
                        actor_user_id=None,
                        action="DOCUMENT_POLICY_REEVALUATED",
                        old_status=doc["app_status"],
                        new_status=doc["app_status"],
                        changed_field_paths=[doc["field_code"]],
                        details={
                            "document_id": doc_id,
                            "old_status": "QUARANTINED",
                            "new_status": "ACTIVE",
                            "scan_status": "SKIPPED_BY_POLICY",
                            "application_version": int(updated_app["version"]),
                        },
                    )
                    results.append({"document_id": doc_id, "application_id": app_id, "outcome": "ACTIVE_MANUAL_REVIEW"})
        return results
    finally:
        conn.close()
