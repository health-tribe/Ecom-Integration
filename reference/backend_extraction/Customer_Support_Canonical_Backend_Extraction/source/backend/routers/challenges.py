from fastapi import APIRouter, HTTPException, Depends, Query, UploadFile, File
from pydantic import BaseModel, Field, field_validator
from typing import Optional, List
from enum import Enum
import re
import logging
from uuid import uuid4
from fastapi import Request
from pydantic import ValidationError
from starlette.datastructures import UploadFile as StarletteUploadFile
from services.challenge_image_validation import (
    MAX_IMAGE_BYTES,
    card_image_payload,
    resolve_card_image_info,
    validate_challenge_image,
)

from integrations.storage import (
    put_object_bytes,
    delete_object,
    public_media_api_url,
)
from auth_deps import get_current_user
from canonical_identity import (
    CanonicalIdentityLookupError,
    get_linked_user_ids,
    resolve_many_to_canonical_strict,
)
from notification_delivery import create_app_notification
from routers.admin import require_admin_role
from repositories.profiles import profile_table
from repositories.notifications import notification_table
from repositories.buddy_sharing import buddy_sharing_table
from repositories.challenges import challenge_table
from uuid import UUID
from urllib.parse import quote
from repositories.challenges import get_official_challenge_overview, official_experience
# Admin-only official challenge creation; legacy Buddy Challenge code is unchanged.
from datetime import date
import json
from decimal import Decimal
from typing import Any, Literal

from services.reward_engine import REWARD_TRIGGER_TYPES, validate_challenge_rewards
from services.activity_adapters import (
    ACTIVITY_SOURCE_REGISTRY,
    get_activity_source_capabilities,
    is_source_publishable,
    revoke_manual_official_check_in,
    submit_manual_official_check_in,
    validate_activity_source_config,
)


import psycopg2
from pydantic import ConfigDict, model_validator
from repositories.profiles import _get_connection
from repositories.challenges import (
    ChallengeTemplateNotFound,
    OfficialChallengeNotFound,
    OfficialChallengeNotEditable,
    OfficialChallengeVersionConflict,
    create_official_challenge,
    OfficialChallengeInvalidDraft,
    delete_official_draft,
    delete_social_challenge,
    withdraw_official_challenge,
    publish_official_challenge,
    update_official_challenge,
    list_available_official_challenges,
    join_official_challenge,
    quit_official_challenge,
    set_official_draft_card_image,
    OfficialChallengeEnrollmentRequired,
    get_official_challenge_progress,
    list_official_challenge_enrollments,
)
from routers.activity import get_max_daily_steps
from services.official_challenge_activity import recover_pending_step_challenges
logger = logging.getLogger("healthtribe.challenges")

router = APIRouter()

UUID_PATTERN = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
    re.IGNORECASE,
)


def validate_uuid(value: str, field_name: str = "id") -> str:
    if not UUID_PATTERN.match(value):
        raise HTTPException(status_code=422, detail=f"Invalid UUID format for {field_name}: {value}")
    return value
def _require_social_challenge(challenge: dict) -> None:
    """Prevent legacy Buddy APIs from operating on official challenges."""
    if challenge.get("challenge_kind") != "SOCIAL":
        raise HTTPException(
            status_code=404,
            detail="Challenge not found",
        )

# --- ENUMS ---

class BuddyStatus(str, Enum):
    PENDING = "PENDING"
    ACCEPTED = "ACCEPTED"
    DECLINED = "DECLINED"
    REMOVED = "REMOVED"


class ChallengeStatus(str, Enum):
    ONGOING = "ONGOING"
    FINISHED = "FINISHED"
    ABORTED = "ABORTED"


class IntensityLevel(str, Enum):
    LOW = "LOW"
    MEDIUM = "MEDIUM"
    HIGH = "HIGH"


# --- MODELS ---

