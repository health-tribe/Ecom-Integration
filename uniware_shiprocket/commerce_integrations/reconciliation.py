"""Durable reconciliation engine and separate multi-domain state machines.

Order, payment, inventory, shipment, return, and refund statuses remain strictly
separate state machines. Logistics webhooks and OMS callbacks NEVER directly
trigger customer refunds, wallet credits, or partner settlements.
"""
from dataclasses import dataclass
from datetime import datetime, timezone
from enum import Enum
from typing import Dict, FrozenSet, Iterable, Optional, Tuple


class OrderLifecycleStatus(str, Enum):
    PENDING_PAYMENT = "PENDING_PAYMENT"
    CREATED = "CREATED"
    CONFIRMED = "CONFIRMED"
    PARTIALLY_FULFILLED = "PARTIALLY_FULFILLED"
    FULFILLED = "FULFILLED"
    DELIVERED = "DELIVERED"
    PARTIALLY_CANCELLED = "PARTIALLY_CANCELLED"
    CANCELLED = "CANCELLED"
    DELIVERY_FAILED_OR_RTO = "DELIVERY_FAILED_OR_RTO"
    LOST_OR_DAMAGED = "LOST_OR_DAMAGED"
    RETURN_REQUESTED = "RETURN_REQUESTED"
    CLOSED = "CLOSED"


class PackageFulfilmentStatus(str, Enum):
    CREATED = "CREATED"
    PACKED = "PACKED"
    LABEL_READY = "LABEL_READY"
    PICKUP_REQUESTED = "PICKUP_REQUESTED"
    MANIFESTED = "MANIFESTED"
    PICKED_UP = "PICKED_UP"
    IN_TRANSIT = "IN_TRANSIT"
    OUT_FOR_DELIVERY = "OUT_FOR_DELIVERY"
    DELIVERED = "DELIVERED"
    NDR = "NDR"
    RTO_INITIATED = "RTO_INITIATED"
    RTO_IN_TRANSIT = "RTO_IN_TRANSIT"
    RTO_DELIVERED = "RTO_DELIVERED"
    CANCELLATION_SUBMITTED = "CANCELLATION_SUBMITTED"
    CANCELLED = "CANCELLED"
    LOST = "LOST"
    DAMAGED = "DAMAGED"
    EXCEPTION = "EXCEPTION"


class ReturnLifecycleStatus(str, Enum):
    REQUESTED = "REQUESTED"
    APPROVED = "APPROVED"
    REJECTED = "REJECTED"
    REVERSE_PICKUP_SCHEDULED = "REVERSE_PICKUP_SCHEDULED"
    REVERSE_IN_TRANSIT = "REVERSE_IN_TRANSIT"
    RECEIVED = "RECEIVED"
    QC_PASSED = "QC_PASSED"
    QC_FAILED = "QC_FAILED"
    REFUND_ELIGIBLE = "REFUND_ELIGIBLE"
    CLOSED = "CLOSED"


class RefundApprovalStatus(str, Enum):
    NOT_APPLICABLE = "NOT_APPLICABLE"
    PENDING_FINANCE_REVIEW = "PENDING_FINANCE_REVIEW"
    APPROVED = "APPROVED"
    REJECTED = "REJECTED"
    EXECUTED = "EXECUTED"


TERMINAL_PACKAGE_STATES: FrozenSet[PackageFulfilmentStatus] = frozenset(
    {
        PackageFulfilmentStatus.DELIVERED,
        PackageFulfilmentStatus.CANCELLED,
        PackageFulfilmentStatus.RTO_DELIVERED,
        PackageFulfilmentStatus.LOST,
        PackageFulfilmentStatus.DAMAGED,
    }
)

RTO_AND_FAILURE_STATES: FrozenSet[PackageFulfilmentStatus] = frozenset(
    {
        PackageFulfilmentStatus.RTO_INITIATED,
        PackageFulfilmentStatus.RTO_IN_TRANSIT,
        PackageFulfilmentStatus.RTO_DELIVERED,
    }
)

