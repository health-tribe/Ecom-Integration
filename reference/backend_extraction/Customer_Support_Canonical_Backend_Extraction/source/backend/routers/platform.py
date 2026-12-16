import logging
import time

from fastapi import APIRouter, HTTPException, Query
from pydantic import BaseModel, Field
from typing import Optional

from database import service_client
from repositories.reviews import get_approved_reviews
from repositories.registration_campaigns import get_active_registration_campaigns, get_registration_campaign_by_slug
from repositories.platform_settings import get_platform_settings_rows
from repositories.community_compat import final_db_table

logger = logging.getLogger("healthtribe.platform")

router = APIRouter()


class PublicReviewCreate(BaseModel):
    reviewer_name: str = Field(min_length=1, max_length=200)
    review_text: str = Field(min_length=1, max_length=5000)
    rating: int = Field(ge=1, le=5)


# Simple TTL cache for platform settings (rarely changes, hit on every app launch)
_settings_cache = {"data": None, "expires_at": 0}
_SETTINGS_TTL = 300  # 5 minutes


@router.get("/settings")
def get_platform_settings(keys: Optional[str] = None):
    """Get platform settings. Optionally filter by comma-separated keys."""
    now = time.time()
    if _settings_cache["data"] is not None and now < _settings_cache["expires_at"]:
        all_settings = _settings_cache["data"]
    else:
        rows = get_platform_settings_rows()
        if not rows:
            return {}
        all_settings = {row["key"]: row["value"] for row in rows}
        _settings_cache["data"] = all_settings
        _settings_cache["expires_at"] = now + _SETTINGS_TTL

    if keys:
        requested_keys = [k.strip() for k in keys.split(",") if k.strip()]
        return {k: all_settings.get(k) for k in requested_keys if k in all_settings}

    return all_settings


@router.post("/reviews", status_code=201)
def submit_review(body: PublicReviewCreate):
    result = (
        final_db_table("reviews")
        .insert(
            {
                "reviewer_name": body.reviewer_name.strip(),
                "review_text": body.review_text.strip(),
                "rating": body.rating,
                "is_approved": False,
                "is_verified": False,
            }
        )
        .execute()
    )

    if not result.data:
        raise HTTPException(
            status_code=500,
            detail="Failed to submit review",
        )

    return result.data[0]


@router.get("/reviews")
def get_reviews(limit: int = Query(20, ge=1, le=100)):
    """Get approved reviews."""
    return get_approved_reviews(limit)


@router.get("/campaigns/active")
def get_active_campaigns():
    """Get active registration campaigns."""
    return get_active_registration_campaigns()


@router.get("/campaign/{slug}")
def get_campaign_by_slug(slug: str):
    """Get campaign detail by slug."""
    campaign = get_registration_campaign_by_slug(slug)
    if not campaign:
        raise HTTPException(status_code=404, detail="Campaign not found")
    return campaign
