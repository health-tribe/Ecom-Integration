"""Opt-in local API trail. No raw bodies are persisted. Python 3.9+.
For buffered JSON HTTP clients only; never attach to streaming downloads.
"""
import asyncio
import contextvars
import gzip
import hashlib
import json
import logging
import os
import re
import sqlite3
import time
import uuid
from contextlib import closing, contextmanager
from urllib.parse import urlsplit

import httpx

LOG = logging.getLogger(__name__)
_CONTEXT = contextvars.ContextVar('api_trail_context', default={})
MAX_BODY = 256 * 1024
TRUSTED_QUERY_HASHES = ['13f9345c50d13e4825eea26ad659f18cea5e2b6d50ca460c6c74ad81dfb81691', '3fe841c386944f240a7b611c13cac448f0626f5d1bbb247f9ae51cd459cad6f3', '43bc486842c4998342e39050673a6bc5f6d46ad4b01e137ee22617d1a8ca31bf', '89bcabd7c1f9cb0c9f77b19e2123efba8ff12e5aced9b7f8cedcdfbde3318a99', 'afb43cecbfc814eec3bbdfdf783d7d443011bdcc97e8cdd6ba4769377ff5bc02', 'b1ca360f99dcb7dd52dd686801ee3e6b9414616d6e5b48e91ab5c05e45645714', 'c1c9c914c6248faaef318cdcc0377b14663cc260a7ff036026213955923e7a1e', 'c4ad85e18918f266c282b100881ee22ef174d54e08c36d7d0c615543e2115d94', 'f51a47f93263c8331e393bd3f96d79517098ee25505f480075f00702c034ffe0']
SAFE_ID = re.compile(r'^[A-Za-z0-9_:/.-]{1,200}$')
# Explicitly approved structured business fields, not arbitrary free text.
NUMERIC = {'quantity','available','available_quantity','amount','price','rate','total','subtotal','tax','discount','weight','expires_in','refresh_token_expires_in','attempts','status_code','requestedQueryCost','actualQueryCost','currentlyAvailable','maximumAvailable','restoreRate'}
IDENTIFIERS = {'id','variantId','orderId','lineItemId','parentId','fulfillmentLineItemId','inventory_item_id','location_id','order_id','sourceIdentifier','external_id','operation_id','order_reference','sku','currency','currencyCode','status','kind','code','displayFinancialStatus','displayFulfillmentStatus','shipment_status','inventoryBehaviour','restockType','returnReason','reason','api_version','action','provider','connection_id','partner_id','event_id','webhook_id','myshopifyDomain'}
BOOLEAN = {'test','requiresShipping','notify','notifyCustomer','sendReceipt','sendFulfillmentReceipt','restock','allowOverRefunding','originalPaymentMethodsRefund','done','hasNextPage','received','duplicate','executed'}
CONTAINERS = {'data','errors','userErrors','orderCancelUserErrors','extensions','problems','field','path','order','orders','input','options','variables','lineItems','nodes','edges','node','pageInfo','priceSet','shopMoney','presentmentMoney','totalPriceSet','totalRefundedSet','totalReceivedSet','amountSet','transactions','refundLineItems','returnLineItems','refund','return','job','shop','inventoryItem','inventoryLevels','location','locations','fulfillments','events','quantities','products','variants','productVariants','orderCreate','orderCancel','refundCreate','returnCreate','currentAppInstallation','accessScopes','cost','throttleStatus','shippingLines','taxLines','discountCodes','originalUnitPriceSet','totalTaxSet','totalShippingPriceSet','totalDiscountsSet'}
# These keys can contain arbitrary personal data, secrets or inline literals.
SENSITIVE = {'query','message','explanation','value','note','name','title','description','email','phone','address','shippingAddress','billingAddress','customer','access_token','refresh_token','client_secret','client_id','password','token','authorization','cookie','set-cookie','code_verifier','state','ticket','hmac','trackingInfo','tracking_number','tracking_numbers','tracking_url','trackingUrl','returnReasonNote','cursor','endCursor','startCursor','remarks','authorization_url','gateway'}

# Phase 2A structured fields. Never allow free-text titles, cursor, or credential evidence.
IDENTIFIERS.update({'local_id','external_id','external_variant_id','external_product_id','external_inventory_item_id','external_location_id','previous_connection_id','mapping_id','job_id','mode','local','external','connection','kind','provider_price','verification','last_error_code','store_id','since','until','partner_sku','shop_id'})
NUMERIC.update({'priority','version','expected_version','revision','pages'})
BOOLEAN.update({'active','tracked','fulfils_online_orders','isActive','fulfillsOnlineOrders'})
CONTAINERS.update({'connections','items','mappings'})
SENSITIVE.update({'next_cursor','product_title','variant_title','location_name','credential_reference'})

