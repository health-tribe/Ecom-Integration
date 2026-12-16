"""Pydantic Schemas for Phase 4C Context-First Conversational Support (Python 3.9)."""
from typing import Any, Dict, List, Optional
from pydantic import BaseModel, Field


class ChatSessionStartBody(BaseModel):
    entry_entity_type: Optional[str] = None
    entry_entity_id: Optional[str] = None
    flow_id: Optional[str] = None
    locale: str = "en"
    idempotency_key: str = Field(..., min_length=1, max_length=128)


class ChatMessageSubmitBody(BaseModel):
    raw_text: str = Field(..., min_length=1, max_length=4000)
    client_message_id: str = Field(..., min_length=1, max_length=128)
    locale: Optional[str] = None
    selected_quick_action: Optional[str] = None
    ml_kit_candidates: Optional[Dict[str, Any]] = None
    expected_row_version: Optional[int] = Field(None, ge=1)


class ChatContextSubmitBody(BaseModel):
    entity_type: Optional[str] = None
    entity_id: Optional[str] = None
    collected_fields: Optional[Dict[str, Any]] = None
    expected_row_version: Optional[int] = Field(None, ge=1)


class ChatActionConfirmBody(BaseModel):
    confirmation_nonce: str = Field(..., min_length=1, max_length=128)
    confirmed: bool = True
    expected_row_version: Optional[int] = Field(None, ge=1)


class ChatEscalateBody(BaseModel):
    reason: str = Field(default="Customer requested human support", min_length=1, max_length=1000)
    idempotency_key: Optional[str] = Field(None, max_length=128)


class ChatTicketLinkBody(BaseModel):
    category_id: Optional[str] = None
    subject: Optional[str] = Field(None, max_length=255)
    description: Optional[str] = Field(None, max_length=4000)
    existing_ticket_id: Optional[str] = None
    force_p0_safety: bool = False
    idempotency_key: str = Field(..., min_length=1, max_length=128)


class ChatIntentRuleCreateBody(BaseModel):
    rule_code: str = Field(..., min_length=1, max_length=64)
    intent_id: str = Field(..., min_length=1, max_length=64)
    locale_patterns: Dict[str, Any] = Field(default_factory=dict)
    allowed_handler: str = Field(..., min_length=1, max_length=80)
    entity_hints: List[str] = Field(default_factory=list)
    required_entity_type: Optional[str] = None
    required_slots: List[str] = Field(default_factory=list)
    requires_clarification: bool = False
    safety_flag: bool = False
    priority: int = Field(default=50, ge=0, le=1000)
    target_flow_id: Optional[str] = None
    confidence_floor: float = Field(default=0.5, ge=0.0, le=1.0)


class ChatVersionActionBody(BaseModel):
    expected_row_version: int = Field(..., ge=1)


class ChatFlowCreateBody(BaseModel):
    flow_code: str = Field(..., min_length=1, max_length=64)
    name: str = Field(..., min_length=1, max_length=120)
    domain_category: str = Field(..., min_length=1, max_length=40)
    draft_graph: Dict[str, Any]
    default_category_id: Optional[str] = None


class ChatFlowDraftUpdateBody(BaseModel):
    draft_graph: Dict[str, Any]
    expected_row_version: int = Field(..., ge=1)


class ChatSimulateBody(BaseModel):
    utterance: str = Field(..., min_length=1, max_length=2000)
    include_drafts: bool = False
    validated_context: Optional[Dict[str, Any]] = None
    flow_id: Optional[str] = None
