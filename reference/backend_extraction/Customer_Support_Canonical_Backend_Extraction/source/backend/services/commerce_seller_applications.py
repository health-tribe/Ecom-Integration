"""Service layer for Phase O.3C — Seller Registration Application Foundation."""
from __future__ import annotations

from typing import Any, Optional

from starlette.concurrency import run_in_threadpool

from repositories import commerce_seller_applications as repo
from services.commerce_inventory import _canonical_user_id


async def get_active_published_form(form_code: str = "seller_registration") -> dict[str, Any]:
    return await run_in_threadpool(repo.get_active_published_form, form_code)


async def get_pinned_application_form(application_id: str, user_id: str) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(repo.get_pinned_application_form, application_id, canonical_user)


async def create_application(
    user_id: str,
    *,
    form_code: str = "seller_registration",
    initial_answers: Optional[dict[str, Any]] = None,
) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(
        repo.create_application,
        canonical_user,
        form_code=form_code,
        initial_answers=initial_answers,
    )


async def list_applicant_applications(
    user_id: str,
    *,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(
        repo.list_applicant_applications,
        canonical_user,
        limit=limit,
        offset=offset,
    )


async def get_applicant_application(application_id: str, user_id: str) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(repo.get_applicant_application, application_id, canonical_user)


async def update_draft_application(
    application_id: str,
    user_id: str,
    *,
    expected_version: int,
    partial_answers: dict[str, Any],
) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(
        repo.update_draft_application,
        application_id,
        canonical_user,
        expected_version=expected_version,
        partial_answers=partial_answers,
    )


async def validate_application(application_id: str, user_id: str) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(repo.validate_application, application_id, canonical_user)


async def submit_application(
    application_id: str,
    user_id: str,
    *,
    expected_version: int,
) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(
        repo.submit_application,
        application_id,
        canonical_user,
        expected_version=expected_version,
    )


async def list_application_audit_logs(
    application_id: str,
    user_id: str,
    *,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(
        repo.list_application_audit_logs,
        application_id,
        canonical_user,
        limit=limit,
        offset=offset,
    )
