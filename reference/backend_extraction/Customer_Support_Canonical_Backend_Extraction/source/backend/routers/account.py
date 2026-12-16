import logging
from canonical_identity import resolve_canonical_user_id   
from datetime import datetime, timedelta, timezone
from typing import Optional

from fastapi import APIRouter, HTTPException, Depends, status
from pydantic import BaseModel, Field

from auth_deps import get_current_user, get_authenticated_account_user
from otp_login_service import send_login_otp, verify_login_otp, normalize_mobile_digits, _is_test_number, _get_test_otp
from redis_client import redis_client
from repositories.profiles import profile_table
from services.account_lifecycle_service import (
    ActiveDeletionRequestExists,
    InvalidAccountTransition,
    NoPendingDeletionRequest,
    cancel_account_deletion,
    deactivate_user_account,
    get_account_status as lifecycle_get_account_status,
    reactivate_user_account,
    request_account_deletion,
)

logger = logging.getLogger("healthtribe.account")

router = APIRouter(prefix="/api/v1/account", tags=["Account Management & Privacy"])


# --- Schemas ---

class PrivacySettingsUpdate(BaseModel):
    is_private: Optional[bool] = None
    is_hidden_from_search: Optional[bool] = None


class AccountActionOtpRequest(BaseModel):
    action: str = Field(..., description="Action type: 'deactivate' or 'delete'")


class DeactivateAccountRequest(BaseModel):
    otp: Optional[str] = None
    reason: Optional[str] = None


class DeleteAccountRequest(BaseModel):
    otp: str = Field(..., description="OTP sent to registered mobile")
    reason: Optional[str] = None
    feedback: Optional[str] = None


class WebDeleteAccountRequest(BaseModel):
    reason: Optional[str] = None
    feedback: Optional[str] = None

# --- Helpers ---

async def _invalidate_user_cache(user_id: str):
    try:
        await redis_client.delete(f"user:{user_id}:profile")
        await redis_client.delete(f"user:{user_id}:dashboard_summary")
    except Exception as e:
        logger.warning(f"Redis cache eviction error: {e}")


def _get_user_profile(user_id: str) -> dict:
    canonical_user_id = resolve_canonical_user_id(user_id)

    try:
        res = (
            profile_table()
            .select("*")
            .eq("id", canonical_user_id)
            .execute()
        )

        if not res.data:
            raise HTTPException(
                status_code=404,
                detail="User profile not found",
            )

        return res.data[0]

    except HTTPException:
        raise

    except Exception as e:
        logger.error(
            "Failed to fetch profile for user %s: %s",
            canonical_user_id,
            e,
        )
        raise HTTPException(
            status_code=500,
            detail="Database query failed",
        )


# --- Endpoints ---

@router.get("/status")
def get_account_status(user_id: str = Depends(get_authenticated_account_user)):
    """Retrieve authoritative account lifecycle and privacy status."""
    try:
        return lifecycle_get_account_status(user_id)

    except Exception as e:
        logger.error(
            "Failed to fetch lifecycle status for user %s: %s",
            user_id,
            e,
        )
        raise HTTPException(
            status_code=500,
            detail="Failed to retrieve account status",
        )


@router.patch("/privacy")
async def update_privacy_settings(
    body: PrivacySettingsUpdate,
    user_id: str = Depends(get_current_user),
):
    """Update profile privacy toggles (public vs private, hidden from search)."""
    updates = {}
    if body.is_private is not None:
        updates["is_private"] = body.is_private
    if body.is_hidden_from_search is not None:
        updates["is_hidden_from_search"] = body.is_hidden_from_search

    if not updates:
        raise HTTPException(status_code=400, detail="No privacy fields provided to update")

    try:
        profile_table().update(updates).eq("id", user_id).execute()
        await _invalidate_user_cache(user_id)
        return {
            "message": "Privacy settings updated successfully",
            "updated": updates,
        }
    except Exception as e:
        logger.error(f"Failed to update privacy settings for user {user_id}: {e}")
        raise HTTPException(status_code=500, detail="Failed to update privacy settings")


@router.post("/request-otp")
async def request_account_action_otp(
    body: AccountActionOtpRequest,
    user_id: str = Depends(get_current_user),
):
    """Send OTP to user's registered mobile number for sensitive actions (deactivate, delete)."""
    if body.action not in ('deactivate', 'delete'):
        raise HTTPException(status_code=422, detail='Unsupported account action')
    profile = _get_user_profile(user_id)
    mobile = profile.get("mobile_no")
    if not mobile:
        raise HTTPException(status_code=400, detail="No registered mobile number found for account verification")

    try:
        from services.otp_purpose_service import send_purpose_otp
        await send_purpose_otp(mobile, "account_deletion" if body.action == "delete" else "account_deactivation")
        res = None
        return {
            "message": f"Verification OTP sent to your registered number ending in ...{mobile[-4:]}",
            "mobile_masked": f"...{mobile[-4:]}",
            "action": body.action,
        }
    except HTTPException:
        raise
    except Exception:
        logger.exception("Account action OTP send failed")
        raise HTTPException(
            status_code=503,
            detail={
                "code": "OTP_SEND_UNAVAILABLE",
                "message": "Unable to send verification code. Please try again.",
            },
        )

