from typing import Optional
"""Provider-neutral inventory policy; no stock mutations or reservations."""
from dataclasses import dataclass
from typing import Protocol
import time
from connector.phase2a import Conflict, Missing

MODES={'CENTRAL','LOCATION_SPECIFIC','AGGREGATED','MANUAL'}
@dataclass(frozen=True)
class InventoryEvidence:
    central: Optional[int]
    tracked: bool
    locations: dict[str,int]
    complete: bool

class InventoryRepository(Protocol):
    async def inventory_context(self,snapshot,sku_id): ...
    async def policy(self,snapshot): ...
    async def save_policy(self,snapshot,policy,expected_version,actor): ...
    async def save_observation(self,snapshot,context,evidence,actor): ...
    async def observation(self,snapshot,context): ...

class InventoryService:
    def __init__(self,phase2a,repository,manual_reader=None,clock=time.time):
        self.phase2a,self.repository,self.manual_reader,self.clock=phase2a,repository,manual_reader,clock
    async def config(self,p,c):
        s=await self.phase2a.snapshot(p,c,eligible=False)
        return await self.repository.policy(s)
    async def configure(self,p,c,actor,policy,version):
        s=await self.phase2a.ready(p,c)
        for sku in policy['overrides']:
            if not await self.phase2a.masters.sku_eligible(p,sku): raise Conflict('SKU not eligible')
        return await self.repository.save_policy(s,policy,version,actor)
    async def context(self,p,c,sku):
        s=await self.phase2a.ready(p,c)
        if not await self.phase2a.masters.sku_eligible(p,sku): raise Conflict('SKU not eligible')
        return s,await self.repository.inventory_context(s,sku)
    async def refresh(self,p,c,sku,actor):
        s,ctx=await self.context(p,c,sku)
        mode=ctx['mode']; quantity=None
        if mode=='MANUAL':
            if self.manual_reader is None: raise Conflict('Authoritative manual inventory unavailable')
            quantity=await self.manual_reader(p,sku)
        else:
            if not ctx['variant']: raise Conflict('Active SKU mapping required')
            reader=self.phase2a.reader(s)
            evidence=await reader.inventory(ctx['variant'])
            if evidence.tracked:
                if mode=='CENTRAL': quantity=evidence.central
                else:
                    ids=ctx['locations']
                    if not ids or not evidence.complete: raise Conflict('Complete approved location inventory required')
                    for external,local in ids.items():
                        if not await self.phase2a.masters.warehouse_approved(p,local): raise Conflict('Warehouse no longer approved')
                        loc=await reader.location(external)
                        if not loc or loc.get('external_location_id')!=external or not loc.get('active') or not loc.get('fulfils_online_orders'): raise Conflict('Location no longer eligible')
                    if not set(ids).issubset(evidence.locations): raise Conflict('Location inventory missing')
                    values=[evidence.locations[x] for x in ids]
                    quantity=sum(max(0,x) for x in values)
        if quantity is not None and type(quantity) is not int: raise Conflict('Invalid inventory quantity')
        result={'sku_id':sku,'mode':mode,'quantity':None if quantity is None else max(0,quantity),'observed_at':self.clock()}
        await self.repository.save_observation(s,ctx,result,actor)
        return self.view(result,ctx)
    def view(self,row,ctx):
        if row is None: return {'sku_id':ctx['sku'],'mode':ctx['mode'],'quantity':None,'status':'UNKNOWN','observed_at':None}
        stale=self.clock()-row['observed_at']>ctx['max_age_seconds'] or self.clock()<row['observed_at']
        return dict(row,quantity=None if stale else row['quantity'],status='STALE' if stale else 'UNKNOWN' if row['quantity'] is None else 'AVAILABLE' if row['quantity']>0 else 'OUT_OF_STOCK')
    async def get(self,p,c,sku):
        s,ctx=await self.context(p,c,sku)
        return self.view(await self.repository.observation(s,ctx),ctx)
