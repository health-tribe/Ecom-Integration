"""Phase 4A Domain Models: Knowledge Base Articles, Customer Feedback & Reporting Policies (Python 3.9)."""
from dataclasses import dataclass, field
import re
from typing import Any, Dict, Optional, Tuple

from customer_support.domain.enums import (
    DomainCategory,
    KnowledgeArticleState,
    KnowledgeAudience,
)
from customer_support.domain.errors import ValidationError
from customer_support.domain.models import validate_non_empty_text, validate_safe_id


SLUG_RE = re.compile(r"^[a-z0-9][a-z0-9-]{1,120}$")
_UNSAFE_KB_RE = re.compile(
    r"(<script|javascript:|onerror\s*=|onload\s*=|prescribe\s+dosage|clinical\s+diagnosis\s+is)",
    re.IGNORECASE,
)


def validate_kb_content_safe(title: str, body: str) -> None:
    for label, text in (("title", title), ("body", body)):
        if _UNSAFE_KB_RE.search(text or ""):
            raise ValidationError(
                f"Knowledge article {label} contains prohibited script or unsupported medical/prescription wording"
            )


@dataclass(frozen=True)
class KnowledgeArticle:
    id: str
    slug: str
    title: str
    body: str
    summary: str
    keywords: Tuple[str, ...]
    category_id: Optional[str]
    domain_category: Optional[DomainCategory]
    locale: str
    version: int
    state: KnowledgeArticleState
    audience: KnowledgeAudience
    related_actions: Tuple[str, ...] = field(default_factory=tuple)
    effective_from: Optional[str] = None
    effective_until: Optional[str] = None
    review_notes: Optional[str] = None
    is_test_content: bool = False
    row_version: int = 1
    created_by: str = ""
    published_by: Optional[str] = None
    published_at: Optional[str] = None
    retired_at: Optional[str] = None
    created_at: str = ""
    updated_at: str = ""

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "article_id")
        if not SLUG_RE.fullmatch(self.slug or ""):
            raise ValidationError("Knowledge article slug must be lowercase alphanumeric/hyphen (2..121 chars)")
        validate_non_empty_text(self.title, "title", max_len=255)
        validate_non_empty_text(self.body, "body", max_len=20000)
        validate_kb_content_safe(self.title, self.body)
        if not isinstance(self.locale, str) or len(self.locale.strip()) < 2:
            raise ValidationError("Invalid locale")
        if type(self.version) is not int or self.version < 1:
            raise ValidationError("Invalid article version")
        if self.effective_from and self.effective_until and self.effective_from > self.effective_until:
            raise ValidationError("effective_from cannot be after effective_until")


@dataclass(frozen=True)
class FeedbackPolicyConfig:
    """Configurable CSAT policy (avoid hardcoded commercial/feedback window assumptions)."""

    policy_version_id: str = "csat-pol-default-v1"
    min_score: int = 1
    max_score: int = 5
    feedback_window_seconds: int = 30 * 86400
    dissatisfied_threshold: int = 2
    allow_update: bool = False
    trigger_review_on_dissatisfied: bool = True

    def __post_init__(self) -> None:
        if self.min_score < 1 or self.max_score < self.min_score:
            raise ValidationError("Invalid feedback score bounds")
        if self.feedback_window_seconds <= 0:
            raise ValidationError("feedback_window_seconds must be positive")


@dataclass(frozen=True)
class CustomerFeedback:
    id: str
    ticket_id: str
    customer_id: str
    resolution_cycle: int
    score: int
    feedback_category: str
    comment: Optional[str]
    resolved_confirmed: bool
    dissatisfied_flag: bool
    policy_version_id: str
    idempotency_key: str
    created_at: str
    updated_at: str
    metadata: Dict[str, Any] = field(default_factory=dict)

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "feedback_id")
        validate_safe_id(self.ticket_id, "ticket_id")
        validate_safe_id(self.customer_id, "customer_id")
        if type(self.resolution_cycle) is not int or self.resolution_cycle < 1:
            raise ValidationError("resolution_cycle must be >= 1")
        if type(self.score) is not int or self.score < 1:
            raise ValidationError("score must be >= 1")
        validate_non_empty_text(self.idempotency_key, "idempotency_key", max_len=128)
