from repositories.community_compat import final_db_table
import logging
import time

from fastapi import APIRouter, HTTPException, Depends, Query, UploadFile, File, Form
from pydantic import BaseModel, Field, field_validator
from typing import Optional, List, Dict, Any

logger = logging.getLogger("healthtribe.nutrition")
from datetime import datetime, timezone
import base64
import json
import re
import uuid as uuid_mod

from auth_deps import get_current_user
from canonical_identity import get_linked_user_ids
from fastapi.responses import RedirectResponse
from storage_service import (
    delete_object,
    extract_object_path,
    get_object_bytes,
    is_not_found,
    normalize_private_asset_reference,
    presigned_get_url,
    private_asset_api_url,
    put_object_bytes,
    storage_key,
)
from services.moderation_media import validate_media_signature
from repositories.nutrition import (
    list_diary_entries as list_diary_entries_from_rds,
    get_nutrition_goals as get_nutrition_goals_from_rds,
    list_conversations as list_conversations_from_rds,
    get_conversation as get_conversation_from_rds,
    list_conversation_messages as list_conversation_messages_from_rds,
)

from redis_client import redis_client
from enums import MealType
from routers.health import gemini_client, _require_gemini, ALLOWED_IMAGE_TYPES, MAX_IMAGE_SIZE, GEMINI_MODEL
from google.genai import types as genai_types
from repositories.nutrition import nutrition_table
from services.official_challenge_activity import reconcile_nutrition_diary_challenges

router = APIRouter()

NUTRITION_IMAGE_BUCKET = "nutrition-images"


def _is_safe_object_path(object_path: str) -> bool:
    cleaned = (object_path or "").strip()
    if not cleaned or "\\" in cleaned or cleaned.startswith("/"):
        return False
    return ".." not in cleaned.split("/")


def _is_linked_owner_path(object_path: str, user_id: str) -> bool:
    if not _is_safe_object_path(object_path):
        return False
    linked_ids = {str(uid) for uid in get_linked_user_ids(user_id)}
    return any(object_path.startswith(f"{uid}/") for uid in linked_ids)


def _normalize_nutrition_image_url(value: Optional[str]) -> Optional[str]:
    if not value:
        return value
    return normalize_private_asset_reference(value, NUTRITION_IMAGE_BUCKET)


def _to_portable_nutrition_image_ref(value: Optional[str], user_id: str) -> Optional[str]:
    if not value:
        return value
    object_path = extract_object_path(value, NUTRITION_IMAGE_BUCKET)
    if not object_path:
        return value
    if not _is_linked_owner_path(object_path, user_id):
        raise HTTPException(status_code=403, detail="Not authorized to use this nutrition image")
    return storage_key(NUTRITION_IMAGE_BUCKET, object_path)


def _cleanup_unreferenced_nutrition_image(image_ref: Optional[str]) -> None:
    if not image_ref:
        return
    object_path = extract_object_path(image_ref, NUTRITION_IMAGE_BUCKET)
    if not object_path or not _is_safe_object_path(object_path):
        return
    candidate_refs = list({
        object_path,
        storage_key(NUTRITION_IMAGE_BUCKET, object_path),
        private_asset_api_url(NUTRITION_IMAGE_BUCKET, object_path),
        str(image_ref).strip(),
    })
    try:
        from repositories.profiles import _get_connection

        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT 1 FROM public.nutrition_diary WHERE image_url = ANY(%s) LIMIT 1",
                    (candidate_refs,),
                )
                if cur.fetchone() is not None:
                    return
                cur.execute(
                    "SELECT 1 FROM public.ai_inferences WHERE image_url = ANY(%s) LIMIT 1",
                    (candidate_refs,),
                )
                if cur.fetchone() is not None:
                    return
        finally:
            conn.close()
        delete_object(NUTRITION_IMAGE_BUCKET, object_path, private=True)
    except Exception as exc:
        logger.warning("Post-commit nutrition image cleanup failed for %s: %s", object_path, exc)

UUID_PATTERN = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
    re.IGNORECASE,
)


def validate_uuid(val: str, name: str = "ID"):
    if not UUID_PATTERN.match(val):
        raise HTTPException(status_code=400, detail=f"Invalid {name}: {val}")


# --- Pydantic Models ---

class FoodItemCreate(BaseModel):
    name: str = Field(min_length=1, max_length=200)
    calories: float = 0
    protein: float = 0
    carbs: float = 0
    fat: float = 0
    fiber: float = 0
    icon: Optional[str] = None


class DiaryEntryCreate(BaseModel):
    meal_type: MealType
    date: Optional[str] = None  # ISO date (YYYY-MM-DD), defaults to today
    food_item: FoodItemCreate
    source: str = "manual"
    image_url: Optional[str] = None
    inference_id: Optional[str] = None

    @field_validator("inference_id")
    @classmethod
    def validate_inference_id(cls, v):
        if v and not UUID_PATTERN.match(v):
            raise ValueError("inference_id must be a UUID")
        return v

    @field_validator("date")
    @classmethod
    def validate_date(cls, v):
        if v:
            try:
                datetime.strptime(v, "%Y-%m-%d")
            except ValueError:
                raise ValueError("date must be YYYY-MM-DD format")
        return v

    @field_validator("source")
    @classmethod
    def validate_source(cls, v):
        if v not in ("manual", "ai_scan", "search", "voice"):
            raise ValueError("source must be manual, ai_scan, search, or voice")
        return v


class InferenceFeedbackCreate(BaseModel):
    feedback_type: str = "correction"
    correction_text: str = Field(min_length=1, max_length=1000)

    @field_validator("feedback_type")
    @classmethod
    def validate_feedback_type(cls, v):
        if v != "correction":
            raise ValueError("feedback_type must be correction")
        return v


class DiaryEntryUpdate(BaseModel):
    meal_type: Optional[MealType] = None
    date: Optional[str] = None
    name: Optional[str] = Field(None, max_length=200)
    calories: Optional[float] = None
    protein: Optional[float] = None
    carbs: Optional[float] = None
    fat: Optional[float] = None
    fiber: Optional[float] = None
    icon: Optional[str] = None

    @field_validator("date")
    @classmethod
    def validate_date(cls, v):
        if v:
            try:
                datetime.strptime(v, "%Y-%m-%d")
            except ValueError:
                raise ValueError("date must be YYYY-MM-DD format")
        return v


class NutritionGoalUpdate(BaseModel):
    daily_calories: Optional[float] = None
    daily_protein: Optional[float] = None
    daily_carbs: Optional[float] = None
    daily_fat: Optional[float] = None
    daily_fiber: Optional[float] = None


class VoiceParseRequest(BaseModel):
    text: str


# --- Helpers ---

async def _invalidate_nutrition_cache(user_id: str):
    """Invalidate all cached nutrition data for a user."""
    try:
        async for key in redis_client.scan_iter(match=f"user:{user_id}:nutrition:*"):
            await redis_client.delete(key)
    except Exception as e:
        logger.warning(f"Redis nutrition cache eviction error: {e}")


