"""Offline cross-module acceptance tests. All Shopify traffic uses MockTransport.
No live resources, Keychain reads or project database access.
"""
import base64
import hashlib
import hmac
import json
import os
import socket
import time
from pathlib import Path
from types import SimpleNamespace
from urllib.parse import parse_qs, urlsplit
from unittest.mock import AsyncMock

import httpx
import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient
from connector.admin_api import AdminPrincipal, create_admin_router, deny_access
from connector.api_trail import LocalTrail, TrailMiddleware, payload
from connector.client import ShopifyClient
from connector.financial_recovery import FinancialRecovery
from connector.incidents import IncidentManager
from connector.lifecycle_projection import LifecycleProjection
from connector.merchant_auth import MerchantOfflineAuth
from connector.operations import OperationLedger
from connector.phase2a import Phase2AService
from connector.phase2a_shopify import ShopifyReadProvider
from connector.phase2b_inventory import InventoryService
from connector.phase2b_local import LocalPhase2BRepository
from connector.phase2b_orders import ApprovedAction, ApprovedLine, ApprovedOrder, OrderService, key
from connector.phase2b_shopify import ShopifyOrderProvider
from connector.phase2c import MonitoringService
from connector.phase2c_local import LocalMonitoringRepository
from connector.phase4 import LocalAutomation
from test_phase2a import Partners, Masters, run
from test_merchant_admin import oauth, callback_params, SHOP
from webhook_receiver import create_app

P = '/api/v1/integration/partners/P1'
MON = P + '/monitoring'
O = P + '/orders/O1'
V = 'gid://shopify/ProductVariant/1'
L = 'gid://shopify/Location/1'
EXT = 'gid://shopify/Order/1'
REF = 'HT-TEST-' + key('P1', 'O1')

@pytest.fixture(autouse=True)
def no_external_network(monkeypatch):
    old = socket.socket.connect
    def guard(sock, address):
        if sock.family in (socket.AF_INET, socket.AF_INET6):
            raise AssertionError('External network forbidden in final acceptance tests')
        return old(sock, address)
    monkeypatch.setattr(socket.socket, 'connect', guard)

