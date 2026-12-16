import logging
import mimetypes
import os
import traceback


from core.config import load_backend_env

load_backend_env()

from healthtribe_cache.lifecycle import valkey_lifespan
from repositories.community_compat import final_db_table

from fastapi import FastAPI, HTTPException, Request, Header
from fastapi.encoders import jsonable_encoder
from fastapi.exception_handlers import request_validation_exception_handler
from fastapi.exceptions import RequestValidationError
from fastapi.responses import HTMLResponse, FileResponse, JSONResponse, Response
from fastapi.staticfiles import StaticFiles
from typing import List, Any
from pathlib import Path

from integrations.storage import (
    PUBLIC_MEDIA_SOURCE_BUCKETS,
    PRIVATE_SOURCE_BUCKETS,
    local_object_path,
    local_storage_enabled,
    verify_local_media_signature,
)

BASE_DIR = Path(__file__).resolve().parent

from core.database import service_client
from schemas import validate_uuid

from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.gzip import GZipMiddleware

# --- Structured Logging ---
logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
)
# Prevent HTTP client INFO logs from exposing sensitive query parameters
# (OTPs, mobile numbers) from appearing in application and CloudWatch logs.
logging.getLogger("httpx").setLevel(logging.WARNING)
logging.getLogger("httpcore").setLevel(logging.WARNING)

logger = logging.getLogger("healthtribe")

from schemas.enums import GoalType, ExperienceLevel

# --- Existing routers ---
from routers.auth import router as auth_router
from routers.users import router as users_router
from routers.health import router as health_router
from routers.experts import router as experts_router
from routers.programs import router as programs_router
from routers.masterclass import router as masterclass_router
from routers.platform import router as platform_router
from routers.snapshots import router as snapshots_router
from routers.challenges import router as challenges_router
from routers.admin import router as admin_router
from routers.learnhub_admin import router as learnhub_admin_router
from routers.admin_ui import router as admin_ui_router
from routers.bug_reports import router as bug_reports_router
from routers.messaging import router as messaging_router
from routers.board import router as board_router
from routers.webhooks import router as webhooks_router

# --- New routers (extracted from main.py) ---
from routers.tribes import router as tribes_router
from routers.notifications import router as notifications_router
from routers.notifications import actions_router as notification_actions_router
from routers.sessions import router as sessions_router
from routers.sessions import legacy_router as sessions_legacy_router
from routers.workouts import router as workouts_router
from routers.workouts import v1_router as workouts_v1_router
from routers.nutrition import router as nutrition_router
from routers.pattern_break import router as pattern_break_router
from routers.slash_demon import router as slash_demon_router
from routers.transformation import router as transformation_router, dashboard_router
from routers.users import alias_router as users_alias_router
from routers.thoughts import router as thoughts_router
from routers.events import router as events_router
from routers.wellness import router as wellness_router
from routers.stories import router as stories_router
from routers.activity import router as activity_router
from routers.running import router as running_router
from routers.careers import router as careers_router
from routers.account import router as account_router
from routers.leaderboards import router as leaderboards_router
from routers.achievements import router as achievements_router
from routers.moderation import router as moderation_router
from routers.admin_discovery import router as admin_discovery_router
from routers.discovery import router as discovery_router
from routers.wallet import router as wallet_router
from routers.xp import router as xp_router
from routers.commerce_admin_catalog import (
    media_router as commerce_media_router,
    router as commerce_admin_catalog_router,
)
from routers.commerce_inventory import router as commerce_inventory_router
from routers.commerce_checkout import router as commerce_checkout_router
from routers.commerce_orders import (
    admin_router as commerce_orders_admin_router,
    checkout_admin_router as commerce_checkouts_admin_router,
    customer_router as commerce_orders_customer_router,
    returns_admin_router as commerce_returns_admin_router,
    seller_router as commerce_orders_seller_router,
    webhook_router as commerce_orders_webhook_router,
)
from routers.commerce_seller_form import router as commerce_seller_form_router
from routers.commerce_seller_applications import router as commerce_seller_applications_router
from routers.commerce_seller_review import router as commerce_seller_review_router
from routers.commerce_company import router as commerce_company_router
from routers.discover_offers import (
    admin_router as discover_offers_admin_router,
    public_router as discover_offers_public_router,
)


