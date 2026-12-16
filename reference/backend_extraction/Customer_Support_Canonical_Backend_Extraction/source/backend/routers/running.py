

from uuid import UUID

from fastapi import (
    APIRouter,
    Depends,
    HTTPException,
    Query,
)

from pydantic import BaseModel, ConfigDict, Field

from auth_deps import get_current_user
from routers.admin import require_admin_role

from schemas.running import (
    RunningStartRequest,
    RunningCompleteRequest,
    RunningSessionResponse,
    RunningSessionDetailsResponse,
)

from repositories.running import (
    RunningSessionConflictError,
)

from services.running_service import (
    start_running_session,
    complete_running_session,
    get_running_history,
    get_running_session_details,
    abort_running_session,
    invalidate_running_session,
)


class RunningInvalidateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    reason: str = Field(min_length=3, max_length=500)


router = APIRouter(
    prefix="/running",
    tags=["Running"]
)


# ==========================================
# API 1 - Start running
# ==========================================

@router.post(
    "/start",
    response_model=RunningSessionResponse
)
def start_run(
    body: RunningStartRequest,
    user_id: str = Depends(get_current_user)
):

    try:

        return start_running_session(
            user_id=user_id,
            request=body
        )

    except RunningSessionConflictError as exc:

        raise HTTPException(
            status_code=409,
            detail=str(exc)
        ) from exc

    except ValueError as exc:

        raise HTTPException(
            status_code=422,
            detail=str(exc)
        ) from exc


# ==========================================
# API 2 - Complete running session
# ==========================================

@router.post(
    "/complete",
    response_model=RunningSessionResponse
)
def complete_run(
    body: RunningCompleteRequest,
    user_id: str = Depends(get_current_user)
):

    try:

        return complete_running_session(
            user_id=user_id,
            request=body
        )

    except RunningSessionConflictError as exc:

        raise HTTPException(
            status_code=409,
            detail=str(exc)
        ) from exc

    except ValueError as exc:

        raise HTTPException(
            status_code=422,
            detail=str(exc)
        ) from exc


# ==========================================
# API 3 - Running history
# ==========================================

@router.get(
    "/history",
    response_model=list[RunningSessionResponse]
)
def running_history(
    limit: int = Query(
        default=20,
        ge=1,
        le=100
    ),
    offset: int = Query(
        default=0,
        ge=0
    ),
    user_id: str = Depends(get_current_user)
):

    return get_running_history(
        user_id=user_id,
        limit=limit,
        offset=offset
    )


# ==========================================
# API 4 - Running details and GPS route
# ==========================================

@router.get(
    "/{session_id}",
    response_model=RunningSessionDetailsResponse
)
def running_details(
    session_id: UUID,
    user_id: str = Depends(get_current_user)
):

    result = get_running_session_details(
        user_id=user_id,
        session_id=session_id
    )

    if result is None:

        raise HTTPException(
            status_code=404,
            detail="Running session not found"
        )

    return result


# ==========================================
# API 5 - Abort running session
# ==========================================

@router.post(
    "/{session_id}/abort",
    response_model=RunningSessionResponse
)
def abort_run(
    session_id: UUID,
    user_id: str = Depends(get_current_user)
):

    try:

        result = abort_running_session(
            user_id=user_id,
            session_id=session_id
        )

        if result is None:
            raise HTTPException(
                status_code=404,
                detail="Running session not found"
            )

        return result

    except RunningSessionConflictError as exc:

        raise HTTPException(
            status_code=409,
            detail=str(exc)
        ) from exc


@router.post("/admin/sessions/{session_id}/invalidate")
def admin_invalidate_run(
    session_id: UUID,
    body: RunningInvalidateRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        result = invalidate_running_session(
            session_id=session_id,
            admin_id=str(admin_id),
            reason=body.reason,
        )
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc

    if result is None:
        raise HTTPException(status_code=404, detail="Running session not found")
    return result
