#!/usr/bin/env python3
"""Explicit local Shopify read-only acceptance probe; no business mutations.
Uses the existing Mac Keychain bootstrap only with --execute. Prints counts and
status only, never credentials, product/warehouse names or customer records.
"""
import argparse
import ast
import asyncio
import hashlib
import inspect
import json
import re
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path
from types import SimpleNamespace
from urllib.parse import parse_qs
import httpx
from connector.client import ClientCredentialsAuth, ShopifyClient
from connector.commerce import ShopifyCommerce
from connector.integration_contracts import IntegrationConnection
from connector.phase2a_shopify import ShopifyReadProvider, VERIFY, INCREMENTAL, LOCATIONS, LOCATION, gid

STORE='earthed-soul.myshopify.com'
VERSION='2026-10'
CONFIG_SHA256='41363706c1175c49b6a2254e90a0f32ce8870844d545cd1a6860f90394f66261'


def literal_query(method):
    """Extract the exact reviewed query from the existing commerce method."""
    # Parse the enclosing class without dedenting embedded GraphQL literals.
    tree=ast.parse(inspect.getsource(ShopifyCommerce))
    methods=[n for n in tree.body[0].body if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef)) and n.name==method.__name__]
    if len(methods)!=1: raise RuntimeError('Reviewed method unavailable')
    tree=methods[0]
    matches=[n.args[0].value for n in ast.walk(tree) if isinstance(n,ast.Call) and isinstance(n.func,ast.Attribute) and n.func.attr=='graphql' and n.args and isinstance(n.args[0],ast.Constant) and isinstance(n.args[0].value,str)]
    if len(matches)!=1 or not matches[0].lstrip().startswith('query'):
        raise RuntimeError('Reviewed query unavailable')
    return matches[0]


def allowed_queries():
    return {VERIFY,INCREMENTAL,LOCATIONS,LOCATION,*(literal_query(getattr(ShopifyCommerce,n)) for n in ('get_catalogue_page','get_inventory','get_order','get_shipments','get_returns'))}


class ReadOnlyTransport(httpx.AsyncBaseTransport):
    """Hard deny all unreviewed GraphQL documents, hosts, methods and paths."""
    def __init__(self, inner, stats):
        self.inner=inner; self.stats=stats; self.queries=allowed_queries()
    async def handle_async_request(self, request):
        u=request.url
        if request.method!='POST' or u.scheme!='https' or u.host!=STORE or u.port not in (None,443) or u.query or u.username or u.password:
            raise RuntimeError('Read-only destination rejected')
        raw=await request.aread()
        if u.path=='/admin/oauth/access_token':
            data=parse_qs(raw.decode('ascii'),keep_blank_values=True)
            if set(data)!={'grant_type','client_id','client_secret'} or data['grant_type']!=['client_credentials']:
                raise RuntimeError('Unexpected authentication request')
            response=await self.inner.handle_async_request(request)
            self.stats['auth_calls']+=1
            return response
        if u.path!='/admin/api/'+VERSION+'/graphql.json': raise RuntimeError('Read-only path rejected')
        data=json.loads(raw)
        if not isinstance(data,dict) or set(data)!={'query','variables'} or not isinstance(data['query'],str) or data['query'] not in self.queries:
            raise RuntimeError('GraphQL document not in reviewed read-only allowlist')
        self.stats['graphql_calls']+=1
        response=await self.inner.handle_async_request(request)
        if 200<=response.status_code<300:
            if response.headers.get('X-Shopify-API-Version')!=VERSION:
                await response.aclose()
                raise RuntimeError('Shopify did not confirm the requested API version')
            self.stats['version_confirmed']=True
        return response
    async def aclose(self): await self.inner.aclose()