LOSS_DAMAGE_STATES: FrozenSet[PackageFulfilmentStatus] = frozenset(
    {
        PackageFulfilmentStatus.LOST,
        PackageFulfilmentStatus.DAMAGED,
    }
)

# Explicit directional transition matrices (RV-02).
ALLOWED_FORWARD_TRANSITIONS: Dict[PackageFulfilmentStatus, FrozenSet[PackageFulfilmentStatus]] = {
    PackageFulfilmentStatus.CREATED: frozenset(
        {
            PackageFulfilmentStatus.PACKED,
            PackageFulfilmentStatus.LABEL_READY,
            PackageFulfilmentStatus.PICKUP_REQUESTED,
            PackageFulfilmentStatus.MANIFESTED,
            PackageFulfilmentStatus.PICKED_UP,
            PackageFulfilmentStatus.IN_TRANSIT,
            PackageFulfilmentStatus.OUT_FOR_DELIVERY,
            PackageFulfilmentStatus.DELIVERED,
            PackageFulfilmentStatus.CANCELLATION_SUBMITTED,
            PackageFulfilmentStatus.CANCELLED,
            PackageFulfilmentStatus.EXCEPTION,
        }
    ),
    PackageFulfilmentStatus.PACKED: frozenset(
        {
            PackageFulfilmentStatus.LABEL_READY,
            PackageFulfilmentStatus.PICKUP_REQUESTED,
            PackageFulfilmentStatus.MANIFESTED,
            PackageFulfilmentStatus.PICKED_UP,
            PackageFulfilmentStatus.IN_TRANSIT,
            PackageFulfilmentStatus.OUT_FOR_DELIVERY,
            PackageFulfilmentStatus.DELIVERED,
            PackageFulfilmentStatus.CANCELLATION_SUBMITTED,
            PackageFulfilmentStatus.CANCELLED,
            PackageFulfilmentStatus.EXCEPTION,
        }
    ),
    PackageFulfilmentStatus.LABEL_READY: frozenset(
        {
            PackageFulfilmentStatus.PICKUP_REQUESTED,
            PackageFulfilmentStatus.MANIFESTED,
            PackageFulfilmentStatus.PICKED_UP,
            PackageFulfilmentStatus.IN_TRANSIT,
            PackageFulfilmentStatus.OUT_FOR_DELIVERY,
            PackageFulfilmentStatus.DELIVERED,
            PackageFulfilmentStatus.CANCELLATION_SUBMITTED,
            PackageFulfilmentStatus.CANCELLED,
            PackageFulfilmentStatus.EXCEPTION,
        }
    ),
    PackageFulfilmentStatus.PICKUP_REQUESTED: frozenset(
        {
            PackageFulfilmentStatus.MANIFESTED,
            PackageFulfilmentStatus.PICKED_UP,
            PackageFulfilmentStatus.IN_TRANSIT,
            PackageFulfilmentStatus.OUT_FOR_DELIVERY,
            PackageFulfilmentStatus.DELIVERED,
            PackageFulfilmentStatus.CANCELLATION_SUBMITTED,
            PackageFulfilmentStatus.CANCELLED,
            PackageFulfilmentStatus.EXCEPTION,
        }
    ),
    PackageFulfilmentStatus.MANIFESTED: frozenset(
        {
            PackageFulfilmentStatus.PICKED_UP,
            PackageFulfilmentStatus.IN_TRANSIT,
            PackageFulfilmentStatus.OUT_FOR_DELIVERY,
            PackageFulfilmentStatus.DELIVERED,
            PackageFulfilmentStatus.CANCELLATION_SUBMITTED,
            PackageFulfilmentStatus.CANCELLED,
            PackageFulfilmentStatus.EXCEPTION,
        }
    ),
    PackageFulfilmentStatus.PICKED_UP: frozenset(
        {
            PackageFulfilmentStatus.IN_TRANSIT,
            PackageFulfilmentStatus.OUT_FOR_DELIVERY,
            PackageFulfilmentStatus.DELIVERED,
            PackageFulfilmentStatus.NDR,
            PackageFulfilmentStatus.RTO_INITIATED,
            PackageFulfilmentStatus.LOST,
            PackageFulfilmentStatus.DAMAGED,
            PackageFulfilmentStatus.EXCEPTION,
        }
    ),
    PackageFulfilmentStatus.IN_TRANSIT: frozenset(
        {
            PackageFulfilmentStatus.OUT_FOR_DELIVERY,
            PackageFulfilmentStatus.DELIVERED,
            PackageFulfilmentStatus.NDR,
            PackageFulfilmentStatus.RTO_INITIATED,
            PackageFulfilmentStatus.RTO_IN_TRANSIT,
            PackageFulfilmentStatus.RTO_DELIVERED,
            PackageFulfilmentStatus.LOST,
            PackageFulfilmentStatus.DAMAGED,
            PackageFulfilmentStatus.EXCEPTION,
        }
    ),
    PackageFulfilmentStatus.OUT_FOR_DELIVERY: frozenset(
        {
            PackageFulfilmentStatus.DELIVERED,
            PackageFulfilmentStatus.NDR,
            PackageFulfilmentStatus.RTO_INITIATED,
            PackageFulfilmentStatus.RTO_IN_TRANSIT,
            PackageFulfilmentStatus.RTO_DELIVERED,
            PackageFulfilmentStatus.LOST,
            PackageFulfilmentStatus.DAMAGED,
            PackageFulfilmentStatus.EXCEPTION,
        }
    ),
    PackageFulfilmentStatus.NDR: frozenset(
        {
            PackageFulfilmentStatus.OUT_FOR_DELIVERY,
            PackageFulfilmentStatus.DELIVERED,
            PackageFulfilmentStatus.RTO_INITIATED,
            PackageFulfilmentStatus.RTO_IN_TRANSIT,
            PackageFulfilmentStatus.RTO_DELIVERED,
            PackageFulfilmentStatus.LOST,
            PackageFulfilmentStatus.DAMAGED,
            PackageFulfilmentStatus.EXCEPTION,
        }
    ),
    # RTO lane cannot regress back to forward IN_TRANSIT / OUT_FOR_DELIVERY / PICKED_UP.
    PackageFulfilmentStatus.RTO_INITIATED: frozenset(
        {
            PackageFulfilmentStatus.RTO_IN_TRANSIT,
            PackageFulfilmentStatus.RTO_DELIVERED,
            PackageFulfilmentStatus.LOST,
            PackageFulfilmentStatus.DAMAGED,
            PackageFulfilmentStatus.EXCEPTION,
        }
    ),
    PackageFulfilmentStatus.RTO_IN_TRANSIT: frozenset(
        {
            PackageFulfilmentStatus.RTO_DELIVERED,
            PackageFulfilmentStatus.LOST,
            PackageFulfilmentStatus.DAMAGED,
            PackageFulfilmentStatus.EXCEPTION,
        }
    ),
    PackageFulfilmentStatus.CANCELLATION_SUBMITTED: frozenset(
        {
            PackageFulfilmentStatus.CANCELLED,
            PackageFulfilmentStatus.PICKED_UP,
            PackageFulfilmentStatus.IN_TRANSIT,
            PackageFulfilmentStatus.OUT_FOR_DELIVERY,
            PackageFulfilmentStatus.DELIVERED,
            PackageFulfilmentStatus.RTO_INITIATED,
            PackageFulfilmentStatus.EXCEPTION,
        }
    ),
    PackageFulfilmentStatus.EXCEPTION: frozenset(
        {
            PackageFulfilmentStatus.PICKUP_REQUESTED,
            PackageFulfilmentStatus.IN_TRANSIT,
            PackageFulfilmentStatus.OUT_FOR_DELIVERY,
            PackageFulfilmentStatus.DELIVERED,
            PackageFulfilmentStatus.NDR,
            PackageFulfilmentStatus.RTO_INITIATED,
            PackageFulfilmentStatus.RTO_IN_TRANSIT,
            PackageFulfilmentStatus.RTO_DELIVERED,
            PackageFulfilmentStatus.CANCELLED,
            PackageFulfilmentStatus.LOST,
            PackageFulfilmentStatus.DAMAGED,
        }
    ),
    PackageFulfilmentStatus.DELIVERED: frozenset(),
    PackageFulfilmentStatus.CANCELLED: frozenset(),
    PackageFulfilmentStatus.RTO_DELIVERED: frozenset(),
    PackageFulfilmentStatus.LOST: frozenset(),
    PackageFulfilmentStatus.DAMAGED: frozenset(),
}

