"""Backend-owned capability routing and commercial policy snapshots; no change to the legacy Shopify router."""
import hashlib
import json
from dataclasses import dataclass, field
from typing import Dict, Iterable, List, Optional, Tuple


class RoutingError(ValueError):
    pass


class CheckoutAllocationError(RoutingError):
    def __init__(self, code: str, message: str):
        super().__init__(message)
        self.code = code


from .provider_contracts import (
    LOGISTICS_PROVIDERS,
    OMS_PROVIDERS,
    validate_connection_provider,
)

FULFILMENT_MODELS = frozenset(
    {"HEALTH_TRIBE_LOGISTICS", "BRAND_MANAGED_LOGISTICS", "THIRD_PARTY_LOGISTICS"}
)
COMMISSION_BASES = frozenset({"ACTIVE_SELLING_PRICE_AFTER_DISCOUNT", "MRP", "BASE_PRICE"})
TAX_ALLOCATIONS = frozenset({"GST_INCLUSIVE_SELLER", "GST_EXCLUSIVE_PLATFORM"})
DISCOUNT_ALLOCATIONS = frozenset({"BRAND_FUNDED", "HEALTH_TRIBE_FUNDED", "SHARED"})
PAYERS = frozenset({"CUSTOMER", "BRAND", "HEALTH_TRIBE", "SPLIT"})


@dataclass(frozen=True)
class Connection:
    partner_id: str
    connection_id: str
    provider: str
    generation: int
    active: bool = True
    account_id: Optional[str] = None
    shared_account: bool = False

    @property
    def effective_account_id(self) -> str:
        return self.account_id or self.connection_id


@dataclass(frozen=True)
class Route:
    partner_id: str
    facility_id: str
    sku_id: str
    catalogue: Connection
    inventory: Connection
    orders: Connection
    shipping: Optional[Connection] = None
    fulfilment_model: Optional[str] = None
    approved_courier_ids: Tuple[int, ...] = ()

    def __post_init__(self):
        if not all((self.partner_id, self.facility_id, self.sku_id)):
            raise RoutingError("Canonical identities required")
        for c in (self.catalogue, self.inventory, self.orders, self.shipping):
            if c is None:
                continue
            if (
                c.partner_id != self.partner_id
                or not c.active
                or not c.connection_id
                or type(c.generation) is not int
                or c.generation < 1
            ):
                raise RoutingError("Inactive, stale or cross-partner connection")
        if any(c.provider not in OMS_PROVIDERS for c in (self.catalogue, self.inventory, self.orders)):
            raise RoutingError("Invalid commerce provider")
        if self.shipping and self.shipping.provider not in LOGISTICS_PROVIDERS:
            raise RoutingError("Unsupported shipping provider")
        if self.fulfilment_model is not None and self.fulfilment_model not in FULFILMENT_MODELS:
            raise RoutingError("Invalid fulfilment model")
        if self.fulfilment_model == "BRAND_MANAGED_LOGISTICS" and self.shipping is not None:
            raise RoutingError("Brand-managed logistics cannot bind a platform shipping connection")
        if any(type(cid) is not int or cid <= 0 for cid in self.approved_courier_ids):
            raise RoutingError("Invalid approved courier ID")

    @property
    def third_party_shipping(self):
        return self.shipping is not None

    def assert_current(self, current):
        """New dispatch only. Persist the immutable historic route with each order."""
        if self != current:
            raise RoutingError("Route configuration changed; reconcile before dispatch")


@dataclass(frozen=True)
class WarehouseRouteConfig:
    partner_id: str
    facility_id: str
    pickup_location: str
    pickup_pincode: str
    logistics_account_id: Optional[str] = None
    priority: int = 0
    active: bool = True
    cod_enabled: bool = False
    serviceable_pincodes: Optional[Tuple[str, ...]] = None


@dataclass(frozen=True)
class CartLineRequest:
    partner_id: str
    sku_id: str
    quantity: int
    preferred_facility_id: Optional[str] = None


@dataclass(frozen=True)
class PartnerSubOrderRoute:
    partner_id: str
    facility_id: str
    oms_connection: Connection
    shipping_connection: Optional[Connection]
    pickup_location: Optional[str]
    pickup_pincode: Optional[str]
    sku_routes: Tuple[Route, ...]
    lines: Tuple[CartLineRequest, ...] = field(default_factory=tuple)


def select_route(routes, partner_id, facility_id, sku_id):
    matches = [
        r for r in routes if (r.partner_id, r.facility_id, r.sku_id) == (partner_id, facility_id, sku_id)
    ]
    if len(matches) != 1:
        raise RoutingError("Exactly one authority per capability and inventory pool")
    return matches[0]