@pytest.fixture
def journey(tmp_path, oauth):
    trail = LocalTrail(tmp_path/'trail.db')
    inbox = tmp_path/'webhooks.db'
    webhook_app = create_app('synthetic-webhook-secret', inbox, [SHOP, 'second.myshopify.com'], trail=trail)
    repo = LocalPhase2BRepository(tmp_path/'journey.phase2a.sqlite3', webhook_db=inbox)
    partners = Partners()
    incident = IncidentManager(tmp_path/'incidents.db')
    projection = LifecycleProjection(inbox)
    ledger = OperationLedger(tmp_path/'ledger.db')
    recovery = FinancialRecovery(ledger.db_path, tmp_path/'incidents.db')
    oauth.trail = trail
    state = dict(quantity=12, variant_price='649.00', fail_write=False, cancelled=False, orders=0, cancels=0, refunds=0, returns=0, delivered=False, read_calls=0)
    seen = []
    loc = dict(id=L, name='Dummy warehouse', isActive=True, fulfillsOnlineOrders=True)
    def handle(request):
        assert request.url.host in (SHOP, 'second.myshopify.com')
        assert request.url.path == '/admin/api/2026-10/graphql.json'
        b = json.loads(request.content)
        q, vs = b['query'].lstrip(), b['variables']
        name = q.split('(')[0].split('{')[0].strip()
        seen.append((request.url.host, name))
        pi = {'hasNextPage':False,'endCursor':None}
        if q.startswith('query VerifyMerchant'):
            data = {'shop':{'id':'gid://shopify/Shop/1','myshopifyDomain':request.url.host},'currentAppInstallation':{'accessScopes':[{'handle':'write_orders'}]}}
        elif q.startswith(('query Catalogue(', 'query CatalogueIncremental(')):
            data = {'productVariants':{'nodes':[dict(id=V, title='Dummy variant', sku='PARTNER-001', price=state['variant_price'], inventoryQuantity=state['quantity'], product={'id':'gid://shopify/Product/1','title':'Dummy product','status':'ACTIVE'}, inventoryItem={'id':'gid://shopify/InventoryItem/1','tracked':True})],'pageInfo':pi}}
        elif q.startswith('query IntegrationLocations'):
            data = {'locations':{'nodes':[loc],'pageInfo':pi}}
        elif q.startswith('query IntegrationLocation('):
            assert vs['id']==L
            data = {'location':loc}
        elif q.startswith('query Inventory'):
            state['read_calls']+=1
            assert vs['id']==V
            data = {'productVariant':dict(id=V, sku='PARTNER-001', price=state['variant_price'], inventoryQuantity=state['quantity'], inventoryItem={'id':'gid://shopify/InventoryItem/1','tracked':True,'inventoryLevels':{'nodes':[{'location':loc,'quantities':[{'name':'available','quantity':4}]}],'pageInfo':pi}})}
        elif q.startswith('mutation CreateOrder'):
            state['orders']+=1
            assert vs['order']['test'] is True
            assert vs['order']['sourceIdentifier']==REF
            assert vs['order']['lineItems'][0]['variantId']==V
            assert vs['order']['lineItems'][0]['priceSet']['shopMoney']['amount']=='10.00'
            assert vs['options']['sendReceipt'] is False
            if state['fail_write']:
                raise httpx.ReadTimeout('synthetic timeout', request=request)
            data = {'orderCreate':{'order':{'id':EXT},'userErrors':[]}}
        elif q.startswith('query Order('):
            data={'order':{'id':EXT,'test':True,'sourceIdentifier':REF,'cancelledAt':None if not state['cancelled'] else '2026-12-15T00:00:00Z','displayFinancialStatus':'PAID','displayFulfillmentStatus':'PARTIALLY_FULFILLED' if state['delivered'] else 'UNFULFILLED','totalPriceSet':{'shopMoney':{'amount':'20.00','currencyCode':'INR'}},'totalReceivedSet':{'shopMoney':{'amount':'20.00'}},'totalRefundedSet':{'shopMoney':{'amount':'10.00' if state['refunds'] else '0.00'}},'lineItems':{'nodes':[{'id':'gid://shopify/LineItem/1','quantity':2}],'pageInfo':pi}}}
        elif q.startswith('query Shipments('):
            data={'order':{'id':EXT,'fulfillments':[{'id':'gid://shopify/Fulfillment/1','status':'SUCCESS','displayStatus':'DELIVERED' if state['delivered'] else 'IN_TRANSIT','totalQuantity':1,'trackingInfo':[{'company':'Dummy courier','number':'DUMMY-TRACKING','url':'https://example.test/tracking'}]}]}}
        elif q.startswith('query Payment('):
            data={'order':{'test':True,'transactions':[{'id':'gid://shopify/OrderTransaction/1','kind':'SALE','status':'SUCCESS','gateway':'Health Tribe Test','test':True,'amountSet':{'shopMoney':{'amount':'20.00','currencyCode':'INR'}}}]}}
        elif q.startswith('query ReturnEligibility('):
            data={'returnableFulfillments':{'nodes':[{'fulfillment':{'id':'gid://shopify/Fulfillment/1','displayStatus':'DELIVERED' if state['delivered'] else 'IN_TRANSIT'},'returnableFulfillmentLineItems':{'nodes':[{'quantity':1,'fulfillmentLineItem':{'id':'gid://shopify/FulfillmentLineItem/1'}}],'pageInfo':pi}}],'pageInfo':pi}}
        elif q.startswith('mutation CreateRefund('):
            state['refunds']+=1
            assert vs['input']['notify'] is False and vs['input']['allowOverRefunding'] is False
            assert vs['input']['refundLineItems'][0]['restockType']=='NO_RESTOCK'
            assert vs['input']['transactions'][0]['gateway']=='Health Tribe Test' and vs['input']['transactions'][0]['amount']=='10.00'
            data={'refundCreate':{'refund':{'id':'gid://shopify/Refund/1'},'userErrors':[]}}
        elif q.startswith('mutation CreateReturn('):
            state['returns']+=1
            assert vs['input']['notifyCustomer'] is False and vs['input']['returnLineItems'][0]['quantity']==1
            data={'returnCreate':{'return':{'id':'gid://shopify/Return/1'},'userErrors':[]}}
        elif q.startswith('query Returns('):
            data={'order':{'id':EXT,'returns':{'nodes':[{'id':'gid://shopify/Return/1','status':'OPEN','totalQuantity':1}] if state['returns'] else [],'pageInfo':pi}}}
        elif q.startswith('mutation CancelOrder'):
            state['cancels']+=1
            assert vs['refundMethod']['originalPaymentMethodsRefund'] is False
            data={'orderCancel':{'orderCancelUserErrors':[],'job':{'id':'gid://shopify/Job/1','done':False}}}
        else:
            raise AssertionError('Unexpected mock operation: '+name)
        return httpx.Response(200, json={'data':data}, headers={'X-Shopify-API-Version':'2026-10'})
    def read_client(auth): return ShopifyClient(auth,transport=httpx.MockTransport(handle),trail=trail)
    readers = {'SHOPIFY':lambda c: ShopifyReadProvider(c,oauth,read_client)}
    service = Phase2AService(partners,repo,repo,Masters(),readers)
    clock = [time.time()]
    stock = InventoryService(service,repo,clock=lambda:clock[0])
    source = SimpleNamespace(approved_order=AsyncMock(return_value=ApprovedOrder('P1','O1','rev-1',True,(ApprovedLine('HT1',2,'10.00'),),'INR','20.00',{'address1':'Synthetic address','city':'Dummy','countryCode':'IN','zip':'000000'})), approved_action=AsyncMock(return_value=ApprovedAction('P1','O1','A1','CANCEL',True,restock=True)))
    def order_provider(c): return ShopifyOrderProvider(c, lambda conn:read_client(MerchantOfflineAuth(oauth,conn)),ledger,recovery,allow_test_writes=True)
    orders=OrderService(service,stock,repo,source,{'SHOPIFY':order_provider},allow_test_writes=True)
    monitoring=MonitoringService(LocalMonitoringRepository(trail,repo,incident,inbox,projection),trail)
    def app(role='SUPER_ADMIN',scope=frozenset({'P1'}),auth=True):
        async def principal(): return AdminPrincipal('FINAL-QA',role,scope)
        a=FastAPI(title='Health Tribe Integration Admin',version='1.1.0')
        a.add_middleware(TrailMiddleware,trail=trail)
        a.include_router(create_admin_router(partners,repo,oauth,incident,None,admin_dependency=principal if auth else deny_access,phase2a=service,inventory_service=stock,order_service=orders,monitoring_service=monitoring))
        return a
    a=app()
    c=TestClient(a,base_url='https://integration.example.test',follow_redirects=False)
    captured=[]
    def req(method,path,body=None,expected=200,client=c,record=True):
        kwargs={} if body is None else {'json':body}
        r=client.request(method,path,**kwargs)
        assert r.status_code==expected,(method,path,r.status_code,r.text[:500])
        if record:
            captured.append({'method':method,'path':urlsplit(path).path,'status':r.status_code,'request':payload(json.dumps(body).encode()) if body is not None else payload(b''),'response':payload(r.content)})
        return r.json() if r.content and 'application/json' in r.headers.get('content-type','') else r
    def onboard(shop=SHOP,activate=True):
        x=req('POST',P+'/integrations',{'provider':'SHOPIFY','store_id':shop},201)
        base=P+'/integrations/'+x['connection_id']
        invite=req('POST',base+'/authorize',record=False)['authorization_url']
        start=c.get(urlsplit(invite).path+'?'+urlsplit(invite).query)
        assert start.status_code==302
        st=parse_qs(urlsplit(start.headers['location']).query)['state'][0]
        cb=c.get('/api/v1/integration/oauth/shopify/callback',params=callback_params(st,shop))
        assert cb.status_code==200,cb.text
        assert cb.json()['connection_id']==x['connection_id']
        assert 'synthetic-access-token' not in cb.text
        assert req('POST',base+'/verify')['verification']=='PASSED'
        if activate: assert req('POST',base+'/activate')['status']=='ACTIVE'
        return base,x['connection_id']
    def import_map(base):
        j=req('POST',base+'/catalogue/sync',{'mode':'INITIAL'})
        assert j['status']=='COMPLETE'
        assert req('GET',base+'/catalogue/sync/'+j['job_id'])['status']=='COMPLETE'
        assert req('GET',base+'/catalogue')['items'][0]['external_variant_id']==V
        m=req('POST',base+'/sku-mappings',{'local_id':'HT1','external_id':V},201)
        assert m['active']
    def webhook(valid=True,delivery='QA-1',shop=SHOP):
        body=json.dumps({'inventory_item_id':1,'location_id':1,'available':state['quantity'],'updated_at':'2026-12-15T00:00:00Z'}).encode()
        sig=base64.b64encode(hmac.new(b'synthetic-webhook-secret',body,hashlib.sha256).digest()).decode() if valid else 'invalid'
        with TestClient(webhook_app) as w:
            return w.post('/webhooks/shopify',content=body,headers={'X-Shopify-Hmac-Sha256':sig,'X-Shopify-Shop-Domain':shop,'X-Shopify-Webhook-Id':delivery,'X-Shopify-Topic':'inventory_levels/update','X-Shopify-API-Version':'2026-10'})
    yield SimpleNamespace(req=req,onboard=onboard,import_map=import_map,state=state,seen=seen,repo=repo,service=service,stock=stock,orders=orders,source=source,ledger=ledger,recovery=recovery,clock=clock,app=app,admin=a,webhook_app=webhook_app,webhook=webhook,trail=trail)
    # Export only synthetic fixtures, not a real environment or OAuth redirects/cookies.
    dest=os.getenv('HT_FINAL_EVIDENCE_DIR')
    if dest:
        p=Path(dest); p.mkdir(parents=True,exist_ok=True)
        name=os.environ.get('PYTEST_CURRENT_TEST','final').split('::')[-1].split(' ')[0]
        (p/(name+'.json')).write_text(json.dumps(captured,indent=2))
        with trail.connect() as db:
            ids=[row[0] for row in db.execute("SELECT id FROM api_transaction_trail WHERE direction='OUTBOUND' ORDER BY created_at,id")]
        outbound=[]
        for id in ids:
            r=trail.get(id)
            outbound.append({k:r[k] for k in ('id','direction','provider','endpoint','method','context','operation_name','http_status','outcome','request','response') if k in r})
        (p/(name+'.trail.json')).write_text(json.dumps(outbound,indent=2))
        (p/'OPENAPI_ADMIN.json').write_text(json.dumps(a.openapi(),indent=2))
        (p/'OPENAPI_WEBHOOK.json').write_text(json.dumps(webhook_app.openapi(),indent=2))
    c.close()