NUMERIC.update({"inventoryQuantity","max_age_seconds","observed_at"})
IDENTIFIERS.update({"sku_id","action_id","external_order_id","financial_status","fulfilment_status"})
BOOLEAN.update({"cancelled","has_more","require_location_allocation"})
CONTAINERS.update({"shipments","returns","actions"})
SENSITIVE.update({"tracking"})

@contextmanager
def trace_context(**values):
    context = dict(_CONTEXT.get())
    for key in ('correlation_id','operation_id','partner_id','connection_id','order_id','parent_transaction_id'):
        if key in values and isinstance(values[key],str) and SAFE_ID.fullmatch(values[key]):
            context[key] = values[key]
    context.setdefault('correlation_id',uuid.uuid4().hex)
    token = _CONTEXT.set(context)
    try:
        yield context['correlation_id']
    finally:
        _CONTEXT.reset(token)


def sanitize(value, depth=0):
    if depth > 24: return '[DEPTH_LIMIT]'
    if isinstance(value,list): return [sanitize(v,depth+1) for v in value]
    if not isinstance(value,dict): return '[REDACTED]'
    out = {}
    unknown = 0
    for key,v in value.items():
        if key in SENSITIVE:
            out[key] = '[REDACTED]'
        elif key == "sku_ids":
            out[key] = [x if isinstance(x,str) and SAFE_ID.fullmatch(x) and not re.search(r"(?i)(shpat_|shpca_|shpss_|shpua_|shppa_|bearer|eyJ|sk_live_|sk_test_|ghp_|github_pat_|AKIA[0-9A-Z]{16})",x) else "[REDACTED]" for x in v] if isinstance(v,list) else "[REDACTED]"
        elif key in CONTAINERS:
            if key in ('field','path'):
                out[key] = [x if type(x) is int or (isinstance(x,str) and x in NUMERIC|IDENTIFIERS|BOOLEAN|CONTAINERS|SENSITIVE) else '[REDACTED]' for x in v] if isinstance(v,list) else '[REDACTED]'
            else: out[key] = sanitize(v,depth+1)
        elif key in NUMERIC|IDENTIFIERS|BOOLEAN:
            # Retain invalid types and short structured values for debugging.
            if v is None or type(v) in (bool,int,float): out[key]=v
            elif isinstance(v,str) and SAFE_ID.fullmatch(v) and not re.search(r'(?i)(shpat_|shpca_|shpss_|shpua_|shppa_|bearer|eyJ|sk_live_|sk_test_|ghp_|github_pat_|AKIA[0-9A-Z]{16})',v): out[key]=v
            else: out[key]='[REDACTED]'
        else: unknown += 1
    if unknown: out['_unapproved_fields_omitted']=unknown
    return out


def payload(raw, metadata_only=False):
    if metadata_only: return {'capture':'METADATA_ONLY','bytes':len(raw)}
    if len(raw)>MAX_BODY: return {'capture':'OMITTED_SIZE','bytes':len(raw)}
    if not raw: return {'capture':'EMPTY','bytes':0}
    try:
        value=json.loads(raw,parse_constant=lambda _: (_ for _ in ()).throw(ValueError()))
        return {'capture':'FULL_REDACTED','bytes':len(raw),'body':sanitize(value)}
    except (ValueError,UnicodeError,RecursionError): return {'capture':'OMITTED_NON_JSON','bytes':len(raw)}


def graphql_name(raw):
    try:
        if len(raw)>MAX_BODY: return None
        query=json.loads(raw).get('query','')
        match=re.match(r'\s*(query|mutation)\s+([A-Za-z][A-Za-z0-9_]{0,79})\b',query)
        return match.group(2) if match else None
    except (ValueError,TypeError,AttributeError): return None


