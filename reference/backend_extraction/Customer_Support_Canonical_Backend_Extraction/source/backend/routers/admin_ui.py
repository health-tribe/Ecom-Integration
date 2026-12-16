from pathlib import Path
from typing import Optional

from fastapi import APIRouter, Request, HTTPException, Form, Response
from fastapi.responses import HTMLResponse, RedirectResponse
from fastapi.templating import Jinja2Templates

from database import service_client, create_transient_client
from repositories.notifications import notification_table
from repositories.fitness import fitness_table
from repositories.community_compat import community_table
from repositories.community_compat import batch2_table

from parallel_auth_service import (
    InvalidLoginCredentials,
    login_with_parallel_auth,
    validate_parallel_access_token,
)
router = APIRouter()

BASE_DIR = Path(__file__).resolve().parent.parent
_admin_templates_dir = BASE_DIR / "admin-panel" / "templates"
templates = Jinja2Templates(directory=str(_admin_templates_dir)) if _admin_templates_dir.is_dir() else None

COOKIE_NAME = "admin_token"


def render(request: Request, name: str, context: Optional[dict] = None):
    """Render a Jinja2 template with compatibility for all Starlette versions."""
    if templates is None:
        raise HTTPException(status_code=503, detail="Admin panel not available")
    ctx = context or {}
    return templates.TemplateResponse(request=request, name=name, context=ctx)


def get_admin_user(request: Request) -> dict:
    """Validate admin cookie through parallel auth."""
    token = request.cookies.get(COOKIE_NAME)

    if not token:
        raise HTTPException(
            status_code=302,
            headers={
                "Location": "/admin/login"
            },
        )

    try:
        identity = validate_parallel_access_token(
            token
        )

        user_id = identity["user_id"]

        role_res = (
            batch2_table("user_roles")
            .select("role")
            .eq("user_id", user_id)
            .eq("role", "admin")
            .execute()
        )

        if not role_res.data:
            raise HTTPException(
                status_code=302,
                headers={
                    "Location": "/admin/login"
                },
            )

        return {
            "id": user_id,
            "email": identity.get("email"),
            "token": token,
        }

    except HTTPException:
        raise

    except Exception:
        raise HTTPException(
            status_code=302,
            headers={
                "Location": "/admin/login"
            },
        )

# ========== AUTH PAGES ==========

@router.get("/login", response_class=HTMLResponse)
def login_page(request: Request):
    """Render admin login page."""
    return render(request, "login.html", {"error": None})


@router.post("/login", response_class=HTMLResponse)
def login_submit(
    request: Request,
    email: str = Form(...),
    password: str = Form(...),
):
    """Handle admin login through parallel auth."""
    try:
        auth_result = login_with_parallel_auth(
            email,
            password,
        )

        user_id = str(
            auth_result["user_id"]
        )

        token = auth_result[
            "access_token"
        ]

        role_res = (
            batch2_table("user_roles")
            .select("role")
            .eq("user_id", user_id)
            .eq("role", "admin")
            .execute()
        )

        if not role_res.data:
            return render(
                request,
                "login.html",
                {
                    "error":
                    "Admin access required"
                },
            )

        response = RedirectResponse(
            url="/admin/dashboard",
            status_code=302,
        )

        response.set_cookie(
            key=COOKIE_NAME,
            value=token,
            httponly=True,
            samesite="lax",
            max_age=3600,
        )

        return response

    except InvalidLoginCredentials:
        return render(
            request,
            "login.html",
            {
                "error":
                "Invalid credentials"
            },
        )

    except Exception as e:
        return render(
            request,
            "login.html",
            {
                "error": str(e)
            },
        )

@router.get("/logout")
def logout():
    """Clear admin session cookie."""
    response = RedirectResponse(url="/admin/login", status_code=302)
    response.delete_cookie(key=COOKIE_NAME)
    return response


# ========== DASHBOARD ==========

@router.get("/dashboard", response_class=HTMLResponse)
def dashboard(request: Request):
    """Admin dashboard with content counts."""
    user = get_admin_user(request)
    try:
        mm_count = batch2_table("mm_sessions").select("id", count="exact").execute()
        themes_count = batch2_table("mm_player_themes").select("id", count="exact").execute()
        exercises_count = fitness_table("tf_exercises").select("id", count="exact").execute()
        browse_count = batch2_table("tf_browse_items").select("id", count="exact").execute()
        plans_count = fitness_table("tf_workout_plans").select("id", count="exact").execute()

        stats = {
            "mind_mirror_sessions": mm_count.count or 0,
            "player_themes": themes_count.count or 0,
            "exercises": exercises_count.count or 0,
            "browse_items": browse_count.count or 0,
            "workout_plans": plans_count.count or 0,
        }
    except Exception:
        stats = {}

    return render(request, "dashboard.html", {"user": user, "stats": stats})


