from __future__ import annotations

from typing import Any, Optional
from uuid import uuid4

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field

from repositories.community_compat import (
    batch2_table,
    final_db_table,
)
from repositories.profiles import (
    profile_table,
    find_profile_by_email,
    delete_profile,
)
from routers.admin import require_admin_role
from parallel_auth_service import (
    provision_cognito_user,
    rollback_provisioned_cognito_user,
)


router = APIRouter()


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def _rows(result) -> list[dict[str, Any]]:
    return [dict(row) for row in (result.data or [])]


def _one(result, *, detail: str = "Record not found") -> dict[str, Any]:
    rows = _rows(result)

    if not rows:
        raise HTTPException(
            status_code=404,
            detail=detail,
        )

    return rows[0]


def _clean(payload: dict[str, Any]) -> dict[str, Any]:
    return {
        key: value
        for key, value in payload.items()
        if value is not None
    }


class JsonBody(BaseModel):
    data: dict[str, Any]


class StatusBody(BaseModel):
    status: str


class SettingBody(BaseModel):
    value: Optional[str] = None


class ReviewCreate(BaseModel):
    reviewer_name: str = Field(min_length=1, max_length=200)
    review_text: str = Field(min_length=1, max_length=5000)
    rating: int = Field(ge=1, le=5)


class MasterclassAccessBody(BaseModel):
    masterclass_ids: list[str]


class PermissionBody(BaseModel):
    can_view: bool


class RequiredFlagBody(BaseModel):
    is_required: bool


# ---------------------------------------------------------------------------
# Analytics
# ---------------------------------------------------------------------------

@router.get("/analytics")
def analytics(
    _admin: str = Depends(require_admin_role),
):
    profiles = profile_table().select(
        "id",
        count="exact",
    ).execute()

    activity = (
        final_db_table("user_activity_log")
        .select("*")
        .order("created_at", desc=True)
        .limit(500)
        .execute()
    )

    progress = (
        final_db_table("user_progress")
        .select("*")
        .execute()
    )

    certificates = (
        final_db_table("certificates")
        .select("id", count="exact")
        .execute()
    )

    modules = (
        final_db_table("modules")
        .select("*")
        .order("order_index", desc=False)
        .execute()
    )

    return {
        "profiles_count": profiles.count or 0,
        "activity": _rows(activity),
        "progress": _rows(progress),
        "certificates_count": certificates.count or 0,
        "modules": _rows(modules),
    }


# ---------------------------------------------------------------------------
# Appointments
# ---------------------------------------------------------------------------

@router.get("/appointments")
def list_appointments(
    status: Optional[str] = None,
    _admin: str = Depends(require_admin_role),
):
    query = (
        final_db_table("appointments")
        .select("*")
        .order("scheduled_at", desc=True)
    )

    if status:
        query = query.eq("status", status)

    appointments = _rows(query.execute())

    user_ids = list({
        str(row.get("user_id"))
        for row in appointments
        if row.get("user_id")
    })

    expert_ids = list({
        str(row.get("expert_id"))
        for row in appointments
        if row.get("expert_id")
    })

    profile_ids = list(set(user_ids + expert_ids))
    profiles: dict[str, dict[str, Any]] = {}

    if profile_ids:
        res = (
            profile_table()
            .select("id, full_name, email, avatar_url")
            .in_("id", profile_ids)
            .execute()
        )

        profiles = {
            str(row["id"]): dict(row)
            for row in (res.data or [])
        }

    for row in appointments:
        row["user_profile"] = profiles.get(
            str(row.get("user_id"))
        )
        row["expert_profile"] = profiles.get(
            str(row.get("expert_id"))
        )

    return appointments