ALLOWED_REVERSE_TRANSITIONS: Dict[PackageFulfilmentStatus, FrozenSet[PackageFulfilmentStatus]] = {
    PackageFulfilmentStatus.CREATED: frozenset(
        {
            PackageFulfilmentStatus.LABEL_READY,
            PackageFulfilmentStatus.PICKUP_REQUESTED,
            PackageFulfilmentStatus.PICKED_UP,
            PackageFulfilmentStatus.IN_TRANSIT,
            PackageFulfilmentStatus.DELIVERED,
            PackageFulfilmentStatus.CANCELLED,
            PackageFulfilmentStatus.EXCEPTION,
        }
    ),
    PackageFulfilmentStatus.LABEL_READY: frozenset(
        {
            PackageFulfilmentStatus.PICKUP_REQUESTED,
            PackageFulfilmentStatus.PICKED_UP,
            PackageFulfilmentStatus.IN_TRANSIT,
            PackageFulfilmentStatus.DELIVERED,
            PackageFulfilmentStatus.CANCELLED,
            PackageFulfilmentStatus.EXCEPTION,
        }
    ),
    PackageFulfilmentStatus.PICKUP_REQUESTED: frozenset(
        {
            PackageFulfilmentStatus.PICKED_UP,
            PackageFulfilmentStatus.IN_TRANSIT,
            PackageFulfilmentStatus.DELIVERED,
            PackageFulfilmentStatus.CANCELLED,
            PackageFulfilmentStatus.EXCEPTION,
        }
    ),
    PackageFulfilmentStatus.PICKED_UP: frozenset(
        {
            PackageFulfilmentStatus.IN_TRANSIT,
            PackageFulfilmentStatus.DELIVERED,
            PackageFulfilmentStatus.LOST,
            PackageFulfilmentStatus.DAMAGED,
            PackageFulfilmentStatus.EXCEPTION,
        }
    ),
    PackageFulfilmentStatus.IN_TRANSIT: frozenset(
        {
            PackageFulfilmentStatus.DELIVERED,
            PackageFulfilmentStatus.LOST,
            PackageFulfilmentStatus.DAMAGED,
            PackageFulfilmentStatus.EXCEPTION,
        }
    ),
    PackageFulfilmentStatus.EXCEPTION: frozenset(
        {
            PackageFulfilmentStatus.PICKUP_REQUESTED,
            PackageFulfilmentStatus.IN_TRANSIT,
            PackageFulfilmentStatus.DELIVERED,
            PackageFulfilmentStatus.CANCELLED,
            PackageFulfilmentStatus.LOST,
            PackageFulfilmentStatus.DAMAGED,
        }
    ),
    PackageFulfilmentStatus.DELIVERED: frozenset(),
    PackageFulfilmentStatus.CANCELLED: frozenset(),
    PackageFulfilmentStatus.LOST: frozenset(),
    PackageFulfilmentStatus.DAMAGED: frozenset(),
}

