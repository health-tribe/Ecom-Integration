import re
from datetime import datetime
from typing import List, Optional

from fastapi import HTTPException
from pydantic import BaseModel, ConfigDict, Field, field_validator, AliasChoices

from enums import (
    ActionStatus,
    ExperienceLevel,
    FilterTag,
    GoalType,
    IntensityLevel,
    ItemTag,
    LevelType,
    MemberStatus,
    NotificationType,
    PrivacyType,
    RequestType,
    SplitType,
    WorkoutTypeTab,
)


# --- UUID Validation ---

UUID_PATTERN = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
    re.IGNORECASE,
)


def validate_uuid(value: str, field_name: str = "id") -> str:
    """Validate that a string is a valid UUID format."""
    if not UUID_PATTERN.match(value):
        raise HTTPException(
            status_code=422,
            detail=f"Invalid UUID format for {field_name}: {value}",
        )
    return value


# --- Tribe Models ---

class TribeBase(BaseModel):
    name: str = Field(...)
    description: str = Field(...)
    coverImage: Optional[str] = None
    avatarImage: Optional[str] = None
    privacy: PrivacyType = Field(...)
    guidelines: List[str] = []


class Tribe(TribeBase):
    id: str = Field(...)
    memberCount: int = Field(0)
    createdAt: datetime = Field(default_factory=datetime.now)


