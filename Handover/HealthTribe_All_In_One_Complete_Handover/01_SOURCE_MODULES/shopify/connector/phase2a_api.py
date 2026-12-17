"""Phase 2A router; mount under existing integration prefix and shared auth."""
from typing import Optional, Literal, List
from fastapi import APIRouter, Depends, HTTPException, Request, Query
from pydantic import BaseModel, Field
from connector.phase2a import Conflict, Missing
from connector.integration_contracts import IntegrationContractError
from connector.api_trail import trace_context, SAFE_ID

class SwitchBody(BaseModel):
    previous_connection_id: str = Field(min_length=1,max_length=200)
class SyncBody(BaseModel):
    mode: Literal['INITIAL','INCREMENTAL']
    job_id: Optional[str] = Field(default=None,max_length=200)
class MappingBody(BaseModel):
    local_id: str = Field(min_length=1,max_length=200)
    external_id: str = Field(min_length=1,max_length=200)
    priority: int = Field(default=0,ge=0,le=1000)
class UpdateMapping(MappingBody):
    expected_version: int = Field(ge=1)


class ConnectionView(BaseModel):
    connection_id: str
    partner_id: str
    provider: str
    store_id: str
    status: str
class ConnectionList(BaseModel):
    connections: List[ConnectionView]
class JobView(BaseModel):
    job_id: str
    mode: Literal['INITIAL','INCREMENTAL']
    status: str
    pages: int
    revision: int
    since: Optional[str] = None
    until: str
    last_error_code: Optional[str] = None
class CatalogueItem(BaseModel):
    external_variant_id: str
    external_product_id: Optional[str] = None
    external_inventory_item_id: Optional[str] = None
    partner_sku: Optional[str] = None
    product_title: Optional[str] = None
    variant_title: Optional[str] = None
    provider_price: Optional[str] = None
    active: bool
    tracked: Optional[bool] = None
class CatalogueView(BaseModel):
    items: List[CatalogueItem]
class LocationView(BaseModel):
    external_location_id: str
    location_name: Optional[str] = None
    active: bool
    fulfils_online_orders: bool
class LocationPage(BaseModel):
    locations: List[LocationView]
    next_cursor: Optional[str] = None
class MappingView(BaseModel):
    mapping_id: str
    connection_id: str
    kind: Literal['SKU','WAREHOUSE']
    local_id: str
    external_id: str
    active: bool
    priority: int
    version: int
class MappingList(BaseModel):
    mappings: List[MappingView]

def public_mapping(m):
    return {'mapping_id':m['id'],'connection_id':m['connection'],'kind':m['kind'],'local_id':m['local'],'external_id':m['external'],'active':bool(m['active']),'priority':m['priority'],'version':m['version']}

def public(c):
    return dict(connection_id=c.connection_id,partner_id=c.partner_id,provider=c.provider,store_id=c.store_id,status=c.status)

def job_public(j):
    return {'job_id':j['id'], **{k:j[k] for k in ('mode','status','pages','revision','since','until','last_error_code')}}


