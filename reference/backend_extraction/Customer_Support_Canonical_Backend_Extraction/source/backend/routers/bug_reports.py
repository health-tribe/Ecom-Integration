from repositories.community_compat import final_db_table
from repositories.profiles import profile_table
from fastapi import APIRouter, HTTPException, Depends, Query, UploadFile, File, Form
from fastapi.responses import RedirectResponse
from pydantic import BaseModel, Field
from typing import Optional, List
from enum import Enum
from datetime import datetime
import re
import uuid as uuid_mod
import os
import json
import logging
import random

from database import service_client
from storage_service import (
    extract_object_path,
    is_not_found,
    presigned_get_url,
    private_bug_screenshot_api_url,
    public_media_api_url,
    put_object_bytes,
)
from auth_deps import get_current_user
from repositories.community_compat import batch2_table

logger = logging.getLogger("healthtribe.bug_reports")

SCREENSHOT_BUCKET = "bug-screenshots"
ERROR_PAGE_BUCKET = "error-pages"

router = APIRouter()

UUID_PATTERN = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
    re.IGNORECASE,
)


def validate_uuid(value: str, field_name: str = "id") -> str:
    if not UUID_PATTERN.match(value):
        raise HTTPException(status_code=422, detail=f"Invalid UUID format for {field_name}: {value}")
    return value


# --- ENUMS ---

class IssueStatus(str, Enum):
    OPEN = "OPEN"
    IN_PROGRESS = "IN_PROGRESS"
    FIXED = "FIXED"
    NOT_FIXED = "NOT_FIXED"
    CLOSED = "CLOSED"
    DUPLICATE = "DUPLICATE"


class IssuePriority(str, Enum):
    LOW = "LOW"
    MEDIUM = "MEDIUM"
    HIGH = "HIGH"
    CRITICAL = "CRITICAL"


class IssueCategory(str, Enum):
    BUG = "BUG"
    UI_ISSUE = "UI_ISSUE"
    CRASH = "CRASH"
    PERFORMANCE = "PERFORMANCE"
    FEATURE_REQUEST = "FEATURE_REQUEST"
    OTHER = "OTHER"


# --- MODELS ---

class BugReportCreate(BaseModel):
    title: str = Field(..., min_length=3, max_length=255)
    description: str = Field(..., min_length=10, max_length=5000)
    api_endpoint: Optional[str] = Field(None, max_length=1000)
    error_message: Optional[str] = Field(None, max_length=5000)
    error_status_code: Optional[int] = Field(None, ge=100, le=599)
    category: IssueCategory = IssueCategory.BUG
    priority: IssuePriority = IssuePriority.MEDIUM
    screenshots: List[str] = []
    device_info: Optional[dict] = None


class BugReportUpdate(BaseModel):
    title: Optional[str] = Field(None, min_length=3, max_length=255)
    description: Optional[str] = Field(None, min_length=10, max_length=5000)
    api_endpoint: Optional[str] = Field(None, max_length=1000)
    error_message: Optional[str] = Field(None, max_length=5000)
    error_status_code: Optional[int] = Field(None, ge=100, le=599)
    category: Optional[IssueCategory] = None
    priority: Optional[IssuePriority] = None
    screenshots: Optional[List[str]] = None


class AdminStatusUpdate(BaseModel):
    status: IssueStatus
    admin_notes: Optional[str] = Field(None, max_length=2000)


class ErrorPageCreate(BaseModel):
    title: Optional[str] = Field(None, max_length=255)
    message: str = Field(..., min_length=1, max_length=1000)
    image_url: str = Field(..., min_length=1, max_length=2000)
    action_label: Optional[str] = Field("Retry", max_length=80)
    is_active: bool = True


class ErrorPageUpdate(BaseModel):
    title: Optional[str] = Field(None, max_length=255)
    message: Optional[str] = Field(None, min_length=1, max_length=1000)
    image_url: Optional[str] = Field(None, min_length=1, max_length=2000)
    action_label: Optional[str] = Field(None, max_length=80)
    is_active: Optional[bool] = None


# =============================================
# SCREENSHOT UPLOAD HELPER
# =============================================