SHIPROCKET_STATUS_MAP: Dict[str, PackageFulfilmentStatus] = {
    "AWB_ASSIGNED": PackageFulfilmentStatus.LABEL_READY,
    "LABEL_GENERATED": PackageFulfilmentStatus.LABEL_READY,
    "PICKUP_SCHEDULED": PackageFulfilmentStatus.PICKUP_REQUESTED,
    "PICKUP_QUEUED": PackageFulfilmentStatus.PICKUP_REQUESTED,
    "PICKUP_RESCHEDULED": PackageFulfilmentStatus.PICKUP_REQUESTED,
    "MANIFEST_GENERATED": PackageFulfilmentStatus.MANIFESTED,
    "OUT_FOR_PICKUP": PackageFulfilmentStatus.PICKUP_REQUESTED,
    "PICKED_UP": PackageFulfilmentStatus.PICKED_UP,
    "SHIPPED": PackageFulfilmentStatus.IN_TRANSIT,
    "IN_TRANSIT": PackageFulfilmentStatus.IN_TRANSIT,
    "DELAYED": PackageFulfilmentStatus.IN_TRANSIT,
    "OUT_FOR_DELIVERY": PackageFulfilmentStatus.OUT_FOR_DELIVERY,
    "DELIVERED": PackageFulfilmentStatus.DELIVERED,
    "FULFILLED": PackageFulfilmentStatus.DELIVERED,
    "PARTIAL_DELIVERY": PackageFulfilmentStatus.EXCEPTION,
    "UNDELIVERED": PackageFulfilmentStatus.NDR,
    "PICKUP_ERROR": PackageFulfilmentStatus.EXCEPTION,
    "PICKUP_EXCEPTION": PackageFulfilmentStatus.EXCEPTION,
    "RTO_INITIATED": PackageFulfilmentStatus.RTO_INITIATED,
    "RTO_ACKNOWLEDGED": PackageFulfilmentStatus.RTO_INITIATED,
    "RTO_NDR": PackageFulfilmentStatus.RTO_IN_TRANSIT,
    "RTO_IN_TRANSIT": PackageFulfilmentStatus.RTO_IN_TRANSIT,
    "RTO_OUT_FOR_DELIVERY": PackageFulfilmentStatus.RTO_IN_TRANSIT,
    "RTO_DELIVERED": PackageFulfilmentStatus.RTO_DELIVERED,
    "REACHED_WAREHOUSE": PackageFulfilmentStatus.RTO_DELIVERED,
    "CANCELLATION_REQUESTED": PackageFulfilmentStatus.CANCELLATION_SUBMITTED,
    "CANCELLED": PackageFulfilmentStatus.CANCELLED,
    "CANCELLED_BEFORE_DISPATCH": PackageFulfilmentStatus.CANCELLED,
    "LOST": PackageFulfilmentStatus.LOST,
    "DESTROYED": PackageFulfilmentStatus.DAMAGED,
    "DAMAGED": PackageFulfilmentStatus.DAMAGED,
    "QC_FAILED": PackageFulfilmentStatus.EXCEPTION,
    "PENDING": PackageFulfilmentStatus.CREATED,
}

