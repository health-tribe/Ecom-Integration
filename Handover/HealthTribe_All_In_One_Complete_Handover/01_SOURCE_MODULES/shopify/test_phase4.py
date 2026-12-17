from test_phase2b_inventory import env, refresh
from test_phase2b_orders import orderenv
from test_phase3a import inbox, event
from test_phase2a import run, Page
from connector.phase4 import LocalAutomation, worker_guard
from connector.phase4_recovery import quarantine_abandoned, after_sales_evidence
from connector.phase2a import Conflict
from connector.operations import OperationLedger
from connector.api_trail import LocalTrail, TrailTransport, trace_context, sanitize
from types import SimpleNamespace
from unittest.mock import Mock
import httpx, pytest

def worker(e): return LocalAutomation(e.a,e.svc,clock=lambda:e.now[0])
def config(e,w,kind='INVENTORY',sku='HT1',enabled=True): return run(w.configure('P1',e.c,'ADMIN',kind,30,sku,enabled))
def test_inventory_restart(env):
    w=worker(env); config(env,w); assert run(w.tick())[0]['status']=='SUCCESS'; assert env.reader.inventory.await_count==1
    assert run(worker(env).tick())==[]; env.now[0]+=31; assert run(worker(env).tick())[0]['status']=='SUCCESS'; assert env.reader.inventory.await_count==1

def test_webhook_refresh(env,inbox):
    w=worker(env); config(env,w); run(w.tick()); event(inbox); env.now[0]+=31; run(worker(env).tick()); assert env.reader.inventory.await_count==2

def test_catalogue_checkpoint(env):
    w=worker(env); config(env,w,'CATALOGUE',''); env.reader.pages={None:Page(env.reader.items,True,'next'),'next':Page(env.reader.items,False,None)}
    assert run(w.tick())[0]['status']=='CONTINUE'; env.now[0]+=1; assert run(worker(env).tick())[0]['status']=='SUCCESS'; assert env.reader.calls[-1][0]=='next'

def test_backoff(env):
    w=worker(env); config(env,w,'CATALOGUE',''); env.reader.fail=True; assert run(w.tick())[0]['status']=='FAILED'; env.now[0]+=30; assert run(w.tick())==[]; env.now[0]+=30; env.reader.fail=False; assert run(w.tick())[0]['status']=='SUCCESS'

def test_lock(env):
    w=worker(env); config(env,w)
    with worker_guard(env.repo.path),pytest.raises(Conflict): run(w.tick())

def test_deactivate(env):
    w=worker(env); config(env,w); run(env.a.lifecycle('P1',env.c,'DEACTIVATE','ADMIN')); assert run(w.tick())==[]

def test_config_isolation(env):
    w=worker(env)
    with pytest.raises(Exception): run(w.configure('P2',env.c,'ADMIN','INVENTORY',30,'HT1'))
    with pytest.raises(ValueError): run(w.configure('P1',env.c,'ADMIN','INVENTORY',0,'HT1'))
    config(env,w); config(env,w,enabled=False); assert run(w.tick())==[]

def test_quarantine(tmp_path):
    ledger=OperationLedger(tmp_path/'operations.db'); args=('P1','SHOPIFY','OP1','CREATE_ORDER',{'shop':'test.myshopify.com'})
    ledger.claim(*args)
    with pytest.raises(Conflict): quarantine_abandoned(ledger,'P1','SHOPIFY','OP1','ADMIN')
    with pytest.raises(Conflict): quarantine_abandoned(ledger,'P2','SHOPIFY','OP1','ADMIN',writers_stopped=True)
    assert quarantine_abandoned(ledger,'P1','SHOPIFY','OP1','ADMIN',writers_stopped=True)['changed']
    assert ledger.claim(*args)['status']=='UNCERTAIN'; assert not ledger.claim(*args)['claimed']
    assert not quarantine_abandoned(ledger,'P1','SHOPIFY','OP1','ADMIN',writers_stopped=True)['changed']

def test_unknown_action_evidence():
    r=Mock(); r.get.return_value=dict(partner_id='P1',operation_id='O',operation_type='CREATE_REFUND',execution_status='UNCERTAIN',recovery_status='PENDING',external_resource_id=None)
    assert after_sales_evidence(r,'P1','O')['requires_review']; assert not after_sales_evidence(r,'P1','O')['retry_allowed']
    with pytest.raises(Conflict): after_sales_evidence(r,'P2','O')

def test_retention(tmp_path):
    from test_api_trail import call
    t=LocalTrail(tmp_path/'t.db',success_days=2,failure_days=5)
    call(t,lambda r:httpx.Response(200,json={'data':{}})); call(t,lambda r:httpx.Response(500,json={}))
    with t.connect() as c:
        days={round((r[0]-r[1])/86400) for r in c.execute('SELECT expires_at,created_at FROM api_transaction_trail')}
    assert days=={2,5}
    with pytest.raises(ValueError): LocalTrail(tmp_path/'bad.db',success_days=5,failure_days=2)

