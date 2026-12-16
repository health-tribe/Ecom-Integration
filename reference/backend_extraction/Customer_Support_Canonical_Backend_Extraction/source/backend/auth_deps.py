import os
import re

from fastapi import HTTPException, Header
from typing import Optional

from repositories.profiles import profile_table
from cognito_auth import (
    CognitoAuthError,
    is_cognito_token,
    validate_cognito_access_token,
)
from local_auth import LocalAuthError, is_local_token, validate_local_token
from canonical_identity import resolve_many_to_canonical_strict


def create_transient_client():
    """Load legacy token support only for non-Cognito tokens.

    Cognito authentication must not initialize Supabase at module import.
    """
    from database import create_transient_client as factory
    return factory()


def _resolve_application_user_id(user_id: Optional[str]) -> str:
    """Mandatory strict canonical lookup for all authenticated identities.

    Missing/inactive mappings and database errors must never return raw aliases.
    The initial identity provisioning flow is separate from request authorization.
    """
    value = (user_id or "").strip()
    if not value:
        raise HTTPException(status_code=401, detail="Missing authenticated identity")
    try:
        return resolve_many_to_canonical_strict([value])[value]
    except Exception as exc:
        raise HTTPException(status_code=503, detail="Identity resolution unavailable") from exc


async def get_authenticated_account_user(
    authorization: Optional[str] = Header(None),
    x_user_id: Optional[str] = Header(None),
) -> str:
    # X-User-ID is untrusted caller input; it is never authentication proof.
    if not isinstance(authorization, str) or not authorization.startswith("Bearer "):
        raise HTTPException(status_code=401, detail="Missing or invalid Authorization header")
    token = authorization[7:].strip()
    if not token:
        raise HTTPException(status_code=401, detail="Missing bearer token")
    if is_local_token(token):
        try:
            verified_id = validate_local_token(token)
        except LocalAuthError as exc:
            raise HTTPException(status_code=401, detail="Invalid or expired token") from exc
        return _resolve_application_user_id(verified_id)

    if is_cognito_token(token):
        try:
            verified_id = validate_cognito_access_token(token)
        except CognitoAuthError as exc:
            raise HTTPException(status_code=401, detail="Invalid or expired token") from exc
        return _resolve_application_user_id(verified_id)

    raise HTTPException(status_code=401, detail="Invalid or expired token")


def _enforce_account_access(user_id: str) -> str:
    """Use the canonical lifecycle, never JWT claims or client headers."""
    from repositories.account_lifecycle import (
        get_lifecycle,
        get_active_deletion_request,
        ensure_lifecycle,
    )
    try:
        row = get_lifecycle(user_id)

        if row is None:
            pending = get_active_deletion_request(user_id)
            if pending is not None:
                raise HTTPException(
                    status_code=403,
                    detail={
                        "code": "ACCOUNT_DELETION_PENDING",
                        "message": (
                            "Your account is scheduled for deletion. "
                            "You can restore access by cancelling the deletion "
                            "request during the grace period."
                        ),
                        "account_status": "deletion_pending",
                    },
                )
            row = ensure_lifecycle(user_id)

        if not row or not row.get("status"):
            raise RuntimeError("Account lifecycle status unavailable")

    except HTTPException:
        raise
    except Exception as exc:
        raise HTTPException(
            status_code=503,
            detail={"code": "ACCOUNT_STATUS_UNAVAILABLE"},
        ) from exc

    state = row["status"]
    if state != "active":
        if state == "deletion_pending":
            raise HTTPException(
                status_code=403,
                detail={
                    "code": "ACCOUNT_DELETION_PENDING",
                    "message": (
                        "Your account is scheduled for deletion. "
                        "You can restore access by cancelling the deletion "
                        "request during the grace period."
                    ),
                    "account_status": state,
                },
            )
        raise HTTPException(status_code=403, detail={
            "code": "ACCOUNT_ACCESS_RESTRICTED",
            "message": "Your account is currently restricted.",
            "account_status": state,
        })
    return user_id


async def get_current_user(
    authorization: Optional[str] = Header(None),
    x_user_id: Optional[str] = Header(None),
) -> str:
    verified = await get_authenticated_account_user(authorization, x_user_id)
    return _enforce_account_access(verified)


async def get_current_user_optional(
    authorization: Optional[str] = Header(None),
    x_user_id: Optional[str] = Header(None),
) -> Optional[str]:
    # Optional auth allows anonymity, not impersonation via X-User-ID.
    if not isinstance(authorization, str) or not authorization.startswith("Bearer "):
        return None
    token = authorization[7:].strip()
    if not token:
        return None
    if is_local_token(token):
        try:
            verified_id = validate_local_token(token)
        except LocalAuthError:
            return None
        return _enforce_account_access(_resolve_application_user_id(verified_id))

    if is_cognito_token(token):
        try:
            verified_id = validate_cognito_access_token(token)
        except CognitoAuthError:
            return None
        return _enforce_account_access(_resolve_application_user_id(verified_id))

    return None