_FORWARD_RANK: Dict[PackageFulfilmentStatus, int] = {
    PackageFulfilmentStatus.CREATED: 1,
    PackageFulfilmentStatus.PACKED: 2,
    PackageFulfilmentStatus.LABEL_READY: 3,
    PackageFulfilmentStatus.PICKUP_REQUESTED: 4,
    PackageFulfilmentStatus.MANIFESTED: 5,
    PackageFulfilmentStatus.PICKED_UP: 6,
    PackageFulfilmentStatus.IN_TRANSIT: 7,
    PackageFulfilmentStatus.OUT_FOR_DELIVERY: 8,
    PackageFulfilmentStatus.DELIVERED: 9,
}


def parse_timestamp(value: Optional[str]) -> Optional[datetime]:
    if not value or not isinstance(value, str):
        return None
    raw = value.strip()
    if not raw:
        return None
    for fmt in (None, "%Y-%m-%d %H:%M:%S", "%Y-%m-%dT%H:%M:%S"):
        try:
            if fmt is None:
                dt = datetime.fromisoformat(raw.replace("Z", "+00:00"))
            else:
                dt = datetime.strptime(raw, fmt)
            if dt.tzinfo is None:
                dt = dt.replace(tzinfo=timezone.utc)
            return dt.astimezone(timezone.utc)
        except ValueError:
            continue
    return None


@dataclass(frozen=True)
class SubOrderAggregation:
    status: OrderLifecycleStatus
    total_forward_packages: int
    delivered_count: int
    cancelled_count: int
    rto_count: int
    lost_or_damaged_count: int
    exception_count: int
    has_exceptions: bool