def create_phase2a_router(service, admin_dependency, authorize, readers, operators):
    r=APIRouter(); base='/partners/{partner_id}/integrations'; conn=base+'/{connection_id}'
    async def call(request, principal, partner_id, connection_id, roles, fn, *args):
        authorize(principal,partner_id,roles)
        if not SAFE_ID.fullmatch(partner_id) or (connection_id is not None and not SAFE_ID.fullmatch(connection_id)): raise HTTPException(422,'Invalid identifier')
        context={'partner_id':partner_id}
        if connection_id: context['connection_id']=connection_id
        request.state.integration_trail_context=context
        with trace_context(**context):
            try: return await fn(*args)
            except Missing as exc: raise HTTPException(404,str(exc)) from None
            except IntegrationContractError as exc: raise HTTPException(409,str(exc)) from None
    @r.get(base,response_model=ConnectionList)
    async def list_connections(partner_id:str,request:Request,principal=Depends(admin_dependency)):
        rows=await call(request,principal,partner_id,None,readers,service.list_connections,partner_id); return {'connections':[public(c) for c in rows]}
    def lifecycle_route(action):
        async def endpoint(partner_id:str,connection_id:str,request:Request,principal=Depends(admin_dependency)):
            c=await call(request,principal,partner_id,connection_id,operators,service.lifecycle,partner_id,connection_id,action,getattr(principal,"actor_id",None)); return public(c)
        endpoint.__name__=action.lower()+'_connection'; return endpoint
    for action in ('ACTIVATE','DEACTIVATE'):
        r.add_api_route(conn+'/'+action.lower(),lifecycle_route(action),methods=['POST'],response_model=ConnectionView)
    @r.post(conn+'/switch',response_model=ConnectionView)
    async def switch(partner_id:str,connection_id:str,body:SwitchBody,request:Request,principal=Depends(admin_dependency)):
        c=await call(request,principal,partner_id,connection_id,operators,service.lifecycle,partner_id,connection_id,'SWITCH',getattr(principal,"actor_id",None),body.previous_connection_id); return public(c)
    @r.post(conn+'/catalogue/sync',response_model=JobView)
    async def sync(partner_id:str,connection_id:str,body:SyncBody,request:Request,principal=Depends(admin_dependency)):
        j=await call(request,principal,partner_id,connection_id,operators,service.sync,partner_id,connection_id,getattr(principal,"actor_id",None),body.mode,body.job_id); return job_public(j)
    @r.get(conn+'/catalogue/sync/{job_id}',response_model=JobView)
    async def sync_status(partner_id:str,connection_id:str,job_id:str,request:Request,principal=Depends(admin_dependency)):
        return job_public(await call(request,principal,partner_id,connection_id,readers,service.job,partner_id,connection_id,job_id))
    @r.get(conn+'/catalogue',response_model=CatalogueView)
    async def catalogue(partner_id:str,connection_id:str,request:Request,offset:int=Query(0,ge=0),limit:int=Query(50,ge=1,le=100),principal=Depends(admin_dependency)):
        return {'items':await call(request,principal,partner_id,connection_id,readers,service.catalogue,partner_id,connection_id,offset,limit)}
    @r.get(conn+'/locations',response_model=LocationPage)
    async def locations(partner_id:str,connection_id:str,request:Request,cursor:Optional[str]=Query(None,max_length=4096),principal=Depends(admin_dependency)):
        return await call(request,principal,partner_id,connection_id,readers,service.locations,partner_id,connection_id,cursor)
    def mapping_routes(kind,path):
        async def listing(partner_id:str,connection_id:str,request:Request,offset:int=Query(0,ge=0),limit:int=Query(50,ge=1,le=100),principal=Depends(admin_dependency)):
            return {'mappings':[public_mapping(m) for m in await call(request,principal,partner_id,connection_id,readers,service.mappings,partner_id,connection_id,kind,offset,limit)]}
        async def create(partner_id:str,connection_id:str,body:MappingBody,request:Request,principal=Depends(admin_dependency)):
            authorize(principal,partner_id,operators)
            if not SAFE_ID.fullmatch(body.local_id) or not SAFE_ID.fullmatch(body.external_id): raise HTTPException(422,'Invalid identifier')
            return public_mapping(await call(request,principal,partner_id,connection_id,operators,service.mapping,partner_id,connection_id,kind,getattr(principal,"actor_id",None),body.local_id,body.external_id,None,None,body.priority))
        async def update(partner_id:str,connection_id:str,mapping_id:str,body:UpdateMapping,request:Request,principal=Depends(admin_dependency)):
            authorize(principal,partner_id,operators)
            if not SAFE_ID.fullmatch(body.local_id) or not SAFE_ID.fullmatch(body.external_id): raise HTTPException(422,'Invalid identifier')
            return public_mapping(await call(request,principal,partner_id,connection_id,operators,service.mapping,partner_id,connection_id,kind,getattr(principal,"actor_id",None),body.local_id,body.external_id,mapping_id,body.expected_version,body.priority))
        async def deactivate(partner_id:str,connection_id:str,mapping_id:str,request:Request,expected_version:int=Query(...,ge=1),principal=Depends(admin_dependency)):
            return public_mapping(await call(request,principal,partner_id,connection_id,operators,service.mapping,partner_id,connection_id,kind,getattr(principal,"actor_id",None),None,None,mapping_id,expected_version,0,True))
        for name,method,fn,tail in [('list','GET',listing,''),('create','POST',create,''),('update','PUT',update,'/{mapping_id}'),('deactivate','DELETE',deactivate,'/{mapping_id}')]:
            fn.__name__=name+'_'+kind.lower(); r.add_api_route(conn+path+tail,fn,methods=[method],status_code=201 if name=='create' else 200,response_model=MappingList if name=='list' else MappingView)
    mapping_routes('SKU','/sku-mappings'); mapping_routes('WAREHOUSE','/warehouse-mappings')
    return r