async def _upload_screenshot(file: UploadFile) -> str:
    """Upload a private bug screenshot to S3 and return an API-controlled URL."""
    if not file.filename:
        raise HTTPException(status_code=400, detail="Empty file")

    content_type = file.content_type or "image/png"
    allowed = ["image/jpeg", "image/png", "image/webp", "image/gif"]
    if content_type not in allowed:
        raise HTTPException(status_code=400, detail=f"Only images allowed, got {content_type}")

    contents = await file.read()
    if len(contents) > 10 * 1024 * 1024:
        raise HTTPException(status_code=400, detail="Screenshot too large (max 10MB)")
    from services.moderation_media import validate_media_signature

    sig_ok, sig_err = validate_media_signature(contents, content_type)
    if not sig_ok:
        raise HTTPException(status_code=400, detail=sig_err or "Invalid screenshot image signature")

    ext = file.filename.rsplit(".", 1)[-1].lower() if "." in file.filename else "png"
    path = f"{uuid_mod.uuid4().hex}.{ext}"

    try:
        return put_object_bytes(SCREENSHOT_BUCKET, path, contents, content_type, private=True)
    except Exception as exc:
        logger.error("Screenshot S3 upload failed: %s", exc, exc_info=True)
        raise HTTPException(status_code=500, detail="Screenshot upload failed. Please try again.")


async def _upload_error_page_image(file: UploadFile) -> str:
    """Upload a public error-page visual asset to S3."""
    if not file.filename:
        raise HTTPException(status_code=400, detail="Empty file")

    content_type = file.content_type or "image/png"
    ext = file.filename.rsplit(".", 1)[-1].lower() if "." in file.filename else "png"
    allowed_types = [
        "image/jpeg", "image/png", "image/webp", "image/gif", "image/svg+xml",
        "application/json", "text/json", "application/zip",
        "application/x-zip-compressed", "application/octet-stream",
    ]
    allowed_exts = {"jpg", "jpeg", "png", "webp", "gif", "svg", "json", "lottie"}
    if content_type not in allowed_types and ext not in allowed_exts:
        raise HTTPException(status_code=400, detail=f"Only image, SVG, and Lottie files are allowed, got {content_type}")

    contents = await file.read()
    if len(contents) > 10 * 1024 * 1024:
        raise HTTPException(status_code=400, detail="File too large (max 10MB)")
    if content_type in {"image/jpeg", "image/png", "image/webp", "image/gif"}:
        from services.moderation_media import validate_media_signature

        sig_ok, sig_err = validate_media_signature(contents, content_type)
        if not sig_ok:
            raise HTTPException(status_code=400, detail=sig_err or "Invalid image signature")

    object_path = f"{uuid_mod.uuid4().hex}.{ext}"
    try:
        put_object_bytes(ERROR_PAGE_BUCKET, object_path, contents, content_type, private=False)
        return public_media_api_url(ERROR_PAGE_BUCKET, object_path)
    except Exception as exc:
        logger.error("Error page image S3 upload failed: %s", exc, exc_info=True)
        raise HTTPException(status_code=500, detail="Image upload failed. Please try again.")


def _normalize_screenshot_reference(reference: str) -> str:
    path = extract_object_path(reference, SCREENSHOT_BUCKET)
    return private_bug_screenshot_api_url(path) if path else reference


def _normalize_bug_report(row: dict) -> dict:
    item = dict(row)
    raw = item.get("screenshots")
    if raw is None:
        return item
    try:
        refs = json.loads(raw) if isinstance(raw, str) else raw
    except (TypeError, json.JSONDecodeError):
        return item
    if isinstance(refs, list):
        normalized = [_normalize_screenshot_reference(str(ref)) for ref in refs if ref]
        item["screenshots"] = json.dumps(normalized) if isinstance(raw, str) else normalized
    return item


def _can_access_screenshot(user_id: str, object_path: str) -> bool:
    role_res = batch2_table("user_roles").select("role").eq("user_id", user_id).eq("role", "admin").execute()
    if role_res.data:
        return True
    reports = final_db_table("bug_reports").select("screenshots").eq("user_id", user_id).execute()
    for row in reports.data or []:
        raw = row.get("screenshots")
        try:
            refs = json.loads(raw) if isinstance(raw, str) else raw
        except (TypeError, json.JSONDecodeError):
            continue
        if not isinstance(refs, list):
            continue
        for ref in refs:
            if extract_object_path(str(ref), SCREENSHOT_BUCKET) == object_path:
                return True
    return False


