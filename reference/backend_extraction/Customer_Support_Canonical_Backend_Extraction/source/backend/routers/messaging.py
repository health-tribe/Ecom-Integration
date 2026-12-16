"""
Messaging Router — Email, SMS, OTP via Supabase.
Admin can send emails/SMS. Users can request OTP.
"""

import logging

from fastapi import APIRouter, HTTPException, Depends, Query
from pydantic import BaseModel, Field
from typing import Optional, List, Dict

from auth_deps import get_current_user
from supabase_messaging import get_messaging
from msg91_service import get_msg91
from database import service_client
from otp_login_service import send_login_otp, resend_login_otp, verify_login_otp
from repositories.profiles import profile_table
from repositories.community_compat import batch2_table

logger = logging.getLogger("healthtribe.messaging")

router = APIRouter()


# --- MODELS ---

class SendSMSRequest(BaseModel):
    mobile: str = Field(
        ...,
        min_length=10,
        max_length=15,
        description="Phone with country code e.g. 919876543210",
    )
    template_id: Optional[str] = Field(
        None,
        description="MSG91 Flow/template ID",
    )
    variables: Optional[Dict[str, str]] = None


class SendBulkSMSRequest(BaseModel):
    mobiles: List[str] = Field(..., min_length=1, max_length=500)
    template_id: Optional[str] = None
    variables_list: Optional[List[Dict[str, str]]] = None


class SendEmailRequest(BaseModel):
    to_email: str = Field(...)
    to_name: Optional[str] = None
    subject: str = Field(..., min_length=1, max_length=500)
    body: Optional[str] = None
    template_id: Optional[str] = None
    variables: Optional[Dict[str, str]] = None
    from_email: str = Field(default="noreply@healthtribe.in")
    from_name: str = Field(default="HealthTribe")
    domain: Optional[str] = None


class SendBulkEmailRequest(BaseModel):
    recipients: List[dict] = Field(
    ...,
    min_length=1,
    max_length=500,
    description='[{"email":"...","name":"..."}]',
    )
    subject: str = Field(..., min_length=1, max_length=500)
    body: Optional[str] = None
    template_id: Optional[str] = None
    variables: Optional[Dict[str, str]] = None
    from_email: str = Field(default="noreply@healthtribe.in")
    from_name: str = Field(default="HealthTribe")
    domain: Optional[str] = None


class SendOTPRequest(BaseModel):
    mobile: str = Field(..., min_length=10, max_length=15)
    otp_length: int = Field(default=6, ge=4, le=6)
    otp_expiry: int = Field(default=5, ge=1, le=30, description="Expiry in minutes")
    email: Optional[str] = None


class VerifyOTPRequest(BaseModel):
    mobile: str = Field(..., min_length=10, max_length=15)
    otp: str = Field(..., min_length=4, max_length=6)


class ResendOTPRequest(BaseModel):
    mobile: str = Field(..., min_length=10, max_length=15)
    retrytype: str = Field(default="sms", pattern="^(sms|whatsapp|voice|text)$")


# --- ADMIN HELPER ---

def _require_admin(user_id: str):
    role_res = batch2_table("user_roles").select("role") \
        .eq("user_id", user_id).eq("role", "admin").execute()
    if not role_res.data:
        raise HTTPException(status_code=403, detail="Admin role required")


# =============================================
# SMS ENDPOINTS (Admin only)
# =============================================

@router.post("/sms/send")
async def send_sms(
    body: SendSMSRequest,
    user_id: str = Depends(get_current_user),
):
    """Admin: Send SMS to a single number directly via MSG91."""
    _require_admin(user_id)

    if not body.template_id:
        raise HTTPException(
            status_code=400,
            detail="template_id is required for MSG91 SMS",
        )

    svc = get_msg91()
    result = await svc.send_sms(
        mobile=body.mobile,
        template_id=body.template_id,
        variables=body.variables,
    )
    return result


