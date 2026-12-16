"""Pydantic request/response/domain schemas for HealthTribe Moderation v5.

Follows existing project conventions from schemas.py — Pydantic v2 models,
field_validator decorators, UUID string fields.  Does not import from or
modify the existing schemas.py.
"""

from __future__ import annotations

import re
from datetime import datetime
from enum import Enum
from typing import Any, Dict, List, Optional
from uuid import UUID

from pydantic import BaseModel, Field, field_validator

# ---------------------------------------------------------------------------
# Shared validation
# ---------------------------------------------------------------------------

_UUID_RE = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
    re.IGNORECASE,
)


def _require_uuid(value: str, field_name: str) -> str:
    """Validate a value as a strict UUID-formatted string."""
    value = str(value or "").strip()
    if not _UUID_RE.match(value):
        raise ValueError(f"Invalid UUID format for {field_name}: {value!r}")
    return value


# ---------------------------------------------------------------------------
# Domain enums
# ---------------------------------------------------------------------------


class ModerationTargetType(str, Enum):
    """Content types that can be moderation targets.

    Values must match the CHECK constraints in
    ``moderation_content_state.target_type`` and
    ``moderation_reports.target_type`` in the v5 DDL.
    """
    USER = "USER"
    STORY = "STORY"
    TRIBE_POST = "TRIBE_POST"
    BOARD_POST = "BOARD_POST"
    STORY_COMMENT = "STORY_COMMENT"
    TRIBE_COMMENT = "TRIBE_COMMENT"
    BOARD_COMMENT = "BOARD_COMMENT"
    THOUGHT = "THOUGHT"
    SNAPSHOT = "SNAPSHOT"
    SNAPSHOT_COMMENT = "SNAPSHOT_COMMENT"
    REVIEW = "REVIEW"
    USER_PROFILE = "USER_PROFILE"
    OTHER_CONTENT = "OTHER_CONTENT"


class ContentState(str, Enum):
    """Moderation visibility states from ``moderation_content_state.state``."""
    VISIBLE = "VISIBLE"
    SOFT_HIDDEN = "SOFT_HIDDEN"
    BLOCKED = "BLOCKED"
    RESTORED = "RESTORED"


class RestrictionType(str, Enum):
    """User restriction types from ``moderation_restrictions.restriction_type``."""
    POSTING_FREEZE = "POSTING_FREEZE"
    POSTING_RESTRICTED = "POSTING_RESTRICTED"
    PROVISIONAL_SOCIAL_SUSPENSION = "PROVISIONAL_SOCIAL_SUSPENSION"
    SOCIAL_DISABLED = "SOCIAL_DISABLED"
    COMMENT_RESTRICTED = "COMMENT_RESTRICTED"
    MESSAGING_RESTRICTED = "MESSAGING_RESTRICTED"


class RestrictionSourceRule(str, Enum):
    """Origin rule that created a restriction."""
    RULE_B = "RULE_B"
    CRITICAL_BYPASS = "CRITICAL_BYPASS"
    STRIKE_7 = "STRIKE_7"
    STRIKE_8 = "STRIKE_8"
    STRIKE_9 = "STRIKE_9"
    STRIKE_10_PLUS = "STRIKE_10_PLUS"
    POST_PROBATION = "POST_PROBATION"
    MANUAL = "MANUAL"
    APPEAL_REVIEW = "APPEAL_REVIEW"


class CategorySeverity(str, Enum):
    MINOR = "MINOR"
    STANDARD = "STANDARD"
    HIGH = "HIGH"
    CRITICAL = "CRITICAL"


class CaseStatus(str, Enum):
    OPEN = "OPEN"
    PRIORITY = "PRIORITY"
    CRITICAL = "CRITICAL"
    UNDER_REVIEW = "UNDER_REVIEW"
    RESOLVED = "RESOLVED"
    CLOSED = "CLOSED"


