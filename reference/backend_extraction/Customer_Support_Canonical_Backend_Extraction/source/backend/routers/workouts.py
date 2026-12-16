import logging
import mimetypes
import re
import uuid as uuid_mod
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, UploadFile, File
from fastapi.responses import FileResponse, RedirectResponse

logger = logging.getLogger(__name__)

from auth_deps import get_current_user
from services.moderation_media import validate_media_signature
from storage_service import (
    PUBLIC_MEDIA_SOURCE_BUCKETS,
    extract_object_path,
    is_not_found,
    local_object_path,
    local_storage_enabled,
    normalize_public_media_reference,
    presigned_get_url,
    public_media_api_url,
    put_object_bytes,
    storage_key,
)
from repositories.workouts import get_browse_workouts
from enums import IntensityLevel, ItemTag, SplitType, WorkoutTypeTab
from repositories.fitness import fitness_table
from schemas import (
    BrowseItem,
    BrowseResponse,
    Exercise,
    WorkoutCategories,
    WorkoutDay,
    WorkoutPlan,
    validate_uuid,
)
from repositories.community_compat import batch2_table

router = APIRouter()

# Routes under /api/v1 that are NOT under /api/v1/workouts
v1_router = APIRouter()


@v1_router.get("/media/{source_bucket}/{object_path:path}", include_in_schema=False)
def get_public_media_object(source_bucket: str, object_path: str):
    """
    Stable HealthTribe media API. In local storage mode, serves the file
    directly so mobile clients do not follow redirects to 127.0.0.1. In S3
    mode, redirects to a short-lived signed S3 URL.
    """
    if source_bucket not in PUBLIC_MEDIA_SOURCE_BUCKETS:
        raise HTTPException(status_code=404, detail="Media not found")

    if local_storage_enabled():
        try:
            target = local_object_path(source_bucket, object_path)
        except ValueError as exc:
            raise HTTPException(status_code=400, detail="Invalid media path") from exc
        if not target.is_file():
            raise HTTPException(status_code=404, detail="Media not found")
        media_type, _ = mimetypes.guess_type(target.name)
        return FileResponse(
            target,
            media_type=media_type or "application/octet-stream",
            headers={"Cache-Control": "public, max-age=300"},
        )

    try:
        signed_url = presigned_get_url(
            source_bucket,
            object_path,
            private=False,
            expires_in=300,
        )
    except Exception as exc:
        if is_not_found(exc):
            raise HTTPException(status_code=404, detail="Media not found")
        logger.error(
            "Failed to create media URL for %s/%s: %s",
            source_bucket,
            object_path,
            exc,
        )
        raise HTTPException(status_code=500, detail="Failed to access media")

    return RedirectResponse(
        url=signed_url,
        status_code=307,
        headers={"Cache-Control": "public, max-age=300"},
    )


@router.get("/browse", response_model=BrowseResponse)
def browse_workouts(
    type: Optional[WorkoutTypeTab] = None,
    intensity: Optional[IntensityLevel] = None,
):
    """Retrieves a featured item and a list of workout items for the browse screen."""
    try:
        rows = get_browse_workouts(
            workout_type=type.value if type else None,
            intensity_level=intensity.value if intensity else None,
        )

        def row_to_browse_item(row):
            return BrowseItem(
                id=str(row["id"]),
                title=row.get("title") or "",
                description=row.get("description") or "",
                durationMins=row.get("duration_mins") or 0,
                intensityLevel=IntensityLevel(row["intensity_level"]) if row.get("intensity_level") else IntensityLevel.LOW,
                tag=ItemTag(row["tag"]) if row.get("tag") else ItemTag.WORKOUTS,
                heroImageUrl=normalize_public_media_reference(row.get("hero_image_url") or ""),
                planId=row.get("plan_id"),
            )

        featured_rows = [r for r in rows if r.get("is_featured")]
        if featured_rows:
            featured = row_to_browse_item(featured_rows[0])
            items = [row_to_browse_item(r) for r in rows]
        elif rows:
            featured = row_to_browse_item(rows[0])
            items = [row_to_browse_item(r) for r in rows]
        else:
            featured = BrowseItem(
                id="empty", title="No workouts yet", description="Check back soon!",
                durationMins=0, intensityLevel=IntensityLevel.LOW, tag=ItemTag.WORKOUTS,
            )
            items = []

        return BrowseResponse(featuredItem=featured, items=items)
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Browse workouts error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to fetch workouts")