@router.post("/sms/bulk")
async def send_bulk_sms(
    body: SendBulkSMSRequest,
    user_id: str = Depends(get_current_user),
):
    """Admin: Send SMS to multiple numbers directly via MSG91."""
    _require_admin(user_id)

    if not body.template_id:
        raise HTTPException(
            status_code=400,
            detail="template_id is required for MSG91 SMS",
        )

    svc = get_msg91()
    result = await svc.send_sms_bulk(
        mobiles=body.mobiles,
        template_id=body.template_id,
        variables_list=body.variables_list,
    )
    return result


# =============================================
# EMAIL ENDPOINTS (Admin only)
# =============================================

@router.post("/email/send")
async def send_email(
    body: SendEmailRequest,
    user_id: str = Depends(get_current_user),
):
    """Admin: Send email to a single recipient via Supabase."""
    _require_admin(user_id)
    if not body.body and not body.template_id:
        raise HTTPException(status_code=400, detail="Either body or template_id is required")
    messaging = get_messaging()
    result = await messaging.send_email(
        to=[{"email": body.to_email, "name": body.to_name or body.to_email}],
        from_email=body.from_email,
        from_name=body.from_name,
        subject=body.subject,
        body=body.body,
        template_id=body.template_id,
        variables=body.variables,
        domain=body.domain,
    )
    return result


@router.post("/email/bulk")
async def send_bulk_email(
    body: SendBulkEmailRequest,
    user_id: str = Depends(get_current_user),
):
    """Admin: Send email to multiple recipients."""
    _require_admin(user_id)
    if not body.body and not body.template_id:
        raise HTTPException(status_code=400, detail="Either body or template_id is required")
    messaging = get_messaging()
    result = await messaging.send_email(
        to=body.recipients,
        from_email=body.from_email,
        from_name=body.from_name,
        subject=body.subject,
        body=body.body,
        template_id=body.template_id,
        variables=body.variables,
        domain=body.domain,
    )
    return result


@router.post("/email/notify-all")
async def email_all_users(
    subject: str = Query(..., min_length=1),
    body: str = Query(None),
    template_id: str = Query(None),
    from_email: str = Query(default="noreply@healthtribe.in"),
    from_name: str = Query(default="HealthTribe"),
    user_id: str = Depends(get_current_user),
):
    """Admin: Send email to all users who have an email in profiles."""
    _require_admin(user_id)
    if not body and not template_id:
        raise HTTPException(status_code=400, detail="Either body or template_id is required")
    # Get all user emails
    res = profile_table().select("email, full_name").not_.is_("email", "null").execute()
    recipients = [
        {"email": row["email"], "name": row.get("full_name") or row["email"]}
        for row in (res.data or []) if row.get("email")
    ]
    if not recipients:
        return {"sent": 0, "message": "No users with email found"}

    messaging = get_messaging()
    result = await messaging.send_email(
        to=recipients,
        from_email=from_email,
        from_name=from_name,
        subject=subject,
        body=body,
        template_id=template_id,
    )
    return {**result, "recipients_count": len(recipients)}


# =============================================
# OTP ENDPOINTS (Public / User)
# =============================================

@router.post("/otp/send")
async def send_otp(body: SendOTPRequest):
    """Send OTP to a phone number via MSG91. No auth required."""
    result = await send_login_otp(
        mobile=body.mobile,
        otp_length=body.otp_length,
        otp_expiry=body.otp_expiry,
    )
    return result


@router.post("/otp/verify")
async def verify_otp(body: VerifyOTPRequest):
    """Verify MSG91 OTP and return a Supabase session. No auth required."""
    return await verify_login_otp(mobile=body.mobile, otp=body.otp)


@router.post("/otp/resend")
async def resend_otp(body: ResendOTPRequest):
    """Resend OTP via MSG91. No auth required."""
    return await resend_login_otp(mobile=body.mobile, retrytype=body.retrytype)
