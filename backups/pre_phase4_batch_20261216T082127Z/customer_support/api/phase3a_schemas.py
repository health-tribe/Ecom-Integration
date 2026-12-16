"""Pydantic v2 HTTP schemas for Phase 3A Resolution, Maker-Checker & Customer Dispute/Cancel (Python 3.9)."""
from typing import Any, Dict, List, Optional

from pydantic import BaseModel, ConfigDict, Field

from customer_support.domain.enums import (
    ActionType,
    ApprovalDecision,
    ApprovalState,
    ExecutionState,
    FinancialAuthority,
    FinancialState,
    PartnerRecoveryState,
)


class ResolutionPolicyCreateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    code: str = Field(..., min_length=2, max_length=64)
    name: str = Field(..., min_length=2, max_length=120)
    category_id: Optional[str] = Field(default=None, max_length=64)
    domain_category: Optional[str] = Field(default=None, max_length=48)
    partner_id: Optional[str] = Field(default=None, max_length=64)
    priority_precedence: int = Field(default=100, ge=0, le=10000)
    initial_config: Optional[Dict[str, Any]] = None


class ResolutionPolicyVersionBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_row_version: int = Field(..., ge=1)
    config: Dict[str, Any] = Field(...)


class ResolutionPolicyView(BaseModel):
    id: str
    code: str
    name: str
    category_id: Optional[str]
    domain_category: Optional[str]
    partner_id: Optional[str]
    priority_precedence: int
    active: bool
    current_version: int
    row_version: int
    created_by: str
    created_at: str
    updated_at: str


class PolicyVersionRefView(BaseModel):
    policy_id: str
    policy_version_id: str
    version: int
    rules: Dict[str, Any]
    checksum: str


class ResolutionPolicyCreateResponse(BaseModel):
    policy: ResolutionPolicyView
    version_ref: Optional[PolicyVersionRefView] = None


class ProposeResolutionActionBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    action_type: ActionType
    command_key: str = Field(..., min_length=3, max_length=128)
    reason: str = Field(..., min_length=3, max_length=500)
    partner_case_id: Optional[str] = Field(default=None, max_length=64)
    order_id: Optional[str] = Field(default=None, max_length=128)
    line_id: Optional[str] = Field(default=None, max_length=128)
    quantity: Optional[int] = Field(default=None, ge=1, le=10000)
    payment_id: Optional[str] = Field(default=None, max_length=128)
    partner_id: Optional[str] = Field(default=None, max_length=64)
    amount: Optional[str] = Field(default=None, max_length=24)
    currency: Optional[str] = Field(default=None, min_length=3, max_length=3)
    restock: bool = False
    expected_context_snapshot_hash: Optional[str] = Field(default=None, max_length=64)


class ActionApprovalView(BaseModel):
    id: str
    action_id: str
    reviewer_id: str
    reviewer_role: str
    decision: ApprovalDecision
    payload_hash: str
    context_snapshot_hash: str
    policy_version_id: str
    remarks: Optional[str]
    decided_at: str


class ResolutionActionView(BaseModel):
    id: str
    ticket_id: str
    partner_case_id: Optional[str]
    policy_version_id: str
    action_type: ActionType
    approval_state: ApprovalState
    execution_state: ExecutionState
    financial_state: FinancialState
    partner_recovery_state: PartnerRecoveryState
    financial_authority: FinancialAuthority
    order_id: Optional[str]
    line_id: Optional[str]
    quantity: Optional[int]
    payment_id: Optional[str]
    partner_id: Optional[str]
    amount: Optional[str]
    currency: Optional[str]
    command_key: str
    canonical_action_id: Optional[str]
    operation_id: Optional[str]
    external_ref: Optional[str]
    context_snapshot_hash: str
    payload_hash: str
    proposed_by: str
    expires_at: Optional[str]
    last_error_code: Optional[str]
    last_error: Optional[str]
    row_version: int
    created_at: str
    updated_at: str
    approvals: List[ActionApprovalView] = Field(default_factory=list)


class ApprovalDecisionBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    decision: ApprovalDecision
    expected_row_version: int = Field(..., ge=1)
    expected_payload_hash: str = Field(..., min_length=64, max_length=64)
    remarks: Optional[str] = Field(default=None, max_length=500)


class ApprovalDecisionResponse(BaseModel):
    action: ResolutionActionView
    approval: ActionApprovalView


class ExecuteActionBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_row_version: int = Field(..., ge=1)


class PartnerRecoveryBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_row_version: int = Field(..., ge=1)
    partner_recovery_state: PartnerRecoveryState
    note: Optional[str] = Field(default=None, max_length=500)


class CustomerDisputeBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    action: str = Field(..., min_length=4, max_length=32)
    expected_row_version: int = Field(..., ge=1)
    reason: Optional[str] = Field(default=None, max_length=500)


class CustomerCancelRequestBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    order_id: str = Field(..., min_length=2, max_length=128)
    line_id: Optional[str] = Field(default=None, max_length=128)
    quantity: int = Field(default=1, ge=1, le=1000)
    reason: str = Field(..., min_length=3, max_length=500)
    command_key: str = Field(..., min_length=3, max_length=128)
