import asyncio
from types import SimpleNamespace
from unittest.mock import AsyncMock
import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient
from connector.phase2a import Phase2AService, Page, Conflict
from connector.phase2a_local import LocalPhase2ARepository
from connector.integration_contracts import PartnerIdentity, RegistrationRequest, IntegrationRouter, RegistrationService
from connector.admin_api import create_admin_router, AdminPrincipal
from connector.api_trail import LocalTrail, TrailMiddleware
from connector.phase2a_shopify import ShopifyReadProvider

class Partners:
    async def get_partner(self,id): return PartnerIdentity(id,True) if id in ('P1','P2') else None
class Masters:
    async def sku_eligible(self,p,id): return id in ('HT1','HT2')
    async def warehouse_approved(self,p,id): return id=='WH1'
class Reader:
    def __init__(self): self.fail=False; self.items=[{'external_variant_id':'V1','active':True,'provider_price':'649'}]; self.pages={}; self.calls=[]
    async def verify(self): return {'verification':'FAILED' if self.fail else 'PASSED'}
    async def catalogue_page(self,cursor,since,until):
        self.calls.append((cursor,since,until))
        if self.fail: raise Conflict('Read unsuccessful')
        return self.pages.get(cursor,Page(self.items,False,None))
    async def locations(self,cursor): return Page([await self.location('L1')],False,None)
    async def location(self,id): return {'external_location_id':id,'active':id=='L1','fulfils_online_orders':True}

def run(c): return asyncio.run(c)
@pytest.fixture
def env(tmp_path):
    p=Partners(); repo=LocalPhase2ARepository(tmp_path/'dummy.phase2a.sqlite3'); read=Reader()
    svc=Phase2AService(p,repo,repo,Masters(),{'SHOPIFY':lambda _:read})
    reg=RegistrationService(p,repo)
    def register(partner='P1',provider='SHOPIFY',store='test.myshopify.com'):
        return run(reg.register(RegistrationRequest(partner,provider,store),'A')).connection_id
    id=register(); return SimpleNamespace(p=p,repo=repo,read=read,svc=svc,id=id,register=register,tmp=tmp_path)

def lifecycle(e,action,id=None,previous=None,p='P1'): return run(e.svc.lifecycle(p,id or e.id,action,'A',previous))
def sync(e,mode='INITIAL',job=None): return run(e.svc.sync('P1',e.id,'A',mode,job))
def mapping(e,kind='SKU',local='HT1',external='V1',id=None,version=None,deactivate=False): return run(e.svc.mapping('P1',e.id,kind,'A',local,external,id,version,0,deactivate))

def test_verify_activation(env):
    assert lifecycle(env,'VERIFY').status=='VERIFIED'
    assert lifecycle(env,'ACTIVATE').status=='ACTIVE'
    assert len(run(env.repo.get_active_connections('P1')))==1

def test_activation_fresh_verification(env):
    lifecycle(env,'VERIFY'); env.read.fail=True
    with pytest.raises(Conflict): lifecycle(env,'ACTIVATE')
    assert run(env.repo.get_connection('P1',env.id)).status=='VERIFIED'

def test_switch_atomic_and_unsupported(env):
    lifecycle(env,'ACTIVATE'); other=env.register(provider='UNIWARE',store='U1')
    with pytest.raises(Conflict): lifecycle(env,'SWITCH',other,env.id)
    assert run(env.repo.get_connection('P1',env.id)).status=='ACTIVE'
    other=env.register(store='other.myshopify.com')
    with pytest.raises(Conflict): lifecycle(env,'ACTIVATE',other)
    assert lifecycle(env,'SWITCH',other,env.id).status=='ACTIVE'
    assert run(env.repo.get_connection('P1',env.id)).status=='DRAINING'

def test_lease_and_stale_route(env):
    lifecycle(env,'ACTIVATE'); s=run(env.repo.snapshot('P1',env.id)); claim=run(env.repo.claim_route(s))
    with pytest.raises(Conflict): lifecycle(env,'DEACTIVATE')
    run(env.repo.release_route(claim)); lifecycle(env,'DEACTIVATE'); lifecycle(env,'ACTIVATE')
    with pytest.raises(Conflict): run(env.repo.claim_route(s))

def test_guarded_adapter(env):
    lifecycle(env,'ACTIVATE'); provider=SimpleNamespace(create_order=AsyncMock(return_value='OK'))
    async def factory(_): return provider
    routed=run(IntegrationRouter(env.p,env.repo,{'SHOPIFY':factory}).resolve('P1'))
    assert run(routed.create_order())=='OK'
    lifecycle(env,'DEACTIVATE')
    with pytest.raises(Conflict): run(routed.create_order())
    assert provider.create_order.await_count==1