def test_full_http_order_journey(journey):
    j=journey; b,c=j.onboard(); j.import_map(b)
    assert j.req('GET',b+'/warehouse-mappings')['mappings']==[]
    assert j.req('GET',b+'/inventory/configuration')['mode']=='CENTRAL'
    assert j.req('POST',b+'/inventory/skus/HT1/refresh')['quantity']==12
    route=j.req('POST',O+'/dispatch'); assert route['status']=='SUCCEEDED' and route['external_id']==EXT
    assert j.req('POST',O+'/dispatch')['external_id']==EXT and j.state['orders']==1
    assert j.req('GET',O+'/status')['total']=='20.00'
    new,new_id=j.onboard('second.myshopify.com',activate=False)
    assert j.req('POST',new+'/switch',{'previous_connection_id':c})['status']=='ACTIVE'
    assert j.req('GET',O+'/route')['connection_id']==c
    assert j.req('GET',O+'/status')['total']=='20.00' and j.seen[-1][0]==SHOP
    result=j.req('POST',O+'/cancel',{'action_id':'A1'})
    assert result['status']=='CANCELLATION_SUBMITTED' and j.state['cancels']==1
    assert j.req('POST',O+'/cancel',{'action_id':'A1'})==result and j.state['cancels']==1
    assert j.req('GET',O+'/actions')[0]['kind']=='CANCEL'
    rows=j.req('GET',MON+'/transactions?direction=OUTBOUND&limit=100')['items']
    assert rows
    # Inspect the actual stored sanitized JSON, not a fabricated fixture.
    detail=None
    for row in rows:
        v=j.req('GET',MON+'/transactions/'+row['id'])
        if v.get('operation_name')=='CreateOrder': detail=v; break
    assert detail is not None
    encoded=json.dumps(detail)
    assert 'Synthetic address' not in encoded and 'synthetic-access-token' not in encoded
    assert detail['request']['body']['variables']['order']['lineItems'][0]['quantity']==2
    assert j.req('GET',MON+'/dashboard/overview')['connection_states']=={'ACTIVE':1,'DRAINING':1}

