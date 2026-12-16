"""Pydantic v2 HTTP schemas for Phase 4A Knowledge Base, Customer Feedback & Reporting (Python 3.9)."""
from typing import Any, Dict, List, Optional

from pydantic import BaseModel, ConfigDict, Field

from customer_support.domain.enums import (
    DomainCategory,
    KnowledgeArticleState,
    KnowledgeAudience,
)


class KnowledgeArticleDraftBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    slug: str = Field(..., min_length=2, max_length=121)
    title: str = Field(..., min_length=2, max_length=255)
    body: str = Field(..., min_length=2, max_length=20000)
    summary: str = Field(default="", max_length=1000)
    keywords: List[str] = Field(default_factory=list, max_length=50)
    category_id: Optional[str] = Field(default=None, max_length=64)
    domain_category: Optional[DomainCategory] = None
    locale: str = Field(default="en-IN", min_length=2, max_length=16)
    audience: KnowledgeAudience = KnowledgeAudience.CUSTOMER
    related_actions: List[str] = Field(default_factory=list, max_length=20)
    effective_from: Optional[str] = Field(default=None, max_length=64)
    effective_until: Optional[str] = Field(default=None, max_length=64)
    review_notes: Optional[str] = Field(default=None, max_length=1000)
    is_test_content: bool = False


class KnowledgeArticleUpdateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    title: str = Field(..., min_length=2, max_length=255)
    body: str = Field(..., min_length=2, max_length=20000)
    summary: str = Field(default="", max_length=1000)
    keywords: List[str] = Field(default_factory=list, max_length=50)
    category_id: Optional[str] = Field(default=None, max_length=64)
    domain_category: Optional[DomainCategory] = None
    audience: KnowledgeAudience = KnowledgeAudience.CUSTOMER
    related_actions: List[str] = Field(default_factory=list, max_length=20)
    effective_from: Optional[str] = Field(default=None, max_length=64)
    effective_until: Optional[str] = Field(default=None, max_length=64)
    review_notes: Optional[str] = Field(default=None, max_length=1000)
    expected_row_version: int = Field(..., ge=1)


class KnowledgeVersionActionBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_row_version: int = Field(..., ge=1)


class KnowledgeArticleView(BaseModel):
    id: str
    slug: str
    title: str
    body: str
    summary: str
    keywords: List[str]
    category_id: Optional[str]
    domain_category: Optional[DomainCategory]
    locale: str
    version: int
    state: KnowledgeArticleState
    audience: KnowledgeAudience
    related_actions: List[str]
    effective_from: Optional[str]
    effective_until: Optional[str]
    review_notes: Optional[str]
    is_test_content: bool
    row_version: int
    published_at: Optional[str]
    retired_at: Optional[str]
    updated_at: str


class CustomerFeedbackSubmitBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    score: int = Field(..., ge=1, le=10)
    feedback_category: str = Field(default="OVERALL", min_length=2, max_length=48)
    comment: Optional[str] = Field(default=None, max_length=2000)
    resolved_confirmed: bool = False
    idempotency_key: str = Field(..., min_length=4, max_length=128)


class CustomerFeedbackView(BaseModel):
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
    created_at: str
    updated_at: str