@router.get("/categories", response_model=WorkoutCategories)
def get_workout_categories():
    """Returns available workout type tabs and item tags."""
    return WorkoutCategories(
        tabs=[e for e in WorkoutTypeTab],
        tags=[e for e in ItemTag],
    )



def _attach_tf_exercises(rows):
    """Restore tf_exercises nested response shape using flat RDS queries."""
    rows = list(rows or [])

    exercise_ids = sorted({
        str(row.get("exercise_id"))
        for row in rows
        if row.get("exercise_id")
    })

    exercise_map = {}

    if exercise_ids:
        exercise_res = (
            fitness_table("tf_exercises")
            .select("*")
            .in_("id", exercise_ids)
            .execute()
        )

        exercise_map = {
            str(row["id"]): row
            for row in (exercise_res.data or [])
        }

    result = []

    for row in rows:
        item = dict(row)
        item["tf_exercises"] = exercise_map.get(
            str(item.get("exercise_id"))
        )
        result.append(item)

    return result


@v1_router.get("/plans/{plan_id}", response_model=WorkoutPlan)
def get_plan_detail(plan_id: str):
    """Fetches the full workout plan, including days and exercises."""
    validate_uuid(plan_id, "plan_id")
    try:
        plan_res = fitness_table("tf_workout_plans").select("*")\
            .eq("id", plan_id).execute()
        if not plan_res.data:
            raise HTTPException(status_code=404, detail="Plan not found")

        plan = plan_res.data[0]
        days_res = fitness_table("tf_workout_days").select("*")\
            .eq("plan_id", plan_id).order("day_number").execute()

        workout_days = []
        for day_row in (days_res.data or []):
            exercises = []
            if not day_row.get("is_rest_day"):
                ex_res = fitness_table("tf_day_exercises")\
                    .select("*")\
                    .eq("day_id", day_row["id"])\
                    .order("sort_order").execute()
                for de in _attach_tf_exercises(ex_res.data or []):
                    ex = de.get("tf_exercises", {})
                    if ex:
                        exercises.append(Exercise(
                            id=str(ex["id"]),
                            name=ex["name"],
                            reps=de.get("reps_override") or ex.get("reps", 12),
                            sets=de.get("sets_override") or ex.get("sets", 3),
                            thumbnailUri=ex.get("thumbnail_uri") or "",
                        ))

            workout_days.append(WorkoutDay(
                id=str(day_row["id"]),
                dayNumber=day_row["day_number"],
                label=day_row["label"],
                muscleGroup=day_row.get("muscle_group") or "REST",
                isRestDay=day_row.get("is_rest_day", False),
                exercises=exercises,
            ))

        return WorkoutPlan(
            id=str(plan["id"]),
            title=plan["title"],
            splitType=SplitType(plan["split_type"]) if plan.get("split_type") else None,
            heroImageUri=normalize_public_media_reference(plan.get("hero_image_uri") or ""),
            days=workout_days,
        )
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Get plan detail error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to fetch plan")


