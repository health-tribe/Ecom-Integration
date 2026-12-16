from test_phase2b_inventory import env
from test_phase2a import run
from connector.phase2b_orders import OrderService,ApprovedOrder,ApprovedLine,ApprovedAction
from connector.phase2a import Conflict,Missing
from connector.integration_contracts import RegistrationService,RegistrationRequest
from connector.admin_api import create_admin_router,AdminPrincipal
from connector.phase2b_shopify import ShopifyOrderProvider
from connector.api_trail import LocalTrail,TrailMiddleware
from unittest.mock import AsyncMock
from types import SimpleNamespace
from fastapi import FastAPI
from fastapi.testclient import TestClient
import pytest,time

@pytest.fixture
def orderenv(env):
    env.svc.clock=time.time
    source=SimpleNamespace(approved_order=AsyncMock(return_value=ApprovedOrder('P1','O1','R1',True,(ApprovedLine('HT1',2,'10.00'),),'INR','20.00')),approved_action=AsyncMock(return_value=ApprovedAction('P1','O1','A1','REFUND',True,'LINE',1,'10.00')))
    provider=SimpleNamespace(dispatch=AsyncMock(return_value={'status':'SUCCEEDED','external_id':'EXT'}),status=AsyncMock(return_value={'status':'PAID'}),shipments=AsyncMock(return_value={'shipments':[]}),returns=AsyncMock(return_value={'returns':[]}),action=AsyncMock(return_value={'status':'SUCCEEDED','external_id':'R1'}))
    calls=[]
    def factory(connection): calls.append(connection.connection_id); return provider
    svc=OrderService(env.a,env.svc,env.repo,source,{'SHOPIFY':factory},allow_test_writes=True)
    return SimpleNamespace(e=env,svc=svc,source=source,provider=provider,calls=calls)
def dispatch(x): return run(x.svc.dispatch('P1','O1','ADMIN'))
def test_central_dispatch_idempotent(orderenv):
    x=orderenv; assert dispatch(x)['status']=='SUCCEEDED'; assert dispatch(x)['external_id']=='EXT'; assert x.provider.dispatch.await_count==1
    assert x.provider.dispatch.call_args.args[1][0]['location_ids']==[]
def test_disabled(orderenv):
    x=orderenv; x.svc.allow_test_writes=False
    with pytest.raises(Conflict): dispatch(x)
    x.provider.dispatch.assert_not_awaited()
def test_uncertain_never_rerouted(orderenv):
    x=orderenv; x.provider.dispatch.return_value={'status':'UNCERTAIN'}; assert dispatch(x)['status']=='UNCERTAIN'; assert dispatch(x)['status']=='UNCERTAIN'; assert x.provider.dispatch.await_count==1
    with pytest.raises(Conflict): run(x.svc.read('P1','O1','status'))
def test_switch_preserves_route(orderenv):
    x=orderenv; dispatch(x); e=x.e; c=run(RegistrationService(e.a.partners,e.repo).register(RegistrationRequest('P1','SHOPIFY','other.myshopify.com'),'A')).connection_id
    run(e.a.lifecycle('P1',c,'SWITCH','A',e.c)); assert run(x.svc.read('P1','O1','status'))=={'status':'PAID'}; assert x.calls[-1]==e.c
    assert run(x.svc.action('P1','O1','A1','REFUND','A'))['status']=='SUCCEEDED'; assert x.calls[-1]==e.c
    assert dispatch(x)['connection_id']==e.c; assert x.provider.dispatch.await_count==1

def test_action_idempotent(orderenv):
    x=orderenv; dispatch(x)
    for _ in range(2): assert run(x.svc.action('P1','O1','A1','REFUND','A'))['external_id']=='R1'
    assert x.provider.action.await_count==1
    assert len(run(x.svc.actions('P1','O1')))==1

def test_cross_partner(orderenv):
    x=orderenv; dispatch(x)
    with pytest.raises(Missing): run(x.svc.route('P2','O1'))

