"""Phase 3A Resolution, Maker-Checker & Financial Command domain models (Python 3.9)."""
import hashlib
import json
from dataclasses import dataclass, field
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
from typing import Any, Dict, Optional, Tuple

from customer_support.domain.enums import (
    ActionType,
    ApprovalDecision,
    ApprovalState,
    ExecutionState,
    FinancialAuthority,
    FinancialState,
    FulfilmentResponsibility,
    IntegrationMode,
    InventoryOwner,
    PartnerRecoveryState,
)
from customer_support.domain.errors import ValidationError


def parse_money_to_minor(amount: Optional[str]) -> Optional[int]:
    """Parse decimal currency amount into exact integer minor units (e.g. paise) with zero float drift."""
    if amount is None:
        return None
    raw = amount.strip()
    if not raw:
        raise ValidationError("amount cannot be empty when supplied")
    try:
        dec = Decimal(raw)
    except InvalidOperation:
        raise ValidationError(f"Invalid decimal amount: '{amount}'") from None
    if not dec.is_finite() or dec <= Decimal("0"):
        raise ValidationError("Financial amount must be > 0")
    quantized = dec.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    if quantized != dec and dec.as_tuple().exponent < -2:  # type: ignore[operator]
        raise ValidationError("Financial amount cannot exceed 2 decimal places")
    return int((quantized * Decimal("100")).to_integral_exact())


def format_minor_to_money(minor: Optional[int]) -> Optional[str]:
    if minor is None:
        return None
    return f"{Decimal(minor) / Decimal(100):.2f}"


def canonical_json_hash(payload: Dict[str, Any]) -> str:
    encoded = json.dumps(payload, sort_keys=True, separators=(",", ":"), default=str).encode("utf-8")
    return hashlib.sha256(encoded).hexdigest()


@dataclass(frozen=True)
class ResolutionPolicy:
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


@dataclass(frozen=True)
class ResolutionAction:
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
    amount_minor: Optional[int]
    currency: Optional[str]
    command_key: str
    canonical_action_id: Optional[str]
    operation_id: Optional[str]
    external_ref: Optional[str]
    context_snapshot_hash: str
    payload: Dict[str, Any]
    payload_hash: str
    proposed_by: str
    expires_at: Optional[str]
    last_error_code: Optional[str]
    last_error: Optional[str]
    row_version: int
    created_at: str
    updated_at: str


@dataclass(frozen=True)
class ActionApproval:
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


@dataclass(frozen=True)
class FinancialCommandResult:
    command_key: str
    execution_state: ExecutionState
    financial_state: FinancialState
    financial_authority: FinancialAuthority
    canonical_action_id: Optional[str] = None
    operation_id: Optional[str] = None
    external_ref: Optional[str] = None
    partner_recovery_state: PartnerRecoveryState = PartnerRecoveryState.NOT_APPLICABLE
    error_code: Optional[str] = None
    error_message: Optional[str] = None
    reconcilable: bool = False
    customer_refund_executed: bool = False
    details: Dict[str, Any] = field(default_factory=dict)


@dataclass(frozen=True)
class ChannelOrderProfile:
    """Provider-neutral channel/inventory/financial metadata for commerce & fulfilment routing."""

    order_id: str
    inventory_owner: InventoryOwner
    inventory_system: str
    fulfilment_responsibility: FulfilmentResponsibility
    integration_mode: IntegrationMode
    financial_authority: FinancialAuthority
    provider_capabilities: Tuple[str, ...] = ()
    partner_id: Optional[str] = None
