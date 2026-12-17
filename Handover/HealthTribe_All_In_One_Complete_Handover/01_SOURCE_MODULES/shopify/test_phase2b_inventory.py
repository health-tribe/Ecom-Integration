from test_phase2a import Partners, Masters, Reader, run
from connector.phase2a import Phase2AService, Conflict
from connector.phase2b_local import LocalPhase2BRepository
from connector.phase2b_inventory import InventoryService, InventoryEvidence
from connector.integration_contracts import RegistrationService, RegistrationRequest
from unittest.mock import AsyncMock
from types import SimpleNamespace
import pytest

@pytest.fixture
def env(tmp_path):
    p=Partners(); repo=LocalPhase2BRepository(tmp_path/'stock.phase2a.sqlite3'); reader=Reader(); reader.inventory=AsyncMock(return_value=InventoryEvidence(12,True,{'L1':4},True))
    a=Phase2AService(p,repo,repo,Masters(),{'SHOPIFY':lambda _:reader}); c=run(RegistrationService(p,repo).register(RegistrationRequest('P1','SHOPIFY','test.myshopify.com'),'A')).connection_id
    run(a.lifecycle('P1',c,'ACTIVATE','A')); run(a.sync('P1',c,'A','INITIAL')); run(a.mapping('P1',c,'SKU','A','HT1','V1'))
    now=[1000]; svc=InventoryService(a,repo,clock=lambda:now[0]); return SimpleNamespace(a=a,repo=repo,c=c,svc=svc,reader=reader,now=now)

def policy(e,mode,version=0,overrides=None): return run(e.svc.configure('P1',e.c,'A',{'mode':mode,'max_age_seconds':300,'overrides':overrides or {}},version))
def refresh(e): return run(e.svc.refresh('P1',e.c,'HT1','A'))
def get(e): return run(e.svc.get('P1',e.c,'HT1'))
def test_central_no_warehouse(env):
    assert get(env)['status']=='UNKNOWN'; assert refresh(env)['quantity']==12
    assert get(env)['quantity']==12

def test_aggregation_opt_in(env):
    policy(env,'AGGREGATED')
    with pytest.raises(Conflict): refresh(env)
    run(env.a.mapping('P1',env.c,'WAREHOUSE','A','WH1','L1')); assert refresh(env)['quantity']==4

def test_single_location(env):
    policy(env,'LOCATION_SPECIFIC'); run(env.a.mapping('P1',env.c,'WAREHOUSE','A','WH1','L1')); assert refresh(env)['quantity']==4

def test_stale(env):
    refresh(env); env.now[0]+=301; assert get(env)['status']=='STALE'; assert get(env)['quantity'] is None

def test_unknown_untracked(env):
    env.reader.inventory.return_value=InventoryEvidence(12,False,{},False); assert refresh(env)['status']=='UNKNOWN'

def test_version_conflict(env):
    policy(env,'CENTRAL');
    with pytest.raises(Conflict): policy(env,'AGGREGATED')

def test_policy_invalidates_cache(env):
    refresh(env); policy(env,'CENTRAL'); assert get(env)['status']=='UNKNOWN'

def test_incomplete_location_fails_closed(env):
    policy(env,'AGGREGATED'); run(env.a.mapping('P1',env.c,'WAREHOUSE','A','WH1','L1')); env.reader.inventory.return_value=InventoryEvidence(12,True,{'L1':4},False)
    with pytest.raises(Conflict): refresh(env)

def test_manual_reuses_authority(env):
    policy(env,'MANUAL'); env.svc.manual_reader=AsyncMock(return_value=7); assert refresh(env)['quantity']==7; env.reader.inventory.assert_not_awaited()

def test_partner_isolation(env):
    from connector.phase2a import Missing
    with pytest.raises(Missing): run(env.svc.get('P2',env.c,'HT1'))

def test_override(env):
    policy(env,'AGGREGATED',overrides={'HT1':'CENTRAL'}); assert refresh(env)['quantity']==12