def test_warehouse_optional_then_opt_in(journey):
    j=journey; b,c=j.onboard(); j.import_map(b)
    assert j.req('POST',b+'/inventory/skus/HT1/refresh')['quantity']==12
    assert j.req('GET',b+'/locations')['locations'][0]['external_location_id']==L
    m=j.req('POST',b+'/warehouse-mappings',{'local_id':'WH1','external_id':L},201)
    j.req('PUT',b+'/inventory/configuration',{'mode':'AGGREGATED','expected_version':0})
    assert j.req('POST',b+'/inventory/skus/HT1/refresh')['quantity']==4
    assert j.req('POST',O+'/dispatch')['status']=='SUCCEEDED'
    j.req('PUT',b+'/inventory/configuration',{'mode':'CENTRAL','expected_version':1})
    j.req('DELETE',b+'/warehouse-mappings/'+m['mapping_id']+'?expected_version=1')
    assert j.req('POST',b+'/inventory/skus/HT1/refresh')['quantity']==12

def test_webhook_scheduler_restart_http(journey):
    j=journey; b,c=j.onboard(); j.import_map(b)
    worker=LocalAutomation(j.service,j.stock,clock=lambda:j.clock[0]); run(worker.configure('P1',c,'FINAL-QA','INVENTORY',30,'HT1'))
    assert run(worker.tick())[0]['status']=='SUCCESS'
    assert j.req('GET',b+'/inventory/skus/HT1')['quantity']==12
    assert j.webhook(valid=False).status_code==401
    assert j.req('GET',b+'/inventory/skus/HT1')['quantity']==12
    j.state['quantity']=8
    assert j.webhook().json()=={'received':True,'duplicate':False}
    assert j.webhook().json()['duplicate'] is True
    assert j.req('GET',b+'/inventory/skus/HT1')['status']=='UNKNOWN'
    j.clock[0]+=31
    restarted=LocalAutomation(j.service,j.stock,clock=lambda:j.clock[0]); assert run(restarted.tick())[0]['status']=='SUCCESS'
    assert j.req('GET',b+'/inventory/skus/HT1')['quantity']==8
    assert j.req('GET',MON+'/dashboard/operations')['inventory_observation_count']==1