def _today():
    return datetime.now(timezone.utc).strftime("%Y-%m-%d")


def _strip_json_fences(text: str) -> str:
    """Strip markdown code fences from AI response."""
    text = text.strip()
    if text.startswith("```"):
        text = text.split("\n", 1)[1] if "\n" in text else text[3:]
    if text.endswith("```"):
        text = text[:-3]
    if text.startswith("json"):
        text = text[4:]
    return text.strip()


async def _upload_nutrition_image(contents: bytes, content_type: str, user_id: str) -> tuple[str, str]:
    """Upload a scanned nutrition image to private S3 and return its API URL."""
    ext_map = {
        "image/jpeg": "jpg",
        "image/png": "png",
        "image/webp": "webp",
        "image/gif": "gif",
    }
    ext = ext_map.get(content_type, "jpg")
    object_path = f"{user_id}/{datetime.now(timezone.utc).strftime('%Y/%m/%d')}/{uuid_mod.uuid4().hex}.{ext}"

    try:
        put_object_bytes(
            NUTRITION_IMAGE_BUCKET,
            object_path,
            contents,
            content_type,
            private=True,
        )
    except Exception as error:
        logger.error("Nutrition image upload failed for %s: %s", object_path, error)
        raise HTTPException(status_code=500, detail="Nutrition image upload failed. Please try again.")

    return (
        private_asset_api_url(NUTRITION_IMAGE_BUCKET, object_path),
        object_path,
    )


@router.get("/images/file/{object_path:path}")
def get_nutrition_image(object_path: str, user_id: str = Depends(get_current_user)):
    """Deliver only the authenticated user's private nutrition images."""
    if "\\" in object_path or ".." in object_path.split("/"):
        raise HTTPException(status_code=403, detail="Not authorized to access this nutrition image")
    resolved = extract_object_path(object_path, NUTRITION_IMAGE_BUCKET) or object_path
    normalized = resolved.lstrip("/")
    if not _is_linked_owner_path(normalized, user_id):
        raise HTTPException(status_code=403, detail="Not authorized to access this nutrition image")

    try:
        signed_url = presigned_get_url(
            NUTRITION_IMAGE_BUCKET,
            normalized,
            private=True,
            expires_in=300,
        )
        return RedirectResponse(url=signed_url, status_code=307)
    except Exception as error:
        if is_not_found(error):
            raise HTTPException(status_code=404, detail="Nutrition image not found")
        logger.error("Nutrition image delivery failed for %s: %s", normalized, error)
        raise HTTPException(status_code=500, detail="Failed to load nutrition image")


# =============================================
# DIARY CRUD
# =============================================

def _reconcile_nutrition_after_write(
    user_id: str,
    target_dates: list[str],
    *,
    known_inferences: dict[str, dict[str, Any]] | None = None,
) -> None:
    """Best-effort inline challenge reconciliation with 1 immediate retry."""
    for target_date in target_dates:
        if not target_date:
            continue
        for attempt in (1, 2):
            try:
                reconcile_nutrition_diary_challenges(
                    user_id=user_id,
                    target_date=target_date,
                    known_inferences=known_inferences,
                )
                from services.achievement_engine import trigger_automatic_achievement_evaluation
                trigger_automatic_achievement_evaluation(
                    str(user_id),
                    event_type="ACTIVITY_SYNC",
                    source_type="NUTRITION_DIARY",
                )
                break
            except Exception as exc:
                if attempt == 1:
                    logger.warning(
                        "Challenge reconciliation attempt 1 failed for %s (%s); retrying: %s",
                        user_id,
                        target_date,
                        exc,
                    )
                else:
                    logger.warning(
                        "Challenge reconciliation failed after retry for %s (%s): %s",
                        user_id,
                        target_date,
                        exc,
                    )


@router.post("/diary", status_code=201)
async def create_diary_entry(body: DiaryEntryCreate, user_id: str = Depends(get_current_user)):
    """Add a food entry to the nutrition diary."""
    try:
        entry_date = body.date or _today()
        data = {
            "user_id": user_id,
            "date": entry_date,
            "meal_type": body.meal_type.value,
            "name": body.food_item.name.strip(),
            "calories": body.food_item.calories,
            "protein": body.food_item.protein,
            "carbs": body.food_item.carbs,
            "fat": body.food_item.fat,
            "fiber": body.food_item.fiber,
            "icon": body.food_item.icon,
            "source": body.source,
            "image_url": _to_portable_nutrition_image_ref(body.image_url, user_id),
        }
        inference = None
        if body.inference_id:
            # Validate ownership before the first persistent write. A bad
            # inference reference must not produce a partly saved meal.
            inference_res = (
                final_db_table("ai_inferences")
                .select("id, user_id, session_id, rerun_number, original_inference_id, inference_type, status, created_at")
                .eq("id", body.inference_id)
                .in_("user_id", get_linked_user_ids(user_id))
                .limit(1)
                .execute()
            )
            if not inference_res.data:
                raise HTTPException(status_code=400, detail="Invalid inference_id for this user")
            inference = inference_res.data[0]

        res = nutrition_table("nutrition_diary").insert(data).execute()
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to create diary entry")

        created_entry = res.data[0]
        known_inferences = None
        if inference is not None:
            known_inferences = {str(created_entry.get("id") or ""): inference}
            _persist_user_event_best_effort({
                "id": str(uuid_mod.uuid4()),
                "user_id": user_id,
                "session_id": inference.get("session_id"),
                "inference_id": body.inference_id,
                "event_type": "nutrition.meal.logged",
                "entity_type": "nutrition_diary",
                "entity_id": str(created_entry.get("id") or ""),
                "event_data": {
                    "meal_type": body.meal_type.value,
                    "source": body.source,
                    "corrected": int(inference.get("rerun_number") or 0) > 0,
                    "rerun_number": int(inference.get("rerun_number") or 0),
                    "food_name": body.food_item.name.strip(),
                },
                "source": "nutrition.diary",
            })

        _reconcile_nutrition_after_write(
            user_id,
            [entry_date],
            known_inferences=known_inferences,
        )

        await _invalidate_nutrition_cache(user_id)
        if created_entry.get("image_url"):
            created_entry["image_url"] = _normalize_nutrition_image_url(created_entry.get("image_url"))
        return created_entry
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Create diary entry error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to create diary entry")


