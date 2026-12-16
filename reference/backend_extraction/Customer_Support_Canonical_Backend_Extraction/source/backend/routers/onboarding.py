"""Authenticated endpoints for the onboarding flow."""

import logging

import psycopg2
from fastapi import APIRouter, Depends
from fastapi.concurrency import run_in_threadpool
from fastapi.encoders import jsonable_encoder
from fastapi.responses import JSONResponse
from fastapi.security import (
    HTTPAuthorizationCredentials,
    HTTPBearer,
)

from auth_deps import get_current_user
from repositories.onboarding import (
    OnboardingError,
    complete_onboarding,
    get_onboarding,
    save_onboarding,
)
from repositories.tribe_matching import get_user_tribe_matches
from schemas.onboarding import OnboardingUpdate
from services.tribe_matching import recalculate_tribe_matches


bearer_auth = HTTPBearer(auto_error=False)


async def get_onboarding_user(
    credentials: HTTPAuthorizationCredentials | None = Depends(
        bearer_auth
    ),
):
    authorization = (
        f"Bearer {credentials.credentials}"
        if credentials is not None
        else None
    )

    return await get_current_user(
        authorization=authorization,
        x_user_id=None,
    )


logger = logging.getLogger("healthtribe.onboarding")


router = APIRouter(
    prefix="/api/v1/me/onboarding",
    tags=["Onboarding"],
)


def _error(
    status_code,
    code,
    message,
    fields=None,
):
    return JSONResponse(
        status_code=status_code,
        content={
            "success": False,
            "error": {
                "code": code,
                "message": message,
                "fields": fields or [],
            },
        },
    )


async def _invalidate_cache(user_id):
    try:
        from redis_client import redis_client

        for key in (
            f"user:{user_id}:profile",
            f"user:{user_id}:dashboard_summary",
            f"user:{user_id}:profile:v2",
            f"user:{user_id}:dashboard_summary:v2",
        ):
            await redis_client.delete(key)

    except Exception as exc:
        # Cache failure must not undo a committed save.
        logger.warning(
            "Onboarding cache eviction failed (%s)",
            type(exc).__name__,
        )


async def _execute(
    operation,
    user_id,
    *args,
    write=False,
):
    try:
        result = await run_in_threadpool(
            operation,
            user_id,
            *args,
        )

    except OnboardingError as exc:
        return _error(
            exc.status_code,
            exc.code,
            exc.message,
            exc.fields,
        )

    except psycopg2.IntegrityError as exc:
        logger.error(
            "Onboarding constraint conflict (%s)",
            type(exc).__name__,
        )

        return _error(
            409,
            "ONBOARDING_CONSTRAINT_CONFLICT",
            "The submitted answers conflict with database rules.",
        )

    except psycopg2.Error as exc:
        logger.error(
            "Onboarding storage failure (%s)",
            type(exc).__name__,
        )

        return _error(
            503,
            "ONBOARDING_STORAGE_UNAVAILABLE",
            "Unable to access onboarding storage. Please retry.",
        )

    except Exception as exc:
        logger.error(
            "Onboarding operation failed (%s)",
            type(exc).__name__,
        )

        return _error(
            500,
            "ONBOARDING_OPERATION_FAILED",
            "Unable to process onboarding. Please retry.",
        )

    if write:
        await _invalidate_cache(user_id)

    return JSONResponse(
        status_code=200,
        content=jsonable_encoder({
            "success": True,
            **result,
        }),
    )


@router.get("")
async def read_onboarding(
    user_id: str = Depends(get_onboarding_user),
):
    return await _execute(
        get_onboarding,
        user_id,
    )


@router.patch("")
async def update_onboarding(
    body: OnboardingUpdate,
    user_id: str = Depends(get_onboarding_user),
):
    return await _execute(
        save_onboarding,
        user_id,
        body,
        write=True,
    )


def _complete_with_recommendation(
    user_id: str,
    body: OnboardingUpdate | None,
):
    """
    Complete onboarding, calculate tribe matches,
    persist them, and return all ranked tribe matches.
    """

    result = complete_onboarding(
        user_id,
        body,
    )

    try:
        recalculate_tribe_matches(user_id)

        saved_matches = get_user_tribe_matches(
            user_id
        )

        tribe_matches = []

        for item in saved_matches:
            tribe_matches.append({
                "archetype_key": item["archetype_key"],
                "tribe_id": str(item["tribe_id"]),
                "tribe_name": item["tribe_name"],
                "match_percentage": float(
                    item["match_percentage"]
                ),
                "match_rank": item["match_rank"],
                "recommended": item["match_rank"] == 1,
            })

        result["tribe_matches"] = tribe_matches

    except Exception as exc:
        logger.warning(
            "Tribe matching failed after onboarding (%s)",
            type(exc).__name__,
        )

        result["tribe_matches"] = []

    return result


@router.post("/complete")
async def finish_onboarding(
    body: OnboardingUpdate | None = None,
    user_id: str = Depends(get_onboarding_user),
):
    return await _execute(
        _complete_with_recommendation,
        user_id,
        body,
        write=True,
    )