class CasePriority(str, Enum):
    NORMAL = "NORMAL"
    HIGH = "HIGH"
    CRITICAL = "CRITICAL"


class CaseDecisionType(str, Enum):
    CONFIRMED = "CONFIRMED"
    DISMISSED = "DISMISSED"
    PARTIALLY_CONFIRMED = "PARTIALLY_CONFIRMED"
    NO_ACTION = "NO_ACTION"


class ReportStatus(str, Enum):
    OPEN = "OPEN"
    UNDER_REVIEW = "UNDER_REVIEW"
    CONFIRMED = "CONFIRMED"
    DISMISSED = "DISMISSED"
    WITHDRAWN = "WITHDRAWN"


class StrikeStatus(str, Enum):
    ACTIVE = "ACTIVE"
    OVERTURNED = "OVERTURNED"
    VOIDED = "VOIDED"


class AppealStatus(str, Enum):
    PENDING = "PENDING"
    UNDER_REVIEW = "UNDER_REVIEW"
    APPROVED = "APPROVED"
    REJECTED = "REJECTED"
    WITHDRAWN = "WITHDRAWN"


class TribeSanctionAction(str, Enum):
    MUTE_POSTING = "MUTE_POSTING"
    MUTE_COMMENTING = "MUTE_COMMENTING"
    REMOVE = "REMOVE"
    BAN = "BAN"


class TribeSanctionStatus(str, Enum):
    ACTIVE = "ACTIVE"
    REVOKED = "REVOKED"
    EXPIRED = "EXPIRED"


class TribeGroupStatus(str, Enum):
    ACTIVE = "ACTIVE"
    FROZEN = "FROZEN"
    SUSPENDED = "SUSPENDED"
    ARCHIVED = "ARCHIVED"


class UploadIntentStatus(str, Enum):
    ISSUED = "ISSUED"
    UPLOADED = "UPLOADED"
    ATTACHED = "ATTACHED"
    EXPIRED = "EXPIRED"
    REVOKED = "REVOKED"


class UploadPurpose(str, Enum):
    STORY = "STORY"
    BOARD_POST = "BOARD_POST"
    SNAPSHOT = "SNAPSHOT"
    TRIBE_POST = "TRIBE_POST"
    PROFILE = "PROFILE"
    OTHER = "OTHER"


class SnapshotScope(str, Enum):
    """Scope values stored in ``snapshots.target``."""
    PERSONAL = "PERSONAL"
    COMMUNITY = "COMMUNITY"
    TRIBE = "TRIBE"


# Social interaction types checked by restriction enforcement
class InteractionKind(str, Enum):
    """Categories of social actions subject to restriction checks."""
    POST = "POST"
    COMMENT = "COMMENT"
    LIKE = "LIKE"
    FIRE = "FIRE"
    FOLLOW = "FOLLOW"
    MESSAGE = "MESSAGE"


# ---------------------------------------------------------------------------
# Request models
# ---------------------------------------------------------------------------