@router.post("/deactivate")
async def deactivate_account(
    body: DeactivateAccountRequest,
    user_id: str = Depends(get_current_user),
):
    """Temporarily deactivate the account while retaining user data."""
    profile = _get_user_profile(user_id)
    mobile = profile.get("mobile_no")

    if body.otp and mobile:
        from services.otp_purpose_service import verify_purpose_otp
        await verify_purpose_otp(mobile, body.otp, 'account_deactivation')

    try:
        result = deactivate_user_account(
            user_id,
            reason=body.reason,
        )

        await _invalidate_user_cache(user_id)

        return {
            "message": (
                "Account deactivated successfully. "
                "Your profile is now hidden. "
                "Log in anytime to reactivate."
            ),
            "status": result.get("status"),
            "is_deactivated": True,
            "deactivated_at": result.get("deactivated_at"),
        }

    except InvalidAccountTransition as e:
        raise HTTPException(
            status_code=409,
            detail=str(e),
        )

    except Exception as e:
        logger.error(
            "Failed to deactivate account for user %s: %s",
            user_id,
            e,
        )
        raise HTTPException(
            status_code=500,
            detail="Failed to deactivate account",
        )


@router.post("/reactivate")
async def reactivate_account(
    user_id: str = Depends(get_current_user),
):
    """Reactivate a previously deactivated account."""
    try:
        result = reactivate_user_account(user_id)

        await _invalidate_user_cache(user_id)

        return {
            "message": "Account reactivated successfully. Welcome back!",
            "status": result.get("status"),
            "is_deactivated": False,
        }

    except InvalidAccountTransition as e:
        raise HTTPException(
            status_code=409,
            detail=str(e),
        )

    except Exception as e:
        logger.error(
            "Failed to reactivate account for user %s: %s",
            user_id,
            e,
        )
        raise HTTPException(
            status_code=500,
            detail="Failed to reactivate account",
        )


@router.post("/request-delete")
async def request_delete_account(
    body: DeleteAccountRequest,
    user_id: str = Depends(get_current_user),
):
    """Schedule permanent account deletion with a 30-day grace period."""
    profile = _get_user_profile(user_id)
    mobile = profile.get("mobile_no")

    if not mobile:
        raise HTTPException(
            status_code=400,
            detail=(
                "No registered mobile number associated "
                "with this account"
            ),
        )

    from services.otp_purpose_service import verify_purpose_otp
    await verify_purpose_otp(mobile, body.otp, 'account_deletion')

    try:
        result = request_account_deletion(
            user_id,
            reason=body.reason,
            request_source="flutter_app",
        )

        await _invalidate_user_cache(user_id)

        deletion_request = result["deletion_request"]

        return {
            "message": (
                "Account scheduled for deletion. "
                "You have 30 days to cancel the request."
            ),
            "status": result["status"],
            "is_deleted": False,
            "deletion_requested_at": deletion_request.get(
                "requested_at"
            ),
            "purge_scheduled_at": deletion_request.get(
                "scheduled_at"
            ),
            "grace_period_days": result[
                "grace_period_days"
            ],
            "erasure_deadline_days": result[
                "erasure_deadline_days"
            ],
        }

    except ActiveDeletionRequestExists as e:
        raise HTTPException(
            status_code=409,
            detail=str(e),
        )

    except InvalidAccountTransition as e:
        raise HTTPException(
            status_code=409,
            detail=str(e),
        )

    except Exception as e:
        logger.error(
            "Failed to schedule account deletion for user %s: %s",
            user_id,
            e,
        )
        raise HTTPException(
            status_code=500,
            detail="Failed to schedule account deletion",
        )


@router.post("/web-request-delete")
async def web_request_delete_account(
    body: WebDeleteAccountRequest,
    user_id: str = Depends(get_current_user),
):
    """
    Schedule deletion from the public website after OTP login.

    The caller has already authenticated through /api/auth/verify-otp and
    supplies the resulting Bearer access token. The Flutter/app
    /request-delete endpoint remains unchanged and continues to require
    its lifecycle OTP.
    """
    try:
        result = request_account_deletion(
            user_id,
            reason=body.reason,
            request_source="public_web",
        )

        await _invalidate_user_cache(user_id)

        deletion_request = result["deletion_request"]

        return {
            "success": True,
            "message": (
                "Account scheduled for deletion. "
                "You have 30 days to cancel the request."
            ),
            "status": result["status"],
            "is_deleted": False,
            "deletion_requested_at": deletion_request.get(
                "requested_at"
            ),
            "purge_scheduled_at": deletion_request.get(
                "scheduled_at"
            ),
            "grace_period_days": result[
                "grace_period_days"
            ],
            "erasure_deadline_days": result[
                "erasure_deadline_days"
            ],
        }

    except ActiveDeletionRequestExists as e:
        raise HTTPException(
            status_code=409,
            detail=str(e),
        )

    except InvalidAccountTransition as e:
        raise HTTPException(
            status_code=409,
            detail=str(e),
        )

    except Exception as e:
        logger.error(
            "Failed to schedule website account deletion for user %s: %s",
            user_id,
            e,
        )
        raise HTTPException(
            status_code=500,
            detail="Failed to schedule account deletion",
        )

@router.post("/cancel-delete")
async def cancel_delete_account(
    user_id: str = Depends(get_authenticated_account_user),
):
    """Cancel a pending deletion request during the grace period."""
    try:
        result = cancel_account_deletion(user_id)

        await _invalidate_user_cache(user_id)

        return {
            "message": (
                "Account deletion cancelled successfully. "
                "Your account remains active."
            ),
            "status": result["status"],
            "is_deleted": False,
        }

    except NoPendingDeletionRequest as e:
        raise HTTPException(
            status_code=404,
            detail=str(e),
        )

    except InvalidAccountTransition as e:
        raise HTTPException(
            status_code=409,
            detail=str(e),
        )

    except Exception as e:
        logger.error(
            "Failed to cancel account deletion for user %s: %s",
            user_id,
            e,
        )
        raise HTTPException(
            status_code=500,
            detail="Failed to cancel account deletion",
        )

