"""Phase 2A Domain & Commerce Middleware Models (Python 3.9)."""
from dataclasses import dataclass, field
from typing import Any, Dict, List, Optional, Tuple


@dataclass(frozen=True)
class OrderLineContext:
    line_id: str
    sku_id: str
    partner_id: str
    title: str
    quantity: int
    unit_price: str
    tax_amount: str
    currency: str
    refundable_quantity: int
    returnable_quantity: int
    fulfilment_status: str
    brand_id: Optional[str] = None
    brand_name: Optional[str] = None
    product_id: Optional[str] = None
    product_name: Optional[str] = None
    batch_number: Optional[str] = None
    fulfilment_provider: Optional[str] = None


@dataclass(frozen=True)
class CanonicalOrderContext:
    order_id: str
    order_reference: str
    customer_id: str
    currency: str
    total_paid: str
    total_refunded: str
    remaining_refundable: str
    placed_at: str
    lines: Tuple[OrderLineContext, ...] = ()


@dataclass(frozen=True)
class FulfilmentUnit:
    partner_id: str
    partner_order_id: str
    line_ids: Tuple[str, ...]
    connection_id: Optional[str] = None
    provider: Optional[str] = None
    store_id: Optional[str] = None
    historical_route_status: Optional[str] = None
    external_order_id: Optional[str] = None


@dataclass(frozen=True)
class ShipmentSummary:
    shipment_id: str
    partner_id: str
    status: str
    courier: Optional[str] = None
    awb: Optional[str] = None
    tracking_url: Optional[str] = None
    delivered_at: Optional[str] = None
    proof_of_delivery_ref: Optional[str] = None
    source: str = "PROJECTION"
    observed_at: str = ""
    stale: bool = False


@dataclass(frozen=True)
class ResolvedDomainContext:
    entity_type: str
    entity_id: str
    partner_id: Optional[str] = None
    display_label: str = ""
    status: str = ""
    snapshot: Dict[str, Any] = field(default_factory=dict)
    clinical_restricted: bool = False
    verified_ownership: bool = False


@dataclass(frozen=True)
class SelfServiceCheckResult:
    category_code: str
    safety_bypassed: bool
    self_service_eligible: bool
    advisory_message: str
    live_statuses: Tuple[Dict[str, Any], ...] = ()
    active_matching_tickets: Tuple[Dict[str, Any], ...] = ()
    unavailable_bridges: Tuple[str, ...] = ()


@dataclass(frozen=True)
class ConnectorTicketContext:
    ticket_id: str
    partner_scoped: bool
    partner_routes: Tuple[Dict[str, Any], ...] = ()
    shipments: Tuple[Dict[str, Any], ...] = ()
    domain_contexts: Tuple[Dict[str, Any], ...] = ()
    incidents: Tuple[Dict[str, Any], ...] = ()
    recoveries: Tuple[Dict[str, Any], ...] = ()
    correlated_transactions: Tuple[Dict[str, Any], ...] = ()
    unavailable_bridges: Tuple[str, ...] = ()