@v1_router.get("/plans", response_model=List[WorkoutPlan])
def get_user_plans(current_user: str = Depends(get_current_user)):
    """Fetches all custom workout plans created by the authenticated user."""
    try:
        plans_res = fitness_table("tf_workout_plans")\
            .select("*").eq("user_id", current_user).execute()
        
        plans_data = plans_res.data or []
        workout_plans = []
        
        for plan in plans_data:
            plan_id = plan["id"]
            days_res = fitness_table("tf_workout_days")\
                .select("*").eq("plan_id", plan_id).order("day_number").execute()
            
            workout_days = []
            for day_row in (days_res.data or []):
                exercises = []
                if not day_row.get("is_rest_day"):
                    ex_res = fitness_table("tf_day_exercises")\
                        .select("*")\
                        .eq("day_id", day_row["id"]).order("sort_order").execute()
                    
                    for de in _attach_tf_exercises(ex_res.data or []):
                        ex = de.get("tf_exercises", {})
                        if ex:
                            exercises.append(Exercise(
                                id=str(ex["id"]),
                                name=ex["name"],
                                reps=de.get("reps_override") or ex.get("reps", 12),
                                sets=de.get("sets_override") or ex.get("sets", 3),
                                thumbnailUri=ex.get("thumbnail_uri") or "",
                            ))
                
                workout_days.append(WorkoutDay(
                    id=str(day_row["id"]),
                    dayNumber=day_row["day_number"],
                    label=day_row["label"],
                    muscleGroup=day_row.get("muscle_group") or "REST",
                    isRestDay=day_row.get("is_rest_day", False),
                    exercises=exercises,
                ))
            
            workout_plans.append(WorkoutPlan(
                id=str(plan["id"]),
                title=plan["title"],
                splitType=SplitType(plan["split_type"]) if plan.get("split_type") else SplitType.CUSTOM,
                heroImageUri=normalize_public_media_reference(plan.get("hero_image_uri") or ""),
                days=workout_days,
            ))
            
        return workout_plans
    except Exception as e:
        logger.error("Get user plans error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to fetch user plans")




_PLAN_IMAGE_BUCKET = "media"
_PLAN_IMAGE_MAX_BYTES = 10 * 1024 * 1024
_PLAN_IMAGE_TYPES = {
    "image/jpeg": "jpg",
    "image/png": "png",
    "image/webp": "webp",
}


def _to_portable_workout_image_ref(value: Optional[str], user_id: str) -> str:
    cleaned = str(value or "").strip()
    if not cleaned:
        return ""
    if cleaned.startswith(("http://", "https://")) and "/api/v1/media/" not in cleaned and "/storage/v1/object/" not in cleaned:
        return cleaned
    object_path = extract_object_path(cleaned, _PLAN_IMAGE_BUCKET)
    if not object_path or "\\" in object_path or ".." in object_path.split("/"):
        raise HTTPException(status_code=400, detail="Invalid workout image reference")
    if object_path.startswith("custom-plans/") and not object_path.startswith(f"custom-plans/{user_id}/"):
        raise HTTPException(status_code=403, detail="Not authorized to use this workout image")
    return storage_key(_PLAN_IMAGE_BUCKET, object_path)