def select_authoritative_inventory_route(routes: Iterable[Route], partner_id: str, facility_id: str, sku_id: str) -> Route:
    route = select_route(routes, partner_id, facility_id, sku_id)
    if not route.inventory.active:
        raise RoutingError("Inventory authority inactive")
    return route


@dataclass(frozen=True)
class PartnerWarehousePolicy:
    partner_id: str
    split_across_warehouses: bool = False


@dataclass(frozen=True)
class CommercialPolicy:
    partner_id: str
    policy_version: int
    commission_basis: str
    commission_bps: int
    tax_allocation: str
    discount_allocation: str
    shipping_payer: str
    reverse_shipping_payer: str
    rto_charge_payer: str
    return_eligible: bool
    return_window_days: int
    free_shipping_threshold_paise: Optional[int]
    settlement_cycle_days: int
    approval_status: str = "APPROVED"
    approved_by: Optional[str] = None

    def __post_init__(self):
        if not self.partner_id or type(self.policy_version) is not int or self.policy_version < 1:
            raise RoutingError("Valid partner_id and policy_version required")
        if self.commission_basis not in COMMISSION_BASES or not (0 <= self.commission_bps <= 10000):
            raise RoutingError("Invalid commission basis or bps")
        if self.tax_allocation not in TAX_ALLOCATIONS or self.discount_allocation not in DISCOUNT_ALLOCATIONS:
            raise RoutingError("Invalid tax or discount allocation")
        if self.shipping_payer not in PAYERS or self.reverse_shipping_payer not in PAYERS or self.rto_charge_payer not in {"BRAND", "HEALTH_TRIBE"}:
            raise RoutingError("Invalid shipping or RTO payer")
        if self.return_window_days < 0 or not (1 <= self.settlement_cycle_days <= 90):
            raise RoutingError("Invalid return window or settlement cycle")
        if self.free_shipping_threshold_paise is not None and self.free_shipping_threshold_paise < 0:
            raise RoutingError("Invalid free shipping threshold")
        if self.approval_status not in {"DRAFT", "PENDING_APPROVAL", "APPROVED", "REJECTED"}:
            raise RoutingError("Invalid policy approval_status")


@dataclass(frozen=True)
class ProductCommercialOverride:
    partner_id: str
    sku_id: str
    override_version: int
    commission_bps: Optional[int] = None
    return_eligible: Optional[bool] = None
    return_window_days: Optional[int] = None
    shipping_payer: Optional[str] = None
    approval_status: str = "APPROVED"
    approved_by: Optional[str] = None


@dataclass(frozen=True)
class CommercialPolicySnapshot:
    order_id: str
    partner_id: str
    sku_id: str
    policy_version: int
    override_version: Optional[int]
    commission_basis: str
    commission_bps: int
    commission_base_paise: int
    commission_amount_paise: int
    tax_allocation: str
    discount_allocation: str
    shipping_payer: str
    reverse_shipping_payer: str
    rto_charge_payer: str
    return_eligible: bool
    return_window_days: int
    free_shipping_threshold_paise: Optional[int]
    settlement_cycle_days: int
    snapshot_hash: str
    order_item_id: Optional[str] = None
    quantity: int = 1