def test_uncertain_write_never_replayed_after_switch(journey):
    j=journey; b,c=j.onboard(); j.import_map(b); j.state['fail_write']=True
    first=j.req('POST',O+'/dispatch'); assert first['status']=='UNCERTAIN'
    route=j.req('GET',O+'/route'); assert route['status']=='UNCERTAIN' and route['external_id'] is None
    assert j.state['orders']==1
    errors=j.req('GET',MON+'/transactions?direction=INBOUND&outcome=BUSINESS_ERROR')['items']
    assert any(r['endpoint'].endswith('/dispatch') and r['http_status']==200 for r in errors)
    new,n=j.onboard('second.myshopify.com',activate=False)
    assert j.req('POST',new+'/switch',{'previous_connection_id':c})['status']=='ACTIVE'
    j.state['fail_write']=False
    assert j.req('POST',O+'/dispatch')['connection_id']==c
    assert j.state['orders']==1
    j.req('GET',O+'/status',expected=409)

def test_incremental_and_security_boundary(journey):
    j=journey; b,c=j.onboard(); j.import_map(b); j.state['variant_price']='699.00'
    assert j.req('POST',b+'/catalogue/sync',{'mode':'INCREMENTAL'})['status']=='COMPLETE'
    assert j.req('GET',b+'/catalogue')['items'][0]['provider_price']=='699.00'
    # Explicitly verify that checkout price is not replaced by partner price.
    assert j.req('POST',O+'/dispatch')['status']=='SUCCEEDED'
    with TestClient(j.app(scope=frozenset({'P2'}))) as outsider:
        for path in [b+'/catalogue',b+'/inventory/skus/HT1',O+'/route',MON+'/transactions']:
            j.req('GET',path,expected=403,client=outsider)
    with TestClient(j.app(auth=False)) as anonymous:
        for path in [b+'/catalogue',b+'/inventory/skus/HT1',O+'/route',MON+'/transactions']:
            j.req('GET',path,expected=401,client=anonymous)
    with TestClient(j.app(role='CUSTOMER_CARE')) as restricted:
        j.req('POST',O+'/dispatch',expected=403,client=restricted)
        j.req('GET',MON+'/transactions',expected=403,client=restricted)

def test_openapi_and_no_new_public_mutation_controls(journey):
    j=journey
    methods={'get','post','put','patch','delete','options','head','trace'}
    admin=j.admin.openapi(); webhook=j.webhook_app.openapi()
    routes=[(p,m) for p,op in admin['paths'].items() for m in op if m in methods]
    assert len(routes)==49
    assert sum(m in methods for op in webhook['paths'].values() for m in op)==2
    assert len(set(routes))==49
    assert not any('/scheduler' in p or '/quarantine' in p for p,_ in routes)
    assert all('operationId' in admin['paths'][p][m] for p,m in routes)


