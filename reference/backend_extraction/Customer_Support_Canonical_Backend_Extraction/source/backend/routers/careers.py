import logging
import uuid as uuid_mod
from typing import Any, Optional

from fastapi import (
    APIRouter,
    Depends,
    File,
    HTTPException,
    UploadFile,
)
from fastapi.responses import RedirectResponse
from pydantic import BaseModel, ConfigDict, Field

from auth_deps import get_current_user
from repositories.community_compat import final_db_table
from routers.admin import require_admin_role
from schemas import validate_uuid
from storage_service import put_object_bytes, presigned_get_url


logger = logging.getLogger("healthtribe.careers")

router = APIRouter()

CAREER_BUCKET = "careers"
MAX_CV_BYTES = 10 * 1024 * 1024

ALLOWED_CV_TYPES = {
    "application/pdf": "pdf",
    "application/msword": "doc",
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document": "docx",
}


class FlexibleBody(BaseModel):
    model_config = ConfigDict(extra="allow")


class JobApplicationCreate(FlexibleBody):
    job_posting_id: str
    applicant_name: str = Field(..., min_length=1, max_length=200)
    email: str = Field(..., min_length=3, max_length=320)
    contact_number: Optional[str] = None
    cv_url: Optional[str] = None


def _model_payload(body: BaseModel) -> dict[str, Any]:
    return body.model_dump(
        exclude_none=True,
        exclude_unset=True,
    )


# ============================================================
# Public Careers
# ============================================================

@router.get("/jobs")
def list_public_jobs():
    res = (
        final_db_table("job_postings")
        .select("*")
        .eq("is_published", True)
        .order("created_at", desc=True)
        .execute()
    )
    return res.data or []


@router.get("/jobs/{job_id}")
def get_public_job(job_id: str):
    validate_uuid(job_id, "job_id")

    res = (
        final_db_table("job_postings")
        .select("*")
        .eq("id", job_id)
        .eq("is_published", True)
        .limit(1)
        .execute()
    )

    if not res.data:
        raise HTTPException(
            status_code=404,
            detail="Job posting not found",
        )

    return res.data[0]


@router.post("/applications/cv", status_code=201)
async def upload_cv(
    file: UploadFile = File(...),
):
    """
    Upload applicant CV to private S3.

    This route is public because job applications do not require a
    HealthTribe account.
    """
    if not file.filename:
        raise HTTPException(
            status_code=400,
            detail="No CV provided",
        )

    content_type = (
        file.content_type or "application/octet-stream"
    ).split(";", 1)[0].lower()

    if content_type == "application/octet-stream":
        name = file.filename.lower()
        if name.endswith(".pdf"):
            content_type = "application/pdf"
        elif name.endswith(".docx"):
            content_type = (
                "application/vnd.openxmlformats-officedocument."
                "wordprocessingml.document"
            )
        elif name.endswith(".doc"):
            content_type = "application/msword"

    extension = ALLOWED_CV_TYPES.get(content_type)

    if not extension:
        raise HTTPException(
            status_code=400,
            detail="Only PDF, DOC, or DOCX CV files are allowed",
        )

    contents = await file.read()

    if not contents:
        raise HTTPException(
            status_code=400,
            detail="Empty CV file",
        )

    if len(contents) > MAX_CV_BYTES:
        raise HTTPException(
            status_code=400,
            detail="CV file too large (max 10MB)",
        )

    object_path = (
        "job-applications/"
        f"{uuid_mod.uuid4().hex}.{extension}"
    )

    try:
        put_object_bytes(
            CAREER_BUCKET,
            object_path,
            contents,
            content_type,
            private=True,
        )
    except Exception as exc:
        logger.exception("Career CV upload failed: %s", exc)
        raise HTTPException(
            status_code=500,
            detail="Failed to upload CV",
        )

    # Store the private object reference rather than exposing S3.
    return {
        "path": object_path,
        "file_url": object_path,
        "filename": file.filename,
    }


@router.post("/applications", status_code=201)
def submit_application(body: JobApplicationCreate):
    validate_uuid(
        body.job_posting_id,
        "job_posting_id",
    )

    job = (
        final_db_table("job_postings")
        .select("id")
        .eq("id", body.job_posting_id)
        .eq("is_published", True)
        .limit(1)
        .execute()
    )

    if not job.data:
        raise HTTPException(
            status_code=404,
            detail="Job posting not found",
        )

    payload = _model_payload(body)

    res = (
        final_db_table("job_applications")
        .insert(payload)
        .execute()
    )

    if not res.data:
        raise HTTPException(
            status_code=500,
            detail="Failed to submit application",
        )

    return res.data[0]