def summarize_suborder_packages(
    packages: Iterable[Tuple[str, PackageFulfilmentStatus]],
) -> SubOrderAggregation:
    """Aggregate ONLY FORWARD packages into parent partner sub-order status (RV-07).

    REVERSE packages belong to the customer return state machine and never alter
    forward delivery completion.
    """
    forward = [st for direction, st in packages if direction == "FORWARD"]
    if not forward:
        raise ValueError("At least one FORWARD package status required")
    delivered = sum(1 for s in forward if s == PackageFulfilmentStatus.DELIVERED)
    cancelled = sum(1 for s in forward if s == PackageFulfilmentStatus.CANCELLED)
    rto = sum(1 for s in forward if s in RTO_AND_FAILURE_STATES)
    lost_dmg = sum(1 for s in forward if s in LOSS_DAMAGE_STATES)
    ndr_exc = sum(1 for s in forward if s in {PackageFulfilmentStatus.NDR, PackageFulfilmentStatus.EXCEPTION})
    total = len(forward)
    has_exc = (rto + lost_dmg + ndr_exc) > 0

    if cancelled == total:
        status = OrderLifecycleStatus.CANCELLED
    elif delivered == total:
        status = OrderLifecycleStatus.DELIVERED
    elif lost_dmg > 0:
        status = OrderLifecycleStatus.LOST_OR_DAMAGED
    elif rto > 0:
        status = OrderLifecycleStatus.DELIVERY_FAILED_OR_RTO
    elif cancelled > 0:
        status = OrderLifecycleStatus.PARTIALLY_CANCELLED if delivered == 0 else OrderLifecycleStatus.PARTIALLY_FULFILLED
    elif delivered > 0:
        status = OrderLifecycleStatus.PARTIALLY_FULFILLED
    else:
        shipped = {
            PackageFulfilmentStatus.PICKED_UP,
            PackageFulfilmentStatus.IN_TRANSIT,
            PackageFulfilmentStatus.OUT_FOR_DELIVERY,
            PackageFulfilmentStatus.NDR,
        }
        shipped_count = sum(1 for s in forward if s in shipped)
        if shipped_count == total:
            status = OrderLifecycleStatus.FULFILLED
        elif shipped_count > 0:
            status = OrderLifecycleStatus.PARTIALLY_FULFILLED
        else:
            status = OrderLifecycleStatus.CONFIRMED

    return SubOrderAggregation(
        status=status,
        total_forward_packages=total,
        delivered_count=delivered,
        cancelled_count=cancelled,
        rto_count=rto,
        lost_or_damaged_count=lost_dmg,
        exception_count=rto + lost_dmg + ndr_exc,
        has_exceptions=has_exc,
    )


def aggregate_suborder_status(package_statuses: Iterable[PackageFulfilmentStatus]) -> OrderLifecycleStatus:
    """Backward-compatible wrapper over summarize_suborder_packages for FORWARD packages."""
    return summarize_suborder_packages(("FORWARD", s) for s in package_statuses).status


@dataclass(frozen=True)
class InventoryReconciliationDecision:
    outcome: str  # APPLIED | STALE_IGNORED | UNCHANGED | CONFLICT_REVIEW
    quantity: Optional[int]
    observed_at: float
    reason: str