@v1_router.post("/plans/image", status_code=201)
async def upload_plan_image(
    file: UploadFile = File(...),
    current_user: str = Depends(get_current_user),
):
    """Upload a custom-plan poster through the authenticated backend."""
    if not file or not file.filename:
        raise HTTPException(
            status_code=400,
            detail="No file provided",
        )

    content_type = (file.content_type or "").lower().strip()

    if content_type == "application/octet-stream":
        lower_name = file.filename.lower()
        if lower_name.endswith((".jpg", ".jpeg")):
            content_type = "image/jpeg"
        elif lower_name.endswith(".png"):
            content_type = "image/png"
        elif lower_name.endswith(".webp"):
            content_type = "image/webp"

    extension = _PLAN_IMAGE_TYPES.get(content_type)

    if extension is None:
        raise HTTPException(
            status_code=400,
            detail="Only JPEG, PNG, or WebP images are allowed",
        )

    contents = await file.read()

    if not contents:
        raise HTTPException(
            status_code=400,
            detail="Empty file",
        )

    if len(contents) > _PLAN_IMAGE_MAX_BYTES:
        raise HTTPException(
            status_code=400,
            detail="Image too large (max 10MB)",
        )
    sig_ok, sig_err = validate_media_signature(contents, content_type)
    if not sig_ok:
        raise HTTPException(
            status_code=400,
            detail=sig_err or "Invalid image file signature",
        )

    object_path = (
        f"custom-plans/{current_user}/"
        f"{uuid_mod.uuid4().hex}.{extension}"
    )

    try:
        put_object_bytes(
            _PLAN_IMAGE_BUCKET,
            object_path,
            contents,
            content_type,
            private=False,
        )
        api_url = public_media_api_url(
            _PLAN_IMAGE_BUCKET,
            object_path,
        )
    except Exception as exc:
        logger.error(
            "Custom plan poster upload failed for %s: %s",
            current_user,
            exc,
        )
        raise HTTPException(
            status_code=500,
            detail="Failed to upload custom plan image",
        )

    return {
        "url": api_url,
        "hero_image_uri": api_url,
        "path": object_path,
    }


@v1_router.post("/plans", response_model=WorkoutPlan)
def save_custom_plan(plan: WorkoutPlan, current_user: str = Depends(get_current_user)):
    """Creates a new custom workout plan for the user, inserting days and exercise mappings."""
    import re
    uuid_regex = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", re.IGNORECASE)
    
    try:
        hero_image_ref = _to_portable_workout_image_ref(plan.heroImageUri, current_user)
        # 1. Insert the workout plan header
        plan_insert = {
            "title": plan.title,
            "split_type": plan.splitType.value if plan.splitType else "CUSTOM",
            "hero_image_uri": hero_image_ref,
            "user_id": current_user
        }
        plan_res = fitness_table("tf_workout_plans").insert(plan_insert).execute()
        if not plan_res.data:
            raise HTTPException(status_code=500, detail="Failed to save custom plan header")
        
        saved_plan_row = plan_res.data[0]
        saved_plan_id = saved_plan_row["id"]
        
        saved_days = []
        
        # 2. Insert days
        for day in plan.days:
            day_insert = {
                "plan_id": saved_plan_id,
                "day_number": day.dayNumber,
                "label": day.label,
                "muscle_group": day.muscleGroup,
                "is_rest_day": day.isRestDay
            }
            day_res = fitness_table("tf_workout_days").insert(day_insert).execute()
            if not day_res.data:
                raise HTTPException(status_code=500, detail="Failed to save custom plan day")
            
            saved_day_row = day_res.data[0]
            saved_day_id = saved_day_row["id"]
            
            saved_exercises = []
            
            # 3. Insert exercises for non-rest days
            if not day.isRestDay:
                for idx, ex in enumerate(day.exercises):
                    resolved_ex_id = None
                    
                    # Validate if it's a valid UUID
                    is_valid_uuid = bool(uuid_regex.match(ex.id))
                    
                    if is_valid_uuid:
                        # Check if it exists in tf_exercises
                        ex_check = fitness_table("tf_exercises").select("id").eq("id", ex.id).execute()
                        if ex_check.data:
                            resolved_ex_id = ex.id
                    
                    if not resolved_ex_id:
                        # Fallback: search by name
                        name_check = fitness_table("tf_exercises").select("id").eq("name", ex.name).execute()
                        if name_check.data:
                            resolved_ex_id = name_check.data[0]["id"]
                        else:
                            # Create a new exercise record
                            new_ex_data = {
                                "name": ex.name,
                                "description": "Custom user-created movement",
                                "reps": ex.reps,
                                "sets": ex.sets,
                                "thumbnail_uri": ex.thumbnailUri,
                                "muscle_group": day.muscleGroup if day.muscleGroup in ["LEGS", "CHEST", "SHOULDER", "TRICEPS", "BACK", "BICEPS", "REST"] else "CHEST"
                            }
                            new_ex_res = fitness_table("tf_exercises").insert(new_ex_data).execute()
                            if new_ex_res.data:
                                resolved_ex_id = new_ex_res.data[0]["id"]
                            else:
                                raise HTTPException(status_code=500, detail=f"Failed to create custom exercise: {ex.name}")
                    
                    # Insert junction mapping
                    day_ex_insert = {
                        "day_id": saved_day_id,
                        "exercise_id": resolved_ex_id,
                        "sort_order": idx,
                        "reps_override": ex.reps,
                        "sets_override": ex.sets
                    }
                    fitness_table("tf_day_exercises").insert(day_ex_insert).execute()
                    
                    saved_exercises.append(Exercise(
                        id=str(resolved_ex_id),
                        name=ex.name,
                        reps=ex.reps,
                        sets=ex.sets,
                        thumbnailUri=ex.thumbnailUri
                    ))
            
            saved_days.append(WorkoutDay(
                id=str(saved_day_id),
                dayNumber=day.dayNumber,
                label=day.label,
                muscleGroup=day.muscleGroup,
                isRestDay=day.isRestDay,
                exercises=saved_exercises
            ))
            
        return WorkoutPlan(
            id=str(saved_plan_id),
            title=saved_plan_row["title"],
            splitType=SplitType(saved_plan_row["split_type"]),
            heroImageUri=normalize_public_media_reference(saved_plan_row.get("hero_image_uri") or ""),
            days=saved_days
        )
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Save custom plan error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to save custom plan")