@router.post("/appointments", status_code=201)
def create_appointment(
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    payload = _clean(body.data)

    required = {
        "user_id",
        "expert_id",
        "scheduled_at",
    }

    missing = required - payload.keys()

    if missing:
        raise HTTPException(
            status_code=400,
            detail=f"Missing fields: {', '.join(sorted(missing))}",
        )

    return _one(
        final_db_table("appointments")
        .insert(payload)
        .execute(),
        detail="Failed to create appointment",
    )


@router.patch("/appointments/{appointment_id}")
def update_appointment(
    appointment_id: str,
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    allowed = {
        "scheduled_at",
        "duration_minutes",
        "status",
        "meeting_link",
        "notes",
        "cancel_reason",
    }

    payload = {
        key: value
        for key, value in body.data.items()
        if key in allowed
    }

    if not payload:
        raise HTTPException(
            status_code=400,
            detail="No appointment fields to update",
        )

    return _one(
        final_db_table("appointments")
        .update(payload)
        .eq("id", appointment_id)
        .execute(),
        detail="Appointment not found",
    )


@router.post("/appointments/{appointment_id}/remarks", status_code=201)
def save_appointment_remarks(
    appointment_id: str,
    body: JsonBody,
    admin_id: str = Depends(require_admin_role),
):
    payload = _clean(body.data)
    payload["appointment_id"] = appointment_id

    if not payload.get("expert_id"):
        appointment = _one(
            final_db_table("appointments")
            .select("expert_id")
            .eq("id", appointment_id)
            .execute(),
            detail="Appointment not found",
        )

        payload["expert_id"] = appointment["expert_id"]

    result = (
        final_db_table("appointment_remarks")
        .upsert(
            payload,
            on_conflict="appointment_id,expert_id",
        )
        .execute()
    )

    return _one(
        result,
        detail="Failed to save appointment remarks",
    )


# ---------------------------------------------------------------------------
# Registration campaigns
# ---------------------------------------------------------------------------

@router.get("/campaigns")
def list_campaigns(
    _admin: str = Depends(require_admin_role),
):
    return _rows(
        final_db_table("registration_campaigns")
        .select("*")
        .order("created_at", desc=True)
        .execute()
    )


@router.post("/campaigns", status_code=201)
def create_campaign(
    body: JsonBody,
    admin_id: str = Depends(require_admin_role),
):
    payload = _clean(body.data)
    payload["created_by"] = admin_id

    for field in (
        "masterclass_id",
        "slug",
        "title",
    ):
        if not payload.get(field):
            raise HTTPException(
                status_code=400,
                detail=f"{field} is required",
            )

    return _one(
        final_db_table("registration_campaigns")
        .insert(payload)
        .execute(),
        detail="Failed to create campaign",
    )


@router.patch("/campaigns/{campaign_id}")
def update_campaign(
    campaign_id: str,
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    allowed = {
        "description",
        "discount_percent",
        "discounted_price",
        "end_date",
        "is_active",
        "masterclass_id",
        "payment_link",
        "price",
        "slug",
        "start_date",
        "title",
    }

    payload = {
        key: value
        for key, value in body.data.items()
        if key in allowed
    }

    return _one(
        final_db_table("registration_campaigns")
        .update(payload)
        .eq("id", campaign_id)
        .execute(),
        detail="Campaign not found",
    )


@router.delete("/campaigns/{campaign_id}")
def delete_campaign(
    campaign_id: str,
    _admin: str = Depends(require_admin_role),
):
    result = (
        final_db_table("registration_campaigns")
        .delete()
        .eq("id", campaign_id)
        .execute()
    )

    if not result.data:
        raise HTTPException(
            status_code=404,
            detail="Campaign not found",
        )

    return {
        "status": "deleted",
        "id": campaign_id,
    }


# ---------------------------------------------------------------------------
# Masterclass + module content builder
# ---------------------------------------------------------------------------

@router.get("/masterclasses")
def list_masterclasses_admin(
    _admin: str = Depends(require_admin_role),
):
    return _rows(
        final_db_table("masterclasses")
        .select("*")
        .order("created_at", desc=False)
        .execute()
    )


@router.post("/masterclasses", status_code=201)
def create_masterclass(
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    payload = _clean(body.data)

    if not payload.get("title"):
        raise HTTPException(
            status_code=400,
            detail="title is required",
        )

    return _one(
        final_db_table("masterclasses")
        .insert(payload)
        .execute(),
        detail="Failed to create masterclass",
    )


@router.patch("/masterclasses/{masterclass_id}")
def update_masterclass(
    masterclass_id: str,
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    allowed = {
        "title",
        "description",
        "thumbnail_url",
        "is_published",
        "is_free",
    }

    payload = {
        key: value
        for key, value in body.data.items()
        if key in allowed
    }

    # is_free existed in the legacy UI in some deployments but is not
    # present in every schema revision. Avoid sending it blindly.
    if "is_free" in payload:
        payload.pop("is_free", None)

    return _one(
        final_db_table("masterclasses")
        .update(payload)
        .eq("id", masterclass_id)
        .execute(),
        detail="Masterclass not found",
    )


@router.delete("/masterclasses/{masterclass_id}")
def delete_masterclass(
    masterclass_id: str,
    _admin: str = Depends(require_admin_role),
):
    final_db_table("modules") \
        .delete() \
        .eq("masterclass_id", masterclass_id) \
        .execute()

    result = (
        final_db_table("masterclasses")
        .delete()
        .eq("id", masterclass_id)
        .execute()
    )

    if not result.data:
        raise HTTPException(
            status_code=404,
            detail="Masterclass not found",
        )

    return {
        "status": "deleted",
        "id": masterclass_id,
    }


@router.get("/masterclasses/{masterclass_id}/modules")
def list_modules(
    masterclass_id: str,
    _admin: str = Depends(require_admin_role),
):
    return _rows(
        final_db_table("modules")
        .select("*")
        .eq("masterclass_id", masterclass_id)
        .order("order_index", desc=False)
        .execute()
    )


@router.post("/masterclasses/{masterclass_id}/modules", status_code=201)
def create_module(
    masterclass_id: str,
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    payload = _clean(body.data)
    payload["masterclass_id"] = masterclass_id

    if not payload.get("title"):
        raise HTTPException(
            status_code=400,
            detail="title is required",
        )

    return _one(
        final_db_table("modules")
        .insert(payload)
        .execute(),
        detail="Failed to create module",
    )


@router.patch("/modules/{module_id}")
def update_module(
    module_id: str,
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    allowed = {
        "title",
        "content",
        "is_bonus",
        "order_index",
    }

    payload = {
        key: value
        for key, value in body.data.items()
        if key in allowed
    }

    return _one(
        final_db_table("modules")
        .update(payload)
        .eq("id", module_id)
        .execute(),
        detail="Module not found",
    )


@router.delete("/modules/{module_id}")
def delete_module(
    module_id: str,
    _admin: str = Depends(require_admin_role),
):
    result = (
        final_db_table("modules")
        .delete()
        .eq("id", module_id)
        .execute()
    )

    if not result.data:
        raise HTTPException(
            status_code=404,
            detail="Module not found",
        )

    return {
        "status": "deleted",
        "id": module_id,
    }


# ---------------------------------------------------------------------------
# Program builder
# ---------------------------------------------------------------------------

@router.get("/programs")
def list_programs_admin(
    _admin: str = Depends(require_admin_role),
):
    return _rows(
        final_db_table("programs")
        .select("*")
        .order("created_at", desc=True)
        .execute()
    )


@router.post("/programs", status_code=201)
def create_program(
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    payload = _clean(body.data)

    if not payload.get("title"):
        raise HTTPException(
            status_code=400,
            detail="title is required",
        )

    return _one(
        final_db_table("programs")
        .insert(payload)
        .execute(),
        detail="Failed to create program",
    )


@router.patch("/programs/{program_id}")
def update_program(
    program_id: str,
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    allowed = {
        "badge_text",
        "description",
        "faqs",
        "features",
        "gst_percent",
        "highlights",
        "image_url",
        "is_published",
        "pain_points",
        "price",
        "subtitle",
        "title",
        "why_it_works",
    }

    payload = {
        key: value
        for key, value in body.data.items()
        if key in allowed
    }

    return _one(
        final_db_table("programs")
        .update(payload)
        .eq("id", program_id)
        .execute(),
        detail="Program not found",
    )


@router.get("/programs/{program_id}/phases")
def list_program_phases(
    program_id: str,
    _admin: str = Depends(require_admin_role),
):
    return _rows(
        final_db_table("program_phases")
        .select("*")
        .eq("program_id", program_id)
        .order("order_index", desc=False)
        .execute()
    )


@router.post("/programs/{program_id}/phases", status_code=201)
def create_program_phase(
    program_id: str,
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    payload = _clean(body.data)
    payload["program_id"] = program_id

    return _one(
        final_db_table("program_phases")
        .insert(payload)
        .execute(),
        detail="Failed to create program phase",
    )


@router.patch("/phases/{phase_id}")
def update_program_phase(
    phase_id: str,
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    allowed = {
        "description",
        "order_index",
        "schedule_dates",
        "schedule_days",
        "title",
        "week_end",
        "week_number",
    }

    payload = {
        key: value
        for key, value in body.data.items()
        if key in allowed
    }

    return _one(
        final_db_table("program_phases")
        .update(payload)
        .eq("id", phase_id)
        .execute(),
        detail="Program phase not found",
    )


@router.delete("/phases/{phase_id}")
def delete_program_phase(
    phase_id: str,
    _admin: str = Depends(require_admin_role),
):
    final_db_table("program_milestones") \
        .delete() \
        .eq("phase_id", phase_id) \
        .execute()

    result = (
        final_db_table("program_phases")
        .delete()
        .eq("id", phase_id)
        .execute()
    )

    if not result.data:
        raise HTTPException(
            status_code=404,
            detail="Program phase not found",
        )

    return {"status": "deleted", "id": phase_id}


@router.get("/programs/{program_id}/milestones")
def list_program_milestones(
    program_id: str,
    _admin: str = Depends(require_admin_role),
):
    return _rows(
        final_db_table("program_milestones")
        .select("*")
        .eq("program_id", program_id)
        .order("order_index", desc=False)
        .execute()
    )


@router.post("/programs/{program_id}/milestones", status_code=201)
def create_program_milestone(
    program_id: str,
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    payload = _clean(body.data)
    payload["program_id"] = program_id

    return _one(
        final_db_table("program_milestones")
        .insert(payload)
        .execute(),
        detail="Failed to create milestone",
    )


@router.patch("/milestones/{milestone_id}")
def update_program_milestone(
    milestone_id: str,
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    allowed = {
        "description",
        "order_index",
        "phase_id",
        "session_type",
        "title",
    }

    payload = {
        key: value
        for key, value in body.data.items()
        if key in allowed
    }

    return _one(
        final_db_table("program_milestones")
        .update(payload)
        .eq("id", milestone_id)
        .execute(),
        detail="Milestone not found",
    )


@router.delete("/milestones/{milestone_id}")
def delete_program_milestone(
    milestone_id: str,
    _admin: str = Depends(require_admin_role),
):
    result = (
        final_db_table("program_milestones")
        .delete()
        .eq("id", milestone_id)
        .execute()
    )

    if not result.data:
        raise HTTPException(
            status_code=404,
            detail="Milestone not found",
        )

    return {"status": "deleted", "id": milestone_id}


# ---------------------------------------------------------------------------
# Discounts + enrollments
# ---------------------------------------------------------------------------

@router.get("/discounts")
def list_discounts(
    _admin: str = Depends(require_admin_role),
):
    return _rows(
        final_db_table("discount_codes")
        .select("*")
        .order("created_at", desc=True)
        .execute()
    )


@router.post("/discounts", status_code=201)
def create_discount(
    body: JsonBody,
    admin_id: str = Depends(require_admin_role),
):
    payload = _clean(body.data)
    payload["created_by"] = admin_id

    if not payload.get("code"):
        raise HTTPException(
            status_code=400,
            detail="code is required",
        )

    return _one(
        final_db_table("discount_codes")
        .insert(payload)
        .execute(),
        detail="Failed to create discount code",
    )


@router.patch("/discounts/{discount_id}")
def update_discount(
    discount_id: str,
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    allowed = {
        "code",
        "discount_type",
        "discount_value",
        "is_active",
        "max_uses",
        "program_id",
        "scope",
        "user_id",
        "valid_from",
        "valid_until",
    }

    payload = {
        key: value
        for key, value in body.data.items()
        if key in allowed
    }

    return _one(
        final_db_table("discount_codes")
        .update(payload)
        .eq("id", discount_id)
        .execute(),
        detail="Discount code not found",
    )


@router.delete("/discounts/{discount_id}")
def delete_discount(
    discount_id: str,
    _admin: str = Depends(require_admin_role),
):
    result = (
        final_db_table("discount_codes")
        .delete()
        .eq("id", discount_id)
        .execute()
    )

    if not result.data:
        raise HTTPException(
            status_code=404,
            detail="Discount code not found",
        )

    return {"status": "deleted", "id": discount_id}


@router.get("/enrollments")
def list_enrollments(
    program_id: Optional[str] = None,
    _admin: str = Depends(require_admin_role),
):
    query = (
        final_db_table("program_enrollments")
        .select("*")
        .order("enrolled_at", desc=True)
    )

    if program_id:
        query = query.eq("program_id", program_id)

    rows = _rows(query.execute())

    program_ids = list({
        str(row["program_id"])
        for row in rows
        if row.get("program_id")
    })

    discount_ids = list({
        str(row["discount_code_id"])
        for row in rows
        if row.get("discount_code_id")
    })

    program_map: dict[str, dict[str, Any]] = {}
    discount_map: dict[str, dict[str, Any]] = {}

    if program_ids:
        result = (
            final_db_table("programs")
            .select("id, title, price, image_url")
            .in_("id", program_ids)
            .execute()
        )

        program_map = {
            str(item["id"]): dict(item)
            for item in (result.data or [])
        }

    if discount_ids:
        result = (
            final_db_table("discount_codes")
            .select("id, code, discount_type, discount_value")
            .in_("id", discount_ids)
            .execute()
        )

        discount_map = {
            str(item["id"]): dict(item)
            for item in (result.data or [])
        }

    for row in rows:
        row["programs"] = program_map.get(
            str(row.get("program_id"))
        )
        row["discount_codes"] = discount_map.get(
            str(row.get("discount_code_id"))
        )

    return rows


@router.post("/enrollments", status_code=201)
def create_enrollment(
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    payload = _clean(body.data)

    if not payload.get("program_id") or not payload.get("user_id"):
        raise HTTPException(
            status_code=400,
            detail="program_id and user_id are required",
        )

    payload.setdefault("payment_method", "admin_granted")
    payload.setdefault("is_paid", True)

    return _one(
        final_db_table("program_enrollments")
        .upsert(
            payload,
            on_conflict="program_id,user_id",
        )
        .execute(),
        detail="Failed to grant enrollment",
    )


@router.patch("/enrollments/{enrollment_id}")
def update_enrollment(
    enrollment_id: str,
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    allowed = {
        "access_until",
        "discount_code_id",
        "is_paid",
        "payment_method",
    }

    payload = {
        key: value
        for key, value in body.data.items()
        if key in allowed
    }

    return _one(
        final_db_table("program_enrollments")
        .update(payload)
        .eq("id", enrollment_id)
        .execute(),
        detail="Enrollment not found",
    )


@router.delete("/enrollments/{enrollment_id}")
def delete_enrollment(
    enrollment_id: str,
    _admin: str = Depends(require_admin_role),
):
    result = (
        final_db_table("program_enrollments")
        .delete()
        .eq("id", enrollment_id)
        .execute()
    )

    if not result.data:
        raise HTTPException(
            status_code=404,
            detail="Enrollment not found",
        )

    return {"status": "deleted", "id": enrollment_id}


# ---------------------------------------------------------------------------
# Expert administration
# ---------------------------------------------------------------------------

@router.get("/expert-categories")
def list_expert_categories_admin(
    _admin: str = Depends(require_admin_role),
):
    return _rows(
        final_db_table("expert_categories")
        .select("*")
        .order("name", desc=False)
        .execute()
    )


@router.post("/expert-categories", status_code=201)
def create_expert_category(
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    return _one(
        final_db_table("expert_categories")
        .insert(_clean(body.data))
        .execute(),
        detail="Failed to create expert category",
    )


@router.delete("/expert-categories/{category_id}")
def delete_expert_category(
    category_id: str,
    _admin: str = Depends(require_admin_role),
):
    result = (
        final_db_table("expert_categories")
        .delete()
        .eq("id", category_id)
        .execute()
    )

    if not result.data:
        raise HTTPException(
            status_code=404,
            detail="Expert category not found",
        )

    return {"status": "deleted", "id": category_id}


@router.get("/experts")
def list_experts_admin(
    _admin: str = Depends(require_admin_role),
):
    experts = _rows(
        final_db_table("expert_profiles")
        .select("*")
        .execute()
    )

    ids = [
        str(row["id"])
        for row in experts
        if row.get("id")
    ]

    category_ids = list({
        str(row["category_id"])
        for row in experts
        if row.get("category_id")
    })

    profiles: dict[str, dict[str, Any]] = {}
    categories: dict[str, dict[str, Any]] = {}

    if ids:
        result = (
            profile_table()
            .select("id, full_name, email, mobile_no, avatar_url")
            .in_("id", ids)
            .execute()
        )

        profiles = {
            str(row["id"]): dict(row)
            for row in (result.data or [])
        }

    if category_ids:
        result = (
            final_db_table("expert_categories")
            .select("id, name, icon")
            .in_("id", category_ids)
            .execute()
        )

        categories = {
            str(row["id"]): dict(row)
            for row in (result.data or [])
        }

    return [
        {
            **row,
            "profile": profiles.get(str(row.get("id"))),
            "expert_categories": categories.get(
                str(row.get("category_id"))
            ),
        }
        for row in experts
    ]


@router.patch("/experts/{expert_id}")
def update_expert_admin(
    expert_id: str,
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    expert_allowed = {
        "bio",
        "category_id",
        "certifications",
        "is_active",
        "specializations",
    }

    profile_allowed = {
        "full_name",
        "email",
        "mobile_no",
        "avatar_url",
    }

    expert_payload = {
        key: value
        for key, value in body.data.items()
        if key in expert_allowed
    }

    profile_payload = {
        key: value
        for key, value in body.data.items()
        if key in profile_allowed
    }

    if expert_payload:
        final_db_table("expert_profiles") \
            .update(expert_payload) \
            .eq("id", expert_id) \
            .execute()

    if profile_payload:
        profile_table() \
            .update(profile_payload) \
            .eq("id", expert_id) \
            .execute()

    return _one(
        final_db_table("expert_profiles")
        .select("*")
        .eq("id", expert_id)
        .execute(),
        detail="Expert not found",
    )


@router.get("/experts/{expert_id}/permissions")
def list_expert_permissions(
    expert_id: str,
    _admin: str = Depends(require_admin_role),
):
    return _rows(
        final_db_table("expert_data_permissions")
        .select("*")
        .eq("expert_id", expert_id)
        .execute()
    )


@router.put("/experts/{expert_id}/permissions/{data_field}")
def set_expert_permission(
    expert_id: str,
    data_field: str,
    body: PermissionBody,
    _admin: str = Depends(require_admin_role),
):
    existing = (
        final_db_table("expert_data_permissions")
        .select("*")
        .eq("expert_id", expert_id)
        .eq("data_field", data_field)
        .execute()
    )

    if existing.data:
        result = (
            final_db_table("expert_data_permissions")
            .update({"can_view": body.can_view})
            .eq("id", existing.data[0]["id"])
            .execute()
        )
    else:
        result = (
            final_db_table("expert_data_permissions")
            .insert(
                {
                    "expert_id": expert_id,
                    "data_field": data_field,
                    "can_view": body.can_view,
                }
            )
            .execute()
        )

    return _one(
        result,
        detail="Failed to save expert permission",
    )


@router.get("/expert-categories/{category_id}/mandatory-flags")
def list_mandatory_flags(
    category_id: str,
    _admin: str = Depends(require_admin_role),
):
    return _rows(
        final_db_table("mandatory_data_flags")
        .select("*")
        .eq("category_id", category_id)
        .execute()
    )


@router.put("/expert-categories/{category_id}/mandatory-flags/{data_field}")
def set_mandatory_flag(
    category_id: str,
    data_field: str,
    body: RequiredFlagBody,
    _admin: str = Depends(require_admin_role),
):
    existing = (
        final_db_table("mandatory_data_flags")
        .select("*")
        .eq("category_id", category_id)
        .eq("data_field", data_field)
        .execute()
    )

    if existing.data:
        return _one(
            final_db_table("mandatory_data_flags")
            .update({"is_required": body.is_required})
            .eq("id", existing.data[0]["id"])
            .execute()
        )

    return _one(
        final_db_table("mandatory_data_flags")
        .insert(
            {
                "category_id": category_id,
                "data_field": data_field,
                "is_required": body.is_required,
            }
        )
        .execute(),
        detail="Failed to save mandatory flag",
    )


# ---------------------------------------------------------------------------
# Platform settings
# ---------------------------------------------------------------------------

@router.get("/settings")
def list_settings_admin(
    _admin: str = Depends(require_admin_role),
):
    rows = _rows(
        final_db_table("platform_settings")
        .select("*")
        .execute()
    )

    return {
        row["key"]: row.get("value")
        for row in rows
    }


@router.put("/settings/{key}")
def set_setting(
    key: str,
    body: SettingBody,
    _admin: str = Depends(require_admin_role),
):
    result = (
        final_db_table("platform_settings")
        .upsert(
            {
                "key": key,
                "value": body.value,
            },
            on_conflict="key",
        )
        .execute()
    )

    return _one(
        result,
        detail="Failed to save setting",
    )


# ---------------------------------------------------------------------------
# Lead CRM
# ---------------------------------------------------------------------------

@router.get("/leads")
def list_leads(
    stage: Optional[str] = None,
    _admin: str = Depends(require_admin_role),
):
    query = (
        final_db_table("leads")
        .select("*")
        .order("created_at", desc=True)
    )

    if stage:
        query = query.eq("stage", stage)

    rows = _rows(query.execute())

    program_ids = list({
        str(row["program_id"])
        for row in rows
        if row.get("program_id")
    })

    programs: dict[str, dict[str, Any]] = {}

    if program_ids:
        result = (
            final_db_table("programs")
            .select("id, title")
            .in_("id", program_ids)
            .execute()
        )

        programs = {
            str(row["id"]): dict(row)
            for row in (result.data or [])
        }

    for row in rows:
        row["programs"] = programs.get(
            str(row.get("program_id"))
        )

    return rows


@router.patch("/leads/{lead_id}")
def update_lead(
    lead_id: str,
    body: JsonBody,
    admin_id: str = Depends(require_admin_role),
):
    allowed = {
        "assigned_to",
        "conversation_summary",
        "interview_scheduled_at",
        "is_probable_lead",
        "key_findings",
        "lost_reason",
        "stage",
        "what_would_convert",
    }

    payload = {
        key: value
        for key, value in body.data.items()
        if key in allowed
    }

    result = (
        final_db_table("leads")
        .update(payload)
        .eq("id", lead_id)
        .execute()
    )

    lead = _one(
        result,
        detail="Lead not found",
    )

    if "stage" in payload:
        final_db_table("lead_activities").insert(
            {
                "lead_id": lead_id,
                "action": "stage_changed",
                "detail": str(payload["stage"]),
                "performed_by": admin_id,
            }
        ).execute()

    return lead


@router.get("/leads/{lead_id}/notes")
def list_lead_notes(
    lead_id: str,
    _admin: str = Depends(require_admin_role),
):
    return _rows(
        final_db_table("lead_notes")
        .select("*")
        .eq("lead_id", lead_id)
        .order("created_at", desc=True)
        .execute()
    )


@router.post("/leads/{lead_id}/notes", status_code=201)
def create_lead_note(
    lead_id: str,
    body: JsonBody,
    admin_id: str = Depends(require_admin_role),
):
    content = str(
        body.data.get("content") or ""
    ).strip()

    if not content:
        raise HTTPException(
            status_code=400,
            detail="content is required",
        )

    return _one(
        final_db_table("lead_notes")
        .insert(
            {
                "lead_id": lead_id,
                "author_id": admin_id,
                "content": content,
                "note_type": body.data.get("note_type"),
            }
        )
        .execute(),
        detail="Failed to create lead note",
    )


@router.get("/leads/{lead_id}/activities")
def list_lead_activities(
    lead_id: str,
    _admin: str = Depends(require_admin_role),
):
    return _rows(
        final_db_table("lead_activities")
        .select("*")
        .eq("lead_id", lead_id)
        .order("created_at", desc=True)
        .execute()
    )


# ---------------------------------------------------------------------------
# Consultation requests
# ---------------------------------------------------------------------------

@router.get("/consultations")
def list_consultations(
    status: Optional[str] = None,
    _admin: str = Depends(require_admin_role),
):
    query = (
        final_db_table("consultation_requests")
        .select("*")
        .order("created_at", desc=True)
    )

    if status:
        query = query.eq("status", status)

    rows = _rows(query.execute())

    program_ids = list({
        str(row["program_id"])
        for row in rows
        if row.get("program_id")
    })

    programs: dict[str, dict[str, Any]] = {}

    if program_ids:
        result = (
            final_db_table("programs")
            .select("id, title")
            .in_("id", program_ids)
            .execute()
        )

        programs = {
            str(row["id"]): dict(row)
            for row in (result.data or [])
        }

    for row in rows:
        row["programs"] = programs.get(
            str(row.get("program_id"))
        )

    return rows


@router.patch("/consultations/{request_id}")
def update_consultation(
    request_id: str,
    body: StatusBody,
    _admin: str = Depends(require_admin_role),
):
    return _one(
        final_db_table("consultation_requests")
        .update({"status": body.status})
        .eq("id", request_id)
        .execute(),
        detail="Consultation request not found",
    )


# ---------------------------------------------------------------------------
# Reviews
# ---------------------------------------------------------------------------

@router.get("/reviews")
def list_reviews_admin(
    _admin: str = Depends(require_admin_role),
):
    return _rows(
        final_db_table("reviews")
        .select("*")
        .order("created_at", desc=True)
        .execute()
    )


@router.post(
    "/reviews",
    status_code=201,
)
def create_review_admin(
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    allowed = {
        "is_approved",
        "is_verified",
        "rating",
        "review_text",
        "reviewer_name",
    }

    payload = {
        key: value
        for key, value in body.data.items()
        if key in allowed
    }

    reviewer_name = str(
        payload.get("reviewer_name") or ""
    ).strip()

    review_text = str(
        payload.get("review_text") or ""
    ).strip()

    if not reviewer_name or not review_text:
        raise HTTPException(
            status_code=422,
            detail=(
                "reviewer_name and review_text "
                "are required"
            ),
        )

    try:
        rating = int(
            payload.get("rating", 5)
        )
    except (TypeError, ValueError):
        raise HTTPException(
            status_code=422,
            detail="rating must be an integer",
        )

    if rating < 1 or rating > 5:
        raise HTTPException(
            status_code=422,
            detail="rating must be between 1 and 5",
        )

    payload["reviewer_name"] = reviewer_name
    payload["review_text"] = review_text
    payload["rating"] = rating

    result = (
        final_db_table("reviews")
        .insert(payload)
        .execute()
    )

    if not result.data:
        raise HTTPException(
            status_code=500,
            detail="Failed to create review",
        )

    return result.data[0]



@router.patch("/reviews/{review_id}")
def update_review(
    review_id: str,
    body: JsonBody,
    _admin: str = Depends(require_admin_role),
):
    allowed = {
        "is_approved",
        "is_verified",
        "rating",
        "review_text",
        "reviewer_name",
    }

    payload = {
        key: value
        for key, value in body.data.items()
        if key in allowed
    }

    return _one(
        final_db_table("reviews")
        .update(payload)
        .eq("id", review_id)
        .execute(),
        detail="Review not found",
    )


@router.delete("/reviews/{review_id}")
def delete_review(
    review_id: str,
    _admin: str = Depends(require_admin_role),
):
    result = (
        final_db_table("reviews")
        .delete()
        .eq("id", review_id)
        .execute()
    )

    if not result.data:
        raise HTTPException(
            status_code=404,
            detail="Review not found",
        )

    return {"status": "deleted", "id": review_id}


# ---------------------------------------------------------------------------
# User masterclass access
# ---------------------------------------------------------------------------

@router.get("/users/{user_id}/masterclass-access")
def get_user_masterclass_access(
    user_id: str,
    _admin: str = Depends(require_admin_role),
):
    return _rows(
        final_db_table("user_masterclass_access")
        .select("*")
        .eq("user_id", user_id)
        .execute()
    )


@router.put("/users/{user_id}/masterclass-access")
def replace_user_masterclass_access(
    user_id: str,
    body: MasterclassAccessBody,
    admin_id: str = Depends(require_admin_role),
):
    final_db_table("user_masterclass_access") \
        .delete() \
        .eq("user_id", user_id) \
        .execute()

    rows = [
        {
            "user_id": user_id,
            "masterclass_id": masterclass_id,
            "granted_by": admin_id,
        }
        for masterclass_id in body.masterclass_ids
    ]

    if rows:
        final_db_table("user_masterclass_access") \
            .insert(rows) \
            .execute()

    return {
        "user_id": user_id,
        "masterclass_ids": body.masterclass_ids,
    }

# === FINAL PROGRAM BUILDER CLOSURE ===

_PROGRAM_SESSION_FIELDS = {
    "expert_id",
    "is_open_to_all",
    "max_participants",
    "milestone_id",
    "phase_id",
    "scheduled_at",
    "session_type",
    "title",
}

_PROGRAM_PRICING_FIELDS = {
    "duration_months",
    "is_popular",
    "label",
    "order_index",
    "price",
}

_PROGRAM_EXPERT_MAPPING_FIELDS = {
    "expert_id",
    "milestone_id",
    "phase_id",
}


def _filtered_payload(
    data: dict[str, Any],
    allowed: set[str],
) -> dict[str, Any]:
    return {
        key: value
        for key, value in data.items()
        if key in allowed
    }


# ---------------------------------------------------------------------------
# Program deletion
# ---------------------------------------------------------------------------

@router.delete("/programs/{program_id}")
def delete_admin_program(
    program_id: str,
    _admin_id: str = Depends(require_admin_role),
):
    existing = (
        final_db_table("programs")
        .select("id")
        .eq("id", program_id)
        .limit(1)
        .execute()
    )

    if not existing.data:
        raise HTTPException(
            status_code=404,
            detail="Program not found",
        )

    final_db_table("programs").delete().eq(
        "id",
        program_id,
    ).execute()

    return {
        "status": "deleted",
        "id": program_id,
    }


# ---------------------------------------------------------------------------
# Program sessions
# ---------------------------------------------------------------------------

@router.get("/programs/{program_id}/sessions")
def list_admin_program_sessions(
    program_id: str,
    _admin_id: str = Depends(require_admin_role),
):
    result = (
        final_db_table("program_sessions")
        .select("*")
        .eq("program_id", program_id)
        .order("scheduled_at", desc=False)
        .execute()
    )

    return result.data or []


@router.post(
    "/programs/{program_id}/sessions",
    status_code=201,
)
def create_admin_program_session(
    program_id: str,
    body: JsonBody,
    _admin_id: str = Depends(require_admin_role),
):
    payload = _filtered_payload(
        body.data,
        _PROGRAM_SESSION_FIELDS,
    )

    title = str(payload.get("title") or "").strip()

    if not title:
        raise HTTPException(
            status_code=422,
            detail="title is required",
        )

    payload["title"] = title
    payload["program_id"] = program_id

    result = (
        final_db_table("program_sessions")
        .insert(payload)
        .execute()
    )

    if not result.data:
        raise HTTPException(
            status_code=500,
            detail="Failed to create program session",
        )

    return result.data[0]


@router.patch("/program-sessions/{session_id}")
def update_admin_program_session(
    session_id: str,
    body: JsonBody,
    _admin_id: str = Depends(require_admin_role),
):
    payload = _filtered_payload(
        body.data,
        _PROGRAM_SESSION_FIELDS,
    )

    if not payload:
        raise HTTPException(
            status_code=422,
            detail="No valid fields supplied",
        )

    if "title" in payload:
        payload["title"] = str(
            payload["title"] or ""
        ).strip()

        if not payload["title"]:
            raise HTTPException(
                status_code=422,
                detail="title cannot be empty",
            )

    existing = (
        final_db_table("program_sessions")
        .select("id")
        .eq("id", session_id)
        .limit(1)
        .execute()
    )

    if not existing.data:
        raise HTTPException(
            status_code=404,
            detail="Program session not found",
        )

    result = (
        final_db_table("program_sessions")
        .update(payload)
        .eq("id", session_id)
        .execute()
    )

    return (
        result.data[0]
        if result.data
        else {
            "status": "updated",
            "id": session_id,
        }
    )


@router.delete("/program-sessions/{session_id}")
def delete_admin_program_session(
    session_id: str,
    _admin_id: str = Depends(require_admin_role),
):
    existing = (
        final_db_table("program_sessions")
        .select("id")
        .eq("id", session_id)
        .limit(1)
        .execute()
    )

    if not existing.data:
        raise HTTPException(
            status_code=404,
            detail="Program session not found",
        )

    final_db_table("program_sessions").delete().eq(
        "id",
        session_id,
    ).execute()

    return {
        "status": "deleted",
        "id": session_id,
    }


# ---------------------------------------------------------------------------
# Program pricing tiers
# ---------------------------------------------------------------------------

@router.get("/programs/{program_id}/pricing")
def list_admin_program_pricing(
    program_id: str,
    _admin_id: str = Depends(require_admin_role),
):
    result = (
        final_db_table("program_pricing_tiers")
        .select("*")
        .eq("program_id", program_id)
        .order("order_index", desc=False)
        .execute()
    )

    return result.data or []


@router.post(
    "/programs/{program_id}/pricing",
    status_code=201,
)
def create_admin_program_pricing(
    program_id: str,
    body: JsonBody,
    _admin_id: str = Depends(require_admin_role),
):
    payload = _filtered_payload(
        body.data,
        _PROGRAM_PRICING_FIELDS,
    )

    label = str(payload.get("label") or "").strip()

    if not label:
        raise HTTPException(
            status_code=422,
            detail="label is required",
        )

    payload["label"] = label
    payload["program_id"] = program_id

    result = (
        final_db_table("program_pricing_tiers")
        .insert(payload)
        .execute()
    )

    if not result.data:
        raise HTTPException(
            status_code=500,
            detail="Failed to create pricing tier",
        )

    return result.data[0]


@router.patch("/program-pricing/{tier_id}")
def update_admin_program_pricing(
    tier_id: str,
    body: JsonBody,
    _admin_id: str = Depends(require_admin_role),
):
    payload = _filtered_payload(
        body.data,
        _PROGRAM_PRICING_FIELDS,
    )

    if not payload:
        raise HTTPException(
            status_code=422,
            detail="No valid fields supplied",
        )

    if "label" in payload:
        payload["label"] = str(
            payload["label"] or ""
        ).strip()

        if not payload["label"]:
            raise HTTPException(
                status_code=422,
                detail="label cannot be empty",
            )

    existing = (
        final_db_table("program_pricing_tiers")
        .select("id")
        .eq("id", tier_id)
        .limit(1)
        .execute()
    )

    if not existing.data:
        raise HTTPException(
            status_code=404,
            detail="Pricing tier not found",
        )

    result = (
        final_db_table("program_pricing_tiers")
        .update(payload)
        .eq("id", tier_id)
        .execute()
    )

    return (
        result.data[0]
        if result.data
        else {
            "status": "updated",
            "id": tier_id,
        }
    )


@router.delete("/program-pricing/{tier_id}")
def delete_admin_program_pricing(
    tier_id: str,
    _admin_id: str = Depends(require_admin_role),
):
    existing = (
        final_db_table("program_pricing_tiers")
        .select("id")
        .eq("id", tier_id)
        .limit(1)
        .execute()
    )

    if not existing.data:
        raise HTTPException(
            status_code=404,
            detail="Pricing tier not found",
        )

    final_db_table("program_pricing_tiers").delete().eq(
        "id",
        tier_id,
    ).execute()

    return {
        "status": "deleted",
        "id": tier_id,
    }


@router.get(
    "/programs/{program_id}/expert-requests"
)
def list_admin_program_expert_requests(
    program_id: str,
    _admin_id: str = Depends(require_admin_role),
):
    result = (
        final_db_table("program_expert_requests")
        .select("*")
        .eq("program_id", program_id)
        .execute()
    )

    return result.data or []



# ---------------------------------------------------------------------------
# Program expert mappings
# ---------------------------------------------------------------------------

@router.get("/programs/{program_id}/expert-mappings")
def list_admin_program_expert_mappings(
    program_id: str,
    _admin_id: str = Depends(require_admin_role),
):
    result = (
        final_db_table("program_expert_mappings")
        .select("*")
        .eq("program_id", program_id)
        .execute()
    )

    return result.data or []


@router.post(
    "/programs/{program_id}/expert-mappings",
    status_code=201,
)
def create_admin_program_expert_mapping(
    program_id: str,
    body: JsonBody,
    admin_id: str = Depends(require_admin_role),
):
    payload = _filtered_payload(
        body.data,
        _PROGRAM_EXPERT_MAPPING_FIELDS,
    )

    expert_id = str(
        payload.get("expert_id") or ""
    ).strip()

    if not expert_id:
        raise HTTPException(
            status_code=422,
            detail="expert_id is required",
        )

    payload["expert_id"] = expert_id
    payload["program_id"] = program_id
    payload["mapped_by"] = admin_id

    result = (
        final_db_table("program_expert_mappings")
        .insert(payload)
        .execute()
    )

    if not result.data:
        raise HTTPException(
            status_code=500,
            detail="Failed to create expert mapping",
        )

    return result.data[0]


@router.patch("/program-expert-mappings/{mapping_id}")
def update_admin_program_expert_mapping(
    mapping_id: str,
    body: JsonBody,
    _admin_id: str = Depends(require_admin_role),
):
    payload = _filtered_payload(
        body.data,
        _PROGRAM_EXPERT_MAPPING_FIELDS,
    )

    if not payload:
        raise HTTPException(
            status_code=422,
            detail="No valid fields supplied",
        )

    if "expert_id" in payload:
        payload["expert_id"] = str(
            payload["expert_id"] or ""
        ).strip()

        if not payload["expert_id"]:
            raise HTTPException(
                status_code=422,
                detail="expert_id cannot be empty",
            )

    existing = (
        final_db_table("program_expert_mappings")
        .select("id")
        .eq("id", mapping_id)
        .limit(1)
        .execute()
    )

    if not existing.data:
        raise HTTPException(
            status_code=404,
            detail="Expert mapping not found",
        )

    result = (
        final_db_table("program_expert_mappings")
        .update(payload)
        .eq("id", mapping_id)
        .execute()
    )

    return (
        result.data[0]
        if result.data
        else {
            "status": "updated",
            "id": mapping_id,
        }
    )


@router.delete("/program-expert-mappings/{mapping_id}")
def delete_admin_program_expert_mapping(
    mapping_id: str,
    _admin_id: str = Depends(require_admin_role),
):
    existing = (
        final_db_table("program_expert_mappings")
        .select("id")
        .eq("id", mapping_id)
        .limit(1)
        .execute()
    )

    if not existing.data:
        raise HTTPException(
            status_code=404,
            detail="Expert mapping not found",
        )

    final_db_table("program_expert_mappings").delete().eq(
        "id",
        mapping_id,
    ).execute()

    return {
        "status": "deleted",
        "id": mapping_id,
    }

# === FINAL USER AND EXPERT PROVISIONING CLOSURE ===

_ALLOWED_ADMIN_ROLES = {
    "user",
    "expert",
    "admin",
}


class AdminUserCreate(BaseModel):
    email: str
    password: str = Field(min_length=6, max_length=72)
    full_name: Optional[str] = None
    mobile_no: Optional[str] = None
    role: str = "user"


class AdminUserUpdate(BaseModel):
    full_name: Optional[str] = None
    email: Optional[str] = None
    mobile_no: Optional[str] = None
    status: Optional[str] = None
    is_approved: Optional[bool] = None
    access_valid_from: Optional[str] = None
    access_valid_to: Optional[str] = None


class AdminUserRoleUpdate(BaseModel):
    role: str


class AdminExpertProvision(BaseModel):
    email: str
    password: str = Field(min_length=6, max_length=72)
    full_name: Optional[str] = None
    mobile_no: Optional[str] = None
    category_id: str
    bio: Optional[str] = None
    certifications: list[Any] = Field(default_factory=list)
    specializations: list[Any] = Field(default_factory=list)


def _normalized_admin_email(value: str) -> str:
    email = (value or "").strip().lower()

    if not email or "@" not in email:
        raise HTTPException(
            status_code=422,
            detail="A valid email is required",
        )

    return email


def _set_single_user_role(
    user_id: str,
    role: str,
) -> dict[str, Any]:
    normalized_role = (role or "").strip().lower()

    if normalized_role not in _ALLOWED_ADMIN_ROLES:
        raise HTTPException(
            status_code=422,
            detail="role must be user, expert, or admin",
        )

    existing = (
        batch2_table("user_roles")
        .select("*")
        .eq("user_id", user_id)
        .execute()
    )

    for row in existing.data or []:
        batch2_table("user_roles") \
            .delete() \
            .eq("id", row["id"]) \
            .execute()

    result = (
        batch2_table("user_roles")
        .insert(
            {
                "user_id": user_id,
                "role": normalized_role,
            }
        )
        .execute()
    )

    if not result.data:
        raise RuntimeError(
            "Failed to assign user role"
        )

    return result.data[0]


@router.get("/users")
def list_learnhub_users(
    _admin_id: str = Depends(require_admin_role),
):
    profiles = (
        profile_table()
        .select("*")
        .execute()
    )

    rows = profiles.data or []

    user_ids = [
        str(row["id"])
        for row in rows
        if row.get("id")
    ]

    role_map: dict[str, list[str]] = {}

    if user_ids:
        role_result = (
            batch2_table("user_roles")
            .select("*")
            .in_("user_id", user_ids)
            .execute()
        )

        for role_row in role_result.data or []:
            uid = str(role_row.get("user_id") or "")

            if not uid:
                continue

            role_map.setdefault(uid, []).append(
                str(role_row.get("role") or "user")
            )

    return [
        {
            **row,
            "roles": role_map.get(
                str(row.get("id")),
                ["user"],
            ),
        }
        for row in rows
    ]


@router.post("/users", status_code=201)
def create_learnhub_user(
    body: AdminUserCreate,
    _admin_id: str = Depends(require_admin_role),
):
    email = _normalized_admin_email(body.email)
    role = (body.role or "user").strip().lower()

    if role == "expert":
        raise HTTPException(
            status_code=422,
            detail=(
                "Expert users require an expert profile. "
                "Use /experts/provision."
            ),
        )

    if role not in _ALLOWED_ADMIN_ROLES:
        raise HTTPException(
            status_code=422,
            detail="role must be user or admin",
        )

    existing = find_profile_by_email(email)

    if existing:
        raise HTTPException(
            status_code=409,
            detail="A user with this email already exists",
        )

    user_id = str(uuid4())

    provision_cognito_user(
        email=email,
        password=body.password,
        user_id=user_id,
        mobile_no=body.mobile_no,
    )

    try:
        profile_result = (
            profile_table()
            .upsert(
                {
                    "id": user_id,
                    "email": email,
                    "full_name": (
                        body.full_name.strip()
                        if body.full_name
                        else None
                    ),
                    "mobile_no": (
                        body.mobile_no.strip()
                        if body.mobile_no
                        else None
                    ),
                }
            )
            .execute()
        )

        if not profile_result.data:
            raise RuntimeError(
                "Failed to create user profile"
            )

        _set_single_user_role(
            user_id,
            role,
        )

    except Exception:
        try:
            batch2_table("user_roles") \
                .delete() \
                .eq("user_id", user_id) \
                .execute()
        except Exception:
            pass

        try:
            delete_profile(user_id)
        except Exception:
            pass

        rollback_provisioned_cognito_user(
            email=email,
            user_id=user_id,
        )

        raise

    return {
        **profile_result.data[0],
        "roles": [role],
    }


@router.patch("/users/{user_id}")
def update_learnhub_user(
    user_id: str,
    body: AdminUserUpdate,
    _admin_id: str = Depends(require_admin_role),
):
    existing = (
        profile_table()
        .select("*")
        .eq("id", user_id)
        .limit(1)
        .execute()
    )

    if not existing.data:
        raise HTTPException(
            status_code=404,
            detail="User not found",
        )

    payload: dict[str, Any] = {}

    if body.full_name is not None:
        payload["full_name"] = (
            body.full_name.strip() or None
        )

    if body.email is not None:
        requested_email = (
            _normalized_admin_email(body.email)
            if body.email.strip()
            else None
        )

        current_email = (
            str(existing.data[0].get("email") or "")
            .strip()
            .lower()
            or None
        )

        if requested_email != current_email:
            raise HTTPException(
                status_code=422,
                detail=(
                    "Changing a user's login email is not "
                    "supported by this endpoint"
                ),
            )

    if body.mobile_no is not None:
        payload["mobile_no"] = (
            body.mobile_no.strip() or None
        )

    if body.status is not None:
        payload["status"] = (
            body.status.strip() or None
        )

    if body.is_approved is not None:
        payload["is_approved"] = body.is_approved

    if body.access_valid_from is not None:
        payload["access_valid_from"] = (
            body.access_valid_from.strip()
            or None
        )

    if body.access_valid_to is not None:
        payload["access_valid_to"] = (
            body.access_valid_to.strip()
            or None
        )

    if not payload:
        raise HTTPException(
            status_code=422,
            detail="No fields supplied",
        )

    result = (
        profile_table()
        .update(payload)
        .eq("id", user_id)
        .execute()
    )

    if not result.data:
        raise HTTPException(
            status_code=500,
            detail="Failed to update user",
        )

    return result.data[0]


@router.put("/users/{user_id}/role")
def update_learnhub_user_role(
    user_id: str,
    body: AdminUserRoleUpdate,
    admin_id: str = Depends(require_admin_role),
):
    existing = (
        profile_table()
        .select("id")
        .eq("id", user_id)
        .limit(1)
        .execute()
    )

    if not existing.data:
        raise HTTPException(
            status_code=404,
            detail="User not found",
        )

    role = (body.role or "").strip().lower()

    if user_id == admin_id and role != "admin":
        raise HTTPException(
            status_code=400,
            detail="You cannot remove your own admin role",
        )

    if role == "expert":
        expert = (
            final_db_table("expert_profiles")
            .select("id")
            .eq("id", user_id)
            .limit(1)
            .execute()
        )

        if not expert.data:
            raise HTTPException(
                status_code=422,
                detail=(
                    "Cannot assign expert role without "
                    "an expert profile"
                ),
            )

    row = _set_single_user_role(
        user_id,
        role,
    )

    return {
        "user_id": user_id,
        "role": row.get("role"),
    }


@router.post("/experts/provision", status_code=201)
def provision_learnhub_expert(
    body: AdminExpertProvision,
    _admin_id: str = Depends(require_admin_role),
):
    email = _normalized_admin_email(body.email)

    category = (
        final_db_table("expert_categories")
        .select("id")
        .eq("id", body.category_id)
        .limit(1)
        .execute()
    )

    if not category.data:
        raise HTTPException(
            status_code=422,
            detail="Expert category not found",
        )

    existing = find_profile_by_email(email)

    if existing:
        raise HTTPException(
            status_code=409,
            detail="A user with this email already exists",
        )

    user_id = str(uuid4())

    provision_cognito_user(
        email=email,
        password=body.password,
        user_id=user_id,
        mobile_no=body.mobile_no,
    )

    try:
        profile_result = (
            profile_table()
            .upsert(
                {
                    "id": user_id,
                    "email": email,
                    "full_name": (
                        body.full_name.strip()
                        if body.full_name
                        else None
                    ),
                    "mobile_no": (
                        body.mobile_no.strip()
                        if body.mobile_no
                        else None
                    ),
                }
            )
            .execute()
        )

        if not profile_result.data:
            raise RuntimeError(
                "Failed to create expert profile owner"
            )

        _set_single_user_role(
            user_id,
            "expert",
        )

        expert_result = (
            final_db_table("expert_profiles")
            .insert(
                {
                    "id": user_id,
                    "category_id": body.category_id,
                    "bio": (
                        body.bio.strip()
                        if body.bio
                        else None
                    ),
                    "certifications": body.certifications,
                    "specializations": body.specializations,
                    "is_active": True,
                }
            )
            .execute()
        )

        if not expert_result.data:
            raise RuntimeError(
                "Failed to create expert profile"
            )

    except Exception:
        try:
            batch2_table("user_roles") \
                .delete() \
                .eq("user_id", user_id) \
                .execute()
        except Exception:
            pass

        try:
            final_db_table("expert_profiles") \
                .delete() \
                .eq("id", user_id) \
                .execute()
        except Exception:
            pass

        try:
            delete_profile(user_id)
        except Exception:
            pass

        rollback_provisioned_cognito_user(
            email=email,
            user_id=user_id,
        )

        raise

    return {
        "user_id": user_id,
        "expert_profile_id": user_id,
        "email": email,
    }