async def probe(client_id, client_secret, order_id=None):
    stats={'auth_calls':0,'graphql_calls':0,'version_confirmed':False}
    auth=ClientCredentialsAuth(STORE,client_id,client_secret)
    def factory(_unused=None):
        return ShopifyClient(auth,api_version=VERSION,transport=ReadOnlyTransport(httpx.AsyncHTTPTransport(retries=0,trust_env=False),stats))
    # This is the existing own development-store client-credentials flow, NOT a
    # verification of a third-party merchant's interactive OAuth configuration.
    c=IntegrationConnection('DEV-READ','DUMMY','SHOPIFY',STORE,'ACTIVE','')
    reader=ShopifyReadProvider(c,SimpleNamespace(required_scopes=frozenset()),factory)
    steps=[]
    async def step(name,fn,summary):
        try:
            result=await fn()
            steps.append(dict(step=name,status='PASS',**summary(result)))
            return result
        except Exception as e:
            steps.append(dict(step=name,status='FAIL',error_class=type(e).__name__))
            return None
    await step('store_identity_and_scope_query',reader.verify,lambda v:{'granted_scope_count':len(v['granted_scopes'])})
    cat=await step('initial_catalogue_page',lambda:reader.catalogue_page(None,None,None),lambda v:{'variant_count':len(v.items),'has_next':v.has_next})
    end=datetime.now(timezone.utc); start=end-timedelta(days=7)
    incremental=await step('incremental_catalogue_page',lambda:reader.catalogue_page(None,start.isoformat(),end.isoformat()),lambda v:{'variant_count':len(v.items),'has_next':v.has_next})
    loc=await step('locations_page',lambda:reader.locations(None),lambda v:{'location_count':len(v.items),'has_next':v.has_next})
    if loc and loc.items:
        await step('location_detail',lambda:reader.location(loc.items[0]['external_location_id']),lambda v:{'active':v['active'],'fulfils_online_orders':v['fulfils_online_orders']})
    else: steps.append({'step':'location_detail','status':'SKIP','reason':'No location evidence'})
    if not cat or not cat.items: cat=incremental
    if cat and cat.items:
        await step('inventory_variant',lambda:reader.inventory(cat.items[0]['external_variant_id']),lambda v:{'tracked':v.tracked,'central_quantity_reported':v.central is not None,'location_count':len(v.locations),'complete_location_page':v.complete})
    else: steps.append({'step':'inventory_variant','status':'SKIP','reason':'No variant evidence'})
    if order_id:
        async def owned_order():
            async with factory() as client:
                row=await ShopifyCommerce(client).get_order(order_id)
                if row.get('id')!=order_id or row.get('test') is not True or not str(row.get('sourceIdentifier') or '').startswith('HT-TEST-'):
                    raise RuntimeError('Health Tribe dummy order ownership not verified')
                return row
        order=await step('dummy_order_read',owned_order,lambda v:{'test':True})
        if order:
            async def shipments():
                async with factory() as client:
                    row=await ShopifyCommerce(client).get_shipments(order_id)
                    if row.get('id')!=order_id: raise RuntimeError('Order mismatch')
                    return row
            async def returns():
                async with factory() as client: return await ShopifyCommerce(client).get_returns(order_id)
            await step('dummy_shipments_read',shipments,lambda v:{'shipment_count':len(v['fulfillments'])})
            await step('dummy_returns_read',returns,lambda v:{'return_count':len(v['nodes']),'has_next':v['pageInfo']['hasNextPage']})
    else: steps.append({'step':'dummy_order_reads','status':'SKIP','reason':'No explicit test order ID supplied'})
    summary='FAIL' if any(x['status']=='FAIL' for x in steps) or not stats['version_confirmed'] else 'PASS_WITH_SKIPS' if any(x['status']=='SKIP' for x in steps) else 'PASS'
    result={'store':STORE,'requested_api_version':VERSION,'mode':'READ_ONLY_CLIENT_CREDENTIALS','summary':summary,'timestamp':datetime.now(timezone.utc).isoformat(),'stats':stats,'checks':steps,'live_business_mutations':0}
    return result


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--execute',action='store_true',help='Explicitly permit read-only Shopify requests')
    ap.add_argument('--test-order-id',help='Optional existing Health Tribe dummy order GID; never created or modified')
    args=ap.parse_args()
    if not args.execute:
        print('Preview only: Shopify read-only probe. Use --execute to query the development store.'); return 0
    if sys.version_info[:2]!=(3,9): raise SystemExit('Python 3.9 required')
    if args.test_order_id: gid(args.test_order_id,'Order')
    cfg=Path(__file__).resolve().parent/'shopify_config.py'
    if cfg.is_symlink() or not cfg.is_file() or hashlib.sha256(cfg.read_bytes()).hexdigest()!=CONFIG_SHA256:
        raise SystemExit('Existing credential bootstrap fingerprint differs or is missing; no network requests made')
    try:
        from shopify_config import get_credentials
        client_id,client_secret=get_credentials()
        result=asyncio.run(probe(client_id,client_secret,args.test_order_id))
    except Exception as exc:
        print(json.dumps({'summary':'FAILED','error_class':type(exc).__name__,'live_business_mutations':0})); return 1
    # stdout is an intentionally small, sanitised diagnostic report.
    print(json.dumps(result,indent=2))
    return 1 if any(x['status']=='FAIL' for x in result['checks']) or not result['stats']['version_confirmed'] else 0

if __name__=='__main__': sys.exit(main())
