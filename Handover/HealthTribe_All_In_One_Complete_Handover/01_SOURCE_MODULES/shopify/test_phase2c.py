import json
import time
from types import SimpleNamespace
from pathlib import Path
import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient
from connector.admin_api import AdminPrincipal,create_admin_router,deny_access
from connector.api_trail import LocalTrail,TrailMiddleware,base_record,trace_context,payload
from connector.phase2c import MonitoringService,Window
from connector.phase2c_local import LocalMonitoringRepository,MAX_RECORD
from connector.incidents import IncidentManager
from connector.lifecycle_projection import LifecycleProjection
from webhook_receiver import create_app
from test_phase2b_inventory import env
from test_phase2a import run

BASE='/api/v1/integration/partners/P1/monitoring'

@pytest.fixture
def monitor(env,tmp_path):
    trail=LocalTrail(tmp_path/'trail.sqlite3')
    incidents=IncidentManager(tmp_path/'incident.sqlite3')
    webhooks=tmp_path/'webhook.sqlite3'; create_app('dummy-secret',webhooks,['test.myshopify.com'])
    projection=LifecycleProjection(tmp_path/'projection.sqlite3')
    repository=LocalMonitoringRepository(trail,env.repo,incidents,webhooks,projection)
    service=MonitoringService(repository,trail)
    def client(role='TECHNICAL_ADMIN',partners=frozenset({'P1'}),authenticated=True):
        async def principal(): return AdminPrincipal('ACTOR-A',role,partners)
        app=FastAPI(); app.add_middleware(TrailMiddleware,trail=trail)
        app.include_router(create_admin_router(env.a.partners,env.repo,SimpleNamespace(),incidents,None,admin_dependency=principal if authenticated else deny_access,phase2a=env.a,inventory_service=env.svc,monitoring_service=service))
        return TestClient(app)
    def seed(partner='P1',status='SUCCESS',correlation='CORR',created=None,direction='OUTBOUND'):
        with trace_context(partner_id=partner,correlation_id=correlation,operation_id='OP1'):
            rec=base_record(direction,'SHOPIFY','/admin/api/2026-10/graphql.json','POST')
        rec.update(created_at=created if created is not None else time.time(),http_status=200,duration_ms=12,outcome=status,error_type=None,
                   request=payload(b'{"quantity":"two","token":"secret123"}'),response=payload(b'{"available":7,"shippingAddress":{"city":"Mumbai"}}'))
        assert trail.record(rec); return rec['id']
    return SimpleNamespace(env=env,trail=trail,repo=repository,service=service,client=client,seed=seed,incidents=incidents,webhooks=webhooks,projection=projection)

def test_list_scoped_metadata(monitor):
    m=monitor; a=m.seed(); m.seed('P2'); m.seed(partner=''); c=m.client(); res=c.get(BASE+'/transactions'); assert res.status_code==200
    assert [x['id'] for x in res.json()['items']]==[a]; assert 'request' not in res.json()['items'][0]; assert res.headers['Cache-Control']=='no-store'

def test_detail_preserves_actual_values(monitor):
    m=monitor; a=m.seed(); r=m.client().get(BASE+'/transactions/'+a); assert r.status_code==200
    assert r.json()['request']['body']['quantity']=='two'; assert r.json()['response']['body']['available']==7
    assert 'secret123' not in r.text and 'Mumbai' not in r.text

def test_detail_isolation(monitor):
    m=monitor; a=m.seed('P2'); c=m.client(); assert c.get(BASE+'/transactions/'+a).status_code==404
    assert c.get(BASE.replace('/P1/','/P2/')+'/transactions').status_code==403

def test_auth_and_roles(monitor):
    m=monitor; assert m.client(authenticated=False).get(BASE+'/transactions').status_code==401
    assert m.client('OPERATIONS_ADMIN').get(BASE+'/transactions').status_code==403
    assert m.client('CUSTOMER_CARE').get(BASE+'/dashboard/overview').status_code==403
    assert m.client('OPERATIONS_ADMIN').get(BASE+'/dashboard/overview').status_code==200

def test_correlation_isolation(monitor):
    m=monitor; a=m.seed(); b=m.seed(); m.seed('P2'); m.seed(correlation='OTHER'); data=m.client().get(BASE+'/correlations/CORR').json(); assert {x['id'] for x in data['items']}=={a,b}