#Routers Purushothamman worked on 

# tripe matching and scoring 


# --- onboarding routes   
from routers.onboarding import router as onboarding_router
app = FastAPI(
    title="HealthTribe API",
    description="FastAPI Backend for HealthTribe Platform (AWS Integrated)",
    version="4.2.3",
    lifespan=valkey_lifespan,
    contact={
        "name": "HealthTribe",
        "url": "https://api.healthtribe.co.in",
    },
)

app.add_middleware(GZipMiddleware, minimum_size=1000)
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_origin_regex=r"https?://.*",
    allow_credentials=True,
    allow_methods=["GET", "POST", "PUT", "DELETE", "OPTIONS", "PATCH", "HEAD"],
    allow_headers=["*"],
    expose_headers=["*"],
)


# --- GLOBAL EXCEPTION HANDLER ---

@app.exception_handler(Exception)
async def global_exception_handler(request: Request, exc: Exception):
    """
    Catches any unhandled exception across all routes.
    Logs the full traceback server-side, returns a clean error to the client.
    """
    logger.error(
        "Unhandled exception on %s %s: %s",
        request.method,
        request.url.path,
        exc,
        exc_info=True,
    )
    return JSONResponse(
        status_code=500,
        content={
            "success": False,
            "error": {
                "code": "INTERNAL_SERVER_ERROR",
                "message": "An unexpected internal error occurred.",
            },
        },
    )


