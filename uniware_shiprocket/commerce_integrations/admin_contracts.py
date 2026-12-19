"""Admin backend contracts for unified OMS + Logistics operations.

Aligned with canonical commerce_integration_role_grants RBAC:
- Roles: CUSTOMER_CARE, OPERATIONS_ADMIN, FINANCE_ADMIN, TECHNICAL_ADMIN, SUPER_ADMIN
- Scopes: GLOBAL (all partners) or SELLER (restricted to principal.partner_ids)
- Never exposes raw provider credentials, tokens, or external label URLs.
- Logistics/admin actions never directly mutate customer wallets or trigger refunds.
"""
from dataclasses import dataclass
from typing import Any, FrozenSet, List, Literal, Optional, Protocol

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field, constr, field_validator, model_validator

from .provider_contracts import CONNECTION_PROVIDERS, ConnectionProvider


ALL_READ_ROLES = frozenset(
    {"CUSTOMER_CARE", "OPERATIONS_ADMIN", "FINANCE_ADMIN", "TECHNICAL_ADMIN", "SUPER_ADMIN"}
)
OPS_ROLES = frozenset({"OPERATIONS_ADMIN", "TECHNICAL_ADMIN", "SUPER_ADMIN"})
FINANCE_ROLES = frozenset({"FINANCE_ADMIN", "SUPER_ADMIN"})
TECH_ROLES = frozenset({"TECHNICAL_ADMIN", "SUPER_ADMIN"})

# HG-07: Explicit mapping between manual/report roles and canonical commerce_integration_role_grants roles
REPORT_ROLE_TO_CANONICAL_ROLE = {
    "OPS_OPERATOR": "OPERATIONS_ADMIN",
    "LOGISTICS_MANAGER": "OPERATIONS_ADMIN",
    "FINANCE_ADMIN": "FINANCE_ADMIN",
    "SUPPORT_LEAD": "CUSTOMER_CARE",
    "CUSTOMER_CARE": "CUSTOMER_CARE",
    "OPERATIONS_ADMIN": "OPERATIONS_ADMIN",
    "TECHNICAL_ADMIN": "TECHNICAL_ADMIN",
    "SUPER_ADMIN": "SUPER_ADMIN",
}

ALLOWED_SUBORDER_STATUSES = frozenset(
    {
        "CREATED",
        "PACKED",
        "LABEL_READY",
        "PICKUP_REQUESTED",
        "MANIFESTED",
        "IN_TRANSIT",
        "OUT_FOR_DELIVERY",
        "DELIVERED",
        "NDR_OPEN",
        "RTO_IN_TRANSIT",
        "RTO_DELIVERED",
        "CANCELLED",
        "LOST_OR_DAMAGED",
    }
)
ALLOWED_EXCEPTION_STATUSES = frozenset(
    {
        "PENDING",
        "PENDING_REVIEW",
        "UNCERTAIN",
        "UNMAPPED_AWB",
        "CONFLICT_REVIEW",
        "MANUAL_REVIEW",
        "ESCALATED_SUPPORT",
        "ESCALATED_FINANCE",
        "RESOLVED",
        "DISMISSED",
    }
)


def map_canonical_role(role: str) -> str:
    """Resolve doc/report role alias into canonical commerce_integration_role_grants role."""
    mapped = REPORT_ROLE_TO_CANONICAL_ROLE.get(role)
    if not mapped:
        raise ValueError(f"Unsupported role: {role!r}")
    return mapped


@dataclass(frozen=True)
class AdminPrincipal:
    actor_id: str
    role: str
    partner_ids: FrozenSet[str]
    grant_scope: str = "SELLER"  # GLOBAL or SELLER


class StrictAdminModel(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)


class ConnectionCapabilityBody(StrictAdminModel):
    provider: ConnectionProvider
    fulfilment_model: Optional[
        constr(pattern=r"^(HEALTH_TRIBE_LOGISTICS|BRAND_MANAGED_LOGISTICS|THIRD_PARTY_LOGISTICS)$")
    ] = None
    catalogue_enabled: Optional[bool] = None
    inventory_enabled: Optional[bool] = None
    orders_enabled: Optional[bool] = None
    shipping_enabled: Optional[bool] = None
    cod_enabled: Optional[bool] = None
    third_party_shipping: Optional[bool] = None
    split_across_warehouses: Optional[bool] = None
    expected_generation: Optional[int] = Field(default=None, ge=1)

    @model_validator(mode="after")
    def _validate_partial_or_full_update(self):
        mutable = {
            k: v
            for k, v in self.model_dump(exclude_none=True).items()
            if k not in {"provider", "expected_generation"}
        }
        if not mutable:
            raise ValueError("At least one capability field must be provided")
        return self


