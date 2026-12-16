from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Optional

from canonical_identity import resolve_canonical_user_id
from repositories.account_lifecycle import (
    cancel_deletion_request,
    create_deletion_request,
    deactivate_account as repo_deactivate_account,
    ensure_lifecycle,
    get_active_deletion_request,
    get_lifecycle,
    reactivate_account as repo_reactivate_account,
)
from repositories.profiles import (
    get_profile,
    update_profile,
)


logger = logging.getLogger("healthtribe.account_lifecycle")


class AccountLifecycleError(Exception):
    """Base exception for account lifecycle operations."""


class InvalidAccountTransition(AccountLifecycleError):
    """Raised when an account lifecycle transition is not allowed."""


class ActiveDeletionRequestExists(AccountLifecycleError):
    """Raised when the user already has an active deletion request."""


class NoPendingDeletionRequest(AccountLifecycleError):
    """Raised when there is no cancellable deletion request."""


def _canonical_user_id(user_id: str) -> str:
    value = str(user_id or "").strip()

    if not value:
        raise AccountLifecycleError("user_id is required")

    return resolve_canonical_user_id(value)


def _compat_profile(user_id: str) -> Optional[dict]:
    """
    Fetch the canonical profile.

    Profile flags remain compatibility fields while account_lifecycle becomes
    the authoritative source of account state.
    """
    try:
        return get_profile(user_id)
    except Exception:
        logger.exception(
            "Failed to fetch compatibility profile for user %s",
            user_id,
        )
        return None


def _update_profile_compatibility(
    user_id: str,
    updates: dict,
) -> None:
    """
    Best-effort compatibility projection into public.profiles.

    Lifecycle tables remain authoritative. A failure here is logged so the
    lifecycle operation itself does not become inconsistent merely because a
    legacy compatibility field could not be updated.
    """
    try:
        update_profile(
            user_id,
            updates,
        )
    except Exception:
        logger.exception(
            "Failed to update account lifecycle compatibility fields "
            "for user %s: %s",
            user_id,
            updates,
        )


def get_account_status(user_id: str) -> dict:
    canonical_user_id = _canonical_user_id(user_id)

    lifecycle = get_lifecycle(canonical_user_id)

    if lifecycle is None:
        lifecycle = ensure_lifecycle(canonical_user_id)

    deletion_request = get_active_deletion_request(
        canonical_user_id
    )

    profile = _compat_profile(canonical_user_id) or {}

    scheduled_at = None
    days_remaining = None

    if deletion_request:
        scheduled_at = deletion_request.get("scheduled_at")

        if scheduled_at:
            try:
                scheduled_dt = datetime.fromisoformat(
                    str(scheduled_at).replace("Z", "+00:00")
                )

                delta = scheduled_dt - datetime.now(timezone.utc)

                days_remaining = max(
                    0,
                    (delta.total_seconds() + 86399) // 86400,
                )

                days_remaining = int(days_remaining)

            except Exception:
                logger.warning(
                    "Unable to calculate deletion grace period for %s",
                    canonical_user_id,
                )

    return {
        "user_id": canonical_user_id,
        "status": lifecycle.get("status", "active"),
        "deactivated_at": lifecycle.get("deactivated_at"),
        "deletion_requested_at": lifecycle.get(
            "deletion_requested_at"
        ),
        "deletion_scheduled_at": lifecycle.get(
            "deletion_scheduled_at"
        ),
        "deletion_cancelled_at": lifecycle.get(
            "deletion_cancelled_at"
        ),
        "deletion_started_at": lifecycle.get(
            "deletion_started_at"
        ),
        "deleted_at": lifecycle.get("deleted_at"),
        "erasure_due_at": lifecycle.get("erasure_due_at"),
        "erasure_completed_at": lifecycle.get(
            "erasure_completed_at"
        ),
        "deletion_reason": lifecycle.get(
            "deletion_reason"
        ),
        "deletion_request": deletion_request,
        "days_until_deletion": days_remaining,

        # Existing Flutter compatibility fields.
        "is_private": bool(
            profile.get("is_private", False)
        ),
        "is_hidden_from_search": bool(
            profile.get("is_hidden_from_search", False)
        ),
        "is_deactivated": (
            lifecycle.get("status") == "deactivated"
        ),
        "is_deleted": (
            lifecycle.get("status")
            in {
                "deleted",
                "erasure_complete",
            }
        ),
        "purge_scheduled_at": scheduled_at,
    }