@app.exception_handler(HTTPException)
async def http_exception_handler(
    request: Request,
    exc: HTTPException,
):
    code_map = {
        401: "AUTH_INVALID_CREDENTIALS",
        403: "AUTH_EMAIL_NOT_VERIFIED",
        423: "AUTH_ACCOUNT_LOCKED",
        429: "RATE_LIMITED",
    }

    headers = dict(exc.headers or {})

    if exc.status_code == 429:
        headers.setdefault("Retry-After", "60")

    detail = exc.detail

    code = code_map.get(
        exc.status_code,
        "HTTP_ERROR",
    )

    message = (
        detail
        if isinstance(detail, str)
        else "Request could not be completed"
    )

    error = {}

    if isinstance(detail, dict):
        allowed_codes = {
            "ACCOUNT_DELETION_PENDING",
            "OTP_INVALID_OR_EXPIRED",
            "OTP_ALREADY_ACTIVE",
            "OTP_SEND_UNAVAILABLE",
            "OTP_VERIFICATION_UNAVAILABLE",
            "ACCOUNT_ACCESS_RESTRICTED",
            "ACCOUNT_STATUS_UNAVAILABLE",
            "ALREADY_IN_ANOTHER_HEALTH_TRIBE",
            "DISCOVERY_VALIDATION_ERROR",
            "DISCOVERY_CONFLICT",
            "DISCOVERY_VERSION_CONFLICT",
            "DISCOVERY_DUPLICATE_NAME",
            "DISCOVERY_DUPLICATE_ITEM",
            "DISCOVERY_DUPLICATE_PIN_ORDER",
            "DISCOVERY_FILTER_NOT_FOUND",
            "DISCOVERY_ITEM_NOT_FOUND",
            "DISCOVERY_RUNTIME_NOT_READY",
            "DISCOVERY_CONTENT_TYPE_LOCKED",
            "DISCOVERY_SELECTION_MODE_INCOMPATIBLE",
            "DISCOVERY_REORDER_STALE_SET",
            "DISCOVERY_PROFILE_FORBIDDEN",
            "COMMERCE_VALIDATION_ERROR",
            "COMMERCE_CATEGORY_NOT_FOUND",
            "COMMERCE_PARENT_CATEGORY_NOT_FOUND",
            "COMMERCE_BRAND_NOT_FOUND",
            "COMMERCE_DUPLICATE_CATEGORY",
            "COMMERCE_DUPLICATE_BRAND",
            "COMMERCE_VERSION_CONFLICT",
            "COMMERCE_CIRCULAR_HIERARCHY",
            "COMMERCE_CATEGORY_HAS_CHILDREN",
            "COMMERCE_ATTRIBUTE_NOT_FOUND",
            "COMMERCE_DUPLICATE_ATTRIBUTE",
            "COMMERCE_ATTRIBUTE_IN_USE",
            "COMMERCE_ATTRIBUTE_CONFIG_CONFLICT",
            "COMMERCE_ATTRIBUTE_INHERITANCE_CONFLICT",
            "COMMERCE_PRODUCT_NOT_FOUND",
            "COMMERCE_DUPLICATE_PRODUCT",
            "COMMERCE_CATEGORY_IN_USE",
            "COMMERCE_BRAND_IN_USE",
            "COMMERCE_SKU_NOT_FOUND",
            "COMMERCE_DUPLICATE_SKU",
            "COMMERCE_DUPLICATE_BARCODE",
            "COMMERCE_DUPLICATE_SKU_VARIANT",
            "COMMERCE_PRODUCT_HAS_SKUS",
            "COMMERCE_MEDIA_NOT_FOUND",
            "COMMERCE_MEDIA_UPLOAD_FAILED",
            "COMMERCE_MEDIA_CONFLICT",
            "COMMERCE_SELLER_NOT_FOUND",
            "COMMERCE_DUPLICATE_SELLER",
            "COMMERCE_SELLER_IN_USE",
            "COMMERCE_SKU_IN_USE",
            "COMMERCE_LISTING_NOT_FOUND",
            "COMMERCE_DUPLICATE_LISTING",
            "COMMERCE_INVENTORY_NOT_FOUND",
            "COMMERCE_INSUFFICIENT_STOCK",
            "COMMERCE_RESERVATION_NOT_FOUND",
            "COMMERCE_RESERVATION_CONFLICT",
            "COMMERCE_CART_ITEM_NOT_FOUND",
            "COMMERCE_CART_EMPTY",
            "COMMERCE_CART_ITEM_INELIGIBLE",
            "COMMERCE_COUPON_NOT_FOUND",
            "COMMERCE_COUPON_INVALID",
            "COMMERCE_COUPON_INELIGIBLE",
            "COMMERCE_DUPLICATE_COUPON",
            "COMMERCE_COUPON_IN_USE",
            "COMMERCE_COUPON_COIN_CONFLICT",
            "COMMERCE_ADDRESS_NOT_FOUND",
            "COMMERCE_ADDRESS_REQUIRED",
            "COMMERCE_CHECKOUT_NOT_FOUND",
            "COMMERCE_CHECKOUT_CONFLICT",
            "COMMERCE_ACTIVE_CHECKOUT_EXISTS",
            "COMMERCE_CHECKOUT_PRICE_CHANGED",
            "COMMERCE_CHECKOUT_EXPIRED",
            "COMMERCE_WALLET_NOT_ELIGIBLE",
            "COMMERCE_CURRENCY_INVALID",
            "COMMERCE_INSUFFICIENT_GOLD_COINS",
            "COMMERCE_COIN_REDEMPTION_NOT_ELIGIBLE",
            "COMMERCE_ORDER_NOT_FOUND",
            "COMMERCE_ORDER_ITEM_NOT_FOUND",
            "COMMERCE_ORDER_INVALID_TRANSITION",
            "COMMERCE_RETURN_NOT_FOUND",
            "COMMERCE_RETURN_INVALID_STATE",
            "COMMERCE_RETURN_QTY_EXCEEDED",
            "COMMERCE_RETURN_INVALID_TRANSITION",
            "COMMERCE_INSUFFICIENT_COINS",
            "COMMERCE_REFUND_NOT_FOUND",
            "COMMERCE_REFUND_CONFLICT",
            "COMMERCE_PAYMENT_PROVIDER_ERROR",
            "COMMERCE_PAYMENT_FAILED",
            "COMMERCE_PAYMENT_PENDING",
            "COMMERCE_WEBHOOK_INVALID_SIGNATURE",
            "SELLER_FORM_VALIDATION_ERROR",
            "SELLER_FORM_VERSION_NOT_FOUND",
            "SELLER_FORM_SECTION_NOT_FOUND",
            "SELLER_FORM_FIELD_NOT_FOUND",
            "SELLER_FORM_DRAFT_EXISTS",
            "SELLER_FORM_VERSION_CONFLICT",
            "SELLER_FORM_VERSION_IMMUTABLE",
            "SELLER_FORM_DUPLICATE_CODE",
            "SELLER_FORM_PROTECTED_FIELD",
            "SELLER_FORM_FIELD_CONFLICT",
            "SELLER_FORM_PUBLISH_VALIDATION_FAILED",
            "SELLER_APP_FORM_UNAVAILABLE",
            "SELLER_APP_NOT_FOUND",
            "SELLER_APP_ALREADY_OPEN",
            "SELLER_APP_VERSION_CONFLICT",
            "SELLER_APP_INVALID_STATE",
            "SELLER_APP_VALIDATION_FAILED",
            "SELLER_APP_SUBMISSION_BLOCKED",
            "SELLER_APP_ENCRYPTION_UNAVAILABLE",
            "SELLER_DOC_NOT_FOUND",
            "SELLER_DOC_VALIDATION_FAILED",
            "SELLER_DOC_TOO_LARGE",
            "SELLER_DOC_INFECTED",
            "SELLER_DOC_NOT_CLEAN",
            "SELLER_DOC_CONFLICT",
            "SELLER_REVIEW_NOT_FOUND",
            "COMPANY_NOT_APPROVED",
            "COMPANY_BRAND_NOT_APPROVED",
            "COMPANY_PRODUCT_NOT_EDITABLE",
            "SELLER_BRAND_NOT_FOUND",
            "SELLER_REVIEW_CONFLICT",
            "SELLER_REVIEW_VALIDATION_FAILED",
            "SELLER_REVIEW_REVEAL_FORBIDDEN",
            "COMMERCE_THIRD_PARTY_APPROVAL_REQUIRED",
            "SELLER_APPROVAL_STATE_INCONSISTENT",
            "SELLER_APPROVAL_PREREQUISITES_UNMET",
            "SELLER_APPROVAL_DOCUMENT_EXPIRED",
            "SELLER_APPROVAL_NOT_READY",
            "SELLER_APPROVAL_VERIFICATION_STALE",
            "SELLER_APPROVAL_BRAND_AMBIGUOUS",
            "SELLER_APPROVAL_BRAND_UNRESOLVED",
            "SELLER_APPROVAL_BRAND_INVALID",
            "SELLER_APPROVAL_DUPLICATE_LEGAL_ENTITY",
        }

        explicit_code = detail.get("code")

        if explicit_code in allowed_codes:
            code = explicit_code
            message = (
                detail.get("message")
                or "Request could not be completed"
            )

            if isinstance(
                detail.get("account_status"),
                str,
            ):
                error["account_status"] = detail[
                    "account_status"
                ]

            if isinstance(
                detail.get("current_tribe_id"),
                str,
            ):
                error["current_tribe_id"] = detail[
                    "current_tribe_id"
                ]

            if isinstance(
                detail.get("current_tribe_name"),
                str,
            ):
                error["current_tribe_name"] = detail[
                    "current_tribe_name"
                ]

            if detail.get("details") is not None:
                error["details"] = jsonable_encoder(detail["details"])

    error.update(
        {
            "code": code,
            "message": message,
        }
    )

    return JSONResponse(
        status_code=exc.status_code,
        headers=headers,
        content={
            "success": False,
            "error": error,
        },
    )


