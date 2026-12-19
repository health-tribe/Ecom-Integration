"""Shared shipping orchestration. Production dependencies must be backend-owned.

This is intentionally not an order API: the trusted host creates a released
ShipmentPlan from the canonical checkout, Uniware package metadata or Shopify
fulfilment request. Clients cannot send arbitrary shipment/payment data here.
"""
from dataclasses import dataclass
from typing import Callable, Optional, Protocol, Tuple

from .shiprocket import (ForwardOrder, ReverseOrder, Scope, ShiprocketClient,
                        ReconciliationRequired, confirmed_id, integer)

@dataclass(frozen=True)
class ShipmentPlan:
    scope: Scope
    order: ForwardOrder
    order_item_ids: Tuple[str,...]
    courier_id: int
    packed: bool
    channel_courier_code: str
    channel_courier_name: str

    def __post_init__(self):
        integer(self.courier_id)
        if (self.scope.direction!="FORWARD" or not self.order_item_ids or
                len(set(self.order_item_ids))!=len(self.order_item_ids) or
                not self.channel_courier_code or not self.channel_courier_name):
            raise ValueError("Canonical package/item/courier mapping required")


@dataclass(frozen=True)
class ReversePlan:
    scope: Scope
    order: ReverseOrder
    return_id: str
    order_item_ids: Tuple[str, ...]
    courier_id: Optional[int] = None

    def __post_init__(self):
        if self.courier_id is not None:
            integer(self.courier_id)
        if (self.scope.direction != "REVERSE" or not self.return_id or not self.order_item_ids
                or len(set(self.order_item_ids)) != len(self.order_item_ids)):
            raise ValueError("Canonical reverse return/package/item mapping required")


class ShipmentRepository(Protocol):
    # Implement these in the existing backend. Every binding is unique and
    # transactional per canonical package and provider account. A write must
    # reject conflicting IDs and route generation.
    def package_lease(self,scope:Scope): ...
    async def assert_plan(self,plan:ShipmentPlan): ...
    async def bind_order(self,scope:Scope,order_id:int,shipment_id:int): ...
    async def bind_awb(self,scope:Scope,shipment_id:int,awb:str): ...
    async def publish_label(self,plan:ShipmentPlan,shipment_id:int,awb:str,pdf:bytes): ...
    async def confirmed_package(self,scope:Scope): ...
    async def record_pickup(self,scope:Scope,shipment_id:int): ...
    async def record_manifest(self,scope:Scope,shipment_id:int): ...

def require_success(result):
    if result.status!="SUCCEEDED" or not result.external_id:
        raise ReconciliationRequired("Shipping operation not confirmed; do not repeat it")