def deactivate_user_account(
    user_id: str,
    reason: Optional[str] = None,
) -> dict:
    canonical_user_id = _canonical_user_id(user_id)

    lifecycle = get_lifecycle(canonical_user_id)

    if lifecycle is None:
        lifecycle = ensure_lifecycle(canonical_user_id)

    current_status = lifecycle.get("status") or "active"

    if current_status in {
        "deletion_pending",
        "deletion_processing",
        "deleted",
        "erasure_complete",
    }:
        raise InvalidAccountTransition(
            f"Account cannot be deactivated from state "
            f"{current_status}"
        )

    if current_status == "deactivated":
        return lifecycle

    updated = repo_deactivate_account(
        canonical_user_id,
        reason=reason,
    )

    _update_profile_compatibility(
        canonical_user_id,
        {
            "is_deactivated": True,
            "deactivated_at": updated.get(
                "deactivated_at"
            ),
        },
    )

    return updated


def reactivate_user_account(
    user_id: str,
) -> dict:
    canonical_user_id = _canonical_user_id(user_id)

    lifecycle = get_lifecycle(canonical_user_id)

    if lifecycle is None:
        lifecycle = ensure_lifecycle(canonical_user_id)

    current_status = lifecycle.get("status") or "active"

    if current_status == "active":
        return lifecycle

    if current_status != "deactivated":
        raise InvalidAccountTransition(
            f"Account cannot be reactivated from state "
            f"{current_status}"
        )

    updated = repo_reactivate_account(
        canonical_user_id
    )

    _update_profile_compatibility(
        canonical_user_id,
        {
            "is_deactivated": False,
            "deactivated_at": None,
        },
    )

    return updated


def request_account_deletion(
    user_id: str,
    reason: Optional[str] = None,
    request_source: Optional[str] = None,
) -> dict:
    canonical_user_id = _canonical_user_id(user_id)

    lifecycle = get_lifecycle(canonical_user_id)

    if lifecycle is None:
        lifecycle = ensure_lifecycle(canonical_user_id)

    current_status = lifecycle.get("status") or "active"

    if current_status in {
        "deletion_processing",
        "deleted",
        "erasure_complete",
    }:
        raise InvalidAccountTransition(
            f"Account deletion cannot be requested from state "
            f"{current_status}"
        )

    existing_request = get_active_deletion_request(
        canonical_user_id
    )

    if existing_request:
        raise ActiveDeletionRequestExists(
            "An active deletion request already exists"
        )

    try:
        deletion_request = create_deletion_request(
            canonical_user_id,
            reason=reason,
            request_source=request_source,
        )

    except ValueError as exc:
        if "active deletion request" in str(exc).lower():
            raise ActiveDeletionRequestExists(
                "An active deletion request already exists"
            ) from exc

        raise

    _update_profile_compatibility(
        canonical_user_id,
        {
            "is_deleted": False,
            "deletion_requested_at": deletion_request.get(
                "requested_at"
            ),
            "purge_scheduled_at": deletion_request.get(
                "scheduled_at"
            ),
        },
    )

    return {
        "user_id": canonical_user_id,
        "status": "deletion_pending",
        "deletion_request": deletion_request,
        "grace_period_days": 30,
        "erasure_deadline_days": 90,
    }


def cancel_account_deletion(
    user_id: str,
) -> dict:
    canonical_user_id = _canonical_user_id(user_id)

    lifecycle = get_lifecycle(canonical_user_id)

    if lifecycle is None:
        raise NoPendingDeletionRequest(
            "No pending deletion request exists"
        )

    current_status = lifecycle.get("status") or "active"

    if current_status != "deletion_pending":
        raise InvalidAccountTransition(
            f"Deletion cannot be cancelled from state "
            f"{current_status}"
        )

    cancelled = cancel_deletion_request(
        canonical_user_id
    )

    if cancelled is None:
        raise NoPendingDeletionRequest(
            "No pending deletion request exists"
        )

    _update_profile_compatibility(
        canonical_user_id,
        {
            "is_deleted": False,
            "deletion_requested_at": None,
            "purge_scheduled_at": None,
        },
    )

    updated_lifecycle = get_lifecycle(
        canonical_user_id
    )

    return {
        "user_id": canonical_user_id,
        "status": (
            updated_lifecycle.get("status")
            if updated_lifecycle
            else "active"
        ),
        "cancelled_request": cancelled,
    }