@app.exception_handler(RequestValidationError)
async def discovery_validation_exception_handler(
    request: Request,
    exc: RequestValidationError,
):
    """Standardize Pydantic/FastAPI validation responses on Discovery endpoints only."""
    if request.url.path.startswith("/api/commerce/seller-registration"):
        errors = [
            {"loc": e.get("loc"), "msg": e.get("msg"), "type": e.get("type")}
            for e in exc.errors()
        ]
        first_msg = errors[0].get("msg", "Request validation failed") if errors else "Request validation failed"
        return JSONResponse(
            status_code=422,
            content={
                "success": False,
                "error": {
                    "code": "SELLER_APP_VALIDATION_FAILED",
                    "message": str(first_msg),
                    "details": jsonable_encoder(errors),
                },
            },
        )
    if request.url.path.startswith(("/api/admin/discovery", "/api/discovery")):
        errors = exc.errors()
        first_msg = errors[0].get("msg", "Validation error") if errors else "Validation error"
        return JSONResponse(
            status_code=422,
            content={
                "success": False,
                "error": {
                    "code": "DISCOVERY_VALIDATION_ERROR",
                    "message": str(first_msg),
                    "details": jsonable_encoder(errors, custom_encoder={Exception: str}),
                },
            },
        )
    return await request_validation_exception_handler(request, exc)