def reconcile_inventory_observation(
    *,
    current_quantity: Optional[int],
    last_observed_at: Optional[float],
    observed_quantity: int,
    observed_at: float,
    source_version: Optional[str] = None,
    last_source_version: Optional[str] = None,
    used_receipt_time_only: bool = False,
) -> InventoryReconciliationDecision:
    """Reconcile an inventory observation without stale overwrites (RV-01).

    Always returns the highest valid observation watermark in `observed_at`, even
    when quantity is UNCHANGED, so callers persist the advanced watermark.
    Versionless provider events relying solely on receipt time cannot overwrite
    an observation that carries a newer authoritative timestamp/version.
    """
    if type(observed_quantity) is not int or observed_quantity < 0:
        raise ValueError("Non-negative integer quantity required")
    if used_receipt_time_only and last_observed_at is not None and not source_version:
        return InventoryReconciliationDecision(
            outcome="CONFLICT_REVIEW",
            quantity=current_quantity,
            observed_at=last_observed_at,
            reason="Versionless receipt-time observation cannot supersede authoritative snapshot",
        )
    if last_observed_at is not None and observed_at < last_observed_at:
        return InventoryReconciliationDecision(
            outcome="STALE_IGNORED",
            quantity=current_quantity,
            observed_at=last_observed_at,
            reason="Observation timestamp older than authoritative snapshot",
        )
    if last_observed_at is not None and observed_at == last_observed_at:
        if current_quantity is not None and current_quantity != observed_quantity:
            return InventoryReconciliationDecision(
                outcome="CONFLICT_REVIEW",
                quantity=current_quantity,
                observed_at=last_observed_at,
                reason="Equal timestamp with conflicting stock observation",
            )
        if source_version and last_source_version and source_version != last_source_version and current_quantity != observed_quantity:
            return InventoryReconciliationDecision(
                outcome="CONFLICT_REVIEW",
                quantity=current_quantity,
                observed_at=last_observed_at,
                reason="Conflicting source versions at identical timestamp",
            )
        return InventoryReconciliationDecision(
            outcome="UNCHANGED",
            quantity=current_quantity,
            observed_at=last_observed_at,
            reason="Duplicate observation timestamp",
        )
    if current_quantity == observed_quantity:
        return InventoryReconciliationDecision(
            outcome="UNCHANGED",
            quantity=current_quantity,
            observed_at=observed_at,
            reason="Quantity matches authoritative stock; watermark advanced",
        )
    return InventoryReconciliationDecision(
        outcome="APPLIED",
        quantity=observed_quantity,
        observed_at=observed_at,
        reason="Newer absolute inventory snapshot committed",
    )


@dataclass(frozen=True)
class TrackingReconciliationDecision:
    outcome: str  # APPLIED | STALE_IGNORED | UNCHANGED | MANUAL_REVIEW | CONFLICT_REVIEW
    new_status: PackageFulfilmentStatus
    effective_source_ts: Optional[datetime]
    requires_support_review: bool
    requires_finance_review: bool
    refund_triggered: bool  # Always False; logistics webhooks never trigger refunds directly
    reason: str