class WarehouseMappingBody(StrictAdminModel):
    facility_id: constr(min_length=1, max_length=100)
    external_warehouse_code: constr(min_length=1, max_length=100)
    pickup_location: constr(min_length=1, max_length=100)
    pickup_pincode: constr(pattern=r"^[1-9][0-9]{5}$")
    oms_connection_id: Optional[constr(min_length=1, max_length=100)] = None
    logistics_connection_id: Optional[constr(min_length=1, max_length=100)] = None
    expected_pickup_id: Optional[int] = Field(default=None, ge=1)
    approved_courier_ids: List[int] = Field(default_factory=list, max_length=50)
    serviceability_mode: Literal["UNCONFIGURED", "ALLOWLIST", "UNRESTRICTED_VERIFIED", "PROVIDER_VERIFIED"] = "UNCONFIGURED"
    serviceable_pincodes: Optional[List[constr(pattern=r"^([1-9][0-9]{5}|[1-9][0-9]{2})$")]] = Field(default=None, max_length=5000)
    serviceability_source: Optional[constr(min_length=1, max_length=80)] = None
    priority: int = Field(default=0, ge=0, le=1000)
    expected_generation: Optional[int] = Field(default=None, ge=1)

    @field_validator("approved_courier_ids")
    @classmethod
    def _validate_courier_ids(cls, value: List[int]) -> List[int]:
        if any(cid <= 0 for cid in value):
            raise ValueError("approved_courier_ids must contain positive integers only")
        if len(value) != len(set(value)):
            raise ValueError("approved_courier_ids must not contain duplicates")
        return value

    @model_validator(mode="after")
    def _validate_serviceability(self):
        if self.serviceability_mode == "ALLOWLIST":
            if not self.serviceable_pincodes or len(self.serviceable_pincodes) == 0:
                raise ValueError("ALLOWLIST serviceability_mode requires non-empty serviceable_pincodes")
        elif self.serviceability_mode == "PROVIDER_VERIFIED":
            if not self.logistics_connection_id or not str(self.logistics_connection_id).strip():
                raise ValueError("PROVIDER_VERIFIED requires an active logistics_connection_id")
            if not self.serviceable_pincodes or len(self.serviceable_pincodes) == 0:
                raise ValueError("PROVIDER_VERIFIED serviceability_mode requires non-empty verified serviceable_pincodes")
            if not self.serviceability_source or not self.serviceability_source.strip():
                raise ValueError("PROVIDER_VERIFIED requires explicit serviceability_source")
        elif self.serviceability_mode == "UNRESTRICTED_VERIFIED":
            if not self.serviceability_source or not self.serviceability_source.strip():
                raise ValueError("UNRESTRICTED_VERIFIED requires explicit serviceability_source")
        elif self.serviceable_pincodes is not None and len(self.serviceable_pincodes) == 0:
            raise ValueError("serviceable_pincodes cannot be an empty list")
        return self


class PickupApprovalBody(StrictAdminModel):
    package_id: constr(min_length=1, max_length=100)
    remarks: constr(min_length=1, max_length=500)


class ReconciliationResolutionBody(StrictAdminModel):
    resolution: constr(pattern=r"^(BIND_EXISTING|DISMISS|ESCALATE_SUPPORT|ESCALATE_FINANCE)$")
    external_order_id: Optional[constr(min_length=1, max_length=100)] = None
    expected_version: Optional[int] = Field(default=None, ge=1)
    remarks: constr(min_length=1, max_length=500)

    @model_validator(mode="after")
    def _validate_bind_requires_external_id(self):
        if self.resolution == "BIND_EXISTING" and not (self.external_order_id and self.external_order_id.strip()):
            raise ValueError("BIND_EXISTING requires a non-empty external_order_id")
        return self