# ============================================================
# Admin Careers
# ============================================================

@router.get("/admin/jobs")
def admin_list_jobs(
    _admin: str = Depends(require_admin_role),
):
    res = (
        final_db_table("job_postings")
        .select("*")
        .order("created_at", desc=True)
        .execute()
    )
    return res.data or []


@router.post("/admin/jobs", status_code=201)
def admin_create_job(
    body: FlexibleBody,
    _admin: str = Depends(require_admin_role),
):
    payload = _model_payload(body)

    if not payload.get("title"):
        raise HTTPException(
            status_code=422,
            detail="title is required",
        )

    res = (
        final_db_table("job_postings")
        .insert(payload)
        .execute()
    )

    if not res.data:
        raise HTTPException(
            status_code=500,
            detail="Failed to create job posting",
        )

    return res.data[0]


@router.put("/admin/jobs/{job_id}")
@router.patch("/admin/jobs/{job_id}")
def admin_update_job(
    job_id: str,
    body: FlexibleBody,
    _admin: str = Depends(require_admin_role),
):
    validate_uuid(job_id, "job_id")

    payload = _model_payload(body)

    if not payload:
        raise HTTPException(
            status_code=400,
            detail="No fields to update",
        )

    res = (
        final_db_table("job_postings")
        .update(payload)
        .eq("id", job_id)
        .execute()
    )

    if not res.data:
        raise HTTPException(
            status_code=404,
            detail="Job posting not found",
        )

    return res.data[0]


@router.delete("/admin/jobs/{job_id}")
def admin_delete_job(
    job_id: str,
    _admin: str = Depends(require_admin_role),
):
    validate_uuid(job_id, "job_id")

    final_db_table("job_postings").delete().eq(
        "id",
        job_id,
    ).execute()

    return {
        "status": "deleted",
        "id": job_id,
    }


@router.get("/admin/applications")
def admin_list_applications(
    _admin: str = Depends(require_admin_role),
):
    res = (
        final_db_table("job_applications")
        .select("*")
        .order("created_at", desc=True)
        .execute()
    )
    return res.data or []


@router.get("/admin/applications/{application_id}")
def admin_get_application(
    application_id: str,
    _admin: str = Depends(require_admin_role),
):
    validate_uuid(application_id, "application_id")

    res = (
        final_db_table("job_applications")
        .select("*")
        .eq("id", application_id)
        .limit(1)
        .execute()
    )

    if not res.data:
        raise HTTPException(
            status_code=404,
            detail="Application not found",
        )

    return res.data[0]


@router.get("/admin/applications/{application_id}/cv")
def admin_get_application_cv(
    application_id: str,
    _admin: str = Depends(require_admin_role),
):
    validate_uuid(application_id, "application_id")

    res = (
        final_db_table("job_applications")
        .select("cv_url")
        .eq("id", application_id)
        .limit(1)
        .execute()
    )

    if not res.data:
        raise HTTPException(
            status_code=404,
            detail="Application not found",
        )

    object_path = str(res.data[0].get("cv_url") or "").strip()

    if not object_path:
        raise HTTPException(
            status_code=404,
            detail="CV not found",
        )

    try:
        signed_url = presigned_get_url(
            CAREER_BUCKET,
            object_path,
            private=True,
            expires_in=300,
        )
    except Exception as exc:
        logger.exception(
            "Career CV access failed for %s: %s",
            application_id,
            exc,
        )
        raise HTTPException(
            status_code=500,
            detail="Failed to access CV",
        )

    return RedirectResponse(
        url=signed_url,
        status_code=307,
    )


@router.patch("/admin/applications/{application_id}")
def admin_update_application(
    application_id: str,
    body: FlexibleBody,
    _admin: str = Depends(require_admin_role),
):
    validate_uuid(application_id, "application_id")

    payload = _model_payload(body)

    if not payload:
        raise HTTPException(
            status_code=400,
            detail="No fields to update",
        )

    res = (
        final_db_table("job_applications")
        .update(payload)
        .eq("id", application_id)
        .execute()
    )

    if not res.data:
        raise HTTPException(
            status_code=404,
            detail="Application not found",
        )

    return res.data[0]


@router.delete("/admin/applications/{application_id}")
def admin_delete_application(
    application_id: str,
    _admin: str = Depends(require_admin_role),
):
    validate_uuid(application_id, "application_id")

    final_db_table("job_applications").delete().eq(
        "id",
        application_id,
    ).execute()

    return {
        "status": "deleted",
        "id": application_id,
    }