def test_checkpoint_and_atomic_catalogue(env):
    lifecycle(env,'VERIFY'); env.read.pages={None:Page([{'external_variant_id':'V1','active':True}],True,'next'),'next':Page([{'external_variant_id':'V2','active':True}],False,None)}
    j=sync(env); assert j['status']=='OPEN'; assert run(env.svc.catalogue('P1',env.id,0,50))==[]
    env.read.fail=True
    with pytest.raises(Conflict): sync(env,job=j['id'])
    env.read.fail=False; assert sync(env,job=j['id'])['status']=='COMPLETE'
    assert len(run(env.svc.catalogue('P1',env.id,0,50)))==2
    assert sync(env,job=j['id'])['status']=='COMPLETE'

def test_incremental_and_full_missing(env):
    lifecycle(env,'VERIFY')
    with pytest.raises(Conflict): sync(env,'INCREMENTAL')
    sync(env); env.read.items=[{'external_variant_id':'V2','active':True}]; sync(env,'INCREMENTAL')
    assert env.read.calls[-1][1] is not None
    assert len(run(env.svc.catalogue('P1',env.id,0,50)))==2
    sync(env); rows=run(env.svc.catalogue('P1',env.id,0,50)); assert [r['active'] for r in rows]==[False,True]

def test_sku_mapping_version_and_uniqueness(env):
    lifecycle(env,'VERIFY'); sync(env)
    with pytest.raises(Conflict): mapping(env,external='BAD')
    m=mapping(env); assert m['version']==1
    with pytest.raises(Conflict): mapping(env,local='HT2')
    n=mapping(env,local='HT2',id=m['id'],version=1); assert n['version']==2
    with pytest.raises(Conflict): mapping(env,id=m['id'],version=1,deactivate=True)
    assert mapping(env,id=m['id'],version=2,deactivate=True)['active']==0

def test_warehouse_approval(env):
    lifecycle(env,'VERIFY')
    with pytest.raises(Conflict): mapping(env,'WAREHOUSE','WH1','BAD')
    with pytest.raises(Conflict): mapping(env,'WAREHOUSE','BAD','L1')
    assert mapping(env,'WAREHOUSE','WH1','L1')['active']==1

def api(env,role='OPERATIONS_ADMIN',ids=frozenset({'P1'}),authenticated=True):
    async def principal(): return AdminPrincipal('A',role,ids)
    app=FastAPI(); kwargs={'admin_dependency':principal} if authenticated else {}
    app.include_router(create_admin_router(env.p,env.repo,SimpleNamespace(),None,None,phase2a=env.svc,**kwargs))
    trail=LocalTrail(env.tmp/'trail.sqlite3'); app.add_middleware(TrailMiddleware,trail=trail)
    return TestClient(app),trail

def test_api_and_trail(env):
    c,t=api(env); base=f'/api/v1/integration/partners/P1/integrations/{env.id}'
    assert c.post(base+'/verify').status_code==200
    assert c.post(base+'/activate').status_code==200
    assert c.post(base+'/catalogue/sync',json={'mode':'INITIAL'}).status_code==200
    r=c.post(base+'/sku-mappings',json={'local_id':'HT1','external_id':'V1'}); assert r.status_code==201,r.text
    assert c.get(base+'/sku-mappings').json()['mappings'][0]['external_id']=='V1'
    assert c.get(base+'/locations').status_code==200
    assert c.post(base+'/warehouse-mappings',json={'local_id':'WH1','external_id':'L1'}).status_code==201
    assert c.get(base.replace('/P1/','/P2/')+'/catalogue').status_code==403
    with t.connect() as db: rows=db.execute("SELECT id FROM api_transaction_trail WHERE partner_id='P1' AND endpoint LIKE '%sku-mappings'").fetchall()
    assert rows
    assert any('HT1' in str(t.get(row[0])) for row in rows)

def test_auth_default_and_role(env):
    base=f'/api/v1/integration/partners/P1/integrations/{env.id}'
    assert api(env,authenticated=False)[0].get(base+'/catalogue').status_code==401
    assert api(env,role='CUSTOMER_CARE')[0].post(base+'/activate').status_code==403

def test_partner_isolation(env):
    c,_=api(env,ids=frozenset({'P1','P2'})); base=f'/api/v1/integration/partners/P2/integrations/{env.id}'
    assert c.get(base+'/catalogue').status_code==404
    assert c.post(base+'/activate').status_code==404