class CommercialShippingPolicyBody(StrictAdminModel):
    shipping_payer: Optional[constr(pattern=r"^(CUSTOMER|BRAND|HEALTH_TRIBE|SPLIT)$")] = None
    rto_charge_payer: Optional[constr(pattern=r"^(BRAND|HEALTH_TRIBE)$")] = None
    free_shipping_threshold_paise: Optional[int] = Field(default=None, ge=0, le=100000000)
    commission_basis: Optional[
        constr(pattern=r"^(ACTIVE_SELLING_PRICE_AFTER_DISCOUNT|MRP|BASE_PRICE)$")
    ] = None
    commission_bps: Optional[int] = Field(default=None, ge=0, le=10000)
    tax_allocation: Optional[constr(pattern=r"^(GST_INCLUSIVE_SELLER|GST_EXCLUSIVE_PLATFORM)$")] = None
    discount_allocation: Optional[constr(pattern=r"^(BRAND_FUNDED|HEALTH_TRIBE_FUNDED|SHARED)$")] = None
    reverse_shipping_payer: Optional[constr(pattern=r"^(CUSTOMER|BRAND|HEALTH_TRIBE)$")] = None
    return_eligible: Optional[bool] = None
    return_window_days: Optional[int] = Field(default=None, ge=0, le=90)
    settlement_cycle_days: Optional[int] = Field(default=None, ge=1, le=90)
    sku_id: Optional[constr(min_length=1, max_length=100)] = None
    expected_version: Optional[int] = Field(default=None, ge=1)
    remarks: constr(min_length=1, max_length=500)

    @model_validator(mode="after")
    def _validate_base_vs_sku_override(self):
        base_only = (
            "rto_charge_payer",
            "free_shipping_threshold_paise",
            "commission_basis",
            "tax_allocation",
            "discount_allocation",
            "reverse_shipping_payer",
            "settlement_cycle_days",
        )
        if self.sku_id is not None:
            forbidden = [f for f in base_only if getattr(self, f) is not None]
            if forbidden:
                raise ValueError(
                    f"SKU override cannot set base-only policy fields: {', '.join(forbidden)}"
                )
            override_fields = (
                self.commission_bps,
                self.return_eligible,
                self.return_window_days,
                self.shipping_payer,
            )
            if all(v is None for v in override_fields):
                raise ValueError("SKU override must supply at least one override field")
            return self
        if self.shipping_payer is None or self.rto_charge_payer is None:
            raise ValueError("Base commercial policy requires shipping_payer and rto_charge_payer")
        if self.commission_basis is None:
            self.commission_basis = "ACTIVE_SELLING_PRICE_AFTER_DISCOUNT"
        if self.commission_bps is None:
            self.commission_bps = 0
        if self.tax_allocation is None:
            self.tax_allocation = "GST_INCLUSIVE_SELLER"
        if self.discount_allocation is None:
            self.discount_allocation = "BRAND_FUNDED"
        if self.reverse_shipping_payer is None:
            self.reverse_shipping_payer = "BRAND"
        if self.return_eligible is None:
            self.return_eligible = True
        if self.return_window_days is None:
            self.return_window_days = 7
        if self.settlement_cycle_days is None:
            self.settlement_cycle_days = 7
        return self


class CommerceAdminBackend(Protocol):
    def list_connections(self, partner_id: str) -> List[dict]: ...
    def update_capabilities(self, partner_id: str, connection_id: str, payload: dict, actor_id: str) -> dict: ...
    def verify_connection_readonly(self, partner_id: str, connection_id: str, actor_id: str) -> dict: ...
    def upsert_warehouse_mapping(self, partner_id: str, payload: dict, actor_id: str) -> dict: ...
    def list_suborders(self, partner_id: str, status: Optional[str]) -> List[dict]: ...
    def approve_pickup(self, partner_id: str, package_id: str, remarks: str, actor_id: str) -> dict: ...
    def list_exceptions(self, partner_id: str, status: Optional[str]) -> List[dict]: ...
    def resolve_exception(self, partner_id: str, exception_id: str, payload: dict, actor_id: str) -> dict: ...
    def monitoring_summary(self, partner_id: str) -> dict: ...
    def update_shipping_policy(self, partner_id: str, payload: dict, actor_id: str) -> dict: ...


async def _deny_unauthenticated() -> AdminPrincipal:
    raise HTTPException(status_code=401, detail="Authentication required")


def _authorize(principal: AdminPrincipal, partner_id: str, allowed_roles: FrozenSet[str]) -> None:
    if not principal or not principal.actor_id:
        raise HTTPException(status_code=401, detail="Authentication required")
    if principal.role not in allowed_roles:
        raise HTTPException(status_code=403, detail="Insufficient integration role")
    if principal.grant_scope != "GLOBAL" and partner_id not in principal.partner_ids:
        raise HTTPException(status_code=403, detail="Cross-partner access denied")