@router.get("/diary")
async def get_diary_entries(
    date: Optional[str] = Query(None, description="ISO date YYYY-MM-DD, defaults to today"),
    user_id: str = Depends(get_current_user),
):
    """Get all food entries for a given date, grouped by meal type."""
    entry_date = date or _today()
    cache_key = f"user:{user_id}:nutrition:diary:{entry_date}"

    try:
        cached_data = await redis_client.get(cache_key)
        if cached_data:
            return json.loads(cached_data)
    except Exception as e:
        logger.warning(f"Redis cache read error: {e}")

    try:
        linked_user_ids = get_linked_user_ids(user_id)
        entries = []

        for linked_user_id in linked_user_ids:
            entries.extend(
                list_diary_entries_from_rds(linked_user_id, entry_date)
            )

        unique_entries = {}
        for entry in entries:
            unique_entries[str(entry.get("id") or f"legacy:{len(unique_entries)}")] = entry

        meals = {"breakfast": [], "lunch": [], "dinner": [], "snacks": []}
        for entry in unique_entries.values():
            if entry.get("image_url"):
                entry["image_url"] = _normalize_nutrition_image_url(entry.get("image_url"))
            mt = entry.get("meal_type", "snacks")
            if mt in meals:
                meals[mt].append(entry)

        result = {"date": entry_date, "meals": meals}

        try:
            await redis_client.setex(cache_key, 300, json.dumps(result))
        except Exception as e:
            logger.warning(f"Redis cache write error: {e}")

        return result
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Get diary entries error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to fetch diary entries")
@router.put("/diary/{entry_id}")
async def update_diary_entry(
    entry_id: str,
    body: DiaryEntryUpdate,
    user_id: str = Depends(get_current_user),
):
    """Update a diary entry (partial update)."""
    validate_uuid(entry_id, "entry_id")
    try:
        # Check ownership
        existing = nutrition_table("nutrition_diary") \
            .select("id, user_id, date, image_url") \
            .eq("id", entry_id) \
            .execute()
        if not existing.data:
            raise HTTPException(status_code=404, detail="Diary entry not found")
        if str(existing.data[0]["user_id"]) not in set(
            get_linked_user_ids(user_id)
        ):
            raise HTTPException(
                status_code=403,
                detail="Not your diary entry",
            )

        update_data = {k: v for k, v in body.model_dump().items() if v is not None}
        if "image_url" in update_data:
            update_data["image_url"] = _to_portable_nutrition_image_ref(update_data["image_url"], user_id)
        if "meal_type" in update_data:
            update_data["meal_type"] = update_data["meal_type"].value if hasattr(update_data["meal_type"], "value") else update_data["meal_type"]
        if not update_data:
            raise HTTPException(status_code=400, detail="No fields to update")

        update_data["updated_at"] = datetime.now(timezone.utc).isoformat()
        res = nutrition_table("nutrition_diary") \
            .update(update_data) \
            .eq("id", entry_id) \
            .execute()
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to update diary entry")

        old_date = existing.data[0].get("date")
        new_date = res.data[0].get("date") or old_date
        dates_to_reconcile = []
        if old_date:
            dates_to_reconcile.append(old_date)
        if new_date and new_date not in dates_to_reconcile:
            dates_to_reconcile.append(new_date)
        _reconcile_nutrition_after_write(user_id, dates_to_reconcile)

        await _invalidate_nutrition_cache(user_id)
        updated_entry = res.data[0]
        if updated_entry.get("image_url"):
            updated_entry["image_url"] = _normalize_nutrition_image_url(updated_entry.get("image_url"))
        return updated_entry
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Update diary entry error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to update diary entry")


@router.delete("/diary/{entry_id}")
async def delete_diary_entry(entry_id: str, user_id: str = Depends(get_current_user)):
    """Delete a diary entry."""
    validate_uuid(entry_id, "entry_id")
    try:
        existing = nutrition_table("nutrition_diary") \
            .select("id, user_id, date, image_url") \
            .eq("id", entry_id) \
            .execute()
        if not existing.data:
            raise HTTPException(status_code=404, detail="Diary entry not found")
        if str(existing.data[0]["user_id"]) not in set(
            get_linked_user_ids(user_id)
        ):
            raise HTTPException(
                status_code=403,
                detail="Not your diary entry",
            )

        nutrition_table("nutrition_diary").delete().eq("id", entry_id).execute()
        entry_date = existing.data[0].get("date")
        if entry_date:
            _reconcile_nutrition_after_write(user_id, [entry_date])
        await _invalidate_nutrition_cache(user_id)
        _cleanup_unreferenced_nutrition_image(existing.data[0].get("image_url"))
        return {"status": "deleted", "entry_id": entry_id}
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Delete diary entry error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to delete diary entry")


# =============================================
# DAILY SUMMARY
# =============================================

@router.get("/summary")
async def get_daily_summary(
    date: Optional[str] = Query(None, description="ISO date YYYY-MM-DD, defaults to today"),
    user_id: str = Depends(get_current_user),
):
    """Get daily nutrition summary with totals and goal comparison."""
    entry_date = date or _today()
    cache_key = f"user:{user_id}:nutrition:summary:{entry_date}"

    try:
        cached_data = await redis_client.get(cache_key)
        if cached_data:
            return json.loads(cached_data)
    except Exception as e:
        logger.warning(f"Redis cache read error: {e}")

    try:
        linked_user_ids = get_linked_user_ids(user_id)
        entries = []

        for linked_user_id in linked_user_ids:
            entries.extend(
                list_diary_entries_from_rds(linked_user_id, entry_date)
            )

        total_calories = sum(e.get("calories", 0) for e in entries)
        total_protein = sum(e.get("protein", 0) for e in entries)
        total_carbs = sum(e.get("carbs", 0) for e in entries)
        total_fat = sum(e.get("fat", 0) for e in entries)
        total_fiber = sum(e.get("fiber", 0) for e in entries)

        goals = get_nutrition_goals_from_rds(user_id) or {}

        if not goals:
            for linked_user_id in linked_user_ids:
                if linked_user_id == user_id:
                    continue

                goals = (
                    get_nutrition_goals_from_rds(linked_user_id)
                    or {}
                )

                if goals:
                    break

        meals = {"breakfast": [], "lunch": [], "dinner": [], "snacks": []}
        for entry in entries:
            mt = entry.get("meal_type", "snacks")
            if mt in meals:
                meals[mt].append(entry)

        summary_data = {
            "date": entry_date,
            "total_calories": total_calories,
            "total_protein": total_protein,
            "total_carbs": total_carbs,
            "total_fat": total_fat,
            "total_fiber": total_fiber,
            "goal_calories": goals.get("daily_calories", 2500),
            "goal_protein": goals.get("daily_protein"),
            "goal_carbs": goals.get("daily_carbs"),
            "goal_fat": goals.get("daily_fat"),
            "goal_fiber": goals.get("daily_fiber"),
            "meals": meals,
        }

        try:
            await redis_client.setex(cache_key, 300, json.dumps(summary_data))
        except Exception as e:
            logger.warning(f"Redis cache write error: {e}")

        return summary_data
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Get daily summary error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to fetch daily summary")

# =============================================
# NUTRITION GOALS
# =============================================