def test_insufficient(orderenv):
    from connector.phase2b_inventory import InventoryEvidence
    x=orderenv; x.e.reader.inventory.return_value=InventoryEvidence(1,True,{},True)
    with pytest.raises(Conflict): dispatch(x)
    x.provider.dispatch.assert_not_awaited()

def test_unallocated_warehouse_blocks(orderenv):
    x=orderenv; e=x.e; run(e.a.mapping('P1',e.c,'WAREHOUSE','A','WH1','L1')); run(e.svc.configure('P1',e.c,'A',{'mode':'AGGREGATED','max_age_seconds':300,'overrides':{},'require_location_allocation':True},0))
    with pytest.raises(Conflict): dispatch(x)
    x.provider.dispatch.assert_not_awaited()

def api(x,role='OPERATIONS_ADMIN',ids=frozenset({'P1'})):
    async def principal(): return AdminPrincipal('A',role,ids)
    e=x.e; app=FastAPI(); app.include_router(create_admin_router(e.a.partners,e.repo,SimpleNamespace(),None,None,admin_dependency=principal,phase2a=e.a,inventory_service=e.svc,order_service=x.svc)); return TestClient(app),app

def test_api_dispatch_and_scope(orderenv):
    x=orderenv; client,app=api(x); base='/api/v1/integration/partners/P1/orders/O1'; assert client.post(base+'/dispatch').status_code==200; assert client.get(base+'/route').json()['external_id']=='EXT'; assert client.get(base.replace('/P1/','/P2/')+'/route').status_code==403; assert client.post(base+'/refunds',json={'action_id':'A1'}).status_code==403
    finance,_=api(x,'FINANCE_ADMIN'); assert finance.post(base+'/refunds',json={'action_id':'A1'}).status_code==200

def test_batch_inventory(orderenv):
    x=orderenv; client,_=api(x); base=f'/api/v1/integration/partners/P1/integrations/{x.e.c}/inventory'; assert client.post(base+'/refresh',json={'sku_ids':['HT1']}).json()[0]['quantity']==12; assert client.post(base+'/refresh',json={'sku_ids':['HT1','HT1']}).status_code==422

def test_shopify_write_default_block(orderenv):
    x=orderenv; c=run(x.e.repo.get_connection('P1',x.e.c)); factory=AsyncMock(); p=ShopifyOrderProvider(c,factory,None,None)
    with pytest.raises(Conflict): run(p.dispatch(x.source.approved_order.return_value,[],'ref','op'))
    factory.assert_not_called()


def test_aggregation_without_allocation(orderenv):
    x=orderenv; e=x.e; run(e.a.mapping('P1',e.c,'WAREHOUSE','A','WH1','L1')); run(e.svc.configure('P1',e.c,'A',{'mode':'AGGREGATED','max_age_seconds':300,'overrides':{}},0))
    assert dispatch(x)['status']=='SUCCEEDED'
    line=x.provider.dispatch.call_args.args[1][0]
    assert line['location_ids']==[] and line['availability_location_ids']==['L1']