class CommunityFormData(BaseModel):
    name: str
    description: str = ""
    tags: List[str] = []
    goals: List[GoalType] = []
    experience: ExperienceLevel = ExperienceLevel.BEGINNER
    privacy: PrivacyType = PrivacyType.PUBLIC
    guidelines: List[str] = []

    @field_validator("name")
    @classmethod
    def name_not_empty(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("Tribe name cannot be empty")
        if len(v) < 3:
            raise ValueError("Tribe name must be at least 3 characters")
        if len(v) > 100:
            raise ValueError("Tribe name must be 100 characters or fewer")
        return v

    @field_validator("description")
    @classmethod
    def description_valid(cls, v: str) -> str:
        v = v.strip()
        if len(v) > 2000:
            raise ValueError("Description must be 2000 characters or fewer")
        return v


class TribeUpdate(BaseModel):
    name: Optional[str] = None
    description: Optional[str] = None
    coverImage: Optional[str] = None
    avatarImage: Optional[str] = None
    privacy: Optional[PrivacyType] = None
    guidelines: Optional[List[str]] = None

    @field_validator("name")
    @classmethod
    def name_valid(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return v
        v = v.strip()
        if not v:
            raise ValueError("Tribe name cannot be empty")
        if len(v) < 3:
            raise ValueError("Tribe name must be at least 3 characters")
        if len(v) > 100:
            raise ValueError("Tribe name must be 100 characters or fewer")
        return v

    @field_validator("description")
    @classmethod
    def description_valid(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return v
        v = v.strip()
        if len(v) > 2000:
            raise ValueError("Description must be 2000 characters or fewer")
        return v


class JoinResponse(BaseModel):
    status: MemberStatus


class ValidateTribeReq(BaseModel):
    name: str
    description: str = ""


class InviteReq(BaseModel):
    userIds: List[str]


class MemberInfo(BaseModel):
    userId: str
    role: str
    status: str
    fullName: Optional[str] = None
    email: Optional[str] = None
    metadata: Optional[dict] = None


class RoleUpdateReq(BaseModel):
    role: str


# --- Notification Models ---

class Notification(BaseModel):
    id: str
    user_id: str
    actor_id: Optional[str] = None
    notification_type: NotificationType
    title: str
    body: str
    read: bool = False
    action_status: Optional[ActionStatus] = None
    invite_id: Optional[str] = None
    request_id: Optional[str] = None
    challenge_id: Optional[str] = None
    created_at: datetime


class NotificationCreate(BaseModel):
    user_id: str
    actor_id: Optional[str] = None
    notification_type: NotificationType
    title: str
    body: str
    action_status: Optional[ActionStatus] = None


# --- Action Models ---

class InviteItemModel(BaseModel):
    id: str
    notification_id: Optional[str] = None
    user_id: str
    from_user_id: Optional[str] = None
    user_name: Optional[str] = None
    user_bio: Optional[str] = None
    avatar_uri: Optional[str] = None
    status: ActionStatus = ActionStatus.PENDING
    created_at: datetime


class RequestItemModel(BaseModel):
    id: str
    notification_id: Optional[str] = None
    user_id: str
    request_type: RequestType
    title: str
    body: Optional[str] = None
    actor_avatar_uri: Optional[str] = None
    status: ActionStatus = ActionStatus.PENDING
    created_at: datetime


class ChallengeItemModel(BaseModel):
    id: str
    notification_id: Optional[str] = None
    user_id: str
    challenge_id: Optional[str] = None
    inviter_name: Optional[str] = None
    group_name: Optional[str] = None
    status: ActionStatus = ActionStatus.PENDING
    created_at: datetime


class ActionReq(BaseModel):
    action: str

    @field_validator("action")
    @classmethod
    def action_valid(cls, v: str) -> str:
        v = v.strip().lower()
        if v not in ("accept", "decline"):
            raise ValueError("action must be 'accept' or 'decline'")
        return v


class PushTokenReq(BaseModel):
    token: str
    platform: str

    @field_validator("platform")
    @classmethod
    def platform_valid(cls, v: str) -> str:
        v = v.strip().lower()
        if v not in ("ios", "android", "web"):
            raise ValueError("platform must be 'ios', 'android', or 'web'")
        return v


# --- Mind Mirror / Session Models ---

class SessionModel(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    id: str = Field(...)
    title: str = Field(...)
    description: Optional[str] = None
    audio_url: Optional[str] = ""
    video_url: Optional[str] = None
    video_mute: Optional[str] = "MUTE"
    image_url: Optional[str] = None
    duration_seconds: int = Field(0)
    author: Optional[str] = None
    rating: float = 0.0
    rating_count: int = 0
    filter_tag: FilterTag = Field(...)
    level_type: LevelType = Field(...)
    created_at: datetime = Field(default_factory=datetime.now)


class SessionRatingReq(BaseModel):
    rating: float


class UserHistoryModel(BaseModel):
    id: str
    user_id: str
    session_id: str
    progress_seconds: int
    completed: bool
    last_played_at: datetime


class PlayerThemeModel(BaseModel):
    id: str
    theme_name: str
    bg_color: str
    accent_color: str
    is_dark_mode: bool


# --- Transformation / Workout Models ---

class Exercise(BaseModel):
    id: str
    name: str
    reps: int
    sets: int
    thumbnailUri: str = Field(..., validation_alias=AliasChoices("thumbnailUri", "thumbnail_uri"))


class WorkoutDay(BaseModel):
    id: Optional[str] = None
    dayNumber: int = Field(..., validation_alias=AliasChoices("dayNumber", "day_number"))
    label: str
    muscleGroup: str = Field(..., validation_alias=AliasChoices("muscleGroup", "muscle_group"))
    isRestDay: bool = Field(False, validation_alias=AliasChoices("isRestDay", "is_rest_day"))
    exercises: List[Exercise] = []


class WorkoutPlan(BaseModel):
    id: str
    title: str
    splitType: Optional[SplitType] = Field(None, validation_alias=AliasChoices("splitType", "split_type"))
    heroImageUri: str = Field("", validation_alias=AliasChoices("heroImageUri", "hero_image_uri"))
    days: List[WorkoutDay] = []


class BrowseItem(BaseModel):
    id: str
    title: str
    description: str
    durationMins: int
    intensityLevel: IntensityLevel
    tag: ItemTag
    heroImageUrl: Optional[str] = None
    planId: Optional[str] = None


class BrowseResponse(BaseModel):
    featuredItem: BrowseItem
    items: List[BrowseItem]


class WorkoutCategories(BaseModel):
    tabs: List[WorkoutTypeTab]
    tags: List[ItemTag]


# --- DB Mapping Helpers ---

def map_tribe_from_db(row: dict) -> Tribe:
    """Map a Supabase row to a Tribe model."""
    guidelines = row.get("guidelines", []) or []
    if isinstance(guidelines, str):
        import json as _json
        try:
            guidelines = _json.loads(guidelines)
        except (ValueError, TypeError):
            guidelines = []
    return Tribe(
        id=str(row.get("id")),
        name=row.get("name"),
        description=row.get("description"),
        coverImage=row.get("cover_image"),
        avatarImage=row.get("avatar_image"),
        privacy=PrivacyType(row.get("privacy", "PUBLIC").upper()),
        guidelines=guidelines,
        memberCount=row.get("member_count", 0),
        createdAt=datetime.fromisoformat(
            row.get("created_at").replace("Z", "+00:00")
        ) if row.get("created_at") else datetime.now(),
    )