def create_commerce_admin_router(
    backend: CommerceAdminBackend,
    admin_dependency: Any = _deny_unauthenticated,
    *,
    allow_mutations: bool = False,
) -> APIRouter:
    """Create partner-scoped Admin API router for unified OMS/Logistics operations."""
    router = APIRouter(prefix="/api/v1/commerce-ops", tags=["Commerce Integration Admin"])

    @router.get("/partners/{partner_id}/connections")
    def list_connections(
        partner_id: str,
        principal: AdminPrincipal = Depends(admin_dependency),
    ):
        _authorize(principal, partner_id, ALL_READ_ROLES)
        return {"partner_id": partner_id, "connections": backend.list_connections(partner_id)}

    @router.post("/partners/{partner_id}/connections/{connection_id}/verify")
    def verify_connection(
        partner_id: str,
        connection_id: str,
        principal: AdminPrincipal = Depends(admin_dependency),
    ):
        _authorize(principal, partner_id, OPS_ROLES)
        return backend.verify_connection_readonly(partner_id, connection_id, principal.actor_id)

    @router.put("/partners/{partner_id}/connections/{connection_id}/capabilities")
    def update_capabilities(
        partner_id: str,
        connection_id: str,
        body: ConnectionCapabilityBody,
        principal: AdminPrincipal = Depends(admin_dependency),
    ):
        _authorize(principal, partner_id, TECH_ROLES)
        if not allow_mutations:
            raise HTTPException(status_code=403, detail="Admin configuration mutations disabled")
        return backend.update_capabilities(
            partner_id, connection_id, body.model_dump(exclude_none=True), principal.actor_id
        )

    @router.put("/partners/{partner_id}/warehouses")
    def upsert_warehouse(
        partner_id: str,
        body: WarehouseMappingBody,
        principal: AdminPrincipal = Depends(admin_dependency),
    ):
        _authorize(principal, partner_id, OPS_ROLES)
        if not allow_mutations:
            raise HTTPException(status_code=403, detail="Admin configuration mutations disabled")
        return backend.upsert_warehouse_mapping(partner_id, body.model_dump(), principal.actor_id)

    @router.get("/partners/{partner_id}/suborders")
    def list_suborders(
        partner_id: str,
        status: Optional[str] = Query(default=None),
        principal: AdminPrincipal = Depends(admin_dependency),
    ):
        _authorize(principal, partner_id, ALL_READ_ROLES)
        if status is not None and status not in ALLOWED_SUBORDER_STATUSES:
            raise HTTPException(status_code=422, detail="Invalid suborder status filter")
        return {"partner_id": partner_id, "suborders": backend.list_suborders(partner_id, status)}

    @router.post("/partners/{partner_id}/pickup-approvals")
    def approve_pickup(
        partner_id: str,
        body: PickupApprovalBody,
        principal: AdminPrincipal = Depends(admin_dependency),
    ):
        _authorize(principal, partner_id, OPS_ROLES)
        if not allow_mutations:
            raise HTTPException(status_code=403, detail="Pickup approval mutations disabled")
        return backend.approve_pickup(partner_id, body.package_id, body.remarks, principal.actor_id)

    @router.get("/partners/{partner_id}/exceptions")
    def list_exceptions(
        partner_id: str,
        status: Optional[str] = Query(default=None),
        principal: AdminPrincipal = Depends(admin_dependency),
    ):
        _authorize(principal, partner_id, ALL_READ_ROLES)
        if status is not None and status not in ALLOWED_EXCEPTION_STATUSES:
            raise HTTPException(status_code=422, detail="Invalid exception status filter")
        return {"partner_id": partner_id, "exceptions": backend.list_exceptions(partner_id, status)}

    @router.post("/partners/{partner_id}/exceptions/{exception_id}/resolve")
    def resolve_exception(
        partner_id: str,
        exception_id: str,
        body: ReconciliationResolutionBody,
        principal: AdminPrincipal = Depends(admin_dependency),
    ):
        allowed_for_action = (
            OPS_ROLES if body.resolution == "BIND_EXISTING" else (OPS_ROLES | FINANCE_ROLES)
        )
        _authorize(principal, partner_id, allowed_for_action)
        if not allow_mutations:
            raise HTTPException(status_code=403, detail="Reconciliation mutations disabled")
        return backend.resolve_exception(
            partner_id, exception_id, body.model_dump(), principal.actor_id
        )

    @router.get("/partners/{partner_id}/monitoring")
    def monitoring(
        partner_id: str,
        principal: AdminPrincipal = Depends(admin_dependency),
    ):
        _authorize(principal, partner_id, ALL_READ_ROLES)
        return backend.monitoring_summary(partner_id)

    @router.put("/partners/{partner_id}/commercial-shipping-policy")
    def update_shipping_policy(
        partner_id: str,
        body: CommercialShippingPolicyBody,
        principal: AdminPrincipal = Depends(admin_dependency),
    ):
        _authorize(principal, partner_id, FINANCE_ROLES)
        if not allow_mutations:
            raise HTTPException(status_code=403, detail="Financial policy mutations disabled")
        return backend.update_shipping_policy(
            partner_id, body.model_dump(exclude_none=True), principal.actor_id
        )

    return router