@router.get("/screenshots/file/{object_path:path}", include_in_schema=False)
def get_bug_screenshot_file(object_path: str, user_id: str = Depends(get_current_user)):
    """Authorize and redirect to a short-lived private S3 URL."""
    if "\\" in object_path or ".." in object_path.split("/"):
        raise HTTPException(status_code=403, detail="Not authorized to access this screenshot")
    clean_path = extract_object_path(object_path, SCREENSHOT_BUCKET)
    if not clean_path or not _can_access_screenshot(user_id, clean_path):
        raise HTTPException(status_code=403, detail="Not authorized to access this screenshot")
    try:
        signed_url = presigned_get_url(SCREENSHOT_BUCKET, clean_path, private=True, expires_in=300)
    except Exception as exc:
        if is_not_found(exc):
            raise HTTPException(status_code=404, detail="Screenshot not found")
        logger.error("Failed to create screenshot download URL: %s", exc, exc_info=True)
        raise HTTPException(status_code=500, detail="Failed to access screenshot")
    return RedirectResponse(url=signed_url, status_code=307)


# =============================================
# USER ENDPOINTS (authenticated users)
# =============================================

@router.post("/", status_code=201)
async def create_bug_report(
    title: str = Form(...),
    description: str = Form(...),
    api_endpoint: Optional[str] = Form(None),
    error_message: Optional[str] = Form(None),
    error_status_code: Optional[int] = Form(None),
    category: str = Form("BUG"),
    priority: str = Form("MEDIUM"),
    device_info: Optional[str] = Form(None),
    screenshots: List[UploadFile] = File(default=[]),
    user_id: str = Depends(get_current_user),
):
    """Submit a bug report with screenshot uploads.

    Accepts multipart form data:
    - title, description, category, priority as form fields
    - screenshots as file uploads (multiple images)
    - device_info as JSON string
    """
    if len(title.strip()) < 3:
        raise HTTPException(status_code=400, detail="Title must be at least 3 characters")
    if len(description.strip()) < 10:
        raise HTTPException(status_code=400, detail="Description must be at least 10 characters")

    # Upload screenshots
    screenshot_urls = []
    for file in screenshots:
        if file.filename:
            url = await _upload_screenshot(file)
            screenshot_urls.append(url)

    # Parse device info
    device = {}
    if device_info:
        try:
            device = json.loads(device_info)
        except Exception:
            device = {"raw": device_info}

    data = {
        "user_id": user_id,
        "title": title.strip(),
        "description": description.strip(),
        "api_endpoint": api_endpoint.strip() if api_endpoint and api_endpoint.strip() else None,
        "error_message": error_message.strip() if error_message and error_message.strip() else None,
        "error_status_code": error_status_code,
        "category": category.upper(),
        "priority": priority.upper(),
        "status": "OPEN",
        "screenshots": json.dumps(screenshot_urls),
        "device_info": json.dumps(device),
    }
    res = final_db_table("bug_reports").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to create bug report")
    return _normalize_bug_report(res.data[0])
@router.post("/upload-screenshot")
async def upload_screenshot(
    file: UploadFile = File(...),
    user_id: str = Depends(get_current_user),
):
    """Upload a single private screenshot. Returns an authenticated API URL.
    Use this to upload screenshots separately, then pass URLs when creating/updating a report."""
    url = await _upload_screenshot(file)
    return {"url": url, "filename": file.filename}


@router.get("/error-pages/random")
def get_random_error_page():
    """Public app endpoint: return one active admin-managed error page."""
    try:
        res = final_db_table("error_pages") \
            .select("id, title, message, image_url, action_label, is_active, created_at, updated_at") \
            .eq("is_active", True) \
            .limit(100) \
            .execute()
        pages = res.data or []
        if not pages:
            return {"data": None}
        return {"data": random.choice(pages)}
    except Exception as exc:
        logger.error("Failed to load random error page: %s", exc, exc_info=True)
        return {"data": None}


