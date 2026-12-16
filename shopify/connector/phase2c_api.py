"""Restricted monitoring APIs. Python 3.9; no provider calls."""
import time
from typing import Optional, Literal, Any, Dict, List
from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response
from connector.phase2c import Window, MonitoringUnavailable
from connector.api_trail import SAFE_ID
from pydantic import BaseModel

MAX_WINDOW=90*86400

class TransactionRow(BaseModel):
    id: str
    created_at: float
    direction: str
    provider: str
    correlation_id: str
    operation_id: Optional[str] = None
    partner_id: str
    endpoint: str
    http_status: Optional[int] = None
    duration_ms: int
    outcome: str
    expires_at: float

class TransactionDetail(TransactionRow):
    request: Dict[str, Any]
    response: Dict[str, Any]
    method: Optional[str] = None
    operation_name: Optional[str] = None
    query_sha256: Optional[str] = None
    error_type: Optional[str] = None
    connection_id: Optional[str] = None
    order_id: Optional[str] = None
    parent_transaction_id: Optional[str] = None

class TransactionPage(BaseModel):
    items: List[TransactionRow]
    has_more: bool
    next_offset: Optional[int] = None

class FailureView(BaseModel):
    total_failures: int
    by_outcome: Dict[str, int]
    top_endpoint_failures: List[Dict[str, Any]]
    endpoint_limit: int

class ExportView(BaseModel):
    # Metadata-only and detail records use the same envelope. Keep nested body
    # values (including original JSON nulls) exactly as captured.
    items: List[Dict[str, Any]]
    truncated: bool
    payloads_included: bool
    max_payload_bytes: int

class OverviewView(BaseModel):
    as_of: float
    connection_states: Dict[str, int]
    connections: List[Dict[str, str]]
    traffic: Dict[str, Any]
    health_basis: str

class OperationsView(BaseModel):
    as_of: float
    basis: str
    orders_by_state: Dict[str, int]
    catalogue_jobs_by_state: Dict[str, int]
    inventory_observation_count: int
    active_mappings: Dict[str, int]
    webhooks: Dict[str, Any]
    fulfilment: Dict[str, Any]

class ExceptionsView(BaseModel):
    as_of: float
    incidents: Dict[str, Any]
    webhooks: Dict[str, Any]
    order_exceptions: Dict[str, int]
    after_sales_pending: Dict[str, int]
    dispatch_claims: int
    catalogue_exceptions: Dict[str, int]


def window(start: Optional[float]=Query(None,ge=0),end: Optional[float]=Query(None,ge=0),
           provider: Optional[Literal['SHOPIFY','UNIWARE','INTERNAL']]=None,
           direction: Optional[Literal['INBOUND','OUTBOUND']]=None,
           outcome: Optional[Literal['SUCCESS','HTTP_ERROR','TRANSPORT_ERROR','BUSINESS_ERROR','REDIRECT']]=None,
           endpoint: Optional[str]=Query(None,max_length=512),
           operation_id: Optional[str]=Query(None,max_length=200),
           http_status: Optional[int]=Query(None,ge=100,le=599)):
    now=time.time(); end=now if end is None else end; start=max(0,end-86400) if start is None else start
    if not (0<=start<=end<=now+60 and end-start<=MAX_WINDOW and start>=now-MAX_WINDOW-60):
        raise HTTPException(422,'Invalid monitoring time range')
    if operation_id is not None and not SAFE_ID.fullmatch(operation_id): raise HTTPException(422,'Invalid operation ID')
    return Window(start,end,provider,direction,outcome,endpoint,http_status=http_status,operation_id=operation_id)

