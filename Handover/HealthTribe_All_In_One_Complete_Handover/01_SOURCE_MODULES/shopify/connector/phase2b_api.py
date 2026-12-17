from typing import Literal, Optional
from fastapi import APIRouter, Depends, Request, HTTPException
from pydantic import BaseModel, Field
from connector.phase2a import Missing
from connector.integration_contracts import IntegrationContractError
from connector.api_trail import SAFE_ID, trace_context
Mode=Literal['CENTRAL','LOCATION_SPECIFIC','AGGREGATED','MANUAL']
class Policy(BaseModel):
    mode:Mode='CENTRAL'
    require_location_allocation:bool=False
    max_age_seconds:int=Field(300,ge=30,le=86400)
    overrides:dict[str,Mode]=Field(default_factory=dict)
class UpdatePolicy(Policy):
    expected_version:int=Field(ge=0)
class PolicyView(Policy):
    version:int
class Availability(BaseModel):
    sku_id:str
    mode:Mode
    quantity:Optional[int]
    status:Literal['AVAILABLE','OUT_OF_STOCK','UNKNOWN','STALE']
    observed_at:Optional[float]

def create_inventory_router(service,dependency,authorize,readers,operators):
    r=APIRouter(); base='/partners/{partner_id}/integrations/{connection_id}/inventory'
    async def call(request,principal,p,c,roles,fn,*args,sku=None):
        authorize(principal,p,roles)
        if not all(SAFE_ID.fullmatch(x) for x in [p,c]+([sku] if sku is not None else [])): raise HTTPException(422,'Invalid identifier')
        context={'partner_id':p,'connection_id':c}; request.state.integration_trail_context=context
        with trace_context(**context):
            try: return await fn(p,c,*args)
            except Missing: raise HTTPException(404,'Resource not found') from None
            except IntegrationContractError as e: raise HTTPException(409,str(e)) from None
    @r.get(base+'/configuration',response_model=PolicyView)
    async def config(partner_id:str,connection_id:str,request:Request,principal=Depends(dependency)):
        return await call(request,principal,partner_id,connection_id,readers,service.config)
    @r.put(base+'/configuration',response_model=PolicyView)
    async def configure(partner_id:str,connection_id:str,body:UpdatePolicy,request:Request,principal=Depends(dependency)):
        data=body.model_dump() if hasattr(body,'model_dump') else body.dict(); version=data.pop('expected_version')
        if len(data['overrides'])>1000 or any(not SAFE_ID.fullmatch(k) for k in data['overrides']): raise HTTPException(422,'Invalid overrides')
        return await call(request,principal,partner_id,connection_id,operators,service.configure,principal.actor_id,data,version)
    @r.get(base+'/skus/{sku_id}',response_model=Availability)
    async def availability(partner_id:str,connection_id:str,sku_id:str,request:Request,principal=Depends(dependency)):
        return await call(request,principal,partner_id,connection_id,readers,service.get,sku_id,sku=sku_id)
    @r.post(base+'/skus/{sku_id}/refresh',response_model=Availability)
    async def refresh(partner_id:str,connection_id:str,sku_id:str,request:Request,principal=Depends(dependency)):
        return await call(request,principal,partner_id,connection_id,operators,service.refresh,sku_id,principal.actor_id,sku=sku_id)
    @r.post(base+'/refresh',response_model=list[Availability])
    async def batch(partner_id:str,connection_id:str,body:BatchRefresh,request:Request,principal=Depends(dependency)):
        authorize(principal,partner_id,operators)
        if len(set(body.sku_ids))!=len(body.sku_ids) or any(not SAFE_ID.fullmatch(k) for k in body.sku_ids): raise HTTPException(422,'Invalid or duplicate SKU')
        return [await call(request,principal,partner_id,connection_id,operators,service.refresh,sku,principal.actor_id,sku=sku) for sku in body.sku_ids]
    return r

class BatchRefresh(BaseModel):
    sku_ids:list[str]=Field(min_length=1,max_length=25)
class RouteView(BaseModel):
    partner_id:str
    order_id:str
    connection_id:str
    provider:str
    store_id:str
    operation_id:str
    status:str
    external_id:Optional[str]=None
class ActionView(BaseModel):
    action_id:str
    kind:str
    status:str
    external_id:Optional[str]=None
class ActionBody(BaseModel):
    action_id:str=Field(min_length=1,max_length=200)

def create_order_router(service,dependency,authorize,readers,operators):
    r=APIRouter(); base='/partners/{partner_id}/orders/{order_id}'
    async def call(request,principal,p,o,roles,fn,*args):
        authorize(principal,p,roles)
        if not all(SAFE_ID.fullmatch(x) for x in (p,o)): raise HTTPException(422,'Invalid identifier')
        context={'partner_id':p,'order_id':o}; request.state.integration_trail_context=context
        with trace_context(**context):
            try: return await fn(p,o,*args)
            except Missing: raise HTTPException(404,'Resource not found') from None
            except IntegrationContractError as e: raise HTTPException(409,str(e)) from None
            except Exception: raise HTTPException(503,'Provider operation unavailable; inspect reconciliation before retry') from None
    @r.post(base+'/dispatch',response_model=RouteView)
    async def dispatch(partner_id:str,order_id:str,request:Request,principal=Depends(dependency)):
        return await call(request,principal,partner_id,order_id,operators,service.dispatch,principal.actor_id)
    @r.get(base+'/route',response_model=RouteView)
    async def route(partner_id:str,order_id:str,request:Request,principal=Depends(dependency)):
        return await call(request,principal,partner_id,order_id,readers,service.route)
    def read_handler(kind):
        async def handler(partner_id:str,order_id:str,request:Request,principal=Depends(dependency)):
            return await call(request,principal,partner_id,order_id,readers,service.read,kind)
        handler.__name__='read_'+kind; return handler
    for kind in ('status','shipments','returns'):
        r.add_api_route(base+'/'+kind,read_handler(kind),methods=['GET'])
    def action_handler(kind):
        async def handler(partner_id:str,order_id:str,body:ActionBody,request:Request,principal=Depends(dependency)):
            roles={'FINANCE_ADMIN','SUPER_ADMIN'} if kind=='REFUND' else operators
            authorize(principal,partner_id,roles)
            if not SAFE_ID.fullmatch(body.action_id): raise HTTPException(422,'Invalid action identifier')
            return await call(request,principal,partner_id,order_id,roles,service.action,body.action_id,kind,principal.actor_id)
        handler.__name__='submit_'+kind.lower(); return handler
    for kind,tail in [('CANCEL','cancel'),('REFUND','refunds'),('RETURN','returns')]:
        r.add_api_route(base+'/'+tail,action_handler(kind),methods=['POST'],response_model=ActionView)
    @r.get(base+'/actions',response_model=list[ActionView])
    async def actions(partner_id:str,order_id:str,request:Request,principal=Depends(dependency)):
        return await call(request,principal,partner_id,order_id,readers,service.actions)
    return r