@router.get("/my")
def get_my_bug_reports(
    status: Optional[IssueStatus] = None,
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=50),
    user_id: str = Depends(get_current_user),
):
    """Get current user's bug reports."""
    start = (page - 1) * limit
    end = start + limit - 1

    query = final_db_table("bug_reports").select("*").eq("user_id", user_id)
    count_q = final_db_table("bug_reports").select("id", count="exact").eq("user_id", user_id)

    if status:
        query = query.eq("status", status.value)
        count_q = count_q.eq("status", status.value)

    count_res = count_q.execute()
    total = count_res.count or 0

    res = query.order("created_at", desc=True).range(start, end).execute()
    return {"data": [_normalize_bug_report(row) for row in (res.data or [])], "total": total, "page": page, "limit": limit}
@router.get("/my/{report_id}")
def get_my_bug_report_detail(
    report_id: str,
    user_id: str = Depends(get_current_user),
):
    """Get a specific bug report (own only)."""
    validate_uuid(report_id, "report_id")
    res = final_db_table("bug_reports").select("*") \
        .eq("id", report_id).eq("user_id", user_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Bug report not found")
    return _normalize_bug_report(res.data[0])
@router.put("/my/{report_id}")
def update_my_bug_report(
    report_id: str,
    body: BugReportUpdate,
    user_id: str = Depends(get_current_user),
):
    """Update own bug report (only if still OPEN)."""
    validate_uuid(report_id, "report_id")
    # Verify ownership and status
    check = final_db_table("bug_reports").select("status") \
        .eq("id", report_id).eq("user_id", user_id).execute()
    if not check.data:
        raise HTTPException(status_code=404, detail="Bug report not found")
    if check.data[0]["status"] != "OPEN":
        raise HTTPException(status_code=400, detail="Can only edit OPEN reports")

    import json

    update_data = {}
    for field, value in body.model_dump(exclude_none=True).items():
        if isinstance(value, Enum):
            update_data[field] = value.value
        elif isinstance(value, list):
            update_data[field] = json.dumps(value)
        elif isinstance(value, str):
            update_data[field] = value.strip()
        else:
            update_data[field] = value

    if not update_data:
        raise HTTPException(status_code=400, detail="No fields to update")

    res = final_db_table("bug_reports").update(update_data) \
        .eq("id", report_id).eq("user_id", user_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Bug report not found")
    return _normalize_bug_report(res.data[0])
@router.delete("/my/{report_id}")
def delete_my_bug_report(
    report_id: str,
    user_id: str = Depends(get_current_user),
):
    """Delete own bug report (only if OPEN)."""
    validate_uuid(report_id, "report_id")
    check = final_db_table("bug_reports").select("status") \
        .eq("id", report_id).eq("user_id", user_id).execute()
    if not check.data:
        raise HTTPException(status_code=404, detail="Bug report not found")
    if check.data[0]["status"] != "OPEN":
        raise HTTPException(status_code=400, detail="Can only delete OPEN reports")

    final_db_table("bug_reports").delete() \
        .eq("id", report_id).eq("user_id", user_id).execute()
    return {"status": "deleted", "id": report_id}
# =============================================
# ADMIN ENDPOINTS
# =============================================

def _require_admin(user_id: str):
    role_res = batch2_table("user_roles").select("role") \
        .eq("user_id", user_id).eq("role", "admin").execute()
    if not role_res.data:
        raise HTTPException(status_code=403, detail="Admin role required")


@router.get("/admin/error-pages")
def admin_list_error_pages(user_id: str = Depends(get_current_user)):
    """Admin: list all app error pages."""
    _require_admin(user_id)
    try:
        res = final_db_table("error_pages") \
            .select("*") \
            .order("created_at", desc=True) \
            .execute()
        return {"data": res.data or []}
    except Exception as exc:
        logger.error("Failed to list error pages: %s", exc, exc_info=True)
        return {"data": []}


@router.post("/admin/error-pages", status_code=201)
def admin_create_error_page(
    body: ErrorPageCreate,
    user_id: str = Depends(get_current_user),
):
    """Admin: create an app error page."""
    _require_admin(user_id)
    try:
        data = {
            "title": body.title.strip() if body.title else None,
            "message": body.message.strip(),
            "image_url": body.image_url.strip(),
            "action_label": (body.action_label or "Retry").strip() or "Retry",
            "is_active": body.is_active,
            "created_by": user_id,
        }
        res = final_db_table("error_pages").insert(data).execute()
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to create error page")
        return res.data[0]
    except HTTPException:
        raise
    except Exception as exc:
        logger.error("Failed to create error page: %s", exc, exc_info=True)
        raise HTTPException(status_code=500, detail="Failed to create error page")


@router.put("/admin/error-pages/{page_id}")
def admin_update_error_page(
    page_id: str,
    body: ErrorPageUpdate,
    user_id: str = Depends(get_current_user),
):
    """Admin: update an app error page."""
    _require_admin(user_id)
    validate_uuid(page_id, "page_id")

    try:
        update_data = {}
        for field, value in body.model_dump(exclude_none=True).items():
            if isinstance(value, str):
                value = value.strip()
                if field in {"message", "image_url"} and not value:
                    raise HTTPException(status_code=400, detail=f"{field} cannot be empty")
                if field == "action_label" and not value:
                    value = "Retry"
            update_data[field] = value

        if not update_data:
            raise HTTPException(status_code=400, detail="No fields to update")

        update_data["updated_at"] = datetime.utcnow().isoformat()
        res = final_db_table("error_pages").update(update_data).eq("id", page_id).execute()
        if not res.data:
            raise HTTPException(status_code=404, detail="Error page not found")
        return res.data[0]
    except HTTPException:
        raise
    except Exception as exc:
        logger.error("Failed to update error page %s: %s", page_id, exc, exc_info=True)
        raise HTTPException(status_code=500, detail="Failed to update error page")


@router.delete("/admin/error-pages/{page_id}")
def admin_delete_error_page(
    page_id: str,
    user_id: str = Depends(get_current_user),
):
    """Admin: delete an app error page."""
    _require_admin(user_id)
    validate_uuid(page_id, "page_id")
    try:
        final_db_table("error_pages").delete().eq("id", page_id).execute()
        return {"status": "deleted", "id": page_id}
    except Exception as exc:
        logger.error("Failed to delete error page %s: %s", page_id, exc, exc_info=True)
        raise HTTPException(status_code=500, detail="Failed to delete error page")


@router.post("/admin/error-pages/upload-image")
async def admin_upload_error_page_image(
    file: UploadFile = File(...),
    user_id: str = Depends(get_current_user),
):
    """Admin: upload an image for app error pages."""
    _require_admin(user_id)
    try:
        url = await _upload_error_page_image(file)
        return {"url": url, "filename": file.filename}
    except HTTPException:
        raise
    except Exception as exc:
        logger.error("Failed to upload error page image: %s", exc, exc_info=True)
        raise HTTPException(status_code=500, detail="Image upload failed. Please try again.")


def _enrich_bug_reports_with_profiles(rows: list[dict]) -> list[dict]:
    if not rows:
        return rows

    user_ids = list({
        str(row.get("user_id"))
        for row in rows
        if row.get("user_id")
    })

    profile_map = {}

    if user_ids:
        try:
            result = (
                profile_table()
                .select("id, full_name, email, avatar_url")
                .in_("id", user_ids)
                .execute()
            )

            profile_map = {
                str(profile.get("id")): {
                    "full_name": profile.get("full_name"),
                    "email": profile.get("email"),
                    "avatar_url": profile.get("avatar_url"),
                }
                for profile in (result.data or [])
            }

        except Exception as exc:
            logger.warning(
                "Failed to enrich bug reports with profiles: %s",
                exc,
            )

    enriched = []

    for row in rows:
        item = _normalize_bug_report(row)
        item["profiles"] = profile_map.get(
            str(row.get("user_id"))
        )
        enriched.append(item)

    return enriched


@router.get("/admin/all")
def admin_get_all_reports(
    status: Optional[IssueStatus] = None,
    priority: Optional[IssuePriority] = None,
    category: Optional[IssueCategory] = None,
    page: int = Query(1, ge=1),
    limit: int = Query(30, ge=1, le=100),
    user_id: str = Depends(get_current_user),
):
    """Admin: Get all bug reports with filters."""
    _require_admin(user_id)
    start = (page - 1) * limit
    end = start + limit - 1

    query = final_db_table("bug_reports").select("*")
    count_q = final_db_table("bug_reports").select("id", count="exact")

    if status:
        query = query.eq("status", status.value)
        count_q = count_q.eq("status", status.value)
    if priority:
        query = query.eq("priority", priority.value)
        count_q = count_q.eq("priority", priority.value)
    if category:
        query = query.eq("category", category.value)
        count_q = count_q.eq("category", category.value)

    count_res = count_q.execute()
    total = count_res.count or 0

    res = query.order("created_at", desc=True).range(start, end).execute()
    rows = _enrich_bug_reports_with_profiles(res.data or [])
    return {"data": rows, "total": total, "page": page, "limit": limit}
@router.get("/admin/report/{report_id}")
def admin_get_report_detail(
    report_id: str,
    user_id: str = Depends(get_current_user),
):
    """Admin: Get any bug report detail with user info."""
    _require_admin(user_id)
    validate_uuid(report_id, "report_id")
    res = final_db_table("bug_reports") \
        .select("*") \
        .eq("id", report_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Bug report not found")
    rows = _enrich_bug_reports_with_profiles(res.data or [])
    return rows[0]
@router.put("/admin/report/{report_id}/status")
def admin_update_status(
    report_id: str,
    body: AdminStatusUpdate,
    user_id: str = Depends(get_current_user),
):
    """Admin: Update bug report status (OPEN, IN_PROGRESS, FIXED, NOT_FIXED, CLOSED, DUPLICATE)."""
    _require_admin(user_id)
    validate_uuid(report_id, "report_id")

    # Verify report exists
    check = final_db_table("bug_reports").select("id").eq("id", report_id).execute()
    if not check.data:
        raise HTTPException(status_code=404, detail="Bug report not found")

    update_data: dict = {"status": body.status.value}
    if body.admin_notes is not None:
        update_data["admin_notes"] = body.admin_notes.strip()
    if body.status in (IssueStatus.FIXED, IssueStatus.CLOSED):
        update_data["resolved_at"] = datetime.utcnow().isoformat()

    res = final_db_table("bug_reports").update(update_data) \
        .eq("id", report_id).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to update bug report status")
    return res.data[0]
@router.put("/admin/report/{report_id}/priority")
def admin_update_priority(
    report_id: str,
    priority: IssuePriority = Query(...),
    user_id: str = Depends(get_current_user),
):
    """Admin: Change bug report priority."""
    _require_admin(user_id)
    validate_uuid(report_id, "report_id")
    res = final_db_table("bug_reports").update({"priority": priority.value}) \
        .eq("id", report_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Bug report not found")
    return res.data[0]
@router.delete("/admin/report/{report_id}")
def admin_delete_report(
    report_id: str,
    user_id: str = Depends(get_current_user),
):
    """Admin: Delete any bug report."""
    _require_admin(user_id)
    validate_uuid(report_id, "report_id")
    final_db_table("bug_reports").delete().eq("id", report_id).execute()
    return {"status": "deleted", "id": report_id}
@router.get("/admin/stats/summary")
def admin_get_stats(user_id: str = Depends(get_current_user)):
    """Admin: Get bug report statistics."""
    _require_admin(user_id)
    total = final_db_table("bug_reports").select("id", count="exact").execute()
    open_count = final_db_table("bug_reports").select("id", count="exact").eq("status", "OPEN").execute()
    in_progress = final_db_table("bug_reports").select("id", count="exact").eq("status", "IN_PROGRESS").execute()
    fixed = final_db_table("bug_reports").select("id", count="exact").eq("status", "FIXED").execute()
    not_fixed = final_db_table("bug_reports").select("id", count="exact").eq("status", "NOT_FIXED").execute()
    closed = final_db_table("bug_reports").select("id", count="exact").eq("status", "CLOSED").execute()
    critical = final_db_table("bug_reports").select("id", count="exact").eq("priority", "CRITICAL").execute()

    return {
        "total": total.count or 0,
        "open": open_count.count or 0,
        "in_progress": in_progress.count or 0,
        "fixed": fixed.count or 0,
        "not_fixed": not_fixed.count or 0,
        "closed": closed.count or 0,
        "critical_priority": critical.count or 0,
    }