def create_monitoring_router(service, partners, connections, dependency, authorize):
    r=APIRouter(); base='/partners/{partner_id}/monitoring'; tech={'TECHNICAL_ADMIN','SUPER_ADMIN'}; ops=tech|{'OPERATIONS_ADMIN','FINANCE_ADMIN'}
    async def auth(req,res,principal,p,roles):
        authorize(principal,p,roles)
        if not SAFE_ID.fullmatch(p): raise HTTPException(422,'Invalid partner ID')
        partner = await partners.get_partner(p)
        if partner is None or partner.partner_id != p: raise HTTPException(404,'Partner not found')
        req.state.integration_trail_context={'partner_id':p}
        res.headers['Cache-Control']='no-store'
    async def call(req,res,principal,p,roles,action,*args):
        await auth(req,res,principal,p,roles)
        try: return await service.invoke(p,principal.actor_id,action,*args)
        except MonitoringUnavailable: raise HTTPException(503,'Monitoring data unavailable') from None
    @r.get(base+'/transactions',response_model=TransactionPage)
    async def transactions(partner_id:str,request:Request,response:Response,w:Window=Depends(window),limit:int=Query(50,ge=1,le=100),offset:int=Query(0,ge=0,le=10000),principal=Depends(dependency)):
        return await call(request,response,principal,partner_id,tech,'list_transactions',w,limit,offset)
    @r.get(base+'/transactions/failures',response_model=FailureView)
    async def failures(partner_id:str,request:Request,response:Response,w:Window=Depends(window),principal=Depends(dependency)):
        return await call(request,response,principal,partner_id,tech,'failure_summary',w)
    @r.get(base+'/transactions/export',response_model=ExportView)
    async def export(partner_id:str,request:Request,response:Response,w:Window=Depends(window),limit:int=Query(100,ge=1,le=500),include_payloads:bool=False,principal=Depends(dependency)):
        result=await call(request,response,principal,partner_id,tech,'export',w,min(limit,100) if include_payloads else limit,include_payloads)
        response.headers['Content-Disposition']='attachment; filename="integration-transactions.json"'
        return result
    @r.get(base+'/transactions/{transaction_id}',response_model=TransactionDetail)
    async def detail(partner_id:str,transaction_id:str,request:Request,response:Response,principal=Depends(dependency)):
        authorize(principal,partner_id,tech)
        if not SAFE_ID.fullmatch(transaction_id): raise HTTPException(422,'Invalid transaction ID')
        result=await call(request,response,principal,partner_id,tech,'transaction',transaction_id)
        if result is None: raise HTTPException(404,'Transaction not found')
        return result
    @r.get(base+'/correlations/{correlation_id}',response_model=TransactionPage)
    async def correlation(partner_id:str,correlation_id:str,request:Request,response:Response,limit:int=Query(50,ge=1,le=100),offset:int=Query(0,ge=0,le=10000),principal=Depends(dependency)):
        authorize(principal,partner_id,tech)
        if not SAFE_ID.fullmatch(correlation_id): raise HTTPException(422,'Invalid correlation ID')
        now=time.time(); w=Window(now-MAX_WINDOW-60,now+60,correlation_id=correlation_id)
        return await call(request,response,principal,partner_id,tech,'list_transactions',w,limit,offset)
    @r.get(base+'/dashboard/overview',response_model=OverviewView)
    async def overview(partner_id:str,request:Request,response:Response,w:Window=Depends(window),principal=Depends(dependency)):
        await auth(request,response,principal,partner_id,ops)
        try: return await service.overview(partner_id,principal.actor_id,w,connections)
        except MonitoringUnavailable: raise HTTPException(503,'Monitoring data unavailable') from None
    @r.get(base+'/dashboard/operations',response_model=OperationsView)
    async def operations(partner_id:str,request:Request,response:Response,principal=Depends(dependency)):
        return await call(request,response,principal,partner_id,ops,'operational')
    @r.get(base+'/dashboard/exceptions',response_model=ExceptionsView)
    async def exceptions(partner_id:str,request:Request,response:Response,principal=Depends(dependency)):
        return await call(request,response,principal,partner_id,ops,'exceptions')
    return r