class LocalTrail:
    def __init__(self,path,max_bytes=100*1024*1024,*,success_days=30,failure_days=90):
        if any(type(v) is not int or not 1<=v<=90 for v in (success_days,failure_days)) or failure_days<success_days:
            raise ValueError("Invalid retention policy")
        self.success_days,self.failure_days=success_days,failure_days
        self.path=str(path); self.max_bytes=max_bytes; self.dropped=0
        fd=os.open(self.path,os.O_CREAT|os.O_RDWR,0o600); os.close(fd); os.chmod(self.path,0o600)
        with closing(self.connect()) as c, c:
            c.execute('CREATE TABLE IF NOT EXISTS api_transaction_trail (id TEXT PRIMARY KEY, created_at REAL NOT NULL, direction TEXT NOT NULL, provider TEXT NOT NULL, correlation_id TEXT NOT NULL, operation_id TEXT, partner_id TEXT, endpoint TEXT NOT NULL, http_status INTEGER, duration_ms INTEGER NOT NULL, outcome TEXT NOT NULL, expires_at REAL NOT NULL, payload BLOB NOT NULL)')
            c.execute('CREATE INDEX IF NOT EXISTS trail_expiry ON api_transaction_trail(expires_at)')
            c.execute('CREATE INDEX IF NOT EXISTS trail_correlation ON api_transaction_trail(correlation_id,created_at)')
            c.execute('CREATE INDEX IF NOT EXISTS trail_partner ON api_transaction_trail(partner_id,created_at)')
    def connect(self): return sqlite3.connect(self.path,timeout=0.25)
    def record(self,record):
        try:
            body=gzip.compress(json.dumps(record,allow_nan=False,separators=(',',':')).encode(),compresslevel=6)
            now=time.time(); context=record['context']; failed=record['outcome']!='SUCCESS'
            with closing(self.connect()) as c, c:
                c.execute('BEGIN IMMEDIATE')
                c.execute('DELETE FROM api_transaction_trail WHERE expires_at<=?',(now,))
                used=c.execute('SELECT COALESCE(SUM(length(payload)),0) FROM api_transaction_trail').fetchone()[0]
                if used+len(body)>self.max_bytes: raise RuntimeError('Trail logical quota exceeded')
                c.execute('INSERT INTO api_transaction_trail VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)',(record['id'],record['created_at'],record['direction'],record['provider'],context['correlation_id'],context.get('operation_id'),context.get('partner_id'),record['endpoint'],record['http_status'],record['duration_ms'],record['outcome'],now+86400*(self.failure_days if failed else self.success_days),body))
            return True
        except Exception:
            self.dropped+=1; LOG.warning('API trail record unavailable'); return False
    def get(self,transaction_id):
        with closing(self.connect()) as c:
            row=c.execute('SELECT payload FROM api_transaction_trail WHERE id=?',(transaction_id,)).fetchone()
        return json.loads(gzip.decompress(row[0])) if row else None
    def purge(self):
        with closing(self.connect()) as c,c:
            return c.execute('DELETE FROM api_transaction_trail WHERE expires_at<=?',(time.time(),)).rowcount


async def emit(trail,record):
    try: await asyncio.to_thread(trail.record,record)
    except Exception: LOG.warning('API trail write failed')


def base_record(direction,provider,endpoint,method):
    context=dict(_CONTEXT.get()); context.setdefault('correlation_id',uuid.uuid4().hex)
    return dict(id=uuid.uuid4().hex,created_at=time.time(),direction=direction,provider=provider,endpoint=endpoint,method=method,context=context)


def outcome(status,raw):
    if status is None: return 'TRANSPORT_ERROR'
    if status>=400: return 'HTTP_ERROR'
    if status>=300: return 'REDIRECT'
    try:
        value=json.loads(raw)
        if isinstance(value,dict):
            if value.get('errors') or value.get('status') == 'UNCERTAIN': return 'BUSINESS_ERROR'
            data=value.get('data')
            if isinstance(data,dict) and any(isinstance(v,dict) and (v.get('userErrors') or v.get('orderCancelUserErrors')) for v in data.values()): return 'BUSINESS_ERROR'
    except (ValueError,UnicodeError,RecursionError): pass
    return 'SUCCESS'


