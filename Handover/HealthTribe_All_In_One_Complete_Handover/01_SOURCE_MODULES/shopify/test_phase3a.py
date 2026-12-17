from test_phase2b_orders import orderenv, dispatch
from test_phase2b_inventory import env, refresh, get, policy
from test_phase2a import run
from connector.phase3a_recovery import LocalRecoveryService
from connector.phase2a import Conflict
from connector.financial_recovery import RecoveryError
from connector.phase2b_orders import key
from types import SimpleNamespace
from unittest.mock import Mock
import pytest, sqlite3

@pytest.fixture
def inbox(env,tmp_path):
    p=tmp_path/'events.sqlite3'
    with sqlite3.connect(p) as c:
        c.execute('CREATE TABLE webhook_events(id INTEGER PRIMARY KEY AUTOINCREMENT,shop_domain TEXT,topic TEXT)')
    env.repo.webhook_db=p
    return p

def event(p,store='test.myshopify.com',topic='inventory_levels/update'):
    with sqlite3.connect(p) as c: c.execute('INSERT INTO webhook_events(shop_domain,topic) VALUES(?,?)',(store,topic))

def test_webhook_invalidates_central(env,inbox):
    assert refresh(env)['quantity']==12
    event(inbox); assert get(env)['status']=='UNKNOWN'; assert refresh(env)['quantity']==12

def test_other_store_not_invalidated(env,inbox):
    refresh(env); event(inbox,'other.myshopify.com'); assert get(env)['quantity']==12

def test_unrelated_topic_not_invalidated(env,inbox):
    refresh(env); event(inbox,topic='orders/create'); assert get(env)['quantity']==12

def test_event_during_refresh(env,inbox):
    original=env.reader.inventory.return_value
    async def read(_): event(inbox); return original
    env.reader.inventory.side_effect=read
    with pytest.raises(Conflict): refresh(env)

def test_missing_inbox_fails_closed(env,inbox):
    refresh(env); inbox.unlink()
    with pytest.raises(Conflict): get(env)

def test_manual_not_invalidated(env,inbox):
    from unittest.mock import AsyncMock
    policy(env,'MANUAL'); env.svc.manual_reader=AsyncMock(return_value=7)
    refresh(env); event(inbox); assert get(env)['quantity']==7

def abandoned(x):
    dispatch(x)
    with x.e.repo.tx() as c:
        c.execute("UPDATE p2_order_route SET status='IN_PROGRESS',external_id=NULL WHERE order_id='O1'")
        row=c.execute('SELECT claim,connection,generation FROM p2_order_route').fetchone()
        c.execute('INSERT INTO p2_claims VALUES(?,?,?)',tuple(row))

def svc(x,record=None):
    recovery=Mock()
    if record is None: recovery.get.side_effect=RecoveryError('Missing')
    else: recovery.get.return_value=record
    return LocalRecoveryService(x.e.repo,recovery)

def recover(s): return s.recover('P1','O1','OPERATOR',writers_upgraded=True)

def record(x):
    return dict(partner_id='P1',provider='SHOPIFY',store_id='test.myshopify.com',operation_id='P2B-CREATE-'+key('P1','O1'),operation_type='CREATE_ORDER',order_reference='HT-TEST-'+key('P1','O1'),expected_amount='20.00',expected_currency='INR',execution_status='SUCCEEDED',external_resource_id='gid://shopify/Order/1',recovery_status='PENDING',evidence=None)

def test_abandoned_keeps_uncertain(orderenv):
    x=orderenv; abandoned(x); s=svc(x)
    assert recover(s)['route']['status']=='UNCERTAIN'; assert recover(s)['retry_allowed'] is False
    with x.e.repo.tx() as c: assert c.execute('SELECT count(*) FROM p2_claims').fetchone()[0]==0
    assert dispatch(x)['status']=='UNCERTAIN'; assert x.provider.dispatch.await_count==1

def test_active_dispatch_guard(orderenv):
    x=orderenv; abandoned(x); s=svc(x)
    with x.e.repo.dispatch_guard():
        with pytest.raises(Conflict): recover(s)

def test_requires_upgrade_confirmation(orderenv):
    with pytest.raises(Conflict): svc(orderenv).recover('P1','O1','OPERATOR')

def test_ledger_success_recovery(orderenv):
    x=orderenv; abandoned(x); s=svc(x,record(x))
    assert recover(s)['route']['external_id']=='gid://shopify/Order/1'
    assert recover(s)['route']['status']=='SUCCEEDED'

def test_mismatched_store_blocks(orderenv):
    x=orderenv; abandoned(x); r=record(x); r['store_id']='other.myshopify.com'
    with pytest.raises(Conflict): recover(svc(x,r))
    assert run(x.e.repo.order_route('P1','O1'))['status']=='IN_PROGRESS'

def test_match_found_recovery(orderenv):
    x=orderenv; abandoned(x); r=record(x); r.update(execution_status='UNCERTAIN',recovery_status='MATCH_FOUND',evidence={'status':'MATCH_FOUND','external_id':'gid://shopify/Order/2'})
    assert recover(svc(x,r))['route']['external_id']=='gid://shopify/Order/2'

def test_abandoned_action_blocks_replay(orderenv):
    x=orderenv; dispatch(x); run(x.svc.action('P1','O1','A1','REFUND','A'))
    with x.e.repo.tx() as c: c.execute("UPDATE p2_order_action SET status='IN_PROGRESS',external_id=NULL")
    assert recover(svc(x))['actions'][0]['status']=='UNCERTAIN'
    assert run(x.svc.action('P1','O1','A1','REFUND','A'))['status']=='UNCERTAIN'; assert x.provider.action.await_count==1
