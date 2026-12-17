"""Canonical backend capability registry, state normalization, money conversion, and RBAC mapping (Python 3.9)."""
from dataclasses import dataclass, field
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
from enum import Enum
from typing import Any, Dict, FrozenSet, List, Mapping, Optional, Sequence, Set, Tuple

from customer_support.domain.enums import DomainCategory, SupportRole
from customer_support.domain.errors import ValidationError


class CanonicalAvailabilityState(str, Enum):
    AVAILABLE = "AVAILABLE"
    MANUAL_REVIEW_ONLY = "MANUAL_REVIEW_ONLY"
    TEMPORARILY_UNAVAILABLE = "TEMPORARILY_UNAVAILABLE"
    UNSUPPORTED = "UNSUPPORTED"
    NOT_CONFIGURED = "NOT_CONFIGURED"


class CanonicalDependencyClassification(str, Enum):
    DIRECT_REUSE = "DIRECT_REUSE"
    ADAPTER_REQUIRED = "ADAPTER_REQUIRED"
    PARTIALLY_AVAILABLE = "PARTIALLY_AVAILABLE"
    MISSING = "MISSING"
    SUPPORT_OWNED = "SUPPORT_OWNED"
    EXTERNAL_DEPENDENCY = "EXTERNAL_DEPENDENCY"
    DEFERRED = "DEFERRED"
    VERIFIED_IN_ISOLATION = "VERIFIED_IN_ISOLATION"
    PRODUCTION_INTEGRATION_PENDING = "PRODUCTION_INTEGRATION_PENDING"