# --- RUN DATABASE MIGRATIONS (opt-in only so existing local DB is untouched) ---
if os.environ.get("RUN_STARTUP_MIGRATIONS", "false").lower() == "true":
    try:
        from migrations.runners.apply_transformation_migration import migrate
        logger.info("[MIGRATION] Running startup database migrations...")
        migrate()
    except Exception as e:
        logger.warning("[MIGRATION] Database migration skipped or failed: %s", e)

    try:
        from migrations.runners.apply_stories_migration import migrate as migrate_stories
        logger.info("[MIGRATION] Running stories database migration...")
        migrate_stories()
    except Exception as e:
        logger.warning("[MIGRATION] Stories migration skipped or failed: %s", e)


    try:
        from migrations.runners.apply_silver_club_membership_migration import migrate as migrate_silver_club
        migrate_silver_club()
    except Exception:
        logger.exception("[MIGRATION] Silver Club membership migration failed")


#onboarding routes
app.include_router(onboarding_router)


# --- NEW API ROUTERS (JWT-authenticated) ---
app.include_router(auth_router, prefix="/v1/auth", tags=["Auth V1"])
app.include_router(auth_router, prefix="/api/auth", tags=["Auth"])
app.include_router(users_router, prefix="/api/users-v2", tags=["Users V2"])
app.include_router(users_router, prefix="/api/users", tags=["Users"])
app.include_router(health_router, prefix="/api/health", tags=["Health"])
app.include_router(experts_router, prefix="/api/experts", tags=["Experts"])
app.include_router(programs_router, prefix="/api/programs", tags=["Programs"])
app.include_router(masterclass_router, prefix="/api/masterclass", tags=["Masterclass"])
app.include_router(platform_router, prefix="/api/platform", tags=["Platform"])
app.include_router(snapshots_router, prefix="/api/snapshots", tags=["Snapshots"])
app.include_router(challenges_router, prefix="/api/challenges-v2", tags=["Challenges & Buddies"])
app.include_router(bug_reports_router, prefix="/api/bug-reports", tags=["Bug Reports"])
app.include_router(messaging_router, prefix="/api/messaging", tags=["Messaging"])
app.include_router(board_router, prefix="/api/v1/board", tags=["Board"])
app.include_router(webhooks_router, prefix="/api/webhooks", tags=["Webhooks"])
app.include_router(admin_router, prefix="/api/admin", tags=["Admin"])
app.include_router(learnhub_admin_router, prefix="/api/learnhub-admin", tags=["Learn Hub Admin"])
app.include_router(admin_ui_router, prefix="/admin", tags=["Admin UI"])
_admin_static_dir = BASE_DIR / "admin-panel" / "static"
if _admin_static_dir.is_dir():
    app.mount("/static/admin", StaticFiles(directory=str(_admin_static_dir)), name="admin-static")

# --- Extracted routers (preserve original URL paths) ---
app.include_router(tribes_router, prefix="/api/tribes", tags=["Tribes"])
app.include_router(notifications_router, prefix="/api/notifications", tags=["Notifications"])
app.include_router(notification_actions_router, prefix="/api", tags=["Notification Actions"])
app.include_router(sessions_router, prefix="/api/sessions", tags=["Mind Mirror Sessions"])
app.include_router(sessions_legacy_router, prefix="/api", tags=["Mind Mirror Legacy"])
app.include_router(workouts_router, prefix="/api/v1/workouts", tags=["Workouts"])