class FulfilmentCoordinator:
    def __init__(self,client:ShiprocketClient,repository:ShipmentRepository,
                 load_private_pdf:Callable):
        self.client=client
        self.repository=repository
        # Host-provided downloader: approved provider storage origins, private
        # object storage, strict TLS, no redirects, bounded PDF size, no logging.
        self.load_private_pdf=load_private_pdf

    async def prepare_label(self,plan:ShipmentPlan):
        """Create a single package order, assign AWB, verify it, and publish private label.
        Does not request pickup. Idempotent when the ledger and host bindings persist.
        """
        s=plan.scope
        async with self.repository.package_lease(s):
            await self.repository.assert_plan(plan)
            if not plan.packed:
                raise ValueError("Final packed dimensions and approved package required")
            service=await self.client.serviceability(s,plan.order.shipping.pincode,plan.order.parcel,
                                                     cod=plan.order.payment_method=="COD")
            data=service.get("data")
            available=data.get("available_courier_companies") if isinstance(data,dict) else None
            if not isinstance(available,list) or not any(
                isinstance(r,dict) and str(r.get("courier_company_id"))==str(plan.courier_id)
                for r in available):
                raise ReconciliationRequired("Approved courier not serviceable")
            created=await self.client.create_forward(s,plan.order)
            require_success(created)
            try:
                order_id,shipment_id=map(confirmed_id,created.external_id.split(":"))
            except (ValueError,ReconciliationRequired):
                raise ReconciliationRequired("Incomplete external order/shipment binding") from None
            await self.repository.bind_order(s,order_id,shipment_id)
            assigned=await self.client.assign_awb(s,shipment_id,plan.courier_id)
            require_success(assigned)
            awb=assigned.external_id
            await self.repository.bind_awb(s,shipment_id,awb)
            verified=(await self.client.get_shipment(s,shipment_id))["data"]
            if (confirmed_id(verified.get("order_id"))!=order_id or str(verified.get("awb"))!=awb
                    or str(verified.get("sr_courier_id"))!=str(plan.courier_id)):
                raise ReconciliationRequired("AWB/shipment/courier binding mismatch")
            label=await self.client.generate_label(s,shipment_id)
            require_success(label)
            # A replay has no raw provider output; re-read the mapped shipment.
            if label.detail:
                url=label.detail.get("label_url")
            else:
                url=(await self.client.get_shipment(s,shipment_id))["data"].get("label_url")
            if not isinstance(url,str) or not url.startswith("https://"):
                raise ReconciliationRequired("Private shipping label unavailable")
            pdf=await self.load_private_pdf(s,url)
            if not isinstance(pdf,bytes) or not pdf.startswith(b"%PDF-") or len(pdf)>5*1024*1024:
                raise ReconciliationRequired("Invalid shipping label PDF")
            await self.repository.publish_label(plan,shipment_id,awb,pdf)
            return {"order_id":order_id,"shipment_id":shipment_id,"awb":awb,"status":"LABEL_READY"}

    async def schedule_pickup(self,plan:ShipmentPlan,pickup_date=None):
        """Separate operational approval after packaging and label confirmation."""
        s=plan.scope
        async with self.repository.package_lease(s):
            await self.repository.assert_plan(plan)
            package=await self.repository.confirmed_package(s)
            if not package or package.get("pickup_approved") is not True:
                raise ValueError("Pickup requires explicit warehouse approval")
            shipment_id=integer(package["shipment_id"])
            if not package.get("awb") or package.get("label_ready") is not True:
                raise ReconciliationRequired("Package not label-ready")
            pickup=await self.client.pickup(s,shipment_id,pickup_date)
            require_success(pickup)
            await self.repository.record_pickup(s,shipment_id)
            manifest=await self.client.generate_manifest(s,shipment_id)
            require_success(manifest)
            await self.repository.record_manifest(s,shipment_id)
            return {"shipment_id":shipment_id,"status":"PICKUP_REQUESTED_MANIFEST_READY"}

    async def prepare_reverse(self, plan: ReversePlan):
        """Create an approved reverse-pickup order in Shiprocket and optionally bind AWB."""
        s = plan.scope
        async with self.repository.package_lease(s):
            await self.repository.assert_plan(plan)
            created = await self.client.create_reverse(s, plan.order)
            require_success(created)
            try:
                order_id, shipment_id = map(confirmed_id, created.external_id.split(":"))
            except (ValueError, ReconciliationRequired):
                raise ReconciliationRequired("Incomplete external reverse order/shipment binding") from None
            await self.repository.bind_order(s, order_id, shipment_id)
            awb = None
            if plan.courier_id is not None:
                assigned = await self.client.assign_awb(s, shipment_id, plan.courier_id)
                require_success(assigned)
                awb = assigned.external_id
                await self.repository.bind_awb(s, shipment_id, awb)
            return {
                "return_id": plan.return_id,
                "order_id": order_id,
                "shipment_id": shipment_id,
                "awb": awb,
                "status": "REVERSE_AWB_ASSIGNED" if awb else "REVERSE_ORDER_CREATED",
            }

    async def cancel_package_shipment(self, scope: Scope, *, order_id: Optional[int] = None, awb: Optional[str] = None):
        """Submit shipment or order cancellation. Never triggers refund or final cancellation."""
        if not order_id and not awb:
            raise ValueError("order_id or awb required for cancellation submission")
        async with self.repository.package_lease(scope):
            if awb:
                res = await self.client.cancel_shipment(scope, awb)
            else:
                res = await self.client.cancel_order(scope, order_id)
            require_success(res)
            record_fn = getattr(self.repository, "record_cancellation_submission", None)
            if callable(record_fn):
                await record_fn(scope, res.external_id)
            return {
                "package_id": scope.package_id,
                "external_id": res.external_id,
                "status": "CANCELLATION_SUBMITTED",
                "requires_reconciliation": True,
            }

