"""User-facing Dynamic Discovery service layer (Phase 4)."""
from __future__ import annotations

from typing import Any

from starlette.concurrency import run_in_threadpool

from canonical_identity import CanonicalIdentityLookupError, resolve_many_to_canonical_strict
from repositories import discovery as repo
from repositories import discovery_engine as engine_repo
from services import discovery_engine as engine_svc


def _canonical_viewer(viewer_id: str) -> str:
    try:
        return resolve_many_to_canonical_strict([viewer_id])[viewer_id]
    except CanonicalIdentityLookupError as exc:
        raise repo.DiscoveryValidationError(
            "Viewer canonical identity unavailable", status_code=503
        ) from exc


async def list_active_filters(cache: Any, viewer_id: str) -> dict[str, Any]:
    """List active non-deleted filter tabs; caches ONLY non-personalized tab metadata."""
    _canonical_viewer(viewer_id)

    if cache is not None and getattr(cache.settings, "enabled", False) and cache.client is not None:
        cache_key = cache.keys.discovery_filters_active()
        cached = await cache.get_json(cache_key)
        if isinstance(cached, list):
            return {"filters": cached}
        filters = await run_in_threadpool(repo.list_active_filters)
        await cache.put_json(cache_key, filters, ttl_seconds=60)
        return {"filters": filters}

    filters = await run_in_threadpool(repo.list_active_filters)
    return {"filters": filters}


async def get_filter_content(
    viewer_id: str,
    filter_id: str,
    *,
    page: int = 1,
    limit: int = 20,
) -> dict[str, Any]:
    """Evaluate an active filter for an authenticated canonical viewer."""
    canonical_viewer = _canonical_viewer(viewer_id)
    flt = await run_in_threadpool(repo.get_active_filter_for_evaluation, filter_id)
    res = await engine_svc.evaluate_filter_for_user(
        filter_config=flt,
        viewer_id=canonical_viewer,
        page=page,
        limit=limit,
    )
    return {
        "filter_id": flt["id"],
        "filter_name": flt["name"],
        "content_type": flt["content_type"],
        "items": res["items"],
        "page": res["page"],
        "limit": res["limit"],
        "has_more": res["has_more"],
    }


async def get_latest_story_for_profile(
    *,
    viewer_id: str,
    target_user_id: str,
) -> dict[str, Any]:
    """Revalidate click-time story access for a target profile."""
    canonical_viewer = _canonical_viewer(viewer_id)
    try:
        canonical_target = resolve_many_to_canonical_strict([target_user_id])[target_user_id]
    except CanonicalIdentityLookupError as exc:
        raise repo.DiscoveryFilterNotFound("Profile not found") from exc

    state = await run_in_threadpool(
        engine_repo.get_profile_story_access_state,
        target_user_id=canonical_target,
        viewer_id=canonical_viewer,
    )
    if state["status"] == "NOT_FOUND":
        raise repo.DiscoveryFilterNotFound("Profile not found")
    if state["status"] == "FORBIDDEN":
        raise repo.DiscoveryError(
            "DISCOVERY_PROFILE_FORBIDDEN",
            "You do not have permission to view stories for this profile",
            status_code=403,
        )

    raw_story = state["story"]
    story = (
        engine_svc._normalize_card("STORY", raw_story, include_admin_meta=False)
        if raw_story is not None
        else None
    )
    return {
        "profile_id": canonical_target,
        "has_story": story is not None,
        "story": story,
    }
