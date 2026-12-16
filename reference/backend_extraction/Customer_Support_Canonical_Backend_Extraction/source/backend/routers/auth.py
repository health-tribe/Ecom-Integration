from repositories.community_compat import final_db_table
from collections import defaultdict, deque
import logging
import re
import threading
import time

from fastapi import APIRouter, HTTPException, Depends, Header, Query, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field, field_validator
from typing import Any, Optional

from database import service_client
from auth_deps import get_current_user
from canonical_identity import (
    get_linked_user_ids,
    link_verified_identity,
    resolve_canonical_user_id,
    resolve_many_to_canonical_strict,
    CanonicalIdentityLookupError,
)
from env_config import first_env
from otp_login_service import (
    send_login_otp,
    resend_login_otp,
    verify_login_otp,
    normalize_mobile_digits,
    _is_test_number,
    _get_test_otp,
    _msg91_auth_key,
)
from repositories.profiles import profile_table
from msg91_service import get_msg91
from repositories.community_compat import batch2_table
from parallel_auth_service import (
    DuplicateSignupError,
    InvalidLoginCredentials,
    InvalidPasswordError,
    RefreshFailed,
    SignupConfirmationError,
    SignupRateLimitError,
    UserNotConfirmedError,
    confirm_cognito_signup,
    ensure_cognito_session_for_existing_user,
    login_with_parallel_auth,
    logout_parallel,
    refresh_with_parallel_auth,
    resend_cognito_confirmation,
    resolve_email_login_account,
    signup_with_cognito,
    update_password_parallel,
)
from local_auth import create_local_email_user, local_auth_enabled

UUID_PATTERN = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
    re.IGNORECASE,
)


def validate_uuid(value: str, field_name: str = "id") -> str:
    if not UUID_PATTERN.match(value):
        raise HTTPException(status_code=422, detail=f"Invalid UUID format for {field_name}: {value}")
    return value

logger = logging.getLogger("healthtribe.auth")

router = APIRouter()


def _profile_payload_from_auth_user(user, mobile: Optional[str] = None) -> dict:
    metadata = getattr(user, "user_metadata", None) or {}
    app_metadata = getattr(user, "app_metadata", None) or {}
    full_name = (
        metadata.get("full_name")
        or metadata.get("name")
        or app_metadata.get("full_name")
        or app_metadata.get("name")
    )
    email = getattr(user, "email", None) or metadata.get("email")
    phone = (
        mobile
        or getattr(user, "phone", None)
        or metadata.get("mobile_no")
        or metadata.get("phone")
    )

    return {
        "id": str(user.id),
        "full_name": full_name,
        "email": email,
        "mobile_no": phone,
    }


def _upsert_profile_from_auth_user(user, mobile: Optional[str] = None) -> None:
    payload = {
        key: value
        for key, value in _profile_payload_from_auth_user(user, mobile).items()
        if value is not None and str(value).strip()
    }
    if "id" not in payload:
        return
    try:
        profile_table().upsert(
            payload,
            on_conflict="id",
        ).execute()
    except Exception as e:
        logger.warning("Failed to upsert profile for auth user %s: %s", payload.get("id"), e)


# --- MODELS ---