def test_shopify_read_adapter_normalises():
    class Client:
        async def __aenter__(self): return self
        async def __aexit__(self,*a): pass
        async def graphql(self,query,variables=None):
            assert query.strip().startswith('query')
            if 'Catalogue' in query:
                return {'productVariants':{'nodes':[{'id':'gid://shopify/ProductVariant/1','title':'V','sku':'S','price':'649','product':{'id':'gid://shopify/Product/2','title':'P','status':'ACTIVE'},'inventoryItem':{'id':'gid://shopify/InventoryItem/3','tracked':True}}],'pageInfo':{'hasNextPage':False,'endCursor':None}}}
            return {'location':{'id':'gid://shopify/Location/1','name':'Warehouse','isActive':True,'fulfillsOnlineOrders':True}}
    provider=ShopifyReadProvider(SimpleNamespace(provider='SHOPIFY',store_id='test.myshopify.com'),None,lambda _:Client())
    assert run(provider.catalogue_page(None,None,None)).items[0]['provider_price']=='649'
    assert run(provider.catalogue_page(None,'2026-01-01T00:00:00Z','2026-01-02T00:00:00Z')).items[0]['active']
    assert run(provider.location('gid://shopify/Location/1'))['active']


def test_concurrent_activation(env):
    from concurrent.futures import ThreadPoolExecutor
    other=env.register(store='other.myshopify.com')
    def activate(id):
        try: return lifecycle(env,'ACTIVATE',id).status
        except Conflict: return 'CONFLICT'
    with ThreadPoolExecutor(2) as pool: results=list(pool.map(activate,[env.id,other]))
    assert sorted(results)==['ACTIVE','CONFLICT']
    assert len(run(env.repo.get_active_connections('P1')))==1


def test_concurrent_sync_checkpoint(env):
    lifecycle(env,'VERIFY'); s=run(env.repo.snapshot('P1',env.id))
    job=run(env.repo.start_job(s,'INITIAL','A')); p=Page([{'external_variant_id':'V1','active':True}],True,'next')
    run(env.repo.commit_page(s,job,p,'A'))
    with pytest.raises(Conflict): run(env.repo.commit_page(s,job,p,'A'))
    assert run(env.repo.job(s,job['id']))['pages']==1


def test_failed_sync_status_and_resume(env):
    lifecycle(env,'VERIFY'); env.read.fail=True
    with pytest.raises(Conflict): sync(env)
    s=run(env.repo.snapshot('P1',env.id)); j=run(env.repo.start_job(s,'INITIAL','A'))
    assert j['last_error_code']=='PROVIDER_READ_FAILED' and j['pages']==0
    env.read.fail=False; assert sync(env,job=j['id'])['last_error_code'] is None


def test_reauth_active_without_activation_change(tmp_path):
    from dataclasses import replace
    from test_merchant_admin import oauth as oauth_fixture, connection, callback_params
    auth=oauth_fixture.__wrapped__(tmp_path)
    active=replace(connection(),status='ACTIVE')
    ticket=auth.invite(active).split('ticket=')[1]; _,state=auth.start(ticket)
    async def loader(p,c): return active
    result=run(auth.callback(callback_params(state),state,loader))
    assert result['status']=='AUTHORISED'
    assert auth.store.load(active.connection_id,active.partner_id,active.store_id)['access_token']=='synthetic-access-token'


def test_reauth_state_changed_during_callback(tmp_path):
    from dataclasses import replace
    from test_merchant_admin import oauth as oauth_fixture, connection, callback_params
    from connector.merchant_auth import MerchantAuthError
    auth=oauth_fixture.__wrapped__(tmp_path)
    active=replace(connection(),status='ACTIVE'); draining=replace(active,status='DRAINING')
    ticket=auth.invite(active).split('ticket=')[1]; _,state=auth.start(ticket)
    rows=iter([active,draining])
    async def loader(p,c): return next(rows)
    with pytest.raises(MerchantAuthError): run(auth.callback(callback_params(state),state,loader))
    with pytest.raises(MerchantAuthError): auth.store.load(active.connection_id,active.partner_id,active.store_id)


def test_cross_connection_mapping_access(env):
    lifecycle(env,'VERIFY'); sync(env); m=mapping(env)
    second=env.register(store='other.myshopify.com'); lifecycle(env,'VERIFY',second)
    with pytest.raises(Exception) as exc:
        run(env.svc.mapping('P1',second,'SKU','A',mapping_id=m['id'],expected_version=1,deactivate=True))
    from connector.phase2a import Missing
    assert isinstance(exc.value,Missing)


def test_superseded_job_not_resumable(env):
    lifecycle(env,'VERIFY'); env.read.pages={None:Page(env.read.items,True,'next')}; j=sync(env)
    lifecycle(env,'DEACTIVATE'); lifecycle(env,'ACTIVATE')
    with pytest.raises(Conflict): sync(env,job=j['id'])


def test_audit_append_only(env):
    import sqlite3
    lifecycle(env,'VERIFY')
    with env.repo.connect() as db:
        with pytest.raises(sqlite3.IntegrityError): db.execute('DELETE FROM p2_audit')


def test_openapi_has_unique_operations(env):
    c,_=api(env); paths=c.get('/openapi.json').json()['paths']
    operations=[v['operationId'] for p in paths.values() for v in p.values() if 'operationId' in v]
    assert len(operations)==len(set(operations))==27 # 11 old admin + 16 new; webhook app separate