app.include_router(workouts_v1_router, prefix="/api/v1", tags=["Workouts V1"])
app.include_router(activity_router, prefix="/api/v1/activity", tags=["Activity"])
app.include_router(running_router, prefix="/api/v1/activity")
app.include_router(nutrition_router, prefix="/api/nutrition", tags=["Nutrition"])
app.include_router(pattern_break_router, prefix="/api/pattern-break", tags=["Pattern Break"])
app.include_router(slash_demon_router, prefix="/api/slash-demon", tags=["Slash Demon"])
app.include_router(transformation_router, prefix="/api/workout", tags=["Workout Sessions"])
app.include_router(dashboard_router, prefix="/api/dashboard", tags=["Dashboard"])
app.include_router(users_alias_router, prefix="/api/user", tags=["User (alias)"])
app.include_router(thoughts_router, prefix="/api/thoughts", tags=["Thoughts"])
app.include_router(events_router, prefix="/api/events", tags=["Events"])
app.include_router(wellness_router, prefix="/api/events/wellness", tags=["Wellness"])
app.include_router(stories_router, prefix="/api/stories", tags=["Stories"])
app.include_router(careers_router, prefix="/api/careers", tags=["Careers"])
app.include_router(account_router)
app.include_router(moderation_router, prefix="/api/moderation", tags=["Moderation (staged)"])
app.include_router(admin_discovery_router, prefix="/api/admin/discovery", tags=["Admin Discovery"])
app.include_router(discovery_router, prefix="/api/discovery", tags=["Discovery"])
app.include_router(wallet_router, prefix="/api/wallet", tags=["Wallet"])
app.include_router(xp_router, prefix="/api/xp", tags=["XP & Ranks"])
app.include_router(leaderboards_router, prefix="/api/leaderboards", tags=["Leaderboards"])
app.include_router(achievements_router, prefix="/api/achievements", tags=["Achievements"])
app.include_router(commerce_admin_catalog_router, prefix="/api/admin/commerce", tags=["Admin Commerce Catalog"])
app.include_router(commerce_inventory_router, prefix="/api/admin/commerce/inventory", tags=["Admin Commerce Inventory"])
app.include_router(commerce_orders_admin_router, prefix="/api/admin/commerce/orders", tags=["Admin Commerce Orders"])
app.include_router(commerce_returns_admin_router, prefix="/api/admin/commerce/returns", tags=["Admin Commerce Returns"])
app.include_router(commerce_checkouts_admin_router, prefix="/api/admin/commerce/checkouts", tags=["Admin Commerce Checkouts"])
app.include_router(commerce_orders_seller_router, prefix="/api/admin/commerce/sellers", tags=["Admin Commerce Seller Orders"])
app.include_router(commerce_seller_form_router, prefix="/api/admin/commerce/seller-registration-forms", tags=["Admin Seller Registration Forms"])
app.include_router(commerce_seller_applications_router, prefix="/api/commerce/seller-registration", tags=["Seller Registration Applications"])
app.include_router(commerce_seller_review_router, prefix="/api/admin/commerce/seller-applications", tags=["Admin Seller Application Review"])
app.include_router(commerce_company_router, prefix="/api/commerce/company", tags=["Company Brand & Product Portal"])
app.include_router(commerce_checkout_router, prefix="/api/commerce", tags=["Commerce Cart & Checkout"])
app.include_router(commerce_orders_customer_router, prefix="/api/commerce", tags=["Commerce Orders"])
app.include_router(commerce_orders_webhook_router, prefix="/api/commerce", tags=["Commerce Webhooks"])
app.include_router(commerce_media_router, prefix="/api/commerce", tags=["Commerce Media"])
app.include_router(discover_offers_public_router, prefix="/api/offers", tags=["Discover Offers"])
app.include_router(discover_offers_admin_router, prefix="/api/admin/offers", tags=["Admin Discover Offers"])

# --- ROOT & DOCS ---

@app.get("/")
def root():
    return {"status": "ok", "message": "HealthTribe Community API v2.0 (Supabase)"}

@app.get("/swagger", include_in_schema=False)
def swagger_alias():
    """Memorable alias for the FastAPI Swagger UI at /docs."""
    from fastapi.responses import RedirectResponse
    return RedirectResponse(url="/docs", status_code=307)

