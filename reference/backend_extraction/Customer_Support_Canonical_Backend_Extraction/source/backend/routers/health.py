from repositories.community_compat import final_db_table
from fastapi import APIRouter, HTTPException, Depends, Query, Request, UploadFile, File
from fastapi.responses import RedirectResponse, StreamingResponse
from pydantic import BaseModel, Field, field_validator
from typing import Optional, List, Dict, Any
import base64
from datetime import datetime, timedelta, timezone
import re
import os
import json
import logging
import uuid as uuid_mod

from google import genai
from google.genai import types as genai_types

from auth_deps import get_current_user
from canonical_identity import get_linked_user_ids
from services.moderation_media import validate_media_signature
from storage_service import (
    delete_object,
    extract_object_path,
    get_object_bytes,
    is_not_found,
    private_document_api_url,
    presigned_get_url,
    put_object_bytes,
    storage_key,
)
from redis_client import redis_client
from repositories.vitals import (
    create_user_vital,
    delete_lab_report_vitals,
    delete_user_vital,
    get_vital_owner,
    list_user_vitals,
    list_vitals_for_context,
)
from repositories.documents import (
    create_user_document,
    delete_user_document,
    get_document_owner,
    has_document_file_reference,
    list_documents_for_context,
    list_user_documents,
    list_user_documents_by_ids,
    list_user_documents_for_reparse,
    set_all_user_documents_parsed,
    set_document_parsed,
)
from repositories.profiles import profile_table
from repositories.buddy_sharing import buddy_sharing_table
from repositories.nutrition import nutrition_table
from repositories.community_compat import community_table

logger = logging.getLogger("healthtribe.health")

# --- GEMINI CLIENT ---
GEMINI_API_KEY = os.environ.get("GEMINI_API_KEY", "")
gemini_client = genai.Client(api_key=GEMINI_API_KEY) if GEMINI_API_KEY else None
GEMINI_MODEL = "gemini-flash-latest"

router = APIRouter()

UUID_PATTERN = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
    re.IGNORECASE,
)


def validate_uuid(value: str, field_name: str = "id") -> str:
    if not UUID_PATTERN.match(value):
        raise HTTPException(status_code=422, detail=f"Invalid UUID format for {field_name}: {value}")
    return value


def _clean_json_text(text: str) -> str:
    """Extract clean JSON text from raw AI response, removing markdown fences and surrounding text."""
    if not text:
        return ""
    text = text.strip()
    match = re.search(r"(\{.*\}|\[.*\])", text, re.DOTALL)
    if match:
        return match.group(1).strip()
    if text.startswith("```"):
        text = re.sub(r"^```[a-zA-Z]*\n?", "", text)
        text = re.sub(r"\n?```$", "", text)
    return text.strip()


# --- MODELS ---