def test_bound_attribution(tmp_path):
    from test_api_trail import records
    t=LocalTrail(tmp_path/'t.db'); conn=SimpleNamespace(partner_id='P1',connection_id='C1',provider='SHOPIFY',store_id='test.myshopify.com')
    async def execute():
        async with httpx.AsyncClient(transport=TrailTransport(t,httpx.MockTransport(lambda r:httpx.Response(200,json={})),connection=conn)) as c:
            with trace_context(partner_id='P2',connection_id='C2'):
                await c.post('https://test.myshopify.com/admin/api/2026-10/graphql.json',json={})
                await c.post('https://other.myshopify.com/admin/api/2026-10/graphql.json',json={})
    run(execute()); a,b=records(t); assert a['context']['partner_id']=='P1'; assert 'partner_id' not in b['context']

def test_sensitive_payload():
    data=sanitize({'quantity':'two','sku':'sk_live_SECRET','email':'x@y.com','health_data':{'diagnosis':'secret'}})
    assert data['quantity']=='two'; assert data['sku']==data['email']=='[REDACTED]'; assert 'health_data' not in data

def test_return_response_contract(env):
    from connector.phase2b_shopify import ShopifyOrderProvider
    from connector.client import ShopifyClient, APIError
    from connector.phase2a_shopify import gid
    from connector.phase2b_orders import key
    import json
    c=run(env.repo.get_connection('P1',env.c)); ext='gid://shopify/Order/1'; ref='HT-TEST-'+key('P1','O1'); result_id=[ext]
    class Auth:
        shop='test.myshopify.com'
        async def get_token(self,http): return 'dummy-token'
        async def invalidate(self,*args): pass
    def handler(req):
        q=json.loads(req.content)['query'].lstrip()
        if q.startswith('query Order'): return httpx.Response(200,json={'data':{'order':{'id':ext,'test':True,'sourceIdentifier':ref}}})
        if q.startswith('query Returns'): return httpx.Response(200,json={'data':{'order':{'id':result_id[0],'returns':{'nodes':[{'id':'gid://shopify/Return/2','status':'OPEN','totalQuantity':1}],'pageInfo':{'hasNextPage':False}}}}})
        raise AssertionError('Unexpected operation')
    p=ShopifyOrderProvider(c,lambda _:ShopifyClient(Auth(),transport=httpx.MockTransport(handler)),None,None)
    assert run(p.returns(ext,ref))['returns'][0]['quantity']==1
    result_id[0]='gid://shopify/Order/9'
    with pytest.raises(APIError): run(p.returns(ext,ref))

def test_cancellation_submission_not_final():
    r=Mock(); r.get.return_value=dict(partner_id='P1',operation_id='O',operation_type='CANCEL_ORDER',execution_status='SUCCEEDED',recovery_status='PENDING',external_resource_id='gid://shopify/Job/1')
    assert after_sales_evidence(r,'P1','O')['requires_review']

@pytest.mark.parametrize('kind,candidate,topic',[('RETURN','gid://shopify/Return/1','Return'),('REFUND','gid://shopify/Refund/1','Refund')])
def test_candidate_inspection(kind,candidate,topic,orderenv,tmp_path):
    from connector.phase4_recovery import inspect_after_sales_candidate
    from connector.phase2b_orders import ApprovedAction,key
    from connector.phase2b_shopify import ShopifyOrderProvider
    from connector.client import ShopifyClient
    from test_phase2b_orders import dispatch
    import json
    x=orderenv; dispatch(x); route=run(x.svc.route('P1','O1')); op='P2B-'+kind+'-'+key('P1','O1','A1'); ref='HT-TEST-'+key('P1','O1')
    approval=ApprovedAction('P1','O1','A1',kind,True,'LINE',1,'10.00' if kind=='REFUND' else None)
    x.source.approved_action.return_value=approval; x.provider.action.return_value={'status':'UNCERTAIN'}
    assert run(x.svc.action('P1','O1','A1',kind,'ADMIN'))['status']=='UNCERTAIN'
    recovery=Mock(); recovery.get.return_value=dict(partner_id='P1',provider='SHOPIFY',operation_id=op,operation_type='CREATE_'+kind,store_id=route['store_id'],external_order_id=route['external_id'],order_reference=ref,expected_currency='INR',expected_amount='10.00' if kind=='REFUND' else None,external_resource_id=None)
    parent=[route['external_id']]
    class Auth:
        shop=route['store_id']
        async def get_token(self,http): return 'dummy-token'
        async def invalidate(self,*args): pass
    def handler(req):
        q=json.loads(req.content)['query'].lstrip(); assert q.startswith('query HydrateResource')
        return httpx.Response(200,json={'data':{'node':{'__typename':topic,'id':candidate,'order':{'id':parent[0],'test':True,'sourceIdentifier':ref},'totalQuantity':1,'totalRefundedSet':{'shopMoney':{'amount':'10.00','currencyCode':'INR'}}}}})
    x.svc.providers={'SHOPIFY':lambda c:ShopifyOrderProvider(c,lambda _:ShopifyClient(Auth(),transport=httpx.MockTransport(handler)),None,None)}
    result=run(inspect_after_sales_candidate(x.svc,recovery,'P1','O1','A1',candidate)); assert result['value_matches'] and result['requires_review'] and not result['retry_allowed']
    assert run(x.svc.actions('P1','O1'))[0]['status']=='UNCERTAIN'
    parent[0]='WRONG';
    with pytest.raises(Conflict): run(inspect_after_sales_candidate(x.svc,recovery,'P1','O1','A1',candidate))
