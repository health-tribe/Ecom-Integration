from repositories.community_compat import final_db_table
import logging

from fastapi import APIRouter, HTTPException, Depends, Query
from pydantic import BaseModel, field_validator
from typing import Optional, List, Dict, Any
import re
from uuid import uuid4
import secrets

from database import service_client
from auth_deps import get_current_user
from parallel_auth_service import provision_cognito_user
from repositories.leads import create_lead
from repositories.profiles import (
    profile_table,
    list_profiles_with_email,
    upsert_profile,
)
from payment_service import (
    calculate_amount,
    create_razorpay_order,
    increment_discount_usage,
    list_applicable_discounts,
    validate_discount_code,
    verify_signature,
)

logger = logging.getLogger("healthtribe.programs")

router = APIRouter()

UUID_PATTERN = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
    re.IGNORECASE,
)


def validate_uuid(value: str, field_name: str = "id") -> str:
    if not UUID_PATTERN.match(value):
        raise HTTPException(status_code=422, detail=f"Invalid UUID format for {field_name}: {value}")
    return value


# --- MODELS ---

class RequestExpertBody(BaseModel):
    program_id: str
    milestone_id: Optional[str] = None

    @field_validator("program_id")
    @classmethod
    def program_id_valid(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("program_id is required")
        if not UUID_PATTERN.match(v):
            raise ValueError(f"Invalid UUID format for program_id: {v}")
        return v


class RequestCompletionBody(BaseModel):
    session_id: str

    @field_validator("session_id")
    @classmethod
    def session_id_valid(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("session_id is required")
        if not UUID_PATTERN.match(v):
            raise ValueError(f"Invalid UUID format for session_id: {v}")
        return v


class DiscountListBody(BaseModel):
    program_id: str


class DiscountValidateBody(BaseModel):
    program_id: str
    code: str


class ProgramLeadBody(BaseModel):
    program_id: str
    full_name: str
    email: str
    phone: str


class ProgramConsultationLeadBody(BaseModel):
    program_id: Optional[str] = None
    full_name: Optional[str] = None
    email: str
    phone: str


class ProgramConsultationLeadUpdateBody(BaseModel):
    email: str
    phone: str
    survey_responses: Optional[List[Dict[str, Any]]] = None
    survey_completed: Optional[bool] = None


class CreatePaymentOrderBody(BaseModel):
    program_id: str
    pricing_tier_id: Optional[str] = None
    discount_code_id: Optional[str] = None


class CreateGuestPaymentOrderBody(BaseModel):
    program_id: str
    discount_code_id: Optional[str] = None
    full_name: str
    email: str
    mobile_no: str


class VerifyPaymentBody(BaseModel):
    razorpay_order_id: str
    razorpay_payment_id: str
    razorpay_signature: str
    program_id: str
    discount_code_id: Optional[str] = None


class VerifyGuestPaymentBody(VerifyPaymentBody):
    full_name: str
    email: str
    mobile_no: str


class EnrollSessionBody(BaseModel):
    session_id: str
    program_id: str

    @field_validator("session_id", "program_id")
    @classmethod
    def ids_valid(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("id is required")
        if not UUID_PATTERN.match(v):
            raise ValueError(f"Invalid UUID format: {v}")
        return v


# =============================================
# PUBLIC ROUTES
# =============================================

@router.get("/list")
def list_programs():
    """List published programs."""
    res = final_db_table("programs").select("*") \
        .eq("is_published", True) \
        .order("created_at", desc=True) \
        .execute()
    return res.data or []


@router.get("/detail/{program_id}")
def get_program_detail(program_id: str):
    """Full program detail with phases, milestones, pricing, experts."""
    validate_uuid(program_id, "program_id")

    # Fetch program
    prog_res = final_db_table("programs").select("*") \
        .eq("id", program_id).execute()
    if not prog_res.data:
        raise HTTPException(status_code=404, detail="Program not found")

    program = prog_res.data[0]

    # Only return published programs to public
    if not program.get("is_published"):
        raise HTTPException(status_code=404, detail="Program not found")

    # Fetch phases
    phases = []
    try:
        ph_res = final_db_table("program_phases").select("*") \
            .eq("program_id", program_id).order("order_index", desc=False).execute()
        phases = ph_res.data or []
    except Exception as e:
        logger.warning("Program detail: failed to fetch phases: %s", e)

    # Fetch milestones
    milestones = []
    try:
        ms_res = final_db_table("program_milestones").select("*") \
            .eq("program_id", program_id).order("order_index", desc=False).execute()
        milestones = ms_res.data or []
    except Exception as e:
        logger.warning("Program detail: failed to fetch milestones: %s", e)

    # Fetch pricing
    pricing = []
    try:
        pr_res = final_db_table("program_pricing_tiers").select("*") \
            .eq("program_id", program_id).order("order_index", desc=False).execute()
        pricing = pr_res.data or []
    except Exception as e:
        logger.warning("Program detail: failed to fetch pricing: %s", e)

    # Fetch mapped experts
    experts = []
    try:
        map_res = final_db_table("program_expert_mappings") \
            .select("expert_id, phase_id, milestone_id") \
            .eq("program_id", program_id).execute()
        if map_res.data:
            expert_ids = list(set(m["expert_id"] for m in map_res.data))
            exp_res = final_db_table("expert_profiles") \
                .select("id, user_id, specializations") \
                .in_("id", expert_ids).execute()

            expert_profile_rows = exp_res.data or []

            profile_user_ids = list({
                str(row.get("user_id"))
                for row in expert_profile_rows
                if row.get("user_id")
            })

            profile_map = {}

            if profile_user_ids:
                profile_res = (
                    profile_table()
                    .select("id, full_name, avatar_url")
                    .in_("id", profile_user_ids)
                    .execute()
                )

                profile_map = {
                    str(row.get("id")): row
                    for row in (profile_res.data or [])
                }

            # Build mapping lookup
            expert_mappings = {}
            for m in map_res.data:
                eid = m["expert_id"]
                if eid not in expert_mappings:
                    expert_mappings[eid] = []
                expert_mappings[eid].append({
                    "phase_id": m.get("phase_id"),
                    "milestone_id": m.get("milestone_id"),
                })

            for row in expert_profile_rows:
                profile = profile_map.get(str(row.get("user_id")), {})
                experts.append({
                    "id": str(row.get("id")),
                    "full_name": profile.get("full_name"),
                    "avatar_url": profile.get("avatar_url"),
                    "specializations": row.get("specializations") or [],
                    "mappings": expert_mappings.get(str(row.get("id")), []),
                })
    except Exception as e:
        logger.warning("Program detail: failed to fetch experts: %s", e)

    program["phases"] = phases
    program["milestones"] = milestones
    program["pricing"] = pricing
    program["experts"] = experts

    return program


# =============================================
# PROTECTED ROUTES
# =============================================

@router.get("/enrollments")
def get_enrollments(user_id: str = Depends(get_current_user)):
    """Get all user enrollments."""
    res = (
        final_db_table("program_enrollments")
        .select("*")
        .eq("user_id", user_id)
        .execute()
    )

    enrollments = [dict(row) for row in (res.data or [])]

    program_ids = list({
        row.get("program_id")
        for row in enrollments
        if row.get("program_id")
    })

    program_map = {}

    if program_ids:
        program_res = (
            final_db_table("programs")
            .select("id, title, description, image_url")
            .in_("id", program_ids)
            .execute()
        )

        program_map = {
            str(row["id"]): {
                "title": row.get("title"),
                "description": row.get("description"),
                "image_url": row.get("image_url"),
            }
            for row in (program_res.data or [])
        }

    for enrollment in enrollments:
        enrollment["programs"] = program_map.get(
            str(enrollment.get("program_id"))
        )

    return enrollments


@router.get("/enrollment/{program_id}")
def get_enrollment(
    program_id: str,
    user_id: str = Depends(get_current_user),
):
    """Get single enrollment status for a program."""
    validate_uuid(program_id, "program_id")

    res = (
        final_db_table("program_enrollments")
        .select("*")
        .eq("user_id", user_id)
        .eq("program_id", program_id)
        .execute()
    )

    if not res.data:
        return None

    enrollment = dict(res.data[0])

    program_res = (
        final_db_table("programs")
        .select("title")
        .eq("id", program_id)
        .execute()
    )

    enrollment["programs"] = (
        {"title": program_res.data[0].get("title")}
        if program_res.data
        else None
    )

    return enrollment


@router.get("/sessions/{program_id}")
def get_program_sessions(program_id: str, user_id: str = Depends(get_current_user)):
    """Get program sessions enriched with expert names."""
    validate_uuid(program_id, "program_id")
    res = final_db_table("program_sessions") \
        .select("*") \
        .eq("program_id", program_id) \
        .order("created_at", desc=False) \
        .execute()

    sessions = res.data or []

    # Enrich with expert names
    expert_ids = list(set(
        s.get("expert_id") for s in sessions if s.get("expert_id")
    ))
    expert_map = {}
    if expert_ids:
        try:
            exp_res = final_db_table("expert_profiles") \
                .select("id, user_id") \
                .in_("id", expert_ids).execute()

            session_expert_rows = exp_res.data or []

            session_profile_user_ids = list({
                str(row.get("user_id"))
                for row in session_expert_rows
                if row.get("user_id")
            })

            session_profile_map = {}

            if session_profile_user_ids:
                profile_res = (
                    profile_table()
                    .select("id, full_name, avatar_url")
                    .in_("id", session_profile_user_ids)
                    .execute()
                )

                session_profile_map = {
                    str(row.get("id")): row
                    for row in (profile_res.data or [])
                }

            for row in session_expert_rows:
                profile = session_profile_map.get(
                    str(row.get("user_id")),
                    {},
                )
                expert_map[str(row["id"])] = {
                    "expert_name": profile.get("full_name"),
                    "expert_avatar": profile.get("avatar_url"),
                }
        except Exception as e:
            logger.warning("Program sessions: failed to enrich expert names: %s", e)

    for session in sessions:
        eid = session.get("expert_id")
        if eid and eid in expert_map:
            session.update(expert_map[eid])

    return sessions


@router.get("/my-sessions/{program_id}")
def get_my_sessions(
    program_id: str,
    user_id: str = Depends(get_current_user),
):
    """Get user's session participation status for a program."""
    validate_uuid(program_id, "program_id")

    sessions_res = (
        final_db_table("program_sessions")
        .select("id")
        .eq("program_id", program_id)
        .execute()
    )

    session_ids = [
        str(row["id"])
        for row in (sessions_res.data or [])
        if row.get("id")
    ]

    if not session_ids:
        return []

    res = (
        final_db_table("program_session_participants")
        .select("*")
        .eq("user_id", user_id)
        .in_("session_id", session_ids)
        .execute()
    )

    return res.data or []


@router.get("/experts/{program_id}")
def get_program_experts(program_id: str, user_id: str = Depends(get_current_user)):
    """Get experts mapped to a program."""
    validate_uuid(program_id, "program_id")
    map_res = final_db_table("program_expert_mappings") \
        .select("expert_id, phase_id, milestone_id") \
        .eq("program_id", program_id).execute()

    if not map_res.data:
        return []

    expert_ids = list(set(m["expert_id"] for m in map_res.data))
    exp_res = final_db_table("expert_profiles") \
        .select("id, specializations") \
        .in_("id", expert_ids).execute()

    profile_map = {}
    try:
        profiles = profile_table().select("id, full_name, avatar_url") \
            .in_("id", expert_ids).execute()
        for p in (profiles.data or []):
            profile_map[str(p["id"])] = p
    except Exception as e:
        logger.warning("Program experts: failed to fetch profiles: %s", e)

    experts = []
    for row in (exp_res.data or []):
        profile = profile_map.get(str(row.get("id")), {})
        experts.append({
            "id": str(row.get("id")),
            "full_name": profile.get("full_name"),
            "avatar_url": profile.get("avatar_url"),
            "specializations": row.get("specializations") or [],
        })

    return experts

@router.post("/request-expert", status_code=201)
def request_expert(body: RequestExpertBody, user_id: str = Depends(get_current_user)):
    """Request expert assignment for a program."""
    # Verify enrollment
    enrollment = final_db_table("program_enrollments") \
        .select("id").eq("user_id", user_id).eq("program_id", body.program_id).execute()
    if not enrollment.data:
        raise HTTPException(status_code=403, detail="Not enrolled in this program")

    data = {
        "user_id": user_id,
        "program_id": body.program_id,
        "status": "pending",
    }
    if body.milestone_id:
        data["milestone_id"] = body.milestone_id

    res = final_db_table("program_expert_requests").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to request expert")
    return res.data[0]

@router.post("/discounts/list")
def list_program_discounts(body: DiscountListBody):
    validate_uuid(body.program_id, "program_id")

    return list_applicable_discounts(
        program_id=body.program_id,
    )


@router.post("/discounts/validate")
def validate_program_discount(body: DiscountValidateBody):
    validate_uuid(body.program_id, "program_id")

    discount = validate_discount_code(
        program_id=body.program_id,
        code=body.code,
    )

    if not discount:
        raise HTTPException(
            status_code=404,
            detail="Invalid or expired discount code",
        )

    return discount


@router.post("/leads", status_code=201)
def capture_program_lead(body: ProgramLeadBody):
    validate_uuid(body.program_id, "program_id")

    full_name = body.full_name.strip()
    email = body.email.strip().lower()
    phone = body.phone.strip()

    if not full_name:
        raise HTTPException(
            status_code=422,
            detail="Full name is required",
        )

    if not email:
        raise HTTPException(
            status_code=422,
            detail="Email is required",
        )

    if not phone:
        raise HTTPException(
            status_code=422,
            detail="Phone is required",
        )

    program = (
        final_db_table("programs")
        .select("id")
        .eq("id", body.program_id)
        .execute()
    )

    if not program.data:
        raise HTTPException(
            status_code=404,
            detail="Program not found",
        )

    try:
        lead = create_lead(
            full_name=full_name,
            email=email,
            phone=phone,
            program_id=body.program_id,
            source="program_checkout",
            stage="new_lead",
        )

        return {
            "success": True,
            "id": str(lead["id"]),
        }

    except Exception as exc:
        logger.exception(
            "Program checkout lead capture failed"
        )

        raise HTTPException(
            status_code=500,
            detail="Failed to capture lead",
        ) from exc


@router.post(
    "/consultation-leads",
    status_code=201,
)
def capture_program_consultation_lead(
    body: ProgramConsultationLeadBody,
):
    program_id = (
        body.program_id.strip()
        if body.program_id
        else None
    )

    if program_id:
        validate_uuid(
            program_id,
            "program_id",
        )

        program = (
            final_db_table("programs")
            .select("id")
            .eq("id", program_id)
            .execute()
        )

        if not program.data:
            raise HTTPException(
                status_code=404,
                detail="Program not found",
            )

    full_name = (
        body.full_name.strip()
        if body.full_name
        else None
    )

    email = body.email.strip().lower()
    phone = body.phone.strip()

    if not email:
        raise HTTPException(
            status_code=422,
            detail="Email is required",
        )

    if not phone:
        raise HTTPException(
            status_code=422,
            detail="Phone is required",
        )

    try:
        lead = create_lead(
            full_name=full_name,
            email=email,
            phone=phone,
            program_id=program_id,
            source="website_consultation",
            stage="new_lead",
        )

        return {
            "success": True,
            "id": str(lead["id"]),
        }

    except Exception as exc:
        logger.exception(
            "Website consultation lead capture failed"
        )

        raise HTTPException(
            status_code=500,
            detail="Failed to capture consultation lead",
        ) from exc


@router.patch(
    "/consultation-leads/{lead_id}"
)
def update_program_consultation_lead(
    lead_id: str,
    body: ProgramConsultationLeadUpdateBody,
):
    validate_uuid(
        lead_id,
        "lead_id",
    )

    email = body.email.strip().lower()
    phone = body.phone.strip()

    if not email or not phone:
        raise HTTPException(
            status_code=422,
            detail="Email and phone are required",
        )

    lead_result = (
        final_db_table("leads")
        .select("id,email,phone")
        .eq("id", lead_id)
        .execute()
    )

    if not lead_result.data:
        raise HTTPException(
            status_code=404,
            detail="Lead not found",
        )

    lead = lead_result.data[0]

    stored_email = str(
        lead.get("email") or ""
    ).strip().lower()

    stored_phone = str(
        lead.get("phone") or ""
    ).strip()

    if (
        stored_email != email
        or stored_phone != phone
    ):
        raise HTTPException(
            status_code=403,
            detail="Lead verification failed",
        )

    payload: Dict[str, Any] = {}

    if body.survey_responses is not None:
        payload["survey_responses"] = (
            body.survey_responses
        )

    if body.survey_completed is not None:
        payload["survey_completed"] = (
            body.survey_completed
        )

    if not payload:
        raise HTTPException(
            status_code=422,
            detail="No survey fields supplied",
        )

    updated = (
        final_db_table("leads")
        .update(payload)
        .eq("id", lead_id)
        .execute()
    )

    if not updated.data:
        raise HTTPException(
            status_code=500,
            detail="Failed to update consultation lead",
        )

    return {
        "success": True,
        "id": lead_id,
    }


@router.post("/payments/order")
def create_payment_order(
    body: CreatePaymentOrderBody,
    user_id: str = Depends(get_current_user),
):
    validate_uuid(body.program_id, "program_id")

    result = calculate_amount(
        program_id=body.program_id,
        pricing_tier_id=body.pricing_tier_id,
        discount_code_id=body.discount_code_id,
    )

    total_amount = result["total_amount"]

    if total_amount <= 0:
        res = final_db_table("program_enrollments").upsert(
            {
                "program_id": body.program_id,
                "user_id": user_id,
                "is_paid": True,
                "payment_method": "discount_free",
                "discount_code_id": body.discount_code_id,
            },
            on_conflict="program_id,user_id",
        ).execute()

        if not res.data:
            raise HTTPException(
                status_code=500,
                detail="Failed to create free enrollment",
            )

        increment_discount_usage(body.discount_code_id)

        return {
            "free_enrollment": True,
            "message": "Enrolled successfully with 100% discount!",
        }

    program = result["program"]

    order = create_razorpay_order(
        amount_rupees=total_amount,
        receipt=f"prog_{body.program_id}_{user_id}",
        notes={
            "program_id": body.program_id,
            "user_id": user_id,
            "program_title": program.get("title") or "",
            "discount_code_id": body.discount_code_id or "",
            "pricing_tier_id": body.pricing_tier_id or "",
        },
    )

    enrollment = final_db_table("program_enrollments").upsert(
        {
            "program_id": body.program_id,
            "user_id": user_id,
            "is_paid": False,
            "payment_method": "razorpay",
            "discount_code_id": body.discount_code_id,
        },
        on_conflict="program_id,user_id",
    ).execute()

    if not enrollment.data:
        raise HTTPException(
            status_code=500,
            detail="Failed to create payment enrollment",
        )

    return order


@router.post("/payments/guest-order")
def create_guest_payment_order(body: CreateGuestPaymentOrderBody):
    validate_uuid(body.program_id, "program_id")

    full_name = body.full_name.strip()
    email = body.email.strip().lower()
    mobile_no = body.mobile_no.strip()

    if not full_name:
        raise HTTPException(status_code=422, detail="Full name is required")
    if not email:
        raise HTTPException(status_code=422, detail="Email is required")
    if not mobile_no:
        raise HTTPException(status_code=422, detail="Mobile number is required")

    result = calculate_amount(
        program_id=body.program_id,
        discount_code_id=body.discount_code_id,
    )

    if result["total_amount"] <= 0:
        return {
            "free_enrollment": True,
            "message": "Enrollment is free with this discount!",
            "guest_name": full_name,
            "guest_email": email,
        }

    program = result["program"]

    return create_razorpay_order(
        amount_rupees=result["total_amount"],
        receipt=f"guest_{body.program_id}",
        notes={
            "program_id": body.program_id,
            "guest_name": full_name,
            "guest_email": email,
            "guest_mobile": mobile_no,
            "program_title": program.get("title") or "",
            "discount_code_id": body.discount_code_id or "",
            "is_guest": "true",
        },
    )


@router.post("/payments/verify")
def verify_payment(
    body: VerifyPaymentBody,
    user_id: str = Depends(get_current_user),
):
    validate_uuid(body.program_id, "program_id")

    if not verify_signature(
        order_id=body.razorpay_order_id,
        payment_id=body.razorpay_payment_id,
        signature=body.razorpay_signature,
    ):
        raise HTTPException(
            status_code=400,
            detail="Invalid payment signature",
        )

    res = (
        final_db_table("program_enrollments")
        .update(
            {
                "is_paid": True,
                "payment_method": "razorpay",
                "discount_code_id": body.discount_code_id,
            }
        )
        .eq("program_id", body.program_id)
        .eq("user_id", user_id)
        .execute()
    )

    if not res.data:
        raise HTTPException(
            status_code=500,
            detail="Failed to update enrollment",
        )

    increment_discount_usage(body.discount_code_id)

    return {"success": True}


@router.post("/payments/guest-verify")
def verify_guest_payment(body: VerifyGuestPaymentBody):
    validate_uuid(body.program_id, "program_id")

    full_name = body.full_name.strip()
    email = body.email.strip().lower()
    mobile_no = body.mobile_no.strip()

    if not full_name or not email or not mobile_no:
        raise HTTPException(
            status_code=422,
            detail="Missing guest details",
        )

    if not verify_signature(
        order_id=body.razorpay_order_id,
        payment_id=body.razorpay_payment_id,
        signature=body.razorpay_signature,
    ):
        raise HTTPException(
            status_code=400,
            detail="Invalid payment signature",
        )

    # Look for an existing HealthTribe profile by email.
    existing_profile = None

    for profile in list_profiles_with_email():
        profile_email = str(profile.get("email") or "").strip().lower()
        if profile_email == email:
            existing_profile = profile
            break

    is_new_user = existing_profile is None

    if existing_profile:
        user_id = str(existing_profile["id"])

        # Guest-supplied details are payment contacts, not verified
        # authentication attributes. Existing profile stays unchanged.

    else:
        user_id = str(uuid4())

        profile = upsert_profile(
            {
                "id": user_id,
                "email": email,
                "full_name": full_name,
            }
        )

        if not profile:
            raise HTTPException(
                status_code=500,
                detail="Failed to create guest profile",
            )

        # Provision Cognito only for a genuinely new user.
        # The password is intentionally not exposed to the browser.
        temporary_password = (
            secrets.token_urlsafe(24) + "Aa1!"
        )

        try:
            provision_cognito_user(
                email=email,
                password=temporary_password,
                user_id=user_id,
                mobile_no=None,
            )
        except Exception as exc:
            logger.exception(
                "Failed to provision Cognito user for paid guest %s",
                user_id,
            )
            raise HTTPException(
                status_code=500,
                detail="Payment verified but account provisioning failed",
            ) from exc

    enrollment = final_db_table("program_enrollments").upsert(
        {
            "program_id": body.program_id,
            "user_id": user_id,
            "is_paid": True,
            "payment_method": "razorpay",
            "discount_code_id": body.discount_code_id,
        },
        on_conflict="program_id,user_id",
    ).execute()

    if not enrollment.data:
        raise HTTPException(
            status_code=500,
            detail="Failed to create paid enrollment",
        )

    increment_discount_usage(body.discount_code_id)

    return {
        "success": True,
        "user_id": user_id,
        "is_new_user": is_new_user,
    }


@router.post("/sessions/enroll", status_code=201)
def enroll_in_session(body: EnrollSessionBody, user_id: str = Depends(get_current_user)):
    """Enroll the authenticated user in a program session."""
    validate_uuid(body.session_id, "session_id")
    validate_uuid(body.program_id, "program_id")

    session_res = final_db_table("program_sessions") \
        .select("id, program_id") \
        .eq("id", body.session_id) \
        .eq("program_id", body.program_id) \
        .execute()

    if not session_res.data:
        raise HTTPException(status_code=404, detail="Program session not found")

    enrollment_res = final_db_table("program_enrollments") \
        .select("id") \
        .eq("user_id", user_id) \
        .eq("program_id", body.program_id) \
        .execute()

    if not enrollment_res.data:
        raise HTTPException(status_code=403, detail="Not enrolled in this program")

    existing = final_db_table("program_session_participants") \
        .select("*") \
        .eq("session_id", body.session_id) \
        .eq("user_id", user_id) \
        .execute()

    if existing.data:
        return existing.data[0]

    res = final_db_table("program_session_participants").insert({
        "session_id": body.session_id,
        "user_id": user_id,
        "status": "pending",
    }).execute()

    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to enroll in session")

    return res.data[0]


@router.post("/request-completion")
def request_completion(body: RequestCompletionBody, user_id: str = Depends(get_current_user)):
    """Request session completion approval."""
    res = final_db_table("program_session_participants") \
        .update({"completion_requested": True}) \
        .eq("session_id", body.session_id) \
        .eq("user_id", user_id) \
        .execute()
    if not res.data:
        # If no existing record, insert one
        res = final_db_table("program_session_participants").insert({
            "session_id": body.session_id,
            "user_id": user_id,
            "completion_requested": True,
            "status": "pending",
        }).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to request completion")
    return res.data[0]

@router.get("/progress-summary/{program_id}")
def get_progress_summary(program_id: str, user_id: str = Depends(get_current_user)):
    """Get completion percentage for a program."""
    validate_uuid(program_id, "program_id")
    # Total sessions in program
    total_res = final_db_table("program_sessions") \
        .select("id", count="exact") \
        .eq("program_id", program_id).execute()
    total = total_res.count or 0

    if total == 0:
        return {"total": 0, "completed": 0, "percentage": 0}

    # Get session IDs for this program
    session_ids_res = final_db_table("program_sessions") \
        .select("id").eq("program_id", program_id).execute()
    session_ids = [s["id"] for s in (session_ids_res.data or [])]

    # Completed by user
    completed = 0
    if session_ids:
        completed_res = final_db_table("program_session_participants") \
            .select("id", count="exact") \
            .eq("user_id", user_id) \
            .in_("session_id", session_ids) \
            .eq("status", "completed") \
            .execute()
        completed = completed_res.count or 0

    percentage = round((completed / total) * 100) if total > 0 else 0

    return {
        "total": total,
        "completed": completed,
        "percentage": percentage,
    }