def test_denied_admin_body_is_metadata_only(journey):
    j=journey
    with TestClient(j.app(auth=False)) as anonymous:
        r=anonymous.post(P+'/integrations',json={'provider':'SHOPIFY','store_id':'PRIVATE-UNAUTHORISED-INPUT'})
        assert r.status_code==401
    with j.trail.connect() as c:
        ids=[row[0] for row in c.execute("SELECT id FROM api_transaction_trail WHERE http_status=401")]
    assert ids
    for id in ids:
        record=j.trail.get(id)
        assert record['request']['capture']==record['response']['capture']=='METADATA_ONLY'
        assert 'PRIVATE-UNAUTHORISED-INPUT' not in json.dumps(record)


def test_read_only_live_probe_transport_gate():
    from final_live_read import ReadOnlyTransport,STORE,VERSION,VERIFY
    calls=[]
    def handler(r):
        calls.append(r.url.path)
        return httpx.Response(200,json={'data':{}},headers={'X-Shopify-API-Version':VERSION})
    async def check():
        stats={'auth_calls':0,'graphql_calls':0,'version_confirmed':False}
        async with httpx.AsyncClient(transport=ReadOnlyTransport(httpx.MockTransport(handler),stats)) as c:
            url=f'https://{STORE}/admin/api/{VERSION}/graphql.json'
            for bad in [
                'mutation CreateOrder { orderCreate { order { id } } }',
                VERIFY+' mutation Other { x }',
                'query Unreviewed { customers(first:10) { nodes { id } } }',
            ]:
                with pytest.raises(RuntimeError): await c.post(url,json={'query':bad,'variables':{}})
            with pytest.raises(RuntimeError): await c.post(url.replace(STORE,'other.myshopify.com'),json={'query':VERIFY,'variables':{}})
            assert not calls
            assert (await c.post(url,json={'query':VERIFY,'variables':{}})).status_code==200
            assert stats['graphql_calls']==1 and stats['version_confirmed']
        from final_live_read import allowed_queries
        from connector.commerce import ShopifyCommerce
        class Capture:
            async def graphql(self, query, variables=None):
                assert query in allowed_queries()
                return {'productVariants':{},'productVariant':{},'order':{'id':'gid://shopify/Order/1','returns':{}}}
        commerce=ShopifyCommerce(Capture())
        await commerce.get_catalogue_page()
        await commerce.get_inventory('gid://shopify/ProductVariant/1')
        await commerce.get_order('gid://shopify/Order/1')
        await commerce.get_shipments('gid://shopify/Order/1')
        await commerce.get_returns('gid://shopify/Order/1')

    run(check())


def test_partial_fulfilment_refund_return_http(journey):
    j=journey; b,c=j.onboard(); j.import_map(b)
    assert j.req('POST',O+'/dispatch')['status']=='SUCCEEDED'
    assert j.req('GET',O+'/shipments')['shipments'][0]['quantity']==1
    # No refund or return reaches a real payment gateway. The transport is mocked.
    j.state['delivered']=True
    assert j.req('GET',O+'/status')['fulfilment_status']=='PARTIALLY_FULFILLED'
    j.source.approved_action.return_value=ApprovedAction('P1','O1','A-REFUND','REFUND',True,'gid://shopify/LineItem/1',1,'10.00')
    r=j.req('POST',O+'/refunds',{'action_id':'A-REFUND'})
    assert r['status']=='SUCCEEDED' and r['external_id']=='gid://shopify/Refund/1'
    assert j.req('POST',O+'/refunds',{'action_id':'A-REFUND'})==r and j.state['refunds']==1
    j.source.approved_action.return_value=ApprovedAction('P1','O1','A-RETURN','RETURN',True,'gid://shopify/FulfillmentLineItem/1',1)
    r=j.req('POST',O+'/returns',{'action_id':'A-RETURN'})
    assert r['status']=='SUCCEEDED' and r['external_id']=='gid://shopify/Return/1'
    assert j.req('POST',O+'/returns',{'action_id':'A-RETURN'})==r and j.state['returns']==1
    assert j.req('GET',O+'/returns')['returns'][0]['quantity']==1
    assert {x['kind'] for x in j.req('GET',O+'/actions')}=={'RETURN','REFUND'}