class BuddyRequest(BaseModel):
    buddy_id: str

    @field_validator("buddy_id")
    @classmethod
    def buddy_id_valid(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("buddy_id is required")
        return v


class BuddyRespondRequest(BaseModel):
    status: str

    @field_validator("status")
    @classmethod
    def status_valid(cls, v: str) -> str:
        v = v.strip().upper()
        if v not in ["ACCEPTED", "DECLINED"]:
            raise ValueError("status must be ACCEPTED or DECLINED")
        return v


class SendChallengeRequest(BaseModel):
    template_id: str
    friend_ids: List[str]

    @field_validator("template_id")
    @classmethod
    def template_id_valid(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("template_id is required")
        return v

    @field_validator("friend_ids")
    @classmethod
    def friend_ids_valid(cls, v: List[str]) -> List[str]:
        if not v:
            raise ValueError("friend_ids is required and cannot be empty")
        return v


class BuddyRemoveRequest(BaseModel):
    buddy_id: Optional[str] = None

    @field_validator("buddy_id")
    @classmethod
    def buddy_id_clean(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return v
        v = v.strip()
        if not v:
            return None
        return v


class LogProgressRequest(BaseModel):
    progress: float
    steps_logged: Optional[int] = None

    @field_validator("progress")
    @classmethod
    def progress_valid(cls, v: float) -> float:
        if v < 0 or v > 1:
            raise ValueError("progress must be between 0 and 1")
        return v


# --- OFFICIAL CHALLENGE CREATION (ADMIN ONLY) ---
# Rules are validated definitions, not executable instructions.

class AdminChallengeActivity(BaseModel):
    model_config = ConfigDict(extra="forbid")

    activity_code: str = Field(min_length=1, max_length=80, pattern=r"^[A-Z][A-Z0-9_]*$")
    activity_name: str = Field(min_length=1, max_length=200)
    description: Optional[str] = None
    source_type: Literal[
        "WORKOUT_SESSION", "NUTRITION_DIARY", "STORY",
        "USER_VITAL", "STEP_COUNT", "RUNNING_DISTANCE", "MANUAL", "EXTERNAL",
    ]
    source_filter: dict[str, Any] = Field(default_factory=dict)
    target_value: Decimal = Field(gt=0, allow_inf_nan=False)
    target_unit: str = Field(default="count", min_length=1, max_length=50)
    aggregation: Literal["COUNT", "SUM", "MAX"] = "COUNT"
    is_required: bool = True
    is_active: bool = True
    sort_order: int = 0

    @field_validator("activity_name", "target_unit")
    @classmethod
    def no_blank_fields(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("Value cannot be blank")
        return value

    @model_validator(mode="after")
    def validate_source_filter(self):
        validate_activity_source_config(
            source_type=self.source_type,
            aggregation=self.aggregation,
            source_filter=self.source_filter,
            target_value=self.target_value,
            max_daily_steps=get_max_daily_steps(),
        )
        return self


INTEGRATED_ACTIVITY_SOURCES = frozenset(
    k for k, v in ACTIVITY_SOURCE_REGISTRY.items() if v.get("publishable")
)
SCHEMA_ONLY_ACTIVITY_SOURCES = frozenset(
    k for k, v in ACTIVITY_SOURCE_REGISTRY.items() if not v.get("publishable")
)


def get_activity_source_support(source_type: str) -> str:
    return ACTIVITY_SOURCE_REGISTRY.get(source_type, {}).get("capability_status", "SCHEMA_ONLY")


def _validate_completion_rule(
    node: Any,
    codes: set[str],
    depth: int = 0,
    scope_period: str | None = None,
    duration_days: int | None = None,
) -> None:
    """Validate a completion_rule AST's syntax, scope nesting, and duration bounds."""
    if not isinstance(node, dict) or depth > 8:
        raise ValueError("completion_rule must be an object (max depth 8)")
    op = node.get("op")
    if op in ("ALL", "ANY", "AT_LEAST"):
        keys = {"op", "rules"} | ({"minimum"} if op == "AT_LEAST" else set())
        children = node.get("rules")
        if set(node) != keys or not isinstance(children, list) or not 1 <= len(children) <= 20:
            raise ValueError(f"Invalid {op} rule")
        if op == "AT_LEAST" and (
            type(node["minimum"]) is not int
            or not 1 <= node["minimum"] <= len(children)
        ):
            raise ValueError("AT_LEAST minimum must be within the child rule count")
        for child in children:
            _validate_completion_rule(child, codes, depth + 1, scope_period, duration_days)
    elif op == "ACTIVITY":
        if set(node) != {"op", "activity_code", "period"}:
            raise ValueError("ACTIVITY needs activity_code and period")
        period = node["period"]
        if (not isinstance(node["activity_code"], str)
                or node["activity_code"] not in codes
                or period not in ("DAY", "WEEK", "CHALLENGE")):
            raise ValueError("Unknown activity_code or invalid period")
        if scope_period is not None:
            if period == "CHALLENGE":
                raise ValueError("CHALLENGE activity cannot be nested inside PERIOD_COUNT or STREAK")
            if period != scope_period:
                raise ValueError(f"Mixed period {period} is not allowed inside {scope_period} scope")
    elif op == "PERIOD_COUNT":
        if scope_period is not None:
            raise ValueError("Nested PERIOD_COUNT is not supported")
        if set(node) != {"op", "period", "minimum", "condition"}:
            raise ValueError("PERIOD_COUNT needs period, minimum, condition")
        period = node["period"]
        if (period not in ("DAY", "WEEK")
                or type(node["minimum"]) is not int
                or not 1 <= node["minimum"] <= 365):
            raise ValueError("Invalid PERIOD_COUNT period or minimum")
        if duration_days is not None:
            max_allowed = duration_days if period == "DAY" else ((duration_days - 1) // 7) + 2
            if node["minimum"] > max_allowed:
                raise ValueError(f"PERIOD_COUNT({period}) minimum {node['minimum']} exceeds duration_days")
        _validate_completion_rule(node["condition"], codes, depth + 1, period, duration_days)
    elif op == "STREAK":
        if scope_period is not None:
            raise ValueError("Nested STREAK is not supported")
        if set(node) != {"op", "days", "condition"}:
            raise ValueError("STREAK needs days and condition")
        if type(node["days"]) is not int or not 1 <= node["days"] <= 365:
            raise ValueError("STREAK days must be between 1 and 365")
        if duration_days is not None and node["days"] > duration_days:
            raise ValueError(f"STREAK days {node['days']} exceeds duration_days {duration_days}")
        _validate_completion_rule(node["condition"], codes, depth + 1, "DAY", duration_days)
    else:
        raise ValueError(f"Unsupported completion_rule operator: {op}")

def _contains_nul(value):
    if isinstance(value, str):
        return "\x00" in value

    if isinstance(value, dict):
        return any(
            _contains_nul(key) or _contains_nul(item)
            for key, item in value.items()
        )

    if isinstance(value, list):
        return any(_contains_nul(item) for item in value)

    return False

class AdminChallengeReward(BaseModel):
    model_config = ConfigDict(extra="forbid")

    reward_code: str = Field(min_length=1, max_length=80, pattern=r"^[A-Z][A-Z0-9_]*$")
    reward_name: str = Field(min_length=1, max_length=200)
    description: Optional[str] = Field(default=None, max_length=500)
    gold_amount: int = Field(default=0, ge=0)
    silver_amount: int = Field(default=0, ge=0)
    xp_amount: int = Field(default=0, ge=0)
    trigger_type: Literal[
        "JOIN", "DAILY_COMPLETION", "WEEKLY_COMPLETION", "CONSECUTIVE_DAYS",
        "TOTAL_COMPLETED_DAYS", "ACTIVITY_COMPLETION", "PARTIAL_ACTIVITY",
        "CUMULATIVE_TARGET", "CHALLENGE_COMPLETION", "CUSTOM_RULE",
    ]
    trigger_value: int = Field(default=0, ge=0)
    activity_code: Optional[str] = Field(default=None, max_length=80)
    reward_rule: Optional[dict[str, Any]] = None
    evaluation_period: Literal["EVENT", "DAY", "WEEK", "CHALLENGE"] = "CHALLENGE"
    frequency: Literal["ONCE_PER_CYCLE", "PER_EVENT", "DAILY", "WEEKLY", "MILESTONE"] = "ONCE_PER_CYCLE"
    stacking_mode: Literal["STACKABLE", "HIGHEST_ONLY"] = "STACKABLE"
    reward_group: Optional[str] = Field(default=None, max_length=80)
    tier_order: int = Field(default=0, ge=0)
    reversal_policy: Optional[Literal["RETAIN", "REVERSE"]] = None
    max_claims_per_day: Optional[int] = Field(default=None, gt=0)
    max_claims_per_cycle: Optional[int] = Field(default=None, gt=0)
    is_active: bool = True


class MilestoneFreezeGrant(BaseModel):
    model_config = ConfigDict(extra="forbid")

    streak_days: int = Field(ge=1, le=365)
    grant_count: int = Field(ge=1, le=10)


class StreakRecoveryConfig(BaseModel):
    model_config = ConfigDict(extra="forbid")

    enabled: bool = False
    initial_free_freezes: int = Field(default=0, ge=0, le=30)
    max_freeze_inventory: int = Field(default=5, ge=0, le=50)
    milestone_freeze_grants: List[MilestoneFreezeGrant] = Field(default_factory=list, max_length=20)
    auto_consume_freeze: bool = False
    allow_free_freeze: bool = True
    allow_coin_repair: bool = True
    freeze_cost_gold: int = Field(default=0, ge=0)
    freeze_cost_silver: int = Field(default=0, ge=0)
    repair_cost_gold: int = Field(default=0, ge=0)
    repair_cost_silver: int = Field(default=0, ge=0)
    coin_cost_step_silver: int = Field(default=0, ge=0)
    recovery_days: int = Field(default=3, ge=1, le=30)
    max_recoveries_per_challenge: Optional[int] = Field(default=None, ge=1, le=365)
    max_consecutive_protected_days: Optional[int] = Field(default=None, ge=1, le=30)
    qualifies_for_milestones: bool = True
    qualifies_for_completion: bool = True


class AdminChallengeCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    template_id: Optional[UUID] = None
    title: str = Field(min_length=1, max_length=200)
    duration_days: int = Field(ge=1, le=365)
    description: Optional[str] = Field(default=None, max_length=500)
    instructions: Optional[str] = Field(default=None, max_length=4000)
    metadata: dict[str, Any] = Field(default_factory=dict)
    max_participants: Optional[int] = Field(default=None, ge=1)
    reward_budget_silver: Optional[int] = Field(default=None, ge=0)
    reward_budget_xp: Optional[int] = Field(default=None, ge=0)
    enforce_reward_budget: bool = False
    expected_version_lock: Optional[int] = Field(default=None, ge=1)
    progress_prompt_text: Optional[str] = Field(
        default=None,
        max_length=120
    )    
    completion_mode: Literal["STREAK", "TOTAL_DAYS"] = "STREAK"
    timezone: str = Field(default="Asia/Kolkata", min_length=1, max_length=100)
    activity_reversal_policy: Literal["RETAIN", "REVERSE"] = "RETAIN"
    rules: dict[str, Any]
    activities: List[AdminChallengeActivity] = Field(min_length=1, max_length=50)
    rewards: List[AdminChallengeReward] = Field(default_factory=list, max_length=50)
    @field_validator("progress_prompt_text")
    @classmethod
    def normalize_progress_prompt_text(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None
        return value.strip() or None   
    
    @field_validator("title", "timezone")
    @classmethod
    def no_blank_strings(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("Value cannot be blank")
        return value
    @field_validator("description")
    @classmethod
    def normalize_description(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None

        value = value.strip()
        return value or None
    @model_validator(mode="after")
    def validate_configuration(self):
        codes = [item.activity_code for item in self.activities]
        if _contains_nul(self.model_dump(mode="python")):
            raise ValueError("NUL characters are not allowed")
        if len(set(codes)) != len(codes):
            raise ValueError("Duplicate activity_code")
        rules = self.rules
        if "completion_rule" in rules:
            if not any(item.is_active for item in self.activities):
                raise ValueError("At least one active activity is necessary")
        elif not any(item.is_required and item.is_active for item in self.activities):
            raise ValueError("At least one active required activity is necessary")
        if type(rules.get("schema_version")) is not int or rules["schema_version"] != 1:
            raise ValueError("rules.schema_version must be integer 1")
        allowed = {
            "schema_version", "minimum_completed_days", "required_streak_days",
            "daily_completion_required", "resets_streak_on_miss",
            "terminates_on_miss", "completion_rule", "streak_recovery",
            "eligibility",
        }
        unexpected = set(rules) - allowed
        if unexpected:
            raise ValueError(f"Unsupported rule fields: {sorted(unexpected)}")
        for key in ("minimum_completed_days", "required_streak_days"):
            if key in rules and (type(rules[key]) is not int
                                 or not 1 <= rules[key] <= self.duration_days):
                raise ValueError(f"{key} must be between 1 and duration_days")
        for key in ("daily_completion_required", "resets_streak_on_miss", "terminates_on_miss"):
            if key in rules and type(rules[key]) is not bool:
                raise ValueError(f"{key} must be boolean")
        if "completion_rule" in rules:
            _validate_completion_rule(
                rules["completion_rule"], set(codes), duration_days=self.duration_days
            )
        if "streak_recovery" in rules:
            StreakRecoveryConfig.model_validate(rules["streak_recovery"])
        try:
            rule_size = len(json.dumps(rules, allow_nan=False).encode("utf-8"))
            filter_size = len(json.dumps(
                [a.source_filter for a in self.activities], allow_nan=False,
            ).encode("utf-8"))
        except (TypeError, ValueError, OverflowError) as exc:
            raise ValueError("Rules and filters must be finite JSON") from exc
        if rule_size > 16384 or filter_size > 16384:
            raise ValueError("Rules or filters exceed 16 KiB")
        if self.rewards:
            validate_challenge_rewards(
                [r.model_dump(mode="python") for r in self.rewards],
                set(codes),
            )
        return self


async def parse_official_challenge_create_request(
    request: Request,
) -> tuple[AdminChallengeCreate, tuple[bytes, str, str] | None]:
    """Accept existing JSON or multipart challenge creation requests."""

    content_type = (
        request.headers.get("content-type", "")
        .split(";", 1)[0]
        .strip()
        .lower()
    )

    if content_type == "application/json":
        try:
            payload = await request.json()
            body = AdminChallengeCreate.model_validate(payload)
        except (ValueError, ValidationError):
            raise HTTPException(
                status_code=422,
                detail="Invalid challenge definition",
            )

        return body, None

    if content_type == "multipart/form-data":
        async with request.form(
            max_files=1,
            max_fields=1,
        ) as form:
            raw_definition = form.get("definition")

            if not isinstance(raw_definition, str):
                raise HTTPException(
                    status_code=422,
                    detail="definition must contain JSON",
                )

            try:
                body = AdminChallengeCreate.model_validate_json(
                    raw_definition
                )
            except (ValueError, ValidationError):
                raise HTTPException(
                    status_code=422,
                    detail="Invalid challenge definition",
                )

            image = form.get("image")

            if image is None:
                return body, None

            if not isinstance(image, StarletteUploadFile):
                raise HTTPException(
                    status_code=422,
                    detail="image must be a file",
                )

            contents = await image.read(MAX_IMAGE_BYTES + 1)

            if len(contents) > MAX_IMAGE_BYTES:
                raise HTTPException(
                    status_code=413,
                    detail="Image exceeds 2 MB",
                )

            try:
                validated_image = validate_challenge_image(
                    contents,
                    image.filename or "",
                    image.content_type or "",
                )
            except ValueError as exc:
                raise HTTPException(
                    status_code=400,
                    detail=str(exc),
                )

            return body, validated_image

    raise HTTPException(
        status_code=415,
        detail="Use application/json or multipart/form-data",
    )

class TemplateCreate(BaseModel):
    title: str = Field(..., min_length=1, max_length=200)
    description: Optional[str] = None
    intensity: IntensityLevel = IntensityLevel.MEDIUM
    duration: Optional[str] = Field(None, max_length=50)
    time_estimate: Optional[str] = Field(None, max_length=50)
    icon_url: Optional[str] = Field(None, max_length=1000)
    sort_order: Optional[int] = 0


class TemplateUpdate(BaseModel):
    title: Optional[str] = Field(None, min_length=1, max_length=200)
    description: Optional[str] = None
    intensity: Optional[IntensityLevel] = None
    duration: Optional[str] = Field(None, max_length=50)
    time_estimate: Optional[str] = Field(None, max_length=50)
    icon_url: Optional[str] = Field(None, max_length=1000)
    sort_order: Optional[int] = None
    is_active: Optional[bool] = None


# --- HELPERS ---

def _enrich_buddy(buddy: dict) -> dict:
    """Add profile info for the buddy user."""
    buddy_user_id = buddy.get("buddy_id")
    relation_id = buddy.get("id")
    if buddy_user_id:
        buddy["relation_id"] = relation_id
        buddy["id"] = buddy_user_id
        try:
            profile = profile_table() \
                .select("full_name, avatar_url") \
                .eq("id", buddy_user_id).execute()
            if profile.data:
                buddy["buddy_name"] = profile.data[0].get("full_name")
                buddy["buddy_avatar"] = profile.data[0].get("avatar_url")
                buddy["full_name"] = profile.data[0].get("full_name")
                buddy["avatar_url"] = profile.data[0].get("avatar_url")
        except Exception as e:
            logger.warning("Failed to enrich buddy profile %s: %s", buddy_user_id, e)
    return buddy


def _get_accepted_buddy_ids(user_id: str) -> list:
    """Get list of user IDs who are accepted buddies."""
    buddy_ids = set()
    try:
        # Where I sent request
        sent = buddy_sharing_table("buddies").select("buddy_id") \
            .eq("user_id", user_id).eq("status", "ACCEPTED").execute()
        for b in (sent.data or []):
            buddy_ids.add(b["buddy_id"])
        # Where I received request
        received = buddy_sharing_table("buddies").select("user_id") \
            .eq("buddy_id", user_id).eq("status", "ACCEPTED").execute()
        for b in (received.data or []):
            buddy_ids.add(b["user_id"])
    except Exception as e:
        logger.warning("Failed to fetch buddy IDs for %s: %s", user_id, e)
    return list(buddy_ids)


def _enrich_participants(participants: list) -> list:
    """Add profile info to participant list."""
    if not participants:
        return []
    user_ids = list(dict.fromkeys(str(p["user_id"]) for p in participants if p.get("user_id")))
    id_map = resolve_many_to_canonical_strict(user_ids)
    # One participant per canonical owner for responses and winner selection.
    # Prefer the highest recorded progress; NEVER add alias scores together.
    unique = {}
    order = []
    for participant in participants:
        alias = str(participant.get("user_id") or "")
        if not alias:
            continue
        canonical = id_map[alias]
        item = {**participant, "user_id": canonical}
        if canonical not in unique:
            order.append(canonical)
            unique[canonical] = item
        elif (item.get("progress") or 0) > (unique[canonical].get("progress") or 0):
            unique[canonical] = item
    participants = [unique[key] for key in order]
    user_ids = order
    profile_map = {}
    if user_ids:
        try:
            profiles = profile_table() \
                .select("id, full_name, avatar_url") \
                .in_("id", user_ids).execute()
            for p in (profiles.data or []):
                profile_map[str(p["id"])] = p
        except Exception as e:
            logger.warning("Failed to enrich participant profiles: %s", e)
    for p in participants:
        profile = profile_map.get(str(p.get("user_id")), {})
        full_name = profile.get("full_name")
        avatar_url = profile.get("avatar_url")
        p["name"] = full_name
        p["avatar_url"] = avatar_url
        p["user_name"] = full_name
        p["user_avatar"] = avatar_url
    return participants


def _profile_summary(user_id: str) -> dict:
    try:
        response = profile_table() \
            .select("full_name, avatar_url") \
            .eq("id", user_id).limit(1).execute()
        if response.data:
            return response.data[0]
    except Exception as e:
        logger.warning("Failed to fetch profile summary for %s: %s", user_id, e)
    return {}


def _challenge_with_details(challenge: dict, current_user_id: Optional[str] = None) -> dict:
    """Attach template + participant details to a challenge row."""
    if challenge.get("template_id"):
        tmpl = challenge_table("challenge_templates").select("*") \
            .eq("id", challenge["template_id"]).execute()
        challenge["template"] = tmpl.data[0] if tmpl.data else None

    parts = challenge_table("challenge_participants").select("*") \
        .eq("challenge_id", challenge["id"]).execute()
    challenge["participants"] = _enrich_participants(parts.data or [])

    if current_user_id:
        my_p = next(
            (p for p in challenge["participants"] if str(p.get("user_id")) == str(current_user_id)),
            {},
        )
        challenge["my_progress"] = my_p.get("progress", 0)
        challenge["my_steps"] = my_p.get("steps_logged", 0)

    if challenge["participants"] and challenge.get("status") in ["FINISHED", "ABORTED"]:
        winner = max(challenge["participants"], key=lambda p: p.get("progress", 0))
        challenge["winner_id"] = winner.get("user_id")
        challenge["winner_name"] = winner.get("user_name")

    return challenge


# =============================================
# BUDDY ENDPOINTS
# =============================================

@router.get("/buddy")
def get_my_buddy(user_id: str = Depends(get_current_user)):
    """Get current user's buddy (accepted). Returns null if none."""
    # Check sent requests
    sent = buddy_sharing_table("buddies").select("*") \
        .eq("user_id", user_id).eq("status", "ACCEPTED").limit(1).execute()
    if sent.data:
        return _enrich_buddy(sent.data[0])

    # Check received requests
    received = buddy_sharing_table("buddies").select("*") \
        .eq("buddy_id", user_id).eq("status", "ACCEPTED").limit(1).execute()
    if received.data:
        row = received.data[0]
        # Swap perspective — enrich the requester as the buddy
        row["buddy_id"] = row["user_id"]
        return _enrich_buddy(row)

    return None


@router.post("/buddy/request", status_code=201)
def send_buddy_request(body: BuddyRequest, user_id: str = Depends(get_current_user)):
    """Send a buddy request to another user."""
    validate_uuid(body.buddy_id, "buddy_id")
    if body.buddy_id == user_id:
        raise HTTPException(status_code=400, detail="Cannot send buddy request to yourself")

    # Check if already buddies or pending
    existing = buddy_sharing_table("buddies").select("id, status") \
        .eq("user_id", user_id).eq("buddy_id", body.buddy_id).execute()
    if existing.data:
        status = existing.data[0]["status"]
        if status == "ACCEPTED":
            raise HTTPException(status_code=409, detail="Already buddies")
        if status == "PENDING":
            raise HTTPException(status_code=409, detail="Buddy request already pending")

    # Check reverse direction
    reverse = buddy_sharing_table("buddies").select("id, status") \
        .eq("user_id", body.buddy_id).eq("buddy_id", user_id).execute()
    if reverse.data:
        status = reverse.data[0]["status"]
        if status == "ACCEPTED":
            raise HTTPException(status_code=409, detail="Already buddies")
        if status == "PENDING":
            raise HTTPException(status_code=409, detail="This user already sent you a request")

    data = {
        "user_id": user_id,
        "buddy_id": body.buddy_id,
        "status": "PENDING",
    }
    res = buddy_sharing_table("buddies").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to send buddy request")
    request = res.data[0]
    requester = _profile_summary(user_id)
    requester_name = requester.get("full_name") or "Someone"
    create_app_notification(
        user_id=body.buddy_id,
        actor_id=user_id,
        notification_type="FRIEND_REQUEST",
        title="New buddy request",
        body=f"{requester_name} sent you a buddy request.",
        action_status="PENDING",
        action_table="ap_request_items",
        action_payload={
            "id": request["id"],
            "user_id": body.buddy_id,
            "request_type": "FRIEND_REQUEST",
            "title": "New buddy request",
            "body": f"{requester_name} sent you a buddy request.",
            "actor_avatar_uri": requester.get("avatar_url"),
            "status": "PENDING",
        },
        push_data={"request_id": str(request["id"])},
    )
    return _enrich_buddy(request)

@router.get("/buddy/requests")
def get_buddy_requests(user_id: str = Depends(get_current_user)):
    """Get pending buddy requests involving current user.

    Includes both incoming requests received by the current user and outgoing
    requests sent by the current user. The Flutter client uses the raw user_id
    and buddy_id pair to keep outgoing invites in the Pending state after a
    page reload.
    """
    try:
        incoming_res = buddy_sharing_table("buddies").select("*") \
            .eq("buddy_id", user_id).eq("status", "PENDING") \
            .order("created_at", desc=True).execute()
        outgoing_res = buddy_sharing_table("buddies").select("*") \
            .eq("user_id", user_id).eq("status", "PENDING") \
            .order("created_at", desc=True).execute()
    except Exception as e:
        logger.error("Failed to fetch buddy requests for %s: %s", user_id, e)
        raise HTTPException(status_code=500, detail="Failed to fetch buddy requests")

    requests = []
    requests.extend(incoming_res.data or [])
    requests.extend(outgoing_res.data or [])

    profile_ids = set()
    for req in requests:
        requester_id = req.get("user_id")
        recipient_id = req.get("buddy_id")
        if requester_id:
            profile_ids.add(str(requester_id))
        if recipient_id:
            profile_ids.add(str(recipient_id))

    profile_map = {}
    if profile_ids:
        try:
            profiles = profile_table() \
                .select("id, full_name, avatar_url") \
                .in_("id", list(profile_ids)).execute()
            for profile in profiles.data or []:
                profile_map[str(profile.get("id"))] = profile
        except Exception as e:
            logger.warning("Failed to fetch buddy request profile info: %s", e)

    for req in requests:
        requester_id = req.get("user_id")
        recipient_id = req.get("buddy_id")
        requester = profile_map.get(str(requester_id), {})
        recipient = profile_map.get(str(recipient_id), {})

        req["requester_id"] = requester_id
        req["recipient_id"] = recipient_id
        req["requester_name"] = requester.get("full_name")
        req["requester_avatar"] = requester.get("avatar_url")
        req["requester_avatar_url"] = requester.get("avatar_url")
        req["recipient_name"] = recipient.get("full_name")
        req["recipient_avatar"] = recipient.get("avatar_url")
        req["recipient_avatar_url"] = recipient.get("avatar_url")

    requests.sort(key=lambda item: item.get("created_at") or "", reverse=True)
    return requests

@router.put("/buddy/requests/{request_id}/respond")
def respond_buddy_request(
    request_id: str,
    body: BuddyRespondRequest,
    user_id: str = Depends(get_current_user),
):
    """Accept or decline a buddy request."""
    validate_uuid(request_id, "request_id")
    check = buddy_sharing_table("buddies").select("buddy_id, status") \
        .eq("id", request_id).execute()
    if not check.data:
        raise HTTPException(status_code=404, detail="Buddy request not found")
    if str(check.data[0].get("buddy_id")) != user_id:
        raise HTTPException(status_code=403, detail="Not authorized to respond to this request")
    if check.data[0].get("status") != "PENDING":
        raise HTTPException(status_code=409, detail="Request already responded to")

    res = buddy_sharing_table("buddies") \
        .update({"status": body.status}).eq("id", request_id).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to update buddy request")
    try:
        request_items = challenge_table("ap_request_items") \
            .select("notification_id") \
            .eq("id", request_id).execute()
        if request_items.data:
            notification_id = request_items.data[0].get("notification_id")
            challenge_table("ap_request_items") \
                .update({"status": body.status}).eq("id", request_id).execute()
            if notification_id:
                try:
                    notification_table("ap_notifications") \
                        .update({"read": True, "action_status": body.status}) \
                        .eq("id", notification_id).execute()
                except Exception:
                    notification_table("ap_notifications") \
                        .update({"read": True}) \
                        .eq("id", notification_id).execute()
    except Exception as e:
        logger.warning("Failed to update buddy notification action %s: %s", request_id, e)
    return res.data[0]

@router.delete("/buddy/remove")
def remove_buddy(
    body: Optional[BuddyRemoveRequest] = None,
    user_id: str = Depends(get_current_user),
):
    """Remove a buddy. If body.buddy_id is provided, remove only that pair;
    otherwise remove all ACCEPTED buddy rows (backwards-compatible)."""
    target_id: Optional[str] = body.buddy_id if body else None
    if target_id:
        validate_uuid(target_id, "buddy_id")

    if target_id:
        sent = buddy_sharing_table("buddies").select("id") \
            .eq("user_id", user_id).eq("buddy_id", target_id).eq("status", "ACCEPTED").execute()
        received = buddy_sharing_table("buddies").select("id") \
            .eq("user_id", target_id).eq("buddy_id", user_id).eq("status", "ACCEPTED").execute()
    else:
        sent = buddy_sharing_table("buddies").select("id") \
            .eq("user_id", user_id).eq("status", "ACCEPTED").execute()
        received = buddy_sharing_table("buddies").select("id") \
            .eq("buddy_id", user_id).eq("status", "ACCEPTED").execute()

    updated = False
    for row in (sent.data or []):
        buddy_sharing_table("buddies") \
            .update({"status": "REMOVED"}).eq("id", row["id"]).execute()
        updated = True
    for row in (received.data or []):
        buddy_sharing_table("buddies") \
            .update({"status": "REMOVED"}).eq("id", row["id"]).execute()
        updated = True

    if not updated:
        raise HTTPException(status_code=404, detail="No active buddy to remove")

    return {"status": "removed"}

@router.get("/buddy/friends")
def get_friends_list(user_id: str = Depends(get_current_user)):
    """Get list of accepted buddies (friends) for challenge picker."""
    buddy_ids = _get_accepted_buddy_ids(user_id)
    if not buddy_ids:
        return []

    profiles = profile_table() \
        .select("id, full_name, avatar_url") \
        .in_("id", buddy_ids).execute()
    return profiles.data or []

# =============================================
# CHALLENGE TEMPLATE ENDPOINTS
# =============================================

@router.get("/templates")
def get_challenge_templates(user_id: str = Depends(get_current_user)):
    """Get available challenge templates."""
    res = challenge_table("challenge_templates").select("*") \
        .eq("is_active", True) \
        .order("sort_order", desc=False) \
        .execute()
    return res.data or []
@router.get("/templates/{template_id}")
def get_challenge_template(template_id: str, user_id: str = Depends(get_current_user)):
    """Get single challenge template detail."""
    validate_uuid(template_id, "template_id")
    res = challenge_table("challenge_templates").select("*") \
        .eq("id", template_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Template not found")
    return res.data[0]


@router.post("/templates", status_code=201)
def create_challenge_template(
    body: TemplateCreate,
    admin_id: str = Depends(require_admin_role),
):
    """Admin: create a challenge template."""
    try:
        insert_data = {
            "title": body.title.strip(),
            "description": (body.description or "").strip() or None,
            "intensity": body.intensity.value,
            "duration": (body.duration or "").strip() or None,
            "time_estimate": (body.time_estimate or "").strip() or None,
            "icon_url": (body.icon_url or "").strip() or None,
            "sort_order": body.sort_order or 0,
            "is_active": True,
        }
        res = challenge_table("challenge_templates").insert(insert_data).execute()
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to create template")
        return res.data[0]
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Create challenge template error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to create template")


@router.put("/templates/{template_id}")
def update_challenge_template(
    template_id: str,
    body: TemplateUpdate,
    admin_id: str = Depends(require_admin_role),
):
    """Admin: update a challenge template."""
    validate_uuid(template_id, "template_id")
    try:
        existing = challenge_table("challenge_templates").select("id") \
            .eq("id", template_id).execute()
        if not existing.data:
            raise HTTPException(status_code=404, detail="Template not found")

        update_data: dict = {}
        if body.title is not None:
            update_data["title"] = body.title.strip()
        if body.description is not None:
            update_data["description"] = body.description.strip() or None
        if body.intensity is not None:
            update_data["intensity"] = body.intensity.value
        if body.duration is not None:
            update_data["duration"] = body.duration.strip() or None
        if body.time_estimate is not None:
            update_data["time_estimate"] = body.time_estimate.strip() or None
        if body.icon_url is not None:
            update_data["icon_url"] = body.icon_url.strip() or None
        if body.sort_order is not None:
            update_data["sort_order"] = body.sort_order
        if body.is_active is not None:
            update_data["is_active"] = body.is_active

        if not update_data:
            raise HTTPException(status_code=400, detail="No fields to update")

        res = challenge_table("challenge_templates").update(update_data) \
            .eq("id", template_id).execute()
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to update template")
        return res.data[0]
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Update challenge template error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to update template")


@router.delete("/templates/{template_id}")
def delete_challenge_template(
    template_id: str,
    admin_id: str = Depends(require_admin_role),
):
    """Admin: soft-delete a challenge template (sets is_active=false). Existing
    challenges that reference this template are left untouched."""
    validate_uuid(template_id, "template_id")
    try:
        existing = challenge_table("challenge_templates").select("id") \
            .eq("id", template_id).execute()
        if not existing.data:
            raise HTTPException(status_code=404, detail="Template not found")

        res = challenge_table("challenge_templates").update({"is_active": False}) \
            .eq("id", template_id).execute()
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to delete template")
        return {"message": "Template archived", "template_id": template_id}
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Delete challenge template error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to delete template")


# =============================================
# ADMIN CHALLENGE VIEW ENDPOINTS
# =============================================

def _validate_admin_challenge_timezone(timezone: str) -> None:
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT 1 FROM pg_timezone_names WHERE name = %s LIMIT 1",
                (timezone,),
            )
            if cur.fetchone() is None:
                raise HTTPException(
                    status_code=422,
                    detail="Unknown IANA timezone",
                )
    finally:
        conn.close()


def _validate_admin_publish_definition(definition: dict) -> None:
    """Validate saved rules, active references, and integrated activity sources."""
    validated = AdminChallengeCreate.model_validate(definition)

    active_activities = [a for a in validated.activities if a.is_active]
    active_codes = {activity.activity_code for activity in active_activities}
    unsupported_sources = sorted({
        activity.source_type
        for activity in active_activities
        if not is_source_publishable(activity.source_type)
    })
    if unsupported_sources:
        raise ValueError(
            f"Cannot publish challenge with unintegrated activity source_type(s): "
            f"{', '.join(unsupported_sources)}. Integrated sources: "
            f"{', '.join(sorted(INTEGRATED_ACTIVITY_SOURCES))}"
        )

    has_running = any(a.source_type == "RUNNING_DISTANCE" for a in active_activities)
    if has_running and bool(validated.rewards):
        from services.activity_adapters import is_running_rewards_enabled

        if not is_running_rewards_enabled():
            raise ValueError(
                "Publishing reward-bearing RUNNING_DISTANCE challenges is blocked until end-to-end reward verification is complete"
            )

    root = validated.rules.get("completion_rule")
    pending = [root] if root is not None else []

    while pending:
        node = pending.pop()

        if (
            node["op"] == "ACTIVITY"
            and node["activity_code"] not in active_codes
        ):
            raise ValueError("Completion rule references an inactive activity")

        pending.extend(node.get("rules", []))

        if "condition" in node:
            pending.append(node["condition"])


def _resolve_card_image_info(
    image_key: Optional[str],
    challenge_id: str = "",
) -> tuple[Optional[str], bool]:
    """Resolve a stored admin-uploads image key to a public media URL and SVG flag."""
    return resolve_card_image_info(
        image_key, challenge_id, url_builder=public_media_api_url
    )


def _card_image_payload(
    image_key: Optional[str],
    challenge_id: str = "",
) -> dict[str, Any]:
    """Build standard challenge card image response fields from a stored key."""
    return card_image_payload(
        image_key, challenge_id, url_builder=public_media_api_url
    )


def _upload_official_card_image(
    challenge_id: str,
    contents: bytes,
    content_type: str,
    extension: str,
) -> tuple[str, str, str]:
    """Validate URL config and upload an official challenge card image."""
    source_bucket = "admin-uploads"
    object_path = f"challenges/{challenge_id}/card/{uuid4().hex}.{extension}"

    try:
        image_url = public_media_api_url(source_bucket, object_path)
    except Exception:
        logger.exception("Challenge image URL configuration failed")
        raise HTTPException(
            status_code=503,
            detail="Image storage URL is not configured",
        )

    try:
        image_key = put_object_bytes(
            source_bucket,
            object_path,
            contents,
            content_type,
            private=False,
        )
    except Exception:
        logger.exception("Challenge image upload failed")
        raise HTTPException(
            status_code=503,
            detail="Unable to upload challenge image",
        )

    return image_key, image_url, object_path


@router.post("/admin/instances", status_code=201)
async def admin_create_official_challenge(
    request: Request,
    admin_id: str = Depends(require_admin_role),
):
    """Create an OFFICIAL draft from JSON or multipart form data."""

    try:
        # Step 1: Validate challenge definition and optional image.
        body, image = await parse_official_challenge_create_request(
            request
        )

        _validate_admin_challenge_timezone(body.timezone)

        # Step 2: Generate challenge ID before uploading.
        challenge_id = str(uuid4())

        image_key = None
        image_url = None
        object_path = None
        source_bucket = "admin-uploads"

        if image is not None:
            contents, content_type, extension = image
            image_key, image_url, object_path = _upload_official_card_image(
                challenge_id,
                contents,
                content_type,
                extension,
            )

        # Step 4: Create the challenge and config in one DB transaction.
        try:
            result = create_official_challenge(
                body.model_dump(),
                admin_id,
                challenge_id=challenge_id,
                card_image_key=image_key,
            )

        except Exception:
            # Database creation failed: clean up the uploaded image.
            if image_key is not None and object_path is not None:
                try:
                    delete_object(
                        source_bucket,
                        object_path,
                        private=False,
                    )
                except Exception:
                    logger.exception(
                        "Failed to clean up image after DB failure"
                    )
            raise

        # Preserve existing JSON response compatibility.
        if image_key is not None:
            result["card_image_key"] = image_key
            result["card_image_url"] = image_url

        return result

    except ChallengeTemplateNotFound:
        raise HTTPException(
            status_code=404,
            detail="Challenge template not found",
        )

    except HTTPException:
        raise

    except (psycopg2.Error, ValueError):
        logger.exception("Official challenge creation failed")
        raise HTTPException(
            status_code=500,
            detail="Unable to create challenge",
        )



@router.get("/official/available")
def get_available_official_challenges(
    page: int = Query(default=1, ge=1),
    limit: int = Query(default=20, ge=1, le=50),
    user_id: str = Depends(get_current_user),
):

    """Return published OFFICIAL challenges for Discover."""

    offset = (page - 1) * limit

    challenges = list_available_official_challenges(
        limit=limit,
        offset=offset,
    )

    results = []

    for challenge in challenges:
        results.append({
            "id": challenge["id"],
            "title": challenge["title"],
            "description": challenge["description"],
            "duration_days": challenge["duration_days"],
            **official_experience(challenge),
            **_card_image_payload(
                challenge.get("card_image_key"),
                str(challenge["id"]),
            ),
        })

    return results


@router.get("/official/{challenge_id}/overview")
def official_challenge_overview(
    challenge_id: UUID,
    user_id: str = Depends(get_current_user),
):
    """Return published OFFICIAL challenge overview for the inner challenge screen."""
    result = get_official_challenge_overview(str(challenge_id), str(user_id))

    if result is None:
        raise HTTPException(
            status_code=404,
            detail="Challenge not found",
        )

    result.update(official_experience(result))
    image_key = result.pop("card_image_key", None)
    result.update(_card_image_payload(image_key, str(challenge_id)))

    return result


@router.get("/official/enrollments")
@router.get("/enrollments")
def official_challenge_enrollments(
    status: Optional[str] = Query(default=None),
    user_id: str = Depends(get_current_user),
):
    """List authenticated user's Official Challenge enrollments with progress summary."""
    normalized_status = None
    if status is not None:
        normalized_status = status.strip().upper()
        if normalized_status not in ("ACTIVE", "COMPLETED", "ABORTED", "FAILED"):
            raise HTTPException(status_code=422, detail="Invalid enrollment status")

    items = list_official_challenge_enrollments(str(user_id), status=normalized_status)
    for item in items:
        image_key = item.pop("card_image_key", None)
        item.update(_card_image_payload(image_key, item["challenge_id"]))
    return items


@router.get("/official/{challenge_id}/progress")
@router.get("/{challenge_id}/progress")
def official_challenge_progress(
    challenge_id: UUID,
    user_id: str = Depends(get_current_user),
):
    """Return authoritative day-wise and activity-wise Official Challenge progress."""
    try:
        result = get_official_challenge_progress(str(challenge_id), str(user_id))
    except OfficialChallengeEnrollmentRequired:
        raise HTTPException(
            status_code=403,
            detail="You are not a participant in this challenge",
        )

    if result is None:
        raise HTTPException(
            status_code=404,
            detail="Challenge not found",
        )

    return result


@router.get("/admin/instances")
def admin_list_challenges(
    status: Optional[str] = None,
    lifecycle_state: Optional[str] = None,
    challenge_kind: Optional[str] = None,
    q: Optional[str] = None,
    include_archived: bool = False,
    summary_only: bool = False,
    sort_by: Literal["created_at", "updated_at", "title"] = "created_at",
    sort_order: Literal["asc", "desc"] = "desc",
    page: int = Query(1, ge=1),
    limit: int = Query(50, ge=1, le=100),
    admin_id: str = Depends(require_admin_role),
):
    """Admin: list challenge instances with search, filters, sorting, and pagination."""
    query = challenge_table("challenges").select("*").with_draft_titles()
    if lifecycle_state:
        normalized_state = lifecycle_state.strip().upper()
        if normalized_state == "DRAFT":
            query = (
                query.is_("archived_at", "null")
                .is_("withdrawn_at", "null")
                .is_("published_at", "null")
                .eq("status", "ONGOING")
            )
        elif normalized_state == "LIVE":
            query = (
                query.is_("archived_at", "null")
                .is_("withdrawn_at", "null")
                .is_("published_at", "not.null")
                .eq("status", "ONGOING")
            )
        elif normalized_state == "WITHDRAWN":
            query = query.is_("archived_at", "null").is_("withdrawn_at", "not.null")
        elif normalized_state == "ENDED":
            query = (
                query.is_("archived_at", "null")
                .is_("withdrawn_at", "null")
                .eq("status", "FINISHED")
            )
        elif normalized_state == "ARCHIVED":
            query = query.is_("archived_at", "not.null")
        else:
            raise HTTPException(status_code=422, detail="Invalid lifecycle_state")
    else:
        if status:
            normalized_status = status.strip().upper()
            if normalized_status not in ["ONGOING", "FINISHED", "ABORTED"]:
                raise HTTPException(status_code=422, detail="Invalid challenge status")
            query = query.eq("status", normalized_status)
        if not include_archived:
            query = query.is_("archived_at", "null")
    if challenge_kind:
        normalized_kind = challenge_kind.strip().upper()
        if normalized_kind not in ["OFFICIAL", "SOCIAL"]:
            raise HTTPException(status_code=422, detail="Invalid challenge_kind")
        query = query.eq("challenge_kind", normalized_kind)
    if q and q.strip():
        query = query.ilike("admin_title", f"%{q.strip()}%")

    start = (page - 1) * limit
    end = start + limit - 1
    challenges = query.order("admin_title" if sort_by == "title" else sort_by, desc=(sort_order == "desc")).range(start, end).execute()
    rows = challenges.data or []

    for row in rows:
        row["title"] = row.pop("admin_title")

    if summary_only:
        return rows

    return [_challenge_with_details(challenge) for challenge in rows]


@router.get("/admin/instances/{challenge_id}")
def admin_get_challenge_detail(
    challenge_id: str,
    admin_id: str = Depends(require_admin_role),
):
    """Admin: view challenge details and official configuration."""
    validate_uuid(challenge_id, "challenge_id")

    challenge = (
        challenge_table("challenges")
        .select("*")
        .eq("id", challenge_id)
        .execute()
    )

    if not challenge.data:
        raise HTTPException(
            status_code=404,
            detail="Challenge not found",
        )

    detail = _challenge_with_details(challenge.data[0])

    if detail.get("challenge_kind") == "OFFICIAL":
        try:
            from repositories.challenges import get_official_challenge_configuration

            configuration = get_official_challenge_configuration(challenge_id)
            detail.update(configuration)
            detail.update(configuration["config_version"].get("presentation") or {})
        except (psycopg2.Error, ValueError):
            logger.exception("Failed to load official challenge configuration")
            raise HTTPException(
                status_code=500,
                detail="Unable to load challenge configuration",
            )

    return detail


@router.put("/admin/instances/{challenge_id}")
def admin_update_official_challenge(
    challenge_id: str,
    body: AdminChallengeCreate,
    admin_id: str = Depends(require_admin_role),
):
    """Replace a draft official challenge configuration."""
    validate_uuid(challenge_id, "challenge_id")

    try:
        _validate_admin_challenge_timezone(body.timezone)

        definition = body.model_dump()
        if "template_id" not in body.model_fields_set:
            definition.pop("template_id", None)
        return update_official_challenge(
            challenge_id,
            definition,
            expected_version_lock=body.expected_version_lock,
            admin_id=admin_id,
        )

    except OfficialChallengeNotFound:
        raise HTTPException(
            status_code=404,
            detail="Challenge not found",
        )

    except OfficialChallengeVersionConflict:
        raise HTTPException(
            status_code=409,
            detail="Version lock conflict; challenge was modified concurrently",
        )

    except OfficialChallengeNotEditable:
        raise HTTPException(
            status_code=409,
            detail="Challenge is not an editable official draft",
        )

    except ChallengeTemplateNotFound:
        raise HTTPException(
            status_code=404,
            detail="Challenge template not found",
        )

    except HTTPException:
        raise

    except (psycopg2.Error, ValueError):
        logger.exception("Official challenge update failed")
        raise HTTPException(
            status_code=500,
            detail="Unable to update challenge",
        )


@router.put("/admin/instances/{challenge_id}/card-image")
async def admin_update_official_challenge_card_image(
    challenge_id: str,
    image: UploadFile = File(...),
    admin_id: str = Depends(require_admin_role),
):
    """Upload or replace the card image on an editable official draft."""
    validate_uuid(challenge_id, "challenge_id")

    contents = await image.read(MAX_IMAGE_BYTES + 1)
    if len(contents) > MAX_IMAGE_BYTES:
        raise HTTPException(status_code=413, detail="Image exceeds 2 MB")

    try:
        validated_contents, content_type, extension = validate_challenge_image(
            contents,
            image.filename or "",
            image.content_type or "",
        )
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc))

    image_key, image_url, object_path = _upload_official_card_image(
        challenge_id,
        validated_contents,
        content_type,
        extension,
    )

    try:
        old_image_key = set_official_draft_card_image(challenge_id, image_key)
    except OfficialChallengeNotFound:
        delete_object("admin-uploads", object_path, private=False)
        raise HTTPException(status_code=404, detail="Challenge not found")
    except OfficialChallengeNotEditable:
        delete_object("admin-uploads", object_path, private=False)
        raise HTTPException(
            status_code=409,
            detail="Challenge is not an editable official draft",
        )
    except (psycopg2.Error, ValueError):
        delete_object("admin-uploads", object_path, private=False)
        logger.exception("Failed to save challenge card image")
        raise HTTPException(
            status_code=500,
            detail="Unable to update challenge card image",
        )

    prefix = "admin-uploads/"
    if old_image_key and old_image_key.startswith(prefix) and old_image_key != image_key:
        try:
            delete_object("admin-uploads", old_image_key[len(prefix):], private=False)
        except Exception:
            logger.warning("Failed to remove replaced card image %s", old_image_key)

    return {
        "challenge_id": challenge_id,
        "card_image_key": image_key,
        "card_image_url": image_url,
        "is_svg": extension == "svg",
    }


@router.post("/admin/instances/{challenge_id}/publish")
def admin_publish_official_challenge(
    challenge_id: str,
    admin_id: str = Depends(require_admin_role),
):
    """Publish an official draft configuration. Does not launch enrollment."""
    validate_uuid(challenge_id, "challenge_id")

    try:
        result = publish_official_challenge(
            challenge_id,
            _validate_admin_publish_definition,
        )

        logger.info(
            "Official challenge %s published by admin %s",
            challenge_id,
            admin_id,
        )

        return result

    except OfficialChallengeNotFound:
        raise HTTPException(
            status_code=404,
            detail="Challenge not found",
        )

    except OfficialChallengeNotEditable:
        raise HTTPException(
            status_code=409,
            detail="Challenge is not an unpublished official draft",
        )

    except OfficialChallengeInvalidDraft:
        raise HTTPException(
            status_code=422,
            detail="Challenge configuration is incomplete or invalid",
        )

    except ValueError:
        logger.exception("Saved challenge failed publication validation")
        raise HTTPException(
            status_code=422,
            detail="Saved challenge configuration failed validation",
        )

    except psycopg2.Error:
        logger.exception("Official challenge publication failed")
        raise HTTPException(
            status_code=500,
            detail="Unable to publish challenge",
        )


@router.delete("/admin/instances/{challenge_id}")
def admin_delete_challenge_instance(
    challenge_id: str,
    admin_id: str = Depends(require_admin_role),
):
    """Admin: permanently delete one challenge instance and dependent rows."""
    validate_uuid(challenge_id, "challenge_id")

    existing = (
    challenge_table("challenges")
    .select("id, challenge_kind")
    .eq("id", challenge_id)
    .execute()
    )

    if not existing.data:
        raise HTTPException(
            status_code=404,
            detail="Challenge not found",
        )


    if existing.data[0]["challenge_kind"] == "OFFICIAL":
        try:
            return delete_official_draft(challenge_id)

        except OfficialChallengeNotFound:
            raise HTTPException(
                status_code=404,
                detail="Challenge not found",
            )

        except OfficialChallengeNotEditable:
            raise HTTPException(
                status_code=409,
                detail="OFFICIAL challenge cannot be deleted because it is ineligible or has participation/history",
            )

        except psycopg2.IntegrityError:
            logger.warning(
                "Official draft has dependent records: %s",
                challenge_id,
            )
            raise HTTPException(
                status_code=409,
                detail="Challenge has dependent records",
            )

        except psycopg2.Error:
            logger.exception("Official draft deletion failed")
            raise HTTPException(
                status_code=500,
                detail="Unable to delete challenge",
            )


    try:
        deleted = delete_social_challenge(challenge_id)

    except psycopg2.IntegrityError:
        logger.exception(
            "SOCIAL challenge deletion blocked by dependent records: %s",
            challenge_id,
        )
        raise HTTPException(
            status_code=409,
            detail="Challenge has dependent records",
        )

    except Exception:
        logger.exception(
            "Admin SOCIAL challenge deletion failed: %s",
            challenge_id,
        )
        raise HTTPException(
            status_code=500,
            detail="Failed to delete challenge",
        )

    if not deleted:
        raise HTTPException(
            status_code=404,
            detail="Challenge not found",
        )

    return {
        "success": True,
        "message": "Challenge instance deleted successfully",
        "challenge_id": challenge_id,
    }



@router.post("/admin/instances/{challenge_id}/withdraw")
def admin_withdraw_challenge(
    challenge_id: str,
    admin_id: str = Depends(require_admin_role),
):
    """Admin: withdraw a published OFFICIAL challenge."""
    validate_uuid(challenge_id, "challenge_id")

    try:
        return withdraw_official_challenge(challenge_id, admin_id)

    except OfficialChallengeNotFound:
        raise HTTPException(
            status_code=404,
            detail="Challenge not found",
        )

    except OfficialChallengeNotEditable:
        raise HTTPException(
            status_code=409,
            detail="Only published, ongoing OFFICIAL challenges can be withdrawn",
    )

    except psycopg2.Error:
        logger.exception(
            "OFFICIAL challenge withdrawal failed: %s",
            challenge_id,
        )
        raise HTTPException(
            status_code=500,
            detail="Failed to withdraw challenge",
        )

# =============================================
# CHALLENGE LIFECYCLE ENDPOINTS
# =============================================

@router.post("/send", status_code=201)
def send_challenge(body: SendChallengeRequest, user_id: str = Depends(get_current_user)):
    """Create a challenge from a template and invite friends."""
    # Verify template exists
    template = challenge_table("challenge_templates").select("*") \
        .eq("id", body.template_id).execute()
    if not template.data:
        raise HTTPException(status_code=404, detail="Challenge template not found")

    tmpl = template.data[0]

    # Verify user has a buddy (gate check)
    buddy_ids = _get_accepted_buddy_ids(user_id)
    if not buddy_ids:
        raise HTTPException(status_code=403, detail="You need a buddy before creating challenges")

    # Verify all friend_ids are valid UUIDs, accepted buddies, and strictly mapped canonical users.
    for fid in body.friend_ids:
        validate_uuid(fid, "friend_ids")
        if fid not in buddy_ids:
            raise HTTPException(status_code=400, detail=f"User {fid} is not your buddy")

    try:
        canonical_map = resolve_many_to_canonical_strict([user_id, *body.friend_ids])
    except CanonicalIdentityLookupError as exc:
        raise HTTPException(status_code=400, detail="Participant identity mapping is unavailable") from exc

    canonical_creator = canonical_map[user_id]
    canonical_friends = list(
        dict.fromkeys(
            canonical_map[fid]
            for fid in body.friend_ids
            if canonical_map[fid] != canonical_creator
        )
    )
    if not canonical_friends:
        raise HTTPException(status_code=400, detail="At least one valid buddy participant is required")

    # Create challenge
    challenge_data = {
        "template_id": body.template_id,
        "title": tmpl["title"],
        "status": "ONGOING",
        "created_by": canonical_creator,
        "challenge_kind": "SOCIAL",
    }
    challenge_res = challenge_table("challenges").insert(challenge_data).execute()
    if not challenge_res.data:
        raise HTTPException(status_code=500, detail="Failed to create challenge")

    challenge = challenge_res.data[0]
    challenge_id = challenge["id"]

    # Add canonical creator and friends as participants
    participants = [{"challenge_id": challenge_id, "user_id": canonical_creator, "status": "ACTIVE"}]
    for fid in canonical_friends:
        participants.append({"challenge_id": challenge_id, "user_id": fid, "status": "ACTIVE"})

    challenge_table("challenge_participants").insert(participants).execute()

    inviter = _profile_summary(canonical_creator)
    inviter_name = inviter.get("full_name") or "Your buddy"
    for fid in canonical_friends:
        create_app_notification(
            user_id=fid,
            actor_id=canonical_creator,
            notification_type="CHALLENGE_INVITE",
            title="New challenge invite",
            body=f"{inviter_name} invited you to {tmpl['title']}.",
            action_status="PENDING",
            action_table="ap_challenge_items",
            action_payload={
                "user_id": fid,
                "challenge_id": challenge_id,
                "inviter_name": inviter_name,
                "group_name": tmpl["title"],
                "status": "PENDING",
            },
            push_data={"challenge_id": str(challenge_id)},
        )

    # Return challenge with participants
    challenge["participants"] = _enrich_participants(participants)
    challenge["template"] = tmpl
    return challenge

@router.get("/ongoing")
def get_ongoing_challenges(user_id: str = Depends(get_current_user)):
    """Get user's ongoing challenges."""
    # Find challenges where user is a participant
    my_participations = challenge_table("challenge_participants") \
        .select("challenge_id").in_("user_id", get_linked_user_ids(user_id)).eq("status", "ACTIVE").execute()

    if not my_participations.data:
        return []

    challenge_ids = list(dict.fromkeys(p["challenge_id"] for p in my_participations.data))

    challenges = challenge_table("challenges").select("*") \
    .in_("id", challenge_ids) \
    .eq("challenge_kind", "SOCIAL") \
    .eq("status", "ONGOING") \
    .order("created_at", desc=True).execute()

    # Enrich each challenge with participants and progress
    result = []
    for c in (challenges.data or []):
        parts = challenge_table("challenge_participants").select("*") \
            .eq("challenge_id", c["id"]).execute()
        c["participants"] = _enrich_participants(parts.data or [])

        result.append(_challenge_with_details(c, current_user_id=user_id))

    return result

@router.get("/history")
def get_challenge_history(
    status: Optional[str] = None,
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=50),
    user_id: str = Depends(get_current_user),
):
    """Get user's challenge history (all statuses)."""
    my_participations = challenge_table("challenge_participants") \
        .select("challenge_id").in_("user_id", get_linked_user_ids(user_id)).execute()

    if not my_participations.data:
        return []

    challenge_ids = list(dict.fromkeys(p["challenge_id"] for p in my_participations.data))

    query = challenge_table("challenges").select("*") \
    .in_("id", challenge_ids) \
    .eq("challenge_kind", "SOCIAL")
    if status:
        query = query.eq("status", status)

    start = (page - 1) * limit
    end = start + limit - 1
    query = query.order("created_at", desc=True).range(start, end)

    challenges = query.execute()
    return challenges.data or []

@router.get("/{challenge_id}")
def get_challenge_detail(challenge_id: str, user_id: str = Depends(get_current_user)):
    """Get challenge detail with all participant progress."""
    validate_uuid(challenge_id, "challenge_id")
    challenge = challenge_table("challenges").select("*") \
        .eq("id", challenge_id).execute()
    if not challenge.data:
        raise HTTPException(status_code=404, detail="Challenge not found")
    _require_social_challenge(challenge.data[0])

    participant = challenge_table("challenge_participants").select("id") \
        .eq("challenge_id", challenge_id).in_("user_id", get_linked_user_ids(user_id)).execute()
    if not participant.data:
        raise HTTPException(status_code=403, detail="You are not a participant in this challenge")

    return _challenge_with_details(challenge.data[0], current_user_id=user_id)

# =============================================
# PROGRESS & LIFECYCLE ACTIONS
# =============================================

def _single_owned_challenge_participant(challenge_id: str, user_id: str) -> dict:
    """Resolve one existing participant row; never update multiple alias rows."""
    linked_ids = list(dict.fromkeys(map(str, get_linked_user_ids(user_id))))
    response = challenge_table("challenge_participants") \
        .select("id, user_id") \
        .eq("challenge_id", challenge_id) \
        .in_("user_id", linked_ids).execute()
    owned = response.data or []
    if not owned:
        raise HTTPException(status_code=403, detail="You are not a participant in this challenge")
    if len(owned) != 1:
        raise HTTPException(status_code=409, detail="Ambiguous historical challenge participation; manual reconciliation required")
    return owned[0]


@router.put("/{challenge_id}/progress")
def log_progress(
    challenge_id: str,
    body: LogProgressRequest,
    user_id: str = Depends(get_current_user),
):
    """Log progress for a social challenge."""
    validate_uuid(challenge_id, "challenge_id")

    challenge = challenge_table("challenges").select(
        "status, challenge_kind"
    ).eq("id", challenge_id).execute()

    if not challenge.data:
        raise HTTPException(status_code=404, detail="Challenge not found")

    _require_social_challenge(challenge.data[0])

    if challenge.data[0]["status"] != "ONGOING":
        raise HTTPException(status_code=400, detail="Challenge is not ongoing")

    update_data = {"progress": body.progress}

    if body.steps_logged is not None:
        update_data["steps_logged"] = body.steps_logged

    if body.progress >= 1.0:
        update_data["status"] = "COMPLETED"

    owned_participant = _single_owned_challenge_participant(
        challenge_id, user_id
    )

    res = challenge_table("challenge_participants") \
        .update(update_data) \
        .eq("id", owned_participant["id"]) \
        .eq("challenge_id", challenge_id) \
        .execute()

    if not res.data:
        raise HTTPException(
            status_code=403,
            detail="You are not a participant in this challenge",
        )

    return res.data[0]



@router.put("/{challenge_id}/finish")
def finish_challenge(challenge_id: str, user_id: str = Depends(get_current_user)):
    """Finish (complete) a challenge. Only the creator can finish it."""
    validate_uuid(challenge_id, "challenge_id")
    challenge = challenge_table("challenges").select("created_by, status, challenge_kind") \
    .eq("id", challenge_id).execute()
    if not challenge.data:
        raise HTTPException(status_code=404, detail="Challenge not found")
    _require_social_challenge(challenge.data[0])
    if challenge.data[0]["status"] != "ONGOING":
        raise HTTPException(status_code=400, detail="Challenge is not ongoing")
    created_by = challenge.data[0].get("created_by")
    if not created_by or str(created_by) not in set(map(str, get_linked_user_ids(user_id))):
        raise HTTPException(status_code=403, detail="Only the challenge creator can finish it")

    res = challenge_table("challenges") \
        .update({"status": "FINISHED", "finished_at": "now()"}) \
        .eq("id", challenge_id).execute()

    # Mark all active participants as completed
    challenge_table("challenge_participants") \
        .update({"status": "COMPLETED"}) \
        .eq("challenge_id", challenge_id) \
        .eq("status", "ACTIVE") \
        .execute()

    return res.data[0] if res.data else {"status": "FINISHED"}



@router.put("/{challenge_id}/abort")
def abort_challenge(
    challenge_id: str,
    user_id: str = Depends(get_current_user),
):
    """Abort a social challenge. Any participant can abort."""
    validate_uuid(challenge_id, "challenge_id")

    challenge = challenge_table("challenges").select(
        "status, challenge_kind"
    ).eq("id", challenge_id).execute()

    if not challenge.data:
        raise HTTPException(
            status_code=404,
            detail="Challenge not found",
        )

    _require_social_challenge(challenge.data[0])

    if challenge.data[0]["status"] != "ONGOING":
        raise HTTPException(
            status_code=400,
            detail="Challenge is not ongoing",
        )

    # Verify user is a participant.
    _single_owned_challenge_participant(challenge_id, user_id)

    res = challenge_table("challenges") \
        .update({"status": "ABORTED"}) \
        .eq("id", challenge_id) \
        .execute()

    # Mark all active participants as aborted.
    challenge_table("challenge_participants") \
        .update({"status": "ABORTED"}) \
        .eq("challenge_id", challenge_id) \
        .eq("status", "ACTIVE") \
        .execute()

    return res.data[0] if res.data else {"status": "ABORTED"}

@router.get("/{challenge_id}/result")
def get_challenge_result(challenge_id: str, user_id: str = Depends(get_current_user)):
    """Get finished challenge result with stats."""
    validate_uuid(challenge_id, "challenge_id")
    challenge = challenge_table("challenges").select("*") \
        .eq("id", challenge_id).execute()
    if not challenge.data:
        raise HTTPException(status_code=404, detail="Challenge not found")

    c = challenge.data[0]
    _require_social_challenge(c)
    participant = challenge_table("challenge_participants").select("id") \
        .eq("challenge_id", challenge_id).in_("user_id", get_linked_user_ids(user_id)).execute()
    if not participant.data:
        raise HTTPException(status_code=403, detail="You are not a participant in this challenge")

    if c["status"] not in ["FINISHED", "ABORTED"]:
        raise HTTPException(status_code=400, detail="Challenge is still ongoing")

    return _challenge_with_details(c, current_user_id=user_id)


# Challenge Joined
@router.post("/official/{challenge_id}/join")
def official_challenge_join(
    challenge_id: UUID,
    user_id: str = Depends(get_current_user),
):
    from repositories.challenges import (
        ChallengeCapacityReached,
        ChallengeEligibilityNotMet,
    )

    try:
        result = join_official_challenge(
            str(challenge_id),
            str(user_id),
        )
    except ChallengeCapacityReached:
        raise HTTPException(
            status_code=409,
            detail="Challenge participant capacity reached",
        )
    except ChallengeEligibilityNotMet:
        raise HTTPException(
            status_code=403,
            detail="User does not meet challenge eligibility requirements",
        )

    if result is None:
        raise HTTPException(
            status_code=404,
            detail="Challenge not found or enrollment unavailable",
        )

    if result["status"] != "ACTIVE":
        raise HTTPException(
            status_code=409,
            detail=f"Already enrolled with status {result['status']}",
        )

    if not result.get("already_joined"):
        try:
            recover_pending_step_challenges(
                user_id=str(user_id),
                challenge_id=str(challenge_id),
            )
        except Exception:
            logger.warning("Post-join step reconciliation failed for %s", challenge_id)
        try:
            from services.running_service import recover_pending_running_challenges

            recover_pending_running_challenges(user_id=str(user_id))
        except Exception:
            logger.warning("Post-join running reconciliation failed for %s", challenge_id)

    return result

#Challenge quit endpoint
@router.post("/official/{challenge_id}/quit")
def official_challenge_quit(
    challenge_id: UUID,
    user_id: str = Depends(get_current_user),
):
    result = quit_official_challenge(
        str(challenge_id),
        str(user_id),
    )

    if result is None:
        raise HTTPException(
            status_code=404,
            detail="Official challenge enrollment not found",
        )

    if result["status"] == "COMPLETED":
        raise HTTPException(
            status_code=409,
            detail="Completed challenges cannot be quit",
        )

    return result


class ManualCheckInRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    activity_code: str = Field(min_length=1, max_length=80)
    activity_date: Optional[date] = None
    value: Decimal = Field(default=Decimal("1"), gt=0, allow_inf_nan=False)
    idempotency_key: Optional[str] = Field(default=None, max_length=100)


@router.get("/admin/activity-sources")
def admin_list_activity_sources(
    admin_user_id: str = Depends(require_admin_role),
):
    """Return central activity source capability registry for admin configuration."""
    return {"sources": get_activity_source_capabilities()}


@router.post("/official/{challenge_id}/check-in")
def official_challenge_manual_check_in(
    challenge_id: UUID,
    body: ManualCheckInRequest,
    user_id: str = Depends(get_current_user),
):
    """Authenticated check-in strictly for MANUAL Official Challenge activities."""
    try:
        return submit_manual_official_check_in(
            challenge_id=str(challenge_id),
            user_id=str(user_id),
            activity_code=body.activity_code,
            activity_date=body.activity_date,
            value=body.value,
            idempotency_key=body.idempotency_key,
        )
    except PermissionError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.delete("/official/{challenge_id}/check-in")
def official_challenge_manual_check_in_undo(
    challenge_id: UUID,
    activity_date: date = Query(...),
    idempotency_key: Optional[str] = Query(default=None),
    user_id: str = Depends(get_current_user),
):
    """Revoke a MANUAL check-in when the challenge uses REVERSE policy."""
    summaries = revoke_manual_official_check_in(
        challenge_id=str(challenge_id),
        user_id=str(user_id),
        activity_date=activity_date,
        idempotency_key=idempotency_key,
    )
    return {"revoked": len(summaries) > 0, "summaries": summaries}


@router.get("/admin/instances/{challenge_id}/rewards")
def admin_get_challenge_rewards(
    challenge_id: UUID,
    admin_user_id: str = Depends(require_admin_role),
):
    from repositories.challenges import get_admin_challenge_rewards
    res = get_admin_challenge_rewards(str(challenge_id))
    if res is None:
        raise HTTPException(status_code=404, detail="Challenge not found")
    return res


@router.get("/official/rewards/summary")
def official_user_rewards_summary(
    user_id: str = Depends(get_current_user),
):
    from repositories.challenges import get_user_rewards_summary
    return get_user_rewards_summary(str(user_id))


@router.get("/official/{challenge_id}/rewards")
def official_challenge_user_rewards(
    challenge_id: UUID,
    user_id: str = Depends(get_current_user),
):
    from repositories.challenges import get_user_official_challenge_rewards
    res = get_user_official_challenge_rewards(str(challenge_id), str(user_id))
    if res is None:
        raise HTTPException(status_code=404, detail="Enrollment not found")
    return res


class StreakActionRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    missed_date: date
    recovery_method: Literal["FREEZE", "COINS"] = "FREEZE"


@router.get("/official/{challenge_id}/streak-protection")
def official_challenge_streak_protection(
    challenge_id: UUID,
    user_id: str = Depends(get_current_user),
):
    from services.universal_freeze_engine import get_streak_protection_summary
    res = get_streak_protection_summary(str(challenge_id), str(user_id))
    if res is None:
        raise HTTPException(status_code=404, detail="Enrollment not found")
    return res


@router.get("/official/{challenge_id}/streak-protection/preview")
def official_challenge_streak_preview(
    challenge_id: UUID,
    missed_date: date = Query(...),
    user_id: str = Depends(get_current_user),
):
    from services.universal_freeze_engine import preview_streak_recovery
    res = preview_streak_recovery(str(challenge_id), str(user_id), missed_date)
    if res is None:
        raise HTTPException(status_code=404, detail="Enrollment not found")
    return res


@router.post("/official/{challenge_id}/streak-protection/freeze")
def official_challenge_activate_freeze(
    challenge_id: UUID,
    body: StreakActionRequest,
    user_id: str = Depends(get_current_user),
):
    from services.universal_freeze_engine import redeem_official_freeze
    try:
        return redeem_official_freeze(
            challenge_id=str(challenge_id),
            user_id=str(user_id),
            missed_period_start=body.missed_date,
            recovery_method="FREEZE",
            action_type="FREEZE",
        )
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.post("/official/{challenge_id}/streak-protection/repair")
def official_challenge_repair_streak(
    challenge_id: UUID,
    body: StreakActionRequest,
    user_id: str = Depends(get_current_user),
):
    from services.universal_freeze_engine import redeem_official_freeze
    try:
        return redeem_official_freeze(
            challenge_id=str(challenge_id),
            user_id=str(user_id),
            missed_period_start=body.missed_date,
            recovery_method=body.recovery_method,
            action_type="REPAIR",
        )
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.get("/official/{challenge_id}/streak-protection/history")
def official_challenge_streak_history(
    challenge_id: UUID,
    user_id: str = Depends(get_current_user),
):
    from services.universal_freeze_engine import get_streak_protection_summary
    res = get_streak_protection_summary(str(challenge_id), str(user_id))
    if res is None:
        raise HTTPException(status_code=404, detail="Enrollment not found")
    return {"challenge_id": str(challenge_id), "history": res["history"]}


# =====================================================================
# UCGE Phase 7 — Complete Universal Admin Configuration & Management APIs
# =====================================================================


class AdminDuplicateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: Optional[str] = Field(default=None, min_length=1, max_length=200)


class AdminVersionCreateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    expected_version_lock: Optional[int] = Field(default=None, ge=1)


class AdminArchiveRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    reason: str = Field(min_length=3, max_length=500)
    expected_version_lock: Optional[int] = Field(default=None, ge=1)


class AdminPreviewRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    days: List[dict[str, Any]] = Field(default_factory=list, max_length=365)
    streak_recovery_check: Optional[dict[str, Any]] = None


class AdminParticipantActionRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    action: Literal["ABORT", "RECONCILE", "REVERSE_REWARD_CLAIM"]
    reason: str = Field(min_length=3, max_length=500)
    claim_id: Optional[UUID] = None


def _handle_admin_service_error(exc: Exception):
    from services.admin_challenge_service import (
        AdminChallengeNotFound,
        AdminConflictError,
        AdminValidationError,
    )

    if isinstance(exc, AdminChallengeNotFound):
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    if isinstance(exc, AdminConflictError):
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    if isinstance(exc, AdminValidationError):
        raise HTTPException(status_code=422, detail=str(exc)) from exc
    raise exc


@router.get("/admin/config-schema")
def admin_get_config_schema(
    admin_id: str = Depends(require_admin_role),
):
    """Return machine-readable configuration capabilities for the admin UI."""
    from services.admin_challenge_service import get_admin_config_schema

    return get_admin_config_schema()


@router.post("/admin/instances/validate")
def admin_validate_ad_hoc_challenge_config(
    body: AdminChallengeCreate,
    admin_id: str = Depends(require_admin_role),
):
    """Read-only validation of an unsaved challenge configuration payload."""
    from services.admin_challenge_service import validate_admin_challenge_config

    return validate_admin_challenge_config(payload=body.model_dump())


@router.post("/admin/instances/{challenge_id}/validate")
def admin_validate_existing_challenge_config(
    challenge_id: UUID,
    admin_id: str = Depends(require_admin_role),
):
    """Read-only validation of a saved challenge configuration."""
    from services.admin_challenge_service import validate_admin_challenge_config

    try:
        return validate_admin_challenge_config(challenge_id=str(challenge_id))
    except Exception as exc:
        _handle_admin_service_error(exc)


@router.post("/admin/instances/{challenge_id}/preview")
def admin_preview_challenge(
    challenge_id: UUID,
    body: AdminPreviewRequest,
    admin_id: str = Depends(require_admin_role),
):
    """Read-only simulation of completion rules, rewards, and streak recovery."""
    from services.admin_challenge_service import preview_admin_challenge

    try:
        return preview_admin_challenge(str(challenge_id), body.model_dump())
    except Exception as exc:
        _handle_admin_service_error(exc)


@router.post("/admin/instances/{challenge_id}/duplicate", status_code=201)
def admin_duplicate_challenge(
    challenge_id: UUID,
    body: AdminDuplicateRequest = AdminDuplicateRequest(),
    admin_id: str = Depends(require_admin_role),
):
    """Duplicate an existing official challenge into a new editable draft."""
    from services.admin_challenge_service import duplicate_official_challenge

    try:
        return duplicate_official_challenge(
            str(challenge_id),
            admin_id,
            new_title=body.title,
        )
    except Exception as exc:
        _handle_admin_service_error(exc)


@router.post("/admin/instances/{challenge_id}/versions", status_code=201)
def admin_create_challenge_version(
    challenge_id: UUID,
    body: AdminVersionCreateRequest = AdminVersionCreateRequest(),
    admin_id: str = Depends(require_admin_role),
):
    """Create a new DRAFT config version without altering existing participants."""
    from services.admin_challenge_service import create_new_challenge_version

    try:
        return create_new_challenge_version(
            str(challenge_id),
            admin_id,
            expected_version_lock=body.expected_version_lock,
        )
    except Exception as exc:
        _handle_admin_service_error(exc)


@router.get("/admin/instances/{challenge_id}/versions")
def admin_list_challenge_versions(
    challenge_id: UUID,
    admin_id: str = Depends(require_admin_role),
):
    """List configuration versions and pinned participant counts."""
    from services.admin_challenge_service import list_challenge_versions

    try:
        return list_challenge_versions(str(challenge_id))
    except Exception as exc:
        _handle_admin_service_error(exc)


@router.post("/admin/instances/{challenge_id}/archive")
def admin_archive_challenge(
    challenge_id: UUID,
    body: AdminArchiveRequest,
    admin_id: str = Depends(require_admin_role),
):
    """Archive an official challenge with an audited reason."""
    from services.admin_challenge_service import archive_official_challenge

    try:
        return archive_official_challenge(
            str(challenge_id),
            admin_id,
            reason=body.reason,
            expected_version_lock=body.expected_version_lock,
        )
    except Exception as exc:
        _handle_admin_service_error(exc)


@router.get("/admin/instances/{challenge_id}/audit-log")
def admin_get_challenge_audit_log(
    challenge_id: UUID,
    limit: int = Query(50, ge=1, le=200),
    offset: int = Query(0, ge=0),
    admin_id: str = Depends(require_admin_role),
):
    """Return administrative audit history for a challenge."""
    from services.admin_challenge_service import get_admin_audit_logs

    try:
        return get_admin_audit_logs(str(challenge_id), limit=limit, offset=offset)
    except Exception as exc:
        _handle_admin_service_error(exc)


@router.get("/admin/instances/{challenge_id}/participants")
def admin_list_challenge_participants(
    challenge_id: UUID,
    search: Optional[str] = None,
    status: Optional[str] = None,
    limit: int = Query(50, ge=1, le=200),
    offset: int = Query(0, ge=0),
    admin_id: str = Depends(require_admin_role),
):
    """List challenge participants with search and status filters."""
    from services.admin_challenge_service import list_admin_participants

    try:
        return list_admin_participants(
            str(challenge_id),
            search=search,
            status=status,
            limit=limit,
            offset=offset,
        )
    except Exception as exc:
        _handle_admin_service_error(exc)


@router.get("/admin/instances/{challenge_id}/participants/{participant_id}")
def admin_get_challenge_participant_detail(
    challenge_id: UUID,
    participant_id: UUID,
    admin_id: str = Depends(require_admin_role),
):
    """Inspect participant overview, daily progress, streaks, claims, and recoveries."""
    from services.admin_challenge_service import get_admin_participant_detail

    try:
        return get_admin_participant_detail(str(challenge_id), str(participant_id))
    except Exception as exc:
        _handle_admin_service_error(exc)


@router.post("/admin/instances/{challenge_id}/participants/{participant_id}/actions")
def admin_perform_participant_action(
    challenge_id: UUID,
    participant_id: UUID,
    body: AdminParticipantActionRequest,
    admin_id: str = Depends(require_admin_role),
):
    """Execute an audited administrative action on a participant."""
    from services.admin_challenge_service import perform_admin_participant_action

    try:
        return perform_admin_participant_action(
            str(challenge_id),
            str(participant_id),
            admin_id,
            action=body.action,
            reason=body.reason,
            claim_id=str(body.claim_id) if body.claim_id else None,
        )
    except Exception as exc:
        _handle_admin_service_error(exc)


@router.get("/admin/instances/{challenge_id}/analytics")
def admin_get_challenge_analytics(
    challenge_id: UUID,
    admin_id: str = Depends(require_admin_role),
):
    """Return authoritative challenge participation, reward, and budget analytics."""
    from services.admin_challenge_service import get_admin_challenge_analytics

    try:
        return get_admin_challenge_analytics(str(challenge_id))
    except Exception as exc:
        _handle_admin_service_error(exc)