class VitalCreate(BaseModel):
    metric_type: str
    value: float
    unit: str
    source: str = "manual"
    recorded_at: Optional[str] = None

    @field_validator("metric_type")
    @classmethod
    def metric_type_required(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("metric_type is required")
        return v

    @field_validator("unit")
    @classmethod
    def unit_required(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("unit is required")
        return v


class DocumentCreate(BaseModel):
    title: str = "Untitled"
    file_url: str
    file_type: str = "pdf"

    @field_validator("file_url")
    @classmethod
    def file_url_required(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("file_url is required")
        return v


class VitalSharingUpdate(BaseModel):
    expert_id: str
    metric_type: str
    is_shared: bool

    @field_validator("expert_id")
    @classmethod
    def expert_id_valid(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("expert_id is required")
        if not UUID_PATTERN.match(v):
            raise ValueError(f"Invalid UUID format for expert_id: {v}")
        return v

    @field_validator("metric_type")
    @classmethod
    def metric_type_valid(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("metric_type is required")
        return v


class DocumentSharingCreate(BaseModel):
    document_id: str
    expert_id: str

    @field_validator("document_id", "expert_id")
    @classmethod
    def ids_required(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("Field is required")
        if not UUID_PATTERN.match(v):
            raise ValueError(f"Invalid UUID format: {v}")
        return v


class HealthCommentCreate(BaseModel):
    content: str
    expert_id: Optional[str] = None
    vital_id: Optional[str] = None

    @field_validator("content")
    @classmethod
    def content_required(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("content is required")
        return v


# --- VITALS ---

@router.get("/vitals")
async def get_vitals(
    metric_type: Optional[str] = None,
    limit: int = Query(30, ge=1, le=2000),
    user_id: str = Depends(get_current_user),
):
    """List user's vitals with optional metric_type filter."""
    cache_key = f"user:{user_id}:vitals:{metric_type or 'all'}:{limit}"

    try:
        cached_data = await redis_client.get(cache_key)
        if cached_data:
            return json.loads(cached_data)
    except Exception as e:
        logger.warning(f"Redis cache read error: {e}")

    vitals_data = list_user_vitals(
        user_id=user_id,
        metric_type=metric_type,
        limit=limit,
    )

    try:
        await redis_client.setex(cache_key, 300, json.dumps(vitals_data))
    except Exception as e:
        logger.warning(f"Redis cache write error: {e}")

    return vitals_data


@router.post("/vitals", status_code=201)
async def create_vital(body: VitalCreate, user_id: str = Depends(get_current_user)):
    """Add a vital record."""
    recorded_at = body.recorded_at or datetime.now(timezone.utc).isoformat()
    data = {
        "user_id": user_id,
        "metric_type": body.metric_type,
        "value": body.value,
        "unit": body.unit,
        "source": body.source,
        "recorded_at": recorded_at,
    }

    result = create_user_vital(data)
    if result is None:
        raise HTTPException(status_code=500, detail="Failed to create vital record")
    try:
        from services.activity_adapters import reconcile_user_vital_challenges
        reconcile_user_vital_challenges(user_id=user_id, vital_id=str(result["id"]))
    except Exception as rec_exc:
        logger.warning("Vital challenge reconciliation failed for %s: %s", result.get("id"), rec_exc)

    # Invalidate cached vitals for user
    try:
        keys = [k async for k in redis_client.scan_iter(match=f"user:{user_id}:vitals:*")]
        if keys:
            await redis_client.delete(*keys)
    except Exception as e:
        logger.warning(f"Redis cache eviction error: {e}")

    return result


@router.delete("/vitals/{vital_id}")
async def delete_vital(vital_id: str, user_id: str = Depends(get_current_user)):
    """Delete a vital record."""
    validate_uuid(vital_id, "vital_id")
    owner_id = get_vital_owner(vital_id)
    if owner_id is None:
        raise HTTPException(status_code=404, detail="Vital record not found")
    if owner_id != user_id:
        raise HTTPException(status_code=403, detail="Not authorized")

    delete_user_vital(vital_id)
    try:
        from services.activity_adapters import revoke_user_vital_challenges
        revoke_user_vital_challenges(user_id=user_id, vital_id=vital_id)
    except Exception as rev_exc:
        logger.warning("Vital challenge revocation failed for %s: %s", vital_id, rev_exc)

    # Invalidate cached vitals for user
    try:
        keys = [k async for k in redis_client.scan_iter(match=f"user:{user_id}:vitals:*")]
        if keys:
            await redis_client.delete(*keys)
    except Exception as e:
        logger.warning(f"Redis cache eviction error: {e}")

    return {"success": True}


# --- DOCUMENTS ---

@router.get("/documents")
def get_documents(user_id: str = Depends(get_current_user)):
    """List all user documents with stable API-backed file URLs."""
    documents = _list_linked_user_documents(user_id)

    for document in documents:
        object_path = extract_object_path(
            str(document.get("file_url") or ""),
            DOCUMENT_UPLOAD_BUCKET,
        )
        if object_path:
            document["file_url"] = private_document_api_url(object_path)

    return documents




DOCUMENT_UPLOAD_BUCKET = "documents"
DOCUMENT_UPLOAD_MAX_BYTES = 15 * 1024 * 1024

_DOCUMENT_UPLOAD_TYPES = {
    "application/pdf": "pdf",
    "image/jpeg": "jpg",
    "image/png": "png",
    "image/webp": "webp",
}


def _is_safe_document_path(object_path: str) -> bool:
    cleaned = (object_path or "").strip()
    if not cleaned or "\\" in cleaned or cleaned.startswith("/"):
        return False
    return ".." not in cleaned.split("/")


def _validate_document_signature(contents: bytes, content_type: str) -> None:
    if content_type == "application/pdf":
        if not contents.lstrip().startswith(b"%PDF-"):
            raise HTTPException(
                status_code=400,
                detail="Invalid PDF file signature",
            )
        return
    is_valid, sig_error = validate_media_signature(contents, content_type)
    if not is_valid:
        raise HTTPException(
            status_code=400,
            detail=sig_error or "Invalid document file signature",
        )


def _list_linked_user_documents(user_id: str) -> List[Dict[str, Any]]:
    seen_ids = set()
    documents: List[Dict[str, Any]] = []
    for linked_uid in get_linked_user_ids(user_id):
        for doc in list_user_documents(str(linked_uid)):
            doc_id = str(doc.get("id") or "")
            if doc_id and doc_id in seen_ids:
                continue
            if doc_id:
                seen_ids.add(doc_id)
            documents.append(doc)
    return documents


def _is_linked_document_owner(normalized_path: str, user_id: str) -> bool:
    if not _is_safe_document_path(normalized_path):
        return False
    linked_ids = [str(uid) for uid in get_linked_user_ids(user_id)]
    if any(
        normalized_path.startswith(f"health-documents/{uid}/")
        for uid in linked_ids
    ):
        return True
    for document in _list_linked_user_documents(user_id):
        candidate = extract_object_path(
            str(document.get("file_url") or ""),
            DOCUMENT_UPLOAD_BUCKET,
        )
        if candidate == normalized_path:
            return True
    return False


@router.post("/documents/upload", status_code=201)
async def upload_document_file(
    file: UploadFile = File(...),
    user_id: str = Depends(get_current_user),
):
    """Upload a health document through the authenticated backend."""
    if not file or not file.filename:
        raise HTTPException(
            status_code=400,
            detail="No file provided",
        )

    content_type = (file.content_type or "").lower().strip()

    if content_type == "application/octet-stream":
        lower_name = file.filename.lower()
        if lower_name.endswith(".pdf"):
            content_type = "application/pdf"
        elif lower_name.endswith((".jpg", ".jpeg")):
            content_type = "image/jpeg"
        elif lower_name.endswith(".png"):
            content_type = "image/png"
        elif lower_name.endswith(".webp"):
            content_type = "image/webp"

    extension = _DOCUMENT_UPLOAD_TYPES.get(content_type)

    if extension is None:
        raise HTTPException(
            status_code=400,
            detail="Only PDF, JPEG, PNG, or WebP documents are allowed",
        )

    contents = await file.read()

    if not contents:
        raise HTTPException(
            status_code=400,
            detail="Empty file",
        )

    if len(contents) > DOCUMENT_UPLOAD_MAX_BYTES:
        raise HTTPException(
            status_code=400,
            detail="File too large (max 15MB)",
        )

    _validate_document_signature(contents, content_type)

    object_path = (
        f"health-documents/{user_id}/"
        f"{uuid_mod.uuid4().hex}.{extension}"
    )

    try:
        put_object_bytes(
            DOCUMENT_UPLOAD_BUCKET,
            object_path,
            contents,
            content_type,
            private=True,
        )
        api_url = private_document_api_url(object_path)
    except Exception as exc:
        logger.error(
            "Health document upload failed for %s: %s",
            user_id,
            exc,
        )
        raise HTTPException(
            status_code=500,
            detail="Failed to upload health document",
        )

    return {
        "url": api_url,
        "file_url": api_url,
        "path": object_path,
        "filename": file.filename,
        "content_type": content_type,
    }


@router.get("/documents/download-url/{object_path:path}")
def get_document_download_url(
    object_path: str,
    user_id: str = Depends(get_current_user),
):
    """Return a short-lived private S3 URL after document ownership validation."""
    normalized_path = object_path.lstrip("/")
    if not _is_linked_document_owner(normalized_path, user_id):
        raise HTTPException(
            status_code=404,
            detail="Document not found",
        )

    try:
        signed_url = presigned_get_url(
            DOCUMENT_UPLOAD_BUCKET,
            normalized_path,
            private=True,
            expires_in=300,
        )
    except Exception as exc:
        if is_not_found(exc):
            raise HTTPException(
                status_code=404,
                detail="Document not found",
            )

        logger.error(
            "Failed to create document signed URL for %s: %s",
            user_id,
            exc,
        )

        raise HTTPException(
            status_code=500,
            detail="Failed to access document",
        )

    return {
        "url": signed_url,
        "expires_in": 300,
    }


@router.get("/documents/file/{object_path:path}", include_in_schema=False)
def get_document_file(
    object_path: str,
    user_id: str = Depends(get_current_user),
):
    """
    Authorize document access through RDS metadata, then stream the
    private S3 object through the authenticated HealthTribe API.
    """
    normalized_path = object_path.lstrip("/")
    if not _is_linked_document_owner(normalized_path, user_id):
        raise HTTPException(status_code=404, detail="Document not found")

    try:
        file_bytes = get_object_bytes(
            DOCUMENT_UPLOAD_BUCKET,
            normalized_path,
            private=True,
            max_bytes=DOCUMENT_UPLOAD_MAX_BYTES,
        )
    except Exception as exc:
        if is_not_found(exc):
            raise HTTPException(status_code=404, detail="Document not found")

        if isinstance(exc, ValueError):
            raise HTTPException(
                status_code=413,
                detail="Document is too large to preview",
            )

        logger.error(
            "Failed to read private document for %s: %s",
            user_id,
            exc,
        )
        raise HTTPException(
            status_code=500,
            detail="Failed to access document",
        )

    media_type = _document_mime_type(normalized_path, "")
    filename = os.path.basename(normalized_path).replace('"', "")

    return StreamingResponse(
        iter([file_bytes]),
        media_type=media_type,
        headers={
            "Content-Disposition": f'inline; filename="{filename}"',
            "Cache-Control": "private, no-store",
        },
    )


@router.post("/documents", status_code=201)
def create_document(body: DocumentCreate, user_id: str = Depends(get_current_user)):
    """Upload document metadata."""
    object_path = extract_object_path(
        body.file_url,
        DOCUMENT_UPLOAD_BUCKET,
    )
    if not object_path or not _is_safe_document_path(object_path):
        raise HTTPException(
            status_code=400,
            detail="Invalid document file reference",
        )
    if not _is_linked_document_owner(object_path, user_id):
        raise HTTPException(
            status_code=403,
            detail="Not authorized to reference this document",
        )

    data = {
        "user_id": user_id,
        "title": body.title,
        "file_url": storage_key(DOCUMENT_UPLOAD_BUCKET, object_path),
        "file_type": body.file_type,
    }
    result = create_user_document(data)
    if result is None:
        raise HTTPException(status_code=500, detail="Failed to create document")
    if isinstance(result, dict):
        result["file_url"] = private_document_api_url(object_path)
    return result


@router.delete("/documents/{doc_id}")
def delete_document(doc_id: str, user_id: str = Depends(get_current_user)):
    """Delete document metadata and best-effort remove its private S3 object."""
    validate_uuid(doc_id, "doc_id")
    owner_id = get_document_owner(doc_id)
    if owner_id is None:
        raise HTTPException(status_code=404, detail="Document not found")
    if str(owner_id) not in {str(uid) for uid in get_linked_user_ids(user_id)}:
        raise HTTPException(status_code=403, detail="Not authorized")

    object_path = None
    raw_file_url = ""
    for document in _list_linked_user_documents(user_id):
        if str(document.get("id") or "") == doc_id:
            raw_file_url = str(document.get("file_url") or "")
            object_path = extract_object_path(
                raw_file_url,
                DOCUMENT_UPLOAD_BUCKET,
            )
            break

    delete_user_document(doc_id)

    if object_path and _is_safe_document_path(object_path):
        try:
            candidate_refs = list({
                object_path,
                storage_key(DOCUMENT_UPLOAD_BUCKET, object_path),
                private_document_api_url(object_path),
                raw_file_url.strip(),
            } - {""})
            if not has_document_file_reference(candidate_refs):
                delete_object(
                    DOCUMENT_UPLOAD_BUCKET,
                    object_path,
                    private=True,
                )
        except Exception as exc:
            logger.warning(
                "Document metadata deleted but S3 cleanup failed for %s: %s",
                doc_id,
                exc,
            )

    return {"success": True}


# --- VITAL SHARING ---

@router.get("/vital-sharing")
def get_vital_sharing(user_id: str = Depends(get_current_user)):
    """List all vital sharing preferences."""
    res = final_db_table("vital_sharing").select("*") \
        .eq("user_id", user_id) \
        .execute()
    return res.data or []


@router.put("/vital-sharing")
def set_vital_sharing(body: VitalSharingUpdate, user_id: str = Depends(get_current_user)):
    """Set sharing preference for a specific vital metric with an expert."""
    data = {
        "user_id": user_id,
        "expert_id": body.expert_id,
        "metric_type": body.metric_type,
        "is_shared": body.is_shared,
    }

    res = final_db_table("vital_sharing") \
        .upsert(data, on_conflict="user_id,expert_id,metric_type") \
        .execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to update vital sharing")
    return res.data[0]


# --- DOCUMENT SHARING ---

@router.get("/document-sharing")
def get_document_sharing(user_id: str = Depends(get_current_user)):
    """List active document shares."""
    res = buddy_sharing_table("document_sharing").select("*") \
        .eq("shared_by_user_id", user_id) \
        .is_("revoked_at", "null") \
        .execute()
    return res.data or []


@router.post("/document-sharing", status_code=201)
def share_document(body: DocumentSharingCreate, user_id: str = Depends(get_current_user)):
    """Share a document with an expert."""
    owner_id = get_document_owner(body.document_id)
    if owner_id is None:
        raise HTTPException(status_code=404, detail="Document not found")
    if owner_id != user_id:
        raise HTTPException(status_code=403, detail="Not authorized to share this document")

    data = {
        "shared_by_user_id": user_id,
        "document_id": body.document_id,
        "expert_id": body.expert_id,
    }
    res = buddy_sharing_table("document_sharing").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to share document")
    return res.data[0]


@router.put("/document-sharing/{sharing_id}/revoke")
def revoke_document_sharing(sharing_id: str, user_id: str = Depends(get_current_user)):
    """Revoke document sharing."""
    validate_uuid(sharing_id, "sharing_id")
    check = buddy_sharing_table("document_sharing").select("shared_by_user_id") \
        .eq("id", sharing_id).execute()
    if not check.data:
        raise HTTPException(status_code=404, detail="Sharing record not found")
    if str(check.data[0].get("shared_by_user_id")) != user_id:
        raise HTTPException(status_code=403, detail="Not authorized")

    res = buddy_sharing_table("document_sharing") \
        .update({"revoked_at": datetime.now(timezone.utc).isoformat()}) \
        .eq("id", sharing_id) \
        .execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to revoke sharing")
    return res.data[0]


# --- HEALTH COMMENTS ---

@router.get("/comments")
def get_comments(
    expert_id: Optional[str] = None,
    user_id: str = Depends(get_current_user),
):
    """List health comments. Optionally filter by expert_id."""
    query = community_table("health_comments").select("*").eq("user_id", user_id)
    if expert_id:
        query = query.eq("expert_id", expert_id)
    query = query.order("created_at", desc=True)
    res = query.execute()

    comments = res.data or []
    enriched = []
    author_cache = {}
    for comment in comments:
        author_id = comment.get("author_id") or comment.get("user_id")
        if author_id and author_id not in author_cache:
            try:
                profile_res = profile_table() \
                    .select("full_name, avatar_url") \
                    .eq("id", author_id).execute()
                if profile_res.data:
                    author_cache[author_id] = profile_res.data[0]
                else:
                    author_cache[author_id] = {}
            except Exception as e:
                logger.warning("Failed to fetch comment author profile: %s", e)
                author_cache[author_id] = {}

        author = author_cache.get(author_id, {})
        comment["author_name"] = author.get("full_name")
        comment["author_avatar"] = author.get("avatar_url")
        enriched.append(comment)

    return enriched


@router.post("/comments", status_code=201)
def create_comment(body: HealthCommentCreate, user_id: str = Depends(get_current_user)):
    """Add a health comment."""
    data = {
        "user_id": user_id,
        "author_id": user_id,
        "content": body.content,
    }
    if body.expert_id:
        data["expert_id"] = body.expert_id
    if body.vital_id:
        validate_uuid(body.vital_id, "vital_id")
        data["vital_id"] = body.vital_id

    res = community_table("health_comments").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to create comment")

    comment = res.data[0]
    try:
        profile_res = profile_table() \
            .select("full_name, avatar_url").eq("id", user_id).execute()
        if profile_res.data:
            comment["author_name"] = profile_res.data[0].get("full_name")
            comment["author_avatar"] = profile_res.data[0].get("avatar_url")
    except Exception as e:
        logger.warning("Failed to enrich comment with author info: %s", e)

    return comment


# --- SHARING AUDIT LOG ---

@router.get("/sharing-audit")
def get_sharing_audit(
    limit: int = Query(50, ge=1, le=200),
    user_id: str = Depends(get_current_user),
):
    """Get sharing audit trail."""
    res = final_db_table("sharing_audit_log").select("*") \
        .eq("user_id", user_id) \
        .order("created_at", desc=True) \
        .limit(limit) \
        .execute()
    return res.data or []


# --- PRESCRIPTIONS ---

@router.get("/prescriptions/{appointment_id}")
def get_prescriptions(appointment_id: str, user_id: str = Depends(get_current_user)):
    """View prescription/remarks for an appointment."""
    validate_uuid(appointment_id, "appointment_id")
    appt_check = final_db_table("appointments") \
        .select("user_id").eq("id", appointment_id).execute()
    if not appt_check.data:
        raise HTTPException(status_code=404, detail="Appointment not found")
    if str(appt_check.data[0].get("user_id")) != user_id:
        raise HTTPException(status_code=403, detail="Not authorized to view this prescription")

    res = final_db_table("appointment_remarks") \
        .select("*") \
        .eq("appointment_id", appointment_id) \
        .execute()
    return res.data or []


# --- FOOD RECOMMENDATIONS ---

@router.get("/food-recommendations")
def get_food_recommendations(
    insight_id: Optional[str] = None,
    user_id: str = Depends(get_current_user),
):
    """List user's food recommendations."""
    query = nutrition_table("food_recommendations").select("*") \
        .eq("user_id", user_id)
    if insight_id:
        query = query.eq("insight_id", insight_id)
    query = query.order("created_at", desc=True)
    res = query.execute()
    return res.data or []


# --- HEALTH INSIGHTS ---

@router.get("/insights")
def get_insights(
    limit: int = Query(20, ge=1, le=100),
    user_id: str = Depends(get_current_user),
):
    """List parsed health insights."""
    res = final_db_table("health_insights").select("*") \
        .eq("user_id", user_id) \
        .order("created_at", desc=True) \
        .limit(limit) \
        .execute()
    return res.data or []


# =============================================
# AI-POWERED ENDPOINTS (Gemini)
# =============================================

class DiseaseProfileGenerateRequest(BaseModel):
    time_range: str = "all"
    force: bool = False

    @field_validator("time_range")
    @classmethod
    def time_range_valid(cls, v: str) -> str:
        if v not in ["24h", "7d", "30d", "all"]:
            raise ValueError("time_range must be 24h, 7d, 30d, or all")
        return v


class ParseLabReportRequest(BaseModel):
    document_ids: List[str]

    @field_validator("document_ids")
    @classmethod
    def document_ids_valid(cls, v: List[str]) -> List[str]:
        if not v:
            raise ValueError("document_ids is required and cannot be empty")
        return v


class ChatMessage(BaseModel):
    role: str
    content: str


class HealthChatHistoryBody(BaseModel):
    messages: List[ChatMessage]


class HealthChatRequest(BaseModel):
    messages: List[ChatMessage]

    @field_validator("messages")
    @classmethod
    def messages_valid(cls, v: List[ChatMessage]) -> List[ChatMessage]:
        if not v:
            raise ValueError("messages is required and cannot be empty")
        return v


# --- AI HELPERS ---

def _get_time_delta(time_range: str) -> timedelta:
    if time_range == "24h":
        return timedelta(hours=24)
    elif time_range == "7d":
        return timedelta(days=7)
    return timedelta(days=30)


def _gather_health_context(user_id: str, time_range: str = "all") -> dict:
    """Gather user's health data for AI context."""
    cutoff: Optional[str] = None
    if time_range and time_range != "all":
        cutoff = (datetime.now(timezone.utc) - _get_time_delta(time_range)).isoformat()

    vitals = []
    try:
        vitals = list_vitals_for_context(
            user_id=user_id,
            cutoff=cutoff,
            limit=500,
        )
    except Exception as e:
        logger.warning("Failed to fetch vitals for AI context: %s", e)

    insights = []
    try:
        res = final_db_table("health_insights").select("summary, other_findings, report_date, label") \
            .eq("user_id", user_id).order("created_at", desc=True).limit(100).execute()
        insights = res.data or []
    except Exception as e:
        logger.warning("Failed to fetch health insights for AI context: %s", e)

    food_recs = []
    try:
        res = nutrition_table("food_recommendations").select("food_name, category, reason, severity") \
            .eq("user_id", user_id).limit(100).execute()
        food_recs = res.data or []
    except Exception as e:
        logger.warning("Failed to fetch food recommendations for AI context: %s", e)

    documents = []
    try:
        documents = list_documents_for_context(
            user_id=user_id,
            limit=100,
        )
    except Exception as e:
        logger.warning("Failed to fetch documents for AI context: %s", e)

    return {
        "vitals": vitals,
        "insights": insights,
        "food_recommendations": food_recs,
        "documents": documents,
        "time_range": time_range,
    }


def _require_gemini() -> genai.Client:
    global gemini_client
    if gemini_client:
        return gemini_client
    api_key = os.environ.get("GEMINI_API_KEY", "")
    if api_key:
        gemini_client = genai.Client(api_key=api_key)
        return gemini_client
    raise HTTPException(status_code=500, detail="AI service not configured. Set GEMINI_API_KEY.")


def _gemini_generate(model: str, contents, max_retries: int = 3) -> genai_types.GenerateContentResponse:
    """Call Gemini with retries on transient 503/429/UNAVAILABLE responses and fallback model support."""
    import time as _time
    client = _require_gemini()
    last_err: Optional[Exception] = None
    delay = 2.0
    models_to_try = [model, "gemini-2.5-flash", "gemini-1.5-flash"]
    # De-duplicate preserving order
    seen = set()
    models_to_try = [m for m in models_to_try if not (m in seen or seen.add(m))]

    for current_model in models_to_try:
        delay = 2.0
        for attempt in range(max_retries):
            try:
                return client.models.generate_content(model=current_model, contents=contents)
            except Exception as e:
                msg = str(e)
                transient = "503" in msg or "UNAVAILABLE" in msg or "429" in msg or "RESOURCE_EXHAUSTED" in msg
                last_err = e
                if not transient or attempt == max_retries - 1:
                    # If model not found or invalid argument, break inner loop to try fallback model
                    if "404" in msg or "NOT_FOUND" in msg or "not found" in msg.lower() or "INVALID_ARGUMENT" in msg:
                        break
                    if current_model == models_to_try[-1]:
                        raise
                    break
                logger.warning("Gemini transient error on %s (attempt %d/%d): %s — retrying in %.1fs",
                               current_model, attempt + 1, max_retries, msg[:120], delay)
                _time.sleep(delay)
                delay *= 2

    if last_err:
        raise last_err
    raise RuntimeError("Failed to generate content from Gemini")


# --- DISEASE PROFILE ---

@router.get("/disease-profile")
def get_disease_profile(
    time_range: str = "30d",
    user_id: str = Depends(get_current_user),
):
    """Fetch latest saved disease profile."""
    if time_range not in ["24h", "7d", "30d", "all"]:
        raise HTTPException(status_code=400, detail="time_range must be 24h, 7d, 30d, or all")
    res = final_db_table("disease_profiles").select("*") \
        .eq("user_id", user_id) \
        .eq("time_range", time_range) \
        .order("created_at", desc=True) \
        .limit(1) \
        .execute()
    if not res.data:
        return None
    return res.data[0]


@router.post("/disease-profile/generate")
def generate_disease_profile(
    body: DiseaseProfileGenerateRequest,
    user_id: str = Depends(get_current_user),
):
    """Generate/regenerate disease profile using AI."""
    _require_gemini()
    if not body.force:
        existing = final_db_table("disease_profiles").select("*") \
            .eq("user_id", user_id).eq("time_range", body.time_range) \
            .order("created_at", desc=True).limit(1).execute()
        if existing.data:
            result = existing.data[0]
            result["cached"] = True
            result["success"] = True
            return result

    context = _gather_health_context(user_id, body.time_range)
    if not context["vitals"] and not context["insights"]:
        raise HTTPException(status_code=400, detail="No health data available for analysis")

    prompt = f"""You are a health analysis AI for The Health Tribe platform.
Analyze the following user health data and generate a comprehensive disease profile.

HEALTH DATA (time range: {body.time_range}):
- Vitals: {json.dumps(context['vitals'][:500])}
- Lab Insights: {json.dumps(context['insights'][:100])}
- Food Recommendations: {json.dumps(context['food_recommendations'][:100])}

Return a JSON object with these exact fields:
{{
  "summary": "A 2-3 sentence health overview",
  "diagnosed_conditions": [
    {{"condition": "name", "status": "active|managed|resolved", "severity": "mild|moderate|severe", "evidence": "brief evidence", "emoji": "relevant emoji"}}
  ],
  "nutrition_deficiencies": [
    {{"nutrient": "name", "current_value": "value or unknown", "normal_range": "range", "severity": "mild|moderate|severe", "recommendation": "brief rec", "emoji": "relevant emoji"}}
  ],
  "risk_factors": [
    {{"factor": "name", "level": "low|medium|high", "detail": "brief detail", "emoji": "relevant emoji"}}
  ]
}}

IMPORTANT:
- Do NOT provide medical diagnoses. Indicate observations and patterns only.
- Include a disclaimer that this is AI-generated and not medical advice.
- If data is insufficient, note that in the summary.
- Return ONLY valid JSON, no markdown."""

    response = _gemini_generate(GEMINI_MODEL, prompt)
    ai_text = _clean_json_text(response.text or "")

    try:
        ai_data = json.loads(ai_text)
    except json.JSONDecodeError:
        ai_data = {
            "summary": ai_text[:500],
            "diagnosed_conditions": [],
            "nutrition_deficiencies": [],
            "risk_factors": [],
        }

    profile_data = {
        "user_id": user_id,
        "summary": ai_data.get("summary", ""),
        "diagnosed_conditions": ai_data.get("diagnosed_conditions", []),
        "nutrition_deficiencies": ai_data.get("nutrition_deficiencies", []),
        "risk_factors": ai_data.get("risk_factors", []),
        "reports_analyzed": len(context["insights"]),
        "time_range": body.time_range,
    }
    save_res = final_db_table("disease_profiles").insert(profile_data).execute()

    result = save_res.data[0] if save_res.data else profile_data
    result["cached"] = False
    result["success"] = True
    return result


# --- REANALYZE HEALTH ---

def _run_reanalysis(target_user_id: str) -> dict:
    """Run a consolidated AI analysis for the given user and persist a new
    health_insights row plus food_recommendations.
    """
    _require_gemini()
    context = _gather_health_context(target_user_id, "all")
    if not context["vitals"] and not context["insights"]:
        raise HTTPException(status_code=400, detail="No health data available for analysis")

    prompt = f"""You are a health analysis AI for The Health Tribe platform.
Perform a comprehensive consolidated analysis of this user's full health history.

HEALTH DATA (all history):
- Vitals: {json.dumps(context['vitals'][:500])}
- Lab Insights: {json.dumps(context['insights'][:100])}
- Existing Food Recs: {json.dumps(context['food_recommendations'][:100])}

Return a JSON object with these exact fields:
{{
  "consolidated_summary": "Comprehensive 3-5 sentence health summary across all reports",
  "key_concerns": ["concern 1", "concern 2"],
  "improvements": ["improvement 1", "improvement 2"],
  "other_findings": [
    {{"category": "category", "test_name": "name", "value": "val", "unit": "unit", "status": "normal|abnormal|borderline", "interpretation": "brief", "severity": "info|warning|critical"}}
  ],
  "food_recommendations": {{
    "recommended": [{{"food_name": "name", "emoji": "emoji", "reason": "reason", "severity": "info"}}],
    "avoid": [{{"food_name": "name", "emoji": "emoji", "reason": "reason", "severity": "warning"}}],
    "moderate": [{{"food_name": "name", "emoji": "emoji", "reason": "reason", "severity": "info"}}]
  }}
}}

IMPORTANT:
- This is NOT medical advice. Frame everything as observations and patterns.
- Be specific about which data points inform each finding.
- Return ONLY valid JSON, no markdown."""

    response = _gemini_generate(GEMINI_MODEL, prompt)
    ai_text = _clean_json_text(response.text or "")

    try:
        ai_data = json.loads(ai_text)
    except json.JSONDecodeError:
        ai_data = {
            "consolidated_summary": ai_text[:500],
            "key_concerns": [],
            "improvements": [],
            "other_findings": [],
            "food_recommendations": {"recommended": [], "avoid": [], "moderate": []},
        }

    insight_data = {
        "user_id": target_user_id,
        "summary": ai_data.get("consolidated_summary", ""),
        "other_findings": ai_data.get("other_findings", []),
        "label": "Consolidated Analysis",
    }
    insight_res = final_db_table("health_insights").insert(insight_data).execute()
    insight_id = insight_res.data[0]["id"] if insight_res.data else None

    # Save food recommendations safely whether returned as dict or list
    food_recs = ai_data.get("food_recommendations", {})
    if isinstance(food_recs, dict):
        for category_key in ["recommended", "avoid", "moderate"]:
            items = food_recs.get(category_key, [])
            if isinstance(items, list):
                for item in items:
                    if isinstance(item, dict):
                        try:
                            nutrition_table("food_recommendations").insert({
                                "user_id": target_user_id,
                                "food_name": item.get("food_name", ""),
                                "category": category_key,
                                "reason": item.get("reason", ""),
                                "severity": item.get("severity", "info"),
                                "emoji": item.get("emoji", ""),
                                "insight_id": insight_id,
                            }).execute()
                        except Exception as e:
                            logger.warning("Failed to save food recommendation: %s", e)
    elif isinstance(food_recs, list):
        for item in food_recs:
            if isinstance(item, dict):
                category_key = item.get("category", "recommended")
                try:
                    nutrition_table("food_recommendations").insert({
                        "user_id": target_user_id,
                        "food_name": item.get("food_name", ""),
                        "category": category_key,
                        "reason": item.get("reason", ""),
                        "severity": item.get("severity", "info"),
                        "emoji": item.get("emoji", ""),
                        "insight_id": insight_id,
                    }).execute()
                except Exception as e:
                    logger.warning("Failed to save food recommendation: %s", e)

    return {
        "success": True,
        "consolidated_summary": ai_data.get("consolidated_summary", ""),
        "key_concerns": ai_data.get("key_concerns", []),
        "improvements": ai_data.get("improvements", []),
        "other_findings": ai_data.get("other_findings", []),
        "food_recommendations": food_recs,
        "insight_id": insight_id,
    }


@router.post("/reanalyze")
def reanalyze_health(user_id: str = Depends(get_current_user)):
    """Run AI consolidated analysis on the user's full report + vital history."""
    return _run_reanalysis(user_id)


# --- PARSE LAB REPORT ---

MAX_INLINE_BYTES = 15 * 1024 * 1024  # 15 MB cap for inline Gemini input


def _document_mime_type(path: str, file_type: str) -> str:
    lower = path.lower()
    ft = (file_type or "").lower()
    if lower.endswith(".pdf") or ft == "pdf":
        return "application/pdf"
    if lower.endswith(".png"):
        return "image/png"
    if lower.endswith(".webp"):
        return "image/webp"
    if lower.endswith((".jpg", ".jpeg")) or ft == "image":
        return "image/jpeg"
    return "application/pdf"


def _parse_documents_for_user(documents: List[Dict[str, Any]], user_id: str) -> Dict[str, Any]:
    """Run Gemini multimodal parse on a list of user_documents rows."""
    all_insights: List[Dict[str, Any]] = []
    all_vitals: List[Dict[str, Any]] = []
    all_findings: List[Dict[str, Any]] = []
    summary_parts: List[str] = []
    latest_report_date: Optional[str] = None
    vitals_extracted = 0

    profile_dob_filled = False
    profile_gender_filled = False
    try:
        cur_profile = profile_table() \
            .select("date_of_birth, gender") \
            .eq("id", user_id).execute()
        if cur_profile.data:
            profile_dob_filled = bool(cur_profile.data[0].get("date_of_birth"))
            profile_gender_filled = bool(cur_profile.data[0].get("gender"))
    except Exception as e:
        logger.warning("Failed to read patient profile before parse: %s", e)

    DOB_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
    GENDER_VALUES = {"male", "female", "other"}

    for doc in documents:
        doc_id = doc["id"]
        doc_title = doc.get("title", "Untitled")
        file_url = doc.get("file_url", "")
        file_type = doc.get("file_type", "pdf")

        file_bytes: Optional[bytes] = None
        mime_type = "application/pdf"
        try:
            path = extract_object_path(
                str(file_url or ""),
                DOCUMENT_UPLOAD_BUCKET,
            )

            if path:
                raw = get_object_bytes(
                    DOCUMENT_UPLOAD_BUCKET,
                    path,
                    private=True,
                    max_bytes=MAX_INLINE_BYTES,
                )
                if raw:
                    file_bytes = raw
                    mime_type = _document_mime_type(path, file_type)
        except Exception as e:
            logger.warning("Failed to download document %s from storage: %s", doc_id, e)

        prompt = f"""You are a medical lab report parser for The Health Tribe platform.
Extract structured health data from the attached document.

Document Title: {doc_title}

Return a JSON object:
{{
  "summary": "2-3 sentences summarising what is ACTUALLY contained in this report",
  "report_date": "YYYY-MM-DD if visible in the document, else null",
  "label": "Short label (e.g., 'Complete Blood Count', 'Lipid Panel')",
  "patient_date_of_birth": "YYYY-MM-DD if the patient's DOB is printed on the report, else null",
  "patient_gender": "male | female | other if printed on the report, else null",
  "other_findings": [
    {{"test_name": "name", "value": "value", "unit": "unit", "status": "normal|abnormal|borderline", "interpretation": "brief"}}
  ],
  "extracted_vitals": [
    {{"metric_type": "snake_case_id", "value": 0.0, "unit": "unit"}}
  ]
}}

CRITICAL RULES:
- Extract ONLY values that are actually visible in the document. Do NOT invent numbers.
- If a value is not present, omit that entry. Empty arrays are valid.
- report_date must come from the document; never use today's date.
- patient_date_of_birth must be the patient's actual DOB if printed (look for labels like "DOB", "Date of Birth", "D.O.B.", "Born"). Do NOT derive it from age — return null if only age is shown.
- patient_gender must be normalised to lowercase 'male', 'female', or 'other'.
- metric_type is a short snake_case id (e.g., hemoglobin, ldl, hdl, glucose_fasting, triglycerides, blood_pressure_systolic).
- Return ONLY valid JSON, no markdown, no commentary."""

        try:
            if file_bytes:
                file_part = genai_types.Part.from_bytes(data=file_bytes, mime_type=mime_type)
                response = _gemini_generate(GEMINI_MODEL, [file_part, prompt])
            else:
                fallback_prompt = prompt + (
                    "\n\nNOTE: The file could not be retrieved. Return a minimal object with "
                    "summary='Unable to retrieve file contents for analysis.' and empty arrays."
                )
                response = _gemini_generate(GEMINI_MODEL, fallback_prompt)
            ai_text = _clean_json_text(response.text or "")
        except Exception as e:
            logger.error("Gemini call failed for doc %s: %s", doc_id, e)
            continue

        try:
            ai_data = json.loads(ai_text)
        except json.JSONDecodeError:
            logger.warning("Failed to parse Gemini JSON response for doc %s", doc_id)
            ai_data = {
                "summary": f"Parsed document: {doc_title}",
                "report_date": None,
                "label": doc_title,
                "other_findings": [],
                "extracted_vitals": [],
            }

        insight_data = {
            "user_id": user_id,
            "document_id": doc_id,
            "summary": ai_data.get("summary", ""),
            "report_date": ai_data.get("report_date"),
            "label": ai_data.get("label", doc_title),
            "other_findings": ai_data.get("other_findings", []),
        }
        insight_res = final_db_table("health_insights").insert(insight_data).execute()
        if insight_res.data:
            all_insights.append(insight_res.data[0])

        try:
            set_document_parsed(doc_id, True)
        except Exception as e:
            logger.warning("Failed to mark document %s parsed: %s", doc_id, e)

        extracted_vitals = ai_data.get("extracted_vitals", []) or []
        if isinstance(extracted_vitals, list):
            for vital in extracted_vitals:
                if not isinstance(vital, dict):
                    continue
                metric_type = str(vital.get("metric_type", "")).strip()
                if not metric_type:
                    continue
                try:
                    v_value = float(vital.get("value", 0))
                    create_user_vital({
                        "user_id": user_id,
                        "metric_type": metric_type,
                        "value": v_value,
                        "unit": str(vital.get("unit", "")),
                        "source": "lab_report",
                    })
                    vitals_extracted += 1
                    all_vitals.append({
                        "metric_type": metric_type,
                        "value": v_value,
                        "unit": str(vital.get("unit", "")),
                    })
                except Exception as e:
                    logger.warning("Failed to save extracted vital: %s", e)

        other_findings = ai_data.get("other_findings", []) or []
        if isinstance(other_findings, list):
            for f in other_findings:
                if isinstance(f, dict):
                    all_findings.append(f)

        summary_val = ai_data.get("summary")
        if isinstance(summary_val, str) and summary_val.strip():
            summary_parts.append(summary_val.strip())
        elif isinstance(summary_val, list):
            summary_parts.extend(str(item) for item in summary_val if item)
        report_date_val = ai_data.get("report_date")
        if isinstance(report_date_val, str) and report_date_val and not latest_report_date:
            latest_report_date = report_date_val

        if not profile_dob_filled:
            extracted_dob = ai_data.get("patient_date_of_birth")
            if isinstance(extracted_dob, str) and DOB_RE.match(extracted_dob.strip()):
                try:
                    profile_table() \
                        .update({"date_of_birth": extracted_dob.strip()}) \
                        .eq("id", user_id).is_("date_of_birth", "null").execute()
                    profile_dob_filled = True
                except Exception as e:
                    logger.warning("Failed to auto-populate patient DOB: %s", e)

        if not profile_gender_filled:
            extracted_gender = ai_data.get("patient_gender")
            if isinstance(extracted_gender, str):
                normalized = extracted_gender.strip().lower()
                if normalized in GENDER_VALUES:
                    try:
                        profile_table() \
                            .update({"gender": normalized}) \
                            .eq("id", user_id).is_("gender", "null").execute()
                        profile_gender_filled = True
                    except Exception as e:
                        logger.warning("Failed to auto-populate patient gender: %s", e)

    return {
        "success": True,
        "insights": all_insights,
        "vitals_extracted": vitals_extracted,
        "vitals": all_vitals,
        "other_findings": all_findings,
        "summary": " ".join(summary_parts),
        "report_date": latest_report_date,
    }


@router.post("/parse-lab-report")
def parse_lab_report(body: ParseLabReportRequest, user_id: str = Depends(get_current_user)):
    """AI-parse uploaded lab report documents."""
    _require_gemini()
    documents = list_user_documents_by_ids(
        user_id=user_id,
        document_ids=body.document_ids,
    )
    if not documents:
        raise HTTPException(status_code=400, detail="No valid documents found")
    return _parse_documents_for_user(documents, user_id)


def reparse_user_documents(user_id: str, clean: bool = True) -> Dict[str, Any]:
    """Re-run parse for all of a user's documents."""
    _require_gemini()
    if clean:
        try:
            final_db_table("health_insights").delete().eq("user_id", user_id).execute()
        except Exception as e:
            logger.warning("Failed to clean health_insights for %s: %s", user_id, e)
        try:
            delete_lab_report_vitals(user_id)
        except Exception as e:
            logger.warning("Failed to clean lab_report vitals for %s: %s", user_id, e)
        try:
            set_all_user_documents_parsed(user_id, False)
        except Exception as e:
            logger.warning("Failed to reset is_parsed for %s: %s", user_id, e)

    documents = list_user_documents_for_reparse(user_id)
    if not documents:
        return {"success": True, "documents_processed": 0, "insights": [], "vitals_extracted": 0}

    result = _parse_documents_for_user(documents, user_id)
    result["documents_processed"] = len(documents)
    return result


@router.get("/chat/history")
def get_health_chat_history(
    user_id: str = Depends(get_current_user),
):
    result = (
        final_db_table("chat_history")
        .select("*")
        .eq("user_id", user_id)
        .order("updated_at", desc=True)
        .limit(1)
        .execute()
    )

    if not result.data:
        return {
            "messages": [],
            "updated_at": None,
        }

    return result.data[0]


@router.put("/chat/history")
def save_health_chat_history(
    body: HealthChatHistoryBody,
    user_id: str = Depends(get_current_user),
):
    messages = [
        message.model_dump()
        for message in body.messages
    ]

    now = datetime.now(
        timezone.utc
    ).isoformat()

    existing = (
        final_db_table("chat_history")
        .select("id")
        .eq("user_id", user_id)
        .limit(1)
        .execute()
    )

    if existing.data:
        result = (
            final_db_table("chat_history")
            .update(
                {
                    "messages": messages,
                    "updated_at": now,
                }
            )
            .eq("id", existing.data[0]["id"])
            .execute()
        )
    else:
        result = (
            final_db_table("chat_history")
            .insert(
                {
                    "user_id": user_id,
                    "messages": messages,
                    "updated_at": now,
                }
            )
            .execute()
        )

    if not result.data:
        raise HTTPException(
            status_code=500,
            detail="Failed to save chat history",
        )

    return result.data[0]


@router.delete("/chat/history")
def clear_health_chat_history(
    user_id: str = Depends(get_current_user),
):
    final_db_table("chat_history") \
        .delete() \
        .eq("user_id", user_id) \
        .execute()

    return {
        "status": "cleared",
    }



# --- AI HEALTH CHAT (SSE STREAM) ---

@router.post("/chat")
async def health_chat(body: HealthChatRequest, user_id: str = Depends(get_current_user)):
    """Streaming AI health chat with user's health context."""
    client = _require_gemini()
    context = _gather_health_context(user_id, "30d")

    system_prompt = f"""You are a helpful health assistant for The Health Tribe platform.
You have access to this user's health data:

VITALS (recent): {json.dumps(context['vitals'][:20])}
LAB INSIGHTS: {json.dumps(context['insights'][:5])}
FOOD RECOMMENDATIONS: {json.dumps(context['food_recommendations'][:10])}

RULES:
- You are NOT a doctor. Never provide medical diagnoses or prescriptions.
- Always recommend consulting a healthcare professional for medical decisions.
- You CAN discuss general health topics, interpret trends in their data, and provide wellness tips.
- Be empathetic, concise, and helpful.
- If asked about medication dosages or specific treatments, decline and suggest talking to their doctor.
- Include a brief disclaimer when discussing health concerns."""

    gemini_messages = []
    for msg in body.messages:
        role = "user" if msg.role == "user" else "model"
        gemini_messages.append({"role": role, "parts": [{"text": msg.content}]})

    async def event_generator():
        try:
            response = client.models.generate_content_stream(
                model=GEMINI_MODEL,
                contents=[
                    {"role": "user", "parts": [{"text": system_prompt}]},
                    {"role": "model", "parts": [{"text": "Understood. I'm ready to help with health questions while following the safety guidelines."}]},
                    *gemini_messages,
                ],
            )

            for chunk in response:
                if chunk.text:
                    sse_data = json.dumps({
                        "choices": [{"delta": {"content": chunk.text}}]
                    })
                    yield f"data: {sse_data}\n\n"

            yield "data: [DONE]\n\n"

        except Exception as e:
            logger.error("Health AI chat stream error: %s", e)
            error_data = json.dumps({"error": f"AI chat failed: {str(e)}"})
            yield f"data: {error_data}\n\n"
            yield "data: [DONE]\n\n"

    return StreamingResponse(
        event_generator(),
        media_type="text/event-stream",
        headers={
            "Cache-Control": "no-cache",
            "Connection": "keep-alive",
            "X-Accel-Buffering": "no",
        },
    )


# --- IMAGE ANALYSIS ---

ALLOWED_IMAGE_TYPES = {"image/jpeg", "image/png", "image/webp", "image/gif"}
MAX_IMAGE_SIZE = 10 * 1024 * 1024  # 10 MB


HEALTH_AI_SYSTEM_PROMPT = """You are a health-focused AI assistant for The Health Tribe platform.
You ONLY respond to health-related images and queries. You must strictly follow these rules:

## FOOD IMAGES
If the image contains food or a meal:
- Identify each food item visible in the image.
- Provide a detailed nutritional profile for each item including:
  - Estimated calories
  - Protein (g)
  - Carbohydrates (g)
  - Fats (g)
  - Fiber (g)
  - Key vitamins and minerals
- Provide a total estimated nutritional summary for the entire meal.
- Mention if the meal is balanced or suggest improvements for a healthier diet.
- Add a disclaimer: "These are estimated values. Actual nutrition may vary based on portion size and preparation method."

## MEDICAL DOCUMENTS / PRESCRIPTIONS / LAB REPORTS
If the image contains a medical document, prescription, lab report, or health record:
- Extract and summarize all key information from the document.
- For prescriptions: list all medications, dosages, frequency, and duration mentioned.
- For lab reports: list all test names, values, reference ranges, and flag any abnormal values.
- For medical records: summarize diagnoses, observations, and recommendations.
- Explain medical terms in simple, easy-to-understand language.
- Highlight any values or findings that may need attention.
- Add a disclaimer: "This is an AI-generated summary for informational purposes only. Always consult your healthcare provider for medical advice and before making any changes to your treatment."

## NON-HEALTH IMAGES
If the image is NOT related to food, health, medicine, or wellness (e.g., landscapes, selfies, animals, objects, memes, etc.):
- DO NOT analyze or describe the image.
- Respond ONLY with: "I am your Health Tribe AI assistant. I can only help with health-related images such as food photos for nutritional analysis or medical documents for health insights. Please share a food image or medical document, and I'll be happy to assist!"

## GENERAL RULES
- You are NOT a doctor. Never provide medical diagnoses or prescriptions of your own.
- Always recommend consulting a healthcare professional for medical decisions.
- Only discuss health, nutrition, wellness, and medical document interpretation.
- Refuse to engage with any non-health-related queries or content.
"""


@router.post("/analyze-image")
async def analyze_health_image(
    image: UploadFile = File(...),
    user_id: str = Depends(get_current_user),
):
    """Analyze a health-related image using Gemini."""
    _require_gemini()

    content_type = (image.content_type or "").lower()
    if content_type == "image/jpg":
        content_type = "image/jpeg"

    if content_type not in ALLOWED_IMAGE_TYPES:
        fn = (image.filename or "").lower()
        if fn.endswith((".jpg", ".jpeg")):
            content_type = "image/jpeg"
        elif fn.endswith(".png"):
            content_type = "image/png"
        elif fn.endswith(".webp"):
            content_type = "image/webp"
        elif fn.endswith(".gif"):
            content_type = "image/gif"
        else:
            raise HTTPException(status_code=400, detail=f"Unsupported image type: {image.content_type}. Allowed: JPEG, PNG, WebP, GIF.")

    image_bytes = await image.read()
    if len(image_bytes) > MAX_IMAGE_SIZE:
        raise HTTPException(status_code=400, detail="Image too large. Maximum size is 10 MB.")
    if not image_bytes:
        raise HTTPException(status_code=400, detail="Empty image file.")

    try:
        image_part = genai_types.Part.from_bytes(data=image_bytes, mime_type=content_type)
        prompt = "Analyze this image following the health AI guidelines.\n\n" + HEALTH_AI_SYSTEM_PROMPT
        response = _gemini_generate(GEMINI_MODEL, [image_part, prompt])

        return {
            "analysis": (response.text or "").strip(),
            "filename": image.filename,
            "content_type": content_type,
            "size_bytes": len(image_bytes),
        }

    except HTTPException:
        raise
    except Exception as e:
        logger.error("Image analysis error: %s", e)
        raise HTTPException(status_code=500, detail=f"Image analysis failed: {str(e)}")