def test_filters_and_pagination(monitor):
    m=monitor; m.seed(status='BUSINESS_ERROR'); b=m.seed(status='HTTP_ERROR'); c=m.client(); assert c.get(BASE+'/transactions',params={'outcome':'HTTP_ERROR','operation_id':'OP1'}).json()['items'][0]['id']==b
    first=c.get(BASE+'/transactions?limit=1').json(); second=c.get(BASE+'/transactions?limit=1&offset=1').json(); assert first['has_more'] and first['next_offset']==1 and first['items'][0]['id']!=second['items'][0]['id']

def test_invalid_filters(monitor):
    c=monitor.client()
    for suffix in ['?limit=101','?offset=-1','?start=1','?provider=INVALID','?http_status=900','?start=NaN']:
        assert c.get(BASE+'/transactions'+suffix).status_code==422

def test_failure_summary(monitor):
    m=monitor; m.seed(); m.seed(status='BUSINESS_ERROR'); m.seed(status='TRANSPORT_ERROR'); m.seed(status='REDIRECT'); m.seed('P2',status='HTTP_ERROR'); r=m.client().get(BASE+'/transactions/failures').json(); assert r['total_failures']==2 and r['by_outcome']=={'BUSINESS_ERROR':1,'TRANSPORT_ERROR':1}

def test_expired_excluded(monitor):
    m=monitor; a=m.seed();
    with m.trail.connect() as c: c.execute('UPDATE api_transaction_trail SET expires_at=0 WHERE id=?',(a,))
    assert m.client().get(BASE+'/transactions/'+a).status_code==404

def test_export_limits_and_redaction(monitor):
    m=monitor; m.seed(); m.seed(); m.seed('P2'); c=m.client(); r=c.get(BASE+'/transactions/export?limit=1&include_payloads=true'); assert r.status_code==200 and 'attachment' in r.headers['Content-Disposition']; assert r.json()['truncated']; assert len(r.json()['items'])==1 and 'secret123' not in r.text
    assert 'request' not in c.get(BASE+'/transactions/export').json()['items'][0]

def test_access_audit_and_no_payload_recapture(monitor):
    m=monitor; a=m.seed(); c=m.client(); c.get(BASE+'/transactions/'+a); c.get(BASE+'/transactions/export?include_payloads=true');
    with m.trail.connect() as db: ids=db.execute("SELECT id FROM api_transaction_trail WHERE direction='AUDIT' OR endpoint LIKE '%/monitoring/%'").fetchall()
    recs=[m.trail.get(x[0]) for x in ids]; assert len(recs)==4; assert sum(x['direction']=='AUDIT' for x in recs)==2
    assert all(x['response']['capture']=='METADATA_ONLY' for x in recs); assert all('actor_sha256' in x['context'] for x in recs if x['direction']=='AUDIT'); assert len(c.get(BASE+'/transactions').json()['items'])==1

def test_audit_failure_blocks_access(monitor):
    m=monitor; a=m.seed(); m.trail.max_bytes=1; assert m.client().get(BASE+'/transactions/'+a).status_code==503

def test_corrupt_record_fails_closed(monitor):
    m=monitor; a=m.seed();
    with m.trail.connect() as c: c.execute('UPDATE api_transaction_trail SET payload=? WHERE id=?',(b'invalid',a))
    assert m.client().get(BASE+'/transactions/'+a).status_code==503

def test_dashboard_overview(monitor):
    m=monitor; m.seed(); m.seed(status='BUSINESS_ERROR'); m.seed('P2'); r=m.client().get(BASE+'/dashboard/overview').json(); assert r['connection_states']=={'ACTIVE':1}; assert r['traffic']['total']==2 and r['traffic']['success_rate']==0.5; assert 'credential' not in json.dumps(r)

def test_dashboard_operations_and_warehouse_optional(monitor):
    m=monitor; run(m.env.svc.refresh('P1',m.env.c,'HT1','A')); r=m.client().get(BASE+'/dashboard/operations').json(); assert r['inventory_observation_count']==1 and r['active_mappings']=={'SKU':1}; assert r['catalogue_jobs_by_state']=={'COMPLETE':1}; assert r['webhooks']['available'] and r['fulfilment']['available']