def test_shopify_adapter_mock_transport(orderenv,tmp_path):
    import httpx,json
    from dataclasses import replace
    from connector.client import ShopifyClient
    from connector.operations import OperationLedger
    from connector.financial_recovery import FinancialRecovery
    from connector.phase2b_orders import key
    x=orderenv; c=run(x.e.repo.get_connection('P1',x.e.c)); order=replace(x.source.approved_order.return_value,shipping_address={'address1':'Dummy','city':'Test','countryCode':'IN','zip':'000000'})
    ref='HT-TEST-'+key('P1','O1'); ext='gid://shopify/Order/1'; seen=[]
    class Auth:
        shop=c.store_id
        async def get_token(self,http): return 'dummy-test-token'
        async def invalidate(self,token): pass
    def handler(request):
        body=json.loads(request.content); seen.append(body)
        if body['query'].lstrip().startswith('mutation CreateOrder'):
            assert body['variables']['order']['test'] is True
            assert body['variables']['order']['transactions'][0]['gateway']=='Health Tribe Test'
            assert body['variables']['order']['sourceIdentifier']==ref
            assert body['variables']['order']['lineItems'][0]['priceSet']['shopMoney']['amount']=='10.00'
            assert body['variables']['options']['sendReceipt'] is False
            return httpx.Response(200,json={'data':{'orderCreate':{'userErrors':[],'order':{'id':ext}}}})
        if body['query'].lstrip().startswith('query Order'):
            return httpx.Response(200,json={'data':{'order':{'id':ext,'test':True,'sourceIdentifier':ref,'cancelledAt':None,'displayFinancialStatus':'PAID','displayFulfillmentStatus':'UNFULFILLED','totalPriceSet':{'shopMoney':{'amount':'20.00','currencyCode':'INR'}}}}})
        if body['query'].lstrip().startswith('mutation CancelOrder'):
            assert body['variables']['refundMethod']['originalPaymentMethodsRefund'] is False
            return httpx.Response(200,json={'data':{'orderCancel':{'orderCancelUserErrors':[],'job':{'id':'gid://shopify/Job/1','done':False}}}})
        raise AssertionError('Unexpected GraphQL operation')
    trail=LocalTrail(tmp_path/'trail-shopify.sqlite3'); ledger=OperationLedger(tmp_path/'operations.db'); recovery=FinancialRecovery(ledger.db_path,tmp_path/'incidents.db')
    def factory(_): return ShopifyClient(Auth(),transport=httpx.MockTransport(handler),trail=trail)
    p=ShopifyOrderProvider(c,factory,ledger,recovery,allow_test_writes=True)
    lines=[{'external_variant_id':'gid://shopify/ProductVariant/1','quantity':2,'unit_price':'10.00','location_ids':[]}]
    result=run(p.dispatch(order,lines,ref,'OP-MOCK')); assert result['status']=='SUCCEEDED'; assert recovery.get('P1','OP-MOCK')['external_resource_id']==ext
    historical=ShopifyOrderProvider(replace(c,status='DRAINING'),factory,ledger,recovery,allow_test_writes=True)
    assert run(historical.status(ext,ref))['total']=='20.00'
    with pytest.raises(Conflict): run(historical.dispatch(order,lines,ref,'OP-OTHER'))
    action=ApprovedAction('P1','O1','C1','CANCEL',True)
    assert run(historical.action({'partner_id':'P1','order_id':'O1','external_id':ext},action,'OP-CANCEL'))['status']=='CANCELLATION_SUBMITTED'
    assert sum(q['query'].lstrip().startswith('mutation') for q in seen)==2
    with pytest.raises(Conflict): run(historical.status(ext,'wrong'))
    import sqlite3
    with sqlite3.connect(trail.path) as db: ids=[r[0] for r in db.execute('select id from api_transaction_trail')]
    assert ids and 'dummy-test-token' not in json.dumps([trail.get(i) for i in ids])


def test_uncertain_action_blocks_another_action(orderenv):
    x=orderenv; dispatch(x); x.provider.action.return_value={'status':'UNCERTAIN'}
    assert run(x.svc.action('P1','O1','A1','REFUND','A'))['status']=='UNCERTAIN'
    x.source.approved_action.return_value=ApprovedAction('P1','O1','A2','RETURN',True,'FULFILLMENT',1)
    with pytest.raises(Conflict): run(x.svc.action('P1','O1','A2','RETURN','A'))
    assert x.provider.action.await_count==1


def test_dispatch_claim_fences_switch(orderenv):
    x=orderenv; e=x.e
    async def provider(*args):
        with pytest.raises(Conflict): await e.a.lifecycle('P1',e.c,'DEACTIVATE','A')
        return {'status':'SUCCEEDED','external_id':'EXT'}
    x.provider.dispatch.side_effect=provider
    assert dispatch(x)['status']=='SUCCEEDED'
    assert run(e.a.lifecycle('P1',e.c,'DEACTIVATE','A')).status=='DRAINING'