class ModerationReportCreate(BaseModel):
    """Body for ``POST /api/moderation/reports``."""
    target_type: ModerationTargetType
    target_id: str
    category_code: str = Field(..., min_length=2, max_length=64)
    details: Optional[str] = Field(None, max_length=4000)
    client_request_id: Optional[str] = None

    @field_validator("target_id")
    @classmethod
    def validate_target_id(cls, v: str) -> str:
        return _require_uuid(v, "target_id")

    @field_validator("client_request_id")
    @classmethod
    def validate_client_request_id(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return v
        return _require_uuid(v, "client_request_id")

    @field_validator("category_code")
    @classmethod
    def validate_category_code(cls, v: str) -> str:
        v = v.strip().upper()
        if not re.match(r"^[A-Z][A-Z0-9_]{1,63}$", v):
            raise ValueError("category_code must be uppercase alphanumeric with underscores")
        return v


class AppealCreate(BaseModel):
    """Body for ``POST /api/moderation/appeals``.

    Exactly one of the ID fields must be provided.
    """
    case_id: Optional[str] = None
    strike_id: Optional[str] = None
    restriction_id: Optional[str] = None
    action_id: Optional[str] = None
    reason: str = Field(..., min_length=5, max_length=4000)

    @field_validator("case_id", "strike_id", "restriction_id", "action_id")
    @classmethod
    def validate_optional_uuid(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return v
        return _require_uuid(v, "id")

    def model_post_init(self, __context: Any) -> None:
        ids = [
            self.case_id, self.strike_id,
            self.restriction_id, self.action_id,
        ]
        count = sum(1 for x in ids if x is not None)
        if count != 1:
            raise ValueError(
                "Exactly one of case_id, strike_id, restriction_id, "
                "action_id must be provided"
            )


class AppealMessageCreate(BaseModel):
    """Body for ``POST /api/moderation/appeals/{id}/messages``."""
    message: str = Field(..., min_length=1, max_length=4000)


class CaseAssign(BaseModel):
    """Body for ``POST /api/admin/moderation/cases/{id}/assign``."""
    moderator_id: str

    @field_validator("moderator_id")
    @classmethod
    def validate_moderator_id(cls, v: str) -> str:
        return _require_uuid(v, "moderator_id")


class CaseDecisionRequest(BaseModel):
    """Body for ``POST /api/admin/moderation/cases/{id}/decide``."""
    decision: CaseDecisionType
    reason: str = Field(..., min_length=2, max_length=4000)


class AppealDecisionRequest(BaseModel):
    """Body for ``POST /api/admin/moderation/appeals/{id}/decide``."""
    decision: AppealStatus  # APPROVED or REJECTED
    notes: Optional[str] = Field(None, max_length=4000)

    @field_validator("decision")
    @classmethod
    def decision_must_be_terminal(cls, v: AppealStatus) -> AppealStatus:
        if v not in (AppealStatus.APPROVED, AppealStatus.REJECTED):
            raise ValueError("Appeal decision must be APPROVED or REJECTED")
        return v


class TribeAccessPolicyUpdate(BaseModel):
    """Body for ``PUT /api/tribes/{id}/access-policy``."""
    discovery_visibility: Optional[str] = None
    content_visibility: Optional[str] = None
    join_policy: Optional[str] = None
    posting_policy: Optional[str] = None
    comment_policy: Optional[str] = None
    media_visibility: Optional[str] = None
    status: Optional[TribeGroupStatus] = None

    @field_validator("discovery_visibility")
    @classmethod
    def valid_discovery(cls, v: Optional[str]) -> Optional[str]:
        if v is not None and v not in ("LISTED", "UNLISTED", "HIDDEN"):
            raise ValueError("Invalid discovery_visibility")
        return v

    @field_validator("content_visibility", "media_visibility")
    @classmethod
    def valid_visibility(cls, v: Optional[str]) -> Optional[str]:
        if v is not None and v not in ("PUBLIC", "MEMBERS_ONLY"):
            raise ValueError("Invalid visibility value")
        return v

    @field_validator("join_policy")
    @classmethod
    def valid_join_policy(cls, v: Optional[str]) -> Optional[str]:
        if v is not None and v not in (
            "FOLLOW_TRIBE_PRIVACY", "OPEN", "APPROVAL", "INVITE_ONLY",
        ):
            raise ValueError("Invalid join_policy")
        return v

    @field_validator("posting_policy")
    @classmethod
    def valid_posting_policy(cls, v: Optional[str]) -> Optional[str]:
        if v is not None and v not in ("MEMBERS_ONLY", "ADMINS_ONLY", "OWNER_ONLY"):
            raise ValueError("Invalid posting_policy")
        return v

    @field_validator("comment_policy")
    @classmethod
    def valid_comment_policy(cls, v: Optional[str]) -> Optional[str]:
        if v is not None and v not in ("MEMBERS_ONLY", "ADMINS_ONLY", "DISABLED"):
            raise ValueError("Invalid comment_policy")
        return v


class TribeMemberModerationRequest(BaseModel):
    """Body for ``POST /api/tribes/{id}/moderation/members/{user_id}``."""
    action: TribeSanctionAction
    reason: str = Field(..., min_length=3, max_length=2000)
    expires_at: Optional[datetime] = None


# ---------------------------------------------------------------------------
# Response models
# ---------------------------------------------------------------------------


class ModerationReportResponse(BaseModel):
    """Redacted reporter view of a submitted report."""
    id: str
    target_type: ModerationTargetType
    target_id: str
    category_code: str
    status: ReportStatus
    submitted_at: datetime


class RestrictionResponse(BaseModel):
    """Active restriction visible to the restricted user."""
    id: str
    restriction_type: RestrictionType
    status: str
    starts_at: datetime
    expires_at: Optional[datetime] = None
    appeal_eligible: bool = False


class AppealResponse(BaseModel):
    """Appellant's view of an appeal."""
    id: str
    status: AppealStatus
    appeal_reason: str
    case_id: Optional[str] = None
    strike_id: Optional[str] = None
    restriction_id: Optional[str] = None
    action_id: Optional[str] = None
    created_at: datetime
    decided_at: Optional[datetime] = None


class AppealMessageResponse(BaseModel):
    """Single message in an appeal thread."""
    id: str
    author_role: str
    message: str
    created_at: datetime


class BlockResponse(BaseModel):
    blocked_user_id: str
    created_at: datetime


class MuteResponse(BaseModel):
    muted_user_id: str
    created_at: datetime


class ContentStateResponse(BaseModel):
    target_type: ModerationTargetType
    target_id: str
    state: ContentState
    changed_at: datetime


class TribeAccessPolicyResponse(BaseModel):
    """Effective tribe access policy (may be resolved from tribes.privacy)."""
    tribe_id: str
    discovery_visibility: str
    content_visibility: str
    join_policy: str
    posting_policy: str
    comment_policy: str
    media_visibility: str
    status: str
    is_policy_row: bool = False  # True if explicit policy row exists


class TribeMemberSanctionResponse(BaseModel):
    id: str
    tribe_id: str
    user_id: str
    action: TribeSanctionAction
    status: TribeSanctionStatus
    reason: str
    effective_at: datetime
    expires_at: Optional[datetime] = None


class CaseListItem(BaseModel):
    """Admin case queue entry (no private evidence)."""
    id: str
    target_type: ModerationTargetType
    target_id: str
    subject_user_id: str
    status: CaseStatus
    priority: CasePriority
    report_count: int = 0
    review_due_at: Optional[datetime] = None
    assigned_to: Optional[str] = None
    created_at: datetime


class CaseDetail(BaseModel):
    """Full admin case view with reports and evidence metadata."""
    id: str
    target_type: ModerationTargetType
    target_id: str
    subject_user_id: str
    status: CaseStatus
    priority: CasePriority
    opened_reason: str
    review_due_at: Optional[datetime] = None
    assigned_to: Optional[str] = None
    decision: Optional[CaseDecisionType] = None
    decision_reason: Optional[str] = None
    decided_by: Optional[str] = None
    decided_at: Optional[datetime] = None
    created_at: datetime
    reports: List[Dict[str, Any]] = []
    evidence: List[Dict[str, Any]] = []


class UploadIntentResponse(BaseModel):
    """Returned when a presigned upload URL is issued."""
    intent_id: str
    signed_url: str
    object_key: str
    expires_at: datetime


# ---------------------------------------------------------------------------
# Error model
# ---------------------------------------------------------------------------


class ModerationErrorDetail(BaseModel):
    """Standardized moderation error body.

    Follows the existing ``{ success: false, error: { code, message } }``
    envelope from ``main.py``'s HTTP exception handler.
    """
    code: str
    message: str
    details: Optional[str] = None
    request_id: Optional[str] = None