@router.get("/goals")
async def get_nutrition_goals(user_id: str = Depends(get_current_user)):
    """Get user's daily nutrition goals."""
    cache_key = f"user:{user_id}:nutrition:goals"

    try:
        cached_data = await redis_client.get(cache_key)
        if cached_data:
            return json.loads(cached_data)
    except Exception as e:
        logger.warning(f"Redis cache read error: {e}")

    try:
        goals_data = get_nutrition_goals_from_rds(user_id)

        if not goals_data:
            for linked_user_id in get_linked_user_ids(user_id):
                if linked_user_id == user_id:
                    continue

                goals_data = get_nutrition_goals_from_rds(
                    linked_user_id
                )

                if goals_data:
                    break

        goals_data = goals_data or {
            "user_id": user_id,
            "daily_calories": 2500,
            "daily_protein": None,
            "daily_carbs": None,
            "daily_fat": None,
            "daily_fiber": None,
        }

        try:
            await redis_client.setex(cache_key, 300, json.dumps(goals_data))
        except Exception as e:
            logger.warning(f"Redis cache write error: {e}")

        return goals_data
    except Exception as e:
        logger.error("Get nutrition goals error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to fetch nutrition goals")
@router.put("/goals")
async def update_nutrition_goals(body: NutritionGoalUpdate, user_id: str = Depends(get_current_user)):
    """Create or update daily nutrition goals."""
    try:
        update_data = {k: v for k, v in body.model_dump().items() if v is not None}
        if not update_data:
            raise HTTPException(status_code=400, detail="No fields to update")

        update_data["user_id"] = user_id
        update_data["updated_at"] = datetime.now(timezone.utc).isoformat()

        res = nutrition_table("nutrition_goals") \
            .upsert(update_data, on_conflict="user_id") \
            .execute()

        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to update goals")

        await _invalidate_nutrition_cache(user_id)
        updated_entry = res.data[0]
        if updated_entry.get("image_url"):
            updated_entry["image_url"] = _normalize_nutrition_image_url(updated_entry.get("image_url"))
        return updated_entry
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Update nutrition goals error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to update nutrition goals")


# =============================================
# FOOD SEARCH / AUTOCOMPLETE
# =============================================

@router.get("/food-search")
def food_search(
    q: str = Query(..., min_length=2, max_length=100, description="Search query"),
    user_id: str = Depends(get_current_user),
):
    """Search for food items with nutritional data. AI-powered with caching."""
    cached: List[Dict[str, Any]] = []
    try:
        query = q.strip().lower()

        # Search cache first
        cache_res = nutrition_table("food_items_cache") \
            .select("name, calories, protein, carbs, fat, fiber, serving_description") \
            .ilike("name", f"%{query}%") \
            .limit(10) \
            .execute()

        cached = cache_res.data or []

        # If enough cached results, return them
        if len(cached) >= 3:
            return {"results": cached, "source": "cache"}

        # Otherwise, ask AI for suggestions
        client = _require_gemini()

        prompt = f"""Return a JSON array of 5 common food items matching "{query}".
Each item must have exactly these fields:
{{"name": "food name", "calories": number, "protein": number, "carbs": number, "fat": number, "fiber": number, "serving_description": "e.g. 1 cup (240g)"}}

Values should be per standard serving in kcal and grams.
Return ONLY a valid JSON array, no markdown, no explanation."""

        response = client.models.generate_content(
            model=GEMINI_MODEL,
            contents=prompt,
        )

        ai_text = _strip_json_fences(response.text or "")
        ai_items = json.loads(ai_text)

        if not isinstance(ai_items, list):
            ai_items = []

        # Cache new items (ignore duplicates)
        for item in ai_items:
            try:
                nutrition_table("food_items_cache") \
                    .upsert({
                        "name": item.get("name", "").lower().strip(),
                        "calories": item.get("calories", 0),
                        "protein": item.get("protein", 0),
                        "carbs": item.get("carbs", 0),
                        "fat": item.get("fat", 0),
                        "fiber": item.get("fiber", 0),
                        "serving_description": item.get("serving_description"),
                    }, on_conflict="name") \
                    .execute()
            except Exception as e:
                logger.debug("Cache upsert skipped for %s: %s", item.get("name", ""), e)

        # Merge cached + AI results, deduplicate by name
        seen = {c["name"].lower() for c in cached}
        merged = list(cached)
        for item in ai_items:
            name_lower = item.get("name", "").lower().strip()
            if name_lower not in seen:
                seen.add(name_lower)
                merged.append(item)

        return {"results": merged[:10], "source": "ai" if ai_items else "cache"}

    except HTTPException:
        raise
    except json.JSONDecodeError:
        return {"results": cached, "source": "cache", "ai_error": "Failed to parse AI response"}
    except Exception as e:
        logger.error("Food search error: %s", e)
        raise HTTPException(status_code=500, detail="Food search failed")


# =============================================
# AI FOOD IMAGE SCAN (STRUCTURED)
# =============================================

SCAN_FOOD_PROMPT = """Analyze this food image and return ONLY a valid JSON object with this exact structure:
{
  "items": [
    {"name": "food name", "calories": 0, "protein": 0, "carbs": 0, "fat": 0, "fiber": 0, "serving_description": "e.g. 1 medium bowl (~220 g)"}
  ],
  "total": {"calories": 0, "protein": 0, "carbs": 0, "fat": 0, "fiber": 0}
}

Rules:
- Identify each distinct food item visible in the image.
- Estimate the ACTUAL visible portion of each food item.
- Do NOT assume a generic 100 g serving.
- Calories and macros must correspond to the estimated visible portion.
- "serving_description" must contain a useful estimated quantity.
- For solid or semi-solid foods, use descriptions such as:
  "1 medium bowl (~220 g)", "1 cup (~180 g)",
  "2 pieces (~70 g total)", or "1 medium plate (~350 g)".
- For liquids, use descriptions such as:
  "1 glass (~250 ml)" or "1 cup (~200 ml)".
- For countable foods, include count plus estimated total weight where possible.
- Never return only "1 serving" when bowl, cup, glass, piece, grams,
  millilitres, or another meaningful portion can reasonably be estimated.
- If the exact portion cannot be known from the image, provide a reasonable
  visual estimate and make that estimate explicit in "serving_description".
- "total" sums all items.
- If this is NOT a food image, return exactly: {"error": "not_food"}
- Return ONLY valid JSON, no markdown code fences, no explanation.
- These are estimates. Be as accurate as possible based on visible portion sizes."""


AI_NUTRITION_PROMPT_VERSION = "scan-food-v1"


def _persist_ai_inference_best_effort(payload: Dict[str, Any]) -> None:
    """Persist AI inference provenance without making food scan availability depend on telemetry."""
    try:
        final_db_table("ai_inferences").insert(payload).execute()
    except Exception as exc:
        logger.warning("AI inference persistence failed: %s", exc)


def _persist_user_event_best_effort(payload: Dict[str, Any]) -> None:
    """Persist a canonical user event without failing the user-facing request."""
    try:
        final_db_table("user_events").insert(payload).execute()
    except Exception as exc:
        logger.warning("User event persistence failed: %s", exc)


