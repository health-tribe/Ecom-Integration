import logging

from fastapi import APIRouter, HTTPException, Depends, Query
from pydantic import BaseModel, field_validator
from typing import Optional
import re

from repositories.masterclasses import (
    get_published_masterclasses,
    get_masterclass_by_id,
    get_modules_for_masterclass,
    get_module_by_id,
    user_has_masterclass_access,
    get_user_masterclass_access,
    get_user_progress_for_masterclass,
    get_user_certificates,
    get_masterclass_progress_counts,
    get_user_progress_entry,
    create_user_progress,
    delete_user_progress_for_module,
)
from auth_deps import get_current_user

logger = logging.getLogger("healthtribe.masterclass")

router = APIRouter()

MASTERCLASS_ROUTER_VERSION = "masterclass-detail-query-v2"

UUID_PATTERN = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
    re.IGNORECASE,
)


def validate_uuid(value: str, field_name: str = "id") -> str:
    if not UUID_PATTERN.match(value):
        raise HTTPException(status_code=422, detail=f"Invalid UUID format for {field_name}: {value}")
    return value


# --- MODELS ---

class ProgressCreate(BaseModel):
    masterclass_id: str
    module_id: str

    @field_validator("masterclass_id", "module_id")
    @classmethod
    def ids_required(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("Field is required")
        if not UUID_PATTERN.match(v):
            raise ValueError(f"Invalid UUID format: {v}")
        return v


# =============================================
# PUBLIC ROUTES
# =============================================

@router.get("/list")
def list_masterclasses():
    """List published masterclasses."""
    return get_published_masterclasses()


@router.get("/debug-version")
def masterclass_debug_version():
    return {"version": MASTERCLASS_ROUTER_VERSION}


@router.get("/detail/{masterclass_id}")
def get_masterclass_detail(masterclass_id: str):
    """Masterclass detail with module list (titles only, no content)."""
    validate_uuid(masterclass_id, "masterclass_id")
    masterclass = get_masterclass_by_id(masterclass_id)
    if not masterclass:
        raise HTTPException(status_code=404, detail="Masterclass not found")

    # Fetch modules without hard-coding optional columns. Older deployments used
    # different ordering names, so normalize below instead of crashing the route.
    modules = get_modules_for_masterclass(masterclass_id)
    modules.sort(key=lambda item: item.get("order_index", item.get("sort_order", 0)) or 0)
    masterclass["modules"] = [
        {
            "id": item.get("id"),
            "title": item.get("title"),
            "order_index": item.get("order_index", item.get("sort_order", 0)),
            "is_bonus": item.get("is_bonus", False),
            "masterclass_id": item.get("masterclass_id"),
        }
        for item in modules
    ]
    return masterclass


# =============================================
# PROTECTED ROUTES
# =============================================

@router.get("/access")
def get_masterclass_access(user_id: str = Depends(get_current_user)):
    """Get masterclasses user has access to."""
    return get_user_masterclass_access(user_id)


@router.get("/module/{module_id}")
def get_module_content(module_id: str, user_id: str = Depends(get_current_user)):
    """Get full module content (requires access)."""
    validate_uuid(module_id, "module_id")
    # Fetch module to get masterclass_id
    module = get_module_by_id(module_id)
    if not module:
        raise HTTPException(status_code=404, detail="Module not found")

    masterclass_id = module.get("masterclass_id")

    # Check user has access to this masterclass
    if not user_has_masterclass_access(user_id, masterclass_id):
        raise HTTPException(status_code=403, detail="You do not have access to this masterclass")

    return module


@router.get("/progress/{masterclass_id}")
def get_progress(masterclass_id: str, user_id: str = Depends(get_current_user)):
    """Get user's progress records for a masterclass."""
    validate_uuid(masterclass_id, "masterclass_id")
    return get_user_progress_for_masterclass(user_id, masterclass_id)


@router.post("/progress", status_code=201)
def mark_module_complete(body: ProgressCreate, user_id: str = Depends(get_current_user)):
    """Mark a module as complete."""
    # Check access
    if not user_has_masterclass_access(user_id, body.masterclass_id):
        raise HTTPException(status_code=403, detail="You do not have access to this masterclass")

    # Check if already marked
    existing = get_user_progress_entry(
        user_id,
        body.masterclass_id,
        body.module_id,
    )

    if existing:
        from fastapi.responses import JSONResponse

        return JSONResponse(
            content=existing,
            status_code=200,
        )

    progress = create_user_progress(
        user_id,
        body.masterclass_id,
        body.module_id,
    )

    return progress


@router.delete("/progress/module/{module_id}")
def unmark_module_completion(module_id: str, user_id: str = Depends(get_current_user)):
    """Unmark module completion."""
    validate_uuid(module_id, "module_id")
    delete_user_progress_for_module(user_id, module_id)
    return {"success": True}


@router.get("/certificates")
def get_certificates(user_id: str = Depends(get_current_user)):
    """Get user's masterclass certificates."""
    return get_user_certificates(user_id)


@router.get("/progress-summary/{masterclass_id}")
def get_progress_summary(masterclass_id: str, user_id: str = Depends(get_current_user)):
    """Get completion percentage for a masterclass."""
    validate_uuid(masterclass_id, "masterclass_id")

    counts = get_masterclass_progress_counts(user_id, masterclass_id)

    total = counts["total"]

    if total == 0:
        return {"total": 0, "completed": 0, "percentage": 0}

    completed = counts["completed"]
    percentage = round((completed / total) * 100) if total > 0 else 0

    return {
        "total": total,
        "completed": completed,
        "percentage": percentage,
    }
