import asyncio
import json
import sqlite3
import httpx
import pytest
from connector.api_trail import LocalTrail, TrailTransport, TrailMiddleware, trace_context, payload

@pytest.fixture
def trail(tmp_path): return LocalTrail(tmp_path/'trail.db')

def records(trail):
    with trail.connect() as c: ids=[r[0] for r in c.execute('select id from api_transaction_trail order by created_at')]
    return [trail.get(i) for i in ids]

def call(trail,handler,body=None,url='https://test.myshopify.com/admin/api/2026-10/graphql.json'):
    async def run():
        async with httpx.AsyncClient(transport=TrailTransport(trail,httpx.MockTransport(handler))) as client:
            return await client.post(url,json=body or {'query':'mutation CreateOrder { x }','variables':{'order':{'lineItems':[{'quantity':'two','variantId':'gid://shopify/ProductVariant/1'}]}}})
    return asyncio.run(run())

def test_actual_wrong_value_and_business_error(trail):
    response=call(trail,lambda r:httpx.Response(200,json={'data':{'orderCreate':{'userErrors':[{'field':['lineItems',0,'quantity'],'code':'INVALID','message':'private text'}]}}}))
    row=records(trail)[0]
    assert response.status_code==200 and row['outcome']=='BUSINESS_ERROR'
    assert row['request']['body']['variables']['order']['lineItems'][0]['quantity']=='two'
    assert row['response']['body']['data']['orderCreate']['userErrors'][0]['code']=='INVALID'
    assert row['operation_name']=='CreateOrder'

def test_credentials_not_persisted(trail):
    call(trail,lambda r:httpx.Response(200,json={'access_token':'SECRET123','unknown':'SECRET123'}),{'variables':{'shippingAddress':{'address':'SECRET123'},'token':'SECRET123'}})
    assert 'SECRET123' not in json.dumps(records(trail))

def test_auth_metadata_only(trail):
    call(trail,lambda r:httpx.Response(200,json={'access_token':'SECRET123'}),{'client_secret':'SECRET123'},'https://test.myshopify.com/admin/oauth/access_token')
    row=records(trail)[0]
    assert row['request']['capture']==row['response']['capture']=='METADATA_ONLY'
    assert 'SECRET123' not in json.dumps(row)

def test_transport_failure(trail):
    def fail(r): raise httpx.ReadTimeout('private secret')
    with pytest.raises(httpx.ReadTimeout): call(trail,fail)
    assert records(trail)[0]['error_type']=='ReadTimeout'
    assert 'private secret' not in json.dumps(records(trail))

def test_http_error(trail):
    call(trail,lambda r:httpx.Response(503,json={'errors':[{'code':'UNAVAILABLE'}]}))
    assert records(trail)[0]['outcome']=='HTTP_ERROR'

def test_correlation(trail):
    with trace_context(correlation_id='TRACE-1',partner_id='P1',operation_id='OP1'):
        for _ in range(2): call(trail,lambda r:httpx.Response(200,json={'data':{}}))
    assert all(r['context']['correlation_id']=='TRACE-1' for r in records(trail))
    assert all(r['context']['operation_id']=='OP1' for r in records(trail))

def test_quota_does_not_repeat_mutation(tmp_path):
    trail=LocalTrail(tmp_path/'small.db',max_bytes=1); calls=[]
    def handler(r): calls.append(r); return httpx.Response(200,json={'data':{}})
    assert call(trail,handler).status_code==200
    assert len(calls)==1 and trail.dropped==1 and records(trail)==[]

def test_expiry(trail):
    call(trail,lambda r:httpx.Response(200,json={'data':{}}))
    with trail.connect() as c: c.execute('update api_transaction_trail set expires_at=0')
    assert trail.purge()==1 and records(trail)==[]

def test_oversize_and_nonjson():
    assert payload(b'x'*300000)['capture']=='OMITTED_SIZE'
    assert payload(b'not json')['capture']=='OMITTED_NON_JSON'

def test_middleware_preserves_body(trail):
    async def app(scope,receive,send):
        msg=await receive(); assert json.loads(msg['body'])=={'available':7}
        await send({'type':'http.response.start','status':200,'headers':[(b'content-type',b'application/json')]})
        await send({'type':'http.response.body','body':b'{"received":true}'})
    async def run():
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=TrailMiddleware(app,trail)),base_url='https://test.local') as c:
            return await c.post('/webhooks/shopify',json={'available':7})
    assert asyncio.run(run()).json()=={'received':True}
    assert records(trail)[0]['request']['body']['available']==7

def test_unknown_fields_omitted():
    out=payload(b'{"quantity":"two","unknown_secret_field":"private","shippingAddress":{"zip":"123456"}}')
    assert out['body']['quantity']=='two' and 'private' not in json.dumps(out) and '123456' not in json.dumps(out)