def _get_owned_inference(inference_id: str, user_id: str) -> Dict[str, Any]:
    validate_uuid(inference_id, "inference_id")
    res = (
        final_db_table("ai_inferences")
        .select("*")
        .eq("id", inference_id)
        .eq("user_id", user_id)
        .limit(1)
        .execute()
    )
    if not res.data:
        raise HTTPException(status_code=404, detail="Inference not found")
    return res.data[0]


@router.post("/inference/{inference_id}/feedback")
def submit_inference_feedback(
    inference_id: str,
    body: InferenceFeedbackCreate,
    user_id: str = Depends(get_current_user),
):
    inference = _get_owned_inference(inference_id, user_id)
    event_id = str(uuid_mod.uuid4())

    final_db_table("user_events").insert({
        "id": event_id,
        "user_id": user_id,
        "session_id": inference.get("session_id"),
        "inference_id": inference_id,
        "event_type": "nutrition.scan.feedback",
        "entity_type": "ai_inference",
        "entity_id": inference_id,
        "event_data": {
            "feedback_type": body.feedback_type,
            "correction_text": body.correction_text.strip(),
        },
        "source": "nutrition.result-correction",
    }).execute()

    return {
        "success": True,
        "event_id": event_id,
        "session_id": inference.get("session_id"),
        "inference_id": inference_id,
    }


@router.post("/inference/{inference_id}/rerun")
def rerun_nutrition_inference(
    inference_id: str,
    user_id: str = Depends(get_current_user),
):
    client = _require_gemini()
    parent = _get_owned_inference(inference_id, user_id)

    feedback_res = (
        final_db_table("user_events")
        .select("id, event_data, created_at")
        .eq("inference_id", inference_id)
        .eq("event_type", "nutrition.scan.feedback")
        .order("created_at", desc=True)
        .limit(1)
        .execute()
    )
    if not feedback_res.data:
        raise HTTPException(status_code=400, detail="No correction feedback found for this inference")

    feedback = feedback_res.data[0]
    feedback_data = feedback.get("event_data") or {}
    correction_text = str(feedback_data.get("correction_text") or "").strip()
    if not correction_text:
        raise HTTPException(status_code=400, detail="Correction text is empty")

    image_url = str(parent.get("image_url") or "").strip()

    request_data = parent.get("request_data") or {}

    object_path = str(
        request_data.get("s3_key") or ""
    ).strip()

    # Backward compatibility for older inference rows
    if not object_path:
        object_path = extract_object_path(
            image_url,
            NUTRITION_IMAGE_BUCKET,
        )

    if not object_path:
        raise HTTPException(
            status_code=409,
            detail="Original scan image is unavailable for rerun",
        )

    try:
        image_bytes = get_object_bytes(
            NUTRITION_IMAGE_BUCKET,
            object_path,
            private=True,
        )
    except Exception as exc:
        logger.error("Failed to retrieve original nutrition image for rerun %s: %s", inference_id, exc)
        raise HTTPException(status_code=500, detail="Could not retrieve original scan image")

    request_data = parent.get("request_data") or {}
    content_type = str(request_data.get("content_type") or "image/jpeg")
    previous_result = parent.get("response_data") or {}

    rerun_prompt = f"""{SCAN_FOOD_PROMPT}

This is a correction rerun of a previous analysis.
Previous structured analysis:
{json.dumps(previous_result, ensure_ascii=False)}

User correction:
{correction_text}

Re-analyze the ORIGINAL image using the user's correction as authoritative context where it matches the visible image.
Do not merely repeat the previous result. Return the same JSON structure required above."""

    new_inference_id = str(uuid_mod.uuid4())
    event_id = str(uuid_mod.uuid4())
    session_id = str(parent.get("session_id"))
    original_inference_id = str(parent.get("original_inference_id") or parent.get("id"))
    rerun_number = int(parent.get("rerun_number") or 0) + 1
    started = time.perf_counter()

    try:
        response = client.models.generate_content(
            model=GEMINI_MODEL,
            contents=[
                {
                    "role": "user",
                    "parts": [
                        genai_types.Part.from_bytes(data=image_bytes, mime_type=content_type),
                        {"text": rerun_prompt},
                    ],
                }
            ],
        )
        ai_text = _strip_json_fences(response.text or "")
        result = json.loads(ai_text)
        latency_ms = round((time.perf_counter() - started) * 1000)

        status = "not_food" if "error" in result else "completed"
        response_data = (
            {"error": "not_food"}
            if status == "not_food"
            else {
                "items": result.get("items", []),
                "total": result.get("total", {}),
            }
        )

        portable_image_ref = storage_key(NUTRITION_IMAGE_BUCKET, object_path)
        response_image_url = _normalize_nutrition_image_url(portable_image_ref)
        final_db_table("ai_inferences").insert({
            "id": new_inference_id,
            "user_id": user_id,
            "session_id": session_id,
            "parent_inference_id": inference_id,
            "original_inference_id": original_inference_id,
            "rerun_number": rerun_number,
            "inference_type": "nutrition_image",
            "model": GEMINI_MODEL,
            "prompt_version": AI_NUTRITION_PROMPT_VERSION,
            "status": status,
            "request_data": {
                "content_type": content_type,
                "correction_text": correction_text,
                "feedback_event_id": feedback.get("id"),
            },
            "response_data": response_data,
            "image_url": portable_image_ref,
            "latency_ms": latency_ms,
        }).execute()

        final_db_table("user_events").insert({
            "id": event_id,
            "user_id": user_id,
            "session_id": session_id,
            "inference_id": new_inference_id,
            "event_type": (
                "nutrition.scan.rerun.not_food"
                if status == "not_food"
                else "nutrition.scan.rerun.completed"
            ),
            "entity_type": "ai_inference",
            "entity_id": new_inference_id,
            "event_data": {
                "parent_inference_id": inference_id,
                "original_inference_id": original_inference_id,
                "rerun_number": rerun_number,
                "correction_text": correction_text,
                "item_count": len(result.get("items", [])) if status == "completed" else 0,
                "model": GEMINI_MODEL,
                "prompt_version": AI_NUTRITION_PROMPT_VERSION,
                "latency_ms": latency_ms,
            },
            "source": "nutrition.inference-rerun",
        }).execute()

        if status == "not_food":
            return {
                "error": "not_food",
                "message": "The corrected analysis still does not appear to contain food.",
                "session_id": session_id,
                "inference_id": new_inference_id,
                "event_id": event_id,
                "parent_inference_id": inference_id,
                "original_inference_id": original_inference_id,
                "rerun_number": rerun_number,
                "model": GEMINI_MODEL,
                "prompt_version": AI_NUTRITION_PROMPT_VERSION,
                "latency_ms": latency_ms,
                "image_url": response_image_url,
            }

        return {
            "items": result.get("items", []),
            "total": result.get("total", {}),
            "image_url": response_image_url,
            "session_id": session_id,
            "inference_id": new_inference_id,
            "event_id": event_id,
            "parent_inference_id": inference_id,
            "original_inference_id": original_inference_id,
            "rerun_number": rerun_number,
            "model": GEMINI_MODEL,
            "prompt_version": AI_NUTRITION_PROMPT_VERSION,
            "latency_ms": latency_ms,
        }

    except json.JSONDecodeError:
        raise HTTPException(status_code=422, detail="AI returned invalid response during correction rerun")
    except HTTPException:
        raise
    except Exception as exc:
        logger.error("Nutrition inference rerun failed for %s: %s", inference_id, exc)
        raise HTTPException(status_code=500, detail="Correction rerun failed. Please try again.")