# ========== MIND MIRROR SESSIONS ==========

@router.get("/mm/sessions", response_class=HTMLResponse)
def mm_sessions_page(request: Request):
    """Mind Mirror sessions management page."""
    user = get_admin_user(request)
    try:
        res = batch2_table("mm_sessions").select("*") \
            .order("created_at", desc=True).execute()
        sessions = res.data or []
    except Exception:
        sessions = []

    return render(request, "mm_sessions.html", {"user": user, "sessions": sessions})


# ========== MIND MIRROR THEMES ==========

@router.get("/mm/themes", response_class=HTMLResponse)
def mm_themes_page(request: Request):
    """Player themes management page."""
    user = get_admin_user(request)
    try:
        res = batch2_table("mm_player_themes").select("*") \
            .order("created_at", desc=True).execute()
        themes = res.data or []
    except Exception:
        themes = []

    return render(request, "mm_themes.html", {"user": user, "themes": themes})


# ========== TRANSFORMATION - EXERCISES ==========

@router.get("/tf/exercises", response_class=HTMLResponse)
def tf_exercises_page(request: Request):
    """Exercises management page."""
    user = get_admin_user(request)
    try:
        res = fitness_table("tf_exercises").select("*") \
            .order("created_at", desc=True).execute()
        exercises = res.data or []
    except Exception:
        exercises = []

    return render(request, "tf_exercises.html", {"user": user, "exercises": exercises})


# ========== TRANSFORMATION - BROWSE ITEMS ==========

@router.get("/tf/browse", response_class=HTMLResponse)
def tf_browse_page(request: Request):
    """Browse items management page."""
    user = get_admin_user(request)
    try:
        res = batch2_table("tf_browse_items").select("*") \
            .order("created_at", desc=True).execute()
        items = res.data or []
    except Exception:
        items = []

    return render(request, "tf_browse.html", {"user": user, "items": items})


# ========== TRANSFORMATION - WORKOUT PLANS ==========

@router.get("/tf/plans", response_class=HTMLResponse)
def tf_plans_page(request: Request):
    """Workout plans management page."""
    user = get_admin_user(request)
    try:
        res = fitness_table("tf_workout_plans").select("*") \
            .order("created_at", desc=True).execute()
        plans = res.data or []
    except Exception:
        plans = []

    return render(request, "tf_plans.html", {"user": user, "plans": plans})



def _admin_ui_attach_tf_exercises(rows):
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


@router.get("/tf/plans/{plan_id}/edit", response_class=HTMLResponse)
def tf_plan_edit_page(request: Request, plan_id: str):
    """Plan detail editor page."""
    user = get_admin_user(request)
    try:
        plan_res = fitness_table("tf_workout_plans").select("*") \
            .eq("id", plan_id).execute()
        if not plan_res.data:
            raise HTTPException(status_code=404, detail="Plan not found")
        plan = plan_res.data[0]

        days_res = fitness_table("tf_workout_days").select("*") \
            .eq("plan_id", plan_id).order("day_number").execute()
        days = []
        for day in (days_res.data or []):
            ex_res = fitness_table("tf_day_exercises") \
                .select("*") \
                .eq("day_id", day["id"]).order("sort_order").execute()
            day["exercises"] = _admin_ui_attach_tf_exercises(ex_res.data or [])
            days.append(day)
        plan["days"] = days

        # Get all exercises for the dropdown
        all_ex = fitness_table("tf_exercises").select("id, name, muscle_group, thumbnail_uri, sets, reps") \
            .order("name").execute()
        all_exercises = all_ex.data or []
    except HTTPException:
        raise
    except Exception:
        plan = {}
        all_exercises = []

    return render(request, "tf_plan_edit.html", {
        "user": user, "plan": plan, "all_exercises": all_exercises,
    })


# ========== TRIBES ==========

@router.get("/tribes", response_class=HTMLResponse)
def tribes_page(request: Request):
    """Tribes management page."""
    user = get_admin_user(request)
    try:
        res = community_table("tribes").select("*") \
            .order("created_at", desc=True).execute()
        tribes = res.data or []
    except Exception:
        tribes = []

    return render(request, "tribes.html", {"user": user, "tribes": tribes})


# ========== NOTIFICATIONS ==========

@router.get("/notifications", response_class=HTMLResponse)
def notifications_page(request: Request):
    """Notifications management page."""
    user = get_admin_user(request)
    try:
        res = notification_table("notifications").select("*") \
            .order("created_at", desc=True).limit(100).execute()
        notifications = res.data or []
    except Exception:
        notifications = []

    return render(request, "notifications.html", {"user": user, "notifications": notifications})