_CUSTOM_PLAN_UUID_RE = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-"
    r"[0-9a-f]{4}-[0-9a-f]{4}-"
    r"[0-9a-f]{12}$",
    re.IGNORECASE,
)


def _resolve_custom_exercise_id(exercise, muscle_group: str) -> str:
    resolved_ex_id = None

    if _CUSTOM_PLAN_UUID_RE.match(str(exercise.id or "")):
        existing = (
            fitness_table("tf_exercises")
            .select("id")
            .eq("id", exercise.id)
            .limit(1)
            .execute()
        )
        if existing.data:
            resolved_ex_id = str(existing.data[0]["id"])

    if resolved_ex_id is None:
        existing = (
            fitness_table("tf_exercises")
            .select("id")
            .eq("name", exercise.name)
            .limit(1)
            .execute()
        )

        if existing.data:
            resolved_ex_id = str(existing.data[0]["id"])

    if resolved_ex_id is None:
        allowed_muscle_groups = {
            "LEGS",
            "CHEST",
            "SHOULDER",
            "TRICEPS",
            "BACK",
            "BICEPS",
            "REST",
        }

        normalized_muscle = str(muscle_group or "").upper()

        if normalized_muscle not in allowed_muscle_groups:
            normalized_muscle = "CHEST"

        created = fitness_table("tf_exercises").insert(
            {
                "name": exercise.name,
                "description": "Custom user-created movement",
                "reps": exercise.reps,
                "sets": exercise.sets,
                "thumbnail_uri": exercise.thumbnailUri,
                "muscle_group": normalized_muscle,
            }
        ).execute()

        if not created.data:
            raise HTTPException(
                status_code=500,
                detail=(
                    "Failed to create custom exercise: "
                    f"{exercise.name}"
                ),
            )

        resolved_ex_id = str(created.data[0]["id"])

    return resolved_ex_id