def test_dashboard_webhooks_and_incidents_scoped(monitor):
    import sqlite3
    m=monitor
    with sqlite3.connect(m.webhooks) as c:
        for i,store,status,attempts in [(1,'test.myshopify.com','DEAD_LETTER',5),(2,'test.myshopify.com','PENDING',2),(3,'other.myshopify.com','DEAD_LETTER',5)]:
            c.execute('INSERT INTO webhook_events(shop_domain,webhook_id,topic,received_at,payload,status,attempts) VALUES(?,?,?,?,?,?,?)',(store,str(i),'orders/updated','x',b'{}',status,attempts))
    with m.incidents.connect() as c:
        for id,p in [('a','P1'),('b','P2')]:
            c.execute("INSERT INTO integration_incidents(id,provider,partner_id,store_id,source_type,source_id,incident_type,severity,responsible_team,status,error_code,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)",(id,'SHOPIFY',p,'store','WEBHOOK',id,'ERROR','HIGH','TECHNICAL','OPEN','ERROR','x','x'))
    r=m.client().get(BASE+'/dashboard/exceptions').json(); assert r['webhooks']['dead_letters']==1 and r['webhooks']['pending_retries']==1 and r['incidents']['unresolved']==1

def test_unwired_sources_explicit(monitor):
    m=monitor; m.repo.webhook_db=None; m.repo.incidents=None; m.repo.projection=None; c=m.client(); r=c.get(BASE+'/dashboard/operations').json(); assert r['webhooks']['available'] is False and r['fulfilment']['available'] is False; assert c.get(BASE+'/dashboard/exceptions').json()['incidents']['available'] is False

def test_fulfilment_projection_partner_scoped(monitor):
    m=monitor
    with m.projection.connect() as c:
        for p,resource,status in [('P1','A','DELIVERED'),('P2','B','PENDING')]:
            c.execute('INSERT INTO lifecycle_projection(provider,partner_id,store_id,event_type,resource_id,order_id,order_reference,data) VALUES(?,?,?,?,?,?,?,?)',('SHOPIFY',p,'store','SHIPMENT_SNAPSHOT',resource,'order','ref',json.dumps({'shipment_status':status,'tracking':[{'awb':'PRIVATE'}]})))
    r=m.client().get(BASE+'/dashboard/operations'); assert r.json()['fulfilment']['shipment_states']=={'DELIVERED':1}; assert 'PRIVATE' not in r.text

def test_no_store_created_by_monitoring(monitor,tmp_path):
    missing=tmp_path/'missing.sqlite3'; monitor.repo.webhook_db=missing; assert monitor.client().get(BASE+'/dashboard/operations').status_code==503; assert not missing.exists()

def test_unknown_partner_even_with_claim(monitor):
    assert monitor.client(partners=frozenset({'UNKNOWN'})).get(BASE.replace('/P1/','/UNKNOWN/')+'/transactions').status_code==404

def test_empty_rate_not_false_zero(monitor):
    r=monitor.client().get(BASE+'/dashboard/overview').json(); assert r['traffic']['total']==0 and r['traffic']['success_rate'] is None and r['traffic']['average_duration_ms'] is None

def test_python39_annotation_compatibility():
    import ast
    root=Path(__file__).parent
    for name in ['phase2c.py','phase2c_local.py','phase2c_api.py','phase2b_inventory.py','phase2b_orders.py','admin_api.py','api_trail.py']:
        tree=ast.parse((root/'connector'/name).read_text(),feature_version=(3,9))
        annotations=[n.annotation for n in ast.walk(tree) if isinstance(n,(ast.AnnAssign,ast.arg)) and n.annotation is not None]
        annotations.extend(n.returns for n in ast.walk(tree) if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef)) and n.returns is not None)
        assert not any(isinstance(x,ast.BinOp) and isinstance(x.op,ast.BitOr) for n in annotations for x in ast.walk(n)),name

def test_legacy_admin_endpoint_attribution(monitor):
    m=monitor; c=m.client(); r=c.get('/api/v1/integration/partners/P1/incidents'); assert r.status_code==200
    entries=c.get(BASE+'/transactions').json()['items']; assert len(entries)==1 and entries[0]['partner_id']=='P1' and entries[0]['endpoint'].endswith('/incidents')