class SignupRequest(BaseModel):
    email: str
    password: str
    full_name: Optional[str] = None
    mobile_no: Optional[str] = None

    @field_validator("email")
    @classmethod
    def email_required(cls, v: str) -> str:
        v = v.strip().lower()
        if not v:
            raise ValueError("Email is required")
        return v

    @field_validator("password")
    @classmethod
    def password_min_length(cls, v: str) -> str:
        if len(v) < 6:
            raise ValueError("Password must be at least 6 characters")
        return v

    @field_validator("full_name")
    @classmethod
    def full_name_clean(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return v
        v = v.strip()
        if len(v) > 100:
            raise ValueError("Full name must be 100 characters or fewer")
        return v

    @field_validator("mobile_no")
    @classmethod
    def mobile_no_clean(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return v
        v = v.strip()
        if len(v) > 15:
            raise ValueError("Mobile number must be 15 characters or fewer")
        return v


class LoginRequest(BaseModel):
    email: str
    password: str

    @field_validator("email")
    @classmethod
    def email_required(cls, v: str) -> str:
        v = v.strip().lower()
        if not v:
            raise ValueError("Email is required")
        return v


class RefreshRequest(BaseModel):
    refresh_token: str

    @field_validator("refresh_token")
    @classmethod
    def token_required(cls, v: str) -> str:
        if not v.strip():
            raise ValueError("refresh_token is required")
        return v.strip()


class ForgotPasswordRequest(BaseModel):
    email: str
    redirect_to: Optional[str] = None

    @field_validator("email")
    @classmethod
    def email_required(cls, v: str) -> str:
        v = v.strip().lower()
        if not v:
            raise ValueError("Email is required")
        return v


class UpdatePasswordRequest(BaseModel):
    password: str

    @field_validator("password")
    @classmethod
    def password_min_length(cls, v: str) -> str:
        if len(v) < 6:
            raise ValueError("Password must be at least 6 characters")
        return v


class PasswordRecoveryResetRequest(BaseModel):
    email: str
    otp: str
    password: str

    @field_validator("email")
    @classmethod
    def email_required(cls, v: str) -> str:
        v = v.strip().lower()
        if not v:
            raise ValueError("email is required")
        return v

    @field_validator("otp")
    @classmethod
    def otp_required(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("otp is required")
        return v

    @field_validator("password")
    @classmethod
    def password_min_length(cls, v: str) -> str:
        if len(v) < 6:
            raise ValueError(
                "Password must be at least 6 characters"
            )
        return v


class SendOTPRequest(BaseModel):
    mobile: str

    @field_validator("mobile")
    @classmethod
    def mobile_valid(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("mobile is required")
        if len(v) != 10 or not v.isdigit():
            raise ValueError("mobile must be a 10-digit number")
        return v


class VerifyOTPRequest(BaseModel):
    mobile: str
    otp: str

    @field_validator("mobile")
    @classmethod
    def mobile_valid(cls, v: str) -> str:
        v = v.strip()
        if len(v) != 10 or not v.isdigit():
            raise ValueError("mobile must be a 10-digit number")
        return v

    @field_validator("otp")
    @classmethod
    def otp_valid(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("otp is required")
        return v


class ResendOTPRequest(BaseModel):
    mobile: str

    @field_validator("mobile")
    @classmethod
    def mobile_valid(cls, v: str) -> str:
        v = v.strip()
        if len(v) != 10 or not v.isdigit():
            raise ValueError("mobile must be a 10-digit number")
        return v


def _validate_user_check_token(authorization: Optional[str]) -> None:
    expected_token = first_env("MSG91_USER_VALIDATION_TOKEN")
    if not expected_token:
        return

    scheme, _, token = (authorization or "").partition(" ")
    if scheme.lower() != "bearer" or token.strip() != expected_token:
        raise HTTPException(status_code=403, detail="Invalid validation token")


# --- ENDPOINTS ---

class ConfirmSignupRequest(BaseModel):
    email: str
    code: str


class ResendConfirmationRequest(BaseModel):
    email: str


_SIGNUP_RATE_LOCK = threading.Lock()
_SIGNUP_IP_HITS: dict[str, deque[float]] = defaultdict(deque)
_SIGNUP_EMAIL_HITS: dict[str, deque[float]] = defaultdict(deque)
_SIGNUP_WINDOW_SECONDS = 60.0
_SIGNUP_IP_MAX_ATTEMPTS = 20
_SIGNUP_EMAIL_MAX_ATTEMPTS = 5


def _enforce_signup_rate_limit(client_ip: str, email: str) -> None:
    now = time.monotonic()
    cutoff = now - _SIGNUP_WINDOW_SECONDS
    norm_email = (email or "").strip().lower()
    ip_key = (client_ip or "unknown").strip() or "unknown"

    with _SIGNUP_RATE_LOCK:
        ip_q = _SIGNUP_IP_HITS[ip_key]
        while ip_q and ip_q[0] < cutoff:
            ip_q.popleft()
        if len(ip_q) >= _SIGNUP_IP_MAX_ATTEMPTS:
            raise SignupRateLimitError("Too many signup attempts. Please try again later.")

        if norm_email:
            email_q = _SIGNUP_EMAIL_HITS[norm_email]
            while email_q and email_q[0] < cutoff:
                email_q.popleft()
            if len(email_q) >= _SIGNUP_EMAIL_MAX_ATTEMPTS:
                raise SignupRateLimitError("Too many signup attempts. Please try again later.")
            email_q.append(now)

        ip_q.append(now)


@router.post("/signup", status_code=201)
def signup(body: SignupRequest, request: Request):
    """Register a public website user via backend-controlled Cognito provisioning."""
    try:
        client_ip = request.client.host if request.client else "unknown"
        _enforce_signup_rate_limit(client_ip, body.email)

        if local_auth_enabled():
            local_res = create_local_email_user(
                email=body.email,
                password=body.password,
                full_name=body.full_name,
                mobile_no=body.mobile_no,
            )
            return {
                "user": {
                    "id": local_res["user_id"],
                    "email": local_res["email"],
                },
                "message": "Signed up successfully",
                "session": {
                    "access_token": local_res["access_token"],
                    "refresh_token": local_res["refresh_token"],
                },
            }

        signup_res = signup_with_cognito(
            email=body.email,
            password=body.password,
            full_name=body.full_name,
            mobile_no=body.mobile_no,
        )

        return {
            "user": {
                "id": str(signup_res["user_id"]),
                "email": signup_res["email"],
            },
            "message": "Signed up successfully",
            "session": {
                "access_token": signup_res["access_token"],
                "refresh_token": signup_res["refresh_token"],
            },
        }

    except DuplicateSignupError:
        raise HTTPException(
            status_code=400,
            detail="User already registered",
        )

    except InvalidPasswordError as exc:
        raise HTTPException(
            status_code=400,
            detail=str(exc),
        )

    except SignupRateLimitError as exc:
        raise HTTPException(
            status_code=429,
            detail=str(exc),
        )

    except ValueError as exc:
        raise HTTPException(
            status_code=400,
            detail=str(exc),
        )

    except HTTPException:
        raise

    except Exception as e:
        logger.error("Signup error: %s", e)

        raise HTTPException(
            status_code=500,
            detail="Signup failed. Please try again.",
        )


@router.post("/confirm-signup")
def confirm_signup(body: ConfirmSignupRequest):
    """Confirm email ownership for a Cognito self-registered user."""
    try:
        return confirm_cognito_signup(email=body.email, code=body.code)
    except SignupConfirmationError as exc:
        raise HTTPException(status_code=400, detail=str(exc))
    except SignupRateLimitError as exc:
        raise HTTPException(status_code=429, detail=str(exc))
    except Exception as exc:
        logger.error("Confirm signup error: %s", exc)
        raise HTTPException(
            status_code=500,
            detail="Confirmation failed. Please try again.",
        )


@router.post("/resend-confirmation")
def resend_confirmation(body: ResendConfirmationRequest):
    """Resend email verification code for an unconfirmed Cognito user."""
    try:
        return resend_cognito_confirmation(email=body.email)
    except SignupConfirmationError as exc:
        raise HTTPException(status_code=400, detail=str(exc))
    except SignupRateLimitError as exc:
        raise HTTPException(status_code=429, detail=str(exc))
    except Exception as exc:
        logger.error("Resend confirmation error: %s", exc)
        raise HTTPException(
            status_code=500,
            detail="Failed to resend confirmation code.",
        )

@router.post("/login")
def login(body: LoginRequest):
    """Authenticate with Cognito first, with Supabase compatibility fallback."""
    if not body.email or not body.password:
        raise HTTPException(
            status_code=400,
            detail="email and password required",
        )

    try:
        auth_result = login_with_parallel_auth(
            body.email,
            body.password,
        )

        user_id = resolve_canonical_user_id(
            str(auth_result["user_id"])
        )

        roles = []

        try:
            roles_res = (
                batch2_table("user_roles")
                .select("role")
                .in_("user_id", get_linked_user_ids(user_id))
                .execute()
            )

            if roles_res.data:
                roles = [
                    row["role"]
                    for row in roles_res.data
                    if row.get("role")
                ]

        except Exception as e:
            logger.warning(
                "Failed to fetch roles during login: %s",
                e,
            )

        return {
            "user": {
                "id": user_id,
                "email": auth_result.get("email"),
            },
            "session": {
                "access_token": auth_result["access_token"],
                "refresh_token": auth_result["refresh_token"],
            },
            "roles": roles,
        }

    except UserNotConfirmedError:
        raise HTTPException(
            status_code=403,
            detail="Email not verified. Please confirm your email before logging in.",
        )

    except InvalidLoginCredentials:
        raise HTTPException(
            status_code=401,
            detail="Invalid login credentials",
        )

    except HTTPException:
        raise

    except Exception as e:
        logger.error("Login error: %s", e)
        raise HTTPException(
            status_code=500,
            detail="Login failed. Please try again.",
        )

@router.post("/send-otp")
async def send_otp(body: SendOTPRequest):
    """Send OTP to a 10-digit Indian mobile number via MSG91."""
    try:
        return await send_login_otp(body.mobile)
    except Exception as e:
        if isinstance(e, HTTPException):
            raise
        error_msg = str(e).lower()
        if "rate limit" in error_msg:
            raise HTTPException(status_code=429, detail="Too many requests. Please try again later.")
        logger.error(
            "Send OTP failed; exception_type=%s",
            type(e).__name__,
        )
        raise HTTPException(status_code=400, detail="Failed to send OTP")


@router.get("/check-user")
def check_user(
    identifier: str = Query(..., min_length=1),
    authorization: Optional[str] = Header(default=None),
):
    """MSG91 user existence validation hook.

    OTP login creates phone users after verification, so any valid identifier is
    allowed through. If MSG91_USER_VALIDATION_TOKEN is set, callers must send
    Authorization: Bearer <token>.
    """
    _validate_user_check_token(authorization)
    normalized_identifier = identifier.strip()
    if not normalized_identifier:
        raise HTTPException(status_code=422, detail="identifier is required")

    return {
        "user_found": True,
        "identifier": normalized_identifier,
    }


@router.get("/otp-config")
def otp_config_status():
    """Return non-secret OTP configuration status for deployment checks."""
    from otp_login_service import _is_test_number, _get_test_otp
    return {
        "msg91_authkey_configured": bool(first_env("MSG91_AUTHKEY")),
        "msg91_otp_template_id_configured": bool(
            first_env("MSG91_OTP_TEMPLATE_ID", "MSG91_TEMPLATE_ID")
        ),
        "phone_auth_password_secret_configured": bool(
            first_env("PHONE_AUTH_PASSWORD_SECRET")
        ),
        "test_login_enabled": bool(first_env("ENABLE_TEST_LOGIN", "ALLOW_TEST_OTP").lower() in ("true", "1", "yes")),
        "test_phone_configured": bool(first_env("TEST_PHONE_NUMBER", "TEST_MOBILE_NUMBER", "TEST_MOBILE")),
        "test_number_match_sample": _is_test_number("919234567890"),
    }


@router.post("/resend-otp")
async def resend_otp(body: ResendOTPRequest):
    """Resend OTP via MSG91."""
    try:
        return await resend_login_otp(body.mobile)
    except Exception as e:
        if isinstance(e, HTTPException):
            raise
        error_msg = str(e).lower()
        if "rate limit" in error_msg:
            raise HTTPException(status_code=429, detail="Too many requests. Please try again later.")
        logger.error(
            "Resend OTP failed; exception_type=%s",
            type(e).__name__,
            )
        raise HTTPException(status_code=400, detail="Failed to resend OTP")


@router.post("/verify-otp")
async def verify_otp(body: VerifyOTPRequest):
    """Verify MSG91 OTP and login."""
    try:
        return await verify_login_otp(body.mobile, body.otp)

    except HTTPException:
        raise
    except Exception as e:
        error_msg = str(e).lower()
        if "expired" in error_msg or "invalid" in error_msg:
            raise HTTPException(status_code=401, detail="Invalid or expired OTP")
        logger.error(
            "Verify OTP failed; exception_type=%s",
            type(e).__name__,
            )
        raise HTTPException(
            status_code=401,
            detail="Invalid or expired OTP"
            )



@router.post("/link-mobile/send-otp")
async def link_mobile_send_otp(
    body: SendOTPRequest,
    user_id: str = Depends(get_current_user),
):
    """
    Send an OTP before attaching a mobile identity to the authenticated
    canonical account.
    """
    from services.otp_purpose_service import send_purpose_otp
    await send_purpose_otp(body.mobile, "mobile_link")

    return {
        "message": "Verification OTP sent",
        "mobile": body.mobile,
    }


@router.post("/link-mobile/verify")
async def link_mobile_verify(
    body: VerifyOTPRequest,
    user_id: str = Depends(get_current_user),
):
    """
    Verify mobile ownership and immediately attach the corresponding
    phone-auth UUID to the authenticated canonical account.
    """
    from services.otp_purpose_service import verify_purpose_otp
    await verify_purpose_otp(body.mobile, body.otp, 'mobile_link')
    # Existing linking helper can absorb another canonical owner. Never run it
    # from a public method-link endpoint without non-merging owner checks.
    raise HTTPException(status_code=503, detail='Mobile linking temporarily unavailable')

    canonical_user_id = link_verified_identity(
        current_user_id=user_id,
        auth_user_id=verified_auth_user_id,
        identity_type="mobile",
        normalized_identifier=body.mobile,
    )

    profile_table().update({
        "mobile_no": body.mobile,
    }).eq(
        "id",
        canonical_user_id,
    ).execute()

    return {
        "success": True,
        "canonical_user_id": canonical_user_id,
        "mobile_no": body.mobile,
    }


@router.post("/refresh")
def refresh_token(body: RefreshRequest):
    """Refresh Cognito or Supabase sessions."""
    try:
        result = refresh_with_parallel_auth(
            body.refresh_token
        )

        raw_user_id = result.get("user_id")
        if not raw_user_id:
            raise CanonicalIdentityLookupError("Refresh response missing user identity")
        raw_user_id = str(raw_user_id)
        user_id = resolve_many_to_canonical_strict([raw_user_id])[raw_user_id]

        return {
            "success": True,
            "data": {
                "access_token": result["access_token"],
                "refresh_token": result["refresh_token"],
                "user": {
                    "id": user_id
                } if user_id else None,
            },
            "session": {
                "access_token": result["access_token"],
                "refresh_token": result["refresh_token"],
            },
        }

    except CanonicalIdentityLookupError:
        return JSONResponse(
            status_code=503,
            content={"success": False, "error": {
                "code": "IDENTITY_UNAVAILABLE",
                "message": "Identity service temporarily unavailable. Please retry.",
            }},
        )

    except RefreshFailed:
        return JSONResponse(
            status_code=401,
            content={
                "success": False,
                "error": {
                    "code": "AUTH_REFRESH_INVALID",
                    "message": "Your session expired. Sign in again.",
                },
            },
        )

    except Exception as e:
        logger.warning("Refresh failed: %s", e)

        return JSONResponse(
            status_code=401,
            content={
                "success": False,
                "error": {
                    "code": "AUTH_REFRESH_INVALID",
                    "message": "Your session expired. Sign in again.",
                },
            },
        )

@router.post("/forgot-password")
async def forgot_password(
    body: ForgotPasswordRequest,
):
    """
    Password recovery for email/password accounts.

    Email identifies the authentication account. Recovery OTP is sent only
    to the mandatory mobile number stored on the canonical profile.

    Always return a generic success response to prevent account enumeration.
    """
    generic_response = {
        "message": (
            "If the account exists, a verification OTP has been sent "
            "to the registered mobile number"
        )
    }

    try:
        account = resolve_email_login_account(
            body.email
        )

        if not account:
            return generic_response

        mobile = str(
            account.get("mobile_no") or ""
        ).strip()

        if not mobile:
            logger.warning(
                "Email-login recovery account has no mobile: %s",
                body.email,
            )
            return generic_response

        from services.otp_purpose_service import send_purpose_otp
        await send_purpose_otp(mobile, "password_recovery")

        return generic_response

    except HTTPException as exc:
        # Do not expose whether the supplied email exists.
        logger.warning(
            "Password recovery OTP request failed for %s: %s",
            body.email,
            exc,
        )
        return generic_response

    except Exception as exc:
        logger.exception(
            "Password recovery request error for %s: %s",
            body.email,
            exc,
        )

        return generic_response


@router.post("/reset-password")
async def reset_password_with_mobile_otp(
    body: PasswordRecoveryResetRequest,
):
    """
    Verify the OTP against the mobile registered on the email-login account,
    then update the password in all active authentication providers.
    """
    account = resolve_email_login_account(
        body.email
    )

    if not account:
        raise HTTPException(
            status_code=400,
            detail="Invalid or expired verification",
        )

    mobile = str(
        account.get("mobile_no") or ""
    ).strip()

    user_id = str(
        account.get("user_id") or ""
    ).strip()

    if not mobile or not user_id:
        raise HTTPException(
            status_code=400,
            detail="Invalid or expired verification",
        )

    mobile_digits = normalize_mobile_digits(
        mobile
    )

    from services.otp_purpose_service import verify_purpose_otp
    await verify_purpose_otp(mobile, body.otp, 'password_recovery')

    try:
        update_password_parallel(
            user_id,
            body.password,
        )

    except Exception as exc:
        logger.exception(
            "Password recovery update failed for user %s: %s",
            user_id,
            exc,
        )

        raise HTTPException(
            status_code=500,
            detail="Failed to reset password",
        )

    return {
        "success": True,
        "message": "Password reset successfully",
    }


@router.post("/logout")
def logout(
    authorization: Optional[str] = Header(None),
    user_id: str = Depends(get_current_user),
):
    """End the current Cognito or Supabase session."""
    token = ""

    if authorization and authorization.startswith("Bearer "):
        token = authorization.replace(
            "Bearer ",
            "",
            1,
        )

    logout_parallel(token)

    return {
        "message": "Logged out successfully"
    }

@router.get("/session")
def get_session(user_id: str = Depends(get_current_user)):
    """Validate current session and get user profile + roles."""
    # Fetch profile
    profile_res = profile_table().select("*").eq("id", user_id).execute()
    profile = None
    if profile_res.data:
        row = profile_res.data[0]
        profile = {
            "id": str(row.get("id")),
            "full_name": row.get("full_name"),
            "email": row.get("email"),
            "mobile_no": row.get("mobile_no"),
            "avatar_url": row.get("avatar_url"),
            "created_at": row.get("created_at"),
        }

    # Fetch roles
    roles = []
    try:
        roles_res = batch2_table("user_roles").select("role").eq("user_id", user_id).execute()
        if roles_res.data:
            roles = [r["role"] for r in roles_res.data]
    except Exception as e:
        logger.warning("Failed to fetch user roles during session check, defaulting to ['user']: %s", e)
        roles = ["user"]

    roles = roles or ["user"]

    return {
        "user": {"id": user_id},
        "profile": profile,
        "roles": roles,
    }


@router.put("/update-password")
def update_password_gone():
    """Deprecated. Replaced by the OTP-based flow under /api/user/changepassword (D3)."""
    # Using JSONResponse so the 410 body carries the structured error envelope.
    from fastapi.responses import JSONResponse
    return JSONResponse(
        status_code=410,
        content={
            "error": {
                "code": "GONE",
                "message": "Use /api/user/changepassword/request-otp and /api/user/changepassword",
            }
        },
    )


@router.get("/roles")
def get_roles(user_id: str = Depends(get_current_user)):
    """Get current user's roles."""
    try:
        roles_res = batch2_table("user_roles").select("role").eq("user_id", user_id).execute()
        roles = [r["role"] for r in roles_res.data] if roles_res.data else ["user"]
        return {"roles": roles or ["user"]}
    except Exception as e:
        logger.warning("Failed to fetch user roles, defaulting to ['user']: %s", e)
        return {"roles": ["user"]}


@router.get("/validate-access/{resource}/{resource_id}")
def validate_access(
    resource: str,
    resource_id: str,
    user_id: str = Depends(get_current_user),
):
    """Check if user has access to a specific resource."""
    validate_uuid(resource_id, "resource_id")
    allowed_resources = ["masterclass", "program", "expert"]
    if resource not in allowed_resources:
        raise HTTPException(status_code=400, detail=f"Invalid resource type. Must be one of: {allowed_resources}")

    has_access = False

    try:
        if resource == "masterclass":
            res = final_db_table("user_masterclass_access") \
                .select("id") \
                .eq("user_id", user_id) \
                .eq("masterclass_id", resource_id) \
                .execute()
            has_access = bool(res.data)

        elif resource == "program":
            res = final_db_table("program_enrollments") \
                .select("id") \
                .eq("user_id", user_id) \
                .eq("program_id", resource_id) \
                .eq("is_paid", True) \
                .execute()
            has_access = bool(res.data)

        elif resource == "expert":
            # Check appointments with this expert
            appt_res = final_db_table("appointments") \
                .select("id") \
                .eq("user_id", user_id) \
                .eq("expert_id", resource_id) \
                .execute()
            if appt_res.data:
                has_access = True
            else:
                # Check if enrolled in a program mapped to this expert
                enrollments = final_db_table("program_enrollments") \
                    .select("program_id") \
                    .eq("user_id", user_id) \
                    .eq("is_paid", True) \
                    .execute()
                if enrollments.data:
                    program_ids = [e["program_id"] for e in enrollments.data]
                    mappings = final_db_table("program_expert_mappings") \
                        .select("id") \
                        .eq("expert_id", resource_id) \
                        .in_("program_id", program_ids) \
                        .execute()
                    has_access = bool(mappings.data)
    except Exception as e:
        logger.warning("Access validation query failed for user %s on %s/%s: %s", user_id, resource, resource_id, e)
        has_access = False

    return {
        "has_access": has_access,
        "resource": resource,
        "resource_id": resource_id,
    }