@v1_router.put("/plans/{plan_id}", response_model=WorkoutPlan)
def update_custom_plan(
    plan_id: str,
    plan: WorkoutPlan,
    current_user: str = Depends(get_current_user),
):
    """
    Update a custom plan without destroying historical workout-session
    references to existing plan/day IDs.
    """
    validate_uuid(plan_id, "plan_id")

    plan_result = (
        fitness_table("tf_workout_plans")
        .select("*")
        .eq("id", plan_id)
        .limit(1)
        .execute()
    )

    if not plan_result.data:
        raise HTTPException(
            status_code=404,
            detail="Plan not found",
        )

    existing_plan = plan_result.data[0]

    if str(existing_plan.get("user_id") or "") != current_user:
        raise HTTPException(
            status_code=403,
            detail="Not authorized to update this plan",
        )

    existing_days_result = (
        fitness_table("tf_workout_days")
        .select("*")
        .eq("plan_id", plan_id)
        .order("day_number")
        .execute()
    )

    existing_days = existing_days_result.data or []


    # Plan definitions with workout history are immutable.
    plan_history = (
        fitness_table("workout_sessions")
        .select("id")
        .eq("plan_id", plan_id)
        .limit(1)
        .execute()
    )

    if plan_history.data:
        raise HTTPException(
            status_code=409,
            detail=(
                "This workout plan has session history and "
                "cannot be edited."
            ),
        )

    # Also cover legacy sessions where only day_id was retained.
    for existing_day_row in existing_days:
        day_history = (
            fitness_table("workout_sessions")
            .select("id")
            .eq("day_id", str(existing_day_row["id"]))
            .limit(1)
            .execute()
        )

        if day_history.data:
            raise HTTPException(
                status_code=409,
                detail=(
                    "This workout plan has session history and "
                    "cannot be edited."
                ),
            )
    existing_by_number = {
        int(row["day_number"]): row
        for row in existing_days
    }

    incoming_numbers = [
        int(day.dayNumber)
        for day in plan.days
    ]

    if len(incoming_numbers) != len(set(incoming_numbers)):
        raise HTTPException(
            status_code=400,
            detail="Workout plan contains duplicate day numbers",
        )

    incoming_number_set = set(incoming_numbers)

    removed_days = [
        row
        for number, row in existing_by_number.items()
        if number not in incoming_number_set
    ]

    # Preflight removals before performing updates. A historical session
    # keeps the referenced workout-day row immutable.
    for row in removed_days:
        session_result = (
            fitness_table("workout_sessions")
            .select("id")
            .eq("day_id", str(row["id"]))
            .limit(1)
            .execute()
        )

        if session_result.data:
            raise HTTPException(
                status_code=409,
                detail=(
                    "This plan has workout history for day "
                    f"{row['day_number']}. "
                    "That day cannot be removed."
                ),
            )

    split_type = (
        plan.splitType.value
        if plan.splitType
        else "CUSTOM"
    )

    fitness_table("tf_workout_plans").update(
        {
            "title": plan.title,
            "split_type": split_type,
            "hero_image_uri": _to_portable_workout_image_ref(plan.heroImageUri, current_user),
        }
    ).eq("id", plan_id).execute()

    for day in plan.days:
        day_number = int(day.dayNumber)

        day_data = {
            "label": day.label,
            "muscle_group": day.muscleGroup,
            "is_rest_day": day.isRestDay,
        }

        existing_day = existing_by_number.get(day_number)

        if existing_day:
            day_id = str(existing_day["id"])

            fitness_table("tf_workout_days").update(
                day_data
            ).eq("id", day_id).execute()

        else:
            inserted_day = fitness_table(
                "tf_workout_days"
            ).insert(
                {
                    "plan_id": plan_id,
                    "day_number": day_number,
                    **day_data,
                }
            ).execute()

            if not inserted_day.data:
                raise HTTPException(
                    status_code=500,
                    detail="Failed to create workout day",
                )

            day_id = str(inserted_day.data[0]["id"])

        # Session history references the day itself, not these mappings.
        fitness_table("tf_day_exercises").delete().eq(
            "day_id",
            day_id,
        ).execute()

        if not day.isRestDay:
            for index, exercise in enumerate(day.exercises):
                if not exercise.name.strip():
                    continue

                exercise_id = _resolve_custom_exercise_id(
                    exercise,
                    day.muscleGroup,
                )

                fitness_table("tf_day_exercises").insert(
                    {
                        "day_id": day_id,
                        "exercise_id": exercise_id,
                        "sort_order": index,
                        "reps_override": exercise.reps,
                        "sets_override": exercise.sets,
                    }
                ).execute()

    for row in removed_days:
        fitness_table("tf_workout_days").delete().eq(
            "id",
            str(row["id"]),
        ).execute()

    return get_plan_detail(plan_id)