def paise_to_rupees_str(amount_paise: int) -> str:
    """Convert canonical integer paise (INR minor units) to deterministic 2-decimal rupee string without float."""
    if isinstance(amount_paise, bool) or not isinstance(amount_paise, int):
        raise ValidationError("amount_paise must be an integer")
    dec = (Decimal(amount_paise) / Decimal(100)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    return format(dec, "f")


def rupees_str_to_paise(amount_rupees: str) -> int:
    """Convert a decimal INR string to canonical integer paise without floating-point rounding drift."""
    raw = (amount_rupees or "").strip()
    if not raw:
        raise ValidationError("Monetary amount string is required")
    try:
        dec = Decimal(raw)
    except InvalidOperation as exc:
        raise ValidationError(f"Invalid INR amount '{raw}'") from exc
    if dec.is_nan() or dec.is_infinite():
        raise ValidationError("Non-finite monetary amount is prohibited")
    scaled = dec * Decimal(100)
    if scaled != scaled.to_integral_value():
        raise ValidationError(f"INR amount '{raw}' cannot have sub-paise precision")
    return int(scaled)


CANONICAL_ORDER_STATUS_MAP: Mapping[str, str] = {
    "PAID": "PAID",
    "PACKED": "PACKED",
    "SHIPPED": "SHIPPED",
    "DELIVERED": "DELIVERED",
    "CANCELLED": "CANCELLED",
}

CANONICAL_SHIPMENT_STATUS_MAP: Mapping[str, str] = {
    "PAID": "PENDING_PACKING",
    "PACKED": "PACKED",
    "SHIPPED": "SHIPPED",
    "DELIVERED": "DELIVERED",
    "CANCELLED": "CANCELLED",
}

CANONICAL_RETURN_STATUS_MAP: Mapping[str, str] = {
    "REQUESTED": "REQUESTED",
    "APPROVED": "APPROVED",
    "REJECTED": "REJECTED",
    "RECEIVED": "RECEIVED",
    "REFUNDED": "REFUNDED",
}

CANONICAL_REFUND_STATUS_MAP: Mapping[str, str] = {
    "PENDING": "SUBMITTED",
    "PROCESSED": "REFUND_COMPLETED",
    "FAILED": "FAILED",
    "NOT_APPLICABLE": "NOT_APPLICABLE",
}


def normalize_canonical_status(raw_status: Optional[str], mapping: Mapping[str, str]) -> str:
    """Preserve explicit UNKNOWN for any unmapped canonical state instead of inventing one."""
    key = (raw_status or "").strip().upper()
    if not key:
        return "UNKNOWN"
    return mapping.get(key, "UNKNOWN")


# Canonical roles in public.user_roles are strictly coarse: user, expert, admin, moderator.
# None auto-maps to FINANCE_ADMIN or SUPER_ADMIN without explicit SupportRole Registry grant.
CANONICAL_ROLE_DEFAULT_CAPABILITIES: Mapping[str, FrozenSet[SupportRole]] = {
    "user": frozenset({SupportRole.CUSTOMER}),
    "expert": frozenset({SupportRole.CUSTOMER}),
    "moderator": frozenset(),
    "admin": frozenset(),
}


@dataclass(frozen=True)
class CanonicalCapabilityEntry:
    capability_id: str
    canonical_source: str
    supported_operation: str
    required_entity: str
    is_read_only: bool
    required_permission: str
    availability: CanonicalAvailabilityState
    provider_limitations: str
    missing_dependency: Optional[str]
    requires_confirmation: bool
    requires_approval: bool
    applicable_policy: str
    retry_reconciliation_behavior: str
    domain: DomainCategory = DomainCategory.GENERAL
    quick_action_label: Optional[str] = None
    manual_fallback_handler: Optional[str] = None


class CanonicalCapabilityRegistry:
    """Authoritative backend-driven capability registry; provider profiles cannot override MISSING/UNSUPPORTED."""

    def __init__(self, entries: Sequence[CanonicalCapabilityEntry]) -> None:
        self._entries: Dict[str, CanonicalCapabilityEntry] = {e.capability_id: e for e in entries}

    def get(self, capability_id: str) -> Optional[CanonicalCapabilityEntry]:
        return self._entries.get(capability_id)

    def list_all(self) -> List[CanonicalCapabilityEntry]:
        return [self._entries[k] for k in sorted(self._entries)]

    def evaluate_for_context(
        self,
        capability_id: str,
        *,
        provider_claims_supported: bool = True,
        entity_present: bool = True,
        entity_state_eligible: bool = True,
        actor_has_permission: bool = True,
        provider_outage: bool = False,
    ) -> Tuple[CanonicalAvailabilityState, Optional[str]]:
        entry = self._entries.get(capability_id)
        if entry is None:
            return CanonicalAvailabilityState.UNSUPPORTED, f"Capability '{capability_id}' not registered"
        if entry.availability in {
            CanonicalAvailabilityState.UNSUPPORTED,
            CanonicalAvailabilityState.NOT_CONFIGURED,
            CanonicalAvailabilityState.MANUAL_REVIEW_ONLY,
        }:
            # Provider config alone can never unlock a capability unsupported by canonical backend.
            return entry.availability, entry.missing_dependency or entry.provider_limitations
        if not actor_has_permission:
            return CanonicalAvailabilityState.UNSUPPORTED, f"Missing permission: {entry.required_permission}"
        if provider_outage:
            return CanonicalAvailabilityState.TEMPORARILY_UNAVAILABLE, "Canonical dependency temporarily unavailable"
        if not provider_claims_supported:
            return CanonicalAvailabilityState.MANUAL_REVIEW_ONLY, "Provider profile restricts automated execution"
        if not entity_present or not entity_state_eligible:
            return CanonicalAvailabilityState.UNSUPPORTED, "Entity absent or ineligible in current state"
        return CanonicalAvailabilityState.AVAILABLE, None

    def to_matrix_dict(self) -> Dict[str, Any]:
        return {
            "capabilities": [
                {
                    "capability_id": e.capability_id,
                    "canonical_source": e.canonical_source,
                    "supported_operation": e.supported_operation,
                    "required_entity": e.required_entity,
                    "classification": "READ_ONLY" if e.is_read_only else "CONSEQUENTIAL",
                    "required_permission": e.required_permission,
                    "current_availability": e.availability.value,
                    "provider_limitations": e.provider_limitations,
                    "missing_dependency": e.missing_dependency,
                    "requires_confirmation": e.requires_confirmation,
                    "requires_approval": e.requires_approval,
                    "applicable_policy": e.applicable_policy,
                    "retry_reconciliation_behavior": e.retry_reconciliation_behavior,
                    "domain": e.domain.value,
                    "quick_action_label": e.quick_action_label,
                    "manual_fallback_handler": e.manual_fallback_handler,
                }
                for e in self.list_all()
            ]
        }


DEFAULT_CAPABILITY_REGISTRY = CanonicalCapabilityRegistry(
    [
        CanonicalCapabilityEntry(
            capability_id="order.read_status",
            canonical_source="services/commerce_orders.py::get_user_order",
            supported_operation="Read customer order & line summary",
            required_entity="ORDER",
            is_read_only=True,
            required_permission="CUSTOMER_OWNER_OR_AGENT",
            availability=CanonicalAvailabilityState.AVAILABLE,
            provider_limitations="Direct customer orders supported; admin lookup needs support-scoped wrapper",
            missing_dependency=None,
            requires_confirmation=False,
            requires_approval=False,
            applicable_policy="INT-01",
            retry_reconciliation_behavior="Idempotent GET retry",
            domain=DomainCategory.COMMERCE,
            quick_action_label="Check order status",
        ),
        CanonicalCapabilityEntry(
            capability_id="shipment.track_basic",
            canonical_source="public.commerce_shipments",
            supported_operation="Read normalized shipment status + optional courier/AWB/tracking_url if populated",
            required_entity="SHIPMENT",
            is_read_only=True,
            required_permission="CUSTOMER_OWNER_OR_AGENT",
            availability=CanonicalAvailabilityState.AVAILABLE,
            provider_limitations="Supports PAID/PACKED/SHIPPED/DELIVERED/CANCELLED; lacks 3PL webhooks, EDD, ADD, and POD",
            missing_dependency="GAP-02 (EDD/ADD/POD/3PL webhook milestones)",
            requires_confirmation=False,
            requires_approval=False,
            applicable_policy="STA-03",
            retry_reconciliation_behavior="Read-only live query",
            domain=DomainCategory.DELIVERY,
            quick_action_label="Track my order",
        ),
        CanonicalCapabilityEntry(
            capability_id="shipment.track_courier_live",
            canonical_source="None (lacks 3PL webhook/EDD/POD fields)",
            supported_operation="Live courier scans, delivery estimates, and proof of delivery",
            required_entity="SHIPMENT",
            is_read_only=True,
            required_permission="CUSTOMER_OWNER_OR_AGENT",
            availability=CanonicalAvailabilityState.MANUAL_REVIEW_ONLY,
            provider_limitations="Missing 3PL tracking events, EDD, ADD, POD",
            missing_dependency="GAP-02",
            requires_confirmation=False,
            requires_approval=False,
            applicable_policy="STA-03",
            retry_reconciliation_behavior="Manual review / partner inquiry",
            domain=DomainCategory.DELIVERY,
            manual_fallback_handler="handoff.create_ticket",
        ),
        CanonicalCapabilityEntry(
            capability_id="order.cancel_eligibility_check",
            canonical_source="repositories/commerce_orders.py::cancel_order_customer",
            supported_operation="Evaluate full-order PAID/PACKED pre-ship cancellation eligibility",
            required_entity="ORDER",
            is_read_only=True,
            required_permission="CUSTOMER_OWNER_OR_AGENT",
            availability=CanonicalAvailabilityState.AVAILABLE,
            provider_limitations="Full order only; disallowed if any seller shipment is SHIPPED/DELIVERED",
            missing_dependency=None,
            requires_confirmation=False,
            requires_approval=False,
            applicable_policy="ACT-01",
            retry_reconciliation_behavior="Revalidated before commit via FOR UPDATE",
            domain=DomainCategory.CANCELLATION,
            quick_action_label="Check cancellation eligibility",
        ),
        CanonicalCapabilityEntry(
            capability_id="order.cancel_full",
            canonical_source="services/commerce_orders.py::cancel_order_customer",
            supported_operation="Request full-order cancellation via verified checkout/order rules",
            required_entity="ORDER",
            is_read_only=False,
            required_permission="CUSTOMER_OWNER_OR_RESOLUTION_ADMIN",
            availability=CanonicalAvailabilityState.AVAILABLE,
            provider_limitations="Entire order only when unshipped; triggers Razorpay full refund via canonical two-phase flow",
            missing_dependency=None,
            requires_confirmation=True,
            requires_approval=True,
            applicable_policy="ACT-01/ACT-02",
            retry_reconciliation_behavior="UniqueViolation + PENDING->PROCESSED/FAILED reconciliation",
            domain=DomainCategory.CANCELLATION,
            quick_action_label="Request cancellation",
        ),
        CanonicalCapabilityEntry(
            capability_id="order.cancel_partial",
            canonical_source="None (partial cancellation unimplemented in commerce_orders.py)",
            supported_operation="Cancel subset of items/quantities in a single order",
            required_entity="ORDER_LINE",
            is_read_only=False,
            required_permission="OPERATIONS_ADMIN",
            availability=CanonicalAvailabilityState.MANUAL_REVIEW_ONLY,
            provider_limitations="Canonical backend supports whole-order cancellation or post-delivery item return only",
            missing_dependency="GAP-06 / partial-cancellation service",
            requires_confirmation=True,
            requires_approval=True,
            applicable_policy="ACT-01",
            retry_reconciliation_behavior="Route to complaint/manual operations review",
            domain=DomainCategory.CANCELLATION,
            quick_action_label="Request partial cancellation review",
            manual_fallback_handler="ticket.create_complaint",
        ),
        CanonicalCapabilityEntry(
            capability_id="order.return_create",
            canonical_source="services/commerce_orders.py::create_order_return_customer",
            supported_operation="Submit item-level return request after delivery",
            required_entity="ORDER_LINE",
            is_read_only=False,
            required_permission="CUSTOMER_OWNER_OR_AGENT",
            availability=CanonicalAvailabilityState.AVAILABLE,
            provider_limitations="Delivered items within return window",
            missing_dependency=None,
            requires_confirmation=True,
            requires_approval=True,
            applicable_policy="ACT-01",
            retry_reconciliation_behavior="Idempotent key commerce:return:refund:{return_id} on refund",
            domain=DomainCategory.COMMERCE,
            quick_action_label="Request return",
        ),
        CanonicalCapabilityEntry(
            capability_id="order.replacement_create",
            canonical_source="None (replacement flow unimplemented in commerce_orders.py)",
            supported_operation="Automated replacement shipment creation",
            required_entity="ORDER_LINE",
            is_read_only=False,
            required_permission="OPERATIONS_ADMIN",
            availability=CanonicalAvailabilityState.MANUAL_REVIEW_ONLY,
            provider_limitations="No canonical replacement order flow exists",
            missing_dependency="Canonical replacement service",
            requires_confirmation=True,
            requires_approval=True,
            applicable_policy="ACT-01",
            retry_reconciliation_behavior="Create support complaint for manual replacement/refund review",
            domain=DomainCategory.COMMERCE,
            quick_action_label="Request replacement review",
            manual_fallback_handler="ticket.create_complaint",
        ),
        CanonicalCapabilityEntry(
            capability_id="refund.read_status",
            canonical_source="services/commerce_orders.py::get_user_order_refund",
            supported_operation="Read canonical refund status (PENDING/PROCESSED/FAILED/NOT_APPLICABLE)",
            required_entity="PAYMENT",
            is_read_only=True,
            required_permission="CUSTOMER_OWNER_OR_AGENT",
            availability=CanonicalAvailabilityState.AVAILABLE,
            provider_limitations="Read-only lookup; Razorpay is sole refund authority",
            missing_dependency=None,
            requires_confirmation=False,
            requires_approval=False,
            applicable_policy="STA-03",
            retry_reconciliation_behavior="Read-only canonical lookup",
            domain=DomainCategory.REFUNDS,
            quick_action_label="Check refund status",
        ),
        CanonicalCapabilityEntry(
            capability_id="refund.adhoc_partial_execute",
            canonical_source="None (GAP-03: no standalone ad-hoc partial refund outside returns)",
            supported_operation="Execute arbitrary standalone paise partial refund outside commerce_order_returns",
            required_entity="PAYMENT",
            is_read_only=False,
            required_permission="FINANCE_ADMIN",
            availability=CanonicalAvailabilityState.MANUAL_REVIEW_ONLY,
            provider_limitations="Razorpay HTTP client lacks X-Razorpay-Idempotency; canonical repo only refunds whole cancels or item returns",
            missing_dependency="GAP-03 (canonical standalone partial refund + maker-checker API)",
            requires_confirmation=True,
            requires_approval=True,
            applicable_policy="ACT-02/ACT-03",
            retry_reconciliation_behavior="Pending maker-checker proposal / manual Finance execution",
            domain=DomainCategory.REFUNDS,
            quick_action_label="Report refund issue",
            manual_fallback_handler="ticket.create_complaint",
        ),
        CanonicalCapabilityEntry(
            capability_id="payment.read_and_recover",
            canonical_source="services/commerce_orders.py::recover_checkout_payment",
            supported_operation="Check checkout payment capture / debited-without-order state",
            required_entity="PAYMENT",
            is_read_only=True,
            required_permission="CUSTOMER_OWNER_OR_FINANCE",
            availability=CanonicalAvailabilityState.AVAILABLE,
            provider_limitations="Reconciles checkout_id -> Razorpay payment",
            missing_dependency=None,
            requires_confirmation=False,
            requires_approval=False,
            applicable_policy="ACT-01",
            retry_reconciliation_behavior="Webhook/checkout recovery idempotent",
            domain=DomainCategory.PAYMENTS,
            quick_action_label="Check payment status",
        ),
        CanonicalCapabilityEntry(
            capability_id="wallet.read_history",
            canonical_source="services/wallet_service.py::get_wallet_balance & list_wallet_transactions",
            supported_operation="Read integer Silver/Gold wallet balance, coin transactions & conversion config",
            required_entity="WALLET",
            is_read_only=True,
            required_permission="CUSTOMER_OWNER_OR_AGENT",
            availability=CanonicalAvailabilityState.AVAILABLE,
            provider_limitations="Read-only; Gold/Silver split read via get_active_currency_config",
            missing_dependency=None,
            requires_confirmation=False,
            requires_approval=False,
            applicable_policy="ACT-04",
            retry_reconciliation_behavior="REPEATABLE READ reconciliation",
            domain=DomainCategory.REWARDS,
            quick_action_label="Check wallet & coins",
        ),
        CanonicalCapabilityEntry(
            capability_id="wallet.credit_adjustment",
            canonical_source="services/wallet_service.py::credit_wallet (internal service only; no support admin API)",
            supported_operation="Goodwill or missed-reward wallet credit adjustment",
            required_entity="WALLET",
            is_read_only=False,
            required_permission="FINANCE_ADMIN",
            availability=CanonicalAvailabilityState.MANUAL_REVIEW_ONLY,
            provider_limitations="Requires canonical support-approved idempotent credit/reversal HTTP/service wrapper",
            missing_dependency="DEP-08_CANONICAL (support-approved wallet credit wrapper)",
            requires_confirmation=True,
            requires_approval=True,
            applicable_policy="ACT-02/ACT-04",
            retry_reconciliation_behavior="Idempotency-key deduplicated inside coin_transactions",
            domain=DomainCategory.WALLET,
            quick_action_label="Report missing coins",
            manual_fallback_handler="ticket.create_complaint",
        ),
        CanonicalCapabilityEntry(
            capability_id="challenge.read_progress",
            canonical_source="routers/challenges.py + services/universal_challenge_engine.py",
            supported_operation="Read challenge enrollment, daily progress & reward claim status",
            required_entity="CHALLENGE",
            is_read_only=True,
            required_permission="CUSTOMER_OWNER_OR_AGENT",
            availability=CanonicalAvailabilityState.AVAILABLE,
            provider_limitations="Read-only; does not recalculate progress",
            missing_dependency=None,
            requires_confirmation=False,
            requires_approval=False,
            applicable_policy="INT-01",
            retry_reconciliation_behavior="Read-only",
            domain=DomainCategory.CHALLENGES,
            quick_action_label="Check challenge progress",
        ),
        CanonicalCapabilityEntry(
            capability_id="activity.read_sync_status",
            canonical_source="routers/activity.py, running.py, nutrition.py, workouts.py",
            supported_operation="Read step sync (Health Connect/HealthKit), running, nutrition/meal, workout progress",
            required_entity="ACTIVITY_SYNC",
            is_read_only=True,
            required_permission="CUSTOMER_OWNER_OR_AGENT",
            availability=CanonicalAvailabilityState.AVAILABLE,
            provider_limitations="Steps/Running/Nutrition/Workouts implemented; dedicated Water/Sleep/Meditation trackers not standalone",
            missing_dependency=None,
            requires_confirmation=False,
            requires_approval=False,
            applicable_policy="INT-01",
            retry_reconciliation_behavior="Read-only snapshot; never mutates user activity logs",
            domain=DomainCategory.CHALLENGES,
            quick_action_label="Check activity sync",
        ),
        CanonicalCapabilityEntry(
            capability_id="diagnostics.read_booking",
            canonical_source="None (GAP-04: diagnostics module 0% implemented)",
            supported_operation="Automated diagnostic booking or lab report status check",
            required_entity="DIAGNOSTIC_BOOKING",
            is_read_only=True,
            required_permission="COMPLIANCE_OFFICER",
            availability=CanonicalAvailabilityState.NOT_CONFIGURED,
            provider_limitations="No diagnostics module in canonical backend",
            missing_dependency="GAP-04",
            requires_confirmation=False,
            requires_approval=False,
            applicable_policy="SEC-04",
            retry_reconciliation_behavior="Manual clinical support handoff only",
            domain=DomainCategory.DIAGNOSTICS,
            manual_fallback_handler="handoff.create_ticket",
        ),
        CanonicalCapabilityEntry(
            capability_id="device.read_registration",
            canonical_source="None (GAP-05: activity source enum only)",
            supported_operation="Smart device pairing, telemetry, or warranty lookup",
            required_entity="DEVICE",
            is_read_only=True,
            required_permission="CUSTOMER_OWNER_OR_AGENT",
            availability=CanonicalAvailabilityState.NOT_CONFIGURED,
            provider_limitations="HEALTH_CONNECT/APPLE_HEALTHKIT enums are activity sources, not hardware pairing",
            missing_dependency="GAP-05",
            requires_confirmation=False,
            requires_approval=False,
            applicable_policy="INT-01",
            retry_reconciliation_behavior="Manual technical support intake only",
            domain=DomainCategory.DEVICES,
            manual_fallback_handler="handoff.create_ticket",
        ),
        CanonicalCapabilityEntry(
            capability_id="commerce.catalog_search",
            canonical_source="routers/commerce_admin_catalog.py::list_public_catalog_products",
            supported_operation="Search published canonical marketplace catalog (read-only)",
            required_entity="NONE",
            is_read_only=True,
            required_permission="CUSTOMER_OR_PUBLIC_CATALOG",
            availability=CanonicalAvailabilityState.AVAILABLE,
            provider_limitations="Read-only canonical catalog search; never creates tickets or bypasses partner/publication visibility",
            missing_dependency=None,
            requires_confirmation=False,
            requires_approval=False,
            applicable_policy="INT-01",
            retry_reconciliation_behavior="Idempotent GET retry",
            domain=DomainCategory.COMMERCE,
            quick_action_label="Explore Products in Shop",
        ),
    ]
)


@dataclass(frozen=True)
class AdapterReadinessEntry:
    interface_name: str
    adapter_category: str
    implementation_class: str
    classification: CanonicalDependencyClassification
    production_ready: bool
    blocking_gap: Optional[str]


def build_integration_readiness_register() -> List[AdapterReadinessEntry]:
    """Return authoritative adapter readiness without claiming production readiness prematurely."""
    return [
        AdapterReadinessEntry("CustomerIdentityProvider", "CANONICAL_COMPATIBLE", "CanonicalCustomerIdentityAdapter", CanonicalDependencyClassification.DIRECT_REUSE, False, "Session-epoch table absent in canonical backend (Phase 5C composition)"),
        AdapterReadinessEntry("ActorAuthorizationProvider", "CANONICAL_COMPATIBLE", "CanonicalActorAuthorizationAdapter", CanonicalDependencyClassification.ADAPTER_REQUIRED, False, "GAP-01: Canonical backend needs granular support roles & partner-agent RBAC"),
        AdapterReadinessEntry("OrderContextProvider", "CANONICAL_COMPATIBLE", "CanonicalOrderContextAdapter", CanonicalDependencyClassification.ADAPTER_REQUIRED, False, "Needs admin/support order_id lookup without user_id filter"),
        AdapterReadinessEntry("FulfilmentUnitResolver", "CANONICAL_COMPATIBLE", "CanonicalFulfilmentUnitAdapter", CanonicalDependencyClassification.ADAPTER_REQUIRED, False, "Seller shipment split supported; lacks 3PL warehouse metadata"),
        AdapterReadinessEntry("HistoricalRoutingBridge", "CANONICAL_COMPATIBLE", "CanonicalHistoricalRoutingAdapter", CanonicalDependencyClassification.PARTIALLY_AVAILABLE, False, "Order items pin seller_id/price; lacks external provider routing config snapshot"),
        AdapterReadinessEntry("ShipmentTrackingBridge", "CANONICAL_COMPATIBLE", "CanonicalShipmentTrackingAdapter", CanonicalDependencyClassification.PARTIALLY_AVAILABLE, False, "GAP-02: Missing EDD/ADD/POD & 3PL webhook status milestones"),
        AdapterReadinessEntry("PaymentFinancialBridge", "CANONICAL_COMPATIBLE", "CanonicalPaymentFinancialAdapter", CanonicalDependencyClassification.ADAPTER_REQUIRED, False, "GAP-03: No standalone ad-hoc partial refund API; Razorpay HTTP lacks idempotency header"),
        AdapterReadinessEntry("CommerceActionBridge", "CANONICAL_COMPATIBLE", "CanonicalCommerceActionAdapter", CanonicalDependencyClassification.PARTIALLY_AVAILABLE, False, "Missing partial cancellation & replacement workflows"),
        AdapterReadinessEntry("SupportApprovalBridge", "SUPPORT_OWNED", "ResolutionService / ActionApproval", CanonicalDependencyClassification.MISSING, False, "GAP-03: No canonical maker-checker approval workflow in main backend"),
        AdapterReadinessEntry("RewardsWalletBridge", "CANONICAL_COMPATIBLE", "CanonicalRewardsWalletAdapter", CanonicalDependencyClassification.ADAPTER_REQUIRED, False, "Read-only ready; needs support-approved credit/reversal API wrapper"),
        AdapterReadinessEntry("DiagnosticsContextBridge", "FAIL_CLOSED_STUB", "CanonicalDiagnosticsContextAdapter", CanonicalDependencyClassification.MISSING, False, "GAP-04: Diagnostics booking/report domain not implemented"),
        AdapterReadinessEntry("DeviceContextBridge", "FAIL_CLOSED_STUB", "CanonicalDeviceContextAdapter", CanonicalDependencyClassification.MISSING, False, "GAP-05: Device registration/warranty not implemented"),
        AdapterReadinessEntry("EvidenceStorageProvider", "CANONICAL_COMPATIBLE", "CanonicalEvidenceStorageAdapter", CanonicalDependencyClassification.ADAPTER_REQUIRED, False, "GAP-09: Needs private support-evidence bucket & scanner webhook in 5C"),
        AdapterReadinessEntry("NotificationDeliveryProvider", "CANONICAL_COMPATIBLE", "CanonicalNotificationDeliveryAdapter", CanonicalDependencyClassification.ADAPTER_REQUIRED, False, "GAP-10: In-app/push reusable; email/WhatsApp workers missing"),
        AdapterReadinessEntry("PartnerRegistryProvider", "CANONICAL_COMPATIBLE", "CanonicalPartnerRegistryAdapter", CanonicalDependencyClassification.PARTIALLY_AVAILABLE, False, "commerce_sellers exists; lacks partner settlement & SLA contact config"),
        AdapterReadinessEntry("TechnicalIncidentBridge", "CANONICAL_COMPATIBLE", "ConnectorTechnicalIncidentBridge", CanonicalDependencyClassification.PARTIALLY_AVAILABLE, False, "Connector incidents/api_trail ready for Shopify; bug_reports partial in main backend"),
    ]
