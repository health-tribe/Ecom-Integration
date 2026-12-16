"""Ticket lifecycle state machine and customer-safe status projection (V4.0 §4 & §25)."""
from typing import Dict, FrozenSet, Optional

from customer_support.domain.enums import TicketStatus
from customer_support.domain.errors import (
    ConcurrencyConflictError,
    InvalidTransitionError,
    PolicyViolationError,
)


ALLOWED_TRANSITIONS: Dict[TicketStatus, FrozenSet[TicketStatus]] = {
    TicketStatus.NEW: frozenset({TicketStatus.TRIAGED, TicketStatus.ASSIGNED}),
    TicketStatus.TRIAGED: frozenset({TicketStatus.ASSIGNED, TicketStatus.IN_PROGRESS}),
    TicketStatus.ASSIGNED: frozenset({TicketStatus.IN_PROGRESS, TicketStatus.WAITING_CUSTOMER, TicketStatus.WAITING_PARTNER}),
    TicketStatus.IN_PROGRESS: frozenset({
        TicketStatus.WAITING_CUSTOMER,
        TicketStatus.WAITING_PARTNER,
        TicketStatus.WAITING_SYSTEM,
        TicketStatus.RESOLUTION_PENDING,
        TicketStatus.RESOLVED,
    }),
    TicketStatus.WAITING_CUSTOMER: frozenset({TicketStatus.IN_PROGRESS, TicketStatus.RESOLUTION_PENDING}),
    TicketStatus.WAITING_PARTNER: frozenset({TicketStatus.IN_PROGRESS, TicketStatus.RESOLUTION_PENDING}),
    TicketStatus.WAITING_SYSTEM: frozenset({TicketStatus.IN_PROGRESS, TicketStatus.RESOLUTION_PENDING}),
    TicketStatus.RESOLUTION_PENDING: frozenset({TicketStatus.IN_PROGRESS, TicketStatus.RESOLVED}),
    TicketStatus.RESOLVED: frozenset({TicketStatus.CLOSED, TicketStatus.IN_PROGRESS}),
    TicketStatus.CLOSED: frozenset({TicketStatus.IN_PROGRESS}),
}

CUSTOMER_STATUS_PROJECTION: Dict[TicketStatus, str] = {
    TicketStatus.NEW: "Request received",
    TicketStatus.TRIAGED: "Under review",
    TicketStatus.ASSIGNED: "Under review",
    TicketStatus.IN_PROGRESS: "In progress",
    TicketStatus.WAITING_CUSTOMER: "Action needed from you",
    TicketStatus.WAITING_PARTNER: "Coordinating with partner",
    TicketStatus.WAITING_SYSTEM: "Processing update",
    TicketStatus.RESOLUTION_PENDING: "Resolution in progress",
    TicketStatus.RESOLVED: "Resolved",
    TicketStatus.CLOSED: "Closed",
}


def validate_transition(
    current_status: TicketStatus,
    target_status: TicketStatus,
    *,
    expected_row_version: Optional[int] = None,
    actual_row_version: Optional[int] = None,
    has_pending_mandatory_partner_cases: bool = False,
    has_unconfirmed_financial_actions: bool = False,
    has_unresolved_safety_hold: bool = False,
    reopen_permitted_by_policy: bool = True,
) -> None:
    """Enforce STA-01, STA-02, STA-03 state transition and optimistic CAS guards."""
    if expected_row_version is not None and actual_row_version is not None:
        if expected_row_version != actual_row_version:
            raise ConcurrencyConflictError("Ticket row_version mismatch; reload required")

    if current_status == target_status:
        raise InvalidTransitionError("Ticket is already in target status")

    allowed = ALLOWED_TRANSITIONS.get(current_status, frozenset())
    if target_status not in allowed:
        raise InvalidTransitionError(
            "Transition not permitted from " + current_status.value + " to " + target_status.value
        )

    if current_status in {TicketStatus.RESOLVED, TicketStatus.CLOSED} and target_status == TicketStatus.IN_PROGRESS:
        if not reopen_permitted_by_policy:
            raise PolicyViolationError("Ticket reopen not permitted by pinned policy")

    if target_status == TicketStatus.RESOLVED:
        if has_pending_mandatory_partner_cases:
            raise InvalidTransitionError("Cannot resolve ticket while mandatory partner cases remain open")
        if has_unconfirmed_financial_actions:
            raise InvalidTransitionError("Cannot resolve ticket with unconfirmed financial actions")
        if has_unresolved_safety_hold:
            raise InvalidTransitionError("Cannot resolve ticket with unresolved safety hold")


def project_customer_status(status: TicketStatus) -> str:
    """Expose simplified customer-facing status without internal technical states."""
    return CUSTOMER_STATUS_PROJECTION.get(status, "Under review")
