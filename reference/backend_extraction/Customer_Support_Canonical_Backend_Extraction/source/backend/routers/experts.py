from repositories.community_compat import final_db_table
from fastapi import APIRouter, HTTPException, Depends, Query, UploadFile, File
from fastapi.responses import RedirectResponse, StreamingResponse
from pydantic import BaseModel, Field, field_validator
from typing import Optional, List, Any, Dict
from datetime import datetime
from enum import Enum
import re
import logging
import time
import uuid as uuid_mod

from database import supabase, service_client
from auth_deps import get_current_user
from canonical_identity import get_linked_user_ids
from services.moderation_media import validate_media_signature
from storage_service import (
    expert_shared_document_api_url,
    extract_object_path,
    get_object_bytes,
    is_not_found,
    presigned_get_url,
    private_asset_api_url,
    put_object_bytes,
    storage_key,
)
from repositories.expert_categories import get_expert_categories
from repositories.vitals import list_shared_user_vitals
from repositories.documents import list_shared_documents
from repositories.profiles import profile_table
from repositories.buddy_sharing import buddy_sharing_table
from repositories.nutrition import nutrition_table
from repositories.community_compat import batch2_table

logger = logging.getLogger("healthtribe.experts")

router = APIRouter()

PRESCRIPTION_ATTACHMENT_BUCKET = (
    "prescription-attachments"
)
MAX_PRESCRIPTION_ATTACHMENT_BYTES = (
    10 * 1024 * 1024
)
PRESCRIPTION_ATTACHMENT_TYPES = {
    "application/pdf": "pdf",
    "image/jpeg": "jpg",
    "image/png": "png",
    "image/webp": "webp",
}


UUID_PATTERN = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
    re.IGNORECASE,
)


def validate_uuid(value: str, field_name: str = "id") -> str:
    if not UUID_PATTERN.match(value):
        raise HTTPException(status_code=422, detail=f"Invalid UUID format for {field_name}: {value}")
    return value


def require_expert_role(user_id: str) -> str:
    """Verify user holds the 'expert' role. Returns expert_profile id."""
    try:
        role_res = batch2_table("user_roles").select("role") \
            .eq("user_id", user_id).eq("role", "expert").execute()
        if not role_res.data:
            raise HTTPException(status_code=403, detail="Expert role required")

        # expert_profiles.id == auth.users.id (see create-expert-account edge function)
        ep_res = final_db_table("expert_profiles").select("id") \
            .eq("id", user_id).execute()
        if not ep_res.data:
            raise HTTPException(status_code=404, detail="Expert profile not found")
        return str(ep_res.data[0]["id"])
    except HTTPException:
        raise
    except Exception as e:
        logger.error("require_expert_role failed for %s: %s", user_id, e)
        raise HTTPException(status_code=403, detail="Could not verify expert role")


# --- MODELS ---

class AppointmentStatus(str, Enum):
    PENDING = "pending"
    CONFIRMED = "confirmed"
    COMPLETED = "completed"
    CANCELLED = "cancelled"
    REJECTED = "rejected"