@router.post("/scan-food")
async def scan_food(
    image: UploadFile = File(...),
    session_id: Optional[str] = Form(None),
    user_id: str = Depends(get_current_user),
):
    """Upload a food image and get structured nutritional data for each item."""
    client = _require_gemini()

    if not image.content_type or image.content_type not in ALLOWED_IMAGE_TYPES:
        raise HTTPException(status_code=400, detail=f"Unsupported image type: {image.content_type}. Allowed: JPEG, PNG, WebP, GIF.")

    content_type = image.content_type

    image_bytes = await image.read()
    if len(image_bytes) > MAX_IMAGE_SIZE:
        raise HTTPException(status_code=400, detail="Image too large. Maximum size is 10 MB.")
    if not image_bytes:
        raise HTTPException(status_code=400, detail="Empty image file.")
    is_valid, sig_error = validate_media_signature(image_bytes, content_type)
    if not is_valid:
        raise HTTPException(status_code=400, detail=sig_error or "Invalid image file signature")

    resolved_session_id = session_id or str(uuid_mod.uuid4())
    if not UUID_PATTERN.match(resolved_session_id):
        raise HTTPException(status_code=400, detail="Invalid session_id")

    inference_id = str(uuid_mod.uuid4())
    event_id = str(uuid_mod.uuid4())
    started = time.perf_counter()

    try:
        response = client.models.generate_content(
            model=GEMINI_MODEL,
            contents=[
                {
                    "role": "user",
                    "parts": [
                        genai_types.Part.from_bytes(data=image_bytes, mime_type=content_type),
                        {"text": SCAN_FOOD_PROMPT},
                    ],
                }
            ],
        )

        ai_text = _strip_json_fences(response.text or "")
        result = json.loads(ai_text)
        latency_ms = round((time.perf_counter() - started) * 1000)

        if "error" in result:
            not_food_response = {
                "error": "not_food",
                "message": "This does not appear to be a food image. Please upload a photo of food or a meal.",
                "session_id": resolved_session_id,
                "inference_id": inference_id,
                "event_id": event_id,
                "model": GEMINI_MODEL,
                "prompt_version": AI_NUTRITION_PROMPT_VERSION,
                "latency_ms": latency_ms,
            }

            _persist_ai_inference_best_effort({
                "id": inference_id,
                "user_id": user_id,
                "session_id": resolved_session_id,
                "inference_type": "nutrition_image",
                "model": GEMINI_MODEL,
                "prompt_version": AI_NUTRITION_PROMPT_VERSION,
                "status": "not_food",
                "request_data": {
                    "filename": image.filename,
                    "content_type": content_type,
                    "size_bytes": len(image_bytes),
                },
                "response_data": not_food_response,
                "latency_ms": latency_ms,
            })
            _persist_user_event_best_effort({
                "id": event_id,
                "user_id": user_id,
                "session_id": resolved_session_id,
                "inference_id": inference_id,
                "event_type": "nutrition.scan.not_food",
                "entity_type": "ai_inference",
                "entity_id": inference_id,
                "event_data": {
                    "model": GEMINI_MODEL,
                    "prompt_version": AI_NUTRITION_PROMPT_VERSION,
                    "latency_ms": latency_ms,
                },
                "source": "nutrition.scan-food",
            })
            return not_food_response

        image_url, image_s3_key = await _upload_nutrition_image(
            image_bytes,
            content_type,
            user_id
        )

        scan_response = {
            "items": result.get("items", []),
            "total": result.get("total", {}),
            "filename": image.filename,
            "content_type": content_type,
            "size_bytes": len(image_bytes),
            "image_url": image_url,
            "session_id": resolved_session_id,
            "inference_id": inference_id,
            "event_id": event_id,
            "model": GEMINI_MODEL,
            "prompt_version": AI_NUTRITION_PROMPT_VERSION,
            "latency_ms": latency_ms,
        }

        _persist_ai_inference_best_effort({
            "id": inference_id,
            "user_id": user_id,
            "session_id": resolved_session_id,
            "inference_type": "nutrition_image",
            "model": GEMINI_MODEL,
            "prompt_version": AI_NUTRITION_PROMPT_VERSION,
            "status": "completed",
            "request_data": {
                "filename": image.filename,
                "content_type": content_type,
                "size_bytes": len(image_bytes),
                "s3_key": image_s3_key,
            },
            "response_data": {
                "items": scan_response["items"],
                "total": scan_response["total"],
            },
            "image_url": storage_key(NUTRITION_IMAGE_BUCKET, image_s3_key),
            "latency_ms": latency_ms,
        })
        _persist_user_event_best_effort({
            "id": event_id,
            "user_id": user_id,
            "session_id": resolved_session_id,
            "inference_id": inference_id,
            "event_type": "nutrition.scan.completed",
            "entity_type": "ai_inference",
            "entity_id": inference_id,
            "event_data": {
                "item_count": len(scan_response["items"]),
                "model": GEMINI_MODEL,
                "prompt_version": AI_NUTRITION_PROMPT_VERSION,
                "latency_ms": latency_ms,
            },
            "source": "nutrition.scan-food",
        })

        return scan_response

    except json.JSONDecodeError:
        latency_ms = round((time.perf_counter() - started) * 1000)
        _persist_ai_inference_best_effort({
            "id": inference_id,
            "user_id": user_id,
            "session_id": resolved_session_id,
            "inference_type": "nutrition_image",
            "model": GEMINI_MODEL,
            "prompt_version": AI_NUTRITION_PROMPT_VERSION,
            "status": "invalid_response",
            "request_data": {
                "filename": image.filename,
                "content_type": content_type,
                "size_bytes": len(image_bytes),
            },
            "latency_ms": latency_ms,
            "error_code": "invalid_json",
        })
        raise HTTPException(status_code=422, detail="AI returned invalid response. Please try again with a clearer food image.")
    except HTTPException:
        raise
    except Exception as e:
        latency_ms = round((time.perf_counter() - started) * 1000)
        _persist_ai_inference_best_effort({
            "id": inference_id,
            "user_id": user_id,
            "session_id": resolved_session_id,
            "inference_type": "nutrition_image",
            "model": GEMINI_MODEL,
            "prompt_version": AI_NUTRITION_PROMPT_VERSION,
            "status": "failed",
            "request_data": {
                "filename": image.filename,
                "content_type": content_type,
                "size_bytes": len(image_bytes),
            },
            "latency_ms": latency_ms,
            "error_code": "scan_failed",
            "error_message": str(e)[:1000],
        })
        logger.exception("Scan food error")
        raise HTTPException(status_code=500, detail="Food scan failed. Please try again.")