def snapshot_commercial_policy(
    *,
    order_id: str,
    sku_id: str,
    policy: CommercialPolicy,
    overrides: Iterable[ProductCommercialOverride] = (),
    mrp_paise: int,
    base_price_paise: int,
    active_selling_price_paise: int,
    order_item_id: Optional[str] = None,
    quantity: int = 1,
) -> CommercialPolicySnapshot:
    """Freeze approved partner/product commercial terms at order creation (RV-09, RV-22)."""
    if policy.approval_status != "APPROVED":
        raise RoutingError("Only APPROVED commercial policy can be snapshotted")
    if type(quantity) is not int or quantity <= 0:
        raise RoutingError("Positive integer quantity required for policy snapshot")
    matching = [o for o in overrides if o.partner_id == policy.partner_id and o.sku_id == sku_id]
    if len(matching) > 1:
        raise RoutingError("Ambiguous product commercial overrides")
    ov = matching[0] if matching else None
    if ov is not None and ov.approval_status != "APPROVED":
        raise RoutingError("Unapproved product commercial override cannot be snapshotted")
    commission_bps = ov.commission_bps if (ov and ov.commission_bps is not None) else policy.commission_bps
    return_eligible = ov.return_eligible if (ov and ov.return_eligible is not None) else policy.return_eligible
    return_window_days = ov.return_window_days if (ov and ov.return_window_days is not None) else policy.return_window_days
    shipping_payer = ov.shipping_payer if (ov and ov.shipping_payer is not None) else policy.shipping_payer
    if not (0 <= commission_bps <= 10000) or shipping_payer not in PAYERS or return_window_days < 0:
        raise RoutingError("Invalid resolved commercial override")

    if policy.commission_basis == "ACTIVE_SELLING_PRICE_AFTER_DISCOUNT":
        base_paise = active_selling_price_paise
    elif policy.commission_basis == "MRP":
        base_paise = mrp_paise
    else:
        base_paise = base_price_paise
    if base_paise < 0:
        raise RoutingError("Negative commission base")
    commission_amount = (base_paise * commission_bps + 5000) // 10000

    canonical = {
        "order_id": order_id,
        "partner_id": policy.partner_id,
        "sku_id": sku_id,
        "policy_version": policy.policy_version,
        "override_version": ov.override_version if ov else None,
        "commission_basis": policy.commission_basis,
        "commission_bps": commission_bps,
        "commission_base_paise": base_paise,
        "commission_amount_paise": commission_amount,
        "tax_allocation": policy.tax_allocation,
        "discount_allocation": policy.discount_allocation,
        "shipping_payer": shipping_payer,
        "reverse_shipping_payer": policy.reverse_shipping_payer,
        "rto_charge_payer": policy.rto_charge_payer,
        "return_eligible": return_eligible,
        "return_window_days": return_window_days,
        "free_shipping_threshold_paise": policy.free_shipping_threshold_paise,
        "settlement_cycle_days": policy.settlement_cycle_days,
    }
    hash_payload = dict(canonical)
    if order_item_id is not None:
        hash_payload["order_item_id"] = order_item_id
        hash_payload["quantity"] = quantity
    digest = hashlib.sha256(json.dumps(hash_payload, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
    return CommercialPolicySnapshot(**canonical, snapshot_hash=digest, order_item_id=order_item_id, quantity=quantity)


def allocate_multi_brand_cart(
    lines: Iterable[CartLineRequest],
    routes: Iterable[Route],
    warehouses: Iterable[WarehouseRouteConfig],
    destination_pincode: Optional[str] = None,
    *,
    partner_policies: Optional[Dict[str, PartnerWarehousePolicy]] = None,
    available_stock: Optional[Dict[Tuple[str, str, str], int]] = None,
) -> List[PartnerSubOrderRoute]:
    """Group multi-brand checkout items into partner sub-orders with single OMS and warehouse authority.

    Supports configurable warehouse splitting (RV-08) and ATP stock checks, or rejects
    before payment with an actionable CheckoutAllocationError.
    """
    line_list = list(lines)
    if not line_list:
        raise RoutingError("Cart lines required")

    route_list = list(routes)
    wh_index: Dict[Tuple[str, str], WarehouseRouteConfig] = {}
    for wh in warehouses:
        if not wh.active:
            continue
        key = (wh.partner_id, wh.facility_id)
        if key in wh_index:
            raise RoutingError("Duplicate active warehouse configuration")
        wh_index[key] = wh

    by_partner: Dict[str, List[CartLineRequest]] = {}
    for item in line_list:
        if type(item.quantity) is not int or item.quantity <= 0:
            raise RoutingError("Positive integer quantity required")
        by_partner.setdefault(item.partner_id, []).append(item)

    policies = partner_policies or {}
    allocations: List[PartnerSubOrderRoute] = []
    for partner_id in sorted(by_partner):
        partner_lines = by_partner[partner_id]
        partner_whs = sorted(
            (wh for (pid, _), wh in wh_index.items() if pid == partner_id),
            key=lambda w: (w.priority, w.facility_id),
        )
        if not partner_whs:
            raise CheckoutAllocationError("NO_ACTIVE_WAREHOUSE", "No active warehouse for partner " + partner_id)

        allow_split = policies.get(partner_id, PartnerWarehousePolicy(partner_id)).split_across_warehouses

        def _wh_covers_line(wh: WarehouseRouteConfig, ln: CartLineRequest) -> Optional[Route]:
            if destination_pincode and wh.serviceable_pincodes is not None:
                if destination_pincode not in wh.serviceable_pincodes:
                    return None
            if ln.preferred_facility_id and ln.preferred_facility_id != wh.facility_id:
                return None
            try:
                rt = select_route(route_list, partner_id, wh.facility_id, ln.sku_id)
            except RoutingError:
                return None
            if rt.shipping and wh.logistics_account_id and rt.shipping.effective_account_id != wh.logistics_account_id:
                raise RoutingError("Warehouse logistics account mismatch")
            if available_stock is not None:
                atp = available_stock.get((partner_id, wh.facility_id, ln.sku_id), 0)
                if atp < ln.quantity:
                    return None
            return rt

        if not allow_split:
            chosen_wh: Optional[WarehouseRouteConfig] = None
            chosen_routes: List[Route] = []
            for wh in partner_whs:
                candidate_routes = []
                for ln in partner_lines:
                    rt = _wh_covers_line(wh, ln)
                    if rt is None:
                        candidate_routes = []
                        break
                    candidate_routes.append(rt)
                if not candidate_routes:
                    continue
                oms_set = {r.orders for r in candidate_routes}
                ship_set = {r.shipping for r in candidate_routes}
                if len(oms_set) != 1 or len(ship_set) != 1:
                    raise RoutingError("Mixed OMS or shipping authority within a single partner warehouse sub-order")
                chosen_wh = wh
                chosen_routes = candidate_routes
                break

            if chosen_wh is None:
                # Distinguish split-would-succeed vs unserviceable/out-of-stock for actionable error
                if all(any(_wh_covers_line(wh, ln) is not None for wh in partner_whs) for ln in partner_lines):
                    raise CheckoutAllocationError(
                        "SINGLE_WAREHOUSE_SPLIT_NOT_ALLOWED",
                        "Items require multiple warehouses, which is disabled for partner " + partner_id,
                    )
                if destination_pincode and not any(
                    wh.serviceable_pincodes is None or destination_pincode in wh.serviceable_pincodes
                    for wh in partner_whs
                ):
                    raise CheckoutAllocationError(
                        "NOT_SERVICEABLE",
                        "Destination pincode not serviceable for partner " + partner_id,
                    )
                raise CheckoutAllocationError(
                    "INSUFFICIENT_STOCK_OR_ROUTE",
                    "No single serviceable warehouse has sufficient stock and route authority for partner " + partner_id,
                )

            allocations.append(
                PartnerSubOrderRoute(
                    partner_id=partner_id,
                    facility_id=chosen_wh.facility_id,
                    oms_connection=chosen_routes[0].orders,
                    shipping_connection=chosen_routes[0].shipping,
                    pickup_location=chosen_wh.pickup_location,
                    pickup_pincode=chosen_wh.pickup_pincode,
                    sku_routes=tuple(chosen_routes),
                    lines=tuple(partner_lines),
                )
            )
            continue

        # Multi-warehouse split enabled: group partner lines by highest-priority covering facility
        grouped: Dict[str, Tuple[WarehouseRouteConfig, List[Route], List[CartLineRequest]]] = {}
        remaining_stock = dict(available_stock) if available_stock is not None else None
        for ln in partner_lines:
            matched: Optional[Tuple[WarehouseRouteConfig, Route]] = None
            for wh in partner_whs:
                if destination_pincode and wh.serviceable_pincodes is not None and destination_pincode not in wh.serviceable_pincodes:
                    continue
                if ln.preferred_facility_id and ln.preferred_facility_id != wh.facility_id:
                    continue
                try:
                    rt = select_route(route_list, partner_id, wh.facility_id, ln.sku_id)
                except RoutingError:
                    continue
                if rt.shipping and wh.logistics_account_id and rt.shipping.effective_account_id != wh.logistics_account_id:
                    raise RoutingError("Warehouse logistics account mismatch")
                if remaining_stock is not None:
                    k = (partner_id, wh.facility_id, ln.sku_id)
                    if remaining_stock.get(k, 0) < ln.quantity:
                        continue
                    remaining_stock[k] = remaining_stock[k] - ln.quantity
                matched = (wh, rt)
                break
            if matched is None:
                raise CheckoutAllocationError(
                    "INSUFFICIENT_STOCK_OR_SERVICEABILITY",
                    "Unable to allocate SKU " + ln.sku_id + " across partner warehouses",
                )
            wh, rt = matched
            if wh.facility_id not in grouped:
                grouped[wh.facility_id] = (wh, [], [])
            grouped[wh.facility_id][1].append(rt)
            grouped[wh.facility_id][2].append(ln)

        for fid in sorted(grouped):
            wh, rts, lns = grouped[fid]
            if len({r.orders for r in rts}) != 1 or len({r.shipping for r in rts}) != 1:
                raise RoutingError("Mixed OMS or shipping authority within split warehouse group")
            allocations.append(
                PartnerSubOrderRoute(
                    partner_id=partner_id,
                    facility_id=wh.facility_id,
                    oms_connection=rts[0].orders,
                    shipping_connection=rts[0].shipping,
                    pickup_location=wh.pickup_location,
                    pickup_pincode=wh.pickup_pincode,
                    sku_routes=tuple(rts),
                    lines=tuple(lns),
                )
            )
    return allocations