@v1_router.delete("/plans/{plan_id}", status_code=204)
def delete_custom_plan(plan_id: str, current_user: str = Depends(get_current_user)):
    """Deletes a custom plan belonging to the authenticated user."""
    validate_uuid(plan_id, "plan_id")
    try:
        # Check ownership
        plan_res = fitness_table("tf_workout_plans").select("user_id").eq("id", plan_id).execute()
        if not plan_res.data:
            raise HTTPException(status_code=404, detail="Plan not found")
        
        plan_owner = plan_res.data[0].get("user_id")
        if not plan_owner or str(plan_owner) != current_user:
            raise HTTPException(status_code=403, detail="Not authorized to delete this plan")


        # Historical workout sessions intentionally block plan deletion.
        plan_session = (
            fitness_table("workout_sessions")
            .select("id")
            .eq("plan_id", plan_id)
            .limit(1)
            .execute()
        )

        if plan_session.data:
            raise HTTPException(
                status_code=409,
                detail=(
                    "This workout plan has session history and "
                    "cannot be deleted."
                ),
            )

        plan_days = (
            fitness_table("tf_workout_days")
            .select("id")
            .eq("plan_id", plan_id)
            .execute()
        )

        for day_row in plan_days.data or []:
            day_session = (
                fitness_table("workout_sessions")
                .select("id")
                .eq("day_id", str(day_row["id"]))
                .limit(1)
                .execute()
            )

            if day_session.data:
                raise HTTPException(
                    status_code=409,
                    detail=(
                        "This workout plan has session history and "
                        "cannot be deleted."
                    ),
                )
        
        # Delete the plan - cascade deletes will handle days & day_exercises
        fitness_table("tf_workout_plans").delete().eq("id", plan_id).execute()
        return
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Delete custom plan error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to delete custom plan")


@v1_router.post("/user/favorites/{item_id}")
def favorite_item(
    item_id: str,
    item_type: str = "browse_item",
    user_id: str = Depends(get_current_user),
):
    """Toggles the favorite status for a workout or plan."""
    validate_uuid(item_id, "item_id")
    try:
        existing = batch2_table("tf_user_favorites").select("id")\
            .eq("user_id", user_id).eq("item_id", item_id).eq("item_type", item_type).execute()

        if existing.data:
            batch2_table("tf_user_favorites").delete()\
                .eq("id", existing.data[0]["id"]).execute()
            return {"status": "unfavorited", "itemId": item_id, "userId": user_id}
        else:
            batch2_table("tf_user_favorites").insert({
                "user_id": user_id,
                "item_id": item_id,
                "item_type": item_type,
            }).execute()
            return {"status": "favorited", "itemId": item_id, "userId": user_id}
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Toggle favorite error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to toggle favorite")


@v1_router.get("/exercises/{exercise_id}", response_model=Exercise)
def get_exercise_detail(exercise_id: str):
    """Fetches detailed info for a specific exercise."""
    validate_uuid(exercise_id, "exercise_id")
    try:
        res = fitness_table("tf_exercises").select("*")\
            .eq("id", exercise_id).execute()
        if not res.data:
            raise HTTPException(status_code=404, detail="Exercise not found")
        row = res.data[0]
        return Exercise(
            id=str(row["id"]),
            name=row.get("name") or "",
            reps=row.get("reps") or 12,
            sets=row.get("sets") or 3,
            thumbnailUri=row.get("thumbnail_uri") or "",
        )
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Get exercise detail error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to fetch exercise")