@router.post("/parse-voice")
async def parse_voice(
    body: VoiceParseRequest,
    user_id: str = Depends(get_current_user),
):
    """Parse spoken text describing food using Gemini to extract items with nutritional details."""
    client = _require_gemini()
    
    text_content = body.text.strip()
    if not text_content:
        raise HTTPException(status_code=400, detail="Voice text is empty")
        
    prompt = """Analyze this food description and return ONLY a valid JSON object with this exact structure:
{
  "items": [
    {"name": "food name", "calories": 0, "protein": 0, "carbs": 0, "fat": 0, "fiber": 0, "serving_description": "portion size"}
  ],
  "total": {"calories": 0, "protein": 0, "carbs": 0, "fat": 0, "fiber": 0}
}
Rules:
- Identify all distinct food items and quantities/portions mentioned.
- Estimate calories (kcal) and macros (grams) based on standard portion sizes.
- "total" sums all items.
- If no food/nutrition items are detected, return exactly: {"error": "no_food_detected"}
- Return ONLY valid JSON, no markdown code fences, no explanation.
"""

    try:
        response = client.models.generate_content(
            model=GEMINI_MODEL,
            contents=[
                {"role": "user", "parts": [{"text": prompt}, {"text": text_content}]}
            ],
        )
        ai_text = _strip_json_fences(response.text or "")
        result = json.loads(ai_text)
        
        if "error" in result:
            return {
                "error": result["error"],
                "items": [],
                "total": {"calories": 0, "protein": 0, "carbs": 0, "fat": 0, "fiber": 0},
            }
        return result
    except HTTPException:
        raise
    except json.JSONDecodeError:
        raise HTTPException(status_code=422, detail="Failed to parse AI response. Try speaking more clearly.")
    except Exception as e:
        logger.error("Parse voice error: %s", e)

NUTRITION_CHAT_SYSTEM_PROMPT = """You are a nutrition and health AI assistant for The Health Tribe platform.
You help users with:
- Food and nutrition questions
- Analyzing food images for nutritional content
- Diet planning and meal suggestions
- Understanding nutritional labels and health documents
- General wellness and healthy eating advice

RULES:
- You are NOT a doctor. Never provide medical diagnoses or prescriptions.
- Always recommend consulting a healthcare professional for medical decisions.
- Be empathetic, concise, and helpful.
- When analyzing food images, provide estimated nutritional information.
- Include a disclaimer that nutritional estimates may vary.
- Only discuss health, nutrition, and wellness topics.
- If asked about non-health topics, politely redirect to health/nutrition."""


class ChatMessageCreate(BaseModel):
    content: Optional[str] = None
    conversation_id: Optional[str] = None  # None = start new conversation

    @field_validator("conversation_id")
    @classmethod
    def validate_convo_id(cls, v):
        if v and not UUID_PATTERN.match(v):
            raise ValueError("Invalid conversation_id format")
        return v


# --- Chat: Send text message ---

@router.post("/chat")
def nutrition_chat(
    body: ChatMessageCreate,
    user_id: str = Depends(get_current_user),
):
    """Send a text message to the nutrition AI assistant. Creates or continues a conversation."""
    client = _require_gemini()

    if not body.content or not body.content.strip():
        raise HTTPException(status_code=400, detail="Message content is required")

    try:
        conversation_id = body.conversation_id

        # Create new conversation if needed
        if not conversation_id:
            # Use first 50 chars of message as title
            title = body.content.strip()[:50]
            convo_res = final_db_table("ai_conversations").insert({
                "user_id": user_id,
                "title": title,
                "context_type": "nutrition",
            }).execute()
            if not convo_res.data:
                raise HTTPException(status_code=500, detail="Failed to create conversation")
            conversation_id = convo_res.data[0]["id"]
        else:
            # Verify ownership
            convo = final_db_table("ai_conversations") \
                .select("id, user_id") \
                .eq("id", conversation_id) \
                .execute()
            if not convo.data:
                raise HTTPException(status_code=404, detail="Conversation not found")
            if convo.data[0]["user_id"] != user_id:
                raise HTTPException(status_code=403, detail="Not your conversation")

        # Save user message
        final_db_table("ai_chat_messages").insert({
            "conversation_id": conversation_id,
            "user_id": user_id,
            "role": "user",
            "content": body.content.strip(),
        }).execute()

        # Load conversation history (last 20 messages for context)
        history_res = final_db_table("ai_chat_messages") \
            .select("role, content, image_analysis") \
            .eq("conversation_id", conversation_id) \
            .order("created_at", desc=False) \
            .limit(20) \
            .execute()

        # Build Gemini messages
        gemini_messages: List[Dict[str, Any]] = [
            {"role": "user", "parts": [{"text": NUTRITION_CHAT_SYSTEM_PROMPT}]},
            {"role": "model", "parts": [{"text": "Understood. I'm ready to help with nutrition and health questions."}]},
        ]

        for msg in (history_res.data or []):
            role = "user" if msg["role"] == "user" else "model"
            parts = []
            if msg.get("content"):
                parts.append({"text": msg["content"]})
            if msg.get("image_analysis"):
                parts.append({"text": f"[Image analysis: {json.dumps(msg['image_analysis'])}]"})
            if parts:
                gemini_messages.append({"role": role, "parts": parts})

        # Get AI response
        response = client.models.generate_content(
            model=GEMINI_MODEL,
            contents=gemini_messages,
        )

        ai_text = (response.text or "").strip()

        # Save AI response
        final_db_table("ai_chat_messages").insert({
            "conversation_id": conversation_id,
            "user_id": user_id,
            "role": "assistant",
            "content": ai_text,
        }).execute()

        # Update conversation timestamp
        final_db_table("ai_conversations") \
            .update({"updated_at": datetime.now(timezone.utc).isoformat()}) \
            .eq("id", conversation_id) \
            .execute()

        return {
            "conversation_id": conversation_id,
            "message": ai_text,
            "role": "assistant",
        }

    except HTTPException:
        raise
    except Exception as e:
        logger.error("Nutrition chat error: %s", e)
        raise HTTPException(status_code=500, detail="Chat request failed. Please try again.")


# --- Chat: Send image message ---