class TrailTransport(httpx.AsyncBaseTransport):
    def __init__(self,trail,inner=None,*,connection=None): self.trail=trail; self.inner=inner or httpx.AsyncHTTPTransport(); self.connection=connection
    async def handle_async_request(self,request):
        # Only Shopify API URLs are captured; auth/unknown endpoints metadata only.
        path=request.url.path; host=request.url.host or ''
        graph=bool(re.fullmatch(r'[a-z0-9][a-z0-9-]*\.myshopify\.com',host) and re.fullmatch(r'/admin/api/\d{4}-\d{2}/graphql\.json',path))
        endpoint=f'https://{host}{path}' if graph else 'AUTH_OR_OTHER_ENDPOINT'
        record=base_record('OUTBOUND','SHOPIFY',endpoint,request.method); start=time.monotonic()
        if self.connection is not None:
            # Override ambient attribution with the authenticated merchant binding.
            for k in ('partner_id','connection_id'): record['context'].pop(k,None)
            if graph and host==self.connection.store_id and self.connection.provider=='SHOPIFY':
                for k in ('partner_id','connection_id'):
                    v=getattr(self.connection,k,None)
                    if isinstance(v,str) and SAFE_ID.fullmatch(v): record['context'][k]=v
        status=None; raw=b''; error=None
        try:
            body=await request.aread(); record['request']=payload(body,not graph)
            if graph:
                record['operation_name']=graphql_name(body)
                try:
                    query=json.loads(body).get('query','') if len(body)<=MAX_BODY else ''
                    if isinstance(query,str):
                        fingerprint=hashlib.sha256(query.encode()).hexdigest()
                        record['query_sha256']=fingerprint
                        if fingerprint in TRUSTED_QUERY_HASHES: record['graphql_document']=query
                except (ValueError,TypeError,AttributeError): pass
            response=await self.inner.handle_async_request(request); status=response.status_code
            raw=await response.aread()
            record['response_headers']={k:v for k,v in response.headers.items() if k.lower() in ('x-request-id','content-type') and SAFE_ID.fullmatch(v)}
            return response
        except BaseException as exc:
            error=type(exc).__name__; raise
        finally:
            try:
                record.update(http_status=status,duration_ms=int((time.monotonic()-start)*1000),outcome='TRANSPORT_ERROR' if error else outcome(status,raw),error_type=error,response=payload(raw,not graph))
                await emit(self.trail,record)
            except Exception: LOG.warning('API trail capture failed')
    async def aclose(self): await self.inner.aclose()


class TrailMiddleware:
    """ASGI tee for JSON routes; does not consume/replay request streams."""
    def __init__(self,app,trail): self.app=app; self.trail=trail
    async def __call__(self,scope,receive,send):
        if scope['type']!='http': return await self.app(scope,receive,send)
        path=scope.get('path',''); webhook=path=='/webhooks/shopify'
        admin=path.startswith('/api/v1/integration/partners/')
        if not (webhook or admin or path.startswith('/api/v1/integration/oauth/')):
            return await self.app(scope,receive,send)
        meta=not (webhook or admin) or (admin and "/monitoring/" in path); endpoint='/webhooks/shopify' if webhook else 'INTEGRATION_ADMIN' if admin else 'OAUTH'
        # Avoid logging query strings, header credentials, or arbitrary path values.
        with trace_context():
            record=base_record('INBOUND','SHOPIFY' if webhook else 'INTERNAL',endpoint,scope.get('method','')); start=time.monotonic()
            req=bytearray(); res=bytearray(); sizes=[0,0]; status=None; error=None
            def collect(buf,chunk,index):
                sizes[index]+=len(chunk)
                if not meta and sizes[index]<=MAX_BODY: buf.extend(chunk)
                else: buf.clear()
            async def recv():
                msg=await receive()
                if msg['type']=='http.request': collect(req,msg.get('body',b''),0)
                return msg
            async def snd(msg):
                nonlocal status
                if msg['type']=='http.response.start': status=msg['status']
                if msg['type']=='http.response.body': collect(res,msg.get('body',b''),1)
                await send(msg)
            try: await self.app(scope,recv,snd)
            except BaseException as exc: error=type(exc).__name__; raise
            finally:
                try:
                    def captured(buf,size):
                        if meta: return {'capture':'METADATA_ONLY','bytes':size}
                        if size>MAX_BODY: return {'capture':'OMITTED_SIZE','bytes':size}
                        return payload(bytes(buf))
                    trusted=scope.get('state',{}).get('integration_trail_context',{})
                    for key in ('partner_id','connection_id'):
                        value=trusted.get(key)
                        if isinstance(value,str) and SAFE_ID.fullmatch(value): record['context'][key]=value
                    # Unauthorised or unbound admin traffic is diagnostic metadata only.
                    # Never persist attacker-controlled business fields before trusted attribution.
                    bound_admin = isinstance(trusted.get('partner_id'),str) and SAFE_ID.fullmatch(trusted['partner_id'])
                    if admin and (not bound_admin or status in (401,403)):
                        meta=True
                    route=scope.get('route'); template=getattr(route,'path',None)
                    if isinstance(template,str) and (template.startswith('/api/v1/integration/') or template=='/webhooks/shopify'): record['endpoint']=template
                    record.update(http_status=status,duration_ms=int((time.monotonic()-start)*1000),outcome='TRANSPORT_ERROR' if error else outcome(status,bytes(res)),error_type=error,request=({'capture':'METADATA_ONLY','bytes':sizes[0]} if webhook and (status is None or status>=400) else captured(req,sizes[0])),response=captured(res,sizes[1]))
                    await emit(self.trail,record)
                except Exception: LOG.warning('API trail capture failed')
