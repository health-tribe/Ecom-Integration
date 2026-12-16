"""Provider-neutral order handoff and historical routing. All mutations disabled by default.
Canonical checkout and after-sales approvals must come from the existing backend.
"""
from dataclasses import dataclass
from typing import Protocol, Optional
from decimal import Decimal, InvalidOperation
import hashlib, json
from contextlib import nullcontext
from connector.phase2a import Conflict, Missing
from connector.api_trail import trace_context

@dataclass(frozen=True)
class ApprovedLine:
    sku_id: str
    quantity: int
    unit_price: str

@dataclass(frozen=True)
class ApprovedOrder:
    partner_id: str
    order_id: str
    revision: str
    test: bool
    lines: tuple[ApprovedLine,...]
    currency: str
    total: str
    shipping_address: Optional[dict] = None
    # Only tax-inclusive, no shipping surcharge, no additional discount in reference adapter.
    taxes_included: bool = True

@dataclass(frozen=True)
class ApprovedAction:
    partner_id: str
    order_id: str
    action_id: str
    kind: str
    test: bool
    external_line_id: Optional[str] = None
    quantity: Optional[int] = None
    amount: Optional[str] = None
    restock: bool = False

class OrderSource(Protocol):
    async def approved_order(self,partner_id,order_id): ...
    async def approved_action(self,partner_id,order_id,action_id): ...

class OrderRepository(Protocol):
    async def order_route(self,partner_id,order_id): ...
    async def begin_order(self,snapshot,order_id,operation_id,fingerprint,contexts,lines,actor): ...
    async def finish_order(self,partner_id,order_id,status,external_id,actor): ...
    async def begin_action(self,route,action_id,kind,fingerprint,actor): ...
    async def finish_action(self,route,action_id,status,external_id,actor): ...
    async def actions(self,partner_id,order_id): ...

class OrderProvider(Protocol):
    async def dispatch(self,order,lines,reference,operation_id): ...
    async def status(self,external_id,reference): ...
    async def shipments(self,external_id,reference): ...
    async def returns(self,external_id,reference): ...
    async def action(self,route,approval,operation_id): ...


def key(*values):
    return hashlib.sha256(json.dumps(values,separators=(',',':'),sort_keys=True).encode()).hexdigest()

def money(value):
    try:
        if not isinstance(value,str): raise ValueError()
        d=Decimal(value)
        if not d.is_finite() or d<0 or d>Decimal('100000000') or d!=d.quantize(Decimal('.01')): raise ValueError()
        return d
    except (InvalidOperation,ValueError): raise Conflict('Invalid approved monetary value') from None