def reconcile_shiprocket_tracking(
    *,
    current_status: PackageFulfilmentStatus,
    last_source_ts: Optional[datetime],
    normalized_status: str,
    source_timestamp_raw: Optional[str],
    direction: str = "FORWARD",
) -> TrackingReconciliationDecision:
    """Reconcile a Shiprocket tracking observation using directional matrices (RV-02, RV-10).

    Never regresses RTO/terminal states, handles missing/equal/older timestamps,
    and never triggers direct financial refunds or wallet adjustments.
    """
    mapped = SHIPROCKET_STATUS_MAP.get(normalized_status)
    incoming_ts = parse_timestamp(source_timestamp_raw)
    if mapped is None:
        return TrackingReconciliationDecision(
            outcome="MANUAL_REVIEW",
            new_status=current_status,
            effective_source_ts=last_source_ts,
            requires_support_review=True,
            requires_finance_review=False,
            refund_triggered=False,
            reason="Unknown provider tracking status: " + str(normalized_status),
        )

    if last_source_ts is not None and incoming_ts is not None and incoming_ts < last_source_ts:
        return TrackingReconciliationDecision(
            outcome="STALE_IGNORED",
            new_status=current_status,
            effective_source_ts=last_source_ts,
            requires_support_review=False,
            requires_finance_review=False,
            refund_triggered=False,
            reason="Out-of-order tracking event older than current watermark",
        )

    if last_source_ts is not None and incoming_ts is not None and incoming_ts == last_source_ts:
        if mapped != current_status:
            return TrackingReconciliationDecision(
                outcome="CONFLICT_REVIEW",
                new_status=current_status,
                effective_source_ts=last_source_ts,
                requires_support_review=True,
                requires_finance_review=False,
                refund_triggered=False,
                reason="Same-timestamp conflicting tracking status",
            )
        return TrackingReconciliationDecision(
            outcome="UNCHANGED",
            new_status=current_status,
            effective_source_ts=last_source_ts,
            requires_support_review=False,
            requires_finance_review=False,
            refund_triggered=False,
            reason="Duplicate tracking event at identical timestamp",
        )

    if current_status == mapped:
        advanced_ts = incoming_ts if (incoming_ts and (last_source_ts is None or incoming_ts > last_source_ts)) else last_source_ts
        return TrackingReconciliationDecision(
            outcome="UNCHANGED",
            new_status=current_status,
            effective_source_ts=advanced_ts,
            requires_support_review=False,
            requires_finance_review=False,
            refund_triggered=False,
            reason="Duplicate tracking state; watermark preserved",
        )

    if current_status in TERMINAL_PACKAGE_STATES:
        return TrackingReconciliationDecision(
            outcome="MANUAL_REVIEW",
            new_status=current_status,
            effective_source_ts=last_source_ts,
            requires_support_review=True,
            requires_finance_review=mapped in {
                PackageFulfilmentStatus.LOST,
                PackageFulfilmentStatus.DAMAGED,
                PackageFulfilmentStatus.RTO_DELIVERED,
            },
            refund_triggered=False,
            reason="Post-terminal tracking event requires manual reconciliation",
        )

    matrix = ALLOWED_REVERSE_TRANSITIONS if direction == "REVERSE" else ALLOWED_FORWARD_TRANSITIONS
    allowed_next = matrix.get(current_status, frozenset())

    if mapped not in allowed_next:
        # Check whether this is a stale forward rank regression or an invalid cross-lane jump (e.g. RTO -> IN_TRANSIT)
        if (
            current_status in _FORWARD_RANK
            and mapped in _FORWARD_RANK
            and _FORWARD_RANK[mapped] < _FORWARD_RANK[current_status]
        ) or (current_status in RTO_AND_FAILURE_STATES and mapped in _FORWARD_RANK):
            return TrackingReconciliationDecision(
                outcome="STALE_IGNORED",
                new_status=current_status,
                effective_source_ts=last_source_ts,
                requires_support_review=False,
                requires_finance_review=False,
                refund_triggered=False,
                reason="Invalid directional regression (" + current_status.value + " -> " + mapped.value + ") ignored",
            )
        return TrackingReconciliationDecision(
            outcome="MANUAL_REVIEW",
            new_status=current_status,
            effective_source_ts=last_source_ts,
            requires_support_review=True,
            requires_finance_review=False,
            refund_triggered=False,
            reason="Unsupported state transition (" + current_status.value + " -> " + mapped.value + ")",
        )

    needs_support = mapped in {
        PackageFulfilmentStatus.NDR,
        PackageFulfilmentStatus.RTO_INITIATED,
        PackageFulfilmentStatus.RTO_IN_TRANSIT,
        PackageFulfilmentStatus.RTO_DELIVERED,
        PackageFulfilmentStatus.LOST,
        PackageFulfilmentStatus.DAMAGED,
        PackageFulfilmentStatus.EXCEPTION,
    }
    needs_finance = mapped in {
        PackageFulfilmentStatus.RTO_DELIVERED,
        PackageFulfilmentStatus.LOST,
        PackageFulfilmentStatus.DAMAGED,
    }
    next_ts = incoming_ts if (incoming_ts and (last_source_ts is None or incoming_ts > last_source_ts)) else last_source_ts
    return TrackingReconciliationDecision(
        outcome="APPLIED",
        new_status=mapped,
        effective_source_ts=next_ts,
        requires_support_review=needs_support,
        requires_finance_review=needs_finance,
        refund_triggered=False,
        reason="Package status updated from tracking observation",
    )


def evaluate_uncertain_write(evidence_result: dict) -> Tuple[str, bool]:
    """Evaluate ShiprocketClient.find_order_evidence output safely.

    Returns (resolution_action, retry_authorized). Never authorizes blind retries.
    """
    status = evidence_result.get("status")
    if status == "MATCH_FOUND" and len(evidence_result.get("matches", [])) == 1:
        return ("BIND_EXISTING_EXTERNAL_ORDER", False)
    if status == "NO_MATCH_OBSERVED":
        return ("MANUAL_REVIEW_REQUIRED_NO_AUTO_RETRY", False)
    return ("MANUAL_REVIEW_REQUIRED", False)