@app.get("/api/debug/admin-check")
def debug_admin_check(authorization: str = Header(None)):
    """Temporary diagnostic: checks the full admin auth chain. Remove after debugging."""
    from database import service_role_key
    from parallel_auth_service import validate_parallel_access_token

    result: dict[str, Any] = {
        "service_key_loaded": bool(service_role_key),
        "service_key_length": len(service_role_key) if service_role_key else 0,
        "service_key_prefix": service_role_key[:15] + "..." if service_role_key and len(service_role_key) > 15 else "EMPTY",
    }

    # Step 1: validate token
    if not authorization or not authorization.startswith("Bearer "):
        result["error"] = "No Bearer token"
        return result
    token = authorization.replace("Bearer ", "", 1)
    try:
        validated = validate_parallel_access_token(token)
        user_id = validated["user_id"]
        result["user_id"] = user_id
        result["email"] = validated.get("email")
    except Exception as e:
        result["auth_error"] = str(e)
        return result

    # Step 2: check user_roles with service client
    try:
        role_res = final_db_table("user_roles").select("*").eq("user_id", user_id).execute()
        result["user_roles"] = role_res.data
        result["has_admin_role"] = any(r.get("role") == "admin" for r in (role_res.data or []))
    except Exception as e:
        result["role_query_error"] = str(e)

    return result


def _resolve_local_media_target(source_bucket: str, object_path: str) -> Path:
    if not local_storage_enabled():
        raise HTTPException(status_code=404, detail="Not found")
    if source_bucket not in (PUBLIC_MEDIA_SOURCE_BUCKETS | PRIVATE_SOURCE_BUCKETS):
        raise HTTPException(status_code=404, detail="Media bucket not found")
    try:
        return local_object_path(source_bucket, object_path)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail="Invalid media path") from exc


@app.get("/local-media/{source_bucket}/{object_path:path}", include_in_schema=False)
def get_local_media_file(
    source_bucket: str,
    object_path: str,
    request: Request,
):
    target = _resolve_local_media_target(source_bucket, object_path)
    if source_bucket in PRIVATE_SOURCE_BUCKETS:
        if not verify_local_media_signature(
            "GET",
            source_bucket,
            object_path,
            request.query_params.get("exp"),
            request.query_params.get("sig"),
        ):
            raise HTTPException(status_code=403, detail="Unauthorized private media access")
    if not target.is_file():
        raise HTTPException(status_code=404, detail="Media not found")
    media_type, _ = mimetypes.guess_type(target.name)
    return FileResponse(target, media_type=media_type or "application/octet-stream")


@app.put("/local-media/{source_bucket}/{object_path:path}", include_in_schema=False)
async def put_local_media_file(source_bucket: str, object_path: str, request: Request):
    target = _resolve_local_media_target(source_bucket, object_path)
    if source_bucket in PRIVATE_SOURCE_BUCKETS:
        if not verify_local_media_signature(
            "PUT",
            source_bucket,
            object_path,
            request.query_params.get("exp"),
            request.query_params.get("sig"),
        ):
            raise HTTPException(status_code=403, detail="Unauthorized private media upload")
    contents = await request.body()
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(contents)
    return Response(status_code=200)

@app.get("/api-docs", response_class=HTMLResponse)
def get_interactive_docs():
    doc_path = BASE_DIR / "docs" / "api" / "flutter_docs.html"
    if doc_path.is_file():
        return FileResponse(doc_path, media_type="text/html")
    return FileResponse(BASE_DIR / "flutter_docs.html", media_type="text/html")

@app.get("/API.md")
def get_api_md():
    api_path = BASE_DIR / "docs" / "api" / "API.md"
    if api_path.is_file():
        return FileResponse(api_path)
    return FileResponse(BASE_DIR / "API.md")




# --- METADATA ---

@app.get("/api/metadata/goals", response_model=List[GoalType])
def get_available_goals():
    """Returns all available community goals."""
    return [e for e in GoalType]

@app.get("/api/metadata/levels", response_model=List[ExperienceLevel])
def get_experience_levels():
    """Returns all available experience levels."""
    return [e for e in ExperienceLevel]


from fastapi.openapi.utils import get_openapi


def _custom_openapi():
    if app.openapi_schema:
        return app.openapi_schema
    schema = get_openapi(
        title=app.title,
        version=app.version,
        description=app.description,
        routes=app.routes,
    )
    components = schema.setdefault("components", {})
    schemes = components.setdefault("securitySchemes", {})
    schemes["BearerAuth"] = {"type": "http", "scheme": "bearer", "bearerFormat": "JWT"}
    schema["security"] = [{"BearerAuth": []}]
    app.openapi_schema = schema
    return app.openapi_schema


app.openapi = _custom_openapi


if __name__ == "__main__":
    import uvicorn
    uvicorn.run("main:app", host="0.0.0.0", port=8000, reload=True)