class OrderService:
    def __init__(self,phase2a,inventory,repository,source,providers,*,allow_test_writes=False):
        if inventory.phase2a is not phase2a or inventory.repository is not repository or phase2a.data is not repository or phase2a.connections is not repository:
            raise ValueError('Order and inventory must share authoritative repository')
        self.phase2a,self.inventory,self.repository,self.source=phase2a,inventory,repository,source
        self.providers=dict(providers); self.allow_test_writes=allow_test_writes is True
    def provider(self,snapshot):
        factory=self.providers.get(snapshot.connection.provider)
        if factory is None: raise Conflict('Provider unavailable')
        return factory(snapshot.connection)
    async def route(self,p,order_id):
        await self.phase2a.partner(p)
        row=await self.repository.order_route(p,order_id)
        if not row: raise Missing('Order route not found')
        return row
    async def historical(self,p,order_id):
        row=await self.route(p,order_id)
        if row['status']!='SUCCEEDED' or not row['external_id']: raise Conflict('Order dispatch not confirmed; reconciliation required')
        s=await self.phase2a.snapshot(p,row['connection_id'],eligible=False)
        if s.connection.provider!=row['provider'] or s.connection.store_id!=row['store_id'] or s.connection.status not in {'ACTIVE','DRAINING'}: raise Conflict('Historical connection unavailable')
        return row,s
    async def dispatch(self,p,order_id,actor):
        guard=getattr(self.repository,"dispatch_guard",None)
        with guard() if guard else nullcontext():
            return await self._dispatch(p,order_id,actor)
    async def _dispatch(self,p,order_id,actor):
        if not self.allow_test_writes: raise Conflict('Order execution disabled')
        # Never redispatch an existing or uncertain order through a new provider.
        existing=await self.repository.order_route(p,order_id)
        if existing:
            await self.phase2a.partner(p)
            return existing
        order=await self.source.approved_order(p,order_id)
        if order is None or order.partner_id!=p or order.order_id!=order_id: raise Missing('Approved order not found')
        if order.test is not True or not order.revision or order.currency!='INR' or order.taxes_included is not True or not order.lines or len(order.lines)>100: raise Conflict('Only supported approved test orders permitted')
        totals={}; amount=Decimal(0)
        for line in order.lines:
            if not isinstance(line.sku_id,str) or not line.sku_id or type(line.quantity) is not int or not 1<=line.quantity<=10000: raise Conflict('Invalid approved order line')
            totals[line.sku_id]=totals.get(line.sku_id,0)+line.quantity; amount+=money(line.unit_price)*line.quantity
        if amount!=money(order.total): raise Conflict('Unsupported order total; preserve backend pricing')
        if not (await self.phase2a.partner(p)).eligible: raise Conflict('Partner not eligible')
        active=await self.phase2a.connections.get_active_connections(p)
        if len(active)!=1: raise Conflict('Exactly one active connection required')
        s=await self.phase2a.snapshot(p,active[0].connection_id)
        if s.connection.status!='ACTIVE' or not s.connection.credential_reference: raise Conflict('Active verified route required')
        provider=self.provider(s); contexts={}
        for sku,qty in totals.items():
            current,ctx=await self.inventory.context(p,s.connection.connection_id,sku)
            if current!=s or not ctx['variant']: raise Conflict('Active SKU mapping required')
            available=await self.inventory.refresh(p,s.connection.connection_id,sku,actor)
            if available['status']!='AVAILABLE' or available['quantity']<qty: raise Conflict('Insufficient confirmed inventory')
            # Warehouse-specific availability is advisory, not a guaranteed allocation.
            # Do not dispatch location-aware orders through a provider without allocation support.
            if ctx['require_location_allocation'] and not getattr(provider,'supports_location_routing',False):
                raise Conflict('Provider does not support requested warehouse routing')
            contexts[sku]=ctx
        lines=[{'sku_id':x.sku_id,'external_variant_id':contexts[x.sku_id]['variant'],'quantity':x.quantity,'unit_price':format(money(x.unit_price),'.2f'),'location_ids':list(contexts[x.sku_id]['locations']) if contexts[x.sku_id]['require_location_allocation'] else [],'availability_location_ids':list(contexts[x.sku_id]['locations'])} for x in order.lines]
        operation_id='P2B-CREATE-'+key(p,order_id); reference='HT-TEST-'+key(p,order_id)
        fingerprint=key(order.revision,order.currency,order.total,lines)
        # Repository atomically pins route and claims dispatch before provider call.
        row,claimed=await self.repository.begin_order(s,order_id,operation_id,fingerprint,contexts,lines,actor)
        if not claimed: return row
        try:
            with trace_context(partner_id=p,connection_id=s.connection.connection_id,order_id=order_id,operation_id=operation_id):
                result=await provider.dispatch(order,lines,reference,operation_id)
            status,external=write_result(result,{'SUCCEEDED'})
        except BaseException:
            await self.repository.finish_order(p,order_id,'UNCERTAIN',None,actor)
            raise
        return await self.repository.finish_order(p,order_id,status,external,actor)
    async def read(self,p,order_id,kind):
        row,s=await self.historical(p,order_id); provider=self.provider(s)
        if kind not in {'status','shipments','returns'}: raise Conflict('Unsupported order read')
        with trace_context(partner_id=p,connection_id=s.connection.connection_id,order_id=order_id):
            return await getattr(provider,kind)(row['external_id'],'HT-TEST-'+key(p,order_id))
    async def action(self,p,order_id,action_id,kind,actor):
        guard=getattr(self.repository,"dispatch_guard",None)
        with guard() if guard else nullcontext():
            return await self._action(p,order_id,action_id,kind,actor)
    async def _action(self,p,order_id,action_id,kind,actor):
        if not self.allow_test_writes: raise Conflict('After-sales execution disabled')
        row,s=await self.historical(p,order_id)
        approval=await self.source.approved_action(p,order_id,action_id)
        if not approval or (approval.partner_id,approval.order_id,approval.action_id,approval.kind)!=(p,order_id,action_id,kind): raise Missing('Approved action not found')
        if approval.test is not True or kind not in {'CANCEL','REFUND','RETURN'}: raise Conflict('Only supported approved test actions permitted')
        if kind in {'REFUND','RETURN'} and (not approval.external_line_id or type(approval.quantity) is not int or approval.quantity<1): raise Conflict('Invalid approved action line')
        if kind=='REFUND' and money(approval.amount)<=0: raise Conflict('Invalid refund amount')
        if type(approval.restock) is not bool: raise Conflict('Invalid restock instruction')
        fingerprint=key(kind,approval.external_line_id,approval.quantity,approval.amount,approval.restock)
        provider=self.provider(s)
        result,claimed=await self.repository.begin_action(row,action_id,kind,fingerprint,actor)
        if not claimed: return result
        try:
            op='P2B-'+kind+'-'+key(p,order_id,action_id)
            with trace_context(partner_id=p,connection_id=s.connection.connection_id,order_id=order_id,operation_id=op):
                response=await provider.action(row,approval,op)
            status,external=write_result(response,{'SUCCEEDED','CANCELLATION_SUBMITTED','ALREADY_CANCELLED'})
        except BaseException:
            await self.repository.finish_action(row,action_id,'UNCERTAIN',None,actor); raise
        return await self.repository.finish_action(row,action_id,status,external,actor)
    async def actions(self,p,order_id):
        await self.route(p,order_id); return await self.repository.actions(p,order_id)

def write_result(value,allowed):
    if not isinstance(value,dict) or value.get('status') not in allowed or not isinstance(value.get('external_id'),str) or not value['external_id']:
        return 'UNCERTAIN',None
    return value['status'],value['external_id']