@router.post("/chat/image")
async def nutrition_chat_image(
    image: UploadFile = File(...),
    content: Optional[str] = Form(None),
    conversation_id: Optional[str] = Form(None),
    user_id: str = Depends(get_current_user),
):
    """Send an image (with optional text) to the nutrition AI assistant. Returns nutritional analysis."""
    client = _require_gemini()

    if conversation_id and not UUID_PATTERN.match(conversation_id):
        raise HTTPException(status_code=400, detail="Invalid conversation_id format")

    if not image.content_type or image.content_type not in ALLOWED_IMAGE_TYPES:
        raise HTTPException(status_code=400, detail=f"Unsupported image type. Allowed: JPEG, PNG, WebP, GIF.")

    content_type = image.content_type

    image_bytes = await image.read()
    if len(image_bytes) > MAX_IMAGE_SIZE:
        raise HTTPException(status_code=400, detail="Image too large. Maximum size is 10 MB.")
    if not image_bytes:
        raise HTTPException(status_code=400, detail="Empty image file.")
    is_valid, sig_error = validate_media_signature(image_bytes, content_type)
    if not is_valid:
        raise HTTPException(status_code=400, detail=sig_error or "Invalid image file signature")

    try:
        # Create or verify conversation
        if not conversation_id:
            title = content.strip()[:50] if content else "Image analysis"
            convo_res = final_db_table("ai_conversations").insert({
                "user_id": user_id,
                "title": title,
                "context_type": "nutrition",
            }).execute()
            if not convo_res.data:
                raise HTTPException(status_code=500, detail="Failed to create conversation")
            conversation_id = convo_res.data[0]["id"]
        else:
            convo = final_db_table("ai_conversations") \
                .select("id, user_id") \
                .eq("id", conversation_id) \
                .execute()
            if not convo.data:
                raise HTTPException(status_code=404, detail="Conversation not found")
            if convo.data[0]["user_id"] != user_id:
                raise HTTPException(status_code=403, detail="Not your conversation")

        # Encode image
        image_b64 = base64.b64encode(image_bytes).decode("utf-8")

        # Build prompt
        user_text = content.strip() if content else "Analyze this food image and provide nutritional information."

        # Load conversation history
        history_res = final_db_table("ai_chat_messages") \
            .select("role, content, image_analysis") \
            .eq("conversation_id", conversation_id) \
            .order("created_at", desc=False) \
            .limit(20) \
            .execute()

        gemini_messages: List[Dict[str, Any]] = [
            {"role": "user", "parts": [{"text": NUTRITION_CHAT_SYSTEM_PROMPT}]},
            {"role": "model", "parts": [{"text": "Understood. I'm ready to help with nutrition and health questions."}]},
        ]

        # Add history
        for msg in (history_res.data or []):
            role = "user" if msg["role"] == "user" else "model"
            parts = []
            if msg.get("content"):
                parts.append({"text": msg["content"]})
            if msg.get("image_analysis"):
                parts.append({"text": f"[Image analysis: {json.dumps(msg['image_analysis'])}]"})
            if parts:
                gemini_messages.append({"role": role, "parts": parts})

        # Add current image message
        gemini_messages.append({
            "role": "user",
            "parts": [
                genai_types.Part.from_bytes(data=image_bytes, mime_type=content_type),
                {"text": user_text},
            ],
        })

        # Get AI response
        response = client.models.generate_content(
            model=GEMINI_MODEL,
            contents=gemini_messages,
        )

        ai_text = (response.text or "").strip()

        # Try to extract structured nutrition data if present
        image_analysis = None
        try:
            # Check if AI returned JSON-like nutrition data
            if '"calories"' in ai_text.lower() or '"items"' in ai_text.lower():
                cleaned = _strip_json_fences(ai_text)
                image_analysis = json.loads(cleaned)
        except (json.JSONDecodeError, Exception):
            pass

        # Save user message (with image reference)
        final_db_table("ai_chat_messages").insert({
            "conversation_id": conversation_id,
            "user_id": user_id,
            "role": "user",
            "content": user_text,
            "image_url": image.filename,
        }).execute()

        # Save AI response
        final_db_table("ai_chat_messages").insert({
            "conversation_id": conversation_id,
            "user_id": user_id,
            "role": "assistant",
            "content": ai_text,
            "image_analysis": json.dumps(image_analysis) if image_analysis else None,
        }).execute()

        # Update conversation timestamp
        final_db_table("ai_conversations") \
            .update({"updated_at": datetime.now(timezone.utc).isoformat()}) \
            .eq("id", conversation_id) \
            .execute()

        return {
            "conversation_id": conversation_id,
            "message": ai_text,
            "role": "assistant",
            "image_analysis": image_analysis,
        }

    except HTTPException:
        raise
    except Exception as e:
        logger.error("Nutrition chat image error: %s", e)
        raise HTTPException(status_code=500, detail="Image chat request failed. Please try again.")


# --- Chat: Get conversations list ---

@router.get("/chat/history")
def get_conversations(
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=50),
    user_id: str = Depends(get_current_user),
):
    """Get user's conversation list, most recent first."""
    try:
        conversations = list_conversations_from_rds(user_id, page, limit)
        return {
            "conversations": conversations,
            "page": page,
            "limit": limit,
        }
    except Exception as e:
        logger.error("Get conversations error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to fetch conversations")


# --- Chat: Get messages in a conversation ---

@router.get("/chat/history/{conversation_id}")
def get_conversation_messages(
    conversation_id: str,
    page: int = Query(1, ge=1),
    limit: int = Query(50, ge=1, le=100),
    user_id: str = Depends(get_current_user),
):
    """Get all messages in a conversation."""
    validate_uuid(conversation_id, "conversation_id")

    try:
        convo = get_conversation_from_rds(conversation_id)

        if not convo:
            raise HTTPException(status_code=404, detail="Conversation not found")

        if str(convo["user_id"]) != user_id:
            raise HTTPException(status_code=403, detail="Not your conversation")

        messages = list_conversation_messages_from_rds(
            conversation_id,
            page,
            limit,
        )

        return {
            "conversation": convo,
            "messages": messages,
            "page": page,
            "limit": limit,
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Get conversation messages error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to fetch messages")


# --- Chat: Delete a conversation ---

@router.delete("/chat/history/{conversation_id}")
def delete_conversation(
    conversation_id: str,
    user_id: str = Depends(get_current_user),
):
    """Delete a conversation and all its messages."""
    validate_uuid(conversation_id, "conversation_id")
    try:
        convo = final_db_table("ai_conversations") \
            .select("id, user_id") \
            .eq("id", conversation_id) \
            .execute()
        if not convo.data:
            raise HTTPException(status_code=404, detail="Conversation not found")
        if convo.data[0]["user_id"] != user_id:
            raise HTTPException(status_code=403, detail="Not your conversation")

        # Delete messages first (cascade should handle this, but be explicit)
        final_db_table("ai_chat_messages") \
            .delete() \
            .eq("conversation_id", conversation_id) \
            .execute()

        final_db_table("ai_conversations") \
            .delete() \
            .eq("id", conversation_id) \
            .execute()

        return {"status": "deleted", "conversation_id": conversation_id}
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Delete conversation error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to delete conversation")