class BookAppointmentRequest(BaseModel):
    expert_id: str
    scheduled_at: str
    duration_minutes: int = 30
    notes: Optional[str] = None

    @field_validator("expert_id")
    @classmethod
    def expert_id_valid(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("expert_id is required")
        if not UUID_PATTERN.match(v):
            raise ValueError(f"Invalid UUID format for expert_id: {v}")
        return v

    @field_validator("scheduled_at")
    @classmethod
    def scheduled_at_valid(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("scheduled_at is required")
        return v

    @field_validator("duration_minutes")
    @classmethod
    def duration_valid(cls, v: int) -> int:
        if v not in [15, 30, 45, 60]:
            raise ValueError("duration_minutes must be 15, 30, 45, or 60")
        return v


class ExpertProfileUpdate(BaseModel):
    bio: Optional[str] = None
    specializations: Optional[List[str]] = None
    certifications: Optional[List[str]] = None
    medical_titles: Optional[List[str]] = None
    registration_number: Optional[str] = None


class AvailabilitySlotCreate(BaseModel):
    day_of_week: Optional[int] = None
    start_time: Optional[str] = None
    end_time: Optional[str] = None
    specific_date: Optional[str] = None
    is_recurring: bool = True
    is_blocked: bool = False


class ExpertAppointmentUpdate(BaseModel):
    status: Optional[AppointmentStatus] = None
    meeting_link: Optional[str] = None


class PrescriptionSection(BaseModel):
    content: Optional[str] = None
    shared: bool = True


class PrescriptionItem(BaseModel):
    name: str
    dosage: Optional[str] = None
    shared: bool = True


class ExpertRemarksCreate(BaseModel):
    appointment_id: str
    remarks: Optional[str] = None
    sections: Optional[Dict[str, Any]] = None
    prescriptions: Optional[List[Dict[str, Any]]] = None
    shared_with_user: bool = True
    attachment_url: Optional[str] = None
    attachment_name: Optional[str] = None
    attachment_mime: Optional[str] = None

    @field_validator("appointment_id")
    @classmethod
    def appointment_id_valid(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("appointment_id is required")
        if not UUID_PATTERN.match(v):
            raise ValueError(f"Invalid UUID format for appointment_id: {v}")
        return v


# =============================================
# PUBLIC ROUTES
# =============================================

_categories_cache = {"data": None, "expires_at": 0}
_CATEGORIES_TTL = 600  # 10 minutes

@router.get("/categories")
def get_categories():
    """Get all expert categories."""
    now = time.time()
    if _categories_cache["data"] is not None and now < _categories_cache["expires_at"]:
        return _categories_cache["data"]
    result = get_expert_categories()
    _categories_cache["data"] = result
    _categories_cache["expires_at"] = now + _CATEGORIES_TTL
    return result

def _expert_category_for_row(row):
    """Resolve expert category without PostgREST relationship syntax."""
    category_id = row.get("category_id")
    if not category_id:
        return {}

    try:
        for category in (get_categories() or []):
            if str(category.get("id")) == str(category_id):
                return category
    except Exception as exc:
        logger.warning("Failed to resolve expert category: %s", exc)

    return {}


@router.get("/list")
def list_experts(
    category_id: Optional[str] = None,
    search: Optional[str] = None,
):
    """Browse experts with optional category and search filters."""
    query = final_db_table("expert_profiles") \
        .select("*")

    if category_id and category_id != "all":
        query = query.eq("category_id", category_id)

    res = query.execute()
    experts = []

    # Batch fetch profiles for all experts
    expert_ids = [str(r.get("id")) for r in (res.data or [])]
    profile_map = {}
    if expert_ids:
        try:
            profiles = profile_table().select("id, full_name, avatar_url") \
                .in_("id", expert_ids).execute()
            for p in (profiles.data or []):
                profile_map[str(p["id"])] = p
        except Exception as e:
            logger.warning("Failed to fetch expert profiles: %s", e)

    for row in (res.data or []):
        profile = profile_map.get(str(row.get("id")), {})
        category = _expert_category_for_row(row)

        expert = {
            "id": str(row.get("id")),
            "full_name": profile.get("full_name"),
            "avatar_url": profile.get("avatar_url"),
            "bio": row.get("bio"),
            "specializations": row.get("specializations") or [],
            "certifications": row.get("certifications") or [],
            "category_id": row.get("category_id"),
            "category_name": category.get("name"),
            "category_icon": category.get("icon"),
        }

        # Apply search filter in-app (name, category, specialization)
        if search:
            search_lower = search.lower()
            name_match = search_lower in (expert["full_name"] or "").lower()
            cat_match = search_lower in (expert["category_name"] or "").lower()
            spec_match = any(
                search_lower in s.lower()
                for s in expert["specializations"]
            )
            if not (name_match or cat_match or spec_match):
                continue

        experts.append(expert)

    return experts

@router.get("/detail/{expert_id}")
def get_expert_detail(expert_id: str):
    """Get expert profile with availability."""
    validate_uuid(expert_id, "expert_id")
    res = final_db_table("expert_profiles") \
        .select("*") \
        .eq("id", expert_id).execute()

    if not res.data:
        raise HTTPException(status_code=404, detail="Expert not found")

    row = res.data[0]
    category = _expert_category_for_row(row)

    # Fetch profile info
    profile = {}
    try:
        p_res = profile_table().select("full_name, avatar_url, email") \
            .eq("id", expert_id).execute()
        if p_res.data:
            profile = p_res.data[0]
    except Exception as e:
        logger.warning("Failed to fetch expert profile: %s", e)

    # Fetch availability
    avail_res = final_db_table("expert_availability") \
        .select("*").eq("expert_id", expert_id).execute()

    return {
        "id": str(row.get("id")),
        "user_id": row.get("user_id"),
        "full_name": profile.get("full_name"),
        "avatar_url": profile.get("avatar_url"),
        "email": profile.get("email"),
        "bio": row.get("bio"),
        "specializations": row.get("specializations") or [],
        "certifications": row.get("certifications") or [],
        "category_id": row.get("category_id"),
        "category_name": category.get("name"),
        "category_icon": category.get("icon"),
        "availability": avail_res.data or [],
    }

@router.get("/availability/{expert_id}")
def get_expert_availability(expert_id: str):
    """Get expert time slots."""
    validate_uuid(expert_id, "expert_id")
    res = final_db_table("expert_availability") \
        .select("*").eq("expert_id", expert_id).execute()
    return res.data or []
# =============================================
# USER ROUTES (Authenticated)
# =============================================

@router.post("/book", status_code=201)
def book_appointment(body: BookAppointmentRequest, user_id: str = Depends(get_current_user)):
    """Book an appointment with an expert."""
    # Verify expert exists
    expert_check = final_db_table("expert_profiles") \
        .select("id").eq("id", body.expert_id).execute()
    if not expert_check.data:
        raise HTTPException(status_code=404, detail="Expert not found")

    # Validate scheduled_at is in the future
    try:
        scheduled_dt = datetime.fromisoformat(body.scheduled_at.replace("Z", "+00:00"))
        if scheduled_dt < datetime.now(scheduled_dt.tzinfo):
            raise HTTPException(status_code=400, detail="scheduled_at must be a future datetime")
    except ValueError:
        raise HTTPException(status_code=400, detail="Invalid datetime format for scheduled_at. Use ISO 8601")

    data = {
        "user_id": user_id,
        "expert_id": body.expert_id,
        "scheduled_at": body.scheduled_at,
        "duration_minutes": body.duration_minutes,
        "notes": body.notes,
        "status": "pending",
    }
    res = final_db_table("appointments").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to book appointment")
    return res.data[0]

@router.get("/appointments")
def get_user_appointments(
    status: Optional[str] = None,
    user_id: str = Depends(get_current_user),
):
    """List user's appointments, enriched with expert profile info."""
    query = final_db_table("appointments").select("*").eq("user_id", user_id)
    if status:
        query = query.eq("status", status)
    query = query.order("scheduled_at", desc=True)
    res = query.execute()
    appts = res.data or []
    if not appts:
        return []

    expert_ids = list({a["expert_id"] for a in appts if a.get("expert_id")})
    profile_map: Dict[str, Any] = {}
    if expert_ids:
        try:
            profiles = profile_table() \
                .select("id, full_name, avatar_url") \
                .in_("id", expert_ids).execute()
            for p in (profiles.data or []):
                profile_map[str(p["id"])] = p
        except Exception as e:
            logger.warning("Failed to fetch expert profiles for appointments: %s", e)

    return [
        {
            **a,
            "expert_name": profile_map.get(str(a.get("expert_id")), {}).get("full_name") or "Expert",
            "expert_avatar": profile_map.get(str(a.get("expert_id")), {}).get("avatar_url"),
        }
        for a in appts
    ]
@router.put("/appointments/{appointment_id}/cancel")
def cancel_appointment(appointment_id: str, user_id: str = Depends(get_current_user)):
    """Cancel an appointment."""
    validate_uuid(appointment_id, "appointment_id")
    check = final_db_table("appointments") \
        .select("user_id, status").eq("id", appointment_id).execute()
    if not check.data:
        raise HTTPException(status_code=404, detail="Appointment not found")
    if str(check.data[0].get("user_id")) != user_id:
        raise HTTPException(status_code=403, detail="Not authorized")
    if check.data[0].get("status") in ["completed", "cancelled"]:
        raise HTTPException(status_code=400, detail="Appointment already completed or cancelled")

    res = final_db_table("appointments") \
        .update({"status": "cancelled"}).eq("id", appointment_id).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to cancel appointment")
    return res.data[0]

@router.get("/remarks/{appointment_id}")
def get_appointment_remarks(appointment_id: str, user_id: str = Depends(get_current_user)):
    """View remarks/prescriptions for an appointment, enriched with expert profile."""
    validate_uuid(appointment_id, "appointment_id")
    appt_check = final_db_table("appointments") \
        .select("user_id, expert_id").eq("id", appointment_id).execute()
    if not appt_check.data:
        raise HTTPException(status_code=404, detail="Appointment not found")

    appt = appt_check.data[0]
    # Both the appointment's user and expert may legitimately read remarks
    if str(appt.get("user_id")) != user_id and str(appt.get("expert_id")) != user_id:
        raise HTTPException(status_code=403, detail="Not authorized")

    # Resolve patient profile for the prescription header (name / DOB / gender).
    patient_profile: Dict[str, Any] = {}
    try:
        pp_res = profile_table() \
            .select("id, full_name, date_of_birth, gender") \
            .eq("id", appt.get("user_id")).execute()
        if pp_res.data:
            patient_profile = pp_res.data[0]
    except Exception as e:
        logger.warning("Failed to fetch patient profile for remarks: %s", e)

    res = final_db_table("appointment_remarks") \
        .select("*").eq("appointment_id", appointment_id).execute()
    rows = res.data or []
    if not rows:
        return []

    expert_ids = list({r.get("expert_id") for r in rows if r.get("expert_id")})
    profile_map: Dict[str, Any] = {}
    expert_profile_map: Dict[str, Any] = {}
    if expert_ids:
        try:
            profiles = profile_table() \
                .select("id, full_name, avatar_url") \
                .in_("id", expert_ids).execute()
            for p in (profiles.data or []):
                profile_map[str(p["id"])] = p
        except Exception as e:
            logger.warning("Failed to fetch expert profiles for remarks: %s", e)
        try:
            ep_res = final_db_table("expert_profiles") \
                .select("id, certifications, medical_titles, registration_number") \
                .in_("id", expert_ids).execute()
            for ep in (ep_res.data or []):
                expert_profile_map[str(ep["id"])] = ep
        except Exception as e:
            logger.warning("Failed to fetch expert credentials for remarks: %s", e)

    def _arr(v):
        return v if isinstance(v, list) else []

    enriched = []
    for r in rows:
        eid = str(r.get("expert_id"))
        prof = profile_map.get(eid, {})
        ep = expert_profile_map.get(eid, {})

        row_sections = (
            r.get("sections")
            if isinstance(
                r.get("sections"),
                dict,
            )
            else {}
        )

        attachment = (
            row_sections.get("_attachment")
            if isinstance(
                row_sections.get("_attachment"),
                dict,
            )
            else {}
        )

        raw_attachment_url = (
            r.get("attachment_url")
            or attachment.get("url")
        )

        normalized_attachment_url = None

        if raw_attachment_url:
            attachment_path = (
                extract_object_path(
                    str(raw_attachment_url),
                    PRESCRIPTION_ATTACHMENT_BUCKET,
                )
            )

            if attachment_path:
                normalized_attachment_url = (
                    private_asset_api_url(
                        PRESCRIPTION_ATTACHMENT_BUCKET,
                        attachment_path,
                    )
                )

        enriched.append({
            **r,
            "expert_name": prof.get("full_name") or "Expert",
            "expert_avatar": prof.get("avatar_url"),
            "expert_certifications": _arr(ep.get("certifications")),
            "expert_medical_titles": _arr(ep.get("medical_titles")),
            "expert_registration_number": ep.get("registration_number"),
            "patient_full_name": patient_profile.get("full_name"),
            "patient_date_of_birth": patient_profile.get("date_of_birth"),
            "patient_gender": patient_profile.get("gender"),
            "attachment_url": normalized_attachment_url,
            "attachment_name": (
                r.get("attachment_name")
                or attachment.get("name")
            ),
            "attachment_mime": (
                r.get("attachment_mime")
                or attachment.get("mime")
            ),
        })
    return enriched

@router.get("/my-experts")
def get_my_experts(user_id: str = Depends(get_current_user)):
    """List experts assigned to user via programs and appointments."""
    expert_ids = set()

    # 1. From paid program enrollments → program_expert_mappings
    enrollments = final_db_table("program_enrollments") \
        .select("program_id").eq("user_id", user_id).eq("is_paid", True).execute()
    if enrollments.data:
        program_ids = [e["program_id"] for e in enrollments.data]
        mappings = final_db_table("program_expert_mappings") \
            .select("expert_id").in_("program_id", program_ids).execute()
        if mappings.data:
            for m in mappings.data:
                expert_ids.add(m["expert_id"])

    # 2. From appointment history
    appts = final_db_table("appointments") \
        .select("expert_id").eq("user_id", user_id).execute()
    if appts.data:
        for a in appts.data:
            expert_ids.add(a["expert_id"])

    if not expert_ids:
        return []

    # 3. Fetch expert profiles
    res = final_db_table("expert_profiles") \
        .select("*") \
        .in_("id", list(expert_ids)).execute()

    # Batch fetch profile names
    profile_map = {}
    try:
        profiles = profile_table().select("id, full_name, avatar_url") \
            .in_("id", list(expert_ids)).execute()
        for p in (profiles.data or []):
            profile_map[str(p["id"])] = p
    except Exception as e:
        logger.warning("Failed to fetch expert profiles for search results: %s", e)

    experts = []
    for row in (res.data or []):
        profile = profile_map.get(str(row.get("id")), {})
        category = _expert_category_for_row(row)
        experts.append({
            "id": str(row.get("id")),
            "full_name": profile.get("full_name"),
            "avatar_url": profile.get("avatar_url"),
            "bio": row.get("bio"),
            "specializations": row.get("specializations") or [],
            "category_name": category.get("name"),
            "category_icon": category.get("icon"),
        })

    return experts

# =============================================
# EXPERT-ROLE ROUTES (prefix: /expert/)
# =============================================

@router.get("/expert/profile")
def get_expert_own_profile(user_id: str = Depends(get_current_user)):
    """Get expert's own profile."""
    expert_id = require_expert_role(user_id)
    res = final_db_table("expert_profiles") \
        .select("*") \
        .eq("id", expert_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Expert profile not found")

    row = res.data[0]
    category = _expert_category_for_row(row)
    profile = {}
    try:
        p_res = profile_table().select("full_name, avatar_url, email") \
            .eq("id", expert_id).execute()
        if p_res.data:
            profile = p_res.data[0]
    except Exception as e:
        logger.warning("Failed to fetch expert profile for appointment: %s", e)
    return {
        "id": str(row.get("id")),
        "user_id": row.get("user_id"),
        "full_name": profile.get("full_name"),
        "avatar_url": profile.get("avatar_url"),
        "email": profile.get("email"),
        "bio": row.get("bio"),
        "specializations": row.get("specializations") or [],
        "certifications": row.get("certifications") or [],
        "medical_titles": row.get("medical_titles") or [],
        "registration_number": row.get("registration_number"),
        "category_id": row.get("category_id"),
        "category_name": category.get("name"),
    }

@router.put("/expert/profile")
def update_expert_profile(body: ExpertProfileUpdate, user_id: str = Depends(get_current_user)):
    """Update expert bio, specializations, certifications."""
    expert_id = require_expert_role(user_id)

    data = {}
    if body.bio is not None:
        data["bio"] = body.bio
    if body.specializations is not None:
        data["specializations"] = body.specializations
    if body.certifications is not None:
        data["certifications"] = body.certifications
    if body.medical_titles is not None:
        data["medical_titles"] = body.medical_titles
    if body.registration_number is not None:
        # Empty string clears it; otherwise store the trimmed value.
        data["registration_number"] = body.registration_number.strip() or None

    if not data:
        raise HTTPException(status_code=400, detail="No fields to update")

    res = final_db_table("expert_profiles") \
        .update(data).eq("id", expert_id).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to update expert profile")
    return res.data[0]

@router.get("/expert/availability")
def get_expert_own_availability(user_id: str = Depends(get_current_user)):
    """Get expert's own availability slots."""
    expert_id = require_expert_role(user_id)
    res = final_db_table("expert_availability") \
        .select("*").eq("expert_id", expert_id).execute()
    return res.data or []
@router.post("/expert/availability", status_code=201)
def add_expert_availability(body: AvailabilitySlotCreate, user_id: str = Depends(get_current_user)):
    """Add an availability slot."""
    expert_id = require_expert_role(user_id)

    data: Dict[str, Any] = {
        "expert_id": expert_id,
        "is_recurring": body.is_recurring,
        "is_blocked": body.is_blocked,
    }
    if body.day_of_week is not None:
        data["day_of_week"] = body.day_of_week
    if body.start_time is not None:
        data["start_time"] = body.start_time
    if body.end_time is not None:
        data["end_time"] = body.end_time
    if body.specific_date is not None:
        data["specific_date"] = body.specific_date

    res = final_db_table("expert_availability").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to add availability slot")
    return res.data[0]

@router.delete("/expert/availability/{slot_id}")
def delete_expert_availability(slot_id: str, user_id: str = Depends(get_current_user)):
    """Remove an availability slot."""
    validate_uuid(slot_id, "slot_id")
    expert_id = require_expert_role(user_id)

    check = final_db_table("expert_availability") \
        .select("expert_id").eq("id", slot_id).execute()
    if not check.data:
        raise HTTPException(status_code=404, detail="Availability slot not found")
    if str(check.data[0].get("expert_id")) != expert_id:
        raise HTTPException(status_code=403, detail="Not authorized")

    del_res = final_db_table("expert_availability").delete().eq("id", slot_id).execute()
    if not del_res.data:
        raise HTTPException(status_code=500, detail="Failed to delete availability slot")
    return {"success": True}

@router.get("/expert/appointments")
def get_expert_appointments(
    status: Optional[str] = None,
    user_id: str = Depends(get_current_user),
):
    """Get expert's appointments, enriched with user profile info."""
    expert_id = require_expert_role(user_id)
    query = final_db_table("appointments").select("*").eq("expert_id", expert_id)
    if status:
        query = query.eq("status", status)
    query = query.order("scheduled_at", desc=True)
    res = query.execute()
    appts = res.data or []
    if not appts:
        return []

    user_ids = list({a["user_id"] for a in appts if a.get("user_id")})
    profile_map: Dict[str, Any] = {}
    if user_ids:
        try:
            profiles = profile_table() \
                .select("id, full_name, avatar_url") \
                .in_("id", user_ids).execute()
            for p in (profiles.data or []):
                profile_map[str(p["id"])] = p
        except Exception as e:
            logger.warning("Failed to fetch user profiles for expert appointments: %s", e)

    return [
        {
            **a,
            "user_name": profile_map.get(str(a.get("user_id")), {}).get("full_name") or "User",
            "user_avatar": profile_map.get(str(a.get("user_id")), {}).get("avatar_url"),
        }
        for a in appts
    ]
@router.put("/expert/appointments/{appointment_id}")
def update_expert_appointment(
    appointment_id: str,
    body: ExpertAppointmentUpdate,
    user_id: str = Depends(get_current_user),
):
    """Update appointment status or meeting link."""
    validate_uuid(appointment_id, "appointment_id")
    expert_id = require_expert_role(user_id)

    check = final_db_table("appointments") \
        .select("expert_id").eq("id", appointment_id).execute()
    if not check.data:
        raise HTTPException(status_code=404, detail="Appointment not found")
    if str(check.data[0].get("expert_id")) != expert_id:
        raise HTTPException(status_code=403, detail="Not authorized")

    data = {}
    if body.status is not None:
        data["status"] = body.status.value
    if body.meeting_link is not None:
        data["meeting_link"] = body.meeting_link

    if not data:
        raise HTTPException(status_code=400, detail="No fields to update")

    res = final_db_table("appointments") \
        .update(data).eq("id", appointment_id).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to update appointment")
    return res.data[0]

@router.post(
    "/expert/remarks/attachment",
    status_code=201,
)
async def upload_expert_remark_attachment(
    appointment_id: str,
    file: UploadFile = File(...),
    user_id: str = Depends(get_current_user),
):
    expert_id = require_expert_role(user_id)
    validate_uuid(
        appointment_id,
        "appointment_id",
    )

    appointment = (
        final_db_table("appointments")
        .select("id, expert_id, user_id")
        .eq("id", appointment_id)
        .limit(1)
        .execute()
    )

    if not appointment.data:
        raise HTTPException(
            status_code=404,
            detail="Appointment not found",
        )

    row = appointment.data[0]

    if str(row.get("expert_id")) != expert_id:
        raise HTTPException(
            status_code=403,
            detail=(
                "Not authorized to upload "
                "an attachment for this appointment"
            ),
        )

    content_type = (
        file.content_type
        or "application/octet-stream"
    ).lower()

    if content_type == "image/jpg":
        content_type = "image/jpeg"

    extension = (
        PRESCRIPTION_ATTACHMENT_TYPES.get(
            content_type
        )
    )

    if not extension:
        raise HTTPException(
            status_code=400,
            detail=(
                "Only PDF, JPEG, PNG, or WebP "
                "attachments are allowed"
            ),
        )

    contents = await file.read()

    if not contents:
        raise HTTPException(
            status_code=400,
            detail="Attachment is empty",
        )

    if (
        len(contents)
        > MAX_PRESCRIPTION_ATTACHMENT_BYTES
    ):
        raise HTTPException(
            status_code=413,
            detail=(
                "Attachment must be 10 MB "
                "or smaller"
            ),
        )

    if content_type == "application/pdf":
        if not contents.lstrip().startswith(b"%PDF-"):
            raise HTTPException(
                status_code=400,
                detail="Invalid PDF attachment signature",
            )
    else:
        is_valid, sig_error = validate_media_signature(contents, content_type)
        if not is_valid:
            raise HTTPException(
                status_code=400,
                detail=sig_error or "Invalid attachment file signature",
            )

    object_path = (
        f"{expert_id}/"
        f"{appointment_id}/"
        f"{uuid_mod.uuid4().hex}."
        f"{extension}"
    )

    try:
        put_object_bytes(
            PRESCRIPTION_ATTACHMENT_BUCKET,
            object_path,
            contents,
            content_type,
            private=True,
        )
    except Exception as exc:
        logger.error(
            "Prescription attachment upload "
            "failed for %s: %s",
            appointment_id,
            exc,
        )
        raise HTTPException(
            status_code=500,
            detail="Attachment upload failed",
        )

    return {
        "url": private_asset_api_url(
            PRESCRIPTION_ATTACHMENT_BUCKET,
            object_path,
        ),
        "object_path": object_path,
        "name": file.filename,
        "mime": content_type,
    }


@router.get(
    "/remarks/attachment/file/{object_path:path}"
)
def get_remark_attachment(
    object_path: str,
    user_id: str = Depends(get_current_user),
):
    normalized = object_path.strip("/")

    parts = normalized.split("/", 2)

    if len(parts) != 3:
        raise HTTPException(
            status_code=404,
            detail="Attachment not found",
        )

    stored_expert_id = parts[0]
    appointment_id = parts[1]

    validate_uuid(
        stored_expert_id,
        "expert_id",
    )
    validate_uuid(
        appointment_id,
        "appointment_id",
    )

    appointment = (
        final_db_table("appointments")
        .select("user_id, expert_id")
        .eq("id", appointment_id)
        .limit(1)
        .execute()
    )

    if not appointment.data:
        raise HTTPException(
            status_code=404,
            detail="Appointment not found",
        )

    row = appointment.data[0]

    appointment_expert_id = str(
        row.get("expert_id") or ""
    )

    appointment_user_id = str(
        row.get("user_id") or ""
    )

    if (
        stored_expert_id
        != appointment_expert_id
    ):
        raise HTTPException(
            status_code=403,
            detail="Not authorized",
        )

    if "\\" in object_path or ".." in object_path.split("/"):
        raise HTTPException(
            status_code=403,
            detail="Not authorized",
        )

    linked_caller_ids = {
        str(uid) for uid in get_linked_user_ids(user_id)
    }
    if not (
        linked_caller_ids
        & {appointment_expert_id, appointment_user_id}
    ):
        raise HTTPException(
            status_code=403,
            detail="Not authorized",
        )

    try:
        file_bytes = get_object_bytes(
            PRESCRIPTION_ATTACHMENT_BUCKET,
            normalized,
            private=True,
            max_bytes=MAX_PRESCRIPTION_ATTACHMENT_BYTES,
        )
    except Exception as exc:
        if is_not_found(exc):
            raise HTTPException(
                status_code=404,
                detail="Attachment not found",
            )

        if isinstance(exc, ValueError):
            raise HTTPException(
                status_code=413,
                detail="Attachment is too large to preview",
            )

        logger.error(
            "Prescription attachment read "
            "failed for %s: %s",
            normalized,
            exc,
        )

        raise HTTPException(
            status_code=500,
            detail="Failed to access attachment",
        )

    lower_path = normalized.lower()

    if lower_path.endswith(".png"):
        media_type = "image/png"
    elif lower_path.endswith(".jpg") or lower_path.endswith(".jpeg"):
        media_type = "image/jpeg"
    elif lower_path.endswith(".webp"):
        media_type = "image/webp"
    else:
        media_type = "application/pdf"

    filename = normalized.rsplit("/", 1)[-1].replace('"', "")

    return StreamingResponse(
        iter([file_bytes]),
        media_type=media_type,
        headers={
            "Content-Disposition": f'inline; filename="{filename}"',
            "Cache-Control": "private, no-store",
        },
    )



@router.post("/expert/remarks", status_code=201)
def create_expert_remarks(body: ExpertRemarksCreate, user_id: str = Depends(get_current_user)):
    """Add/update appointment remarks."""
    expert_id = require_expert_role(user_id)

    # Verify this appointment belongs to this expert
    appt_check = final_db_table("appointments") \
        .select("expert_id").eq("id", body.appointment_id).execute()
    if not appt_check.data:
        raise HTTPException(status_code=404, detail="Appointment not found")
    if str(appt_check.data[0].get("expert_id")) != expert_id:
        raise HTTPException(status_code=403, detail="Not authorized to add remarks for this appointment")

    data = {
        "appointment_id": body.appointment_id,
        "expert_id": expert_id,
        "shared_with_user": body.shared_with_user,
    }
    if body.remarks is not None:
        data["remarks"] = body.remarks
    attachment_fields = {
        "attachment_url",
        "attachment_name",
        "attachment_mime",
    }

    sections_data = dict(
        body.sections or {}
    )

    if (
        attachment_fields
        & body.model_fields_set
    ):
        if body.attachment_url:
            object_path = extract_object_path(
                body.attachment_url,
                PRESCRIPTION_ATTACHMENT_BUCKET,
            )

            expected_prefix = (
                f"{expert_id}/"
                f"{body.appointment_id}/"
            )

            if (
                not object_path
                or not object_path.startswith(
                    expected_prefix
                )
            ):
                raise HTTPException(
                    status_code=422,
                    detail=(
                        "Invalid prescription "
                        "attachment reference"
                    ),
                )

            sections_data["_attachment"] = {
                "url": storage_key(
                    PRESCRIPTION_ATTACHMENT_BUCKET,
                    object_path,
                ),
                "name": (
                    body.attachment_name
                    or None
                ),
                "mime": (
                    body.attachment_mime
                    or None
                ),
            }
        else:
            sections_data.pop(
                "_attachment",
                None,
            )

    if (
        body.sections is not None
        or (
            attachment_fields
            & body.model_fields_set
        )
    ):
        data["sections"] = sections_data

    if body.prescriptions is not None:
        data["prescriptions"] = body.prescriptions

    # Upsert — update if remarks already exist for this appointment
    res = final_db_table("appointment_remarks") \
        .upsert(data, on_conflict="appointment_id,expert_id").execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to save remarks")
    saved = res.data[0]
    saved_sections = saved.get("sections")
    if isinstance(saved_sections, dict) and isinstance(saved_sections.get("_attachment"), dict):
        att_ref = saved_sections["_attachment"].get("url")
        att_path = extract_object_path(str(att_ref or ""), PRESCRIPTION_ATTACHMENT_BUCKET)
        if att_path:
            saved_sections["_attachment"]["url"] = private_asset_api_url(
                PRESCRIPTION_ATTACHMENT_BUCKET,
                att_path,
            )
    return saved

@router.get("/expert/clients")
def get_expert_clients(user_id: str = Depends(get_current_user)):
    """List expert's clients (users with appointments)."""
    expert_id = require_expert_role(user_id)

    appts = final_db_table("appointments") \
        .select("user_id").eq("expert_id", expert_id).execute()
    if not appts.data:
        return []

    user_ids = list(set(a["user_id"] for a in appts.data))
    profiles = profile_table() \
        .select("id, full_name, avatar_url, email") \
        .in_("id", user_ids).execute()
    return profiles.data or []

@router.get("/expert/data-permissions")
def get_expert_data_permissions(user_id: str = Depends(get_current_user)):
    """Get expert's data access permissions (vital + document sharing)."""
    expert_id = require_expert_role(user_id)

    vital_sharing = final_db_table("vital_sharing") \
        .select("*").eq("expert_id", expert_id).eq("is_shared", True).execute()
    doc_sharing = buddy_sharing_table("document_sharing") \
        .select("*").eq("expert_id", expert_id).is_("revoked_at", "null").execute()

    return {
        "vital_sharing": vital_sharing.data or [],
        "document_sharing": doc_sharing.data or [],
    }

@router.get("/expert/shared-vitals/{target_user_id}")
def get_expert_shared_vitals(target_user_id: str, user_id: str = Depends(get_current_user)):
    """View user's shared vitals (only shared metric types)."""
    validate_uuid(target_user_id, "target_user_id")
    expert_id = require_expert_role(user_id)

    # Get shared metric types
    sharing = final_db_table("vital_sharing") \
        .select("metric_type") \
        .eq("expert_id", expert_id) \
        .eq("user_id", target_user_id) \
        .eq("is_shared", True) \
        .execute()

    if not sharing.data:
        return []

    shared_types = [s["metric_type"] for s in sharing.data]

    # Fetch vitals for shared types only
    return list_shared_user_vitals(
        user_id=target_user_id,
        metric_types=shared_types,
        limit=100,
    )

@router.get("/expert/shared-documents/{target_user_id}")
def get_expert_shared_documents(target_user_id: str, user_id: str = Depends(get_current_user)):
    """View user's shared documents."""
    validate_uuid(target_user_id, "target_user_id")
    expert_id = require_expert_role(user_id)

    # Get shared document IDs
    sharing = buddy_sharing_table("document_sharing") \
        .select("document_id") \
        .eq("expert_id", expert_id) \
        .eq("shared_by_user_id", target_user_id) \
        .is_("revoked_at", "null") \
        .execute()

    if not sharing.data:
        return []

    doc_ids = [
        s["document_id"]
        for s in sharing.data
    ]

    documents = list_shared_documents(
        doc_ids
    )

    for document in documents:
        document_id = str(
            document.get("id") or ""
        ).strip()

        if document_id:
            document["file_url"] = (
                expert_shared_document_api_url(
                    document_id
                )
            )

    return documents


@router.get(
    "/expert/shared-documents/file/{document_id}"
)
def get_expert_shared_document_file(
    document_id: str,
    user_id: str = Depends(get_current_user),
):
    validate_uuid(
        document_id,
        "document_id",
    )

    expert_id = require_expert_role(
        user_id
    )

    sharing = (
        buddy_sharing_table("document_sharing")
        .select("document_id")
        .eq("document_id", document_id)
        .eq("expert_id", expert_id)
        .is_("revoked_at", "null")
        .limit(1)
        .execute()
    )

    if not sharing.data:
        raise HTTPException(
            status_code=403,
            detail=(
                "This document has not been "
                "shared with this expert"
            ),
        )

    documents = list_shared_documents(
        [document_id]
    )

    if not documents:
        raise HTTPException(
            status_code=404,
            detail="Document not found",
        )

    object_path = extract_object_path(
        str(
            documents[0].get("file_url")
            or ""
        ),
        "documents",
    )

    if not object_path:
        raise HTTPException(
            status_code=404,
            detail="Document file not found",
        )

    try:
        file_bytes = get_object_bytes(
            "documents",
            object_path,
            private=True,
            max_bytes=15 * 1024 * 1024,
        )
    except Exception as exc:
        if is_not_found(exc):
            raise HTTPException(
                status_code=404,
                detail="Document file not found",
            )

        if isinstance(exc, ValueError):
            raise HTTPException(
                status_code=413,
                detail="Document is too large to preview",
            )

        logger.error(
            "Shared document read failed "
            "for %s: %s",
            document_id,
            exc,
        )

        raise HTTPException(
            status_code=500,
            detail="Failed to access document",
        )

    lower_path = object_path.lower()

    if lower_path.endswith(".png"):
        media_type = "image/png"
    elif lower_path.endswith(".jpg") or lower_path.endswith(".jpeg"):
        media_type = "image/jpeg"
    elif lower_path.endswith(".webp"):
        media_type = "image/webp"
    else:
        media_type = "application/pdf"

    filename = object_path.rsplit("/", 1)[-1].replace('"', "")

    return StreamingResponse(
        iter([file_bytes]),
        media_type=media_type,
        headers={
            "Content-Disposition": f'inline; filename="{filename}"',
            "Cache-Control": "private, no-store",
        },
    )



def _has_any_sharing(expert_id: str, target_user_id: str) -> bool:
    """True if the user has shared ANY vitals or documents with this expert."""
    v = final_db_table("vital_sharing") \
        .select("id") \
        .eq("expert_id", expert_id).eq("user_id", target_user_id).eq("is_shared", True) \
        .limit(1).execute()
    if v.data:
        return True
    d = buddy_sharing_table("document_sharing") \
        .select("id") \
        .eq("expert_id", expert_id).eq("shared_by_user_id", target_user_id) \
        .is_("revoked_at", "null").limit(1).execute()
    return bool(d.data)


@router.get("/expert/shared-insights/{target_user_id}")
def get_expert_shared_insights(target_user_id: str, user_id: str = Depends(get_current_user)):
    """Return AI insights for documents the user has shared with this expert."""
    validate_uuid(target_user_id, "target_user_id")
    expert_id = require_expert_role(user_id)

    sharing = buddy_sharing_table("document_sharing") \
        .select("document_id") \
        .eq("expert_id", expert_id) \
        .eq("shared_by_user_id", target_user_id) \
        .is_("revoked_at", "null").execute()
    if not sharing.data:
        return []
    shared_doc_ids = [s["document_id"] for s in sharing.data]

    res = final_db_table("health_insights") \
        .select("*") \
        .eq("user_id", target_user_id) \
        .in_("document_id", shared_doc_ids) \
        .order("created_at", desc=True).execute()
    return res.data or []


@router.get("/expert/shared-disease-profile/{target_user_id}")
def get_expert_shared_disease_profile(target_user_id: str, user_id: str = Depends(get_current_user)):
    """Return the user's latest disease profile, if any vitals/docs are shared with this expert."""
    validate_uuid(target_user_id, "target_user_id")
    expert_id = require_expert_role(user_id)
    if not _has_any_sharing(expert_id, target_user_id):
        return None
    res = final_db_table("disease_profiles") \
        .select("*") \
        .eq("user_id", target_user_id) \
        .order("created_at", desc=True).limit(1).execute()
    return res.data[0] if res.data else None


@router.get("/expert/shared-food-recommendations/{target_user_id}")
def get_expert_shared_food_recommendations(target_user_id: str, user_id: str = Depends(get_current_user)):
    """Return food recommendations, if any vitals/docs are shared with this expert."""
    validate_uuid(target_user_id, "target_user_id")
    expert_id = require_expert_role(user_id)
    if not _has_any_sharing(expert_id, target_user_id):
        return []
    res = nutrition_table("food_recommendations") \
        .select("*") \
        .eq("user_id", target_user_id) \
        .order("created_at", desc=True).limit(50).execute()
    return res.data or []


@router.post("/expert/clients/{target_user_id}/reanalyze")
def reanalyze_for_client(target_user_id: str, user_id: str = Depends(get_current_user)):
    """Trigger a fresh consolidated AI reanalysis for a patient.

    Allowed only when the expert has at least one vital or document shared
    by the patient. The new health_insights row is owned by the patient,
    so RLS for downstream reads still flows through patient consent.
    """
    validate_uuid(target_user_id, "target_user_id")
    expert_id = require_expert_role(user_id)
    if not _has_any_sharing(expert_id, target_user_id):
        raise HTTPException(
            status_code=403,
            detail="Patient has not shared any vitals or documents with you",
        )
    # Deferred import avoids a routers.experts <-> routers.health cycle.
    from routers.health import _run_reanalysis
    return _run_reanalysis(target_user_id)
